#ifndef _SHIM_LINUX_SLAB_H
#define _SHIM_LINUX_SLAB_H
#include <stddef.h>
#include <linux/compiler.h>
void *kmalloc_nolock(size_t size, unsigned int gfp, int node);
void kfree_nolock(const void *p);
#endif
