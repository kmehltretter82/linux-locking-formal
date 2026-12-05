// SPDX-License-Identifier: MPL-2.0
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>


/*
 * P3.5 runner: the P3.2 workload of repro_runner_sched_switch.c, unchanged
 * (rfc-v1 slab churn, UDP ping-pong, fork loops, nanosleep threads, the
 * deadline thread, the eventfd waker/wakee pair), with no BPF program of its
 * own: the only BPF programs in the guest are perf's.  Added: children that
 * sleep once (fork_sleep_thread below).
 */
struct wake_pair {
	int request_fd;
	int ack_fd;
	int wakee_cpu;
	int thread_err;
	pid_t wakee_tid;
	bool ready;
	bool stop;
};

struct stress_arg {
	volatile bool *stop;
	int cpu;
	int kind;
	int thread_err;
};

static int pin_current_thread(int cpu)
{
	cpu_set_t set;

	CPU_ZERO(&set);
	CPU_SET(cpu, &set);
	return pthread_setaffinity_np(pthread_self(), sizeof(set), &set);
}

static int nth_cpu(const cpu_set_t *set, int skip)
{
	for (int cpu = 0; cpu < CPU_SETSIZE; cpu++) {
		if (!CPU_ISSET(cpu, set))
			continue;
		if (skip-- == 0)
			return cpu;
	}
	return -1;
}

static int read_eventfd_retry(int fd, eventfd_t *value)
{
	int ret;

	do {
		ret = eventfd_read(fd, value);
	} while (ret && errno == EINTR);
	return ret;
}

static int write_eventfd_retry(int fd, eventfd_t value)
{
	int ret;

	do {
		ret = eventfd_write(fd, value);
	} while (ret && errno == EINTR);
	return ret;
}

static void *wakee_thread(void *arg)
{
	struct wake_pair *pair = arg;
	eventfd_t value;
	int ret;

	ret = pin_current_thread(pair->wakee_cpu);
	if (ret)
		__atomic_store_n(&pair->thread_err, ret, __ATOMIC_RELEASE);
	__atomic_store_n(&pair->wakee_tid, (pid_t)syscall(SYS_gettid),
			 __ATOMIC_RELEASE);
	__atomic_store_n(&pair->ready, true, __ATOMIC_RELEASE);

	while (!__atomic_load_n(&pair->stop, __ATOMIC_ACQUIRE)) {
		if (read_eventfd_retry(pair->request_fd, &value)) {
			__atomic_store_n(&pair->thread_err, errno,
					 __ATOMIC_RELEASE);
			break;
		}
		if (__atomic_load_n(&pair->stop, __ATOMIC_ACQUIRE))
			break;
		if (write_eventfd_retry(pair->ack_fd, 1)) {
			__atomic_store_n(&pair->thread_err, errno,
					 __ATOMIC_RELEASE);
			break;
		}
	}
	return NULL;
}

static void walk_proc_once(void)
{
	DIR *d = opendir("/proc");
	struct dirent *de;
	char path[128], buf[512];

	if (!d)
		return;
	while ((de = readdir(d)) != NULL) {
		if (de->d_name[0] < '0' || de->d_name[0] > '9')
			continue;
		snprintf(path, sizeof(path), "/proc/%s/stat", de->d_name);
		int fd = open(path, O_RDONLY | O_CLOEXEC);
		if (fd >= 0) {
			(void)read(fd, buf, sizeof(buf));
			close(fd);
		}
		snprintf(path, sizeof(path), "/proc/%s/status", de->d_name);
		fd = open(path, O_RDONLY | O_CLOEXEC);
		if (fd >= 0) {
			(void)read(fd, buf, sizeof(buf));
			close(fd);
		}
	}
	closedir(d);
}

