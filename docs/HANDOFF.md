# 《序》开发交接

**接手基线 · v0.9.4+94 · Android ARM64 / Windows x64 · Flutter**

新会话先在含有 `pubspec.yaml` 和 `bridge/` 的仓库根目录执行下面的只读检查。若当前提交已经高于本文的版本，请根据 Git 记录、变更和实际源码更新判断。

```powershell
git status -sb
git log -5 --oneline --decorate
git diff --stat
git diff --cached --stat
Get-Content pubspec.yaml -Encoding utf8
```

阅读 [入口约定](../AGENTS.md)、[版本记录](../CHANGELOG.md) 及 [使用手册](USER_GUIDE.md) 的对应段落。初始快照由 v0.9.4 的源码交付包整理，旧版本无逐次提交记录。当前阶段的目标是稳定自用，先用真实反馈决定 v1.0 的范围。没有已承诺的下一版功能清单。

## 产品约定

| 入口 | 不应破坏的行为 |
| --- | --- |
| 任务 | 待办和 Markdown 目录分开。导入文档默认不产生待办，允许一文关联多项任务，删除待办保留关联原文。父子层级表示包含关系。支持宽松、引导、严格模式。 |
| 排布 | 新建待办、长期计划和跨期标记不会自动占用时段。一个任务可有多个时段，撤掉一次安排保留任务及其他时段。课程与聚餐等独立事件可以单独存在，不计入完成率。排程先预览再确认。 |
| 回顾 | 区分预计、安排和实际用时。专注按开始日统计。单次完成和重复打卡分开计数，打卡目标不等于安排次数。无日期的历史累计不可臆分到每天。 |
| 其他 | 保留设置、提醒、数据管理、学习资源与可选同步。Windows 提供本机 AI 授权，Android 提供今天组件。两端功能语义一致，操作布局可不同。 |

## 从一个问题找到代码

界面以 `lib/main.dart` 中的 `_ViewerState` 为中心，多个界面文件通过 Dart 的 `part of` 和扩展方法共享状态。沿用已有数据写入流程，避免另开一套存储。

| 改动 | 优先阅读 | 回归入口 |
| --- | --- | --- |
| 工作区、保存、恢复 | `lib/backup.dart`、`store.dart`、`safety.dart`、`continuity.dart` | `preview_test.dart`、`v70_test.dart` |
| 任务树、目录、编辑、附件 | `hub.dart`、`editor.dart`、`writing.dart`、`files.dart`、`attachments.dart`、`batch.dart` | `v40_test.dart`、`batch_test.dart`、`v904_test.dart` |
| 周表、课程、自动排程 | `planner.dart`、`schedule_forms.dart`、`ranges.dart`、`timetable.dart`、`actions.dart` | `calendar_test.dart`、`v50_test.dart` |
| 专注、统计、提醒 | `extras.dart`、`report.dart`、`review.dart`、`notices.dart`、`today.dart` | `v60_test.dart`、`v70_test.dart`、`v80_test.dart`、`v904_test.dart` |
| 手动交换和云同步 | `exchange.dart`、`exchange_ui.dart`、`dav.dart`、`cloud.dart`、`cloud_ui.dart` | `v90_test.dart`、`v901_test.dart`、`dav_*_test.dart`、`cloud_feasibility_test.dart` |
| Codex / MCP | `lib/agent.dart`、`lib/agent_ui.dart`、`bridge/bin/xu_agent.dart`、`bridge/lib/agent_{tools,pipe}.dart` | `agent_test.dart` |
| 平台能力 | `android/app/src/main/` 的 Manifest、资源和 Kotlin 目录下 MainActivity、AlertReceiver、TodayWidget，以及 `windows/runner/flutter_window.cpp` | 双端分别构建，另做真机和桌面验证 |

表中的 Dart 业务文件默认在 `lib/`，测试默认在 `test/`。两份 `pubspec.lock` 都应保留。

## 改数据之前

