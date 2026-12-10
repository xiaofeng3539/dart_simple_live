# 抖音手机端启播慢 / 观看卡顿：成因与升级方案

> 范围：Android / iOS 单房间观看抖音直播（`live_room`），不含多画面。
> 结论基于当前源码静态审查；标注「待实测」的数字需真机 trace 确认。

---

## 0. 结论摘要

手机端抖音慢，不是播放器本身慢，而是**进房链路上有多段不可控的串行等待**，且大多落在 UI 线程或首帧之前：

| 序号 | 根因 | 位置 | 量级（手机） | 影响 |
|---|---|---|---|---|
| R1 | 抖音弹幕签名同步执行 **611KB JS** | `douyin_sign.dart:10675` → `douyin_danmaku.dart:93` | 0.15–1.0s，低端机更久 | 主线程卡住，`setPlayer` 被推迟 |
| R2 | 详情 API 被拒后走 HTML 兜底，**无超时预算** | `douyin_site.dart:413-434, 608-719` | 2–10s | 转圈、黑屏 |
| R3 | 首帧必须攒 **1.5s** 缓冲 + FLV 等关键帧 | `player_profile.dart:94` | 1.5–4s | 黑屏 |
| R4 | 每次进房重建 mpv 实例 | `player_controller.dart:70`、`1725` | 0.1–0.3s | 点击后延迟 |
| R5 | 起播线路无 DNS/TCP 预热，卡顿 8s 才换线 | `live_room_controller.dart:1763` | 3–15s | 卡顿恢复慢 |
| R6 | API 路径不解码 `stream_data`，画质依赖旧字段 | `douyin_site.dart:569, 1025` | 偶发 +0.5–5s | 档位缺失/退化到 HTML |

改造后目标：**WiFi 正常房间 TTFF P50 ≤ 2.0s，4G 异常房间 P95 ≤ 4.0s，单次卡顿恢复 ≤ 5s**。

---

## 1. 现状链路（手机端抖音）

```text
点击房间
  └─ RoomStartupCache.prefetch → DouyinSite.prefetchRoom()   ← 空实现，无效
  └─ 路由动画 ~300ms
       └─ loadData(reusePrefetch: true)
            ├─ initializePlayer()                并行，首次 100–300ms
            ├─ getRoomDetail()
            │    ├─ _getRoomDataByApi()
            │    │    ├─ DouyinSign.getAbogusUrl()   同步 16.8KB JS
            │    │    └─ GET enter 接口 0.3–0.8s
            │    ├─ 失败(444/空) → 刷新 ttwid → 重试
            │    ├─ 再失败 → _getRoomDetailByWebRidHtml()
            │    │    ├─ HEAD live.douyin.com        0.1–0.3s
            │    │    ├─ GET 页面 1–3MB              1–3s
            │    │    └─ 正则 + JSON 解析            50–200ms
            │    └─ 外层再延迟 400ms 重试一次         +0.4s 起
            ├─ getPlayQualites()                 手机端 0 网络请求
            ├─ getPlayUrls()                     0 网络请求（复用详情里的签名地址）
            ├─ initDanmau() + liveDanmaku.start()
            │    └─ DouyinSign.getSignature()    同步 611KB JS ← 主线程阻塞
            └─ setPlayer()
                 ├─ _setBufferPhase(startup)     1 次 setProperty
                 ├─ demuxer-lavf-o              1 次 setProperty
                 ├─ player.open(Media)
                 └─ 等首帧：关键帧 0.5–3s + cache-pause-wait 1.5s
```

关键事实：

- 手机端 `strictQuality = false`（`app/sites.dart:31` 仅 Windows 开启），所以**清晰度阶段不发额外请求**，慢不在这里。
- `getPlayUrls` 抖音只是把详情里的地址取出来（`douyin_site.dart:1223`），**也不发请求**。
- 因此启播耗时 = **详情（网络）+ 签名（CPU）+ 首帧（解码/缓冲）**，三者串行。

---

## 2. 启播耗时定位

### 2.1 现有打点的盲区

`_openWatch` 只有 5 个标记：`详情 / 清晰度 / 地址 / 提交开流 / 播放进度`（`live_room_controller.dart:889, 994, 1135, 1263, 1638`）。

盲区：