static void *allocator_stress_thread(void *arg)
{
	struct stress_arg *stress = arg;
	char buf[4096];
	int pipefd[2], sockfd[2];
	unsigned long iter = 0;

	stress->thread_err = pin_current_thread(stress->cpu);
	if (stress->thread_err)
		return NULL;
	memset(buf, 0x5a, sizeof(buf));

	while (!__atomic_load_n(stress->stop, __ATOMIC_ACQUIRE)) {
		if (!socketpair(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0, sockfd)) {
			/* Allocate sk_buff / small kmalloc slabs matching task_storage sizes */
			for (int k = 0; k < 4; k++) {
				char msg[64] = { (char)k };
				(void)send(sockfd[0], msg, sizeof(msg), MSG_DONTWAIT);
			}
			close(sockfd[0]);
			close(sockfd[1]);
		}
		if (!pipe2(pipefd, O_CLOEXEC | O_NONBLOCK)) {
			(void)write(pipefd[1], buf, 128);
			close(pipefd[0]);
			close(pipefd[1]);
		}
		if ((stress->kind == 1) && (iter % 16 == 0)) {
			char tpath[64];
			snprintf(tpath, sizeof(tpath), "/tmp/churn-%d-%lu",
				 stress->cpu, iter & 31);
			int fd = open(tpath, O_CREAT | O_TRUNC | O_WRONLY | O_CLOEXEC, 0600);
			if (fd >= 0) {
				for (int b = 0; b < 4; b++)
					(void)write(fd, buf, sizeof(buf));
				close(fd);
				unlink(tpath);
			}
		} else if ((stress->kind == 2) && (iter % 32 == 0)) {
			walk_proc_once();
		} else {
			int fd = open("/proc/self/stat", O_RDONLY | O_CLOEXEC);
			if (fd >= 0) {
				(void)read(fd, buf, 64);
				close(fd);
			}
		}
		iter++;
	}
	return NULL;
}

static void *udp_pingpong_thread(void *arg)
{
	struct stress_arg *stress = arg;
	int s1 = -1, s2 = -1;
	struct sockaddr_in a1 = { .sin_family = AF_INET }, a2 = { .sin_family = AF_INET };
	socklen_t len = sizeof(a1);
	char pkt[64] = "ping";

	stress->thread_err = pin_current_thread(stress->cpu);
	s1 = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
	s2 = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
	if (s1 < 0 || s2 < 0)
		goto out;
	a1.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	a2.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	if (bind(s1, (struct sockaddr *)&a1, sizeof(a1)) < 0 ||
	    getsockname(s1, (struct sockaddr *)&a1, &len) < 0)
		goto out;
	len = sizeof(a2);
	if (bind(s2, (struct sockaddr *)&a2, sizeof(a2)) < 0 ||
	    getsockname(s2, (struct sockaddr *)&a2, &len) < 0)
		goto out;

	while (!__atomic_load_n(stress->stop, __ATOMIC_ACQUIRE)) {
		(void)sendto(s1, pkt, sizeof(pkt), MSG_DONTWAIT,
			     (struct sockaddr *)&a2, sizeof(a2));
		(void)recv(s2, pkt, sizeof(pkt), MSG_DONTWAIT);
	}
out:
	if (s1 >= 0)
		close(s1);
	if (s2 >= 0)
		close(s2);
	return NULL;
}

static void *cross_cpu_batch_churn_thread(void *arg)
{
	/*
	 * Create batches of 256 pipes resized to 4 pages (4 * 40B = 160B ->
	 * kmalloc-cg-192, matching bpf_local_storage_elem and bpf_local_storage)
	 * on one CPU, then migrate to another CPU to close them so per-CPU
	 * sheaves overflow into barn->lock and n->list_lock.
	 */
	struct stress_arg *stress = arg;
	int (*batch)[2] = calloc(256, sizeof(*batch));

	if (!batch)
		return NULL;
	stress->thread_err = pin_current_thread(stress->cpu);

	while (!__atomic_load_n(stress->stop, __ATOMIC_ACQUIRE)) {
		int n = 0;
		pin_current_thread(stress->cpu);
		for (int i = 0; i < 256; i++) {
			if (pipe2(batch[n], O_CLOEXEC | O_NONBLOCK) == 0) {
				(void)fcntl(batch[n][0], F_SETPIPE_SZ, 4 * 4096);
				n++;
			}
		}
		pin_current_thread((stress->cpu + 1) % 4);
		for (int i = 0; i < n; i++) {
			close(batch[i][0]);
			close(batch[i][1]);
		}
	}
	free(batch);
	return NULL;
}

