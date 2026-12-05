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

#include <bpf/bpf.h>
#include <bpf/libbpf.h>

struct bss_vars {
	uint32_t target_tgid;
	uint32_t target_waker_tid;
	uint32_t target_wakee_tid;
	uint32_t _pad;
	uint64_t seen;
	uint64_t same_task;
	uint64_t different_task;
	uint64_t target_pair;
	uint64_t target_pair_get_succeeded;
	uint64_t target_pair_get_failed;
	uint64_t attempted;
	uint64_t get_succeeded;
	uint64_t get_failed;
	uint64_t delete_errors;
};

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
 * PI-futex chain for the /proc/lockdep capture (P3.2.2): three threads on
 * PTHREAD_PRIO_INHERIT mutexes, so FUTEX_LOCK_PI blocks, the waiter boosts
 * the owner through the futex rt_mutex (its wait_lock has the separate
 * pi_futex_key class, rtmutex_api.c:281-293) and the boost walks a chain
 * of two owners (rt_mutex_adjust_prio_chain(), rt_mutex_setprio()).
 *   low  (SCHED_OTHER):    lock m1, spin 200 us, unlock
 *   mid  (SCHED_FIFO 10):  lock m2, lock m1, spin 10 us, unlock both
 *   high (SCHED_FIFO 20):  lock m2, spin 10 us, unlock
 */
struct pi_thread {
	struct pi_chain *chain;
	int role;	/* 0 low, 1 mid, 2 high */
	int cpu;
	int err;
	unsigned long rounds;
	pthread_t thr;
};

struct pi_chain {
	volatile bool *stop;
	pthread_mutex_t m1, m2;
	struct pi_thread t[3];
	int nthreads;
};

static void spin_ns(long ns)
{
	struct timespec t0, t1;

	clock_gettime(CLOCK_MONOTONIC, &t0);
	do {
		clock_gettime(CLOCK_MONOTONIC, &t1);
	} while ((t1.tv_sec - t0.tv_sec) * 1000000000L +
		 (t1.tv_nsec - t0.tv_nsec) < ns);
}

static void *pi_chain_thread(void *arg)
{
	struct pi_thread *t = arg;
	struct pi_chain *c = t->chain;
	static const int prio[3] = { 0, 10, 20 };
	int ret;

	t->err = pin_current_thread(t->cpu);
	if (t->err)
		return NULL;
	if (prio[t->role]) {
		struct sched_param sp = { .sched_priority = prio[t->role] };

		ret = pthread_setschedparam(pthread_self(), SCHED_FIFO, &sp);
		if (ret) {
			t->err = ret;
			return NULL;
		}
	}
	while (!__atomic_load_n(c->stop, __ATOMIC_ACQUIRE)) {
		switch (t->role) {
		case 0:
			if ((ret = pthread_mutex_lock(&c->m1)))
				goto fail;
			spin_ns(200000);
			pthread_mutex_unlock(&c->m1);
			usleep(50);
			break;
		case 1:
			if ((ret = pthread_mutex_lock(&c->m2)))
				goto fail;
			if ((ret = pthread_mutex_lock(&c->m1))) {
				pthread_mutex_unlock(&c->m2);
				goto fail;
			}
			spin_ns(10000);
			pthread_mutex_unlock(&c->m1);
			pthread_mutex_unlock(&c->m2);
			usleep(100);
			break;
		default:
			if ((ret = pthread_mutex_lock(&c->m2)))
				goto fail;
			spin_ns(10000);
			pthread_mutex_unlock(&c->m2);
			usleep(150);
			break;
		}
		t->rounds++;
	}
	return NULL;
fail:
	t->err = ret;
	return NULL;
}

