//! Live agent session migration (`rex-niri pour --migrate`, `--sync-git`, `--close-source`).
//!
//! Handles:
//! - Detecting migratable agent conversations (`agy`, `claude`, `omp`) from OSC 7577 resume argv
//!   with strict UUID validation (rejecting path traversal and shell metacharacters).
//! - Cleanly quiescing running source agent blocks before copying state so protobuf/JSONL files
//!   are flushed consistently.
//! - Per-conversation state transfer over argument-validated `tar` / `ssh` pipelines, deliberately
//!   NEVER touching `conversation_summaries.db` (or its `-wal`/`-shm` files).
//! - Optional `--sync-git` delta transfer using `git bundle` + tracked dirty diff (`git diff HEAD`)
//!   with fail-closed protection against overwriting dirty files on the target host.

use std::collections::{HashMap, HashSet};
use std::io::Write as _;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Component, Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

use anyhow::{Context, Result, bail, ensure};
use rexrs::AsyncRexClient;
use rexrs::api::{BlockMethod, terminal};
use serde::{Deserialize, Serialize};
use tokio::io::AsyncWriteExt;
use tokio::process::Command;

use crate::endpoint::WsTransport;
use crate::snapshot::{BlockSnapshot, shell_quote_argv};
use crate::tunnels::lookup_ssh_endpoint_for_host;
use crate::validate::{SshEndpoint, validate_host_label};

const QUIESCE_POLL_INTERVAL: Duration = Duration::from_millis(150);
const QUIESCE_FIRST_WAIT_POLLS: usize = 8;
const QUIESCE_SECOND_WAIT_POLLS: usize = 10;
const QUIESCE_FLUSH_SETTLE: Duration = Duration::from_millis(250);
const SSH_CMD_TIMEOUT: Duration = Duration::from_secs(60);

/// Exit code returned by our remote pack script when none of the conversation's files exist yet.
const REMOTE_NO_FILES_EXIT_CODE: i32 = 3;

static TEMP_FILE_SEQ: AtomicU64 = AtomicU64::new(0);

/// Supported agent runtimes for per-conversation live migration.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Hash)]
#[serde(rename_all = "snake_case")]
pub enum AgentKind {
    Agy,
    Claude,
    Omp,
}

impl AgentKind {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Agy => "agy",
            Self::Claude => "claude",
            Self::Omp => "omp",
        }
    }
}

/// Detected migratable agent conversation from a Rex block's OSC 7577 resume record.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct MigratableConversation {
    pub block_id: String,
    pub agent: AgentKind,
    pub conversation_id: String,
    pub resume_command: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cwd: Option<String>,
}

/// Result / plan for migrating a single agent conversation's on-disk state.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct MigratedConversation {
    pub block_id: String,
    pub agent: AgentKind,
    pub conversation_id: String,
    pub relative_paths: Vec<String>,
    pub quiesced: bool,
    pub status: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
}

/// Plan / execution outcome for `--sync-git` on a single unique git repository CWD.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct GitSyncPlan {
    pub cwd: String,
    pub repo_root: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub branch: Option<String>,
    pub head_sha: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub upstream: Option<String>,
    pub unpushed_commits: usize,
    pub has_tracked_dirty_diff: bool,
    pub tracked_dirty_bytes: usize,
    pub untracked_files: usize,
    pub target_repo_path: String,
    pub actions: Vec<String>,
    pub status: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
}

/// Inspected git repository state on the source host.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GitRepoState {
    pub repo_root: String,
    pub branch: Option<String>,
    pub head_sha: String,
    pub upstream: Option<String>,
    pub upstream_sha: Option<String>,
    pub unpushed_commits: usize,
    pub tracked_dirty_diff: Vec<u8>,
    pub untracked_files: usize,
}

/// Strictly validates a canonical 36-byte RFC 4122 UUID (`8-4-4-4-12` ASCII hex).
///
/// Rejects path traversal (`..`, `/`, `\`), shell metacharacters, leading dashes,
/// whitespace, control characters, and any non-UUID values.
pub fn validate_uuid(raw: &str) -> Result<String> {
    let bytes = raw.as_bytes();
    ensure!(
        bytes.len() == 36,
        "invalid conversation UUID {raw:?}: expected 36-character canonical UUID"
    );
    for (idx, &b) in bytes.iter().enumerate() {
        if matches!(idx, 8 | 13 | 18 | 23) {
            ensure!(
                b == b'-',
                "invalid conversation UUID {raw:?}: expected '-' at byte {idx}"
            );
        } else {
            ensure!(
                b.is_ascii_hexdigit(),
                "invalid conversation UUID {raw:?}: invalid character at byte {idx}"
            );
        }
    }
    Ok(raw.to_owned())
}

/// Validates a relative path passed to `tar` under a user's home directory.
///
/// Rejects absolute paths, leading `-`, `..` traversal, control characters,
/// and any `conversation_summaries.db*` SQLite files.
pub fn validate_safe_rel_path(rel: &str) -> Result<()> {
    ensure!(!rel.is_empty(), "relative path must not be empty");
    ensure!(
        !rel.starts_with('/') && !rel.starts_with('-'),
        "relative path {rel:?} must not start with '/' or '-'"
    );
    ensure!(
        !rel.chars().any(|c| c == '\0' || c.is_control()),
        "relative path {rel:?} contains control characters"
    );
    let path = Path::new(rel);
    for comp in path.components() {
        match comp {
            Component::Normal(part) => {
                let s = part.to_string_lossy();
                ensure!(
                    !s.starts_with("conversation_summaries.db"),
                    "refusing to include live SQLite database {rel:?}"
                );
            }
            _ => bail!("relative path {rel:?} contains disallowed path component"),
        }
    }
    Ok(())
}

/// Validates an absolute filesystem path (e.g. a git repo root) before using it in git/ssh calls.
pub fn validate_repo_path(path: &str) -> Result<()> {
    ensure!(!path.is_empty(), "repository path must not be empty");
    ensure!(
        path.starts_with('/'),
        "repository path {path:?} must be absolute"
    );
    ensure!(
        !path.starts_with('-'),
        "repository path {path:?} must not start with '-'"
    );
    ensure!(
        !path.chars().any(|c| c == '\0' || c.is_control()),
        "repository path {path:?} contains control characters"
    );
    for comp in Path::new(path).components() {
        if matches!(comp, Component::ParentDir) {
            bail!("repository path {path:?} must not contain '..'");
        }
    }
    Ok(())
}

/// Validates a git branch name before passing it to `git checkout -B`.
pub fn validate_git_branch_name(branch: &str) -> Result<()> {
    ensure!(!branch.is_empty(), "git branch name must not be empty");
    ensure!(
        !branch.starts_with('-') && !branch.starts_with('/') && !branch.ends_with('/'),
        "git branch name {branch:?} has unsafe leading/trailing character"
    );
    ensure!(
        !branch.contains("..") && !branch.contains("@{") && !branch.ends_with(".lock"),
        "git branch name {branch:?} contains invalid ref sequence"
    );
    ensure!(
        branch.bytes().all(|b| {
            b.is_ascii_alphanumeric() || matches!(b, b'/' | b'.' | b'_' | b'-' | b'+')
        }),
        "git branch name {branch:?} contains unsupported characters"
    );
    Ok(())
}

/// Validates a 40- or 64-char hex git commit SHA.
pub fn validate_git_sha(sha: &str) -> Result<()> {
    ensure!(
        (sha.len() == 40 || sha.len() == 64) && sha.bytes().all(|b| b.is_ascii_hexdigit()),
        "invalid git commit SHA {sha:?}"
    );
    Ok(())
}

fn program_basename(arg0: &str) -> Option<&str> {
    let trimmed = arg0.trim();
    if trimmed.is_empty() {
        return None;
    }
    Path::new(trimmed)
        .file_name()
        .and_then(|n| n.to_str())
        .filter(|s| !s.is_empty())
}

fn find_flag_value<'a>(argv: &'a [String], flags: &[&str]) -> Option<&'a str> {
    let mut idx = 1;
    while idx < argv.len() {
        let arg = argv[idx].as_str();
        for &flag in flags {
            if arg == flag {
                return argv.get(idx + 1).map(String::as_str);
            }
            if let Some(rest) = arg.strip_prefix(flag)
                && let Some(val) = rest.strip_prefix('=')
            {
                return Some(val);
            }
        }
        idx += 1;
    }
    None
}

/// Extracts a validated [`MigratableConversation`] from a block's OSC 7577 resume argv.
///
/// - Returns `Ok(None)` for non-agent commands or agent invocations without a conversation flag.
/// - Returns `Err(_)` if a recognized agent conversation flag carries a malformed, non-UUID,
///   path-traversal, or shell-metacharacter value.
pub fn extract_migratable_conversation(
    block_id: &str,
    resume_command: &[String],
    cwd: Option<&str>,
) -> Result<Option<MigratableConversation>> {
    let Some(prog) = resume_command.first().and_then(|s| program_basename(s)) else {
        return Ok(None);
    };

    let (agent, raw_id) = match prog {
        "agy" => (
            AgentKind::Agy,
            find_flag_value(resume_command, &["--conversation"]),
        ),
        "claude" => (
            AgentKind::Claude,
            find_flag_value(resume_command, &["--resume", "-r"]),
        ),
        "omp" => (
            AgentKind::Omp,
            find_flag_value(resume_command, &["--resume", "--session"]),
        ),
        _ => return Ok(None),
    };

    let Some(raw_id) = raw_id else {
        return Ok(None);
    };

    let conversation_id = validate_uuid(raw_id).with_context(|| {
        format!(
            "rejected unsafe {} conversation ID in block {:?}",
            agent.as_str(),
            block_id
        )
    })?;

    Ok(Some(MigratableConversation {
        block_id: block_id.to_owned(),
        agent,
        conversation_id,
        resume_command: resume_command.to_vec(),
        cwd: cwd.map(str::to_owned),
    }))
}

