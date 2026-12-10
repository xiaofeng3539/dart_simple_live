# 只保留弹幕输入栏

按截图移除四个平台共同输入栏和 Enter 悬浮窗下方的常驻状态文字及 24px 占位。保留输入框、表情按钮和发送按钮；发送进度仍在按钮上显示，状态和失败原因改为悬停提示与无障碍朗读。

只改共同 UI，不改平台认证、发送协议、真实结果校验、重复提交保护或草稿逻辑。

## 验证

- 四个平台的“无底部状态行”回归测试，修改前均因输入栏多出 24px 而失败：`C:/Temp/input-only-red.log`。
- 修改后验证输入栏和浮窗无常驻状态 Text、无额外状态行；失败内容可通过 Tooltip 获取，草稿保留。
- 全量应用测试日志：`C:/Temp/input-only-full-tests.log`。
- 修改文件静态分析：`C:/Temp/input-only-analysis.log`，No issues found。
- 正式 Windows Release 构建日志：`C:/Temp/input-only-build.log`。
- 本轮未做公开直播间实发或安装版人工验收。

## 交付与回滚

输出目录：`E:/2/dart_simple_live-master/dist/SimpleLive-2.0.25-input-only-20261118`。本地更新包保留 2.0.25 版本号；未覆盖 GitHub tag25。

修改前备份：`C:/Temp/simplelive-input-only-before-20261118-181020`。只还原备份中的两个 UI 文件及对应测试文件即可撤回本轮调整，不修改账号、收藏、历史和已发布版本。