static int start_pi_chain(struct pi_chain *c, const cpu_set_t *avail, int nr_cpus)
{
	pthread_mutexattr_t ma;

	if (pthread_mutexattr_init(&ma) ||
	    pthread_mutexattr_setprotocol(&ma, PTHREAD_PRIO_INHERIT) ||
	    pthread_mutex_init(&c->m1, &ma) || pthread_mutex_init(&c->m2, &ma)) {
		printf("PI_FUTEX_SETUP_FAILED\n");
		fflush(stdout);
		return -1;
	}
	pthread_mutexattr_destroy(&ma);
	for (int i = 0; i < 3; i++) {
		c->t[i] = (struct pi_thread){
			.chain = c,
			.role = i,
			.cpu = nth_cpu(avail, (i + 1) % nr_cpus),
		};
		if (pthread_create(&c->t[i].thr, NULL, pi_chain_thread, &c->t[i]))
			break;
		c->nthreads++;
	}
	printf("PI_FUTEX_STARTED threads=%d\n", c->nthreads);
	fflush(stdout);
	return c->nthreads == 3 ? 0 : -1;
}

static void finish_pi_chain(struct pi_chain *c)
{
	for (int i = 0; i < c->nthreads; i++)
		pthread_join(c->t[i].thr, NULL);
	printf("PI_FUTEX_SUMMARY low_rounds=%lu mid_rounds=%lu high_rounds=%lu"
	       " low_err=%d mid_err=%d high_err=%d\n",
	       c->t[0].rounds, c->t[1].rounds, c->t[2].rounds,
	       c->t[0].err, c->t[1].err, c->t[2].err);
	fflush(stdout);
}

static int libbpf_print_fn(enum libbpf_print_level level, const char *format,
			   va_list args)
{
	if (level == LIBBPF_DEBUG)
		return 0;
	return vfprintf(stderr, format, args);
}

