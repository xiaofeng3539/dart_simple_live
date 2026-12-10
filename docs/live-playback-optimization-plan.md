# 直播观看链路审查与优化方案

审查范围：`simple_live_app`（播放 / 弹幕 / 聊天）+ `simple_live_core`（取流）。
覆盖平台：Windows 桌面、Android / iOS 移动端。
口径：只列“现有机制未覆盖”的问题；已被测试或产品约束锁定的行为（例如持续丢帧不自动降画质）不推翻，只提供可选开关。

---

## 1. 现有链路

### 1.1 开播（到首帧）

```text
进房构造 LiveRoomController
  └─ loadData()
       ├─ _playback.advance()            取消旧看门狗、代次 +1
       ├─ initializePlayer()  ┐
       ├─ prefetchRoom()      ├─ 并行预热（播放器 / 清晰度接口 / 网络类型）
       ├─ _qualityLevelFuture ┘
       ├─ 房间详情 ─────────────── 串行（决定是否在播）
       ├─ getPlayQualites() ────── B站/斗鱼已预取；虎牙/抖音依赖详情
       ├─ _loadPlayUrl() ───────── getPlayUrls → HLS 变体优选 → 线路历史 → 400ms 测速
       └─ setPlayer() ──────────── PlaybackSession 串行队列（同 key 去重）→ player.open
                                     └─ position > 0 → hasPlayed
                                     └─ 起播探针 3s 无首帧 → 切备用线
```

关键位置：

| 环节 | 实现 | 位置 |
| --- | --- | --- |
| 播放器创建 | 每房间一个 `Player` + `VideoController` | `player/player_controller.dart:60` |
| 缓冲参数 | `cache-secs` 30/15/20（Win/Android/iOS），`cache-pause-wait` 0.5/0.5/0.8 | `player/player_controller.dart:263-291` |
| 开流队列 | 串行 + 幂等 key，避免重复 open | `playback_session.dart:48-74` |
| 线路记忆 | 成功/卡顿/失败加权，15min TTL | `services/playback_route_history.dart` |
| 线路测速 | 仅响应头，400ms 硬超时，最多 3 条 | `services/stream_route_prober.dart:17-25` |
| 弹幕投递 | WS → 过滤 → 24/s、120 屏限流 | `services/danmaku_throttle.dart` |
| 弹幕绘制 | Ticker 逐帧 → `CustomPaint` | `widgets/danmaku/danmaku_screen.dart:173` |

### 1.2 运行期闭环

| 机制 | 行为 | 位置 |
| --- | --- | --- |
| 短卡计数 | 1s 内无进展记一次，3 次换备用线 | `live_room_controller.dart:1434-1463` |
| 缓冲看门狗 | 已起播 8s、未起播 15s、抖音有备线 4s | `live_room_controller.dart:1465-1482` |
| 失败确认 | 错误/END_FILE 后 3s 复核，防止误重连 | `live_room_controller.dart:1185-1215` |
| 恢复流程 | 同画质换线 → 重取签名 → 同线重试 ≤2 | `live_room_controller.dart:1217-1321` |
| 追帧 | 8s/14s 阈值，1.08x / 1.15x，滞回 | `services/live_catchup_controller.dart` |
| 网络事件 | 只处理 `reconnected` / `switchedToCellular` | `live_room_controller.dart:519-552` |

### 1.3 已经做对的部分（不要重复优化）

- 开流命令串行化 + 幂等键，杜绝并发 `open` 互相踩踏。
- 线路历史 + 400ms 握手测速，起播选线成本低且可跨启动复用。
- 追帧带滞回与连续确认，不会因瞬时抖动来回变倍速。
- 弹幕限流、位图缓存、每帧新建上限，已有基本保护。
- Windows 按物理像素设置 FBO，避免二次缩放；移动端低滤波质量，规避 Impeller 花屏。

---

## 2. 优化点（按优先级）