/// Detects all migratable agent conversations across a session's [`BlockSnapshot`] list.
pub fn detect_migratable_conversations(
    blocks: &[BlockSnapshot],
) -> Result<Vec<MigratableConversation>> {
    let mut out = Vec::new();
    for blk in blocks {
        let Some(ref cmd) = blk.resume_command else {
            continue;
        };
        if let Some(conv) =
            extract_migratable_conversation(&blk.block_id, cmd, blk.cwd.as_deref())?
        {
            out.push(conv);
        }
    }
    Ok(out)
}

/// Returns the exact candidate relative paths under `$HOME` for an `agy` conversation.
///
/// Deliberately excludes `conversation_summaries.db`, `-wal`, `-shm`, OAuth tokens, and settings.
pub fn agy_candidate_relative_paths(uuid: &str) -> Result<Vec<String>> {
    let id = validate_uuid(uuid)?;
    let paths = vec![
        format!(".gemini/antigravity-cli/conversations/{id}.pb"),
        format!(".gemini/antigravity-cli/brain/{id}"),
        format!(".gemini/antigravity-cli/annotations/{id}.pbtxt"),
    ];
    for p in &paths {
        validate_safe_rel_path(p)?;
    }
    Ok(paths)
}

/// Returns candidate relative paths under `$HOME` for an `omp` conversation.
pub fn omp_candidate_relative_paths(uuid: &str) -> Result<Vec<String>> {
    let id = validate_uuid(uuid)?;
    let paths = vec![
        format!(".omp/sessions/{id}.jsonl"),
        format!(".omp/agent/sessions/{id}.jsonl"),
    ];
    for p in &paths {
        validate_safe_rel_path(p)?;
    }
    Ok(paths)
}

/// Returns the existing relative paths under `home` for a specific agent conversation.
///
/// Never includes `conversation_summaries.db*`.
pub fn collect_local_conversation_paths(
    home: &Path,
    agent: AgentKind,
    uuid: &str,
) -> Result<Vec<String>> {
    let id = validate_uuid(uuid)?;
    let mut found = Vec::new();

    match agent {
        AgentKind::Agy => {
            for rel in agy_candidate_relative_paths(&id)? {
                if home.join(&rel).exists() {
                    validate_safe_rel_path(&rel)?;
                    found.push(rel);
                }
            }
        }
        AgentKind::Claude => {
            let projects_dir = home.join(".claude").join("projects");
            if let Ok(entries) = std::fs::read_dir(&projects_dir) {
                for entry in entries.flatten() {
                    let Ok(ft) = entry.file_type() else {
                        continue;
                    };
                    if !ft.is_dir() {
                        continue;
                    }
                    let Some(proj_name) = entry.file_name().to_str().map(str::to_owned) else {
                        continue;
                    };
                    if proj_name.is_empty()
                        || proj_name.starts_with('.')
                        || proj_name.contains('/')
                        || proj_name.contains('\\')
                    {
                        continue;
                    }
                    let rel = format!(".claude/projects/{proj_name}/{id}.jsonl");
                    if validate_safe_rel_path(&rel).is_ok() && home.join(&rel).is_file() {
                        found.push(rel);
                    }
                }
            }
            found.sort();
        }
        AgentKind::Omp => {
            for rel in omp_candidate_relative_paths(&id)? {
                if home.join(&rel).exists() {
                    validate_safe_rel_path(&rel)?;
                    found.push(rel);
                }
            }
        }
    }

    Ok(found)
}

/// Returns the planned relative path patterns for dry-run reporting when source files
/// cannot be inspected locally (e.g. remote source host).
pub fn candidate_paths_for_plan(agent: AgentKind, uuid: &str) -> Result<Vec<String>> {
    let id = validate_uuid(uuid)?;
    match agent {
        AgentKind::Agy => agy_candidate_relative_paths(&id),
        AgentKind::Claude => Ok(vec![format!(".claude/projects/*/{id}.jsonl")]),
        AgentKind::Omp => omp_candidate_relative_paths(&id),
    }
}

/// Builds hardened base `ssh` arguments (non-interactive, strict host key checking, no control mux).
pub fn build_ssh_base_args(ssh: &SshEndpoint) -> Vec<String> {
    let mut args = vec![
        "-o".to_owned(),
        "BatchMode=yes".to_owned(),
        "-o".to_owned(),
        "StrictHostKeyChecking=yes".to_owned(),
        "-o".to_owned(),
        "ConnectTimeout=10".to_owned(),
        "-o".to_owned(),
        "ServerAliveInterval=15".to_owned(),
        "-o".to_owned(),
        "ServerAliveCountMax=3".to_owned(),
        "-o".to_owned(),
        "ControlMaster=no".to_owned(),
        "-o".to_owned(),
        "ControlPath=none".to_owned(),
    ];
    if let Some(port) = ssh.port {
        args.push("-p".to_owned());
        args.push(port.to_string());
    }
    args.push(ssh.destination());
    args
}

/// Builds local `tar -C <home> -cf - -- <paths...>` argv with strict path validation.
pub fn build_local_tar_pack_args(home: &Path, rel_paths: &[String]) -> Result<Vec<String>> {
    ensure!(!rel_paths.is_empty(), "tar pack requires at least one path");
    let home_str = home
        .to_str()
        .ok_or_else(|| anyhow::anyhow!("home path is not valid UTF-8"))?;
    let mut args = vec![
        "-C".to_owned(),
        home_str.to_owned(),
        "-cf".to_owned(),
        "-".to_owned(),
        "--".to_owned(),
    ];
    for rel in rel_paths {
        validate_safe_rel_path(rel)?;
        args.push(rel.clone());
    }
    Ok(args)
}

/// Builds local `tar -C <home> -xf -` argv.
pub fn build_local_tar_unpack_args(home: &Path) -> Result<Vec<String>> {
    let home_str = home
        .to_str()
        .ok_or_else(|| anyhow::anyhow!("home path is not valid UTF-8"))?;
    Ok(vec![
        "-C".to_owned(),
        home_str.to_owned(),
        "-xf".to_owned(),
        "-".to_owned(),
    ])
}

/// Fixed POSIX+fish-safe remote unpack command (no single quotes or backslashes inside).
const REMOTE_TAR_UNPACK_CMD: &str = r#"sh -c 'exec tar -C "$HOME" -xf -'"#;

/// Builds validated `ssh ... sh -c 'exec tar -C "$HOME" -xf -'` argv for unpacking on `ssh`.
pub fn build_remote_tar_unpack_ssh_args(ssh: &SshEndpoint) -> Vec<String> {
    let mut args = build_ssh_base_args(ssh);
    args.push(REMOTE_TAR_UNPACK_CMD.to_owned());
    args
}

/// Builds validated `ssh ... sh -c '...' _ <uuid>` argv for packing a single conversation on a remote host.
///
/// Works cleanly regardless of whether the remote login shell is `sh`, `bash`, `zsh`, or `fish`.
pub fn build_remote_tar_pack_ssh_args(
    ssh: &SshEndpoint,
    agent: AgentKind,
    uuid: &str,
) -> Result<Vec<String>> {
    let id = validate_uuid(uuid)?;
    let script = match agent {
        AgentKind::Agy => format!(
            r#"sh -c 'cd "$HOME" || exit 1; id="$1"; set --; for p in ".gemini/antigravity-cli/conversations/$id.pb" ".gemini/antigravity-cli/brain/$id" ".gemini/antigravity-cli/annotations/$id.pbtxt"; do [ -e "$p" ] && set -- "$@" "$p"; done; [ "$#" -gt 0 ] || exit {REMOTE_NO_FILES_EXIT_CODE}; exec tar -cf - -- "$@"' _ {id}"#
        ),
        AgentKind::Claude => format!(
            r#"sh -c 'cd "$HOME" || exit 1; id="$1"; set --; for p in .claude/projects/*/"$id.jsonl"; do [ -e "$p" ] && set -- "$@" "$p"; done; [ "$#" -gt 0 ] || exit {REMOTE_NO_FILES_EXIT_CODE}; exec tar -cf - -- "$@"' _ {id}"#
        ),
        AgentKind::Omp => format!(
            r#"sh -c 'cd "$HOME" || exit 1; id="$1"; set --; for p in ".omp/sessions/$id.jsonl" ".omp/agent/sessions/$id.jsonl"; do [ -e "$p" ] && set -- "$@" "$p"; done; [ "$#" -gt 0 ] || exit {REMOTE_NO_FILES_EXIT_CODE}; exec tar -cf - -- "$@"' _ {id}"#
        ),
    };
    let mut args = build_ssh_base_args(ssh);
    args.push(script);
    Ok(args)
}

