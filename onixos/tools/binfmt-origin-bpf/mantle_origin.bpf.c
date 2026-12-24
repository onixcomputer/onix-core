// SPDX-License-Identifier: GPL-2.0
/*
 * mantle_origin.bpf.c — Linux 7.3+ eBPF binfmt_misc struct_ops handler
 *
 * Enables relocatable $ORIGIN-based ELF64 dynamic linkers (PT_INTERP)
 * and $ORIGIN-based script shebangs (#!$ORIGIN/...) without patchelf.
 *
 * When a binary has PT_INTERP = "$ORIGIN/<relpath>", the kernel's
 * binfmt_misc invokes our match() and load() callbacks:
 *   1. match() checks whether bprm->file is an ELF64 binary whose PT_INTERP
 *      starts with "$ORIGIN/" (or a script whose shebang starts with
 *      "#!$ORIGIN/" / "#! $ORIGIN/").
 *   2. load() resolves bprm->file->f_path via bpf_path_d_path(), strips the
 *      basename to obtain $ORIGIN, appends "<relpath>", and configures the
 *      interpreter via bpf_binprm_set_flags(BPF_BINPRM_LOADER) (for ELF64)
 *      and bpf_binprm_set_interp().
 *
 * Verified live against Linux 7.3.0 BTF + BPF verifier on aspen2.
 */

#include "vmlinux.h"
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_tracing.h>

char _license[] SEC("license") = "GPL";

#define ENOEXEC           8
#define PT_INTERP         3
#define MAX_PHDRS         64
#define ORIGIN_PREFIX_LEN 8 /* "$ORIGIN/" */

#define HEAD_BUF_SIZE     256
#define PATH_BUF_SIZE     1024
#define INTERP_BUF_SIZE   512
#define OUT_BUF_SIZE      1536
#define ARG_BUF_SIZE      256

struct origin_scratch {
	char head_buf[HEAD_BUF_SIZE];
	char dir_buf[PATH_BUF_SIZE];
	char interp_buf[INTERP_BUF_SIZE];
	char out_buf[OUT_BUF_SIZE];
	char arg_buf[ARG_BUF_SIZE];
};

/*
 * Per-task scratch storage guarantees sleepable execve() calls never race
 * across preempted tasks while staying well under BPF's 512-byte stack limit.
 */
struct {
	__uint(type, BPF_MAP_TYPE_TASK_STORAGE);
	__uint(map_flags, BPF_F_NO_PREALLOC);
	__type(key, int);
	__type(value, struct origin_scratch);
} scratch_map SEC(".maps");

static __always_inline struct origin_scratch *get_scratch(void)
{
	struct task_struct *task = bpf_get_current_task_btf();

	if (!task)
		return NULL;
	return bpf_task_storage_get(&scratch_map, task, NULL,
				    BPF_LOCAL_STORAGE_GET_F_CREATE);
}

static __always_inline bool has_origin_prefix(const char *s)
{
	return s[0] == '$' && s[1] == 'O' && s[2] == 'R' && s[3] == 'I' &&
	       s[4] == 'G' && s[5] == 'I' && s[6] == 'N' && s[7] == '/';
}

/*
 * Check if bprm->buf starts with ELF64 little-endian magic, then walk its
 * program headers via bpf_dynptr_from_file() to locate PT_INTERP.
 * If PT_INTERP starts with "$ORIGIN/", copies it (NUL-terminated) into
 * out_interp and returns the string length (excluding NUL), or 0 if not matched.
 */
static __noinline int extract_elf64_origin_interp(struct linux_binprm *bprm,
						  char *out_interp)
{
	struct file *file;
	struct bpf_dynptr dptr;
	struct elf64_hdr ehdr;
	struct elf64_phdr phdr;
	u64 phoff;
	u32 phnum;
	u32 i;
	int found_len = 0;

	/* Quick reject using bprm->buf (first 256 bytes of executable) */
	if (bprm->buf[0] != 0x7f || bprm->buf[1] != 'E' ||
	    bprm->buf[2] != 'L'  || bprm->buf[3] != 'F')
		return 0;
	if (bprm->buf[4] != 2 || bprm->buf[5] != 1) /* ELFCLASS64, ELFDATA2LSB */
		return 0;

	file = bprm->file;
	if (!file)
		return 0;

	/* bpf_dynptr_from_file always acquires a dynptr that must be discarded. */
	if (bpf_dynptr_from_file(file, 0, &dptr) < 0)
		goto out_discard;

	if (bpf_dynptr_read(&ehdr, sizeof(ehdr), &dptr, 0, 0) < 0)
		goto out_discard;

	if (ehdr.e_phentsize != sizeof(struct elf64_phdr))
		goto out_discard;

	phnum = ehdr.e_phnum;
	if (phnum == 0)
		goto out_discard;
	if (phnum > MAX_PHDRS)
		phnum = MAX_PHDRS;

	phoff = ehdr.e_phoff;

	bpf_for(i, 0, phnum) {
		u64 off = phoff + (u64)i * sizeof(struct elf64_phdr);

		if (bpf_dynptr_read(&phdr, sizeof(phdr), &dptr, off, 0) < 0)
			break;

		if (phdr.p_type == PT_INTERP) {
			u32 filesz = (u32)phdr.p_filesz;

			if (filesz <= ORIGIN_PREFIX_LEN ||
			    filesz >= INTERP_BUF_SIZE)
				break;

			if (bpf_dynptr_read(out_interp, filesz, &dptr,
					    phdr.p_offset, 0) < 0)
				break;

			out_interp[filesz] = '\0';

			if (has_origin_prefix(out_interp)) {
				u32 j;
				u32 slen = 0;

				bpf_for(j, 0, INTERP_BUF_SIZE - 1) {
					u32 idx = j;
					barrier_var(idx);
					if (idx >= filesz || idx >= INTERP_BUF_SIZE - 1)
						break;
					if (out_interp[idx] == '\0')
						break;
					slen = idx + 1;
				}
				if (slen > ORIGIN_PREFIX_LEN)
					found_len = (int)slen;
			}
			break;
		}
	}

out_discard:
	bpf_dynptr_file_discard(&dptr);
	return found_len;
}

