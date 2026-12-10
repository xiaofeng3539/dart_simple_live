# 直播间分享空白修正

## 定位

虎牙、抖音、哔哩哔哩、斗鱼共用 `LiveRoomController.share()`。旧实现只提供 `ShareParams.uri`，没有 title、subject 或 text。

核对本项目锁定的 `share_plus 12.0.2` Windows 实现：DataRequested 回调必须设置 DataPackage 的非空标题，其回退顺序为 title → subject → text。URI 不参与标题回退，因此旧调用最终写入空标题。这是应用侧明确违反 Windows 分享参数要求的共用缺陷，与四个平台各自的直播/弹幕接口无关。

## 修改

- 共用入口改为非空 title/subject，分享文本为直播标题和对应直播间 URL。
- 标题为空时使用主播名称，再回退到平台直播间名称。
- 不同时传 text 和 uri，遵守当前 share_plus 参数校验。
- 只接受有主机名的 HTTP(S) 链接，空链接、非网页协议在应用内说明原因。
- 等待分享调用并捕获异常，提示可使用已有“复制链接”功能；不把打开系统面板或 unavailable 结果说成发送成功。
- 不修改系统设置、账号、原有复制链接功能或任何平台的弹幕/播放逻辑。不修改全局 Pub 缓存。

## 测试

`simple_live_app/test/room_share_test.dart` 使用真实控制器和实际 share_plus MethodChannel 序列化，截获到达原生边界的参数，不是另写的分享逻辑。

- 修正前：四个平台 × 正常/空标题的 8 个用例都因原生参数缺失标题而失败；未加载详情用例通过。
- 修正后：13 个专项用例通过，覆盖四个平台、空标题、链接、未加载详情、无效链接、系统调用异常提示。
- 全量：618 通过、4 跳过。

## 验证边界

上述测试证明传入系统的分享数据符合本版本插件要求，不代表某个接收应用已经收到内容。新包在真实 Windows 系统面板、安卓接收应用中的端到端分享尚未验证；Windows 可显示哪些目标还取决于系统已注册的分享接收应用。没有承诺恢复不存在的接收应用，也没有声称第三方已接收。

修改前控制器备份的位置记录在 `C:/Temp/simplelive-room-share-backup-path.txt`；恢复该备份中的控制器并重新构建可回滚本次代码修改。不要重置整个工作区，其余本地修改不属于本次分享修正。

## 后续实际复现与电脑版内置分享（2026-11-19）

实际确认用户运行的程序与上一轮构建的 app.so 哈希一致，但点击分享仍显示“我们无法为你显示所有共享方法”。因此，非空标题修正只解决了参数缺陷，并未修复该机器上的系统分享面板故障。

独立 Win32/WinRT GUI 测试程序绕开 Flutter 和 share_plus，传入非空标题和纯文本链接，实际仍出现相同空白面板；初始化、获取窗口分享接口、DataRequested、Title、SetText 等 HRESULT 均为 0。当前证据不足以认定 Windows 分享宿主故障的具体原因。

按用户确认方案，仅 Windows 默认改用内置 RoomShareDialog：显示直播间链接、二维码，复制链接或标题加链接；保留主动调用的可选系统分享。手机仍使用原系统分享。共用控制器验证链接、阻止重复叠窗；剪贴板写入成功后才提示复制成功，失败保留可选择链接。不修改播放、弹幕、账号或系统设置。

验证记录：
- 分享专项：19 项通过（本轮重新执行，包含四平台 Windows 内置分享和原有分享用例）。
- 本轮重跑日志：C:/Temp/simplelive-desktop-share-final-test.log。
- 前一执行阶段全量测试：624 通过、4 跳过；日志 C:/Temp/simplelive-desktop-share-all-tests.log。
- Windows Release 编译成功；日志 C:/Temp/simplelive-desktop-share-windows-build.log。
- 发行载荷 54 个文件逐一与 Release 哈希一致；排除开发用根 native_assets.json。
- 安装包内嵌载荷与打包输入 ZIP 的 SHA256 一致。
- 用户最终要求直接出包自行测试：新版实际窗口、系统剪贴板端到端、手机扫码、安装器运行未验证；未向联系人分享。

回滚：关闭应用后运行此前保存的旧便携版，不删除用户数据。本次改动前的控制器备份位置记录于 C:/Temp/simplelive-desktop-share-backup-path.txt。源码回滚只恢复该控制器备份并移除本次新增的 room_share_dialog.dart 和 desktop_room_share_test.dart，再重新编译；不要整体重置仓库。