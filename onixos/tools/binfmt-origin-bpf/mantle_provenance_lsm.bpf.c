// SPDX-License-Identifier: GPL-2.0
/*
 * mantle_provenance_lsm.bpf.c — Linux 7.3+ sleepable BPF LSM execve provenance gate
 *
 * Enforces zero-trust ELF64 provenance for binaries executed from `/mantle/store/`:
 *   1. Fast-paths non-ELF64 executables using bprm->buf (4-byte ELF magic + ELFCLASS64 + LE).
 *   2. Resolves bprm->file->f_path via bpf_path_d_path() and checks the `/mantle/store/` prefix.
 *   3. Reads the fixed 128-byte EOF provenance trailer (`MANTLEPROV01`) at `file_size - 128`
 *      using bpf_dynptr_from_file(bprm->file, 0, &dptr) in O(1) bounded BPF instructions
 *      (zero loops, zero unbounded ELF section parsing).
 *   4. Records live counters in `stats_map`:
 *        [0] = total_checked
 *        [1] = stamped_ok
 *        [2] = unstamped_audit
 *        [3] = denied_strict
 *   5. Reads runtime enforcement mode from `policy_map`:
 *        [0] = 0 -> audit mode (allow unstamped `/mantle/store/` ELF64, increment unstamped_audit)
 *        [0] = 1 -> strict enforce mode (return -EPERM on unstamped `/mantle/store/` ELF64)
 *
 * Trailer wire layout matches `mantle/src/elf_provenance.rs` (`TRAILER_SIZE_BYTES = 128`):
 *   [0..12]   char magic[12]        = "MANTLEPROV01"
 *   [12..16]  __u32 payload_len     = byte length of preceding ELF64 .note.mantle.provenance block
 *   [16..48]  __u8 blake3[32]       = BLAKE3 digest of ELF code excluding note + trailer
 *   [48..112] __u8 ed25519_sig[64]  = Ed25519 signature bytes
 *   [112..128] char hw_kind[16]     = NUL-padded "tpm2", "apple_m1n1", or "sw_ephemeral"
 */

#include "vmlinux.h"
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_tracing.h>

char _license[] SEC("license") = "GPL";

#define EPERM                   1
#define PATH_BUF_SIZE           1024
#define MANTLE_STORE_PREFIX_LEN 14 /* "/mantle/store/" */

#define ELF64_HEADER_SIZE       64
#define ELF_NOTE_MIN_SIZE       20
#define MAX_NOTE_PAYLOAD_SIZE   65536
#define TRAILER_SIZE            128

#define STAT_TOTAL_CHECKED      0
#define STAT_STAMPED_OK         1
#define STAT_UNSTAMPED_AUDIT    2
#define STAT_DENIED_STRICT      3
#define STATS_MAP_ENTRIES       4

#define POLICY_KEY_MODE         0
#define POLICY_MODE_AUDIT       0
#define POLICY_MODE_ENFORCE     1

struct mantle_prov_trailer {
	char magic[12];
	__u32 payload_len;
	__u64 blake3_words[4];
	__u64 sig_words[8];
	char hw_kind[16];
};

_Static_assert(sizeof(struct mantle_prov_trailer) == TRAILER_SIZE,
	       "mantle_prov_trailer must be exactly 128 bytes");

struct prov_scratch {
	char path_buf[PATH_BUF_SIZE];
	struct mantle_prov_trailer trailer;
};

/*
 * Per-task scratch storage keeps sleepable execve() calls race-free across
 * preempted tasks while staying well below the 512-byte BPF stack limit.
 */
struct {
	__uint(type, BPF_MAP_TYPE_TASK_STORAGE);
	__uint(map_flags, BPF_F_NO_PREALLOC);
	__type(key, int);
	__type(value, struct prov_scratch);
} scratch_map SEC(".maps");

/*
 * Live execution telemetry counters:
 *   [0] = total_checked
 *   [1] = stamped_ok
 *   [2] = unstamped_audit
 *   [3] = denied_strict
 */
struct {
	__uint(type, BPF_MAP_TYPE_ARRAY);
	__uint(max_entries, STATS_MAP_ENTRIES);
	__type(key, __u32);
	__type(value, __u64);
} stats_map SEC(".maps");

/*
 * Runtime enforcement policy:
 *   [0] = 0 (audit) | 1 (strict enforce -> -EPERM)
 */
struct {
	__uint(type, BPF_MAP_TYPE_ARRAY);
	__uint(max_entries, 1);
	__type(key, __u32);
	__type(value, __u32);
} policy_map SEC(".maps");

static __always_inline void bump_stat(__u32 idx)
{
	__u64 *counter = bpf_map_lookup_elem(&stats_map, &idx);

	if (counter)
		__sync_fetch_and_add(counter, 1);
}

static __always_inline __u32 read_policy_mode(void)
{
	__u32 key = POLICY_KEY_MODE;
	__u32 *mode = bpf_map_lookup_elem(&policy_map, &key);

	if (!mode)
		return POLICY_MODE_AUDIT;
	return *mode;
}

static __always_inline struct prov_scratch *get_scratch(void)
{
	struct task_struct *task = bpf_get_current_task_btf();

	if (!task)
		return NULL;
	return bpf_task_storage_get(&scratch_map, task, NULL,
				    BPF_LOCAL_STORAGE_GET_F_CREATE);
}

static __always_inline bool is_elf64_le(const struct linux_binprm *bprm)
{
	return bprm->buf[0] == 0x7f && bprm->buf[1] == 'E' &&
	       bprm->buf[2] == 'L'  && bprm->buf[3] == 'F' &&
	       bprm->buf[4] == 2    && bprm->buf[5] == 1;
}