| 优先级 | 项 | 主要影响 | 平台 | 改动量 |
| --- | --- | --- | --- | --- |
| P0-1 | 断网重试治理 | 离线空转、恢复慢、耗电 | 全平台 | 中 |
| P0-2 | 缓冲双档 | 弱网“播—停—播”锯齿 | 全平台 | 低 |
| P0-3 | 弹幕异步光栅化 | 热门房间视频掉帧 | 全平台 | 中 |
| P1-1 | 弹幕限频 60Hz | 高刷设备发热/掉帧 | 全平台 | 极低 |
| P1-2 | 聊天项缓存 | 高频聊天主线程 CPU | 全平台 | 低 |
| P1-3 | Windows 超分决策 | 高分屏 GPU 过载 | Windows | 低 |
| P1-4 | HLS 边沿/缓存对齐 | 起播慢、内存浪费 | 全平台 | 低 |
| P2-1 | 统一 PlayerProfile | 双份配置漂移 | 全平台 | 中（重构） |
| P2-2 | 可选弱网降档 | 弱网卡顿 | 移动端 | 中 |

### P0-1 断网期间的重试风暴

**问题**
- `NetworkTransition.lost` 没有被消费（`live_room_controller.dart:519-552` 只处理恢复与切网）。
- 断网后的实际路径：8s 缓冲超时 → `_recoverPlayback` → 核验房间状态（发请求）→ 重新取流 → `setPlayer` → open 失败 → 3s 后再次进入，形成空转循环。
- 后果：离线状态持续发请求、耗电发热；恢复网络时要先等一轮失败；Android 上有被判定 ANR 的风险。

**方案**
1. 订阅 `lost`：取消 `bufferingTimer` / `shortBufferingTimer` / `failureTimer`，置 `_waitingForNetwork`，保留最后一帧，聊天区提示“网络已断开”。
2. `_recoverPlayback` 入口检查 `_waitingForNetwork`，直接返回，不再发任何取流请求。
3. 重试加指数退避：0.5s / 1s / 2s + 0–300ms 抖动；连续 5 次失败进入等待态。
4. `reconnected` 时清空退避计数并只触发一次恢复（现有逻辑保留）。

**预期效果**：断网期间零无效请求；恢复时延从“多轮失败后”缩短到一次事件；后台耗电与发热下降。

**适用范围**：Windows / Android / iOS 全平台。

**维护成本**：低。改动集中在 `PlaybackSession` 与 `_onNetworkTransition`，无平台分支。

---

### P0-2 缓冲门槛过低导致“播—停—播”锯齿

**问题**
- 均衡模式 `cache-pause-wait` 仅 0.5s（Windows/Android）、0.8s（iOS），且 `cache-pause-initial=yes` 让起播只攒 0.5s 就开画（`player_controller.dart:92-98, 283-285`）。
- 抖动网络下 0.5s 余量很快耗尽，欠载恢复门槛又低，于是反复“播 2s、停 1s”；只有连续 2 次短卡才临时升到 1.5/2s（`:1452`），且换线后又回到 0.5s。

**方案**
- 拆成“起播 / 稳态”两档：
  - 起播：移动 1.5s、桌面 1.0s；
  - 稳态：移动 1.0s、桌面 0.8s；
  - 抗抖模式固定 2.5s；低延迟模式 0.3s（Windows/Android）、0.5s（iOS），沿用现有三档设置。
- 首帧后 8–10s 平滑降到稳态值，复用现有 `_setAdaptiveBuffer`。
- `cache-pause-initial` 保持 `yes`，但初始门槛取“起播”值。

**预期效果**：弱网重缓冲次数下降；消除“出一帧就卡”；额外延迟 ≤0.5–1s，可被 1.08x 追帧吸收，不改变直播边沿。

**适用范围**：全平台；移动端收益最大。

**维护成本**：低。只改 `playbackBufferWait` 一处 + 一个“起播/稳态”状态位。

---

### P0-3 弹幕光栅化阻塞 UI 线程

**问题**
- 每条新弹幕在主 isolate 完成 `Paragraph` 布局 + `PictureRecorder` + **`toImageSync`**（`widgets/danmaku/utils/utils.dart:223`），同步占用 UI 线程并分配一张新图像。
- 上限按“每帧 6 条”控制（`danmaku_screen.dart:86`），不是按耗时；热门房间 6 条 × 0.5–2ms ≈ 3–12ms/帧，直接吃掉 16.7ms 预算。
- 位图缓存只有 96 条（`utils.dart:9`），直播弹幕几乎不重复，命中率极低。
- 还有一条 paint 期兜底：`DanmakuItem.drawParagraphIfNeeded` 在绘制过程中同步补光栅化（`models/danmaku_item.dart:113-140`），属于帧内二次开销。

