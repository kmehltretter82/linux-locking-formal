#ifndef _SHIM_LINUX_CONTAINER_OF_H
#define _SHIM_LINUX_CONTAINER_OF_H
#include <stddef.h>
#include <linux/compiler.h>
#ifndef container_of
#define container_of(ptr, type, member) \
	((type *)((char *)(ptr) - offsetof(type, member)))
#endif
#ifndef container_of_safe
#define container_of_safe(ptr, type, member) ({ \
	typeof(ptr) __p = (ptr); \
	__p ? container_of(__p, type, member) : NULL; \
})
#endif
#endif