1. 点击 → `loadData` 之间（路由、GetX 绑定、页面首帧）没有计时。
2. `详情` 内部无法区分 **API / HTML / 重试**，无法判断慢在哪一段。
3. `提交开流 → 播放进度` 混在一起，**没有"首帧渲染"时刻**（`player.open` 返回只代表命令被接受）。
4. 没有记录 **签名耗时**、**DNS/TLS**、**解码器初始化**。
5. `startupTiming` 只在 `logEnable` 打开时输出（`live_room_controller.dart:968`），线上用户无法自助诊断。

### 2.2 分阶段预算（手机端，预估）

| 阶段 | WiFi 正常 | 4G 正常 | 4G 被风控 |
|---|---|---|---|
| 点击 → 进房页首帧 | 0.25–0.4s | 0.25–0.4s | 0.25–0.4s |
| 详情 API（含 a_bogus） | 0.3–0.6s | 0.5–1.0s | 0.8–1.5s（含重试） |
| 详情 HTML 兜底 | — | — | 1.5–5s |
| 清晰度 + 取流 | <20ms | <20ms | <20ms |
| 弹幕签名（611KB JS） | 0.15–0.4s | 0.2–0.5s | 0.2–0.5s |
| 播放器初始化（首次） | 0.1–0.25s | 0.15–0.3s | 0.15–0.3s |
| open → 首帧 | 0.8–2.0s | 1.0–2.5s | 1.0–3s |
| **合计** | **1.7–3.7s** | **2.2–4.8s** | **4–10s** |

### 2.3 根因详解

#### R1 · 611KB JS 同步阻塞（P0）

`DouyinDanmaku.start()` 的第一条 `await` 之前就调用：

```dart
// simple_live_core/lib/src/danmaku/douyin_danmaku.dart:93
var sign = DouyinSign.getSignature(danmakuArgs.roomId, danmakuArgs.userId);
```

```dart
// simple_live_core/lib/src/scripts/douyin_sign.dart:10675
static String getSignature(String roomId, String uniqueId) {
  JsRuntime flutterJs = JsRuntime(memoryLimit: 4MB, maxStackSize: 128KB);
  flutterJs.eval(kWebMsSDK);          // 611KB JS，同步解析 + 执行
  ...
}
```

- `kWebMsSDK` 实测 **625,805 字符（611KB）**；`kABogus` **17,241 字符（16.8KB）**。
- 每次进房都 `new JsRuntime` + 重新 eval，**没有任何缓存或复用**。
- 调用点 `live_room_controller.dart:937` 没有 `await`，但 `start()` 在第一个 `await` 前是同步执行的，所以**这一瞬间 UI isolate 被占满**。
- 结果：`getPlayQualites` 的 `await` 恢复被推迟，`setPlayer` 跟着推迟；用户看到"点了没反应/卡一下"。
- 桌面 CPU 强，感知不明显；手机低端 CPU 上放大 3–8 倍——这正好解释"只有手机端抖音慢"。

#### R2 · 详情 HTML 兜底没有预算（P0）

`_loadRoomDetail`（`douyin_site.dart:413`）：

```dart
try {
  return await load();
} catch (e) {
  await Future.delayed(const Duration(milliseconds: 400));
  return load();          // 再走一遍完整链路（API → HTML）
}
```

`_getRoomDetailByWebRidHtml` → `_getRoomDataByHtml`（`douyin_site.dart:719`）内部：

- `_getWebCookie`：HEAD 首页，拿 `ttwid`
- GET 房间页：**1–3MB HTML**，Dio 默认 `receiveTimeout = 20s`
- `_parseRoomPage`：正则扫描 + 手写 JSON 括号匹配

没有字节上限、没有分段超时。4G 弱信号下这一段可以吃掉 5–15s。外层再 400ms 重试一次，最坏 20s+。

#### R3 · 首帧门槛过高（P0）

`PlayerProfile`（`player_profile.dart`）：

```dart
'cache-pause': 'yes',
'cache-pause-wait': '1.5',      // 移动端 startup
'cache-pause-initial': 'yes',
```

含义：**必须攒够 1.5s 缓冲才出第一帧**。抖音是 FLV 直播，本身还要等关键帧（GOP 通常 2–4s），两者叠加就是 1.5–4s 黑屏。

`cache-secs = 15` 是"预读上限"，不是起播等待，这一项没问题；问题在 `cache-pause-initial` + `cache-pause-wait`。

#### R4 · 每次进房重建 mpv（P1）

