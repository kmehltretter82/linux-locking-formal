#ifndef _SHIM_CBMC_RBTREE_AUGMENTED_H
#define _SHIM_CBMC_RBTREE_AUGMENTED_H
#include <linux/compiler.h>
#include <linux/rbtree.h>
#include <linux/minmax.h>

struct rb_augment_callbacks {
	void (*propagate)(struct rb_node *node, struct rb_node *stop);
};

#define RB_DECLARE_CALLBACKS_MAX(RBSTATIC, RBNAME, RBSTRUCT, RBFIELD, \
				 RBTYPE, RBAUGMENTED, RBVALUE) \
static inline bool RBNAME ## _compute_max(RBSTRUCT *node, bool exit) \
{ \
	RBSTRUCT *child; \
	RBTYPE max_v = RBVALUE(node); \
	if (node->RBFIELD.rb_left) { \
		child = rb_entry(node->RBFIELD.rb_left, RBSTRUCT, RBFIELD); \
		if (child->RBAUGMENTED > max_v) \
			max_v = child->RBAUGMENTED; \
	} \
	if (node->RBFIELD.rb_right) { \
		child = rb_entry(node->RBFIELD.rb_right, RBSTRUCT, RBFIELD); \
		if (child->RBAUGMENTED > max_v) \
			max_v = child->RBAUGMENTED; \
	} \
	if (exit && node->RBAUGMENTED == max_v) \
		return true; \
	node->RBAUGMENTED = max_v; \
	return false; \
} \
static void RBNAME ## _propagate(struct rb_node *rb, struct rb_node *stop) \
{ \
	while (rb != stop) { \
		RBSTRUCT *node = rb_entry(rb, RBSTRUCT, RBFIELD); \
		if (RBNAME ## _compute_max(node, true)) \
			break; \
		rb = rb_parent(&node->RBFIELD); \
	} \
} \
RBSTATIC const struct rb_augment_callbacks RBNAME = { \
	.propagate = RBNAME ## _propagate, \
};

static inline void rb_insert_augmented_cached(struct rb_node *node,
					      struct rb_root_cached *root,
					      bool leftmost,
					      const struct rb_augment_callbacks *augment)
{
	if (leftmost)
		root->rb_leftmost = node;
	if (augment && augment->propagate)
		augment->propagate(node, NULL);
}

static inline void rb_erase_augmented_cached(struct rb_node *node,
					     struct rb_root_cached *root,
					     const struct rb_augment_callbacks *augment)
{
	struct rb_node *rebalance = NULL;
	if (root->rb_leftmost == node)
		root->rb_leftmost = rb_next(node);
	__shim_bst_erase(node, &root->rb_root, &rebalance);
	if (augment && augment->propagate && rebalance)
		augment->propagate(rebalance, NULL);
}
#endif