/// Copies a single conversation's files locally from `src_home` to `dst_home` via a `tar` stream pipe.
///
/// Returns the exact list of relative paths copied (never including `conversation_summaries.db*`).
pub fn copy_conversation_local_tar(
    src_home: &Path,
    dst_home: &Path,
    agent: AgentKind,
    uuid: &str,
) -> Result<Vec<String>> {
    let rel_paths = collect_local_conversation_paths(src_home, agent, uuid)?;
    if rel_paths.is_empty() {
        return Ok(Vec::new());
    }
    std::fs::create_dir_all(dst_home)
        .with_context(|| format!("failed to create destination dir {}", dst_home.display()))?;

    let pack_args = build_local_tar_pack_args(src_home, &rel_paths)?;
    let unpack_args = build_local_tar_unpack_args(dst_home)?;

    let mut packer = std::process::Command::new("tar")
        .args(&pack_args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .context("failed to spawn source tar")?;

    let pack_stdout = packer
        .stdout
        .take()
        .ok_or_else(|| anyhow::anyhow!("missing stdout pipe on source tar"))?;

    let unpacker = std::process::Command::new("tar")
        .args(&unpack_args)
        .stdin(Stdio::from(pack_stdout))
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .context("failed to spawn destination tar")?;

    let unpack_out = unpacker
        .wait_with_output()
        .context("failed waiting for destination tar")?;
    let pack_out = packer
        .wait_with_output()
        .context("failed waiting for source tar")?;

    ensure!(
        pack_out.status.success(),
        "source tar failed ({}): {}",
        pack_out.status,
        String::from_utf8_lossy(&pack_out.stderr).trim()
    );
    ensure!(
        unpack_out.status.success(),
        "destination tar failed ({}): {}",
        unpack_out.status,
        String::from_utf8_lossy(&unpack_out.stderr).trim()
    );

    Ok(rel_paths)
}

/// Resolves an [`SshEndpoint`] for `host`, consulting Rex `hosts.list` first and falling back
/// to the validated host label (for `~/.ssh/config` aliases).
pub async fn resolve_ssh_target(host: &str) -> Result<SshEndpoint> {
    validate_host_label(host)?;
    if let Ok(ep) = lookup_ssh_endpoint_for_host(host).await {
        return Ok(ep);
    }
    Ok(SshEndpoint {
        user: None,
        host: host.to_owned(),
        port: None,
        remote_socket: None,
    })
}

fn local_home_dir() -> Result<PathBuf> {
    std::env::var_os("HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .ok_or_else(|| anyhow::anyhow!("HOME environment variable is not set"))
}

/// Pipes `src_cmd` stdout directly into `dst_cmd` stdin without invoking a local shell.
async fn run_tar_pipeline(
    src_program: &str,
    src_args: &[String],
    dst_program: &str,
    dst_args: &[String],
) -> Result<bool> {
    let mut packer = Command::new(src_program)
        .args(src_args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .with_context(|| format!("failed to spawn {src_program}"))?;

    let mut unpacker = Command::new(dst_program)
        .args(dst_args)
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .with_context(|| format!("failed to spawn {dst_program}"))?;

    let mut pack_stdout = packer
        .stdout
        .take()
        .ok_or_else(|| anyhow::anyhow!("missing stdout on {src_program}"))?;
    let mut unpack_stdin = unpacker
        .stdin
        .take()
        .ok_or_else(|| anyhow::anyhow!("missing stdin on {dst_program}"))?;

    let copy_fut = async {
        let copy_res = tokio::io::copy(&mut pack_stdout, &mut unpack_stdin).await;
        let _ = unpack_stdin.shutdown().await;
        drop(unpack_stdin);
        let (pack_res, unpack_res) =
            tokio::join!(packer.wait_with_output(), unpacker.wait_with_output());
        let pack_out = pack_res.context("failed waiting for source tar/ssh")?;
        let unpack_out = unpack_res.context("failed waiting for destination tar/ssh")?;

        if pack_out.status.code() == Some(REMOTE_NO_FILES_EXIT_CODE) {
            return Ok(false);
        }
        if let Err(err) = copy_res
            && pack_out.status.success()
            && unpack_out.status.success()
        {
            return Err(err).context("tar stream copy failed");
        }
        ensure!(
            pack_out.status.success(),
            "conversation pack failed ({}): {}",
            pack_out.status,
            String::from_utf8_lossy(&pack_out.stderr).trim()
        );
        ensure!(
            unpack_out.status.success(),
            "conversation unpack failed ({}): {}",
            unpack_out.status,
            String::from_utf8_lossy(&unpack_out.stderr).trim()
        );
        Ok(true)
    };

    tokio::time::timeout(SSH_CMD_TIMEOUT, copy_fut)
        .await
        .context("conversation state transfer timed out")?
}

/// Transfers a single agent conversation's on-disk state from `source_host` to `target_host`
/// (or builds the dry-run plan when `dry_run == true`).
pub async fn transfer_conversation(
    source_host: &str,
    target_host: &str,
    conv: &MigratableConversation,
    quiesced: bool,
    dry_run: bool,
) -> Result<MigratedConversation> {
    let id = validate_uuid(&conv.conversation_id)?;
    let src_local = source_host == "local";
    let dst_local = target_host == "local";

    if source_host == target_host {
        let relative_paths = if src_local {
            local_home_dir()
                .and_then(|h| collect_local_conversation_paths(&h, conv.agent, &id))
                .unwrap_or_default()
        } else {
            candidate_paths_for_plan(conv.agent, &id)?
        };
        return Ok(MigratedConversation {
            block_id: conv.block_id.clone(),
            agent: conv.agent,
            conversation_id: id,
            relative_paths,
            quiesced,
            status: "skipped_same_host".to_owned(),
            detail: Some("source and target host are identical".to_owned()),
        });
    }

    if dry_run {
        let relative_paths = if src_local {
            let home = local_home_dir()?;
            let existing = collect_local_conversation_paths(&home, conv.agent, &id)?;
            if existing.is_empty() {
                candidate_paths_for_plan(conv.agent, &id)?
            } else {
                existing
            }
        } else {
            candidate_paths_for_plan(conv.agent, &id)?
        };
        return Ok(MigratedConversation {
            block_id: conv.block_id.clone(),
            agent: conv.agent,
            conversation_id: id,
            relative_paths,
            quiesced: false,
            status: "planned".to_owned(),
            detail: Some(format!(
                "transfer {} state {source_host} -> {target_host}",
                conv.agent.as_str()
            )),
        });
    }

    match (src_local, dst_local) {
        (true, false) => {
            let home = local_home_dir()?;
            let rel_paths = collect_local_conversation_paths(&home, conv.agent, &id)?;
            if rel_paths.is_empty() {
                return Ok(MigratedConversation {
                    block_id: conv.block_id.clone(),
                    agent: conv.agent,
                    conversation_id: id,
                    relative_paths: Vec::new(),
                    quiesced,
                    status: "not_found_on_source".to_owned(),
                    detail: Some("no local conversation state files found".to_owned()),
                });
            }
            let target_ssh = resolve_ssh_target(target_host).await?;
            let pack_args = build_local_tar_pack_args(&home, &rel_paths)?;
            let unpack_args = build_remote_tar_unpack_ssh_args(&target_ssh);
            let transferred = run_tar_pipeline("tar", &pack_args, "ssh", &unpack_args).await?;
            Ok(MigratedConversation {
                block_id: conv.block_id.clone(),
                agent: conv.agent,
                conversation_id: id,
                relative_paths: rel_paths,
                quiesced,
                status: if transferred {
                    "transferred".to_owned()
                } else {
                    "not_found_on_source".to_owned()
                },
                detail: None,
            })
        }
        (false, true) => {
            let home = local_home_dir()?;
            let source_ssh = resolve_ssh_target(source_host).await?;
            let pack_args = build_remote_tar_pack_ssh_args(&source_ssh, conv.agent, &id)?;
            let unpack_args = build_local_tar_unpack_args(&home)?;
            let transferred = run_tar_pipeline("ssh", &pack_args, "tar", &unpack_args).await?;
            let relative_paths = if transferred {
                collect_local_conversation_paths(&home, conv.agent, &id).unwrap_or_default()
            } else {
                Vec::new()
            };
            Ok(MigratedConversation {
                block_id: conv.block_id.clone(),
                agent: conv.agent,
                conversation_id: id,
                relative_paths,
                quiesced,
                status: if transferred {
                    "transferred".to_owned()
                } else {
                    "not_found_on_source".to_owned()
                },
                detail: None,
            })
        }
        (false, false) => {
            let source_ssh = resolve_ssh_target(source_host).await?;
            let target_ssh = resolve_ssh_target(target_host).await?;
            let pack_args = build_remote_tar_pack_ssh_args(&source_ssh, conv.agent, &id)?;
            let unpack_args = build_remote_tar_unpack_ssh_args(&target_ssh);
            let transferred = run_tar_pipeline("ssh", &pack_args, "ssh", &unpack_args).await?;
            let relative_paths = if transferred {
                candidate_paths_for_plan(conv.agent, &id)?
            } else {
                Vec::new()
            };
            Ok(MigratedConversation {
                block_id: conv.block_id.clone(),
                agent: conv.agent,
                conversation_id: id,
                relative_paths,
                quiesced,
                status: if transferred {
                    "transferred".to_owned()
                } else {
                    "not_found_on_source".to_owned()
                },
                detail: None,
            })
        }
        (true, true) => unreachable!("same host handled above"),
    }
}

/// Returns true when the terminal block has returned to its base shell (or exited).
pub fn is_block_at_shell(proc: &terminal::ProcessResponse) -> bool {
    if proc.last_exit.is_some() {
        return true;
    }
    match (&proc.child, &proc.foreground) {
        (_, None) => true,
        (Some(child), Some(fg)) => child.pid == fg.pid,
        (None, Some(_)) => false,
    }
}

/// Cleanly quiesces source agent blocks by sending `Ctrl-C` (`\x03`) and waiting for the
/// foreground agent process to exit back to the shell so conversation state flushes to disk.
pub async fn quiesce_source_blocks(
    client: &mut AsyncRexClient<WsTransport>,
    session_id: &str,
    conversations: &[MigratableConversation],
) -> HashMap<String, bool> {
    let mut results = HashMap::new();
    let mut seen = HashSet::new();

    for conv in conversations {
        if !seen.insert(conv.block_id.clone()) {
            continue;
        }
        let bid = &conv.block_id;
        if let Ok(proc_resp) = client
            .call(terminal::Process::new().on(session_id, bid))
            .await
            && is_block_at_shell(&proc_resp)
        {
            results.insert(bid.clone(), true);
            continue;
        }

        // First Ctrl-C to stop generation / initiate graceful exit.
        let _ = client
            .call(terminal::Write::new("\x03").on(session_id, bid))
            .await;

        let mut stopped = false;
        for _ in 0..QUIESCE_FIRST_WAIT_POLLS {
            tokio::time::sleep(QUIESCE_POLL_INTERVAL).await;
            if let Ok(proc_resp) = client
                .call(terminal::Process::new().on(session_id, bid))
                .await
                && is_block_at_shell(&proc_resp)
            {
                stopped = true;
                break;
            }
        }

        // Second Ctrl-C for TUIs that require double Ctrl-C to exit cleanly.
        if !stopped {
            let _ = client
                .call(terminal::Write::new("\x03").on(session_id, bid))
                .await;
            for _ in 0..QUIESCE_SECOND_WAIT_POLLS {
                tokio::time::sleep(QUIESCE_POLL_INTERVAL).await;
                if let Ok(proc_resp) = client
                    .call(terminal::Process::new().on(session_id, bid))
                    .await
                    && is_block_at_shell(&proc_resp)
                {
                    stopped = true;
                    break;
                }
            }
        }

        // Brief settle period for final disk flush of protobuf/JSONL files.
        tokio::time::sleep(QUIESCE_FLUSH_SETTLE).await;
        results.insert(bid.clone(), stopped);
    }

    results
}

// ============================================================================
// Optional `--sync-git` delta transfer (git bundle + tracked dirty diff)
// ============================================================================

struct ScopedTempFile {
    path: PathBuf,
}

impl ScopedTempFile {
    fn create(prefix: &str) -> Result<Self> {
        let seq = TEMP_FILE_SEQ.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "rex-niri-{prefix}-{}-{seq}.tmp",
            std::process::id()
        ));
        let file = std::fs::OpenOptions::new()
            .create_new(true)
            .write(true)
            .mode(0o600)
            .open(&path)
            .with_context(|| format!("failed to create temp file {}", path.display()))?;
        drop(file);
        Ok(Self { path })
    }
}

impl Drop for ScopedTempFile {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.path);
    }
}

