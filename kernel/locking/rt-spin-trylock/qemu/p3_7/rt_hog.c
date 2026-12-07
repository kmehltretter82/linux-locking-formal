// SPDX-License-Identifier: MPL-2.0
/*
 * P3.7: a SCHED_FIFO busy loop in a cgroup v1 cpu group, so that the group
 * runs out of its RT runtime every period (rt_rq->rt_runtime_lock).
 * usage: rt_hog <tasks file> <cpu> <priority>
 */
#define _GNU_SOURCE
#include <errno.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv)
{
	struct sched_param sp;
	cpu_set_t set;
	FILE *f;

	if (argc != 4) {
		fprintf(stderr, "usage: %s <tasks file> <cpu> <priority>\n", argv[0]);
		return 2;
	}
	f = fopen(argv[1], "w");
	if (!f || fprintf(f, "%d\n", getpid()) < 0 || fclose(f)) {
		printf("P37_RTG_HOG_CGROUP_FAILED errno=%d\n", errno);
		return 1;
	}
	CPU_ZERO(&set);
	CPU_SET(atoi(argv[2]), &set);
	if (sched_setaffinity(0, sizeof(set), &set)) {
		printf("P37_RTG_HOG_AFFINITY_FAILED errno=%d\n", errno);
		return 1;
	}
	sp.sched_priority = atoi(argv[3]);
	if (sched_setscheduler(0, SCHED_FIFO, &sp)) {
		printf("P37_RTG_HOG_FIFO_FAILED errno=%d (%s)\n", errno, strerror(errno));
		return 1;
	}
	printf("P37_RTG_HOG pid=%d cpu=%s prio=%s\n", getpid(), argv[2], argv[3]);
	fflush(stdout);
	for (;;)
		;
}
