class_name PlayerState
extends RefCounted
## 单个玩家（或 AI）的全部状态：生命、护甲、体力、牌堆、弃牌堆、手牌二叉树。

var key: String = "player"
var display_name: String = ""
var en_name: String = ""
## 是否由人机（AI）控制；false 表示由玩家手动操作。
var is_ai: bool = false

var hp: int = 30
var max_hp: int = 30
var block: int = 0
var stamina: int = 12
var max_stamina: int = 12

var deck: Array = []
var discard: Array = []
var hand_root: TreeNode = null
var tree_count: int = 0


# ---------------------------------------------------------------------------
# 二叉树操作
# ---------------------------------------------------------------------------

## 手牌上限检查由调用方负责；此处只做层序插入：填入最靠左的空位。
func add_node_bfs(node: TreeNode) -> void:
	if node == null:
		return
	if hand_root == null:
		hand_root = node
		tree_count += 1
		return
	var queue: Array = [hand_root]
	var head: int = 0
	while head < queue.size():
		var cur: TreeNode = queue[head]
		head += 1
		if cur.left == null:
			cur.left = node
			tree_count += 1
			return
		if cur.right == null:
			cur.right = node
			tree_count += 1
			return
		queue.append(cur.left)
		queue.append(cur.right)
	# 理论上不会到达这里（节点数未达上限时必然存在空位）。
	hand_root = node
	tree_count += 1


func contains_node(target: TreeNode) -> bool:
	if target == null:
		return false
	return find_node(target.uid) == target


func find_node(uid: int) -> TreeNode:
	return _find_node_rec(hand_root, uid)


func _find_node_rec(node: TreeNode, uid: int) -> TreeNode:
	if node == null:
		return null
	if node.uid == uid:
		return node
	var found: TreeNode = _find_node_rec(node.left, uid)
	if found != null:
		return found
	return _find_node_rec(node.right, uid)


## 返回 { "parent": TreeNode 或 null, "side": "left"/"right"/"" }。
func find_parent(target: TreeNode) -> Dictionary:
	if target == null or hand_root == null or hand_root == target:
		return {"parent": null, "side": ""}
	return _find_parent_rec(hand_root, target)


func _find_parent_rec(cur: TreeNode, target: TreeNode) -> Dictionary:
	if cur == null:
		return {"parent": null, "side": ""}
	if cur.left == target:
		return {"parent": cur, "side": "left"}
	if cur.right == target:
		return {"parent": cur, "side": "right"}
	var from_left: Dictionary = _find_parent_rec(cur.left, target)
	if from_left["parent"] != null:
		return from_left
	return _find_parent_rec(cur.right, target)


func _replace_child(parent: TreeNode, old_child: TreeNode, new_child: TreeNode) -> void:
	if parent == null:
		hand_root = new_child
		return
	if parent.left == old_child:
		parent.left = new_child
	elif parent.right == old_child:
		parent.right = new_child


## 合并左右参数：左参数存在时让左侧上位，并把右侧挂到左侧最右节点的右指针上。
## 这样能完整保留所有节点，且中序遍历顺序不变。
func _merge_subtrees(left_tree: TreeNode, right_tree: TreeNode) -> TreeNode:
	if left_tree == null:
		return right_tree
	if right_tree == null:
		return left_tree
	var tail: TreeNode = left_tree
	while tail.right != null:
		tail = tail.right
	tail.right = right_tree
	return left_tree


## 将一张牌从手牌树中消耗掉：节点被移除，左右参数保留并重新连接。
func remove_node(node: TreeNode) -> bool:
	if node == null or not contains_node(node):
		return false
	var info: Dictionary = find_parent(node)
	var parent: TreeNode = info["parent"]
	var replacement: TreeNode = _merge_subtrees(node.left, node.right)
	if parent == null:
		hand_root = replacement
	else:
		_replace_child(parent, node, replacement)
	node.left = null
	node.right = null
	tree_count -= 1
	return true


## 右旋：左参数上升，原节点成为其右参数。要求左参数存在。
func rotate_right(node: TreeNode) -> bool:
	if node == null or node.left == null or not contains_node(node):
		return false
	var pivot: TreeNode = node.left
	var parent_info: Dictionary = find_parent(node)
	var parent: TreeNode = parent_info["parent"]
	node.left = pivot.right
	pivot.right = node
	_replace_child(parent, node, pivot)
	return true


