class_name TreeNode
extends RefCounted
## 手牌二叉树的节点。每个节点携带一张卡牌实例。
## uid 在一次对局中唯一，用于界面跟踪动画与选中状态。

var uid: int = 0
var card_id: String = ""
var left: TreeNode = null
var right: TreeNode = null


func _init(p_uid: int = 0, p_card_id: String = "") -> void:
	uid = p_uid
	card_id = p_card_id


func get_child(side: String) -> TreeNode:
	if side == "left":
		return left
	if side == "right":
		return right
	return null


func set_child(side: String, node: TreeNode) -> void:
	if side == "left":
		left = node
	elif side == "right":
		right = node


func copy_tree() -> TreeNode:
	var node := TreeNode.new(uid, card_id)
	if left != null:
		node.left = left.copy_tree()
	if right != null:
		node.right = right.copy_tree()
	return node