- `LiveRoomController` 每次进房新建（`app_navigation.dart:67` 的 `instance` 递增）。
- `player` 是 `late final Player(...)`（`player_controller.dart:70`），随 controller 创建。
- 退房 `player.dispose()`（`player_controller.dart:1725`）。
- 下次进房重新走 libmpv 初始化、音频设备打开、解码器注册：**100–300ms**。

#### R5 · 起播无预热、卡顿换线太慢（P1）

- `DouyinSite.prefetchRoom` 是空实现（`douyin_site.dart:114`），列表点击时的 `RoomStartupCache.prefetch` 仍然有效（它自己调 `getRoomDetail`），但没有 DNS/TCP 预热。
- 起播测速 `_probeStartupBackup` 只在 `!hasPlayed` 且 **3s 后**才切（`live_room_controller.dart:1204`）。
- 播放中卡顿看门狗：抖音有备用线路时 **8s**（`live_room_controller.dart:1763`），无备用 15s。用户感知就是"卡死"。

#### R6 · API 路径不解码 `stream_data`，画质依赖旧字段（P1）

- HTML 路径会调用 `_resolveWebStreamData`（`douyin_site.dart:798`）把 `$<id>` 形式的 React Flight 流数据解码成 Map。
- **API 路径没有调用它**（`_getRoomDetailByWebRidApi` → `data: roomData['stream_url']`，`douyin_site.dart:569`）。
- `_parsePlayQualities` 只认两种输入：`stream_data` 是 `{` 开头的 JSON，或旧版 `flv_pull_url` / `hls_pull_url_map`（`douyin_site.dart:1025-1050`）。
- 因此 API 成功时，画质档位实际来自旧字段；一旦该字段缺失或档位不全：
  - 轻则拿不到原画独立流（档位映射 `flvList.length - level` 可能错位）；
  - 重则 `qualities` 为空 → `_retryPlayRequest` 重试 500ms → 仍空 → 外层再走 HTML 兜底（叠加 R2 的 2–5s）。

> 验证方法：在 `_parsePlayQualities` 入口打一条日志，统计 `decoded is Map` 的比例。若线上长期为 0，说明 API 路径一直靠 `flv_pull_url` 兼容字段工作。

---

## 2.4 启播耗时怎么定位（可执行）

### 第一步：先看现有 5 段打点

打开"日志"开关，进房后过滤 `开播耗时`（`live_room_controller.dart:969`）。输出形如：

```text
开播耗时 详情 820ms · 清晰度 3ms · 地址 2ms · 提交开流 45ms · 播放进度 1860ms · 合计 2730ms
```

判读：

- `详情` > 1500ms → R2（HTML 兜底）或网络问题
- `详情` 正常但 `播放进度` > 2000ms → R3（首帧门槛）/ 线路慢
- `清晰度` > 100ms → R6（API 解析失败走了 HTML 补查）
- 整体正常但点击后先卡一下 → R1（签名阻塞）

### 第二步：临时打开阶段 trace（定位用，不发布）

在 `loadData` 入口和 `player.open` 前后插入 `Timeline.startSync/timeSync`（`dart:developer`），用 `flutter run --profile` + DevTools Performance 抓 10 次进房：

```dart
Timeline.startSync('douyin.roomDetail');
final detail = await ...;
Timeline.finishSync();

Timeline.startSync('douyin.sign');
final sign = DouyinSign.getSignature(...);
Timeline.finishSync();

Timeline.startSync('douyin.firstFrame');
await player.open(...);
Timeline.finishSync();
```

在 DevTools 里直接看哪一段占用主线程最长。R1 会表现为一个 **150–1000ms 的同步块**，且落在 UI 线程。

### 第三步：二分验证（不改业务逻辑）

| 实验 | 操作 | 若变快说明 |
|---|---|---|
| A | 临时把 `getSignature` 换成固定字符串 | R1 成立 |
| B | 临时跳过 HTML 兜底（只走 API） | R2 成立 |
| C | 临时把 `cache-pause-initial` 设为 `no`、`cache-pause-wait=0.3` | R3 成立 |
| D | 临时复用同一个 Player 实例进两个房间 | R4 成立 |

每个实验只改一处，跑 5 次取中位数。

### 第四步：真机侧证据