struct shebang_ctx {
	char *head_buf;
	char *out_interp;
	char *out_arg;
	u32 state; /* 0: skip lead ws, 1: read interp, 2: skip mid ws, 3: read arg, 4: done */
	u32 interp_len;
	u32 arg_len;
	u32 trimmed_arg_len;
};

static long shebang_scan_cb(u32 idx, void *data)
{
	struct shebang_ctx *ctx = data;
	u32 pos = idx + 2;
	char c;

	barrier_var(pos);
	if (pos >= HEAD_BUF_SIZE - 1 || ctx->state == 4)
		return 1;

	c = ctx->head_buf[pos];

	if (c == '\0' || c == '\n' || c == '\r') {
		ctx->state = 4;
		return 1;
	}

	if (ctx->state == 0) {
		if (c == ' ' || c == '\t')
			return 0;
		ctx->state = 1;
	}

	if (ctx->state == 1) {
		if (c == ' ' || c == '\t') {
			ctx->state = 2;
			return 0;
		}
		u32 il = ctx->interp_len;
		barrier_var(il);
		if (il >= INTERP_BUF_SIZE - 1) {
			ctx->state = 4;
			return 1;
		}
		ctx->out_interp[il] = c;
		ctx->interp_len = il + 1;
		return 0;
	}

	if (ctx->state == 2) {
		if (c == ' ' || c == '\t')
			return 0;
		ctx->state = 3;
	}

	if (ctx->state == 3) {
		u32 al = ctx->arg_len;
		barrier_var(al);
		if (al >= ARG_BUF_SIZE - 1) {
			ctx->state = 4;
			return 1;
		}
		ctx->out_arg[al] = c;
		ctx->arg_len = al + 1;
		if (c != ' ' && c != '\t')
			ctx->trimmed_arg_len = al + 1;
		return 0;
	}

	return 1;
}

/*
 * Check if bprm->buf starts with "#!$ORIGIN/..." or "#! $ORIGIN/...".
 * Extracts interpreter path into out_interp and optional single argument
 * into out_arg. Returns interpreter length (> 0) on match, 0 otherwise.
 */
static __noinline int extract_shebang_origin_interp(struct linux_binprm *bprm,
						    struct origin_scratch *sc,
						    u32 *out_arg_len)
{
	struct shebang_ctx ctx = {
		.head_buf = sc->head_buf,
		.out_interp = sc->interp_buf,
		.out_arg = sc->arg_buf,
		.state = 0,
		.interp_len = 0,
		.arg_len = 0,
		.trimmed_arg_len = 0,
	};
	u32 il;
	u32 al;

	*out_arg_len = 0;

	if (bprm->buf[0] != '#' || bprm->buf[1] != '!')
		return 0;

	if (bpf_probe_read_kernel(sc->head_buf, HEAD_BUF_SIZE, bprm->buf) < 0)
		return 0;

	bpf_loop(HEAD_BUF_SIZE - 3, shebang_scan_cb, &ctx, 0);

	il = ctx.interp_len;
	barrier_var(il);
	if (il <= ORIGIN_PREFIX_LEN || il >= INTERP_BUF_SIZE)
		return 0;
	sc->interp_buf[il] = '\0';

	if (!has_origin_prefix(sc->interp_buf))
		return 0;

	al = ctx.trimmed_arg_len;
	barrier_var(al);
	if (al >= ARG_BUF_SIZE)
		al = ARG_BUF_SIZE - 1;
	sc->arg_buf[al] = '\0';
	*out_arg_len = al;

	return (int)il;
}

struct path_build_ctx {
	struct origin_scratch *sc;
	u32 path_str_len;
	u32 dir_len;
	u32 suffix_len;
	int slash_pos;
};

