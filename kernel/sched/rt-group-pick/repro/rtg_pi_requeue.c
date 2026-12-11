// SPDX-License-Identifier: GPL-2.0
/*
 * Reproducer for a kernel BUG in pick_next_rt_entity() with
 * CONFIG_RT_GROUP_SCHED:
 *
 *   kernel BUG at kernel/sched/rt.c:1694!   (BUG_ON(idx >= MAX_RT_PRIO))
 *
 * A SCHED_OTHER task L in an RT cgroup G is PI-boosted to an RT priority
 * while G is throttled.  Any dequeue/enqueue of L with DEQUEUE_SAVE but
 * without DEQUEUE_MOVE then drops G's group entity from the parent's
 * priority array:
 *
 *   dequeue_rt_entity(L, DEQUEUE_SAVE)
 *     rt_nr_boosted(G) 1 -> 0, so rt_rq_throttled(G) becomes true
 *     __enqueue_rt_entity(G's se): throttled -> __delist_rt_entity()
 *   enqueue_rt_entity(L, ENQUEUE_RESTORE)
 *     rt_nr_boosted(G) 0 -> 1, G no longer throttled
 *     __enqueue_rt_entity(G's se): move_entity() is false, so the entity
 *     is not put back on the list, but on_rq = 1 and rq->rt.rt_queued = 1
 *
 * The next pick on that CPU finds rt_queued set and an empty bitmap.
 *
 * Triggers (-m):
 *   nice     setpriority() on the boosted task (set_user_nice(),
 *            DEQUEUE_SAVE).  Any preemption model.
 *   preempt  fork() while boosted, preempted inside its page table locks by
 *            a higher priority task on the same CPU (migrate_disable_switch(),
 *            DEQUEUE_SAVE).  PREEMPT_RT only.
 *   setsched another task switches the boosted task to SCHED_FIFO at the
 *            boosting priority, waits until G throttles, and switches it
 *            back to SCHED_OTHER.  __sched_setscheduler() drops
 *            DEQUEUE_MOVE because the effective priority does not change.
 *            Any preemption model; needs CPU 2 as well.
 *
 * Needs root, CONFIG_RT_GROUP_SCHED=y (not disabled at boot), the cpu
 * controller mounted on a cgroup v1 hierarchy, and CPUs 0 and 1.  When run
 * as PID 1 it mounts what it needs itself and powers the machine off at the
 * end.
 *
 * Build:  gcc -O2 -static -o rtg_pi_requeue rtg_pi_requeue.c
 *         (tested only against the kernel's tools/include/nolibc, as in
 *         ../qemu/build_initramfs.sh)
 * Run:    ./rtg_pi_requeue [-m nice|preempt|setsched] [-t seconds] [cgroup-v1-cpu-dir]
 *         (default: -m nice -t 30 /sys/fs/cgroup/cpu)
 *
 * Expected on an affected kernel: a BUG within a few seconds.  A kernel
 * without the problem prints "RESULT: no crash" after -t seconds.
 */
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <linux/futex.h>
#include <linux/reboot.h>

#ifndef SCHED_FIFO
#define SCHED_FIFO 1
#endif
#ifndef PRIO_PROCESS
#define PRIO_PROCESS 0
#endif

#define CPU_TARGET	1	/* L, the hog and the preempter run here */
#define CPU_WAITER	0	/* the RT waiter that boosts L */
#define CPU_CHANGER	2	/* -m setsched: changes L's policy */
#define PRIO_HOG	10	/* SCHED_FIFO in G, throttles G */
#define PRIO_WAITER	20	/* SCHED_FIFO in the root group, boosts L */
#define PRIO_PREEMPT	30	/* SCHED_FIFO in the root group, -m preempt */
#define G_RUNTIME_US	"10000"	/* of the default 1 s period */
#define FORK_MAP_BYTES	(64UL << 20)

struct shared {
	int futex;		/* PI futex owned by L, contended by W */
	int phase;		/* 1: L holds the futex and wants W to block */
	int stop;
	int req;		/* -m setsched: 1 asks the changer for a round */
	int owner_pid;
	long iters;		/* triggers performed */
	long boosted;		/* ... with L seen at an RT priority */
};

enum { MODE_NICE, MODE_PREEMPT, MODE_SETSCHED };
static const char *const mode_names[] = { "nice", "preempt", "setsched" };

static struct shared *sh;
static int mode;

static long sys_futex(int *uaddr, int op, int val)
{
	return syscall(__NR_futex, uaddr, op, val, NULL, NULL, 0);
}

static int sys_gettid(void)
{
	return syscall(__NR_gettid);
}

static void die(const char *what)
{
	printf("rtg: %s failed: errno %d\n", what, errno);
	exit(1);
}

