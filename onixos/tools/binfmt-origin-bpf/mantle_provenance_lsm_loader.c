// SPDX-License-Identifier: GPL-2.0
/*
 * mantle_provenance_lsm_loader.c — Pure-C libbpf loader & control tool for
 * mantle_provenance_lsm.bpf.o (Linux 7.3+ sleepable BPF LSM execve gate).
 *
 * Usage:
 *   mantle-provenance-lsm-load [--load] [--obj <path>] [--mode audit|enforce]
 *                              [--pin-link <path>] [--pin-stats <path>]
 *                              [--pin-policy <path>]
 *   mantle-provenance-lsm-load --mode audit|enforce [--pin-policy <path>]
 *   mantle-provenance-lsm-load --stats [--pin-stats <path>] [--pin-policy <path>]
 *
 * Pins:
 *   - LSM link:   /sys/fs/bpf/mantle_provenance_lsm
 *   - Stats map:  /sys/fs/bpf/mantle_provenance_stats
 *   - Policy map: /sys/fs/bpf/mantle_provenance_policy
 */

#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <bpf/bpf.h>
#include <bpf/libbpf.h>

#define DEFAULT_OBJ_PATH        "/var/lib/mantle-provenance/mantle_provenance_lsm.bpf.o"
#define DEFAULT_PIN_LINK        "/sys/fs/bpf/mantle_provenance_lsm"
#define DEFAULT_PIN_STATS       "/sys/fs/bpf/mantle_provenance_stats"
#define DEFAULT_PIN_POLICY      "/sys/fs/bpf/mantle_provenance_policy"

#define STAT_TOTAL_CHECKED      0
#define STAT_STAMPED_OK         1
#define STAT_UNSTAMPED_AUDIT    2
#define STAT_DENIED_STRICT      3

#define POLICY_MODE_AUDIT       0
#define POLICY_MODE_ENFORCE     1

static int libbpf_print_cb(enum libbpf_print_level level, const char *format,
			   va_list args)
{
	if (level == LIBBPF_DEBUG && !getenv("MANTLE_BPF_DEBUG"))
		return 0;
	return vfprintf(stderr, format, args);
}

static void print_usage(const char *argv0)
{
	fprintf(stderr,
		"usage:\n"
		"  %s [--load] [--obj <mantle_provenance_lsm.bpf.o>] [--mode audit|enforce]\n"
		"     [--pin-link <path>] [--pin-stats <path>] [--pin-policy <path>]\n"
		"  %s --mode audit|enforce [--pin-policy <path>]\n"
		"  %s --stats [--pin-stats <path>] [--pin-policy <path>]\n",
		argv0, argv0, argv0);
}

static int parse_mode(const char *arg, uint32_t *out_mode)
{
	if (strcmp(arg, "audit") == 0) {
		*out_mode = POLICY_MODE_AUDIT;
		return 0;
	}
	if (strcmp(arg, "enforce") == 0) {
		*out_mode = POLICY_MODE_ENFORCE;
		return 0;
	}
	return -EINVAL;
}

static const char *mode_to_str(uint32_t mode)
{
	return mode == POLICY_MODE_ENFORCE ? "enforce" : "audit";
}

static int remove_stale_pin(const char *pin_path)
{
	if (access(pin_path, F_OK) == 0) {
		if (unlink(pin_path) != 0) {
			fprintf(stderr, "failed to remove stale pin %s: %s\n",
				pin_path, strerror(errno));
			return -errno;
		}
	}
	return 0;
}

static int read_stat(int map_fd, uint32_t idx, uint64_t *out)
{
	uint64_t val = 0;

	if (bpf_map_lookup_elem(map_fd, &idx, &val) != 0)
		return -errno;
	*out = val;
	return 0;
}