int main(int argc, char **argv)
{
	const char *bpf_obj_path = "/bin/sched_switch_repro.bpf.o";
	const char *mode = "targeted";
	const char *prog_name = "on_sched_switch";
	int iterations = 10000;
	int duration_sec = 20;

	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--bpf") && i + 1 < argc)
			bpf_obj_path = argv[++i];
		else if (!strcmp(argv[i], "--mode") && i + 1 < argc)
			mode = argv[++i];
		else if (!strcmp(argv[i], "--prog") && i + 1 < argc)
			prog_name = argv[++i];
		else if (!strcmp(argv[i], "--iterations") && i + 1 < argc)
			iterations = atoi(argv[++i]);
		else if (!strcmp(argv[i], "--duration") && i + 1 < argc)
			duration_sec = atoi(argv[++i]);
		else {
			fprintf(stderr, "unknown arg: %s\n", argv[i]);
			return 2;
		}
	}

	struct rlimit rl = { RLIM_INFINITY, RLIM_INFINITY };
	(void)setrlimit(RLIMIT_MEMLOCK, &rl);
	struct rlimit nofile = { 65536, 65536 };
	(void)setrlimit(RLIMIT_NOFILE, &nofile);
	libbpf_set_print(libbpf_print_fn);

	cpu_set_t avail;
	if (sched_getaffinity(0, sizeof(avail), &avail) != 0) {
		perror("sched_getaffinity");
		return 1;
	}
	int nr_cpus = CPU_COUNT(&avail);
	int waker_cpu = nth_cpu(&avail, 0);
	int wakee_cpu = nth_cpu(&avail, nr_cpus > 1 ? 1 : 0);

	printf("REPRO_START mode=%s nr_cpus=%d waker_cpu=%d wakee_cpu=%d iterations=%d duration=%d\n",
	       mode, nr_cpus, waker_cpu, wakee_cpu, iterations, duration_sec);
	fflush(stdout);

	struct bpf_object *obj = bpf_object__open_file(bpf_obj_path, NULL);
	if (libbpf_get_error(obj)) {
		fprintf(stderr, "bpf_object__open_file failed: %ld\n",
			libbpf_get_error(obj));
		return 1;
	}
	if (bpf_object__load(obj) != 0) {
		fprintf(stderr, "bpf_object__load failed\n");
		return 1;
	}

	struct bpf_map *bss_map = NULL;
	struct bpf_map *map_iter;
	bpf_object__for_each_map(map_iter, obj) {
		const char *mname = bpf_map__name(map_iter);
		if (mname && strstr(mname, ".bss")) {
			bss_map = map_iter;
			break;
		}
	}
	if (!bss_map) {
		fprintf(stderr, "failed to find .bss map\n");
		return 1;
	}
	size_t bss_sz = bpf_map__value_size(bss_map);
	int bss_fd = bpf_map__fd(bss_map);
	struct bss_vars *bss = mmap(NULL, bss_sz, PROT_READ | PROT_WRITE,
				    MAP_SHARED, bss_fd, 0);
	if (bss == MAP_FAILED) {
		perror("mmap .bss");
		return 1;
	}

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

	if (!strcmp(mode, "targeted")) {
		bss->target_tgid = (uint32_t)getpid();
		bss->target_waker_tid = (uint32_t)syscall(SYS_gettid);
		bss->target_wakee_tid = (uint32_t)__atomic_load_n(&pair.wakee_tid, __ATOMIC_ACQUIRE);
	} else {
		/* Unfiltered system-wide sched_waking just like RFC v1 */
		bss->target_tgid = 0;
		bss->target_waker_tid = 0;
		bss->target_wakee_tid = 0;
	}

	struct bpf_program *prog = bpf_object__find_program_by_name(obj, prog_name);
	if (!prog) {
		fprintf(stderr, "failed to find %s prog\n", prog_name);
		return 1;
	}
	struct bpf_link *link = bpf_program__attach(prog);
	if (libbpf_get_error(link)) {
		fprintf(stderr, "bpf_program__attach failed: %ld\n",
			libbpf_get_error(link));
		return 1;
	}
	printf("REPRO_ATTACHED mode=%s\n", mode);
	fflush(stdout);

	volatile bool stop_stress = false;
	eventfd_t val;
	int completed = 0;

	/* Initial handshake before starting stress threads */
	if (write_eventfd_retry(pair.request_fd, 1) ||
	    read_eventfd_retry(pair.ack_fd, &val)) {
		perror("initial handshake");
		return 1;
	}
	completed++;

	#define MAX_WORKERS 32
	pthread_t workers[MAX_WORKERS];
	struct stress_arg wargs[MAX_WORKERS];
	int nworkers = 0;

	for (int i = 0; i < 4; i++) {
		wargs[nworkers] = (struct stress_arg){
			.stop = &stop_stress,
			.cpu = nth_cpu(&avail, i % nr_cpus),
			.kind = (strcmp(mode, "targeted") == 0) ? 0 : (i % 3),
		};
		if (pthread_create(&workers[nworkers], NULL, allocator_stress_thread, &wargs[nworkers]) == 0)
			nworkers++;
	}

	/*
	 * P3.2.2: "sched-switch" is the P3.2 "hrtimer" workload unchanged
	 * (rfc-v1 slab churn, nanosleep threads, the deadline thread);
	 * "lockdep-graph" adds the PI-futex chain below.
	 */
	bool p32_workload = !strcmp(mode, "hrtimer") ||
			    !strcmp(mode, "sched-switch") ||
			    !strcmp(mode, "lockdep-graph");

	if (!strcmp(mode, "rfc-v1") || p32_workload) {
		for (int i = 0; i < 4; i++) {
			wargs[nworkers] = (struct stress_arg){
				.stop = &stop_stress,
				.cpu = nth_cpu(&avail, i % nr_cpus),
			};
			if (pthread_create(&workers[nworkers], NULL, cross_cpu_batch_churn_thread, &wargs[nworkers]) == 0)
				nworkers++;
		}
		for (int i = 0; i < 2; i++) {
			wargs[nworkers] = (struct stress_arg){
				.stop = &stop_stress,
				.cpu = nth_cpu(&avail, i % nr_cpus),
			};
			if (pthread_create(&workers[nworkers], NULL, udp_pingpong_thread, &wargs[nworkers]) == 0)
				nworkers++;
		}
		for (int i = 0; i < 2; i++) {
			wargs[nworkers] = (struct stress_arg){
				.stop = &stop_stress,
				.cpu = nth_cpu(&avail, (i + 2) % nr_cpus),
			};
			if (pthread_create(&workers[nworkers], NULL, fork_pipe_thread, &wargs[nworkers]) == 0)
				nworkers++;
		}
	}

	if (p32_workload) {
		/* Arm hrtimers from task context: hrtimer_start() under cpu_base->lock. */
		for (int i = 0; i < 4; i++) {
			wargs[nworkers] = (struct stress_arg){
				.stop = &stop_stress,
				.cpu = nth_cpu(&avail, i % nr_cpus),
			};
			if (pthread_create(&workers[nworkers], NULL, nanosleep_thread, &wargs[nworkers]) == 0)
				nworkers++;
		}
		wargs[nworkers] = (struct stress_arg){
			.stop = &stop_stress,
			.cpu = nth_cpu(&avail, 3 % nr_cpus),
		};
		if (pthread_create(&workers[nworkers], NULL, deadline_thread, &wargs[nworkers]) == 0)
			nworkers++;
	}

	struct pi_chain pi = { .stop = &stop_stress };
	bool pi_started = false;

	if (!strcmp(mode, "lockdep-graph"))
		pi_started = start_pi_chain(&pi, &avail, nr_cpus) == 0;

	if (!strcmp(mode, "targeted")) {
		for (int i = completed; i < iterations; i++) {
			if (write_eventfd_retry(pair.request_fd, 1) ||
			    read_eventfd_retry(pair.ack_fd, &val)) {
				perror("wake handshake");
				break;
			}
			completed++;
		}
	} else {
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
				printf("HEARTBEAT sec=%d completed=%d attempted=%llu succeeded=%llu failed=%llu\n",
				       elapsed, completed,
				       (unsigned long long)bss->attempted,
				       (unsigned long long)bss->get_succeeded,
				       (unsigned long long)bss->get_failed);
				fflush(stdout);
			}
			if (elapsed >= duration_sec)
				break;
		}
	}

	__atomic_store_n(&stop_stress, true, __ATOMIC_RELEASE);
	for (int i = 0; i < nworkers; i++)
		pthread_join(workers[i], NULL);
	if (pi_started)
		finish_pi_chain(&pi);

	__atomic_store_n(&pair.stop, true, __ATOMIC_RELEASE);
	(void)write_eventfd_retry(pair.request_fd, 1);
	pthread_join(wakee_thr, NULL);

	bpf_link__destroy(link);

	printf("RV_ALLOCATOR_REPRO_RTALLOC mode=%s completed=%d"
	       " seen=%llu same_task=%llu different_task=%llu"
	       " target_pair=%llu target_pair_get_succeeded=%llu target_pair_get_failed=%llu"
	       " attempted=%llu get_succeeded=%llu get_failed=%llu delete_errors=%llu\n",
	       mode, completed,
	       (unsigned long long)bss->seen,
	       (unsigned long long)bss->same_task,
	       (unsigned long long)bss->different_task,
	       (unsigned long long)bss->target_pair,
	       (unsigned long long)bss->target_pair_get_succeeded,
	       (unsigned long long)bss->target_pair_get_failed,
	       (unsigned long long)bss->attempted,
	       (unsigned long long)bss->get_succeeded,
	       (unsigned long long)bss->get_failed,
	       (unsigned long long)bss->delete_errors);
	fflush(stdout);

	munmap(bss, bss_sz);
	close(pair.request_fd);
	close(pair.ack_fd);
	bpf_object__close(obj);
	return 0;
}