static void pin(int cpu)
{
	unsigned long mask = 1UL << cpu;

	if (syscall(__NR_sched_setaffinity, 0, sizeof(mask), &mask))
		die("sched_setaffinity");
}

static void set_fifo(int prio)
{
	int param[1] = { prio };	/* struct sched_param */

	if (syscall(__NR_sched_setscheduler, 0, SCHED_FIFO, param))
		die("sched_setscheduler(SCHED_FIFO)");
}

static void write_file(const char *path, const char *val)
{
	int fd = open(path, O_WRONLY);

	if (fd < 0 || write(fd, val, strlen(val)) != (ssize_t)strlen(val)) {
		printf("rtg: writing '%s' to %s failed: errno %d\n", val, path, errno);
		exit(1);
	}
	close(fd);
}

static void join_group(const char *grp)
{
	char path[256], pid[16];

	snprintf(path, sizeof(path), "%s/tasks", grp);
	snprintf(pid, sizeof(pid), "%d", sys_gettid());
	write_file(path, pid);
}

/* Field 18 of /proc/thread-self/stat: p->prio - MAX_RT_PRIO, < 0 for RT. */
static int self_prio(void)
{
	char buf[512];
	int fd, n, field = 2, val = 0, neg = 0;
	char *p;

	fd = open("/proc/thread-self/stat", O_RDONLY);
	if (fd < 0)
		return 0;
	n = read(fd, buf, sizeof(buf) - 1);
	close(fd);
	if (n <= 0)
		return 0;
	buf[n] = 0;
	p = strrchr(buf, ')');
	if (!p)
		return 0;
	for (p++; *p && field < 18; p++)
		if (*p == ' ')
			field++;
	if (*p == '-') {
		neg = 1;
		p++;
	}
	while (*p >= '0' && *p <= '9')
		val = val * 10 + (*p++ - '0');
	return neg ? -val : val;
}

static int stopped(void)
{
	return __atomic_load_n(&sh->stop, __ATOMIC_RELAXED);
}

/* SCHED_FIFO task in G that never sleeps, so that G gets throttled. */
static void hog(const char *grp)
{
	join_group(grp);
	pin(CPU_TARGET);
	set_fifo(PRIO_HOG);
	for (;;)
		;
}

/* SCHED_FIFO task in the root group: takes the futex L holds, boosting L. */
static void waiter(void)
{
	pin(CPU_WAITER);
	set_fifo(PRIO_WAITER);
	while (!stopped()) {
		while (__atomic_load_n(&sh->phase, __ATOMIC_ACQUIRE) != 1)
			sys_futex(&sh->phase, FUTEX_WAIT, 0);
		if (sys_futex(&sh->futex, FUTEX_LOCK_PI, 0))
			die("FUTEX_LOCK_PI");
		__atomic_store_n(&sh->phase, 0, __ATOMIC_RELEASE);
		if (sys_futex(&sh->futex, FUTEX_UNLOCK_PI, 0))
			die("FUTEX_UNLOCK_PI (waiter)");
	}
	exit(0);
}

/* -m preempt: wakes up every 100 us on L's CPU and preempts it. */
static void preempter(void)
{
	struct timespec ts = { 0, 100000 };

	pin(CPU_TARGET);
	set_fifo(PRIO_PREEMPT);
	while (!stopped())
		nanosleep(&ts, NULL);
	exit(0);
}

