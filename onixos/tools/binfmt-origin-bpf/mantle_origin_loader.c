// SPDX-License-Identifier: GPL-2.0
/*
 * mantle_origin_loader.c — Minimal pure-C libbpf loader for mantle_origin.bpf.o
 *
 * Usage:
 *   mantle-origin-load <path-to-mantle_origin.bpf.o> <pin-path>
 *
 * Opens the BPF object, loads it into the kernel, attaches the
 * `mantle_origin` binfmt_misc_ops struct_ops link, and pins it at <pin-path>
 * (e.g. /sys/fs/bpf/mantle_origin) so the handler stays registered after exit.
 */

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <bpf/libbpf.h>

static int libbpf_print_cb(enum libbpf_print_level level, const char *format,
			   va_list args)
{
	if (level == LIBBPF_DEBUG && !getenv("MANTLE_BPF_DEBUG"))
		return 0;
	return vfprintf(stderr, format, args);
}

int main(int argc, char **argv)
{
	const char *obj_path;
	const char *pin_path;
	struct bpf_object *obj = NULL;
	struct bpf_map *map = NULL;
	struct bpf_link *link = NULL;
	int err = 0;

	if (argc != 3) {
		fprintf(stderr, "usage: %s <mantle_origin.bpf.o> <pin-path>\n",
			argv[0]);
		return 2;
	}

	obj_path = argv[1];
	pin_path = argv[2];

	libbpf_set_print(libbpf_print_cb);

	obj = bpf_object__open_file(obj_path, NULL);
	if (!obj) {
		fprintf(stderr, "failed to open BPF object %s: %s\n", obj_path,
			strerror(errno));
		return 1;
	}

	err = bpf_object__load(obj);
	if (err) {
		fprintf(stderr, "failed to load BPF object %s: %d (%s)\n",
			obj_path, err, strerror(-err));
		goto cleanup;
	}

	map = bpf_object__find_map_by_name(obj, "mantle_origin");
	if (!map) {
		fprintf(stderr, "struct_ops map 'mantle_origin' not found in %s\n",
			obj_path);
		err = -ENOENT;
		goto cleanup;
	}

	/* Remove stale pin if present before re-pinning */
	if (access(pin_path, F_OK) == 0) {
		if (unlink(pin_path) != 0) {
			fprintf(stderr, "failed to remove stale pin %s: %s\n",
				pin_path, strerror(errno));
			err = -errno;
			goto cleanup;
		}
	}

	link = bpf_map__attach_struct_ops(map);
	if (!link) {
		err = -errno;
		fprintf(stderr, "failed to attach struct_ops 'mantle_origin': %d (%s)\n",
			err, strerror(-err));
		goto cleanup;
	}

	err = bpf_link__pin(link, pin_path);
	if (err) {
		fprintf(stderr, "failed to pin struct_ops link to %s: %d (%s)\n",
			pin_path, err, strerror(-err));
		goto cleanup;
	}

	printf("registered and pinned mantle_origin struct_ops link at %s\n",
	       pin_path);

cleanup:
	bpf_link__destroy(link);
	bpf_object__close(obj);
	return err ? 1 : 0;
}