static long find_last_slash_cb(u32 idx, void *data)
{
	struct path_build_ctx *ctx = data;

	barrier_var(idx);
	if (idx >= ctx->path_str_len || idx >= PATH_BUF_SIZE)
		return 1;
	if (ctx->sc->dir_buf[idx] == '/')
		ctx->slash_pos = (int)idx;
	return 0;
}

static long copy_dir_cb(u32 idx, void *data)
{
	struct path_build_ctx *ctx = data;

	barrier_var(idx);
	if (idx >= ctx->dir_len || idx >= PATH_BUF_SIZE || idx >= OUT_BUF_SIZE - 1)
		return 1;
	ctx->sc->out_buf[idx] = ctx->sc->dir_buf[idx];
	return 0;
}

static long copy_suffix_cb(u32 idx, void *data)
{
	struct path_build_ctx *ctx = data;
	u32 src_idx = 7 + idx;
	u32 dst_idx = ctx->dir_len + idx;

	if (idx >= ctx->suffix_len)
		return 1;
	barrier_var(src_idx);
	barrier_var(dst_idx);
	if (src_idx >= INTERP_BUF_SIZE || dst_idx >= OUT_BUF_SIZE - 1)
		return 1;
	ctx->sc->out_buf[dst_idx] = ctx->sc->interp_buf[src_idx];
	return 0;
}

SEC("struct_ops.s/match")
bool BPF_PROG(mantle_origin_match, struct linux_binprm *bprm)
{
	struct origin_scratch *sc;
	u32 arg_len = 0;

	sc = get_scratch();
	if (!sc)
		return false;

	if (extract_elf64_origin_interp(bprm, sc->interp_buf) > 0)
		return true;

	if (extract_shebang_origin_interp(bprm, sc, &arg_len) > 0)
		return true;

	return false;
}

SEC("struct_ops.s/load")
int BPF_PROG(mantle_origin_load, struct linux_binprm *bprm)
{
	struct origin_scratch *sc;
	struct file *file;
	struct path_build_ctx pctx;
	int interp_len;
	int dlen;
	u32 arg_len = 0;
	bool is_elf = false;
	u32 total_len;
	int ret;

	sc = get_scratch();
	if (!sc)
		return -ENOEXEC;

	interp_len = extract_elf64_origin_interp(bprm, sc->interp_buf);
	if (interp_len > 0) {
		is_elf = true;
	} else {
		interp_len = extract_shebang_origin_interp(bprm, sc, &arg_len);
		if (interp_len <= 0)
			return -ENOEXEC;
	}

	file = bprm->file;
	if (!file)
		return -ENOEXEC;

	dlen = bpf_path_d_path(&file->f_path, sc->dir_buf, PATH_BUF_SIZE);
	if (dlen <= 1 || dlen > PATH_BUF_SIZE)
		return -ENOEXEC;

	pctx.sc = sc;
	pctx.path_str_len = (u32)(dlen - 1);
	pctx.dir_len = 0;
	pctx.suffix_len = 0;
	pctx.slash_pos = -1;

	bpf_loop(PATH_BUF_SIZE, find_last_slash_cb, &pctx, 0);

	if (pctx.slash_pos < 0)
		return -ENOEXEC;

	/* dir_len is prefix before the last '/'; suffix keeps leading '/' at index 7 */
	pctx.dir_len = (u32)pctx.slash_pos;
	if (pctx.dir_len >= PATH_BUF_SIZE)
		return -ENOEXEC;

	pctx.suffix_len = (u32)interp_len - 7;
	if (pctx.suffix_len == 0 || pctx.suffix_len >= INTERP_BUF_SIZE)
		return -ENOEXEC;

	total_len = pctx.dir_len + pctx.suffix_len;
	barrier_var(total_len);
	if (total_len == 0 || total_len >= OUT_BUF_SIZE)
		return -ENOEXEC;

	bpf_loop(PATH_BUF_SIZE, copy_dir_cb, &pctx, 0);
	bpf_loop(INTERP_BUF_SIZE, copy_suffix_cb, &pctx, 0);
	sc->out_buf[total_len] = '\0';

	if (is_elf) {
		ret = bpf_binprm_set_flags(bprm, BPF_BINPRM_LOADER);
		if (ret < 0)
			return ret;
	} else if (arg_len > 0 && arg_len < ARG_BUF_SIZE) {
		ret = bpf_binprm_set_interp_arg(bprm, sc->arg_buf, arg_len + 1);
		if (ret < 0)
			return ret;
	}

	ret = bpf_binprm_set_interp(bprm, sc->out_buf, total_len + 1);
	if (ret < 0)
		return ret;

	return 0;
}

SEC(".struct_ops.link")
struct binfmt_misc_ops mantle_origin = {
	.match = (void *)mantle_origin_match,
	.load = (void *)mantle_origin_load,
	.name = "mantle_origin",
};