**方案**
1. 光栅化改异步：`toImageSync` → `Picture.toImage()`（栅格线程执行），`DanmakuItem` 允许 image 延迟到达，painter 跳过空图（现有 `paintImg` 已判空）。
2. 预算从“条数”改为“时间片”：每帧最多 2ms 用于布局，在途任务上限 4；超出的排队到 `SchedulerBinding.scheduleTask(priority: idle)`。
3. 自弹幕保持同步优先，保证自己发的内容即时可见。
4. 缓存改为按“文本 + 样式”的 LRU，容量 96 → 256。
5. 删除 paint 期兜底，改为“缺图则本帧跳过，下一帧补齐”。

**预期效果**：UI 线程弹幕开销稳定 ≤2ms/帧；热门房间视频掉帧减少；弹幕最多晚 1–2 帧出现（不可感知）。

**适用范围**：全平台；低端 Android 收益最大。

**维护成本**：中。改动集中在 `DmUtils` + `DanmakuScreen`，对外接口不变，需回归弹幕资源释放。

---

### P1-1 弹幕重绘跟随屏幕刷新率

**问题**
- `_tick` 每个 vsync 推进 `_tickNotifier`（`danmaku_screen.dart:173-180`），120Hz 设备整层弹幕每秒重绘 120 次。
- 弹幕是匀速平移，60Hz 已足够，多余重绘只增加 GPU/CPU 与发热。

**方案**：累积 `elapsed`，≥16ms 才推进一次；高刷设备维持 60fps 观感。

**预期效果**：高刷手机弹幕层绘制开销约减半；长时间观看温升与降频风险下降。

**适用范围**：全平台（高刷设备）。

**维护成本**：极低（一个常量）。

---

### P1-2 聊天列表每条消息重建可见项

**问题**
- `Obx` 包住整个 `ListView`（`live_room_page.dart:644-668`），每条消息 append 都会生成新的 delegate，可见 15–25 项全部重跑 `buildMessageItem`。
- 达到 200 条上限时走 `messages.refresh()`，触发全量通知。
- 高热度房间每秒数十条消息，构建量是 O(可见条数 × 消息数)。

**方案**：消息不可变，按 `LiveMessage` 实例缓存一次构建的 Widget；`itemBuilder` 命中缓存返回同一实例，Flutter 的 `updateChild` 会因 widget 相同直接短路。主题/字号/密度变化时清缓存。

**预期效果**：构建量从 O(可见条数 × 消息数) 降到 O(新增条数)，高频聊天时主线程 CPU 明显下降。

**适用范围**：全平台。

**维护成本**：低（一个缓存 Map + 一个失效点）。

---

### P1-3 Windows 超分与缩放未按源分辨率决策

**问题**
- `windowsSuperResolution` 默认开启（`app_settings_controller.dart:338`），`_applyWindowsSuperResolution` 不判断源分辨率（`player_controller.dart:100-115`）。
- 4K 源 + 4K 输出仍跑 FSRCNNX，属于纯开销；缩放固定 `ewa_lanczossharp`（`windows_video_quality.dart:10`），高分屏下 GPU 压力大，中低端显卡会掉帧。

**方案**：按源分辨率与输出尺寸决策，并接入已有 `PlaybackDropGuard`：
- 源宽 ≥ 输出宽 × 0.9 → 关闭超分；
- 输出 ≥ 1440p → `scale=spline36`，否则保留 `ewa_lanczossharp`；
- 连续 3 个 5s 窗口丢帧 >10% → 临时关闭超分与 deband，30s 后重试。

**预期效果**：Windows 高分屏 GPU 占用下降、掉帧减少；仅在“放大才有意义”的场景使用超分，画质无明显损失。

**适用范围**：Windows。

**维护成本**：低。一个纯函数 `decideVideoProfile(source, output, drops)`，可单测。

---

### P1-4 HLS 起播边沿与缓存上限未对齐

**问题**
- HLS 源（B 站 / 抖音）未设置 `live_start_index`，FFmpeg 默认 `-3`，从 playlist 尾部前 3 个分片起播，按 2s 分片计首帧多等约 2–6s。
- 直播不可回看，`demuxer-max-back-bytes` 仍保留 4–16MB，纯浪费。
- `demuxer-max-bytes` 由 media_kit 固定为 `bufferSize`（64MB / 256MB，见 media_kit `real.dart:2425`），与 `cache-secs` 15–30s 的实际需求脱节。

