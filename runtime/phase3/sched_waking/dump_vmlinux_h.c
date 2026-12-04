// SPDX-License-Identifier: MPL-2.0
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <bpf/btf.h>
#include <bpf/libbpf.h>

static void dump_printf(void *ctx, const char *fmt, va_list args)
{
	vfprintf(stdout, fmt, args);
}

int main(int argc, char **argv)
{
	struct btf *btf;
	struct btf_dump *d;
	__u32 i, cnt;
	int err;

	if (argc != 2) {
		fprintf(stderr, "usage: %s <vmlinux-or-btf-file>\n", argv[0]);
		return 1;
	}

	btf = btf__parse(argv[1], NULL);
	err = libbpf_get_error(btf);
	if (err) {
		fprintf(stderr, "btf__parse(%s) failed: %d\n", argv[1], err);
		return 1;
	}

	d = btf_dump__new(btf, dump_printf, NULL, NULL);
	err = libbpf_get_error(d);
	if (err) {
		fprintf(stderr, "btf_dump__new failed: %d\n", err);
		return 1;
	}

	printf("#ifndef __VMLINUX_H__\n#define __VMLINUX_H__\n\n");
	printf("#pragma clang attribute push (__attribute__((preserve_access_index)), apply_to = record)\n\n");
	cnt = btf__type_cnt(btf);
	for (i = 1; i < cnt; i++) {
		err = btf_dump__dump_type(d, i);
		if (err) {
			fprintf(stderr, "btf_dump__dump_type(%u) failed: %d\n", i, err);
			return 1;
		}
	}
	printf("\n#pragma clang attribute pop\n");
	printf("#endif /* __VMLINUX_H__ */\n");

	btf_dump__free(d);
	btf__free(btf);
	return 0;
}
