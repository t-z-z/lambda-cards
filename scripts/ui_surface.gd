extends Control
## 独立自绘图层：_draw 时调用 painter(self)，由 GameBoard 统一管理分层、裁切与重绘。
## 自身不处理输入，鼠标事件仍由 GameBoard 统一接收。

var painter: Callable


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE


func _draw() -> void:
	if painter.is_valid():
		painter.call(self)