## 左旋：右参数上升，原节点成为其左参数。要求右参数存在。
func rotate_left(node: TreeNode) -> bool:
	if node == null or node.right == null or not contains_node(node):
		return false
	var pivot: TreeNode = node.right
	var parent_info: Dictionary = find_parent(node)
	var parent: TreeNode = parent_info["parent"]
	node.right = pivot.left
	pivot.left = node
	_replace_child(parent, node, pivot)
	return true


## 交换两棵互不包含的子树：两张牌各自携带全部参数一起换位置。
## 根节点与互为祖先 / 后代的节点不能交换（会形成环或无法接回）。
func swap_subtrees(a: TreeNode, b: TreeNode) -> bool:
	if a == null or b == null or a == b:
		return false
	if not contains_node(a) or not contains_node(b):
		return false
	if a == hand_root or b == hand_root:
		return false
	if subtree_contains(a, b) or subtree_contains(b, a):
		return false
	var info_a: Dictionary = find_parent(a)
	var info_b: Dictionary = find_parent(b)
	var pa: TreeNode = info_a["parent"]
	var pb: TreeNode = info_b["parent"]
	var sa: String = str(info_a["side"])
	var sb: String = str(info_b["side"])
	if pa == null or pb == null:
		return false
	pa.set_child(sa, b)
	pb.set_child(sb, a)
	return true


## 兼容旧入口：拖拽交换统一按整棵子树互换处理。
func swap_cards(a: TreeNode, b: TreeNode) -> bool:
	return swap_subtrees(a, b)


## target 是否在以 root 为根的子树中（包含 root 自身）。
func subtree_contains(root: TreeNode, target: TreeNode) -> bool:
	if root == null or target == null:
		return false
	if root == target:
		return true
	return subtree_contains(root.left, target) or subtree_contains(root.right, target)


## 拖拽补位：把 node 及其整棵子树移动到 parent 的缺参数位置上。
## 原位置直接变为空位（不合并、不改变节点总数）；不能移动根节点，也不能移进自己的子树。
func attach_node(node: TreeNode, parent: TreeNode, side: String) -> bool:
	if node == null or parent == null or node == parent:
		return false
	if side != "left" and side != "right":
		return false
	if not contains_node(node) or not contains_node(parent):
		return false
	if hand_root == node or subtree_contains(node, parent):
		return false
	if parent.get_child(side) != null:
		return false
	var info: Dictionary = find_parent(node)
	var old_parent: TreeNode = info["parent"]
	var old_side: String = str(info["side"])
	if old_parent == null:
		return false
	# 先整棵剪下，再挂到目标空位；旧父节点的对应指针直接置空。
	old_parent.set_child(old_side, null)
	parent.set_child(side, node)
	return true


# ---------------------------------------------------------------------------
# 查询辅助
# ---------------------------------------------------------------------------

## 先序遍历所有节点。
func all_nodes() -> Array:
	var out: Array = []
	_collect_preorder(hand_root, out)
	return out


func _collect_preorder(node: TreeNode, out: Array) -> void:
	if node == null:
		return
	out.append(node)
	_collect_preorder(node.left, out)
	_collect_preorder(node.right, out)


## 中序卡牌 id 列表（用于测试旋转 / 删除是否保持顺序）。
func inorder_card_ids() -> Array:
	var out: Array = []
	_collect_inorder(hand_root, out)
	return out


func _collect_inorder(node: TreeNode, out: Array) -> void:
	if node == null:
		return
	_collect_inorder(node.left, out)
	out.append(node.card_id)
	_collect_inorder(node.right, out)


func max_depth() -> int:
	return _max_depth_rec(hand_root, 0)


func _max_depth_rec(node: TreeNode, depth: int) -> int:
	if node == null:
		return depth - 1
	return max(_max_depth_rec(node.left, depth + 1), _max_depth_rec(node.right, depth + 1))


func clone() -> PlayerState:
	var copy := PlayerState.new()
	copy.key = key
	copy.display_name = display_name
	copy.en_name = en_name
	copy.is_ai = is_ai
	copy.hp = hp
	copy.max_hp = max_hp
	copy.block = block
	copy.stamina = stamina
	copy.max_stamina = max_stamina
	copy.deck = deck.duplicate()
	copy.discard = discard.duplicate()
	copy.hand_root = hand_root.copy_tree() if hand_root != null else null
	copy.tree_count = tree_count
	return copy