fn run_local_git(cwd: &Path, args: &[&str]) -> Result<std::process::Output> {
    std::process::Command::new("git")
        .arg("-C")
        .arg(cwd)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .output()
        .with_context(|| format!("failed to run git {:?} in {}", args, cwd.display()))
}

fn run_local_git_with_stdin(
    cwd: &Path,
    args: &[&str],
    stdin_bytes: &[u8],
) -> Result<std::process::Output> {
    let mut child = std::process::Command::new("git")
        .arg("-C")
        .arg(cwd)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .with_context(|| format!("failed to spawn git {:?} in {}", args, cwd.display()))?;
    if let Some(mut stdin) = child.stdin.take() {
        stdin.write_all(stdin_bytes)?;
    }
    child
        .wait_with_output()
        .with_context(|| format!("failed waiting for git {:?} in {}", args, cwd.display()))
}

/// Inspects a local directory to determine whether it is inside a git repo and summarizes
/// its branch, HEAD, upstream, unpushed commits, and tracked dirty diff.
pub fn inspect_local_git_repo(cwd: &Path) -> Result<Option<GitRepoState>> {
    if !cwd.exists() {
        return Ok(None);
    }
    let top = run_local_git(cwd, &["rev-parse", "--show-toplevel"])?;
    if !top.status.success() {
        return Ok(None);
    }
    let repo_root = String::from_utf8_lossy(&top.stdout).trim().to_owned();
    if repo_root.is_empty() {
        return Ok(None);
    }
    let root_path = Path::new(&repo_root);

    let head_out = run_local_git(root_path, &["rev-parse", "HEAD"])?;
    if !head_out.status.success() {
        // Unborn repo with no commits yet.
        return Ok(None);
    }
    let head_sha = String::from_utf8_lossy(&head_out.stdout).trim().to_owned();
    validate_git_sha(&head_sha)?;

    let branch_out = run_local_git(root_path, &["symbolic-ref", "--short", "HEAD"])?;
    let branch = if branch_out.status.success() {
        let b = String::from_utf8_lossy(&branch_out.stdout).trim().to_owned();
        if b.is_empty() { None } else { Some(b) }
    } else {
        None
    };

    let upstream_out = run_local_git(
        root_path,
        &["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"],
    )?;
    let (upstream, upstream_sha) = if upstream_out.status.success() {
        let u = String::from_utf8_lossy(&upstream_out.stdout)
            .trim()
            .to_owned();
        let u_sha_out = run_local_git(root_path, &["rev-parse", "@{u}"])?;
        let u_sha = if u_sha_out.status.success() {
            let s = String::from_utf8_lossy(&u_sha_out.stdout).trim().to_owned();
            validate_git_sha(&s).ok().map(|_| s)
        } else {
            None
        };
        (Some(u), u_sha)
    } else {
        (None, None)
    };

    let unpushed_commits = if let Some(ref u_sha) = upstream_sha {
        let range = format!("{u_sha}..HEAD");
        let count_out = run_local_git(root_path, &["rev-list", "--count", &range])?;
        if count_out.status.success() {
            String::from_utf8_lossy(&count_out.stdout)
                .trim()
                .parse::<usize>()
                .unwrap_or(0)
        } else {
            0
        }
    } else {
        let count_out = run_local_git(
            root_path,
            &["rev-list", "--count", "HEAD", "--not", "--remotes"],
        )?;
        if count_out.status.success() {
            String::from_utf8_lossy(&count_out.stdout)
                .trim()
                .parse::<usize>()
                .unwrap_or(0)
        } else {
            0
        }
    };

    let diff_out = run_local_git(root_path, &["diff", "--binary", "HEAD"])?;
    ensure!(
        diff_out.status.success(),
        "git diff --binary HEAD failed in {repo_root}: {}",
        String::from_utf8_lossy(&diff_out.stderr).trim()
    );
    let tracked_dirty_diff = diff_out.stdout;

    let status_out = run_local_git(root_path, &["status", "--porcelain"])?;
    let untracked_files = if status_out.status.success() {
        String::from_utf8_lossy(&status_out.stdout)
            .lines()
            .filter(|l| l.starts_with("?? "))
            .count()
    } else {
        0
    };

    Ok(Some(GitRepoState {
        repo_root,
        branch,
        head_sha,
        upstream,
        upstream_sha,
        unpushed_commits,
        tracked_dirty_diff,
        untracked_files,
    }))
}

/// Builds a [`GitSyncPlan`] describing the delta transfer for an inspected [`GitRepoState`].
pub fn build_git_sync_plan(
    cwd: &str,
    state: &GitRepoState,
    same_host: bool,
    target_repo_path: String,
) -> GitSyncPlan {
    let has_tracked_dirty_diff = !state.tracked_dirty_diff.is_empty();
    let tracked_dirty_bytes = state.tracked_dirty_diff.len();
    let mut actions = Vec::new();

    if same_host {
        return GitSyncPlan {
            cwd: cwd.to_owned(),
            repo_root: state.repo_root.clone(),
            branch: state.branch.clone(),
            head_sha: state.head_sha.clone(),
            upstream: state.upstream.clone(),
            unpushed_commits: state.unpushed_commits,
            has_tracked_dirty_diff,
            tracked_dirty_bytes,
            untracked_files: state.untracked_files,
            target_repo_path,
            actions,
            status: "skipped_same_host".to_owned(),
            detail: Some("source and target host are identical".to_owned()),
        };
    }

    let short_sha = &state.head_sha[..state.head_sha.len().min(12)];
    if state.unpushed_commits > 0 {
        let branch_desc = state.branch.as_deref().unwrap_or("HEAD (detached)");
        actions.push(format!(
            "transfer {} unpushed commit(s) on {} (HEAD {}) via git bundle",
            state.unpushed_commits, branch_desc, short_sha
        ));
    }
    if has_tracked_dirty_diff {
        actions.push(format!(
            "apply uncommitted tracked diff ({tracked_dirty_bytes} bytes) via git apply"
        ));
    }
    if !actions.is_empty() {
        actions.insert(
            0,
            "verify target repo has no dirty tracked files (fail closed)".to_owned(),
        );
    }

    let status = if actions.is_empty() {
        "up_to_date".to_owned()
    } else {
        "planned".to_owned()
    };

    GitSyncPlan {
        cwd: cwd.to_owned(),
        repo_root: state.repo_root.clone(),
        branch: state.branch.clone(),
        head_sha: state.head_sha.clone(),
        upstream: state.upstream.clone(),
        unpushed_commits: state.unpushed_commits,
        has_tracked_dirty_diff,
        tracked_dirty_bytes,
        untracked_files: state.untracked_files,
        target_repo_path,
        actions,
        status,
        detail: if state.untracked_files > 0 {
            Some(format!(
                "{} untracked file(s) on source are not transferred by --sync-git",
                state.untracked_files
            ))
        } else {
            None
        },
    }
}

fn create_local_git_bundle(src_repo: &Path, base_sha: Option<&str>) -> Result<Vec<u8>> {
    let tmp = ScopedTempFile::create("git-bundle")?;
    let tmp_str = tmp
        .path
        .to_str()
        .ok_or_else(|| anyhow::anyhow!("temp bundle path is not valid UTF-8"))?;

    let range = match base_sha {
        Some(base) => {
            validate_git_sha(base)?;
            format!("{base}..HEAD")
        }
        None => "HEAD".to_owned(),
    };

    let out = run_local_git(src_repo, &["bundle", "create", tmp_str, &range])?;
    ensure!(
        out.status.success(),
        "git bundle create ({range}) failed in {}: {}",
        src_repo.display(),
        String::from_utf8_lossy(&out.stderr).trim()
    );
    let bytes = std::fs::read(&tmp.path)
        .with_context(|| format!("failed reading git bundle {}", tmp.path.display()))?;
    Ok(bytes)
}

