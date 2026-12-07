/* SPDX-License-Identifier: GPL-2.0 */
/*
 * Automatically generated C representation of nolock_context automaton
 * For further information about this format, see kernel documentation:
 *   Documentation/trace/rv/deterministic_automata.rst
 */

#define MONITOR_NAME nolock_context

enum states_nolock_context {
	safe_ctx_nolock_context,
	unsafe_raw_ctx_nolock_context,
	state_max_nolock_context,
};

#define INVALID_STATE state_max_nolock_context

enum events_nolock_context {
	nolock_raw_enter_nolock_context,
	nolock_raw_exit_nolock_context,
	nolock_rt_alloc_nolock_context,
	event_max_nolock_context,
};

struct automaton_nolock_context {
	char *state_names[state_max_nolock_context];
	char *event_names[event_max_nolock_context];
	unsigned char function[state_max_nolock_context][event_max_nolock_context];
	unsigned char initial_state;
	bool final_states[state_max_nolock_context];
};

static const struct automaton_nolock_context automaton_nolock_context = {
	.state_names = {
		"safe_ctx",
		"unsafe_raw_ctx",
	},
	.event_names = {
		"nolock_raw_enter",
		"nolock_raw_exit",
		"nolock_rt_alloc",
	},
	.function = {
		{
			unsafe_raw_ctx_nolock_context,
			INVALID_STATE,
			safe_ctx_nolock_context,
		},
		{
			INVALID_STATE,
			safe_ctx_nolock_context,
			INVALID_STATE,
		},
	},
	.initial_state = safe_ctx_nolock_context,
	.final_states = { 1, 0 },
};
