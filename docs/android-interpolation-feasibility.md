# Android RIFE 插帧可行性调查

日期：2026-11-10。状态：技术调查与隔离探针；不是正式播放器功能验收。

## 范围与门禁

用户选定 Android 优先、1080P60→120，保留 Flutter/media_kit/mpv，不改 Windows、4K 或无关代码。
工作区有此前任务的未提交修改，本次仅新增隔离实验目录及文档，提交时只包含本次文件。

顺序：接入调查 → 独立验证 → 评估数据 → 通过后的正式规格及任务 → 正式集成 → 双轴审查。
推理微基准不等于包含取流、解码、调度、音频和实际呈现的独立播放器验证。
推理微基准通过，只解锁完整播放原型；失败则先分析实现瓶颈，不能推断所有模型和零拷贝方案均不可行。

## 已查明的现有链路

- app 使用 media_kit，解析到本地版本1.2.6；media_kit_video 为2.0.1；Android原生库包为1.3.8。
- `simple_live_app/lib/main.dart:47` 初始化 MediaKit。
- `simple_live_app/lib/modules/live_room/player/player_controller.dart:68-69` 设置 interpolation=no、video-sync=audio。
- 同文件视频控制器支持自定义 vo/hwdec、mediacodec_embed 兼容路径及默认硬解。
- media_kit_video 2.0.1 的 `android/.../VideoOutput.java:55` 创建 Flutter SurfaceProducer，持有 Android Surface。
- 对应 `lib/src/video_controller/android_video_controller/real.dart` 的 widListener 将 Surface 指针设置为 mpv 的 wid；Android默认 vo=gpu、hwdec=auto-safe（真机启用硬解时）。
- 当前调用路径并未向业务 Dart 层暴露可供 RIFE 消费的逐帧 RGB/Vulkan 图像接口。元数据和截图接口不等于实时逐帧处理接口。
- 正式视频仍在 libmpv/MediaCodec/GPU/Surface 的原生路径中；不能以 Dart 定时截图替代实时管线。
- native_refresh_controller 及 MainActivity 当前只观察刷新率，不在进出房间时切换物理显示模式。

以上依赖源码位于本地 pub 缓存，可通过 `.dart_tool/package_config.json` 重定位。未修改缓存或正式播放器。

## 上游依据

- RIFE: https://github.com/nihui/rife-ncnn-vulkan/tree/a7532fc3f9f8f008cd6eecd6f2ffe2a9698e0cf7
- ncnn 固定gitlink：b4ba207c18d3103d6df890c0e3a97b469b196b26。
- RIFE 的 src/rife.h 定义 RIFE/load/process；v4模型只需 flownet.param、flownet.bin。
- src/main.cpp 与 rife.cpp 的接口以packed RGB uint8图像为边界，不是 Android Surface 或外部 Vulkan image。
- process 内存在上传、推理、下载及 submit_and_wait；原样复用不是零拷贝。
- src/CMakeLists.txt 原有构建目标是桌面CLI。本探针只编译rife.cpp、warp.cpp及shader，排除桌面main与webp。
- shader通过生成的头文件及ncnn在线SPIR-V编译使用，需启用NCNN_VULKAN与NCNN_VULKAN_ONLINE_SPIRV。
- mpv插值说明：https://github.com/mpv-player/mpv/blob/master/DOCS/man/options.rst 。时间轴卷积滤波不是RIFE运动估计。

## 拷贝与最小接入方案

独立探针：两张RGBA位图 → CPU RGB打包（两次输入转换）→ RIFE内部CPU/GPU边界上传 → GPU推理 → 下载 → CPU RGBA写回。
RIFE内部可以复用或重排传输资源；具体驱动级拷贝次数需GPU分析器确认，不声称固定物理拷贝次数或零拷贝。
Java视频输入仅解码相邻两帧作为推理样本；并非连续视频输出，不测呈现FPS。

正式集成候选：在原生层接管可读解码图像与输出调度，保留现有音频及房间业务；或修改/扩展mpv视频处理路径以插入RIFE。
两者均需验证PTS传播、与音频时钟同步、缓冲上限、Surface销毁重建及GPU资源归属。
Vulkan与解码/渲染共享Android硬件缓冲是待验证优化，不是当前上游已提供的能力。
在完整原型通过前，不fork重构播放器，不启用正式插帧开关。

## 设备与建议验收门槛

本次连接设备：vivo V2403A、SM8650、Android16、arm64-v8a。系统报告当前约120Hz，支持60/72/90/120/144Hz模式。
设备信息不包含序列号。系统支持高刷新率不证明应用持续按该频率呈现。

建议门槛（待完整原型和用户最终确认）：
- 输入1920×1080，实际PTS约60fps；输出120个不同帧/秒，不将重复显示计入。
- 原始推理分辨率1920×1080；如降低，单独标注输入、推理、输出尺寸。
- 生成60帧/秒的必要平均吞吐预算16.67ms；探针额外以P95≤16.67ms作保守筛选，不是数学上的充分或必需判据。
- 完整原型稳定20分钟，分别记录有效呈现、生成帧过期/丢弃、原始帧丢弃、热状态及功耗条件。
- 建议新增延迟P95≤50ms、音画偏差绝对值P95≤40ms；必须与关闭插帧的同条件基线比较。
- 建议120Hz设备有效呈现≥118fps且无持续队列增长；测量手段不足时记未验证，不用提交FPS替代。
- 检查文字、血条、小地图、遮挡、镜头切换及快速运动；明显重影/变形须记录，不能仅凭吞吐通过。
- 不支持、初始化失败或持续过载时回退原生播放；不影响正式播放器现有行为。

## 许可与未确认项目

RIFE仓库标注MIT，ncnn为BSD-3-Clause；glslang另含其自身及第三方声明，交付APK需随附完整相应许可。
模型文件来自固定RIFE仓库检出，但顶层MIT标注不替代模型训练来源与权重再分发依据的专项核对；正式发布前仍需确认。
HDR/广色域、protected content、零拷贝外部纹理、直播源真实60fps、音频时钟接入均未通过该推理探针验证。
模型load实现不会完整传播所有底层错误，存在崩溃或无效输出风险；真实输出正确性需另测，加载成功不等于模型正确。
