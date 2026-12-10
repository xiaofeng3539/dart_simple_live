# Windows GraphicsCapture 回调失效调查与修正

## 已确认的现场

- 2026-11-18 本地 22:19:04 记录到原生 first-chance `0xc0000005`，读取地址为零；first-chance 本身不表示进程必然退出。
- 故障模块 `GraphicsCapture.dll+0xf065`，指令 `mov rax, [rcx]`，`rcx=0`，前一阶段结果寄存器为 `0x80010012`（`RPC_E_SERVER_DIED_DNE`）。
- 本机模块和 dump 中的时间戳、映像大小匹配；GraphicsCapture PDB 的 GUID/age 来自该 DLL 的 CodeView 记录并从 Microsoft 符号服务获取。
- 按 x64 `.pdata`/unwind 信息和异常线程 CONTEXT 使用 `RtlVirtualUnwind` 展开，而非把栈上所有模块地址当作调用栈。

关键调用链（由内向外）：

1. `TypedEventHandler<Direct3D11CaptureFramePool, IInspectable>::operator()+0x15`
2. GraphicsCapture 内部委托包装器 `Invoke+0x54`
3. GraphicsCapture 事件分发 `impl::invoke` / `event::operator()`
4. `Direct3D11CaptureFramePool::FirePresentEvent+0x62`
5. coremessaging / user32 消息分发
6. 应用消息循环

实际展开的调用链没有 EmbeddedBrowserWebView 帧。此前栈扫描出现该模块的地址，只是候选地址，不能作为它直接调用故障函数的证据。

## 故障机制与修正范围

GraphicsCapture 的事件包装器解析其保存的委托引用后调用回调；现场为空的正是这个委托。插件原有 `WRL::Callback<Handler>` 是 apartment-bound 委托，COM 环境失效时可能断连。独立 COM 测试复用了原有回调构造模式，释放创建者的 STA 后调用返回 **同一 `0x80010012`**。

修正不屏蔽异常、不禁用图形捕获、不更换播放器输出，也不关闭硬件加速：

- 帧通知和捕获对象关闭通知使用带 `FtmBase` 的 agile 委托，解除对回调创建者 COM 代理的依赖。
- 仍使用 `CreateCaptureFramePool`，不切换 `CreateFreeThreaded`；真实捕获测试检查帧通知仍在创建它的平台线程运行。
- 每轮捕获持有独立弱生命周期标记。停止时先失效，再移除回调及关闭资源；已经复制的延迟通知不再访问旧 bridge，也不会误操作重启后的新 pool。
- 失败启动也执行清理，不再由 `is_running_` 决定是否释放已经创建的 pool/session。关闭 session 后显式关闭 pool，并释放保存的旧帧。

**尚未确认：**现场第一次 COM 环境为何失效。小型转储不足以恢复先前所有 COM 初始化/释放历史。回调断连已复现；原截图的系统弹窗尚未在独立夹具中稳定复现，不能把机制测试等同于该弹窗的端到端复现。

## 验证

原生入口：`simple_live_app/packages/flutter_inappwebview_windows/windows/test/test_capture_lifecycle.ps1`。

- 旧实现负对照：释放回调创建者 STA 后得到 `0x80010012`，按预期失败。
- 使用生产代码的新委托：同一条件下可解析并调用；所有者生命周期失效后延迟通知不执行用户回调。
- 额外执行上述新委托测试 30 轮通过。
- 真实 D3D / GraphicsCapture：20 次 bridge 创建销毁、40 次启动停止；每次启动必须收到真实帧，每次停止必须无后续用户回调；重复 Start/Stop、启动未完成的清理均覆盖。
- Windows Release 编译通过。
- Flutter 测试：603 通过、4 跳过。
- 未执行新包的四平台长时间观看、登录网页、弹幕实发验收。未停止或替换用户当前正在运行的旧程序。

测试仅生成本地色块纹理，不使用账号、直播弹幕或网络。用户 dump 只留在本机，不随包分发。

## 文件与回滚

生产文件：插件 `capture_event_handler.h`、`texture_bridge.h/.cc`、`windows/CMakeLists.txt`。
测试文件：`capture_event_handler_test.cpp`、`capture_lifecycle_test.cpp`、`test_capture_lifecycle.ps1`。

修改前源码备份位置记录在 `C:/Temp/simplelive-capture-backup-path.txt`。恢复备份中的 `texture_bridge.h/.cc` 和 `CMakeLists.txt`，移除本次新增头文件及测试，重新编译即可撤销本次修正；不要对整个工作区执行重置，其他未提交改动不属于本次修正。

程序回滚可使用上一份 auto-match Windows 安装包。未更改账号、收藏、历史或 WebView 登录目录。
