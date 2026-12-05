#ifndef _SHIM_LINUX_RCUPDATE_H
#define _SHIM_LINUX_RCUPDATE_H
#include <linux/compiler.h>
#define rcu_assign_pointer(p, v) do { (p) = (v); } while (0)
#define rcu_dereference_raw(p) (p)
#define RCU_INIT_POINTER(p, v) do { (p) = (v); } while (0)
#endif