**方案**
- `demuxer-lavf-o` 追加 `live_start_index=-2`，仅对 `.m3u8` 生效，FLV 不加。
- 直播场景 `demuxer-max-back-bytes=0`。
- `demuxer-max-bytes = clamp(估算码率 × cacheSecs, 32MB, bufferSize)`，在统一配置层计算。

**预期效果**：HLS 起播快 2–6s；内存占用可预期；低端机 OOM 风险下降。

**适用范围**：全平台；HLS 平台收益最大。

**维护成本**：低。配置函数内按协议分支，不散落。

---

### P2-1 播放器配置双份且已漂移

**问题**
- `player_controller._configurePlayer`（`:229-313`）与 `multi_view_controller._configurePlayer`（`:84-125`）各写一套：
  - `cache-secs`：30/15/20 vs 20/15；
  - `demuxer-max-back-bytes`：16/4/8MB vs 8/4MB；
  - 多画面缺超分、deband、`audio-exclusive` 等配置。
- 任何调参都要改两处，长期必然再次漂移。

**方案**：抽 `PlayerProfile`（纯 Dart，输入 platform / bufferMode / phase，输出属性 Map），直播与多画面共用；用单测锁定参数矩阵。

**预期效果**：两处行为一致；后续调参只改一处。

**适用范围**：全平台。

**维护成本**：一次性重构（1–2 天），之后接近零。

---

### P2-2 可选的带宽自适应降档（默认关闭）

**问题**
- 弱网下只有“同画质换线 / 重开流”，没有降档续播。
- 但项目已有测试锁定“持续丢帧保持当前清晰度”（`test/anti_stutter_optimization_test.dart:344`），且产品要求“选啥就是什么流”。

**方案**：做成显式开关（默认关）“弱网自动降档”：
- 触发：30s 内 ≥2 次 >2s 重缓冲，且缓存均值 <1.5s；
- 动作：在同平台 `isAvailable` 档位内降一档，10 分钟冷却；
- 提示：聊天区告知已降档，提供“恢复原画质”入口；
- 恢复：连续 3 分钟无重缓冲且缓存 >4s，回升一档，最多回到用户原选择。

**预期效果**：开启后弱网卡顿显著减少；默认关闭，不破坏“选啥就是什么流”。

**适用范围**：移动端展示开关；桌面默认隐藏。

**维护成本**：中。策略类独立，阈值集中。

---

## 3. 实施顺序

| 顺序 | 项 | 理由 |
| --- | --- | --- |
| 1 | P0-2 缓冲双档 | 改动最小、风险最低、体感最直接 |
| 2 | P0-1 断网治理 | 状态机清晰，独立于播放参数 |
| 3 | P0-3 弹幕光栅化 | 收益大，但需回归弹幕释放与全屏切换 |
| 4 | P1-1 / P1-2 | 各自独立，可并行 |
| 5 | P1-3 / P1-4 | 平台相关，需实机验证 |
| 6 | P2-1 配置统一 | 放在参数稳定后做，避免边改边漂 |
| 7 | P2-2 可选降档 | 最后做，避免与既有约束冲突 |

## 4. 验收指标

| 指标 | 采集方式 | 目标 |
| --- | --- | --- |
| 起播耗时 P50 / P95 | 现有 `startupTiming`（详情/清晰度/地址/开流/进度） | P95 下降 ≥15% |
| 每分钟重缓冲次数 | `mediaBuffering` 事件计数 | 下降 ≥30%（弱网场景） |
| 重缓冲时长占比 | 缓冲开始到结束累计 / 观看时长 | <1% |
| 掉帧率 | Windows `voDrops`/`decoderDrops`；移动端用重缓冲代理 | Windows 下降 ≥50% |
| 弹幕帧耗时 | 新增 2ms 预算埋点（超预算计数） | 超预算帧 <1% |
| 稳定性 | 崩溃 / ANR / 强制退出 | 0 |

## 5. 明确不做

- **不引入第二播放内核**（ExoPlayer / AVPlayer）：双栈维护成本远高于收益，且会分裂现有线路/看门狗逻辑。
- **不做每帧 Dart 回调读 mpv 属性**：现有 1s 采样足够，逐帧查询会反向拖慢主线程。
- **不默认自动降画质**：与“选啥就是什么流”冲突，只提供可选开关。
- **不为低延迟把 `cache-pause-wait` 压到 0.3s 以下**：弱网锯齿会更严重，延迟应由追帧解决。
