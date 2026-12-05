#ifndef _SHIM_CBMC_RBTREE_H
#define _SHIM_CBMC_RBTREE_H
#include <linux/container_of.h>
#include <linux/rbtree_types.h>
#include <linux/stddef.h>

#define rb_parent(r)   ((r)->rb_parent)
#define rb_entry(ptr, type, member) container_of(ptr, type, member)
#define RB_EMPTY_ROOT(root) ((root)->rb_node == NULL)
#define RB_EMPTY_NODE(node) ((node)->rb_parent == (node))
#define RB_CLEAR_NODE(node) ((node)->rb_parent = (node))

static inline void rb_link_node(struct rb_node *node, struct rb_node *parent,
				struct rb_node **rb_link)
{
	node->rb_parent = parent;
	node->rb_left = node->rb_right = NULL;
	*rb_link = node;
}

static inline struct rb_node *rb_first(const struct rb_root *root)
{
	struct rb_node *n = root->rb_node;
	if (!n)
		return NULL;
	while (n->rb_left)
		n = n->rb_left;
	return n;
}

#define rb_first_cached(root) ((root)->rb_leftmost)

static inline struct rb_node *rb_next(const struct rb_node *node)
{
	struct rb_node *parent;
	if (!node || RB_EMPTY_NODE(node))
		return NULL;
	if (node->rb_right) {
		node = node->rb_right;
		while (node->rb_left)
			node = node->rb_left;
		return (struct rb_node *)node;
	}
	while ((parent = rb_parent(node)) && node == parent->rb_right)
		node = parent;
	return parent;
}

static inline void rb_insert_color_cached(struct rb_node *node,
					  struct rb_root_cached *root,
					  bool leftmost)
{
	if (leftmost)
		root->rb_leftmost = node;
}

static inline void __shim_bst_erase(struct rb_node *node, struct rb_root *root,
				    struct rb_node **rebalance_out)
{
	struct rb_node *child = node->rb_right;
	struct rb_node *tmp = node->rb_left;
	struct rb_node *parent = node->rb_parent;
	struct rb_node *rebalance = NULL;

	if (!tmp) {
		/* Case 1: no left child */
		if (child)
			child->rb_parent = parent;
		if (!parent)
			root->rb_node = child;
		else if (parent->rb_left == node)
			parent->rb_left = child;
		else
			parent->rb_right = child;
		rebalance = parent;
	} else if (!child) {
		/* Case 1b: left child only */
		tmp->rb_parent = parent;
		if (!parent)
			root->rb_node = tmp;
		else if (parent->rb_left == node)
			parent->rb_left = tmp;
		else
			parent->rb_right = tmp;
		rebalance = parent;
	} else {
		/* Case 2/3: two children, splice successor */
		struct rb_node *succ = child;
		struct rb_node *succ_parent = node;
		while (succ->rb_left) {
			succ_parent = succ;
			succ = succ->rb_left;
		}
		if (succ_parent != node) {
			struct rb_node *succ_right = succ->rb_right;
			succ_parent->rb_left = succ_right;
			if (succ_right)
				succ_right->rb_parent = succ_parent;
			succ->rb_right = child;
			child->rb_parent = succ;
			rebalance = succ_parent;
		} else {
			rebalance = succ;
		}
		succ->rb_left = tmp;
		tmp->rb_parent = succ;
		succ->rb_parent = parent;
		if (!parent)
			root->rb_node = succ;
		else if (parent->rb_left == node)
			parent->rb_left = succ;
		else
			parent->rb_right = succ;
	}
	if (rebalance_out)
		*rebalance_out = rebalance;
}

static inline void rb_erase_cached(struct rb_node *node,
				   struct rb_root_cached *root)
{
	if (root->rb_leftmost == node)
		root->rb_leftmost = rb_next(node);
	__shim_bst_erase(node, &root->rb_root, NULL);
}
#endif