static void *fork_pipe_thread(void *arg)
{
	struct stress_arg *stress = arg;

	stress->thread_err = pin_current_thread(stress->cpu);
	while (!__atomic_load_n(stress->stop, __ATOMIC_ACQUIRE)) {
		int pfd[2];
		if (pipe2(pfd, O_CLOEXEC) != 0)
			continue;
		pid_t pid = fork();
		if (pid == 0) {
			char c = 'x';
			close(pfd[0]);
			(void)write(pfd[1], &c, 1);
			close(pfd[1]);
			_exit(0);
		} else if (pid > 0) {
			char c;
			close(pfd[1]);
			(void)read(pfd[0], &c, 1);
			close(pfd[0]);
			(void)waitpid(pid, NULL, 0);
		} else {
			close(pfd[0]);
			close(pfd[1]);
			usleep(1000);
		}
	}
	return NULL;
}

static void *nanosleep_thread(void *arg)
{
	struct stress_arg *stress = arg;
	struct timespec ts = { .tv_sec = 0, .tv_nsec = 20000 };

	stress->thread_err = pin_current_thread(stress->cpu);
	while (!__atomic_load_n(stress->stop, __ATOMIC_ACQUIRE))
		(void)clock_nanosleep(CLOCK_MONOTONIC, 0, &ts, NULL);
	return NULL;
}

struct p32_sched_attr {
	uint32_t size;
	uint32_t sched_policy;
	uint64_t sched_flags;
	int32_t sched_nice;
	uint32_t sched_priority;
	uint64_t sched_runtime;
	uint64_t sched_deadline;
	uint64_t sched_period;
};

/* SCHED_DEADLINE task that runs out of runtime and sleeps: dl timers. */
static void *deadline_thread(void *arg)
{
	struct stress_arg *stress = arg;
	struct p32_sched_attr attr = {
		.size = sizeof(attr),
		.sched_policy = 6, /* SCHED_DEADLINE */
		.sched_runtime = 2 * 1000 * 1000,
		.sched_deadline = 10 * 1000 * 1000,
		.sched_period = 10 * 1000 * 1000,
	};
	struct timespec ts = { .tv_sec = 0, .tv_nsec = 500000 };

	stress->thread_err = pin_current_thread(stress->cpu);
	if (syscall(SYS_sched_setattr, 0, &attr, 0)) {
		printf("DEADLINE_SETATTR_FAILED errno=%d\n", errno);
		fflush(stdout);
		return NULL;
	}
	while (!__atomic_load_n(stress->stop, __ATOMIC_ACQUIRE)) {
		struct timespec t0, t1;

		clock_gettime(CLOCK_MONOTONIC, &t0);
		do {
			clock_gettime(CLOCK_MONOTONIC, &t1);
		} while ((t1.tv_sec - t0.tv_sec) * 1000000000L +
			 (t1.tv_nsec - t0.tv_nsec) < 3000000L);
		(void)clock_nanosleep(CLOCK_MONOTONIC, 0, &ts, NULL);
	}
	return NULL;
}

/*
 * perf's off-CPU program creates task storage for a task when it switches out
 * a user task that goes to sleep (off_cpu.bpf.c can_record(): no PF_KTHREAD,
 * TASK_INTERRUPTIBLE or TASK_UNINTERRUPTIBLE), and kwork top creates it for
 * every task on its first switch-in (kwork_top.bpf.c on_sched_in()).  Neither
 * deletes it, so a long-lived task allocates once.  The children of
 * fork_pipe_thread() exit without sleeping; each child here sleeps once
 * before it exits, so it is new to both programs.
 */
