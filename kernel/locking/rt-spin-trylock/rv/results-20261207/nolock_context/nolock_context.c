// SPDX-License-Identifier: GPL-2.0
#include <linux/ftrace.h>
#include <linux/tracepoint.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/init.h>
#include <linux/rv.h>
#include <rv/instrumentation.h>

#define MODULE_NAME "nolock_context"

#include <trace/events/nolock_rv.h>
#include <rv_trace.h>

#define RV_MON_TYPE RV_MON_PER_CPU
#include "nolock_context.h"
#include <rv/da_monitor.h>

static void handle_nolock_raw_enter(void *data, unsigned int depth)
{
	da_handle_event(nolock_raw_enter_nolock_context);
}

static void handle_nolock_raw_exit(void *data, unsigned int depth)
{
	da_handle_start_event(nolock_raw_exit_nolock_context);
}

static void handle_nolock_rt_alloc(void *data, unsigned int mark_depth)
{
	da_handle_event(nolock_rt_alloc_nolock_context);
}

static int enable_nolock_context(void)
{
	int retval;

	retval = da_monitor_init();
	if (retval)
		return retval;

	rv_attach_trace_probe("nolock_context", nolock_raw_enter, handle_nolock_raw_enter);
	rv_attach_trace_probe("nolock_context", nolock_raw_exit, handle_nolock_raw_exit);
	rv_attach_trace_probe("nolock_context", nolock_rt_alloc, handle_nolock_rt_alloc);

	return 0;
}

static void disable_nolock_context(void)
{
	rv_this.enabled = 0;

	rv_detach_trace_probe("nolock_context", nolock_raw_enter, handle_nolock_raw_enter);
	rv_detach_trace_probe("nolock_context", nolock_raw_exit, handle_nolock_raw_exit);
	rv_detach_trace_probe("nolock_context", nolock_rt_alloc, handle_nolock_rt_alloc);

	da_monitor_destroy();
}

static struct rv_monitor rv_this = {
	.name = "nolock_context",
	.description = "kmalloc_nolock PREEMPT_RT raw-lock context safety monitor (P10.2b)",
	.enable = enable_nolock_context,
	.disable = disable_nolock_context,
	.reset = da_monitor_reset_all,
	.enabled = 0,
};

static int __init register_nolock_context(void)
{
	return rv_register_monitor(&rv_this, NULL);
}

static void __exit unregister_nolock_context(void)
{
	rv_unregister_monitor(&rv_this);
}

module_init(register_nolock_context);
module_exit(unregister_nolock_context);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("linux-locking-formal (rvgen)");
MODULE_DESCRIPTION("nolock_context: PREEMPT_RT kmalloc_nolock raw-lock RV monitor");
