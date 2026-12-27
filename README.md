# 序 · XuPlanner

**把课程、待办和自己的时间放进一张周表。** 用于 Android 和 Windows 的个人计划工具，基于 Flutter 开发。当前版本 **v0.9.4**，仍在试用，欢迎用示例数据体验。

[使用手册](docs/USER_GUIDE.md) · [开发与交接](docs/HANDOFF.md) · [更新记录](CHANGELOG.md) · [参与贡献](CONTRIBUTING.md) · [MIT](LICENSE)

![示例周表。灰色斜纹标出过去的时间，红线标出现在，课程和个人安排各占自己的时段。](docs/week-example.png)

## 一周可以这样安排

1. **任务**　把一份 Markdown 复习提纲放进目录，挑出三项待办。可以设截止日、关联子任务，或给习惯设定每天两次打卡。
2. **排布**　导入支持的教务系统文字 PDF，核对周次与作息。将复习拆到两个空档，临时聚餐可以直接记成事件。自动排程会先展示建议，确认后才保存。
3. **回顾**　按日、周、月比较安排时间与实际投入，查看完成和打卡记录。
4. **其他**　调整提醒、导出备份、恢复历史版本，按需开启同步或 AI 接入。

## 先了解数据怎么保存

- 默认使用本地 SQLite，不需要注册。备份、手动交换和坚果云 WebDAV 同步各有不同用途。备份可含附件，云端快照未做端到端加密，请妥善保管。
- Windows 版可选用本机 MCP 连接 Codex。默认关闭，读取范围由使用者选择，每次写入在应用内确认。授权接口返回的信息可能交给外部模型处理。
- Android 提供「序 · 今天」桌面组件。当前课表解析只适配特定文字 PDF。设备提醒、组件刷新和云同步仍需在实际环境验证。

## 从源码开始

建议使用 Flutter 3.50.3 和 Dart 3.14.3。先准备对应平台的 Flutter 工具链。在项目根目录执行以下命令。普通测试不需要私有课表、坚果云账号或 Codex 授权。

```powershell
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
```

[双端构建和验证步骤](docs/HANDOFF.md#build) 包括单独编译 Windows MCP 桥接程序。Android 当前采用本地调试签名，仅供开发测试。换签名可能无法覆盖旧版，先备份再升级。

## 许可与来源

项目自身代码使用 [MIT 许可证](LICENSE)。平台工程基于 Flutter 模板，保留 [Flutter 许可声明](docs/FLUTTER-LICENSE.txt)。第三方依赖分别遵循各自许可，分发构建产物时请另行核对声明。同步与 Agent 交互思路参考了 [NextTodo](https://github.com/JunieXD/NextTodo)。