static unsigned long fork_sleep_children;

static void *fork_sleep_thread(void *arg)
{
	struct stress_arg *stress = arg;
	struct timespec ts = { .tv_sec = 0, .tv_nsec = 50000 };

	stress->thread_err = pin_current_thread(stress->cpu);
	while (!__atomic_load_n(stress->stop, __ATOMIC_ACQUIRE)) {
		pid_t pid = fork();

		if (pid == 0) {
			(void)clock_nanosleep(CLOCK_MONOTONIC, 0, &ts, NULL);
			_exit(0);
		} else if (pid > 0) {
			(void)waitpid(pid, NULL, 0);
			__atomic_fetch_add(&fork_sleep_children, 1, __ATOMIC_RELAXED);
		} else {
			usleep(1000);
		}
	}
	return NULL;
}

#define MAX_WORKERS 32

static int add_worker(pthread_t *workers, struct stress_arg *wargs, int *n,
		      void *(*fn)(void *), volatile bool *stop, int cpu, int kind)
{
	if (*n >= MAX_WORKERS)
		return -1;
	wargs[*n] = (struct stress_arg){ .stop = stop, .cpu = cpu, .kind = kind };
	if (pthread_create(&workers[*n], NULL, fn, &wargs[*n]))
		return -1;
	(*n)++;
	return 0;
}

