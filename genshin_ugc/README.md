# 🦕 小恐龙大冒险 · 原神「千星奇域」UGC 移植版

本目录包含《小恐龙大冒险》的 **原神「千星奇域」客户端 UI 脚本（Lua 5.3）** 完整源码、单文件成品与静态合规校验构建脚本。

---

## 一、目录与模块化源码结构

- **`dino_adventure_ugc.lua`**：开箱即用的单文件成品客户端脚本（直接映射到千星沙箱挂载至全屏容器，由 `build_ugc.ps1` 自动合并生成；禁止手工直接修改成品）。
- **`build_ugc.ps1`**：将 `src/` 下 9 个模块按顺序合并生成 `dino_adventure_ugc.lua`（UTF-8 无 BOM），并执行 Lua 5.3 语法、顶层/函数局部变量上限（`< 200`）、官方 `mhtakr07vej4` API 白名单、控件池绝对理论上限（`≤ 10,000`）与中文点阵字库实时峰值校验；支持 `-VerifyOnly` 校验当前成品与源码逐字节一致。
- **`src/`**（9 个模块化源码文件，与 `build_ugc.ps1` 的 `$modules` 顺序严格一致）：
  1. `01_config_api.lua`：全局配置、客户端控件模板 ID（`TEXT_PREFAB_ID=1073741847` / `RECT_PREFAB_ID=1073741854` / `CLICK_PREFAB_ID=1073741850`）、控件池上限、13 套内置 2D 音效 ID、7 首分关卡 BGM ID 与精确秒数表、通用工具函数、角色/配色定义与固定简体中文文本表
  2. `02_levels_data.lua`：内嵌全部 6 大关卡原始地图数据（与仓库根目录 `levels/level1..6*.txt` 逐字节一致，零外部文件 IO）
  3. `03_tilemap_loader.lua`：关卡文本解析（含行列/实体/元数据边界校验）、动态机关（开关、门、水阀、3-SAT / 子集和永久锁开、延迟踏板）与 64 位宝石位图
  4. `04_entities_physics.lua`：固定 60Hz 角色、敌人、载具、追逐巨轮与尖刺接触面物理系统
  5. `05_boss_ai.lua`：第 6 关 3 阶段混合神经 AI 霸王龙首领（量化 `int8` `9×7×4` 深度可分离卷积 + `16` 维 Micro-GRU + 12 粗拍单招/联合连招推演 + 3 阶段地形演变）
  6. `05a_cjk_font.lua`：570 字预编译 2D 合并笔画中文点阵字库（作为 `F8` 兜底渲染模式，零外部字体依赖，覆盖全部 UI 与终章鸣谢字符）
  7. `06_ui_renderer.lua`：独占全屏与按屏比动态扩视距渲染器（`480×270` 基准，最高 `880×420`）、6 页暗色极简 UI（含真实实机关卡预览、4 页互动实机指南、终章过关 CG/统计/暗边渐隐滚动鸣谢与顶部三胶囊 HUD）、多层视差远景与不透明水体/水栅栏/干水池、原生高清中文（默认 `TEXT_RENDER_MODE = "native"`）与点阵双模渲染、`2400` 世界矩形池（含 `BG_SLOT_RESERVE = 64` 固定背景前缀槽 + `120` 恐龙/首领硬性预留槽）、`F9` 地形细节切换与手机半透明无摇杆按键视觉层
  8. `07_input_audio_net.lua`：键鼠 / 手柄 / 手机多点触控（支持 `Mobile` 纯触屏锁定与 `MobileController` 热切换、长按冲刺与 `[锁冲]`、脉冲键去重、共享根节点安全解绑）、2D 音效防叠音播放与服务器信号桥（`DinoStageClear` / `DinoExitGame` / `DinoStageBgm` / 可选跨局云存档信号）
  9. `08_game_main.lua`：游戏主状态机、6 页暗色极简菜单、4 页互动实机指南、第 6 关纯代码过关 CG（霸王龙闪烁爆裂消散 + 三恐龙破晓重聚烟花）/ 冒险总统计 / 滚动鸣谢（按住加速、滚完自动停在终章谢幕按钮）、首领头冠绿灯踩踏破防（非绿灯踩踏伤玩家）、水下开关单次锁存（`headBonkLatched`）、预构建菜单点击回调与千星奇域客户端脚本生命周期入口（`OnInit` / `OnStart` / `OnEnable` / `OnDisable` / `OnUpdate` / `OnDestroy`）

---

## 二、当前核心配置速查（以 `src/01_config_api.lua` 为准）

| 配置项 | 当前代码值 | 说明 |
| :--- | :--- | :--- |
| `TEXT_PREFAB_ID` | `1073741847` | 文本框模板（`ClientUITextBoxControl`） |
| `RECT_PREFAB_ID` | `1073741854` | 纯白直角图片模板（`ClientUIImageControl`，`基础形状 100001`，`#FFFFFF` 100%，`基础`，关遮罩与羽化） |
| `CLICK_PREFAB_ID` | `1073741850` | 光标检测区域模板（`ClientUICursorEventAreaControl`，支持手机多指同按） |
| `TEXT_RENDER_MODE` | `"native"` | 默认原生高清中文；局内按 **`F8`** 可实时热切点阵字库兜底 |
| `TERRAIN_DETAIL_AUTO` | `true` | PC 端与第 6 关默认档位 `2`（极致原版细节），手机端大关卡默认 `1`（均衡高帧率）；按 **`F9`** 随时切换 |
| 控件池上限校验 | `HardCeiling = 9909 / 10000` | `WORLD_RECTS=2400`（含 `64` 固定背景前缀槽 + `120` 恐龙/首领预留槽）、`WORLD_TEXTS=32`、`UI_RECTS=240`、`UI_TEXTS=4200`、`CLICK_AREAS=12`、`SIGN=1050`、`TOUCH=16×120`；实测峰值 `7862/10000`（`MaxFnLocals=124/200`） |
| 快捷键（PC） | `P`/`退格`、`R`、`H`、`F5`、`F7`、`F8`、`F9` | 固定简体中文（无语言切换键）；`Esc` 归原神系统菜单；`F7` 仅在 PC/手柄端切换触控叠层预览（手机纯触屏永久锁开） |
| 服务器信号 | `ENABLE_SERVER_SIGNALS = true` | 已启用 `DinoStageClear`、`DinoExitGame`、`DinoStageBgm(bgmId, endSec)` 与下行 `DinoServerCmd`；`ENABLE_CLOUD_SAVE_SIGNALS` 默认 `false` |

---

## 三、重新构建与校验命令

在仓库根目录执行：

```powershell
# 合并 src/ 9 个模块生成 dino_adventure_ugc.lua 并执行全量静态合规校验
powershell -ExecutionPolicy Bypass -File .\genshin_ugc\build_ugc.ps1

# 仅校验现有产物是否与 src/ 源码逐字节一致并满足所有千星奇域规范
powershell -ExecutionPolicy Bypass -File .\genshin_ugc\build_ugc.ps1 -VerifyOnly
```
