# 参与贡献

欢迎提交问题反馈、文档修正和代码改进。提交前请先阅读 [LICENSE](LICENSE)，本项目按 MITNC-1.0 协议分发。

## 反馈问题

请在 Issues 中说明：

- 问题发生在桌面版还是千星奇域版，以及对应的版本、关卡或工具。
- 复现步骤、预期结果和实际结果。
- 桌面版日志、报错信息或截图；涉及存档问题时请先移除账号信息、路径中的用户名等个人内容。

## 修改代码

1. 从 `main` 创建分支，改动尽量集中在一个问题内。
2. 桌面端代码位于 `src/`。在 Windows 上运行：

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\build.ps1
   ```

   确认构建、单元测试、关卡检查和首领模拟都通过。

3. 千星版模块源码位于 `genshin_ugc/src/`。不要直接手改生成文件
   `genshin_ugc/dino_adventure_ugc.lua`；修改模块后运行：

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\genshin_ugc\build_ugc.ps1
   powershell -ExecutionPolicy Bypass -File .\genshin_ugc\build_ugc.ps1 -VerifyOnly
   ```

   同时提交模块改动和重新生成的脚本。

4. 涉及玩法、数值或伤害规则时，请同步检查桌面端、千星端及对应测试，注明验证结果；界面或关卡改动请附截图。
5. 不要提交构建目录、游戏运行存档、账号令牌、本机绝对路径或其他私有资料。新增第三方代码或素材时请注明来源与许可。

## 提交更改

在 Pull Request 或提交说明中写清改了什么、为什么改以及如何验证。提交贡献表示同意你的贡献以本项目使用的许可协议分发。