static int cmd_stats(const char *pin_stats, const char *pin_policy)
{
	int stats_fd = -1;
	int policy_fd = -1;
	uint64_t total_checked = 0;
	uint64_t stamped_ok = 0;
	uint64_t unstamped_audit = 0;
	uint64_t denied_strict = 0;
	uint32_t key0 = 0;
	uint32_t mode = POLICY_MODE_AUDIT;
	int err = 0;

	stats_fd = bpf_obj_get(pin_stats);
	if (stats_fd < 0) {
		fprintf(stderr, "failed to open pinned stats map %s: %s\n",
			pin_stats, strerror(errno));
		return 1;
	}

	policy_fd = bpf_obj_get(pin_policy);
	if (policy_fd < 0) {
		fprintf(stderr, "failed to open pinned policy map %s: %s\n",
			pin_policy, strerror(errno));
		close(stats_fd);
		return 1;
	}

	if ((err = read_stat(stats_fd, STAT_TOTAL_CHECKED, &total_checked)) < 0 ||
	    (err = read_stat(stats_fd, STAT_STAMPED_OK, &stamped_ok)) < 0 ||
	    (err = read_stat(stats_fd, STAT_UNSTAMPED_AUDIT, &unstamped_audit)) < 0 ||
	    (err = read_stat(stats_fd, STAT_DENIED_STRICT, &denied_strict)) < 0) {
		fprintf(stderr, "failed to read stats map %s: %s\n",
			pin_stats, strerror(-err));
		goto out;
	}

	if (bpf_map_lookup_elem(policy_fd, &key0, &mode) != 0) {
		err = -errno;
		fprintf(stderr, "failed to read policy map %s: %s\n",
			pin_policy, strerror(-err));
		goto out;
	}

	printf("{\"schema\":\"mantle.provenance-lsm.stats.v1\","
	       "\"mode\":\"%s\","
	       "\"total_checked\":%llu,"
	       "\"stamped_ok\":%llu,"
	       "\"unstamped_audit\":%llu,"
	       "\"denied_strict\":%llu}\n",
	       mode_to_str(mode),
	       (unsigned long long)total_checked,
	       (unsigned long long)stamped_ok,
	       (unsigned long long)unstamped_audit,
	       (unsigned long long)denied_strict);

out:
	close(policy_fd);
	close(stats_fd);
	return err ? 1 : 0;
}

static int cmd_update_mode(const char *pin_policy, uint32_t mode)
{
	int policy_fd;
	uint32_t key0 = 0;

	policy_fd = bpf_obj_get(pin_policy);
	if (policy_fd < 0) {
		fprintf(stderr, "failed to open pinned policy map %s: %s\n",
			pin_policy, strerror(errno));
		return 1;
	}

	if (bpf_map_update_elem(policy_fd, &key0, &mode, BPF_ANY) != 0) {
		fprintf(stderr, "failed to update policy map %s: %s\n",
			pin_policy, strerror(errno));
		close(policy_fd);
		return 1;
	}

	close(policy_fd);
	printf("{\"schema\":\"mantle.provenance-lsm.policy.v1\","
	       "\"pin_policy\":\"%s\",\"mode\":\"%s\"}\n",
	       pin_policy, mode_to_str(mode));
	return 0;
}