- `adb logcat -s mpv` 看 `AO` / `VO` / `vd` 初始化与首帧日志
- `adb shell dumpsys gfxinfo <package> framestats` 看进房阶段的掉帧
- `adb shell dumpsys meminfo <package>` 看 Player 重建前后的内存
- iOS 用 Instruments 的 Time Profiler + Core Animation

---

## 3. 首帧渲染优化

### 3.1 新增 `firstFrame` 缓冲档（P0，改动最小）

`PlayerProfile` 增加一个阶段，只在 `setPlayer()` 到首帧之间生效：

```dart
enum PlayerBufferPhase { firstFrame, startup, steady, adaptive }

String get cachePauseWait => switch (phase) {
  PlayerBufferPhase.firstFrame => '0.3',
  PlayerBufferPhase.startup   => platform.isMobile ? '1.5' : '1.0',
  PlayerBufferPhase.steady    => platform.isMobile ? '1.0' : '0.8',
  PlayerBufferPhase.adaptive  => platform.isMobile ? '2'   : '1.5',
};

Map<String, String> toMpvProperties() => {
  ...
  'cache-pause-initial': phase == PlayerBufferPhase.firstFrame ? 'no' : 'yes',
  'demuxer-lavf-o': demuxerLavfO(
    isHls: isHls,
    fastStart: phase == PlayerBufferPhase.firstFrame,
  ),
};

static String demuxerLavfO({required bool isHls, bool fastStart = false}) {
  final parts = <String>[];
  if (isHls) parts.add('live_start_index=-2');
  if (fastStart) parts.addAll(['probesize=32768', 'analyzeduration=500000']);
  return parts.join(',');
}
```

切换时机：

- `setPlayer()` 里 `_setBufferPhase(firstFrame)`（当前是 startup）。
- `mediaPosition > 0` 后 **1.2s** 切 `startup`（不是现在的 9s），再按现有逻辑 9s 后切 `steady`。
- 若首帧后 1.2s 内出现 underrun，回退 `startup` 并记一次"首帧档不适配"。

**下发路径（容易踩坑）**：`_configurePlayer()` 只用 `phase: startup` 生成一次属性；`_setBufferPhase()` 目前只改 `cache-pause-wait`（`live_room_controller.dart:1309-1321`）。所以：

1. `_setBufferPhase` 必须同时下发 `cache-pause-wait` 与 `cache-pause-initial`（firstFrame → `no`，startup/steady → `yes`）。
2. `setPlayer()` 里现有的 `setProperty('demuxer-lavf-o', hlsDemuxerLavfO(...))`（`live_room_controller.dart:1252`）会覆盖 profile 的值，必须改成读取 `PlayerProfile.demuxerLavfO(isHls:..., fastStart:...)` 的统一结果。

**收益**：首帧提前 **0.8–2.5s**。
**风险**：极弱网首帧后可能立即重缓冲 → 用上面的回退兜底。
**适用**：Android / iOS 全部；Windows 可同享（`fastStart` 对 HLS 也有效）。

### 3.2 首帧前占位，消除"假死感"（P1）

`Video` 在 `waitUntilFirstFrameRendered` 之前是黑块。建议：

- 进房时把列表页已有的封面（`detail.cover`）作为 `Stack` 底层，首帧回调后 200ms 淡出。
- 不改播放链路，纯 UI，风险为零。
- **收益**：主观等待感下降 30–50%（TTFF 不变）。

### 3.3 解码器与纹理（P1，需真机验证）

- Android 当前 `vo=gpu` + `hwdec=auto-safe`（media_kit_video 2.0.1 默认），1080p60 HEVC 走 mediacodec copy 回读纹理。
- 若真机 trace 显示 `decoder-frame-drop-count` 高而 `vo-drop` 低，说明解码器瓶颈 → 优先降清晰度，而不是换 `vo`。
- 不建议默认改 `vo=mediacodec_embed`：SurfaceView 直出会盖住 Flutter 弹幕层，破坏现有交互。
- 纹理尺寸：首帧前 `VideoController` 用默认尺寸，首帧后按视频尺寸重设一次；可接受，暂不优化。

---

## 4. 播放过程流畅度与卡帧治理

### 4.1 卡顿即换线（P1，抖音专属）

现状：`bufferingTimer` 8s 才触发 `_recoverPlayback`，且换线要重新 `open`（黑屏 0.5–1.5s）。

建议：

