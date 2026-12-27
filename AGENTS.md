# AGENTS.md

## 项目

Lambda Cards 是 Godot 4.8 的 2D 卡牌对战游戏：手牌按二叉树组织，节点是函数原子与组合子，中序遍历即表达式。

- `scripts/game_board.gd`：唯一主界面，1600×900 基准画布，全部 UI 由 `_draw` + `UIKit` 即时绘制；负责布局、输入、动效、弹窗。
- `scripts/game_state.gd` / `player_state.gd` / `tree_node.gd`：规则与手牌树，不依赖场景树。
- `scripts/card_db.gd`：卡牌定义与牌组；`ai_controller.gd`：启发式 AI。
- `scripts/ui_kit.gd`：配色、字体、圆角矩形、文字排版等静态绘制工具。
- `tests/test_runner.gd`：无头逻辑测试；`tests/ui_shots.gd`：带渲染的 UI 冒烟与截图；`tests/*_probe.gd`：调参脚本。
- `addons/godot_mcp/`：编辑器/运行时工具插件，不属于玩法代码。

## 工作约束

- 逻辑与界面分离：规则只放 GameState/PlayerState/AIController，界面状态与交互放 game_board.gd。
- 基准画布 1600×900，`project.godot` 使用 `canvas_items` + `keep` 随窗口缩放；绘制用基准坐标，输入已是基准坐标。
- UI 全用 `UIKit` 自绘（`draw_*`），不要引入 Control 节点树；颜色取 `UIKit.c()`。
- 布局允许手牌超出区域框，不要为塞进框内而把卡牌压到重叠；框内空白拖拽平移视图，右上角房子图标复位。
- 拖拽可用：拖到另一张牌上整棵子树互换，拖到缺参数槽位整棵子树补位（原位置变空），消耗 4 体力，高于旋转的 1 体力；根节点及拖进自身子树的操作为非法。UI 与 AI 均使用这套子树交换 / 补位规则。
- 中文 UI 文案；GDScript 用 tab 缩进；沿用现有命名与注释风格。
- 不修改 `.godot/`；`addons/` 视为外部代码。

## 验证

- 逻辑：`godot --headless --path . --script res://tests/test_runner.gd`
- UI：`godot --path . --script res://tests/ui_shots.gd`（需图形环境，截图存系统缓存目录 `lambda_cards_ui/`）
- 改 UI 后实际截图检查 1600×900 及缩放窗口下的布局。

`godot` 在PATH中，可以直接使用。
