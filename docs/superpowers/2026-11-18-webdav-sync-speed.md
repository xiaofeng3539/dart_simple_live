# WebDAV 上传、下载提速

## 范围与验收

仅优化截图中的 WebDAV 同步。保留上传时云端优先、下载时本机优先的只补充语义，保留关注字段、标签、顺序、未知文件、校验和并发防覆盖；不改备份格式、账号、代理及其他功能。

1. 先用本地 HTTP WebDAV 夹具重现串行等待和无变化重复上传，记录基线。
2. 增量读取最多四路并行；按原有不可变文件名顺序合并，不能按网络返回顺序合并。
3. 完整读取、SHA256/CRC 校验并合并后，若云端已包含本机所有内容，跳过 PUT。
4. 跑专项、全量测试、分析并构建 Windows；实际用户网盘速度单独注明未验证。

## 已确认慢点

`webdav_client.dart` 以前串行 GET 每一个已提交的历史增量，上传合并与下载均受影响。每份增量又是完整合并快照；没有新增内容时也重复 PUT，无 ETag 服务会继续增加增量文件，令后续同步越来越慢。

本地夹具包含八份增量，每个 GET 延迟 120–155ms。生产改动前测试真实经过 `DAVClient.backup/recovery`：下载 1287ms，上传合并 1347ms，增量 GET 峰值均为 1。并行验收失败；强/无 ETag 两个无变化上传测试也因仍然 PUT 而失败。

## 改动

- `simple_live_app/lib/modules/sync/remote_sync/webdav/webdav_client.dart`：最多四份 ZIP 一批下载、哈希校验、解码；`Future.wait` 保持输入顺序，整批完成后才有序合并，失败等待同批请求结束，不启动下一批或写新备份。峰值在途工作量从一份增至四份 ZIP，不无限并发。
- 同文件：比较解码后的文件内容与文件类型，忽略 ZIP 时间戳和压缩元数据。完整校验后无变化则不 PUT，不在弱/无 ETag 服务上继续制造重复快照。使用项目已有 `collection` 依赖，没有新增包或缓存凭据。
- `simple_live_app/test/webdav_no_etag_test.dart`：新增五项测试，验证上传/下载并行上限及乱序响应下合并优先级、损坏批次拒绝提交、强/无 ETag 无变化时零 PUT。原上传失败测试改成确实有新增数据，以确保仍执行并验证 HTTP 507。

没有删除、压缩归并或重命名旧云端增量。无 CAS 服务擅自清理可能丢失其他设备贡献，因此旧增量数量仍会影响读取总量；此次避免无变化时继续增长。网络总字节量没有因并行下载而减少，不保证突破网盘带宽或服务端限速。

## 验证

同一本地延迟夹具优化后：下载 413ms，上传合并（含新快照上传/回读/提交）514ms，增量 GET 峰值 4；分别约为原耗时的 32% 和 38%。这是本地受控测试，不是用户网盘实测速率。

- WebDAV 五个测试文件：52 通过，覆盖 ETag 竞争、无/弱 ETag、目录顺序、重定向凭据隔离、损坏数据、错误响应、恢复幂等、失败后重试及重启恢复。
- Flutter 全量：588 通过、4 跳过。
- 修改文件分析：No issues found。
- Windows Release 编译成功。原插件 CMP0175 开发警告仍存在，未扩大修改范围。
- 用户真实 WebDAV 上传/下载耗时与已安装软件新版本运行：未验证。未读取用户密码、主动同步用户网盘或替换正在运行的软件。

重复专项验证（在 `simple_live_app` 目录）：

```powershell
& C:/Temp/simple_live_flutter_sdk/bin/flutter.bat test test/webdav_no_etag_test.dart test/webdav_merge_upload_test.dart test/webdav_redirect_test.dart test/webdav_download_merge_test.dart test/webdav_restore_retry_test.dart
```

日志留在本机 `C:/Temp/webdav-speed-red.log`、`webdav-noop-red.log`、`webdav-speed-verified.log`、`webdav-speed-full-tests.log`、`webdav-speed-analysis.log`、`webdav-speed-windows-build.log`。

## 交付与回滚

`dist/SimpleLive-2.0.25-webdav-speed-20261118/`：安装包、便携版和此次两个源码文件的改动包。包含之前已完成的输入栏及本地异常记录功能，没有宣称解决未定位的原生间歇崩溃；没有修改 GitHub tag/release。

改动前两个文件备份目录的绝对路径保存在 `C:/Temp/simplelive-webdav-speed-backup-path.txt`。恢复其中 `webdav_client.dart` 与 `webdav_no_etag_test.dart` 到原路径，再构建即可回滚此次源码。软件可正常退出后重新安装上一个 native-diagnostic 本地包，不删除配置、账号或云端文件。
