# Locking

Models of PREEMPT_RT locking under the no-lock allocators: what
rt_spin_trylock() does under a raw spinlock, a raw per-CPU trylock that
would avoid the rt_mutex, and the context rules both have to respect.

| Model | What it models | Status |
|---|---|---|
| [`rt-spin-trylock/`](rt-spin-trylock/) | rt_spin_trylock() and rt_spin_unlock() reached from kmalloc_nolock() under the scheduler's and the hrtimer's raw locks, with PI boosting and lock stealing | mainline at v7.4-rc5 |
| [`raw-local-trylock/`](raw-local-trylock/) | a per-CPU trylock with an acquired flag across task, hardirq and NMI: Option (e), and the !PREEMPT_RT local_trylock_t of v7.4-rc5; the generated code of its flag stores in 12 builds; LKMM litmus tests for a flag shared between CPUs | proposed |
| [`execution-context/`](execution-context/) | which operations each context of a PREEMPT_RT CPU may perform | proposed |