int main(int argc, char **argv)
{
	const char *mode = "perf-tools";
	int duration_sec = 20;
	int fork_sleepers = 2;

	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--mode") && i + 1 < argc)
			mode = argv[++i];
		else if (!strcmp(argv[i], "--duration") && i + 1 < argc)
			duration_sec = atoi(argv[++i]);
		else if (!strcmp(argv[i], "--fork-sleepers") && i + 1 < argc)
			fork_sleepers = atoi(argv[++i]);
		else {
			fprintf(stderr, "unknown arg: %s\n", argv[i]);
			return 2;
		}
	}
	if (strcmp(mode, "perf-tools")) {
		fprintf(stderr, "unknown mode: %s\n", mode);
		return 2;
	}

	struct rlimit nofile = { 65536, 65536 };
	(void)setrlimit(RLIMIT_NOFILE, &nofile);

	cpu_set_t avail;
	if (sched_getaffinity(0, sizeof(avail), &avail) != 0) {
		perror("sched_getaffinity");
		return 1;
	}
	int nr_cpus = CPU_COUNT(&avail);
	int waker_cpu = nth_cpu(&avail, 0);
	int wakee_cpu = nth_cpu(&avail, nr_cpus > 1 ? 1 : 0);

	printf("REPRO_START mode=%s nr_cpus=%d waker_cpu=%d wakee_cpu=%d duration=%d fork_sleepers=%d\n",
	       mode, nr_cpus, waker_cpu, wakee_cpu, duration_sec, fork_sleepers);
	fflush(stdout);

	struct wake_pair pair = {
		.request_fd = eventfd(0, EFD_CLOEXEC),
		.ack_fd = eventfd(0, EFD_CLOEXEC),
		.wakee_cpu = wakee_cpu,
	};
	if (pair.request_fd < 0 || pair.ack_fd < 0) {
		perror("eventfd");
		return 1;
	}

	cpu_set_t waker_set;
	CPU_ZERO(&waker_set);
	CPU_SET(waker_cpu, &waker_set);
	if (sched_setaffinity(0, sizeof(waker_set), &waker_set) != 0) {
		perror("pin waker");
		return 1;
	}

	pthread_t wakee_thr;
	if (pthread_create(&wakee_thr, NULL, wakee_thread, &pair) != 0) {
		perror("pthread_create wakee");
		return 1;
	}
	for (int i = 0; i < 5000 && !__atomic_load_n(&pair.ready, __ATOMIC_ACQUIRE); i++)
		usleep(1000);
	if (!__atomic_load_n(&pair.ready, __ATOMIC_ACQUIRE)) {
		fprintf(stderr, "wakee failed to become ready\n");
		return 1;
	}

	volatile bool stop_stress = false;
	eventfd_t val;
	int completed = 0;

	if (write_eventfd_retry(pair.request_fd, 1) ||
	    read_eventfd_retry(pair.ack_fd, &val)) {
		perror("initial handshake");
		return 1;
	}
	completed++;

	pthread_t workers[MAX_WORKERS];
	struct stress_arg wargs[MAX_WORKERS];
	int n = 0;

	/* The P3.2 workload, in the order and on the CPUs of the P3.2.2 runner. */
	for (int i = 0; i < 4; i++)
		add_worker(workers, wargs, &n, allocator_stress_thread, &stop_stress,
			   nth_cpu(&avail, i % nr_cpus), i % 3);
	for (int i = 0; i < 4; i++)
		add_worker(workers, wargs, &n, cross_cpu_batch_churn_thread, &stop_stress,
			   nth_cpu(&avail, i % nr_cpus), 0);
	for (int i = 0; i < 2; i++)
		add_worker(workers, wargs, &n, udp_pingpong_thread, &stop_stress,
			   nth_cpu(&avail, i % nr_cpus), 0);
	for (int i = 0; i < 2; i++)
		add_worker(workers, wargs, &n, fork_pipe_thread, &stop_stress,
			   nth_cpu(&avail, (i + 2) % nr_cpus), 0);
	for (int i = 0; i < 4; i++)
		add_worker(workers, wargs, &n, nanosleep_thread, &stop_stress,
			   nth_cpu(&avail, i % nr_cpus), 0);
	add_worker(workers, wargs, &n, deadline_thread, &stop_stress,
		   nth_cpu(&avail, 3 % nr_cpus), 0);
	/* P3.5: children that sleep once. */
	for (int i = 0; i < fork_sleepers; i++)
		add_worker(workers, wargs, &n, fork_sleep_thread, &stop_stress,
			   nth_cpu(&avail, i % nr_cpus), 0);
	printf("REPRO_WORKERS started=%d\n", n);
	fflush(stdout);

	struct timespec start_ts, now_ts;
	clock_gettime(CLOCK_MONOTONIC, &start_ts);
	int last_sec = 0;
	while (1) {
		for (int k = 0; k < 200; k++) {
			if (write_eventfd_retry(pair.request_fd, 1) ||
			    read_eventfd_retry(pair.ack_fd, &val))
				break;
			completed++;
		}
		clock_gettime(CLOCK_MONOTONIC, &now_ts);
		int elapsed = (int)(now_ts.tv_sec - start_ts.tv_sec);
		if (elapsed > last_sec) {
			last_sec = elapsed;
			printf("HEARTBEAT sec=%d completed=%d fork_sleep_children=%lu\n",
			       elapsed, completed,
			       __atomic_load_n(&fork_sleep_children, __ATOMIC_RELAXED));
			fflush(stdout);
		}
		if (elapsed >= duration_sec)
			break;
	}

	__atomic_store_n(&stop_stress, true, __ATOMIC_RELEASE);
	for (int i = 0; i < n; i++)
		pthread_join(workers[i], NULL);

	__atomic_store_n(&pair.stop, true, __ATOMIC_RELEASE);
	(void)write_eventfd_retry(pair.request_fd, 1);
	pthread_join(wakee_thr, NULL);

	printf("RV_ALLOCATOR_REPRO_RTALLOC mode=%s completed=%d fork_sleep_children=%lu\n",
	       mode, completed, __atomic_load_n(&fork_sleep_children, __ATOMIC_RELAXED));
	fflush(stdout);
	close(pair.request_fd);
	close(pair.ack_fd);
	return 0;
}