/// Executes a local-to-local git delta sync (`git bundle` + tracked dirty diff) from `src_repo`
/// into `dst_repo`.
///
/// **Fail-closed:** refuses to overwrite any dirty tracked files in `dst_repo`.
pub fn sync_git_repo_local_to_local(src_repo: &Path, dst_repo: &Path) -> Result<GitSyncPlan> {
    let state = inspect_local_git_repo(src_repo)?
        .ok_or_else(|| anyhow::anyhow!("source {} is not a git repository", src_repo.display()))?;
    let mut plan = build_git_sync_plan(
        &src_repo.display().to_string(),
        &state,
        false,
        dst_repo.display().to_string(),
    );

    let dst_check = run_local_git(dst_repo, &["rev-parse", "--is-inside-work-tree"])?;
    ensure!(
        dst_check.status.success(),
        "target {} is not a git repository",
        dst_repo.display()
    );

    // Fail closed if target has any modified/staged tracked files.
    let dst_status = run_local_git(dst_repo, &["status", "--porcelain", "--untracked-files=no"])?;
    ensure!(
        dst_status.status.success(),
        "git status failed on target {}: {}",
        dst_repo.display(),
        String::from_utf8_lossy(&dst_status.stderr).trim()
    );
    let dirty_text = String::from_utf8_lossy(&dst_status.stdout).trim().to_owned();
    if !dirty_text.is_empty() {
        bail!(
            "refusing to overwrite dirty tracked files in target repo {}: {}",
            dst_repo.display(),
            dirty_text.lines().take(5).collect::<Vec<_>>().join(", ")
        );
    }

    let head_spec = format!("{}^{{commit}}", state.head_sha);
    let dst_has_head = run_local_git(dst_repo, &["cat-file", "-e", &head_spec])?
        .status
        .success();

    if !dst_has_head {
        let base_sha: Option<String> = if let Some(ref u_sha) = state.upstream_sha {
            let spec = format!("{u_sha}^{{commit}}");
            let dst_has_u = run_local_git(dst_repo, &["cat-file", "-e", &spec])?
                .status
                .success();
            if dst_has_u { Some(u_sha.clone()) } else { None }
        } else {
            let dst_head_out = run_local_git(dst_repo, &["rev-parse", "HEAD"])?;
            let dst_head = String::from_utf8_lossy(&dst_head_out.stdout)
                .trim()
                .to_owned();
            if dst_head_out.status.success()
                && validate_git_sha(&dst_head).is_ok()
                && run_local_git(src_repo, &["merge-base", "--is-ancestor", &dst_head, "HEAD"])?
                    .status
                    .success()
            {
                Some(dst_head)
            } else {
                None
            }
        };

        let bundle_bytes = create_local_git_bundle(src_repo, base_sha.as_deref())?;
        let dst_bundle = ScopedTempFile::create("dst-bundle")?;
        std::fs::write(&dst_bundle.path, &bundle_bytes)?;
        let dst_bundle_str = dst_bundle
            .path
            .to_str()
            .ok_or_else(|| anyhow::anyhow!("temp bundle path is not valid UTF-8"))?;

        let unbundle_out = run_local_git(dst_repo, &["bundle", "unbundle", dst_bundle_str])?;
        ensure!(
            unbundle_out.status.success(),
            "git bundle unbundle failed in {}: {}",
            dst_repo.display(),
            String::from_utf8_lossy(&unbundle_out.stderr).trim()
        );
    }

    let dst_head_now = run_local_git(dst_repo, &["rev-parse", "HEAD"])
        .ok()
        .filter(|o| o.status.success())
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_owned());

    if dst_head_now.as_deref() != Some(state.head_sha.as_str()) {
        if let Some(ref br) = state.branch {
            validate_git_branch_name(br)?;
            let co = run_local_git(dst_repo, &["checkout", "-B", br, &state.head_sha])?;
            ensure!(
                co.status.success(),
                "git checkout -B {br} failed in {}: {}",
                dst_repo.display(),
                String::from_utf8_lossy(&co.stderr).trim()
            );
        } else {
            let co = run_local_git(dst_repo, &["checkout", "--detach", &state.head_sha])?;
            ensure!(
                co.status.success(),
                "git checkout --detach failed in {}: {}",
                dst_repo.display(),
                String::from_utf8_lossy(&co.stderr).trim()
            );
        }
    }

    if !state.tracked_dirty_diff.is_empty() {
        let check = run_local_git_with_stdin(dst_repo, &["apply", "--check"], &state.tracked_dirty_diff)?;
        ensure!(
            check.status.success(),
            "refusing to apply tracked dirty diff in {} (git apply --check failed): {}",
            dst_repo.display(),
            String::from_utf8_lossy(&check.stderr).trim()
        );
        let apply = run_local_git_with_stdin(dst_repo, &["apply"], &state.tracked_dirty_diff)?;
        ensure!(
            apply.status.success(),
            "git apply failed in {}: {}",
            dst_repo.display(),
            String::from_utf8_lossy(&apply.stderr).trim()
        );
    }

    plan.status = if plan.actions.is_empty() && dst_head_now.as_deref() == Some(state.head_sha.as_str()) {
        "up_to_date".to_owned()
    } else {
        "synced".to_owned()
    };
    Ok(plan)
}

async fn run_ssh_script(
    ssh: &SshEndpoint,
    remote_cmd: &str,
    stdin_bytes: Option<&[u8]>,
) -> Result<std::process::Output> {
    let mut args = build_ssh_base_args(ssh);
    args.push(remote_cmd.to_owned());

    let mut child = Command::new("ssh")
        .args(&args)
        .stdin(if stdin_bytes.is_some() {
            Stdio::piped()
        } else {
            Stdio::null()
        })
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .context("failed to spawn ssh")?;

    if let Some(bytes) = stdin_bytes
        && let Some(mut stdin) = child.stdin.take()
    {
        stdin.write_all(bytes).await?;
        stdin.shutdown().await?;
    }

    tokio::time::timeout(SSH_CMD_TIMEOUT, child.wait_with_output())
        .await
        .context("ssh git sync command timed out")?
        .context("failed waiting for ssh git sync command")
}

/// Inspects a git repository on a remote host via SSH (no shell injection: path passed safely).
async fn inspect_remote_git_repo(source_host: &str, cwd: &str) -> Result<Option<GitRepoState>> {
    validate_repo_path(cwd)?;
    let ssh = resolve_ssh_target(source_host).await?;
    let quoted_cwd = shell_quote_argv(&[cwd.to_owned()])?;
    let script = format!(
        r#"sh -c 'cwd="$1"; [ -d "$cwd" ] || exit 4; root=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) || exit 4; head=$(git -C "$root" rev-parse HEAD 2>/dev/null) || exit 4; branch=$(git -C "$root" symbolic-ref --short HEAD 2>/dev/null || true); up=$(git -C "$root" rev-parse --abbrev-ref --symbolic-full-name "@{{u}}" 2>/dev/null || true); upsha=$(git -C "$root" rev-parse "@{{u}}" 2>/dev/null || true); if [ -n "$upsha" ]; then cnt=$(git -C "$root" rev-list --count "$upsha..HEAD" 2>/dev/null || echo 0); else cnt=$(git -C "$root" rev-list --count HEAD --not --remotes 2>/dev/null || echo 0); fi; untracked=$(git -C "$root" status --porcelain 2>/dev/null | grep -c "^?? " || true); printf "ROOT=%s\nHEAD=%s\nBRANCH=%s\nUP=%s\nUPSHA=%s\nUNPUSHED=%s\nUNTRACKED=%s\n---DIFF---\n" "$root" "$head" "$branch" "$up" "$upsha" "$cnt" "$untracked"; git -C "$root" diff --binary HEAD' _ {quoted_cwd}"#
    );

    let out = run_ssh_script(&ssh, &script, None).await?;
    if out.status.code() == Some(4) {
        return Ok(None);
    }
    ensure!(
        out.status.success(),
        "remote git inspection failed on {source_host}:{cwd}: {}",
        String::from_utf8_lossy(&out.stderr).trim()
    );

    let marker = b"---DIFF---\n";
    let Some(pos) = out
        .stdout
        .windows(marker.len())
        .position(|w| w == marker)
    else {
        bail!("malformed remote git inspection output from {source_host}:{cwd}");
    };
    let header = String::from_utf8_lossy(&out.stdout[..pos]);
    let diff_bytes = out.stdout[pos + marker.len()..].to_vec();

    let mut repo_root = String::new();
    let mut head_sha = String::new();
    let mut branch = None;
    let mut upstream = None;
    let mut upstream_sha = None;
    let mut unpushed_commits = 0usize;
    let mut untracked_files = 0usize;

    for line in header.lines() {
        if let Some(v) = line.strip_prefix("ROOT=") {
            repo_root = v.trim().to_owned();
        } else if let Some(v) = line.strip_prefix("HEAD=") {
            head_sha = v.trim().to_owned();
        } else if let Some(v) = line.strip_prefix("BRANCH=") {
            let t = v.trim();
            if !t.is_empty() {
                branch = Some(t.to_owned());
            }
        } else if let Some(v) = line.strip_prefix("UP=") {
            let t = v.trim();
            if !t.is_empty() {
                upstream = Some(t.to_owned());
            }
        } else if let Some(v) = line.strip_prefix("UPSHA=") {
            let t = v.trim();
            if validate_git_sha(t).is_ok() {
                upstream_sha = Some(t.to_owned());
            }
        } else if let Some(v) = line.strip_prefix("UNPUSHED=") {
            unpushed_commits = v.trim().parse().unwrap_or(0);
        } else if let Some(v) = line.strip_prefix("UNTRACKED=") {
            untracked_files = v.trim().parse().unwrap_or(0);
        }
    }

    validate_repo_path(&repo_root)?;
    validate_git_sha(&head_sha)?;

    Ok(Some(GitRepoState {
        repo_root,
        branch,
        head_sha,
        upstream,
        upstream_sha,
        unpushed_commits,
        tracked_dirty_diff: diff_bytes,
        untracked_files,
    }))
}

async fn create_remote_git_bundle(
    source_host: &str,
    repo_root: &str,
    base_sha: Option<&str>,
) -> Result<Vec<u8>> {
    validate_repo_path(repo_root)?;
    let ssh = resolve_ssh_target(source_host).await?;
    let range = match base_sha {
        Some(base) => {
            validate_git_sha(base)?;
            format!("{base}..HEAD")
        }
        None => "HEAD".to_owned(),
    };
    let quoted_args = shell_quote_argv(&[repo_root.to_owned(), range])?;
    let script = format!(
        r#"sh -c 'repo="$1"; range="$2"; tmp=$(mktemp) || exit 1; rc=0; if git -C "$repo" bundle create "$tmp" "$range" >/dev/null; then cat "$tmp" || rc=$?; else rc=$?; fi; rm -f "$tmp"; exit "$rc"' _ {quoted_args}"#
    );
    let out = run_ssh_script(&ssh, &script, None).await?;
    ensure!(
        out.status.success(),
        "remote git bundle create failed on {source_host}:{repo_root}: {}",
        String::from_utf8_lossy(&out.stderr).trim()
    );
    Ok(out.stdout)
}