static int cmd_load(const char *obj_path, const char *pin_link,
		    const char *pin_stats, const char *pin_policy,
		    uint32_t mode)
{
	struct bpf_object *obj = NULL;
	struct bpf_program *prog = NULL;
	struct bpf_map *stats_map = NULL;
	struct bpf_map *policy_map = NULL;
	struct bpf_link *link = NULL;
	uint32_t key0 = 0;
	int err = 0;

	obj = bpf_object__open_file(obj_path, NULL);
	if (!obj) {
		fprintf(stderr, "failed to open BPF object %s: %s\n",
			obj_path, strerror(errno));
		return 1;
	}

	err = bpf_object__load(obj);
	if (err) {
		fprintf(stderr, "failed to load BPF object %s: %d (%s)\n",
			obj_path, err, strerror(-err));
		goto cleanup;
	}

	prog = bpf_object__find_program_by_name(obj, "mantle_provenance_check");
	if (!prog) {
		fprintf(stderr, "BPF program 'mantle_provenance_check' not found in %s\n",
			obj_path);
		err = -ENOENT;
		goto cleanup;
	}

	stats_map = bpf_object__find_map_by_name(obj, "stats_map");
	if (!stats_map) {
		fprintf(stderr, "BPF map 'stats_map' not found in %s\n", obj_path);
		err = -ENOENT;
		goto cleanup;
	}

	policy_map = bpf_object__find_map_by_name(obj, "policy_map");
	if (!policy_map) {
		fprintf(stderr, "BPF map 'policy_map' not found in %s\n", obj_path);
		err = -ENOENT;
		goto cleanup;
	}

	/* Set enforcement policy before attaching the LSM hook so there is no race window. */
	if (bpf_map_update_elem(bpf_map__fd(policy_map), &key0, &mode, BPF_ANY) != 0) {
		err = -errno;
		fprintf(stderr, "failed to initialize policy_map mode=%s: %s\n",
			mode_to_str(mode), strerror(-err));
		goto cleanup;
	}

	if ((err = remove_stale_pin(pin_link)) < 0 ||
	    (err = remove_stale_pin(pin_stats)) < 0 ||
	    (err = remove_stale_pin(pin_policy)) < 0)
		goto cleanup;

	err = bpf_map__pin(stats_map, pin_stats);
	if (err) {
		fprintf(stderr, "failed to pin stats_map at %s: %d (%s)\n",
			pin_stats, err, strerror(-err));
		goto cleanup;
	}

	err = bpf_map__pin(policy_map, pin_policy);
	if (err) {
		fprintf(stderr, "failed to pin policy_map at %s: %d (%s)\n",
			pin_policy, err, strerror(-err));
		unlink(pin_stats);
		goto cleanup;
	}

	link = bpf_program__attach_lsm(prog);
	if (!link) {
		err = -errno;
		fprintf(stderr, "failed to attach LSM program 'mantle_provenance_check': %d (%s)\n",
			err, strerror(-err));
		unlink(pin_policy);
		unlink(pin_stats);
		goto cleanup;
	}

	err = bpf_link__pin(link, pin_link);
	if (err) {
		fprintf(stderr, "failed to pin LSM link at %s: %d (%s)\n",
			pin_link, err, strerror(-err));
		unlink(pin_policy);
		unlink(pin_stats);
		goto cleanup;
	}

	printf("{\"schema\":\"mantle.provenance-lsm.loaded.v1\","
	       "\"obj\":\"%s\","
	       "\"pin_link\":\"%s\","
	       "\"pin_stats\":\"%s\","
	       "\"pin_policy\":\"%s\","
	       "\"mode\":\"%s\"}\n",
	       obj_path, pin_link, pin_stats, pin_policy, mode_to_str(mode));

cleanup:
	bpf_link__destroy(link);
	bpf_object__close(obj);
	return err ? 1 : 0;
}

int main(int argc, char **argv)
{
	const char *obj_path = DEFAULT_OBJ_PATH;
	const char *pin_link = DEFAULT_PIN_LINK;
	const char *pin_stats = DEFAULT_PIN_STATS;
	const char *pin_policy = DEFAULT_PIN_POLICY;
	bool want_stats = false;
	bool want_load = false;
	bool has_mode = false;
	bool has_obj = false;
	uint32_t mode = POLICY_MODE_AUDIT;

	for (int i = 1; i < argc; i++) {
		if (strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0) {
			print_usage(argv[0]);
			return 0;
		} else if (strcmp(argv[i], "--stats") == 0) {
			want_stats = true;
		} else if (strcmp(argv[i], "--load") == 0) {
			want_load = true;
		} else if (strcmp(argv[i], "--obj") == 0 && i + 1 < argc) {
			obj_path = argv[++i];
			has_obj = true;
		} else if (strcmp(argv[i], "--pin-link") == 0 && i + 1 < argc) {
			pin_link = argv[++i];
		} else if (strcmp(argv[i], "--pin-stats") == 0 && i + 1 < argc) {
			pin_stats = argv[++i];
		} else if (strcmp(argv[i], "--pin-policy") == 0 && i + 1 < argc) {
			pin_policy = argv[++i];
		} else if (strcmp(argv[i], "--mode") == 0 && i + 1 < argc) {
			if (parse_mode(argv[++i], &mode) != 0) {
				fprintf(stderr, "invalid --mode '%s' (expected 'audit' or 'enforce')\n",
					argv[i]);
				return 2;
			}
			has_mode = true;
		} else {
			fprintf(stderr, "unknown or incomplete argument: %s\n", argv[i]);
			print_usage(argv[0]);
			return 2;
		}
	}

	libbpf_set_print(libbpf_print_cb);

	if (want_stats)
		return cmd_stats(pin_stats, pin_policy);

	/* Standalone `--mode audit|enforce` updates the already-pinned policy map live. */
	if (has_mode && !want_load && !has_obj && access(pin_policy, F_OK) == 0)
		return cmd_update_mode(pin_policy, mode);

	return cmd_load(obj_path, pin_link, pin_stats, pin_policy, mode);
}