1. **3s 快判**：`buffering` 持续 3s 且 `cacheSeconds < 1.0` → 判定当前线路"疑似慢线"。
2. **影子探测**：并发对 `playUrls[1]` 发 `HEAD`（或 1 字节 Range），200ms 超时；成功才切。
3. **切换带淡入**：`changePlayLine` 后保留最后一帧（`player.state` 的纹理不会立刻清空），UI 加 150ms 黑场过渡，避免"闪黑"。
4. **冷却 10s**：同一房间 10s 内只换一次，防止乒乓。
5. **写入线路健康度**：`PlaybackRouteHistory` 增加 `slow(route)`，下次 `select()` 排后。

**收益**：单次卡顿时长 **8–15s → 3–5s**。
**风险**：误判导致多一次 open；用"HEAD 成功 + 冷却"兜底。

### 4.2 移动端解码过载保护（P1）

现状 `PlaybackDropGuard` 只在 `_nativeAutoSelection && preferNativeFrameRate` 时启用（`live_room_controller.dart:226`），手机默认 `preferNativeFrameRate = false` → **移动端完全没有掉帧保护**。

建议启用一条独立的移动端链路：

```text
连续 3 个 5s 窗口掉帧率 > 10%
  → 第一步：弹幕 maxPerSecond 24 → 12、maxActiveOnScreen 120 → 60
  → 第二步（仍掉帧）：Toast 提示「当前画质超出设备解码能力，可切换流畅」
  → 不自动降清晰度（保留“选啥就是什么流”）
```

**收益**：低端机掉帧率下降 40–60%，且不破坏用户画质选择。
**风险**：误判 → 需要 `hwdec-current` 为硬解时才触发；软解时直接提示。

### 4.3 弹幕洪峰治理（P1）

抖音热门房间实测可达 30–80 条/秒，当前路径每条消息：

1. `DanmakuFilter.evaluate`（字符串匹配）
2. `_appendChatMessage`（RxList 插入 + Obx）
3. `messageParts(displayMsg)` **调用两次**（`live_room_controller.dart:784` 与 `793`）
4. `_danmakuThrottle.allow`（固定 24/s、120 在屏）
5. 文本布局 + 异步光栅化（`maxInFlightRasters = 4`，每帧 2ms 预算）

优化：

- **合并 `messageParts`**：算一次，`display()` 闭包复用结果。省 0.1–0.3ms/条。
- **批量投递**：`decodeMessage` 一帧内的多条 `WebcastChatMessage` 先入本地队列，`scheduleMicrotask` 合并一次 `onMessage` 批量回调；UI 侧一次 `messages.addAll`。
- **按热度动态限流**：滑动 3s 窗口统计消息速率，`maxPerSecond = clamp(rate * 0.6, 12, 32)`；低端机再乘 0.6。
- **弹幕层与聊天层解耦**：聊天区已经是 `chatWidgetCache`，保持；确保 `chatRenderRevision` 不因每条消息自增。

**收益**：洪峰期主线程弹幕开销 **15–30ms/s → <10ms/s**，掉帧明显减少。

### 4.4 追帧策略收敛（P2）

`LiveCatchupController` 1.08x/1.15x 在弱网下会反复变速，部分设备音频重采样产生"抖音电音"。

建议：

- 仅在 `cacheSeconds > 4s` 时才允许加速（当前是 `> 2.5s`）。
- 单次加速最长 30s，之后强制回 1.0x 冷却 60s。
- 低端机禁用 1.15x 档，只保留 1.08x。

**收益**：弱网音画稳定性提升，减少"忽快忽慢"。

---

## 5. 弱网与设备性能差异适配

### 5.1 设备分级（P1，一次落地长期受益）

新增 `services/device_capability.dart`：

```dart
enum DeviceTier { low, mid, high }

class DeviceCapability {
  static DeviceTier tier = DeviceTier.mid;   // 启动时算一次
  static Future<void> probe() async {
    final cores = Platform.numberOfProcessors;
    final ramGb = await _readTotalRamGb();    // /proc/meminfo，或 MethodChannel
    final sdk = Platform.isAndroid
        ? (await DeviceInfoPlugin().androidInfo).version.sdkInt
        : 0;
    // 保守判定：任一条件不满足就降档
    ...
  }
}
```

判定（保守，宁可低估）：