/* SCHED_OTHER task in G.  It only runs on CPU_TARGET while the hog does not. */
static void owner(const char *grp)
{
	int tid = sys_gettid(), nice_val = 1, i, status;
	char *map = NULL;

	join_group(grp);
	pin(CPU_TARGET);
	if (mode == MODE_PREEMPT) {
		map = mmap(NULL, FORK_MAP_BYTES, PROT_READ | PROT_WRITE,
			   MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
		if (map == MAP_FAILED)
			die("mmap");
		memset(map, 1, FORK_MAP_BYTES);
	}

	while (!stopped()) {
		int zero = 0;

		/* Take the PI futex in user space: 0 -> TID. */
		while (!__atomic_compare_exchange_n(&sh->futex, &zero, tid, 0,
						    __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {
			zero = 0;
			if (stopped())
				exit(0);
		}

		/* Let W block on it; the kernel boosts us before W sleeps. */
		__atomic_store_n(&sh->phase, 1, __ATOMIC_RELEASE);
		sys_futex(&sh->phase, FUTEX_WAKE, 1);
		while (!(__atomic_load_n(&sh->futex, __ATOMIC_ACQUIRE) & FUTEX_WAITERS))
			if (stopped())
				exit(0);
		for (i = 0; i < 1000 && self_prio() >= 0; i++)
			;
		if (i < 1000)
			__atomic_add_fetch(&sh->boosted, 1, __ATOMIC_RELAXED);

		if (mode == MODE_PREEMPT) {
			pid_t pid = fork();

			if (pid == 0)
				_exit(0);
			if (pid < 0)
				die("fork");
			waitpid(pid, &status, 0);
		} else if (mode == MODE_SETSCHED) {
			__atomic_store_n(&sh->req, 1, __ATOMIC_RELEASE);
			sys_futex(&sh->req, FUTEX_WAKE, 1);
			while (__atomic_load_n(&sh->req, __ATOMIC_ACQUIRE))
				if (stopped())
					exit(0);
			sched_yield();
		} else {
			nice_val ^= 3;	/* 1, 2, 1, ... */
			if (syscall(__NR_setpriority, PRIO_PROCESS, 0, nice_val))
				die("setpriority");
			sched_yield();
		}
		__atomic_add_fetch(&sh->iters, 1, __ATOMIC_RELAXED);

		if (sys_futex(&sh->futex, FUTEX_UNLOCK_PI, 0))
			die("FUTEX_UNLOCK_PI (owner)");
	}
	exit(0);
}

/*
 * -m setsched: make the boosted owner SCHED_FIFO at the priority it is
 * boosted to, let it use up G's runtime, and make it SCHED_OTHER again.
 */
static void changer(void)
{
	struct timespec ts = { 0, 30000000 };
	int fifo[1] = { PRIO_WAITER }, other[1] = { 0 };

	pin(CPU_CHANGER);
	while (!stopped()) {
		while (__atomic_load_n(&sh->req, __ATOMIC_ACQUIRE) != 1)
			sys_futex(&sh->req, FUTEX_WAIT, 0);
		if (syscall(__NR_sched_setscheduler, sh->owner_pid, SCHED_FIFO, fifo))
			die("sched_setscheduler(owner, SCHED_FIFO)");
		nanosleep(&ts, NULL);
		if (syscall(__NR_sched_setscheduler, sh->owner_pid, 0, other))
			die("sched_setscheduler(owner, SCHED_OTHER)");
		__atomic_store_n(&sh->req, 0, __ATOMIC_RELEASE);
	}
	exit(0);
}

static pid_t spawn(void (*fn)(const char *), const char *grp)
{
	pid_t pid = fork();

	if (pid < 0)
		die("fork");
	if (pid == 0)
		fn(grp);
	return pid;
}

/* Reap children for up to @secs seconds; returns how many are left. */
static int reap(pid_t *pids, int n, int secs)
{
	struct timespec ts = { 0, 100000000 };
	int i, left = n, tries;

	for (tries = 0; left && tries < secs * 10; tries++) {
		for (i = 0; i < n; i++) {
			if (pids[i] > 0 && waitpid(pids[i], NULL, WNOHANG) == pids[i]) {
				pids[i] = -pids[i];
				left--;
			}
		}
		if (left)
			nanosleep(&ts, NULL);
	}
	return left;
}

static void cat(const char *path, const char *grep)
{
	static char buf[65536];
	int fd = open(path, O_RDONLY), n, len = 0;
	char *line, *nl;

	if (fd < 0) {
		printf("rtg: %s: errno %d\n", path, errno);
		return;
	}
	while (len < (int)sizeof(buf) - 1 &&
	       (n = read(fd, buf + len, sizeof(buf) - 1 - len)) > 0)
		len += n;
	close(fd);
	buf[len] = 0;
	for (line = buf; *line; line = nl + 1) {
		nl = strchr(line, '\n');
		if (!nl)
			nl = line + strlen(line);
		if (!grep || strstr(line, grep) || strstr(line, "rt_rq[") ||
		    strstr(line, "cpu#"))
			printf("  %.*s\n", (int)(nl - line), line);
		if (!*nl)
			break;
	}
}

/* Show where the children that did not exit are, and the RT runqueues. */
static void dump_stuck(pid_t *pids, int n)
{
	char path[64];
	int i;

	for (i = 0; i < n; i++) {
		if (pids[i] <= 0)
			continue;
		printf("rtg: pid %d:\n", pids[i]);
		snprintf(path, sizeof(path), "/proc/%d/stat", pids[i]);
		cat(path, NULL);
		snprintf(path, sizeof(path), "/proc/%d/wchan", pids[i]);
		cat(path, NULL);
		snprintf(path, sizeof(path), "/proc/%d/stack", pids[i]);
		cat(path, NULL);
	}
	if (getpid() == 1)
		mount("debugfs", "/sys/kernel/debug", "debugfs", 0, NULL);
	printf("rtg: /sys/kernel/debug/sched/debug (rt_rq lines):\n");
	cat("/sys/kernel/debug/sched/debug", ".rt_");
}

static void waiter_fn(const char *grp) { (void)grp; waiter(); }
static void preempter_fn(const char *grp) { (void)grp; preempter(); }
static void changer_fn(const char *grp) { (void)grp; changer(); }

static void pid1_setup(void)
{
	mount("proc", "/proc", "proc", 0, NULL);
	mount("sysfs", "/sys", "sysfs", 0, NULL);
	mkdir("/cg", 0755);
	if (mount("cgroup", "/cg", "cgroup", 0, "cpu"))
		die("mount cgroup v1 cpu");
}

int main(int argc, char **argv)
{
	const char *cgdir = "/sys/fs/cgroup/cpu";
	char grp[256], path[300];
	int secs = 30, t, i, left, is_init = getpid() == 1;
	pid_t pids[4];		/* owner, hog, waiter, preempter or changer */
	int npids = 0, nop[1] = { 0 };

	setvbuf(stdout, NULL, _IONBF, 0);	/* keep the last lines on a crash */
	for (i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "-m") && i + 1 < argc) {
			for (mode = 2; mode > 0; mode--)
				if (!strcmp(argv[i + 1], mode_names[mode]))
					break;
			if (strcmp(argv[++i], mode_names[mode])) {
				printf("rtg: unknown mode %s\n", argv[i]);
				return 2;
			}
		} else if (!strcmp(argv[i], "-t") && i + 1 < argc) {
			secs = atoi(argv[++i]);
		} else if (argv[i][0] != '-') {
			cgdir = argv[i];
		} else {
			printf("usage: %s [-m nice|preempt|setsched] [-t seconds] [cgroup-v1-cpu-dir]\n", argv[0]);
			return 2;
		}
	}

	if (is_init) {
		pid1_setup();
		cgdir = "/cg";
	}

	snprintf(grp, sizeof(grp), "%s/rtg", cgdir);
	if (mkdir(grp, 0755) && errno != EEXIST)
		die("mkdir group");
	snprintf(path, sizeof(path), "%s/cpu.rt_runtime_us", grp);
	write_file(path, G_RUNTIME_US);

	sh = mmap(NULL, sizeof(*sh), PROT_READ | PROT_WRITE,
		  MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	if (sh == MAP_FAILED)
		die("mmap shared");
	memset(sh, 0, sizeof(*sh));

	printf("rtg: mode=%s group=%s rt_runtime_us=%s/1000000 cpu=%d waiter_cpu=%d\n",
	       mode_names[mode], grp, G_RUNTIME_US,
	       CPU_TARGET, CPU_WAITER);

	pids[npids++] = spawn(owner, grp);
	sh->owner_pid = pids[0];
	pids[npids++] = spawn(hog, grp);
	pids[npids++] = spawn(waiter_fn, grp);
	if (mode == MODE_PREEMPT)
		pids[npids++] = spawn(preempter_fn, grp);
	if (mode == MODE_SETSCHED)
		pids[npids++] = spawn(changer_fn, grp);

	for (t = 1; t <= secs; t++) {
		sleep(1);
		printf("rtg: t=%ds triggers=%ld boosted=%ld\n", t,
		       __atomic_load_n(&sh->iters, __ATOMIC_RELAXED),
		       __atomic_load_n(&sh->boosted, __ATOMIC_RELAXED));
	}

	/*
	 * The owner's boosted run time is charged to G, so G can stay
	 * throttled for minutes and its RT tasks would not get to handle
	 * SIGKILL.  Make them SCHED_OTHER first: the hog, then the waiter,
	 * which ends the owner's boost, then the owner if -m setsched left
	 * it SCHED_FIFO.  Stop the preempter or changer before that, so the
	 * owner's policy stays put.  sched_setscheduler(SCHED_OTHER) on the
	 * boosted owner would itself requeue it without DEQUEUE_MOVE, even
	 * when it is SCHED_OTHER already.
	 */
	__atomic_store_n(&sh->stop, 1, __ATOMIC_RELEASE);
	if (npids > 3) {
		kill(pids[3], SIGKILL);
		waitpid(pids[3], NULL, 0);
		pids[3] = -pids[3];
	}
	syscall(__NR_sched_setscheduler, pids[1], 0 /* SCHED_OTHER */, nop);
	syscall(__NR_sched_setscheduler, pids[2], 0, nop);
	if (syscall(__NR_sched_getscheduler, pids[0]) != 0)
		syscall(__NR_sched_setscheduler, pids[0], 0, nop);
	for (i = 0; i < 3; i++)
		kill(pids[i], SIGKILL);
	left = reap(pids, 3, 20);
	if (left) {
		printf("RESULT: STUCK: %d task(s) did not exit 20 s after SIGKILL\n", left);
		dump_stuck(pids, 3);
	} else {
		printf("RESULT: no crash after %d s: %ld triggers, %ld with the owner boosted\n",
		       secs, sh->iters, sh->boosted);
		rmdir(grp);
	}

	if (is_init)
		syscall(__NR_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2,
			LINUX_REBOOT_CMD_POWER_OFF, NULL);
	return 0;
}