1. `Workspace.decode` 负责校验。业务载荷仍采用 `xu-0.4`，与应用版本号独立。旧版样例在 `assets/demo.json` 和 `test/fixtures/v03.json`。日期整数以 2026-12-14 周一为第 0 天，用 `dateOf`、`dayOf` 转换，时段起点为当天分钟数。不要把基准日当学期起点。
2. 交互通常由 `change` 或 `updatePlan` 进入 `LocalStore.commit`。先在 `Draft` 或候选副本中修改，校验和版本检查通过后事务写入。留意恢复点、专注状态、提醒刷新、云端待传标记和 Agent 授权失效。不要绕过当前工作区直接更新 SQLite。
3. `nodes` 是条目树，`slots` 的 `k` 分别用 0、1、2 表示独立事件、任务时段和课程。任务时段用 `tid` 关联。自动排程由 `propose` 计算，确认后 `applySchedule` 写入。重复目标 `goal`、每日 `counts` 与完成或跳过的 `log` 必须一起处理，兼容只有 log 的旧数据。附件以 Base64 保存在工作区，单件 2 MB，工作区 JSON 有约 2400 万字符限制。
4. 备份是明文，交换包按共同版本、跨设备标识和冲突选择合并。坚果云使用 `XuPlanner-v1`、清单和追加的压缩快照。前台核对可能延迟。云端未做端到端加密，也没有自动清理旧快照。恢复空间要验证同步暂停、重新核对及失效授权。测试使用临时库和模拟 DAV。
5. Windows 由 Codex 启动 stdio 桥接程序，桥接层经本机命名管道访问运行中的主应用。先查 `agent_status`，读取范围受授权限制。修改先 `preview_change` 再 `commit_change`，主应用逐笔确认。重试先查 `get_operation`。保留版本检查、幂等、冲突拒绝和精准撤销。授权与操作日志只留本机。路径变更可能需重新注册，不能擅自替用户授权。

<a id="build"></a>
## 构建与测试

已验证环境为 Flutter 3.50.3 stable、Dart 3.14.3。Windows 需要 Visual Studio 的桌面 C++ 工作负载和 Windows SDK。Android 需要 Android SDK 与兼容 JDK。首次拉取 Flutter、Gradle 与 SQLite 原生库需要网络或对应版本缓存。Git 忽略本地 SDK 配置和生成的 Gradle 启动文件，请从 Flutter 命令开始。

在仓库根目录用 PowerShell 运行，每一步失败先定位原因。

```powershell
flutter doctor -v
flutter pub get
Push-Location bridge
dart pub get
Pop-Location
flutter analyze --no-pub
flutter test --no-pub -r expanded
```

v0.9.4 初始公开准备快照的标准套件为 **118 项**。旧版含指定课表样本的回归共 121 项。额外 3 项取决于 `XU_TIMETABLE_SAMPLE`，断言绑定原始三页文字 PDF，不能随意代入其他课表。公开仓库不含该文件。默认测试无需个人账号或真机。

```powershell
flutter build windows --release --no-pub
Push-Location bridge
dart compile exe bin/xu_agent.dart -o ../build/xu_agent.exe
Pop-Location
Copy-Item -LiteralPath build/xu_agent.exe -Destination build/windows/x64/runner/Release/
flutter build apk --release --target-platform android-arm64 --no-pub
```

Windows 从 `build/windows/x64/runner/Release/` 取出 `xu_flutter.exe`、`xu_agent.exe`、`flutter_windows.dll`、`sqlite3.dll` 和整个 data 子目录，复制到独立文件夹并验证启动。排除含本机绝对路径的 `native_assets.json`。Android 产物为 `build/app/outputs/flutter-apk/app-release.apk`。当前 applicationId 是 `dev.xuplanner.xu_flutter.personal`，release 配置仍用本机调试签名。公开源码与正式发包是两项独立决定。正式发包前明确包名、签名保管、旧用户迁移、更新策略和第三方声明。

### 隔离验证

普通 Windows 启动会打开当前账号的个人库。需要截取测试周表时可使用以下例子，测试进程写入全新临时目录并自行退出。不要把已有个人库目录传给测试开关。

```powershell
$dir = Join-Path ([IO.Path]::GetTempPath()) ('xu-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir | Out-Null
$env:XU_TEST_DIR = $dir
try {
  $proc = Start-Process -FilePath (Resolve-Path 'build/windows/x64/runner/Release/xu_flutter.exe').Path -ArgumentList '--check-space','--v904' -PassThru -Wait -WindowStyle Hidden
  if ($proc.ExitCode -ne 0) { throw "Smoke test failed ($($proc.ExitCode))" }
  Get-Item (Join-Path $dir 'v904.png')
} finally {
  Remove-Item Env:XU_TEST_DIR -ErrorAction SilentlyContinue
}
```

## 后续优先级与交班

- **先验证稳定性。** 安卓锁屏与重启后通知、桌面组件跨日刷新、附件选择与另存、Windows 托盘提醒。使用专门测试空间验证坚果云双端离线编辑、恢复、冲突与重复同步。编译成功不代表上述场景已验收。
- **等待实际试用反馈。** 任务依赖、周表拖动、学习负荷上限、更多课表格式与 Obsidian 联动均为候选。曾比较过 NextTodo、WHPH、dayGLANCE、Daymark、StudyPlanner、Kairos 和 Dash Campus。调研不代表采用其源码或承诺迁移架构。
- **每次交付后** 更新本文件的基线与未验事项，记录版本变动及关键决定。列清本次实际执行的命令、失败项和下一步。涉及公开发布、第三方账号或个人数据，按当前用户的授权范围处理。