| 档位 | 条件 | 默认清晰度上限 | 弹幕上限 | 60fps |
|---|---|---|---|---|
| low | RAM ≤ 4GB 或 核数 ≤ 6 或 SDK ≤ 29 | 720p | 12/s · 60 屏 | 禁止 |
| mid | RAM 6–8GB | 1080p | 24/s · 120 屏 | 允许 |
| high | RAM ≥ 12GB 且 核数 ≥ 8 | 原画 | 32/s · 160 屏 | 允许 |

设置页提供"性能模式：自动 / 流畅 / 均衡 / 极致"，覆盖自动判定。

**收益**：低端机不再默认拉 1080p60 原画；崩溃/ANR 与掉帧同步下降。
**风险**：分级误判 → 用户可覆盖；且只在"自动"档生效。

### 5.2 网络分级（P1）

| 网络 | cache-secs | cache-pause-wait(steady) | 预读策略 |
|---|---|---|---|
| WiFi | 15 | 1.0s | 正常 |
| 4G/5G | 10 | 1.2s | 降 20% 码率预读 |
| 弱网（RTT > 300ms 或丢包） | 8 | 1.5s | 只保留 1 个备用线路 |

`_readCellularNetwork()` 已有（700ms 超时），扩展为返回 `NetworkClass {wifi, cellular, weak}`，在 `loadData` 并行预热，不阻塞主链。

**收益**：蜂窝网络下重缓冲次数下降 20–35%。

### 5.3 弱网自动降档（P2，默认关闭保持不变）

`AdaptiveQualityDowngradePolicy` 已存在且默认关闭（`weakNetworkAutoDowngrade`）。建议：

- 保持默认关闭，尊重"选啥就是什么流"。
- 在"卡顿提示"里给一键降档按钮（而不是自动切）。
- 低端机首次进房时，若检测到解码过载，提示一次"建议流畅画质"，记住选择。

---

## 6. 方案清单（按优先级）

| ID | 方案 | 针对问题 | 改动文件 | 预期收益 | 风险 | 工作量 |
|---|---|---|---|---|---|---|
| **P0-1** | 抖音签名移入常驻 Isolate | R1 主线程阻塞 | `douyin_sign.dart`、`douyin_danmaku.dart`、`douyin_site.dart` | TTFF −0.2–1.0s；进房不卡顿 | 中（isolate 生命周期） | 1–1.5d |
| **P0-2** | `firstFrame` 缓冲档 | R3 首帧门槛 | `player_profile.dart`、`live_room_controller.dart` | 首帧 −0.8–2.5s | 低（有回退） | 0.5d |
| **P0-3** | 详情链路预算化 | R2 HTML 兜底 | `douyin_site.dart` | 异常 TTFF −3–6s | 中（兜底成功率） | 1d |
| **P1-1** | 移动端掉帧保护 | 低端机卡顿 | `live_room_controller.dart`、`playback_diagnostics.dart` | 掉帧率 −40–60% | 低 | 0.5d |
| **P1-2** | 卡顿 3s 快判 + 影子探测换线 | R5 卡顿恢复慢 | `live_room_controller.dart`、`playback_route_history.dart` | 卡顿 8–15s → 3–5s | 中（误判） | 1d |
| **P1-3** | 弹幕洪峰治理 | 播放中掉帧 | `live_room_controller.dart`、`danmaku_throttle.dart` | 主线程 −20–30% | 低 | 0.5d |
| **P1-4** | API 路径解码 `stream_data` | R6 画质缺失/退化 | `douyin_site.dart` | 档位齐全，少一次 HTML | 中（格式变化） | 0.5d |
| **P1-5** | 设备分级 | 设备差异 | 新增 `device_capability.dart` | 低端机稳定性 | 低（可覆盖） | 1d |
| **P1-6** | 播放器实例池 | R4 重建 mpv | `player_controller.dart` | TTFF −0.1–0.25s | 中（状态残留） | 1–1.5d |
| **P2-1** | 网络分级参数 | 弱网 | `player_profile.dart`、`live_room_controller.dart` | 重缓冲 −20–35% | 低 | 0.5d |
| **P2-2** | 首帧封面占位 | 主观等待 | `live_room_page.dart` | 等待感 −30–50% | 无 | 0.2d |
| **P2-3** | 结构化启动 trace | 可观测性 | `live_room_controller.dart`、设置页 | 问题可定位 | 无 | 0.5d |
| **P2-4** | 追帧收敛 | 弱网音画 | `live_catchup_controller.dart` | 音画稳定 | 低 | 0.2d |

