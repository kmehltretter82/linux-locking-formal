#ifndef _SHIM_CBMC_RBTREE_TYPES_H
#define _SHIM_CBMC_RBTREE_TYPES_H
#include <stddef.h>

/*
 * CBMC-friendly struct rb_node: keeps rb_parent as a typed pointer instead of
 * bit-packing color into unsigned long __rb_parent_color, avoiding CBMC's
 * integer-to-pointer value-set explosion while preserving exact tree pointers,
 * rb_root_cached, and augmented interval-tree callbacks.
 */
struct rb_node {
	struct rb_node *rb_parent;
	struct rb_node *rb_right;
	struct rb_node *rb_left;
};

struct rb_root {
	struct rb_node *rb_node;
};

struct rb_root_cached {
	struct rb_root rb_root;
	struct rb_node *rb_leftmost;
};

#define RB_ROOT        (struct rb_root) { NULL, }
#define RB_ROOT_CACHED (struct rb_root_cached) { { NULL, }, NULL }
#endif