async fn apply_git_delta_to_remote(
    target_host: &str,
    target_repo_path: &str,
    state: &GitRepoState,
    source_host: &str,
) -> Result<bool> {
    validate_repo_path(target_repo_path)?;
    validate_git_sha(&state.head_sha)?;
    if let Some(ref br) = state.branch {
        validate_git_branch_name(br)?;
    }
    let target_ssh = resolve_ssh_target(target_host).await?;

    // 1. Preflight check on target: verify repo exists, is clean (fail closed!), and check commits.
    let upsha_arg = state.upstream_sha.clone().unwrap_or_default();
    let quoted_probe =
        shell_quote_argv(&[target_repo_path.to_owned(), state.head_sha.clone(), upsha_arg])?;
    let probe_script = format!(
        r#"sh -c 'repo="$1"; head="$2"; up="$3"; [ -d "$repo" ] || exit 10; git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 11; dirty=$(git -C "$repo" status --porcelain --untracked-files=no); if [ -n "$dirty" ]; then printf "%s\n" "$dirty" >&2; exit 12; fi; has_head=0; git -C "$repo" cat-file -e "$head^{{commit}}" 2>/dev/null && has_head=1; has_up=0; if [ -n "$up" ]; then git -C "$repo" cat-file -e "$up^{{commit}}" 2>/dev/null && has_up=1; fi; cur_head=$(git -C "$repo" rev-parse HEAD 2>/dev/null || true); printf "HAS_HEAD=%s\nHAS_UP=%s\nCUR_HEAD=%s\n" "$has_head" "$has_up" "$cur_head"' _ {quoted_probe}"#
    );
    let probe_out = run_ssh_script(&target_ssh, &probe_script, None).await?;
    match probe_out.status.code() {
        Some(0) => {}
        Some(10) | Some(11) => {
            bail!("target git repository {target_host}:{target_repo_path} does not exist")
        }
        Some(12) => {
            let dirty = String::from_utf8_lossy(&probe_out.stderr);
            bail!(
                "refusing to overwrite dirty tracked files in target repo {target_host}:{target_repo_path}: {}",
                dirty.lines().take(5).collect::<Vec<_>>().join(", ")
            );
        }
        _ => {
            bail!(
                "target git preflight failed on {target_host}:{target_repo_path}: {}",
                String::from_utf8_lossy(&probe_out.stderr).trim()
            );
        }
    }

    let probe_str = String::from_utf8_lossy(&probe_out.stdout);
    let mut has_head = false;
    let mut has_up = false;
    let mut cur_head = String::new();
    for line in probe_str.lines() {
        if let Some(v) = line.strip_prefix("HAS_HEAD=") {
            has_head = v.trim() == "1";
        } else if let Some(v) = line.strip_prefix("HAS_UP=") {
            has_up = v.trim() == "1";
        } else if let Some(v) = line.strip_prefix("CUR_HEAD=") {
            cur_head = v.trim().to_owned();
        }
    }

    let mut did_work = false;

    // 2. Unbundle unpushed commits if target doesn't already have HEAD.
    if !has_head {
        let base_sha = if has_up {
            state.upstream_sha.as_deref()
        } else {
            None
        };
        let bundle_bytes = if source_host == "local" {
            create_local_git_bundle(Path::new(&state.repo_root), base_sha)?
        } else {
            create_remote_git_bundle(source_host, &state.repo_root, base_sha).await?
        };
        let quoted_repo = shell_quote_argv(&[target_repo_path.to_owned()])?;
        let unbundle_script = format!(
            r#"sh -c 'repo="$1"; tmp=$(mktemp) || exit 1; rc=0; if cat > "$tmp"; then git -C "$repo" bundle unbundle "$tmp" >/dev/null || rc=$?; else rc=$?; fi; rm -f "$tmp"; exit "$rc"' _ {quoted_repo}"#
        );
        let unbundle_out = run_ssh_script(&target_ssh, &unbundle_script, Some(&bundle_bytes)).await?;
        ensure!(
            unbundle_out.status.success(),
            "remote git bundle unbundle failed on {target_host}:{target_repo_path}: {}",
            String::from_utf8_lossy(&unbundle_out.stderr).trim()
        );
        did_work = true;
    }

    // 3. Checkout branch / HEAD if target HEAD differs.
    if cur_head != state.head_sha {
        let br_arg = state.branch.clone().unwrap_or_default();
        let quoted_co =
            shell_quote_argv(&[target_repo_path.to_owned(), state.head_sha.clone(), br_arg])?;
        let co_script = format!(
            r#"sh -c 'repo="$1"; head="$2"; br="$3"; if [ -n "$br" ]; then git -C "$repo" checkout -B "$br" "$head"; else git -C "$repo" checkout --detach "$head"; fi' _ {quoted_co}"#
        );
        let co_out = run_ssh_script(&target_ssh, &co_script, None).await?;
        ensure!(
            co_out.status.success(),
            "remote git checkout failed on {target_host}:{target_repo_path}: {}",
            String::from_utf8_lossy(&co_out.stderr).trim()
        );
        did_work = true;
    }

    // 4. Apply tracked dirty diff with `--check` first (fail closed).
    if !state.tracked_dirty_diff.is_empty() {
        let quoted_repo = shell_quote_argv(&[target_repo_path.to_owned()])?;
        let apply_script = format!(
            r#"sh -c 'repo="$1"; tmp=$(mktemp) || exit 1; rc=0; if cat > "$tmp" && git -C "$repo" apply --check "$tmp"; then git -C "$repo" apply "$tmp" || rc=$?; else rc=$?; fi; rm -f "$tmp"; exit "$rc"' _ {quoted_repo}"#
        );
        let apply_out =
            run_ssh_script(&target_ssh, &apply_script, Some(&state.tracked_dirty_diff)).await?;
        ensure!(
            apply_out.status.success(),
            "remote git apply failed (fail-closed) on {target_host}:{target_repo_path}: {}",
            String::from_utf8_lossy(&apply_out.stderr).trim()
        );
        did_work = true;
    }

    Ok(did_work)
}

/// Plans or executes `--sync-git` across all unique git repository CWDs in `blocks`.
pub async fn sync_session_git_repos(
    source_host: &str,
    target_host: &str,
    blocks: &[BlockSnapshot],
    dry_run: bool,
) -> Result<Vec<GitSyncPlan>> {
    let mut plans = Vec::new();
    let mut seen_cwds = HashSet::new();
    let mut seen_roots = HashSet::new();
    let same_host = source_host == target_host;

    for blk in blocks {
        let Some(ref cwd) = blk.cwd else {
            continue;
        };
        let cwd_trimmed = cwd.trim();
        if cwd_trimmed.is_empty() || !seen_cwds.insert(cwd_trimmed.to_owned()) {
            continue;
        }
        if validate_repo_path(cwd_trimmed).is_err() {
            continue;
        }

        let state_opt = if source_host == "local" {
            inspect_local_git_repo(Path::new(cwd_trimmed))?
        } else {
            inspect_remote_git_repo(source_host, cwd_trimmed).await?
        };

        let Some(state) = state_opt else {
            continue;
        };

        if !seen_roots.insert(state.repo_root.clone()) {
            continue;
        }

        let target_repo_path = state.repo_root.clone();
        let mut plan = build_git_sync_plan(cwd_trimmed, &state, same_host, target_repo_path.clone());

        if dry_run || same_host || plan.status == "up_to_date" {
            plans.push(plan);
            continue;
        }

        if target_host == "local" {
            if source_host == "local" {
                plans.push(plan);
                continue;
            }
            // Remote source -> local target: fail closed on dirty local target, then unbundle + apply.
            let dst_repo = Path::new(&target_repo_path);
            let dst_check = run_local_git(dst_repo, &["rev-parse", "--is-inside-work-tree"])?;
            ensure!(
                dst_check.status.success(),
                "target git repository {} does not exist",
                dst_repo.display()
            );
            let dst_status =
                run_local_git(dst_repo, &["status", "--porcelain", "--untracked-files=no"])?;
            let dirty_text = String::from_utf8_lossy(&dst_status.stdout).trim().to_owned();
            if !dirty_text.is_empty() {
                bail!(
                    "refusing to overwrite dirty tracked files in target repo {}: {}",
                    dst_repo.display(),
                    dirty_text.lines().take(5).collect::<Vec<_>>().join(", ")
                );
            }
            let head_spec = format!("{}^{{commit}}", state.head_sha);
            let dst_has_head = run_local_git(dst_repo, &["cat-file", "-e", &head_spec])?
                .status
                .success();
            if !dst_has_head {
                let base_sha = state.upstream_sha.as_deref().filter(|u| {
                    let spec = format!("{u}^{{commit}}");
                    run_local_git(dst_repo, &["cat-file", "-e", &spec])
                        .map(|o| o.status.success())
                        .unwrap_or(false)
                });
                let bundle_bytes =
                    create_remote_git_bundle(source_host, &state.repo_root, base_sha).await?;
                let tmp = ScopedTempFile::create("remote-src-bundle")?;
                std::fs::write(&tmp.path, &bundle_bytes)?;
                let tmp_str = tmp
                    .path
                    .to_str()
                    .ok_or_else(|| anyhow::anyhow!("temp bundle path not UTF-8"))?;
                let unb = run_local_git(dst_repo, &["bundle", "unbundle", tmp_str])?;
                ensure!(
                    unb.status.success(),
                    "git bundle unbundle failed in {}: {}",
                    dst_repo.display(),
                    String::from_utf8_lossy(&unb.stderr).trim()
                );
            }
            let dst_head_now = run_local_git(dst_repo, &["rev-parse", "HEAD"])
                .ok()
                .filter(|o| o.status.success())
                .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_owned());
            if dst_head_now.as_deref() != Some(state.head_sha.as_str()) {
                if let Some(ref br) = state.branch {
                    validate_git_branch_name(br)?;
                    let co = run_local_git(dst_repo, &["checkout", "-B", br, &state.head_sha])?;
                    ensure!(
                        co.status.success(),
                        "git checkout -B {br} failed: {}",
                        String::from_utf8_lossy(&co.stderr).trim()
                    );
                } else {
                    let co = run_local_git(dst_repo, &["checkout", "--detach", &state.head_sha])?;
                    ensure!(
                        co.status.success(),
                        "git checkout --detach failed: {}",
                        String::from_utf8_lossy(&co.stderr).trim()
                    );
                }
            }
            if !state.tracked_dirty_diff.is_empty() {
                let chk = run_local_git_with_stdin(
                    dst_repo,
                    &["apply", "--check"],
                    &state.tracked_dirty_diff,
                )?;
                ensure!(
                    chk.status.success(),
                    "git apply --check failed in {}: {}",
                    dst_repo.display(),
                    String::from_utf8_lossy(&chk.stderr).trim()
                );
                let app =
                    run_local_git_with_stdin(dst_repo, &["apply"], &state.tracked_dirty_diff)?;
                ensure!(
                    app.status.success(),
                    "git apply failed in {}: {}",
                    dst_repo.display(),
                    String::from_utf8_lossy(&app.stderr).trim()
                );
            }
            plan.status = "synced".to_owned();
        } else {
            let did_work =
                apply_git_delta_to_remote(target_host, &target_repo_path, &state, source_host)
                    .await?;
            plan.status = if did_work {
                "synced".to_owned()
            } else {
                "up_to_date".to_owned()
            };
        }

        plans.push(plan);
    }

    Ok(plans)
}