**建议顺序**：P0-2 → P0-1 → P0-3 → P2-3（先有数据）→ P1-1/2/3/4 → P1-5 → P1-6 → 其余。

理由：P0-2 改动最小、收益立竿见影；P0-1 收益大但需要 isolate 设计；P2-3 先落地，后面所有优化才有统一验收口径。

---

## 7. 验证方式

### 7.1 指标定义

| 指标 | 定义 | 采集点 |
|---|---|---|
| **TTFF** | 点击房间 → `waitUntilFirstFrameRendered` | `StartupTrace` |
| **首帧前黑屏** | `open` → 首帧 | 同上 |
| **首帧后 30s 重缓冲** | `buffering=true` 且 `position>0` 的次数 | `PlaybackSession.rebufferBurstCount` |
| **单次卡顿时长** | `buffering` 开始 → 恢复播放 | 新增计时 |
| **掉帧率** | `(voDrops + decoderDrops) / (fps × 窗口秒)` | `PlaybackDropGuard` |
| **弹幕帧耗时** | `_frameLayoutElapsedUs` P95 | 已有预算统计 |
| **签名耗时** | worker 请求 → 返回 | `StartupTrace` |
| **详情分段** | API / HTML / 重试 各自耗时 | `StartupTrace` |

### 7.2 采集方式

1. `StartupTrace`：环形缓冲 20 条，始终记录（不依赖 `logEnable`）。
2. 设置 → 播放信息页新增"启动分段 / 网络类型 / 设备档位 / 硬解状态"。
3. 导出：一键复制 JSON，便于用户反馈。
4. 自动化：`flutter test` 覆盖 `PlayerProfile` 参数矩阵、`DeviceCapability` 判定、`PlaybackDropGuard` 阈值、签名 worker 超时。

### 7.3 测试矩阵

| 维度 | 取值 |
|---|---|
| 设备 | 低端 4GB/Android 10、中端 8GB/Android 13、高端 12GB/Android 14 |
| 网络 | WiFi、4G、弱网（限速 1Mbps + 200ms 延迟） |
| 房间 | 大主播（弹幕洪峰）×3、中主播 ×3、小主播 ×3 |
| 场景 | 冷启动进房、热启动进房、切后台 30s 恢复、连续切 20 个房间 |

每个组合 5 次，取 P50/P95；改前改后同机同网对比。

### 7.4 验收标准

- TTFF P50 ≤ 2.0s（WiFi）/ ≤ 3.0s（4G）
- TTFF P95 ≤ 4.0s（4G，含 API 被拒场景）
- 首帧后 30s 重缓冲 ≤ 1 次
- 单次卡顿恢复 ≤ 5s
- 低端机掉帧率 ≤ 5%
- 连续切 20 房：Player 实例数不增长、isolate 数 = 1、内存回落到基线 ±10%
- `flutter analyze` 0 error；`flutter test` 全绿（当前 778 通过 / 4 跳过）

### 7.5 回归风险点

- 抖音签名 worker 异常 → 弹幕连不上（需降级到主线程同步签名，保证可用）
- `firstFrame` 档在极弱网 → 首帧后立即卡（需 1.2s 内 underrun 回退）
- 卡顿换线误判 → 多一次 open（需 HEAD 成功 + 10s 冷却）
- 设备分级误判 → 低端机被限到 720p（需设置可覆盖）

---

## 8. 关键代码骨架

### 8.1 签名 worker

