# 参与贡献

> 文档导航：[项目总览 (README)](README.md) · [维护与接手指南](docs/维护与接手指南.md) · [技术实现说明](docs/实现说明.md) · [跨平台解决方案](docs/跨平台解决方案.md) · [服务器节点图说明](docs/服务器节点图说明.md) · [千星奇域版导读](genshin_ugc/README.md) · [安全策略](SECURITY.md)

欢迎提交问题反馈、文档修正和代码改进。提交前请先阅读 [LICENSE](LICENSE)（本项目按 **MITNC-1.0** 协议分发）与 [维护与接手指南](docs/维护与接手指南.md)。

## 反馈问题

请在 Issues 中说明：

- 问题发生在桌面版还是千星奇域版，以及对应的版本、关卡或工具。
- 复现步骤、预期结果和实际结果。
- 桌面版日志、报错信息或截图；涉及存档问题时请先移除账号信息、路径中的用户名等个人内容。

## 修改代码

1. 从 `main` 创建分支，改动尽量集中在一个问题内。
2. 桌面端代码位于 `src/`，当前仅在 **Windows 10/11 (x64) + Visual Studio 2022+（MSVC x64）** 环境下验证；**直接使用 Clang（含 `clang-cl`）或 GCC（含 MinGW-GCC / Linux GCC）构建可能出现选项不兼容、字符集/WinSDK 缺失或缺少 `-lpthread` 等编译/链接失败**。在 Windows 上运行：

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\build.ps1
   ```

   确认构建、Windows 下 286 项单元测试、6 关状态机与竞技场自检及 4000 场首领压测对照与确定性回放都通过（支持 `-BuildOnly` 与 `-Asan`）；涉及画面或 UI 改动时，请先创建输出目录再执行 `Start-Process -Wait .\build\dino_mario.exe -ArgumentList '--dump-screens','.\tmp_screens'` 与 `.\build\unit_tests.exe --dump .\tmp_screens` 核验全部 20 张 1080p 渲染结果（13 张界面 + 7 张实机）。

3. 千星版模块源码位于 `genshin_ugc/src/`。不要直接手改生成文件
   `genshin_ugc/dino_adventure_ugc.lua`；修改模块后运行：

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\genshin_ugc\build_ugc.ps1
   powershell -ExecutionPolicy Bypass -File .\genshin_ugc\build_ugc.ps1 -VerifyOnly
   ```

   同时提交模块改动和重新生成的脚本。

4. 涉及玩法、关卡、数值、首领 AI 或伤害规则时，请按 [维护与接手指南 · 双端同步变更矩阵](docs/维护与接手指南.md#四双端同步变更矩阵接手必看) 同步检查桌面端、千星端及对应测试，遵守两端的工程红线，并注明验证结果；界面或关卡改动请附截图。
5. 不要提交构建目录（`build/`、`build_asan/`）、本地临时草稿目录（`.tmp/`）、游戏运行存档、账号令牌、本机绝对路径或其他私有资料。新增第三方代码或素材时请注明来源与许可。

## 提交更改

在 Pull Request 或提交说明中写清改了什么、为什么改以及如何验证。提交贡献表示同意你的贡献以本项目使用的许可协议分发。