#[cfg(test)]
mod tests {
    use super::*;

    const VALID_UUID_A: &str = "a06a8704-9dbe-4fb0-a53b-57deb78121be";
    const VALID_UUID_B: &str = "11111111-2222-3333-4444-555555555555";

    #[test]
    fn extracts_agy_claude_and_omp_uuids_from_resume_argv() {
        let agy = extract_migratable_conversation(
            "block:1",
            &[
                "agy".to_owned(),
                "--conversation".to_owned(),
                VALID_UUID_A.to_owned(),
            ],
            Some("/home/brittonr/git/onix-core"),
        )
        .unwrap()
        .expect("expected agy conversation");
        assert_eq!(agy.agent, AgentKind::Agy);
        assert_eq!(agy.conversation_id, VALID_UUID_A);
        assert_eq!(agy.block_id, "block:1");

        // Full binary path and --flag=value syntax.
        let agy_eq = extract_migratable_conversation(
            "block:2",
            &[
                "/nix/store/abc-agy/bin/agy".to_owned(),
                format!("--conversation={VALID_UUID_B}"),
            ],
            None,
        )
        .unwrap()
        .expect("expected agy conversation with =");
        assert_eq!(agy_eq.agent, AgentKind::Agy);
        assert_eq!(agy_eq.conversation_id, VALID_UUID_B);

        let claude = extract_migratable_conversation(
            "block:3",
            &[
                "claude".to_owned(),
                "--resume".to_owned(),
                VALID_UUID_B.to_owned(),
            ],
            Some("/home/brittonr/repo"),
        )
        .unwrap()
        .expect("expected claude conversation");
        assert_eq!(claude.agent, AgentKind::Claude);
        assert_eq!(claude.conversation_id, VALID_UUID_B);

        let omp = extract_migratable_conversation(
            "block:4",
            &[
                "omp".to_owned(),
                "--session".to_owned(),
                VALID_UUID_A.to_owned(),
            ],
            None,
        )
        .unwrap()
        .expect("expected omp conversation");
        assert_eq!(omp.agent, AgentKind::Omp);
        assert_eq!(omp.conversation_id, VALID_UUID_A);

        // Non-agent commands return Ok(None).
        assert_eq!(
            extract_migratable_conversation(
                "block:5",
                &["cargo".to_owned(), "test".to_owned()],
                None
            )
            .unwrap(),
            None
        );
        // Agent command without resume/conversation flag returns Ok(None).
        assert_eq!(
            extract_migratable_conversation("block:6", &["agy".to_owned()], None).unwrap(),
            None
        );
    }

    #[test]
    fn rejects_malformed_path_traversal_and_shell_metacharacter_ids() {
        let bad_ids = [
            "../etc/passwd",
            "../../.ssh/authorized_keys",
            "not-a-uuid",
            "a06a8704-9dbe-4fb0-a53b-57deb78121be; rm -rf /",
            "a06a8704-9dbe-4fb0-a53b-$(whoami)123",
            "-a06a8704-9dbe-4fb0-a53b-57deb78121b",
            "a06a8704-9dbe-4fb0-a53b-57deb78121bg",
            "a06a8704/9dbe/4fb0/a53b/57deb78121be",
            "",
        ];

        for bad in bad_ids {
            assert!(
                validate_uuid(bad).is_err(),
                "validate_uuid should reject {bad:?}"
            );
            assert!(
                extract_migratable_conversation(
                    "block:bad",
                    &[
                        "agy".to_owned(),
                        "--conversation".to_owned(),
                        bad.to_owned()
                    ],
                    None
                )
                .is_err(),
                "agy extractor should reject {bad:?}"
            );
            assert!(
                extract_migratable_conversation(
                    "block:bad",
                    &["claude".to_owned(), "--resume".to_owned(), bad.to_owned()],
                    None
                )
                .is_err(),
                "claude extractor should reject {bad:?}"
            );
        }
    }

    #[test]
    fn agy_relative_file_list_is_exact_and_excludes_conversation_summaries_db() {
        let paths = agy_candidate_relative_paths(VALID_UUID_A).unwrap();
        assert_eq!(
            paths,
            vec![
                format!(".gemini/antigravity-cli/conversations/{VALID_UUID_A}.pb"),
                format!(".gemini/antigravity-cli/brain/{VALID_UUID_A}"),
                format!(".gemini/antigravity-cli/annotations/{VALID_UUID_A}.pbtxt"),
            ]
        );
        assert!(
            paths
                .iter()
                .all(|p| !p.contains("conversation_summaries.db"))
        );
        // Defense-in-depth validator rejects the SQLite DB and WAL files directly.
        assert!(validate_safe_rel_path(".gemini/antigravity-cli/conversation_summaries.db").is_err());
        assert!(
            validate_safe_rel_path(".gemini/antigravity-cli/conversation_summaries.db-wal").is_err()
        );
        assert!(validate_safe_rel_path("../etc/passwd").is_err());
        assert!(validate_safe_rel_path("/etc/passwd").is_err());
        assert!(validate_safe_rel_path("-rf").is_err());
    }

    #[test]
    fn remote_ssh_tar_commands_are_argument_validated_and_safe() {
        let ssh = SshEndpoint {
            user: Some("brittonr".to_owned()),
            host: "aspen3".to_owned(),
            port: Some(2222),
            remote_socket: None,
        };
        let pack = build_remote_tar_pack_ssh_args(&ssh, AgentKind::Agy, VALID_UUID_A).unwrap();
        assert!(pack.contains(&"brittonr@aspen3".to_owned()));
        assert!(pack.contains(&"-p".to_owned()));
        assert!(pack.contains(&"2222".to_owned()));
        let cmd_str = pack.last().unwrap();
        assert!(cmd_str.ends_with(&format!("_ {VALID_UUID_A}")));
        assert!(!cmd_str.contains("conversation_summaries.db"));

        let unpack = build_remote_tar_unpack_ssh_args(&ssh);
        assert_eq!(
            unpack.last().unwrap(),
            r#"sh -c 'exec tar -C "$HOME" -xf -'"#
        );

        assert!(build_remote_tar_pack_ssh_args(&ssh, AgentKind::Agy, "../evil").is_err());
    }