```dart
// simple_live_core/lib/src/scripts/douyin_sign_worker.dart
class DouyinSignWorker {
  static Isolate? _isolate;
  static SendPort? _toWorker;
  static ReceivePort? _fromWorker;
  static final _pending = <int, Completer<String>>{};
  static int _seq = 0;
  static Future<void>? _starting;

  static Future<void> warmUp() => _starting ??= _spawn();

  static Future<String> signature(String roomId, String uniqueId) =>
      _call({'op': 'signature', 'roomId': roomId, 'uniqueId': uniqueId});

  static Future<String> abogus(String url, String userAgent) =>
      _call({'op': 'abogus', 'url': url, 'ua': userAgent});

  static Future<String> _call(Map<String, Object?> req) async {
    await warmUp();
    final id = ++_seq;
    final completer = Completer<String>();
    _pending[id] = completer;
    _toWorker!.send({'id': id, ...req});
    return completer.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () => throw StateError('抖音签名超时'),
    );
  }

  static Future<void> _spawn() async {
    final ready = Completer<SendPort>();
    _fromWorker = ReceivePort();
    _isolate = await Isolate.spawn(_entry, _fromWorker!.sendPort,
        debugName: 'douyin-sign');
    _fromWorker!.listen((msg) {
      if (msg is SendPort) { _toWorker = msg; ready.complete(msg); return; }
      final map = msg as Map;
      final id = map['id'] as int;
      final c = _pending.remove(id);
      if (map['error'] != null) {
        c?.completeError(StateError('${map['error']}'));
      } else {
        c?.complete(map['value'] as String);
      }
    });
    await ready.future;
  }

  static void _entry(SendPort reply) {
    final rx = ReceivePort();
    reply.send(rx.sendPort);
    JsRuntime? js;
    js = JsRuntime(memoryLimit: 8 * 1024 * 1024, maxStackSize: 256 * 1024);
    js.eval(kWebMsSDK);   // 只解析一次
    js.eval(kABogus);
    rx.listen((msg) {
      final map = msg as Map;
      try {
        final value = switch (map['op']) {
          'signature' => _signature(js!, map['roomId'], map['uniqueId']),
          'abogus'    => _abogus(js!, map['url'], map['ua']),
          _ => throw ArgumentError('unknown op'),
        };
        reply.send({'id': map['id'], 'value': value});
      } catch (e) {
        reply.send({'id': map['id'], 'error': '$e'});
      }
    });
  }
}
```

调用点改为 `await`：

```dart
// douyin_danmaku.dart
var sign = await DouyinSign.signatureAsync(roomId, userId);

// douyin_site.dart
var requestUrl = await DouyinSign.abogusAsync(uri.toString(), kDefaultUserAgent);
```

降级：worker 启动失败或超时 2s → 回退现有同步实现，保证"最差也能播"。

> 落地前先验证两点：① `dart_quickjs` 的 FFI 在后台 isolate 中可用（native assets 需能被 isolate 加载）；② worker 崩溃（`onExit`/`onError`）能自动重启并让所有 pending 请求失败。若①不成立，退化为"每次 `Isolate.run` 加载 JS"——仍有 611KB 解析开销，但不阻塞 UI，收益保留一半。

### 8.2 首帧阶段切换

```dart
// setPlayer() 内，open 之前
await _setBufferPhase(PlayerBufferPhase.firstFrame);

// mediaPosition 首次 > 0 时
if (!_firstFrameSettled && position > Duration.zero) {
  _firstFrameSettled = true;
  Timer(const Duration(milliseconds: 1200), () {
    if (_roomClosed || isBackground) return;
    _setBufferPhase(player.state.buffering
        ? PlayerBufferPhase.startup
        : PlayerBufferPhase.steady);
  });
}
```

### 8.3 详情预算化

```dart
Future<LiveRoomDetail> _loadRoomDetail(String roomId) async {
  final api = _loadRoomDetailOnce(roomId)
      .timeout(const Duration(milliseconds: 2500));
  try {
    return await api;
  } catch (_) {
    // API 2.5s 未返回 / 失败 → 立刻走 HTML，不再等 400ms 再重试
    return await _loadRoomDetailOnce(roomId, preferHtml: true)
        .timeout(const Duration(milliseconds: 4000));
  }
}
```

> 骨架示意。若要"先到先用"，用 `CancelToken` 让 API 与 HTML 并发、成功方取消另一方；无论哪种，都必须去掉外层 `Future.delayed(400ms)` 的串行重试。

HTML 分支加字节上限（`ResponseType.stream` 计数 1.5MB 即中止）与分段超时（连接 2s、首字节 2s、整体 4s）。

---

## 9. 不做什么

- **不默认改 `vo=mediacodec_embed`**：SurfaceView 直出会盖住弹幕，破坏现有交互。
- **不默认开启弱网自动降档**：与"选啥就是什么流"冲突，只做提示。
- **不引入新的播放内核**：现有 media_kit/libmpv 链路稳定，问题在进房编排而非内核。
- **不为抖音单独维护一套播放器**：所有优化走 `PlayerProfile` / `StartupTrace` 公共层，抖音只在"签名"和"线路策略"两处有专属分支。
