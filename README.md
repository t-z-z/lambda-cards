# Lambda Cards

一个用 **Godot 4.8** 制作的 2D 函数式卡牌对战游戏：手牌按**二叉树**组织，节点是函数原子与组合子，**中序遍历**即最终表达式。

![Godot](https://img.shields.io/badge/Godot-4.8-478cbf?logo=godotengine&logoColor=white)
![Language](https://img.shields.io/badge/language-GDScript-355570)

## 玩法

你的每张卡牌都是一个「函数」，被求值后产生伤害、护甲、治疗、抽牌或体力效果。把卡牌挂成表达式树来组合它们：

- **原子**：无需参数，自身即可求值（如 `脉冲`、`壁垒`、`余烬`、`愈合`）。
- **一元牌**：需要一个参数，例如 `双重(脉冲)` → 造成 6 点伤害。
- **二元牌**：需要左右两个参数，例如 `组合`、`共振`、`提炼`、`乘法`。

打出一张牌只消耗这张牌本身，参数牌不会被消耗。每回合开始护甲清零、体力回满并抽 2 张牌，手牌上限 9 张。每回合围绕体力管理树结构：

| 操作 | 体力消耗 |
| --- | --- |
| 旋转节点（左旋 / 右旋，保持中序表达式不变、改变树形以满足参数槽位） | 1 |
| 拖动卡牌到另一张牌上（整棵子树互换）或拖到缺参数槽位（子树补位） | 4 |

另有两种规则模式，**默认使用取模模式**：

- **取模模式（默认）**：血量上限 2–99（模数至少为 2）。一张牌结算时先合并全部伤害，扣除目标护甲后对目标血量上限取模；余数为 0 即击破，否则余数成为新生命，溢出伤害绕回而非直接击杀。治疗同样对自身血量上限取模回绕，余数为 0 时视为满血（上限本身）。
- **有限模式**：血量上限 1–99。生命降至 0 落败。

规则模式只能在顶栏「重开」弹窗中选择切换，点击「有限模式」或「取模模式」会立即重新开始对局。

对手「柯里化幽灵」由 AI 驱动，支持启发式决策与当前回合最优解搜索（`ai_optimal.gd`）。

## 卡牌一览

| 卡牌 | 类型 | 费用 | 效果 |
| --- | --- | --- | --- |
| 脉冲 PULSE | 原子 | 1 | 造成 3 点伤害 |
| 壁垒 AEGIS | 原子 | 1 | 获得 5 点护甲 |
| 余烬 EMBER | 原子 | 0 | 抽 1 张牌，回复 1 点体力 |
| 愈合 MEND | 原子 | 1 | 回复 4 点生命 |
| 法刃 BLADE | 一元 | 2 | 不触发参数，造成「参数数值 × 2」伤害 |
| 镜盾 WARD | 一元 | 1 | 不触发参数，获得「参数数值 × 2」护甲 |
| 双重 TWICE | 一元 | 2 | 将参数触发 2 次 |
| 回响 ECHO | 一元 | 1 | 触发参数，并使其伤害、护甲、治疗各 +2 |
| 乘法 MUL | 二元 | 2 | 左右参数同类型效果数值相乘，只保留共有类型；没有共有类型则无效果 |
| 组合 COMPOSE | 二元 | 1 | 先触发右参数，再触发左参数 |
| 共振 BURST | 二元 | 2 | 触发左参数 1 次、右参数 2 次 |
| 提炼 SIPHON | 二元 | 1 | 造成「左值」伤害、获得「右值」护甲，不触发原有效果 |

## 操作

| 操作 | 说明 |
| --- | --- |
| 单击卡牌 | 选中并预览求值结果 |
| 双击 / `Enter` | 打出选中牌 |
| 拖动卡牌 | 子树交换 / 补参数（4 体力） |
| 拖动空白处 | 平移手牌视图，右上角房子图标复位 |
| `Q` / `E` | 左旋 / 右旋（1 体力） |
| `Space` | 结束你的回合 |
| `F1` / `F2` | 规则说明 / 图鉴 |
| 顶栏「重开」 | 选择有限模式 / 取模模式并立即重开 |
| 点击角色面板 | 调整角色控制类型、血量与体力上限 |

## 运行

需要 **Godot 4.8**。

```bash
# 直接用 Godot 打开项目，或命令行启动
godot --path .
```

### 测试

```bash
# 无头逻辑测试：求值、树操作、补牌、出牌结算、AI 与自动对局
godot --headless --path . --script res://tests/test_runner.gd

# UI 冒烟测试与截图（需要图形环境，截图输出到系统缓存目录 lambda_cards_ui/）
godot --path . --script res://tests/ui_shots.gd
```

## 项目结构

```
scripts/
  game_board.gd     唯一主界面：布局、输入、动效、弹窗（1600×900 基准画布，全部 UI 由 _draw + UIKit 即时绘制）
  game_state.gd     规则引擎：回合、出牌结算、旋转 / 交换 / 补参（不依赖场景树）
  player_state.gd   单方状态：生命、护甲、体力、牌堆与手牌树
  tree_node.gd      手牌树节点
  card_db.gd        卡牌定义、牌组与纯函数求值
  ai_controller.gd  启发式 AI
  ai_optimal.gd     当前回合最优解求解器（分支定界搜索）
  ui_kit.gd         配色、字体、圆角矩形与文字排版工具
tests/
  test_runner.gd    无头逻辑测试
  ui_shots.gd       UI 冒烟测试与截图
  *_probe.gd        数值 / 平衡 / 最优解调参脚本
assets/fonts/       内置 Noto Sans CJK SC、Source Code Pro 与 Adwaita Mono 图标回退（SIL OFL 1.1）
addons/godot_mcp/   开发用 MCP 工具插件（非玩法代码）
```

界面采用 `canvas_items` 拉伸模式，随窗口缩放布局，无 Control 节点树。

## 许可

本项目代码以 [MITNC-1.1 License](LICENSE) 开源，Copyright © 2026 t-z-z。

内置字体 [Noto Sans CJK SC](https://github.com/notofonts/noto-cjk)、[Source Code Pro](https://github.com/adobe-fonts/source-code-pro) 与 [Adwaita Mono](https://gitlab.gnome.org/GNOME/adwaita-fonts) 以 SIL Open Font License 1.1 单独授权（不受 MITNC 影响），许可文本见 `assets/fonts/`。开发所用的编辑器 / 运行时插件 `addons/godot_mcp/` 不随仓库分发，其许可遵循上游项目。

## 致谢

- 开发工具：[Godot-MCP-Native](https://github.com/yurineko73/Godot-MCP-Native)