    #[test]
    fn end_to_end_local_tar_stream_copy_preserves_agy_tree_and_skips_summaries_db() {
        let src_dir = tempfile::tempdir().unwrap();
        let dst_dir = tempfile::tempdir().unwrap();

        let agy_root = src_dir.path().join(".gemini/antigravity-cli");
        std::fs::create_dir_all(agy_root.join("conversations")).unwrap();
        std::fs::create_dir_all(agy_root.join("brain").join(VALID_UUID_A).join("scratch")).unwrap();
        std::fs::create_dir_all(agy_root.join("annotations")).unwrap();
        std::fs::create_dir_all(agy_root.join("brain").join(VALID_UUID_B)).unwrap();

        // Target conversation files.
        std::fs::write(
            agy_root
                .join("conversations")
                .join(format!("{VALID_UUID_A}.pb")),
            b"proto-bytes-conv-a",
        )
        .unwrap();
        std::fs::write(
            agy_root
                .join("brain")
                .join(VALID_UUID_A)
                .join("task.md"),
            b"# Task A",
        )
        .unwrap();
        std::fs::write(
            agy_root
                .join("brain")
                .join(VALID_UUID_A)
                .join("scratch/note.txt"),
            b"nested note",
        )
        .unwrap();
        std::fs::write(
            agy_root
                .join("annotations")
                .join(format!("{VALID_UUID_A}.pbtxt")),
            b"annotation: true\n",
        )
        .unwrap();

        // Files that MUST NOT be copied: live SQLite DB + WAL/SHM, OAuth token, other conversations.
        std::fs::write(agy_root.join("conversation_summaries.db"), b"sqlite-db").unwrap();
        std::fs::write(agy_root.join("conversation_summaries.db-wal"), b"sqlite-wal").unwrap();
        std::fs::write(agy_root.join("conversation_summaries.db-shm"), b"sqlite-shm").unwrap();
        std::fs::write(agy_root.join("antigravity-oauth-token"), b"secret-token").unwrap();
        std::fs::write(
            agy_root
                .join("conversations")
                .join(format!("{VALID_UUID_B}.pb")),
            b"other-conversation",
        )
        .unwrap();
        std::fs::write(
            agy_root.join("brain").join(VALID_UUID_B).join("other.md"),
            b"other-brain",
        )
        .unwrap();

        let copied =
            copy_conversation_local_tar(src_dir.path(), dst_dir.path(), AgentKind::Agy, VALID_UUID_A)
                .unwrap();

        assert_eq!(
            copied,
            vec![
                format!(".gemini/antigravity-cli/conversations/{VALID_UUID_A}.pb"),
                format!(".gemini/antigravity-cli/brain/{VALID_UUID_A}"),
                format!(".gemini/antigravity-cli/annotations/{VALID_UUID_A}.pbtxt"),
            ]
        );

        let dst_agy = dst_dir.path().join(".gemini/antigravity-cli");
        assert_eq!(
            std::fs::read(dst_agy.join(format!("conversations/{VALID_UUID_A}.pb"))).unwrap(),
            b"proto-bytes-conv-a"
        );
        assert_eq!(
            std::fs::read(dst_agy.join(format!("brain/{VALID_UUID_A}/task.md"))).unwrap(),
            b"# Task A"
        );
        assert_eq!(
            std::fs::read(dst_agy.join(format!("brain/{VALID_UUID_A}/scratch/note.txt"))).unwrap(),
            b"nested note"
        );
        assert_eq!(
            std::fs::read(dst_agy.join(format!("annotations/{VALID_UUID_A}.pbtxt"))).unwrap(),
            b"annotation: true\n"
        );

        // Verify forbidden / unrelated files were skipped.
        assert!(!dst_agy.join("conversation_summaries.db").exists());
        assert!(!dst_agy.join("conversation_summaries.db-wal").exists());
        assert!(!dst_agy.join("conversation_summaries.db-shm").exists());
        assert!(!dst_agy.join("antigravity-oauth-token").exists());
        assert!(!dst_agy.join(format!("conversations/{VALID_UUID_B}.pb")).exists());
        assert!(!dst_agy.join(format!("brain/{VALID_UUID_B}")).exists());
    }

    #[test]
    fn end_to_end_local_tar_stream_copy_handles_claude_jsonl() {
        let src_dir = tempfile::tempdir().unwrap();
        let dst_dir = tempfile::tempdir().unwrap();

        let proj_dir = src_dir.path().join(".claude/projects/-home-brittonr-repo");
        std::fs::create_dir_all(&proj_dir).unwrap();
        std::fs::write(
            proj_dir.join(format!("{VALID_UUID_B}.jsonl")),
            b"{\"type\":\"message\"}\n",
        )
        .unwrap();
        std::fs::write(
            proj_dir.join(format!("{VALID_UUID_A}.jsonl")),
            b"{\"type\":\"other\"}\n",
        )
        .unwrap();

        let copied = copy_conversation_local_tar(
            src_dir.path(),
            dst_dir.path(),
            AgentKind::Claude,
            VALID_UUID_B,
        )
        .unwrap();

        assert_eq!(
            copied,
            vec![format!(
                ".claude/projects/-home-brittonr-repo/{VALID_UUID_B}.jsonl"
            )]
        );
        assert_eq!(
            std::fs::read(
                dst_dir
                    .path()
                    .join(format!(".claude/projects/-home-brittonr-repo/{VALID_UUID_B}.jsonl"))
            )
            .unwrap(),
            b"{\"type\":\"message\"}\n"
        );
        assert!(
            !dst_dir
                .path()
                .join(format!(".claude/projects/-home-brittonr-repo/{VALID_UUID_A}.jsonl"))
                .exists()
        );
    }

    fn git_ok(dir: &Path, args: &[&str]) {
        let out = std::process::Command::new("git")
            .arg("-C")
            .arg(dir)
            .env("GIT_AUTHOR_NAME", "Test")
            .env("GIT_AUTHOR_EMAIL", "test@example.com")
            .env("GIT_COMMITTER_NAME", "Test")
            .env("GIT_COMMITTER_EMAIL", "test@example.com")
            .args(args)
            .output()
            .unwrap();
        assert!(
            out.status.success(),
            "git {:?} failed: {}",
            args,
            String::from_utf8_lossy(&out.stderr)
        );
    }

    #[test]
    fn sync_git_transfers_unpushed_commits_and_dirty_diff_and_fails_closed_on_dirty_target() {
        let tmp = tempfile::tempdir().unwrap();
        let origin = tmp.path().join("origin.git");
        let src = tmp.path().join("src");
        let dst = tmp.path().join("dst");
        std::fs::create_dir_all(&origin).unwrap();

        git_ok(&origin, &["init", "--bare", "-b", "main"]);
        let clone_src = std::process::Command::new("git")
            .args(["clone", origin.to_str().unwrap(), src.to_str().unwrap()])
            .output()
            .unwrap();
        assert!(clone_src.status.success());

        // Initial pushed commit on main.
        git_ok(&src, &["checkout", "-b", "main"]);
        std::fs::write(src.join("hello.txt"), "v1\n").unwrap();
        git_ok(&src, &["add", "hello.txt"]);
        git_ok(&src, &["commit", "-m", "init"]);
        git_ok(&src, &["push", "-u", "origin", "main"]);

        // Clone target at pushed commit.
        let clone_dst = std::process::Command::new("git")
            .args(["clone", origin.to_str().unwrap(), dst.to_str().unwrap()])
            .output()
            .unwrap();
        assert!(clone_dst.status.success());

        // Add an unpushed commit + uncommitted tracked dirty diff on source.
        std::fs::write(src.join("hello.txt"), "v2-committed\n").unwrap();
        git_ok(&src, &["commit", "-am", "unpushed commit"]);
        std::fs::write(src.join("hello.txt"), "v2-committed\ndirty-line\n").unwrap();

        // Inspection should detect 1 unpushed commit and tracked dirty diff.
        let inspected = inspect_local_git_repo(&src).unwrap().unwrap();
        assert_eq!(inspected.branch.as_deref(), Some("main"));
        assert_eq!(inspected.unpushed_commits, 1);
        assert!(!inspected.tracked_dirty_diff.is_empty());

        // Fail-closed test: dirty target must be rejected without modifying target file!
        std::fs::write(dst.join("hello.txt"), "local-unsaved-work\n").unwrap();
        let err = sync_git_repo_local_to_local(&src, &dst).unwrap_err();
        assert!(
            err.to_string().contains("dirty tracked files"),
            "unexpected error: {err:#}"
        );
        assert_eq!(
            std::fs::read_to_string(dst.join("hello.txt")).unwrap(),
            "local-unsaved-work\n"
        );

        // Clean target succeeds and receives both the unpushed commit AND the dirty diff.
        git_ok(&dst, &["checkout", "--", "hello.txt"]);
        let synced = sync_git_repo_local_to_local(&src, &dst).unwrap();
        assert_eq!(synced.status, "synced");
        assert_eq!(synced.unpushed_commits, 1);
        assert!(synced.has_tracked_dirty_diff);

        let dst_head = run_local_git(&dst, &["rev-parse", "HEAD"]).unwrap();
        assert_eq!(
            String::from_utf8_lossy(&dst_head.stdout).trim(),
            inspected.head_sha
        );
        assert_eq!(
            std::fs::read_to_string(dst.join("hello.txt")).unwrap(),
            "v2-committed\ndirty-line\n"
        );
    }

    #[test]
    fn quiesce_shell_detection_and_multi_block_conversation_detection() {
        let running_agent: terminal::ProcessResponse = serde_json::from_value(serde_json::json!({
            "child": { "pid": 100, "user_id": 1000, "name": "fish" },
            "foreground": { "pid": 200, "user_id": 1000, "name": "agy" }
        }))
        .unwrap();
        assert!(!is_block_at_shell(&running_agent));

        let at_shell: terminal::ProcessResponse = serde_json::from_value(serde_json::json!({
            "child": { "pid": 100, "user_id": 1000, "name": "fish" },
            "foreground": { "pid": 100, "user_id": 1000, "name": "fish" }
        }))
        .unwrap();
        assert!(is_block_at_shell(&at_shell));

        let blocks = vec![
            BlockSnapshot {
                block_id: "b1".to_owned(),
                cwd: Some("/home/brittonr/repo".to_owned()),
                resume_command: Some(vec![
                    "agy".to_owned(),
                    "--conversation".to_owned(),
                    VALID_UUID_A.to_owned(),
                ]),
                resume_program: Some("agy".to_owned()),
                resume_cwd: Some("/home/brittonr/repo".to_owned()),
                trusted: Some(true),
            },
            BlockSnapshot {
                block_id: "b2".to_owned(),
                cwd: Some("/home/brittonr/repo".to_owned()),
                resume_command: Some(vec!["cargo".to_owned(), "watch".to_owned()]),
                resume_program: Some("cargo".to_owned()),
                resume_cwd: None,
                trusted: Some(true),
            },
            BlockSnapshot {
                block_id: "b3".to_owned(),
                cwd: Some("/home/brittonr/other".to_owned()),
                resume_command: Some(vec![
                    "claude".to_owned(),
                    "--resume".to_owned(),
                    VALID_UUID_B.to_owned(),
                ]),
                resume_program: Some("claude".to_owned()),
                resume_cwd: None,
                trusted: Some(true),
            },
        ];

        let detected = detect_migratable_conversations(&blocks).unwrap();
        assert_eq!(detected.len(), 2);
        assert_eq!(detected[0].block_id, "b1");
        assert_eq!(detected[0].agent, AgentKind::Agy);
        assert_eq!(detected[0].conversation_id, VALID_UUID_A);
        assert_eq!(detected[1].block_id, "b3");
        assert_eq!(detected[1].agent, AgentKind::Claude);
        assert_eq!(detected[1].conversation_id, VALID_UUID_B);
    }
}
