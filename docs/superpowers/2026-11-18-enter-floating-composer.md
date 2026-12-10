# 全平台 Enter 悬浮弹幕输入

## 目标与实现

- 非输入状态按 Enter 或小键盘 Enter，在应用窗口底部中央打开一个输入浮窗；自动聚焦。
- 输入框内 Enter 仍用于发送，中文输入法选字不误发；Esc 或点击空白关闭。重复打开请求不叠加浮窗。
- 四个平台复用同一个房间的草稿、表情目录、登录态及发送器，不重新加载官方网页或创建第二个认证连接。
- 输入区只保留输入框、表情和发送按钮，不再显示底部状态文字，也不保留原来的 24px 状态行。发送状态和失败信息通过悬停提示及无障碍朗读提供；成功且没有编辑新草稿时关闭，失败保留草稿。
- 切换房间或关闭发送面板时，移除浮窗及表情菜单；等浮窗完成销毁后才释放共享草稿，忽略旧发送结果。

实际修改：

- `E:/2/dart_simple_live-master/simple_live_app/lib/modules/live_room/api_danmaku_panel.dart:51`：共享状态及浮窗路由；`:101`：消费原有 Enter 请求；`:160`：清理生命周期。
- `E:/2/dart_simple_live-master/simple_live_app/lib/modules/live_room/danmaku_composer.dart:221`：浮窗复用准备接口并展示实时状态。
- 两个回归测试文件：`simple_live_app/test/api_danmaku_panel_test.dart`、`simple_live_app/test/official_danmaku_panel_test.dart`。

没有修改四个平台发送协议、播放、弹幕接收、Windows 直连设置和用户数据。

## 验证

1. 修改前四个平台的“Enter 打开悬浮输入”测试全部失败，证据 `C:/Temp/enter-float-red.log`。
2. 新增四个平台入口测试和房间切换清理测试，覆盖浮窗位置、焦点、共享草稿、只创建一个发送器、失败提示、成功关闭、Esc、重新打开、旧回调和表情菜单清理。
3. 全量应用测试：**583 通过，4 跳过**，`C:/Temp/enter-float-final-tests.log`。
4. 本次修改文件静态分析：**No issues found**，`C:/Temp/enter-float-analysis-final.log`。
5. 正式入口 Windows Release 构建成功，`C:/Temp/enter-float-build-final.log`；存在原有 CMake CMP0175 开发警告。
6. 安装包 54 个文件逐一与 Release 哈希一致。打包排除了构建过程中新增、指向本机绝对路径的开发用根目录 `native_assets.json`；正式 `data/flutter_assets/NativeAssetsManifest.json` 与原生 DLL 保留。

本轮未进行公开直播间实发、安装后人工 UI 验收或长期运行测试。四个平台自动化用同一个生产输入栏配合测试发送器，不据此声称重新完成平台实发验收。

## 交付与回滚

产物：`E:/2/dart_simple_live-master/dist/SimpleLive-2.0.25-enter-floating-20261118/`。保留应用版本 2.0.25，以 `enter-floating` 文件名区分本地功能更新包；未修改 GitHub 已发布的 tag25。

备份：`C:/Temp/simplelive-enter-float-before-20261118-175812`。增量源码包提供四个修改文件、修改前副本和回滚脚本。回滚只还原这四个文件，不 reset 仓库，不删除登录、收藏及历史；程序可换回上一版 tag25 安装包。
