# 观看期间原生访问冲突：现场调查（尚未确认根因）

## 用户现象

Windows 系统错误弹窗：`Exception Processing Message 0xc0000005 - Unexpected parameters`。只凭该错误码无法确定这次的故障模块，不能直接归因于网络、播放器或网页插件。

## 本轮实测

- 运行目标：用户正在使用的 SimpleLive，PID 29212，程序版本 2.0.25+24025。
- 磁盘校验：运行目录中的 Flutter 引擎、WebView 插件、media_kit 视频插件、connectivity 插件、`data/app.so` 均与当前 Release 构建 SHA256 一致。排除了这几项文件仍混用旧包的情况，不代表程序没有内存生命周期问题。
- 读取 Application 1000/1001 历史记录：最近可查到的同名程序访问冲突记录在 11 月 16 日及更早；多次故障地址是 `flutter_windows.dll+0x1551f`，另有一次 11 月 13 日 connectivity 插件异常。没有找到本次截图对应的新崩溃记录或现成转储。
- 对匹配引擎的本地 PDB 进行 DIA 符号解析：`0x1551f` 为 `FlutterDesktopMessengerSetCallback+0x26`，`flutter_windows.cc:444`。仓库先前记录已说明它对应退出时的回调释放问题；本轮没有将这条旧记录当作观看期间异常的根因。
- 18:52:52 起，对用户进程被动观察 180 秒，未捕获新的访问冲突。观察器正常分离，没有关闭用户进程，也没有吞掉异常。
- 独立验证观察器：临时测试进程主动产生空指针访问，观察器成功记录首次机会 `0xc0000005`、故障模块/RVA、线程栈及小型转储，随后分离。这个夹具只证明捕获工具可用，不是用户故障的复现。

## 当前结论及下一步

**首次调查结束时尚未复现本次故障，根因未确认，未修改生产代码。后续仅加入下述诊断记录，没有将其称为崩溃修复。**

已向用户询问最近报错的直播间链接，以便同房间复测。下一次需抓取该异常发生当时的指令地址、线程栈和模块版本，再建立针对实际调用路径的回归测试；不以降低画质、关闭弹窗或重复旧修复代替定位。

## 本地证据与工具

诊断工具和自测产物均位于 `C:/Temp/simplelive-crash-investigation-20261118/`，不进入安装包。真实进程的观察目录记录于 `C:/Temp/simplelive-crash-live-capture-path.txt`；该次观察没有生成异常转储。`observer-selftest/` 中的转储仅属于独立故障夹具。

所有内存转储只留在本机，未上传 GitHub 或其他服务。未更改系统代理、日志策略、WER 注册表、账号、收藏或历史。先前尚未提交的输入栏 UI 修改原样保留。

## 追加：自动记录现场的诊断版

用户反馈难以复现，并再次提供同类系统弹窗截图。再次查询最近四小时 Application 1000/1001，没有本次对应的新记录。运行中的程序 PID 25768；继续被动观察 120 秒，结果 `NO_ACCESS_VIOLATION during observation; detached`。没有捕获真实故障，不将旧 dump 或测试夹具当成此次现场。

### 最小源码改动

- 新增 `simple_live_app/windows/runner/native_crash_recorder.h/.cpp`：首次机会访问冲突记录器，进程内预创建工作线程，由工作线程保存小型 dump 和元数据；故障线程最多等待三秒，始终 `EXCEPTION_CONTINUE_SEARCH`，不吞异常或屏蔽系统错误弹窗。
- `main.cpp`：单实例检查完成、COM 初始化后、Flutter engine 创建前启动记录器；启动记录失败不阻止应用使用。
- `CMakeLists.txt`：加入源码和系统 `dbghelp.lib`，没有引入外部守护进程。
- 新增原生测试及可重复运行的 `windows/runner/test/test_native_crash_recorder.ps1`。

默认输出 `%LOCALAPPDATA%\com.xycz\simple_live_app\native_crashes`。每进程最多记录一次，目录已有五个 `.dmp` 时停止采集，不自动删除旧证据。首次机会异常可能最终被程序处理，生成 dump 不等于最终崩溃。仅记录版本、线程、异常地址等元数据，不主动记录凭据；但内存转储本身仍可能含进程中的私密数据，全部仅保存在本机，不自动上传、不打包。

### 验证结果

- 红测试：临时空实现运行真实 AV 夹具，退出码 9（缺少 dump）。
- 原生测试：真实 AV 的小型转储签名、异常代码、访问地址和故障线程 ID 均正确；原 SEH 处理器仍收到异常；重复 AV 限流。正常运行及非 AV 不生成 dump；无效输出路径不阻止异常传递；已有五份证据不新增、不覆盖。四组场景通过，MSVC `/W4 /WX` 编译通过。
- Flutter 全量测试：583 通过、4 跳过。Windows Release 构建成功；已有插件 CMake CMP0175 开发警告仍存在，没有扩展修改。
- 安装 payload 54 个文件逐一与 Release SHA256 匹配，排除开发机绝对路径文件 `native_assets.json`，保留正式 NativeAssetsManifest 及 QuickJS DLL。
- 用户当前观看进程未关闭、未替换。诊断版的真实直播长时间运行、此次间歇故障的现场捕获及修复均**未验证**；需要正常退出旧程序并启动诊断版后，自动记录才会生效。

### 本地交付与回滚

安装包及便携版：`dist/SimpleLive-2.0.25-native-diagnostic-20261118/`，版本仍为 2.0.25，没有覆盖 GitHub release/tag。

源码修改前备份的绝对路径保存在 `C:/Temp/simplelive-native-recorder-backup-path.txt`。恢复该目录下 `main.cpp` 和 `CMakeLists.txt` 后重新构建，即不再启用诊断；新文件可以保留但不参与构建。软件回滚使用上一个 `dist/SimpleLive-2.0.25-input-only-20261118/` 安装包，正常退出后安装，无须删除账号或配置目录。

工作线程及状态故意保留到进程结束，避免关闭时释放资源与异常捕获竞争。进程内 dump 在 loader lock 等异常现场仍可能写入失败或超时，不保证所有故障均可捕获，也没有用自动重试或吞异常掩盖这一限制。