static __always_inline bool has_mantle_store_prefix(const char *p)
{
	return p[0] == '/'  && p[1] == 'm'  && p[2] == 'a'  && p[3] == 'n' &&
	       p[4] == 't'  && p[5] == 'l'  && p[6] == 'e'  && p[7] == '/' &&
	       p[8] == 's'  && p[9] == 't'  && p[10] == 'o' && p[11] == 'r' &&
	       p[12] == 'e' && p[13] == '/';
}

static __always_inline bool has_trailer_magic(const char *m)
{
	return m[0] == 'M' && m[1] == 'A' && m[2] == 'N' && m[3] == 'T' &&
	       m[4] == 'L' && m[5] == 'E' && m[6] == 'P' && m[7] == 'R' &&
	       m[8] == 'O' && m[9] == 'V' && m[10] == '0' && m[11] == '1';
}

static __always_inline bool has_valid_hw_kind(const char *k)
{
	/* "tpm2\0..." */
	if (k[0] == 't' && k[1] == 'p' && k[2] == 'm' && k[3] == '2' &&
	    k[4] == '\0')
		return true;

	/* "apple_m1n1\0..." */
	if (k[0] == 'a' && k[1] == 'p' && k[2] == 'p' && k[3] == 'l' &&
	    k[4] == 'e' && k[5] == '_' && k[6] == 'm' && k[7] == '1' &&
	    k[8] == 'n' && k[9] == '1' && k[10] == '\0')
		return true;

	/* "sw_ephemeral\0..." */
	if (k[0] == 's' && k[1] == 'w' && k[2] == '_' && k[3] == 'e' &&
	    k[4] == 'p' && k[5] == 'h' && k[6] == 'e' && k[7] == 'm' &&
	    k[8] == 'e' && k[9] == 'r' && k[10] == 'a' && k[11] == 'l' &&
	    k[12] == '\0')
		return true;

	return false;
}

static __always_inline bool trailer_has_nonzero_crypto(const struct mantle_prov_trailer *t)
{
	__u64 digest_or = t->blake3_words[0] | t->blake3_words[1] |
			  t->blake3_words[2] | t->blake3_words[3];
	__u64 sig_or = t->sig_words[0] | t->sig_words[1] |
		       t->sig_words[2] | t->sig_words[3] |
		       t->sig_words[4] | t->sig_words[5] |
		       t->sig_words[6] | t->sig_words[7];

	return digest_or != 0 && sig_or != 0;
}

/*
 * O(1) bounded verification of the 128-byte EOF MANTLEPROV01 provenance trailer.
 * Returns true iff the trailer is present, structurally valid, bounds-consistent
 * with file_size, carries non-zero digest/signature material, and names a valid
 * hardware attestation kind.
 */
static __noinline bool verify_eof_provenance_trailer(struct file *file,
						     struct mantle_prov_trailer *trailer)
{
	struct inode *inode;
	struct bpf_dynptr dptr;
	s64 file_size;
	u64 trailer_off;
	u32 payload_len;
	bool valid = false;

	inode = file->f_inode;
	if (!inode)
		return false;

	file_size = inode->i_size;
	if (file_size < (s64)(ELF64_HEADER_SIZE + ELF_NOTE_MIN_SIZE + TRAILER_SIZE))
		return false;

	trailer_off = (u64)file_size - TRAILER_SIZE;

	/* bpf_dynptr_from_file always acquires a dynptr that must be discarded. */
	if (bpf_dynptr_from_file(file, 0, &dptr) < 0)
		goto out_discard;

	if (bpf_dynptr_read(trailer, sizeof(*trailer), &dptr, trailer_off, 0) < 0)
		goto out_discard;

	if (!has_trailer_magic(trailer->magic))
		goto out_discard;

	payload_len = trailer->payload_len;
	if (payload_len < ELF_NOTE_MIN_SIZE || payload_len > MAX_NOTE_PAYLOAD_SIZE)
		goto out_discard;

	if ((u64)payload_len + ELF64_HEADER_SIZE > trailer_off)
		goto out_discard;

	if (!trailer_has_nonzero_crypto(trailer))
		goto out_discard;

	if (!has_valid_hw_kind(trailer->hw_kind))
		goto out_discard;

	valid = true;

out_discard:
	bpf_dynptr_file_discard(&dptr);
	return valid;
}

SEC("lsm.s/bprm_check_security")
int BPF_PROG(mantle_provenance_check, struct linux_binprm *bprm)
{
	struct file *file;
	struct prov_scratch *sc;
	int dlen;
	bool stamped;

	if (!is_elf64_le(bprm))
		return 0;

	file = bprm->file;
	if (!file)
		return 0;

	sc = get_scratch();
	if (!sc)
		return 0;

	dlen = bpf_path_d_path(&file->f_path, sc->path_buf, PATH_BUF_SIZE);
	if (dlen <= MANTLE_STORE_PREFIX_LEN + 1 || dlen > PATH_BUF_SIZE)
		return 0;

	if (!has_mantle_store_prefix(sc->path_buf))
		return 0;

	bump_stat(STAT_TOTAL_CHECKED);

	stamped = verify_eof_provenance_trailer(file, &sc->trailer);
	if (stamped) {
		bump_stat(STAT_STAMPED_OK);
		return 0;
	}

	if (read_policy_mode() == POLICY_MODE_ENFORCE) {
		bump_stat(STAT_DENIED_STRICT);
		return -EPERM;
	}

	bump_stat(STAT_UNSTAMPED_AUDIT);
	return 0;
}
