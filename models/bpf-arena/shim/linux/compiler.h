#ifndef _SHIM_LINUX_COMPILER_H
#define _SHIM_LINUX_COMPILER_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef uint8_t  u8;
typedef uint32_t u32;
typedef uint64_t u64;
typedef int64_t  s64;

#ifndef __always_inline
#define __always_inline inline __attribute__((always_inline))
#endif
#ifndef __maybe_unused
#define __maybe_unused __attribute__((unused))
#endif
#ifndef __aligned
#define __aligned(x) __attribute__((aligned(x)))
#endif
#ifndef likely
#define likely(x)   __builtin_expect(!!(x), 1)
#endif
#ifndef unlikely
#define unlikely(x) __builtin_expect(!!(x), 0)
#endif
#ifndef WRITE_ONCE
#define WRITE_ONCE(x, val) do { (x) = (val); } while (0)
#endif
#ifndef READ_ONCE
#define READ_ONCE(x) (x)
#endif
#ifndef __rcu
#define __rcu
#endif
#ifndef ENOMEM
#define ENOMEM 12
#endif
#ifndef ENOENT
#define ENOENT 2
#endif
#ifndef ESRCH
#define ESRCH  3
#endif
#ifndef __GFP_ACCOUNT
#define __GFP_ACCOUNT 0
#endif
#ifndef NUMA_NO_NODE
#define NUMA_NO_NODE (-1)
#endif
#ifndef RB_DECLARE_CALLBACKS_MAX
/* provided by rbtree_augmented.h */
#endif
#endif
#ifndef TYPEOF_UNQUAL
#define TYPEOF_UNQUAL(x) __typeof__(x)
#endif
