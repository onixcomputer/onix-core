//! Iroh State Sync (`rex-niri sync`) over `swarm-news` (`iroh-news`) P2P QUIC + iroh-gossip mesh.
//!
//! Synchronizes Follow-Me Desk layouts (`desk.json`) and secret-free OSC 7577 host snapshots
//! (`snapshots/<host>.json`) across awake machines using Last-Write-Wins (LWW) timestamps and
//! SHA-256 payload deduplication (`iroh-sync-hashes.json`, mode `0600`).

use std::collections::{BTreeMap, HashMap};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::os::unix::io::AsRawFd;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{LazyLock, Mutex};
use std::time::Duration;

use anyhow::{Context, Result, bail, ensure};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use tokio::io::AsyncWriteExt;
use tokio::process::Command;

use crate::desk::{DESK_VERSION, DeskState, desk_state_path};
use crate::endpoint::local_hostname;
use crate::snapshot::{
    HostSnapshot, SNAPSHOT_VERSION, SnapshotLayoutNode, atomic_write_0600, state_dir,
};
use crate::validate::{is_local_host_label, sanitize_slug, validate_host_label};
use crate::wm::command_on_path;

pub const DEFAULT_IROH_GROUP: &str = "bots.liquid";
pub const IROH_ENV_GROUP: &str = "REX_NIRI_IROH_GROUP";
pub const IROH_ENV_ENABLED: &str = "REX_NIRI_IROH_SYNC";
pub const IROH_SYNC_TIMEOUT: Duration = Duration::from_secs(4);
pub const IROH_READ_LAST_LIMIT: usize = 200;
pub const MAX_ENVELOPE_BYTES: usize = 512 * 1024;
const MAX_SNAPSHOT_SESSIONS: usize = 128;
const MAX_SESSION_BLOCKS: usize = 128;
const MAX_LAYOUT_DEPTH: usize = 32;
const MAX_ID_LEN: usize = 256;
const MAX_PATH_LEN: usize = 4096;
const MAX_PROGRAM_LEN: usize = 256;
const MAX_RESUME_ARGS: usize = 64;
const MAX_RESUME_ARG_LEN: usize = 4096;

const HASHES_FILENAME: &str = "iroh-sync-hashes.json";
const HASHES_LOCK_FILENAME: &str = "iroh-sync-hashes.lock";
const HASHES_VERSION: u32 = 1;

static HASHES_FILE_LOCK: LazyLock<Mutex<()>> = LazyLock::new(|| Mutex::new(()));
static PUSH_SERIALIZE_LOCK: LazyLock<tokio::sync::Mutex<()>> =
    LazyLock::new(|| tokio::sync::Mutex::new(()));

/// An article entry returned by `swarm-news read <group> --last N`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct SwarmNewsArticle {
    pub number: u64,
    #[serde(default)]
    pub message_id: String,
    #[serde(default)]
    pub from: String,
    #[serde(default)]
    pub date: String,
    #[serde(default)]
    pub subject: String,
    #[serde(default)]
    pub references: String,
    pub body: String,
}

/// JSON envelope posted for Follow-Me Desk (`DESK <machine-slug>`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct DeskEnvelope {
    pub kind: String,
    pub version: u32,
    pub machine: String,
    pub saved_at_ms: u64,
    pub desk: DeskState,
}

/// JSON envelope posted for secret-free Host Snapshots (`SNAPSHOT <host-slug>`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct SnapshotEnvelope {
    pub kind: String,
    pub version: u32,
    pub machine: String,
    pub host: String,
    pub captured_at_ms: u64,
    pub snapshot: HostSnapshot,
}

/// Persisted SHA-256 deduplication ledger stored at `~/.local/state/rex-niri/iroh-sync-hashes.json`.
#[derive(Debug, Clone, Serialize, Deserialize, Default, PartialEq, Eq)]
struct SyncHashLedger {
    version: u32,
    #[serde(default)]
    hashes: BTreeMap<String, String>,
}

/// Outcome of `rex-niri sync pull`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct IrohPullReport {
    pub enabled: bool,
    pub group: String,
    pub articles_read: usize,
    pub desk_updated: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub desk_saved_at_ms: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub desk_from_machine: Option<String>,
    pub snapshots_updated: Vec<String>,
    pub snapshots_skipped: usize,
    pub malformed_articles: usize,
}

/// Outcome of `rex-niri sync push`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct IrohPushReport {
    pub enabled: bool,
    pub group: String,
    pub desk_pushed: bool,
    pub snapshots_pushed: Vec<String>,
    pub snapshots_unchanged: usize,
}

/// Snapshot metadata entry reported by `sync_status`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct SyncedSnapshotInfo {
    pub host: String,
    pub captured_at_ms: u64,
    pub sessions: usize,
}

/// Local + Iroh sync readiness status returned by [`sync_status`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct IrohSyncStatus {
    pub enabled: bool,
    pub group: String,
    pub group_valid: bool,
    pub swarm_news_available: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub local_desk_saved_at_ms: Option<u64>,
    pub local_desk_windows: usize,
    pub synced_snapshots: Vec<SyncedSnapshotInfo>,
}

/// Parses `REX_NIRI_IROH_SYNC` toggle (`0`/`false`/`off`/`no` disables; default enabled).
pub fn iroh_sync_enabled_from(raw: Option<&str>) -> bool {
    let Some(val) = raw.map(str::trim).filter(|s| !s.is_empty()) else {
        return true;
    };
    !matches!(
        val.to_ascii_lowercase().as_str(),
        "0" | "false" | "off" | "no"
    )
}

/// Returns true unless `REX_NIRI_IROH_SYNC=0` (or `false`/`off`/`no`).
pub fn iroh_sync_enabled() -> bool {
    let raw = std::env::var(IROH_ENV_ENABLED).ok();
    iroh_sync_enabled_from(raw.as_deref())
}

/// Resolves the configured Iroh newsgroup from an optional override, defaulting to `"bots.liquid"`.
pub fn iroh_sync_group_from(raw: Option<&str>) -> String {
    raw.map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(DEFAULT_IROH_GROUP)
        .to_owned()
}

/// Returns the Iroh newsgroup from `REX_NIRI_IROH_GROUP`, defaulting to `"bots.liquid"`.
pub fn iroh_sync_group() -> String {
    let raw = std::env::var(IROH_ENV_GROUP).ok();
    iroh_sync_group_from(raw.as_deref())
}

/// Validates an Iroh newsgroup name (alphanumeric + `.` + `-` + `_`, not starting with `-`/`.`, max 64 chars).
pub fn validate_iroh_group(group: &str) -> Result<()> {
    ensure!(!group.is_empty(), "iroh group must not be empty");
    ensure!(group.len() <= 64, "iroh group exceeds 64 bytes");
    ensure!(
        !group.starts_with('-') && !group.starts_with('.'),
        "iroh group {group:?} must not start with '-' or '.'"
    );
    ensure!(
        !group.contains(".."),
        "iroh group {group:?} must not contain '..'"
    );
    ensure!(
        group
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_')),
        "iroh group {group:?} contains unsupported characters"
    );
    Ok(())
}

/// Returns `~/.local/state/rex-niri/iroh-sync-hashes.json`.
pub fn iroh_sync_hashes_path() -> PathBuf {
    state_dir().join(HASHES_FILENAME)
}

fn local_machine_label() -> String {
    let raw = local_hostname();
    if validate_host_label(&raw).is_ok() {
        raw
    } else {
        sanitize_slug(&raw, "local")
    }
}

/// Pure-Rust SHA-256 digest returning lowercase hex.
pub fn sha256_hex(data: &[u8]) -> String {
    const K: [u32; 64] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4,
        0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe,
        0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f,
        0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
        0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc,
        0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
        0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116,
        0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7,
        0xc67178f2,
    ];
    let mut h: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
        0x5be0cd19,
    ];

    let bit_len = (data.len() as u64).wrapping_mul(8);
    let mut padded = data.to_vec();
    padded.push(0x80);
    while (padded.len() % 64) != 56 {
        padded.push(0);
    }
    padded.extend_from_slice(&bit_len.to_be_bytes());

    for chunk in padded.chunks_exact(64) {
        let mut w = [0u32; 64];
        for (i, word) in chunk.chunks_exact(4).enumerate() {
            w[i] = u32::from_be_bytes([word[0], word[1], word[2], word[3]]);
        }
        for i in 16..64 {
            let s0 = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
            let s1 = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16]
                .wrapping_add(s0)
                .wrapping_add(w[i - 7])
                .wrapping_add(s1);
        }

        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut hh] = h;
        for i in 0..64 {
            let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let ch = (e & f) ^ ((!e) & g);
            let temp1 = hh
                .wrapping_add(s1)
                .wrapping_add(ch)
                .wrapping_add(K[i])
                .wrapping_add(w[i]);
            let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let temp2 = s0.wrapping_add(maj);

            hh = g;
            g = f;
            f = e;
            e = d.wrapping_add(temp1);
            d = c;
            c = b;
            b = a;
            a = temp1.wrapping_add(temp2);
        }
        h[0] = h[0].wrapping_add(a);
        h[1] = h[1].wrapping_add(b);
        h[2] = h[2].wrapping_add(c);
        h[3] = h[3].wrapping_add(d);
        h[4] = h[4].wrapping_add(e);
        h[5] = h[5].wrapping_add(f);
        h[6] = h[6].wrapping_add(g);
        h[7] = h[7].wrapping_add(hh);
    }

    let mut out = String::with_capacity(64);
    for word in h {
        use std::fmt::Write as _;
        let _ = write!(out, "{word:08x}");
    }
    out
}

/// Computes the deterministic SHA-256 hash of a desk layout, ignoring volatile `saved_at_ms`.
pub fn canonical_desk_hash(desk: &DeskState) -> Result<String> {
    #[derive(Serialize)]
    struct CanonicalDesk<'a> {
        version: u32,
        windows: &'a [crate::desk::DeskWindow],
        port_mesh_urls: &'a [crate::desk::DeskMeshPort],
    }
    let bytes = serde_json::to_vec(&CanonicalDesk {
        version: desk.version,
        windows: &desk.windows,
        port_mesh_urls: &desk.port_mesh_urls,
    })?;
    Ok(sha256_hex(&bytes))
}

/// Computes the deterministic SHA-256 hash of a host snapshot, ignoring volatile `captured_at_ms`.
pub fn canonical_snapshot_hash(snap: &HostSnapshot, effective_host: &str) -> Result<String> {
    #[derive(Serialize)]
    struct CanonicalSnapshot<'a> {
        version: u32,
        host: &'a str,
        sessions: &'a [crate::snapshot::SessionSnapshot],
    }
    let bytes = serde_json::to_vec(&CanonicalSnapshot {
        version: snap.version,
        host: effective_host,
        sessions: &snap.sessions,
    })?;
    Ok(sha256_hex(&bytes))
}

fn contains_env_key(val: &Value) -> bool {
    match val {
        Value::Object(map) => map
            .iter()
            .any(|(k, v)| k.eq_ignore_ascii_case("env") || contains_env_key(v)),
        Value::Array(items) => items.iter().any(contains_env_key),
        _ => false,
    }
}

fn has_control_chars(s: &str) -> bool {
    s.chars().any(|c| c == '\0' || c.is_control())
}

fn is_reserved_local_name(name: &str) -> bool {
    let trimmed = name.trim();
    trimmed.eq_ignore_ascii_case("local") || trimmed.eq_ignore_ascii_case("localhost")
}

fn validate_layout_node(node: &SnapshotLayoutNode, depth: usize) -> Result<()> {
    ensure!(
        depth <= MAX_LAYOUT_DEPTH,
        "snapshot layout exceeds max depth {MAX_LAYOUT_DEPTH}"
    );
    match node {
        SnapshotLayoutNode::Block { block_id } => {
            ensure!(
                !block_id.is_empty()
                    && block_id.len() <= MAX_ID_LEN
                    && !has_control_chars(block_id),
                "snapshot layout block_id is invalid"
            );
        }
        SnapshotLayoutNode::Split {
            direction,
            ratio,
            before,
            after,
        } => {
            ensure!(
                matches!(direction.as_str(), "horizontal" | "vertical"),
                "snapshot layout split direction {direction:?} is invalid"
            );
            ensure!(
                ratio.is_finite() && (0.0..=1.0).contains(ratio),
                "snapshot layout split ratio is out of bounds"
            );
            validate_layout_node(before, depth + 1)?;
            validate_layout_node(after, depth + 1)?;
        }
    }
    Ok(())
}

fn validate_desk_state(desk: &DeskState) -> Result<()> {
    ensure!(
        desk.version == DESK_VERSION,
        "unsupported desk version {}",
        desk.version
    );
    ensure!(desk.saved_at_ms > 0, "desk saved_at_ms must be > 0");
    ensure!(
        desk.windows.len() <= MAX_SNAPSHOT_SESSIONS * 4,
        "desk windows exceed bound"
    );
    for win in &desk.windows {
        validate_host_label(&win.host)?;
        ensure!(
            !win.session_id.is_empty() && win.session_id.len() <= MAX_ID_LEN,
            "desk window session_id is invalid"
        );
        ensure!(
            !win.app_id.is_empty() && win.app_id.len() <= MAX_ID_LEN,
            "desk window app_id is invalid"
        );
        ensure!(
            win.session_label.len() <= MAX_ID_LEN
                && win
                    .block_id
                    .as_deref()
                    .is_none_or(|b| b.len() <= MAX_ID_LEN),
            "desk window label/block_id exceeds length bound"
        );
        ensure!(
            !has_control_chars(&win.session_id)
                && !has_control_chars(&win.session_label)
                && !has_control_chars(&win.app_id)
                && !win.block_id.as_deref().is_some_and(has_control_chars),
            "desk window contains control characters"
        );
    }
    for pm in &desk.port_mesh_urls {
        validate_host_label(&pm.host)?;
        ensure!(pm.port > 0, "desk port mesh entry port must be > 0");
        ensure!(
            pm.mesh_url.len() <= MAX_PATH_LEN && pm.session_label.len() <= MAX_ID_LEN,
            "desk port mesh entry exceeds length bound"
        );
        ensure!(
            (pm.mesh_url.starts_with("http://") || pm.mesh_url.starts_with("https://"))
                && !has_control_chars(&pm.mesh_url)
                && !has_control_chars(&pm.session_label),
            "desk port mesh URL is invalid"
        );
    }
    Ok(())
}

fn validate_host_snapshot(snap: &HostSnapshot) -> Result<()> {
    ensure!(
        snap.version == SNAPSHOT_VERSION,
        "unsupported snapshot version {}",
        snap.version
    );
    validate_host_label(&snap.host)?;
    ensure!(
        snap.captured_at_ms > 0,
        "snapshot captured_at_ms must be > 0"
    );
    ensure!(
        !snap.sessions.is_empty(),
        "empty host snapshot is not eligible for sync"
    );
    ensure!(
        snap.sessions.len() <= MAX_SNAPSHOT_SESSIONS,
        "snapshot exceeds max sessions ({MAX_SNAPSHOT_SESSIONS})"
    );
    for sess in &snap.sessions {
        ensure!(
            !sess.session_id.is_empty()
                && sess.session_id.len() <= MAX_ID_LEN
                && !has_control_chars(&sess.session_id),
            "snapshot session_id is invalid"
        );
        ensure!(
            sess.label.len() <= MAX_ID_LEN && !has_control_chars(&sess.label),
            "snapshot session label is invalid"
        );
        if let Some(layout) = &sess.layout {
            validate_layout_node(layout, 0)?;
        }
        ensure!(
            sess.blocks.len() <= MAX_SESSION_BLOCKS,
            "snapshot session exceeds max blocks ({MAX_SESSION_BLOCKS})"
        );
        for blk in &sess.blocks {
            ensure!(
                !blk.block_id.is_empty()
                    && blk.block_id.len() <= MAX_ID_LEN
                    && !has_control_chars(&blk.block_id),
                "snapshot block_id is invalid"
            );
            if let Some(cwd) = &blk.cwd {
                ensure!(
                    cwd.len() <= MAX_PATH_LEN && !has_control_chars(cwd),
                    "snapshot block cwd is invalid"
                );
            }
            if let Some(resume_cwd) = &blk.resume_cwd {
                ensure!(
                    resume_cwd.len() <= MAX_PATH_LEN && !has_control_chars(resume_cwd),
                    "snapshot block resume_cwd is invalid"
                );
            }
            if let Some(program) = &blk.resume_program {
                ensure!(
                    !program.trim().is_empty()
                        && !program.starts_with('-')
                        && program.len() <= MAX_PROGRAM_LEN
                        && !has_control_chars(program),
                    "snapshot block resume_program is invalid"
                );
            }
            if let Some(cmd) = &blk.resume_command {
                ensure!(
                    !cmd.is_empty() && cmd.len() <= MAX_RESUME_ARGS,
                    "snapshot resume_command arg count is invalid"
                );
                ensure!(
                    !cmd[0].trim().is_empty() && !cmd[0].starts_with('-'),
                    "snapshot resume_command program is invalid"
                );
                ensure!(
                    cmd.iter()
                        .all(|arg| arg.len() <= MAX_RESUME_ARG_LEN && !has_control_chars(arg)),
                    "snapshot resume_command contains invalid argument"
                );
            }
        }
    }
    Ok(())
}

/// Serializes a [`DeskEnvelope`] into `(subject, compact_json_body)`.
pub fn encode_desk_envelope(machine: &str, desk: &DeskState) -> Result<(String, String)> {
    validate_host_label(machine)?;
    ensure!(
        !is_reserved_local_name(machine),
        "desk envelope machine must not be 'local' or 'localhost'"
    );
    validate_desk_state(desk)?;
    let env = DeskEnvelope {
        kind: "desk".to_owned(),
        version: DESK_VERSION,
        machine: machine.to_owned(),
        saved_at_ms: desk.saved_at_ms,
        desk: desk.clone(),
    };
    let subject = format!("DESK {}", sanitize_slug(machine, "local"));
    let body = serde_json::to_string(&env)?;
    ensure!(
        body.len() <= MAX_ENVELOPE_BYTES,
        "desk envelope exceeds max byte cap ({MAX_ENVELOPE_BYTES})"
    );
    Ok((subject, body))
}

/// Serializes a [`SnapshotEnvelope`] into `(subject, compact_json_body)` after stripping/rejecting secrets.
pub fn encode_snapshot_envelope(
    machine: &str,
    snap: &HostSnapshot,
) -> Result<(String, String, HostSnapshot)> {
    validate_host_label(machine)?;
    ensure!(
        !is_reserved_local_name(machine),
        "snapshot envelope machine must not be 'local' or 'localhost'"
    );
    let effective_host = if is_local_host_label(&snap.host, machine) {
        machine.to_owned()
    } else {
        snap.host.clone()
    };
    ensure!(
        !is_reserved_local_name(&effective_host),
        "snapshot envelope host must not be 'local' or 'localhost'"
    );
    let mut normalized = snap.clone();
    normalized.host = effective_host.clone();
    validate_host_snapshot(&normalized)?;
    let env = SnapshotEnvelope {
        kind: "snapshot".to_owned(),
        version: SNAPSHOT_VERSION,
        machine: machine.to_owned(),
        host: effective_host.clone(),
        captured_at_ms: normalized.captured_at_ms,
        snapshot: normalized.clone(),
    };
    let val = serde_json::to_value(&env)?;
    ensure!(
        !contains_env_key(&val),
        "refusing to serialize snapshot containing secret env keys"
    );
    let subject = format!("SNAPSHOT {}", sanitize_slug(&effective_host, "local"));
    let body = serde_json::to_string(&env)?;
    ensure!(
        body.len() <= MAX_ENVELOPE_BYTES,
        "snapshot envelope exceeds max byte cap ({MAX_ENVELOPE_BYTES})"
    );
    Ok((subject, body, normalized))
}

/// Parsed typed Iroh sync article payload.
#[derive(Debug, Clone, PartialEq)]
pub enum ParsedEnvelope {
    Desk(DeskEnvelope),
    Snapshot(SnapshotEnvelope),
}

/// Strictly parses and validates an article JSON body into either a Desk or Snapshot envelope.
pub fn parse_sync_envelope(body: &str) -> Result<ParsedEnvelope> {
    let trimmed = body.trim();
    ensure!(
        trimmed.len() <= MAX_ENVELOPE_BYTES,
        "article body exceeds max byte cap ({MAX_ENVELOPE_BYTES})"
    );
    let val: Value = serde_json::from_str(trimmed).context("article body is not valid JSON")?;
    ensure!(
        !contains_env_key(&val),
        "rejecting article containing forbidden 'env' key"
    );
    let kind = val
        .get("kind")
        .and_then(Value::as_str)
        .ok_or_else(|| anyhow::anyhow!("article missing 'kind'"))?;
    match kind {
        "desk" => {
            let env: DeskEnvelope = serde_json::from_value(val)?;
            ensure!(env.version == 1, "unsupported desk envelope version");
            validate_host_label(&env.machine)?;
            ensure!(
                !is_reserved_local_name(&env.machine),
                "rejecting desk envelope with reserved machine {:?}",
                env.machine
            );
            ensure!(env.saved_at_ms > 0, "desk envelope saved_at_ms must be > 0");
            ensure!(
                env.desk.saved_at_ms == env.saved_at_ms,
                "desk envelope timestamp mismatch"
            );
            validate_desk_state(&env.desk)?;
            Ok(ParsedEnvelope::Desk(env))
        }
        "snapshot" => {
            let env: SnapshotEnvelope = serde_json::from_value(val)?;
            ensure!(env.version == 1, "unsupported snapshot envelope version");
            validate_host_label(&env.machine)?;
            ensure!(
                !is_reserved_local_name(&env.machine),
                "rejecting snapshot envelope with reserved machine {:?}",
                env.machine
            );
            validate_host_label(&env.host)?;
            ensure!(
                !is_reserved_local_name(&env.host),
                "rejecting snapshot envelope with reserved host {:?}",
                env.host
            );
            ensure!(
                env.captured_at_ms > 0,
                "snapshot envelope captured_at_ms must be > 0"
            );
            ensure!(
                env.host == env.snapshot.host,
                "snapshot envelope host mismatch"
            );
            ensure!(
                env.snapshot.captured_at_ms == env.captured_at_ms,
                "snapshot envelope timestamp mismatch"
            );
            validate_host_snapshot(&env.snapshot)?;
            Ok(ParsedEnvelope::Snapshot(env))
        }
        other => bail!("unknown sync envelope kind {other:?}"),
    }
}

struct FlockGuard {
    file: std::fs::File,
}

impl FlockGuard {
    fn acquire(state_root: &Path) -> Result<Self> {
        std::fs::create_dir_all(state_root)?;
        std::fs::set_permissions(state_root, std::fs::Permissions::from_mode(0o700))?;
        let lock_path = state_root.join(HASHES_LOCK_FILENAME);
        let file = std::fs::OpenOptions::new()
            .create(true)
            .read(true)
            .write(true)
            .truncate(false)
            .mode(0o600)
            .open(&lock_path)?;
        let fd = file.as_raw_fd();
        loop {
            let rc = unsafe { libc::flock(fd, libc::LOCK_EX) };
            if rc == 0 {
                break;
            }
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            return Err(err.into());
        }
        Ok(Self { file })
    }
}

impl Drop for FlockGuard {
    fn drop(&mut self) {
        unsafe {
            libc::flock(self.file.as_raw_fd(), libc::LOCK_UN);
        }
    }
}

fn load_hash_ledger(path: &Path) -> SyncHashLedger {
    let Ok(raw) = std::fs::read(path) else {
        return SyncHashLedger {
            version: HASHES_VERSION,
            hashes: BTreeMap::new(),
        };
    };
    serde_json::from_slice(&raw).unwrap_or(SyncHashLedger {
        version: HASHES_VERSION,
        hashes: BTreeMap::new(),
    })
}

fn get_recorded_hash(state_root: &Path, key: &str) -> Option<String> {
    let _inproc = HASHES_FILE_LOCK
        .lock()
        .unwrap_or_else(|poison| poison.into_inner());
    let _xproc = FlockGuard::acquire(state_root).ok()?;
    let ledger = load_hash_ledger(&state_root.join(HASHES_FILENAME));
    ledger.hashes.get(key).cloned()
}

fn record_hashes_locked(state_root: &Path, updates: &[(String, String)]) -> Result<()> {
    if updates.is_empty() {
        return Ok(());
    }
    let path = state_root.join(HASHES_FILENAME);
    let mut ledger = load_hash_ledger(&path);
    ledger.version = HASHES_VERSION;
    for (k, v) in updates {
        ledger.hashes.insert(k.clone(), v.clone());
    }
    let bytes = serde_json::to_vec_pretty(&ledger)?;
    atomic_write_0600(&path, &bytes)
}

fn record_hashes(state_root: &Path, updates: &[(String, String)]) -> Result<()> {
    if updates.is_empty() {
        return Ok(());
    }
    let _inproc = HASHES_FILE_LOCK
        .lock()
        .unwrap_or_else(|poison| poison.into_inner());
    let _xproc = FlockGuard::acquire(state_root)?;
    record_hashes_locked(state_root, updates)
}

fn desk_hash_key(group: &str) -> String {
    format!("{group}:desk")
}

fn snapshot_hash_key(group: &str, host: &str) -> String {
    format!("{group}:snapshot:{host}")
}

/// Formats `--session "rex-niri on <machine>"`, stripping control characters and `<`/`>`.
pub fn sanitize_session_label(machine: &str) -> String {
    let clean: String = machine
        .chars()
        .filter(|c| !c.is_control() && !matches!(c, '<' | '>'))
        .take(64)
        .collect();
    let trimmed = clean.trim();
    if trimmed.is_empty() {
        "rex-niri on local".to_owned()
    } else {
        format!("rex-niri on {trimmed}")
    }
}

async fn run_swarm_news_post(
    group: &str,
    subject: &str,
    session_label: &str,
    body: &str,
    timeout: Duration,
) -> Result<()> {
    validate_iroh_group(group)?;
    ensure!(
        !subject.starts_with('-') && !has_control_chars(subject),
        "invalid swarm-news subject"
    );
    ensure!(
        !session_label.starts_with('-') && !has_control_chars(session_label),
        "invalid swarm-news session label"
    );

    let mut cmd = Command::new("swarm-news");
    cmd.args([
        "post",
        "--group",
        group,
        "--subject",
        subject,
        "--session",
        session_label,
    ])
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .stderr(Stdio::piped())
    .kill_on_drop(true);

    let mut child = cmd
        .spawn()
        .context("failed to spawn `swarm-news post` (is swarm-news on PATH?)")?;

    let mut stdin = child
        .stdin
        .take()
        .ok_or_else(|| anyhow::anyhow!("swarm-news post stdin was not piped"))?;

    let fut = async {
        stdin.write_all(body.as_bytes()).await?;
        stdin.flush().await?;
        drop(stdin);
        let out = child.wait_with_output().await?;
        if !out.status.success() {
            let stderr = String::from_utf8_lossy(&out.stderr);
            bail!(
                "`swarm-news post` exited with {}: {}",
                out.status,
                stderr.trim()
            );
        }
        Ok::<(), anyhow::Error>(())
    };

    tokio::time::timeout(timeout, fut)
        .await
        .map_err(|_| anyhow::anyhow!("`swarm-news post` timed out after {:?}", timeout))?
}

async fn run_swarm_news_read(
    group: &str,
    last: usize,
    timeout: Duration,
) -> Result<Vec<SwarmNewsArticle>> {
    validate_iroh_group(group)?;
    let last_arg = last.to_string();
    let mut cmd = Command::new("swarm-news");
    cmd.args(["read", group, "--last", &last_arg])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .kill_on_drop(true);

    let child = cmd
        .spawn()
        .context("failed to spawn `swarm-news read` (is swarm-news on PATH?)")?;

    let out = tokio::time::timeout(timeout, child.wait_with_output())
        .await
        .map_err(|_| anyhow::anyhow!("`swarm-news read` timed out after {:?}", timeout))??;

    if !out.status.success() {
        bail!("`swarm-news read {group}` exited with {}", out.status);
    }

    let trimmed = std::str::from_utf8(&out.stdout)
        .context("`swarm-news read` produced non-UTF-8 output")?
        .trim();
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }
    let articles: Vec<SwarmNewsArticle> =
        serde_json::from_str(trimmed).context("failed to parse `swarm-news read` JSON array")?;
    Ok(articles)
}

/// Pushes a [`DeskState`] to Iroh (`swarm-news`) if enabled and changed since the last push/pull.
///
/// Returns `Ok(true)` if posted, `Ok(false)` if disabled or unchanged.
pub async fn push_desk_via_iroh(desk: &DeskState, group: &str) -> Result<bool> {
    push_desk_via_iroh_with_timeout(desk, group, IROH_SYNC_TIMEOUT).await
}

/// Bounded-timeout variant of [`push_desk_via_iroh`].
pub async fn push_desk_via_iroh_with_timeout(
    desk: &DeskState,
    group: &str,
    timeout: Duration,
) -> Result<bool> {
    if !iroh_sync_enabled() {
        return Ok(false);
    }
    validate_iroh_group(group)?;
    let _push_guard = PUSH_SERIALIZE_LOCK.lock().await;
    let machine = local_machine_label();
    let state_root = state_dir();
    let hash = canonical_desk_hash(desk)?;
    let key = desk_hash_key(group);
    if get_recorded_hash(&state_root, &key).as_deref() == Some(hash.as_str()) {
        return Ok(false);
    }
    let (subject, body) = encode_desk_envelope(&machine, desk)?;
    let session_label = sanitize_session_label(&machine);
    run_swarm_news_post(group, &subject, &session_label, &body, timeout).await?;
    record_hashes(&state_root, &[(key, hash)])?;
    Ok(true)
}

/// Pushes a secret-free non-empty [`HostSnapshot`] to Iroh if enabled and changed since last push/pull.
///
/// Returns `Ok(true)` if posted, `Ok(false)` if disabled, empty, or unchanged.
pub async fn push_snapshot_via_iroh(snap: &HostSnapshot, group: &str) -> Result<bool> {
    push_snapshot_via_iroh_with_timeout(snap, group, IROH_SYNC_TIMEOUT).await
}

/// Bounded-timeout variant of [`push_snapshot_via_iroh`].
pub async fn push_snapshot_via_iroh_with_timeout(
    snap: &HostSnapshot,
    group: &str,
    timeout: Duration,
) -> Result<bool> {
    if !iroh_sync_enabled() || snap.sessions.is_empty() {
        return Ok(false);
    }
    validate_iroh_group(group)?;
    let _push_guard = PUSH_SERIALIZE_LOCK.lock().await;
    let machine = local_machine_label();
    let (subject, body, normalized) = encode_snapshot_envelope(&machine, snap)?;
    let state_root = state_dir();
    let hash = canonical_snapshot_hash(&normalized, &normalized.host)?;
    let key = snapshot_hash_key(group, &normalized.host);
    if get_recorded_hash(&state_root, &key).as_deref() == Some(hash.as_str()) {
        return Ok(false);
    }
    let session_label = sanitize_session_label(&machine);
    run_swarm_news_post(group, &subject, &session_label, &body, timeout).await?;
    record_hashes(&state_root, &[(key, hash)])?;
    Ok(true)
}

/// Applies parsed LWW selection from `articles` into `state_root` (`0600`), updating dedup hashes.
pub fn apply_pulled_articles_in(
    state_root: &Path,
    group: &str,
    local_machine: &str,
    from_machine: Option<&str>,
    articles: &[SwarmNewsArticle],
) -> Result<IrohPullReport> {
    validate_iroh_group(group)?;
    if let Some(m) = from_machine {
        validate_host_label(m)?;
    }

    let mut best_desk: Option<(u64, DeskEnvelope)> = None;
    let mut best_snapshots: HashMap<String, (u64, SnapshotEnvelope)> = HashMap::new();
    let mut malformed = 0usize;

    for article in articles {
        let parsed = match parse_sync_envelope(&article.body) {
            Ok(p) => p,
            Err(_) => {
                malformed += 1;
                continue;
            }
        };
        match parsed {
            ParsedEnvelope::Desk(env) => {
                if let Some(filter) = from_machine
                    && !env.machine.eq_ignore_ascii_case(filter)
                {
                    continue;
                }
                let replace = match &best_desk {
                    None => true,
                    Some((prev_num, prev)) => {
                        env.saved_at_ms > prev.saved_at_ms
                            || (env.saved_at_ms == prev.saved_at_ms && article.number > *prev_num)
                    }
                };
                if replace {
                    best_desk = Some((article.number, env));
                }
            }
            ParsedEnvelope::Snapshot(env) => {
                if let Some(filter) = from_machine
                    && !env.machine.eq_ignore_ascii_case(filter)
                {
                    continue;
                }
                if (env.host.eq_ignore_ascii_case("local")
                    || env.host.eq_ignore_ascii_case("localhost"))
                    && !is_local_host_label(&env.machine, local_machine)
                {
                    malformed += 1;
                    continue;
                }
                let replace = match best_snapshots.get(&env.host) {
                    None => true,
                    Some((prev_num, prev)) => {
                        env.captured_at_ms > prev.captured_at_ms
                            || (env.captured_at_ms == prev.captured_at_ms
                                && article.number > *prev_num)
                    }
                };
                if replace {
                    best_snapshots.insert(env.host.clone(), (article.number, env));
                }
            }
        }
    }

    let _inproc = HASHES_FILE_LOCK
        .lock()
        .unwrap_or_else(|poison| poison.into_inner());
    let _xproc = FlockGuard::acquire(state_root)?;

    let mut hash_updates: Vec<(String, String)> = Vec::new();
    let mut desk_updated = false;
    let mut desk_saved_at_ms = None;
    let mut desk_from_machine = None;

    if let Some((_, env)) = best_desk {
        let desk_path = state_root.join("desk.json");
        let local_saved_at = std::fs::read(&desk_path)
            .ok()
            .and_then(|raw| serde_json::from_slice::<DeskState>(&raw).ok())
            .map(|d| d.saved_at_ms)
            .unwrap_or(0);
        if env.saved_at_ms > local_saved_at {
            let bytes = serde_json::to_vec_pretty(&env.desk)?;
            atomic_write_0600(&desk_path, &bytes)?;
            let hash = canonical_desk_hash(&env.desk)?;
            hash_updates.push((desk_hash_key(group), hash));
            desk_updated = true;
            desk_saved_at_ms = Some(env.saved_at_ms);
            desk_from_machine = Some(env.machine);
        }
    }

    let mut snapshots_updated = Vec::new();
    let mut snapshots_skipped = 0usize;
    let mut sorted_hosts: Vec<String> = best_snapshots.keys().cloned().collect();
    sorted_hosts.sort();

    for host in sorted_hosts {
        let Some((_, env)) = best_snapshots.remove(&host) else {
            continue;
        };
        if env.snapshot.sessions.is_empty() {
            snapshots_skipped += 1;
            continue;
        }
        let snap_path = state_root.join("snapshots").join(format!("{host}.json"));
        let local_snap = std::fs::read(&snap_path)
            .ok()
            .and_then(|raw| serde_json::from_slice::<HostSnapshot>(&raw).ok());
        let local_captured_at = local_snap.as_ref().map(|s| s.captured_at_ms).unwrap_or(0);

        if env.captured_at_ms > local_captured_at {
            let bytes = serde_json::to_vec_pretty(&env.snapshot)?;
            atomic_write_0600(&snap_path, &bytes)?;
            let hash = canonical_snapshot_hash(&env.snapshot, &host)?;
            hash_updates.push((snapshot_hash_key(group, &host), hash));
            snapshots_updated.push(host);
        } else {
            snapshots_skipped += 1;
        }
    }

    record_hashes_locked(state_root, &hash_updates)?;

    Ok(IrohPullReport {
        enabled: true,
        group: group.to_owned(),
        articles_read: articles.len(),
        desk_updated,
        desk_saved_at_ms,
        desk_from_machine,
        snapshots_updated,
        snapshots_skipped,
        malformed_articles: malformed,
    })
}

/// Pulls up to 50 recent articles from `group` via `swarm-news read` and applies newer LWW state.
pub async fn pull_state_via_iroh(
    group: &str,
    from_machine: Option<&str>,
) -> Result<IrohPullReport> {
    pull_state_via_iroh_with_timeout(group, from_machine, IROH_SYNC_TIMEOUT).await
}

/// Bounded-timeout variant of [`pull_state_via_iroh`].
pub async fn pull_state_via_iroh_with_timeout(
    group: &str,
    from_machine: Option<&str>,
    timeout: Duration,
) -> Result<IrohPullReport> {
    validate_iroh_group(group)?;
    if let Some(m) = from_machine {
        validate_host_label(m)?;
    }
    if !iroh_sync_enabled() {
        return Ok(IrohPullReport {
            enabled: false,
            group: group.to_owned(),
            articles_read: 0,
            desk_updated: false,
            desk_saved_at_ms: None,
            desk_from_machine: None,
            snapshots_updated: Vec::new(),
            snapshots_skipped: 0,
            malformed_articles: 0,
        });
    }
    let articles = run_swarm_news_read(group, IROH_READ_LAST_LIMIT, timeout).await?;
    let machine = local_machine_label();
    apply_pulled_articles_in(&state_dir(), group, &machine, from_machine, &articles)
}

/// Pushes local `desk.json` (if present) and all non-empty local `snapshots/*.json` when changed.
pub async fn push_all_local_state_via_iroh(group: &str) -> Result<IrohPushReport> {
    validate_iroh_group(group)?;
    if !iroh_sync_enabled() {
        return Ok(IrohPushReport {
            enabled: false,
            group: group.to_owned(),
            desk_pushed: false,
            snapshots_pushed: Vec::new(),
            snapshots_unchanged: 0,
        });
    }

    let mut desk_pushed = false;
    let desk_path = desk_state_path();
    if desk_path.exists() {
        let raw = std::fs::read(&desk_path)
            .with_context(|| format!("failed to read {}", desk_path.display()))?;
        let desk: DeskState = serde_json::from_slice(&raw)
            .with_context(|| format!("failed to parse {}", desk_path.display()))?;
        desk_pushed = push_desk_via_iroh(&desk, group).await?;
    }

    let machine = local_machine_label();
    let snaps_dir = state_dir().join("snapshots");
    let mut by_effective_host: BTreeMap<String, HostSnapshot> = BTreeMap::new();
    if snaps_dir.is_dir()
        && let Ok(entries) = std::fs::read_dir(&snaps_dir)
    {
        for entry in entries.flatten() {
            let path = entry.path();
            if path.extension().and_then(|e| e.to_str()) != Some("json") {
                continue;
            }
            let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else {
                continue;
            };
            if validate_host_label(stem).is_err() {
                continue;
            }
            let Ok(raw) = std::fs::read(&path) else {
                continue;
            };
            let Ok(snap) = serde_json::from_slice::<HostSnapshot>(&raw) else {
                continue;
            };
            if snap.sessions.is_empty() {
                continue;
            }
            let effective_host = if is_local_host_label(&snap.host, &machine) {
                machine.clone()
            } else {
                snap.host.clone()
            };
            let replace = by_effective_host
                .get(&effective_host)
                .is_none_or(|prev| snap.captured_at_ms > prev.captured_at_ms);
            if replace {
                by_effective_host.insert(effective_host, snap);
            }
        }
    }

    let mut snapshots_pushed = Vec::new();
    let mut snapshots_unchanged = 0usize;
    for (effective_host, snap) in by_effective_host {
        if push_snapshot_via_iroh(&snap, group).await? {
            snapshots_pushed.push(effective_host);
        } else {
            snapshots_unchanged += 1;
        }
    }

    Ok(IrohPushReport {
        enabled: true,
        group: group.to_owned(),
        desk_pushed,
        snapshots_pushed,
        snapshots_unchanged,
    })
}

/// Inspects local sync readiness (`swarm-news` on PATH, group validity, local desk/snapshot timestamps).
pub fn sync_status_in(state_root: &Path, group: &str) -> IrohSyncStatus {
    let desk = std::fs::read(state_root.join("desk.json"))
        .ok()
        .and_then(|raw| serde_json::from_slice::<DeskState>(&raw).ok());
    let local_desk_saved_at_ms = desk.as_ref().map(|d| d.saved_at_ms);
    let local_desk_windows = desk.as_ref().map(|d| d.windows.len()).unwrap_or(0);

    let mut synced_snapshots = Vec::new();
    let snaps_dir = state_root.join("snapshots");
    if snaps_dir.is_dir()
        && let Ok(entries) = std::fs::read_dir(&snaps_dir)
    {
        for entry in entries.flatten() {
            let path = entry.path();
            if path.extension().and_then(|e| e.to_str()) != Some("json") {
                continue;
            }
            let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else {
                continue;
            };
            if validate_host_label(stem).is_err() {
                continue;
            }
            if let Ok(raw) = std::fs::read(&path)
                && let Ok(snap) = serde_json::from_slice::<HostSnapshot>(&raw)
            {
                synced_snapshots.push(SyncedSnapshotInfo {
                    host: snap.host,
                    captured_at_ms: snap.captured_at_ms,
                    sessions: snap.sessions.len(),
                });
            }
        }
    }
    synced_snapshots.sort_by(|a, b| a.host.cmp(&b.host));

    IrohSyncStatus {
        enabled: iroh_sync_enabled(),
        group: group.to_owned(),
        group_valid: validate_iroh_group(group).is_ok(),
        swarm_news_available: command_on_path("swarm-news"),
        local_desk_saved_at_ms,
        local_desk_windows,
        synced_snapshots,
    }
}

/// Inspects local sync readiness against `~/.local/state/rex-niri`.
pub fn sync_status(group: &str) -> IrohSyncStatus {
    sync_status_in(&state_dir(), group)
}

/// Returns `true` if `path` has strict `0600` file permissions.
pub fn is_mode_0600(path: &Path) -> bool {
    std::fs::metadata(path)
        .map(|m| (m.permissions().mode() & 0o777) == 0o600)
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::desk::{DeskMeshPort, DeskWindow};
    use crate::snapshot::{BlockSnapshot, SessionSnapshot, SnapshotLayoutNode};

    fn sample_desk(saved_at_ms: u64, host: &str) -> DeskState {
        DeskState {
            version: DESK_VERSION,
            saved_at_ms,
            windows: vec![DeskWindow {
                host: host.to_owned(),
                session_id: "session:1".to_owned(),
                session_label: "work".to_owned(),
                block_id: Some("block:1".to_owned()),
                focused: true,
                app_id: format!("rex.{host}.work"),
            }],
            port_mesh_urls: vec![DeskMeshPort {
                host: host.to_owned(),
                session_label: "work".to_owned(),
                port: 3000,
                mesh_url: format!("http://3000.{host}.localhost:18080"),
            }],
        }
    }

    fn sample_snapshot(host: &str, captured_at_ms: u64, sessions_count: usize) -> HostSnapshot {
        let mut sessions = Vec::new();
        for i in 0..sessions_count {
            sessions.push(SessionSnapshot {
                session_id: format!("session:{i}"),
                label: format!("sess-{i}"),
                layout: Some(SnapshotLayoutNode::Block {
                    block_id: format!("block:{i}"),
                }),
                blocks: vec![BlockSnapshot {
                    block_id: format!("block:{i}"),
                    cwd: Some("/home/brittonr/git/onix-core".to_owned()),
                    resume_command: Some(vec!["cargo".to_owned(), "test".to_owned()]),
                    resume_program: Some("cargo".to_owned()),
                    resume_cwd: Some("/home/brittonr/git/onix-core".to_owned()),
                    trusted: Some(true),
                }],
            });
        }
        HostSnapshot {
            version: SNAPSHOT_VERSION,
            host: host.to_owned(),
            captured_at_ms,
            sessions,
        }
    }

    fn make_article(number: u64, subject: &str, body: String) -> SwarmNewsArticle {
        SwarmNewsArticle {
            number,
            message_id: format!("<{number}@swarm.local>"),
            from: "rex-niri on aspen3 <aspen3@swarm.local>".to_owned(),
            date: "Mon, 7 Dec 2026 04:00:00 +0000".to_owned(),
            subject: subject.to_owned(),
            references: String::new(),
            body,
        }
    }

    #[test]
    fn sha256_matches_nist_vectors() {
        assert_eq!(
            sha256_hex(b""),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        );
        assert_eq!(
            sha256_hex(b"abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
    }

    #[test]
    fn validates_group_names_and_env_toggles() {
        assert!(validate_iroh_group("bots.liquid").is_ok());
        assert!(validate_iroh_group("bots_liquid-1").is_ok());
        assert!(validate_iroh_group("").is_err());
        assert!(validate_iroh_group("-evil").is_err());
        assert!(validate_iroh_group(".hidden").is_err());
        assert!(validate_iroh_group("bots..liquid").is_err());
        assert!(validate_iroh_group("bots liquid").is_err());
        assert!(validate_iroh_group(&"a".repeat(65)).is_err());

        assert!(iroh_sync_enabled_from(None));
        assert!(iroh_sync_enabled_from(Some("")));
        assert!(iroh_sync_enabled_from(Some("1")));
        assert!(!iroh_sync_enabled_from(Some("0")));
        assert!(!iroh_sync_enabled_from(Some("false")));
        assert!(!iroh_sync_enabled_from(Some("OFF")));

        assert_eq!(iroh_sync_group_from(None), "bots.liquid");
        assert_eq!(iroh_sync_group_from(Some("  ")), "bots.liquid");
        assert_eq!(iroh_sync_group_from(Some("custom.group")), "custom.group");
    }

    #[test]
    fn envelope_roundtrip_desk_and_snapshot() {
        let desk = sample_desk(1_700_000_000_000, "aspen3");
        let (subj, body) = encode_desk_envelope("aspen3", &desk).unwrap();
        assert_eq!(subj, "DESK aspen3");
        match parse_sync_envelope(&body).unwrap() {
            ParsedEnvelope::Desk(env) => {
                assert_eq!(env.machine, "aspen3");
                assert_eq!(env.saved_at_ms, 1_700_000_000_000);
                assert_eq!(env.desk, desk);
            }
            _ => panic!("expected desk envelope"),
        }

        let snap = sample_snapshot("local", 1_700_000_000_123, 1);
        let (snap_subj, snap_body, norm) = encode_snapshot_envelope("aspen3", &snap).unwrap();
        assert_eq!(snap_subj, "SNAPSHOT aspen3");
        assert_eq!(norm.host, "aspen3");
        match parse_sync_envelope(&snap_body).unwrap() {
            ParsedEnvelope::Snapshot(env) => {
                assert_eq!(env.machine, "aspen3");
                assert_eq!(env.host, "aspen3");
                assert_eq!(env.captured_at_ms, 1_700_000_000_123);
                assert_eq!(env.snapshot, norm);
            }
            _ => panic!("expected snapshot envelope"),
        }
    }

    #[test]
    fn rejects_secrets_invalid_hosts_empty_snapshots_and_malformed_articles() {
        // Secret `env` key anywhere inside snapshot JSON must be rejected.
        let (_, body, _) =
            encode_snapshot_envelope("aspen3", &sample_snapshot("aspen3", 1000, 1)).unwrap();
        let mut val: Value = serde_json::from_str(&body).unwrap();
        val["snapshot"]["sessions"][0]["blocks"][0]["env"] =
            serde_json::json!({"API_KEY": "secret"});
        assert!(parse_sync_envelope(&val.to_string()).is_err());

        // Invalid host label (`../etc` or `-bad`) rejected.
        let mut bad_host = serde_json::from_str::<Value>(&body).unwrap();
        bad_host["host"] = Value::String("../etc".to_owned());
        bad_host["snapshot"]["host"] = Value::String("../etc".to_owned());
        assert!(parse_sync_envelope(&bad_host.to_string()).is_err());

        // Empty snapshot rejected.
        let empty = sample_snapshot("aspen3", 1000, 0);
        assert!(encode_snapshot_envelope("aspen3", &empty).is_err());
        let mut empty_json: Value = serde_json::from_str(&body).unwrap();
        empty_json["snapshot"]["sessions"] = Value::Array(Vec::new());
        assert!(parse_sync_envelope(&empty_json.to_string()).is_err());

        // Plaintext / malformed articles rejected cleanly.
        assert!(parse_sync_envelope("hello world").is_err());
        assert!(parse_sync_envelope(r#"{"kind":"unknown","version":1}"#).is_err());
    }

    #[test]
    fn lww_pull_selects_newest_and_never_downgrades_or_overwrites_non_empty() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();

        // Pre-populate a non-empty local snapshot for aspen1 at t=2000 and desk at t=1500.
        let local_snap = sample_snapshot("aspen1", 2000, 1);
        atomic_write_0600(
            &root.join("snapshots/aspen1.json"),
            &serde_json::to_vec_pretty(&local_snap).unwrap(),
        )
        .unwrap();
        let local_desk = sample_desk(1500, "aspen1");
        atomic_write_0600(
            &root.join("desk.json"),
            &serde_json::to_vec_pretty(&local_desk).unwrap(),
        )
        .unwrap();

        let (_, desk_old) = encode_desk_envelope("aspen3", &sample_desk(1200, "aspen3")).unwrap();
        let (_, desk_new) = encode_desk_envelope("aspen3", &sample_desk(3000, "aspen3")).unwrap();
        let (_, desk_mid) =
            encode_desk_envelope("britton-desktop", &sample_desk(2500, "britton-desktop")).unwrap();

        let (_, snap_a1_older, _) =
            encode_snapshot_envelope("aspen1", &sample_snapshot("aspen1", 1900, 2)).unwrap();
        let (_, snap_a3_1, _) =
            encode_snapshot_envelope("aspen3", &sample_snapshot("aspen3", 2100, 1)).unwrap();
        let (_, snap_a3_2, _) =
            encode_snapshot_envelope("aspen3", &sample_snapshot("aspen3", 2600, 2)).unwrap();

        // Also include an empty snapshot article trying to overwrite aspen1 at t=9999.
        let (_, mut empty_a1, _) =
            encode_snapshot_envelope("aspen1", &sample_snapshot("aspen1", 9999, 1)).unwrap();
        let mut empty_val: Value = serde_json::from_str(&empty_a1).unwrap();
        empty_val["snapshot"]["sessions"] = Value::Array(Vec::new());
        empty_a1 = empty_val.to_string();

        let articles = vec![
            make_article(1, "DESK aspen3", desk_old),
            make_article(2, "DESK aspen3", desk_new),
            make_article(3, "DESK britton-desktop", desk_mid),
            make_article(4, "SNAPSHOT aspen1", snap_a1_older),
            make_article(5, "SNAPSHOT aspen3", snap_a3_1),
            make_article(6, "SNAPSHOT aspen3", snap_a3_2),
            make_article(7, "SNAPSHOT aspen1", empty_a1),
            make_article(8, "chatter", "not json".to_owned()),
        ];

        let report =
            apply_pulled_articles_in(root, "bots.liquid", "britton-air", None, &articles).unwrap();
        assert!(report.desk_updated);
        assert_eq!(report.desk_saved_at_ms, Some(3000));
        assert_eq!(report.desk_from_machine.as_deref(), Some("aspen3"));
        assert_eq!(report.snapshots_updated, vec!["aspen3".to_owned()]);
        assert_eq!(report.snapshots_skipped, 1); // aspen1 older than local 2000
        assert_eq!(report.malformed_articles, 2); // empty_a1 + chatter

        // Verify disk contents & 0600 permissions.
        assert!(is_mode_0600(&root.join("desk.json")));
        assert!(is_mode_0600(&root.join("snapshots/aspen3.json")));
        assert!(is_mode_0600(&root.join("iroh-sync-hashes.json")));

        let pulled_desk: DeskState =
            serde_json::from_slice(&std::fs::read(root.join("desk.json")).unwrap()).unwrap();
        assert_eq!(pulled_desk.saved_at_ms, 3000);

        let pulled_a3: HostSnapshot =
            serde_json::from_slice(&std::fs::read(root.join("snapshots/aspen3.json")).unwrap())
                .unwrap();
        assert_eq!(pulled_a3.captured_at_ms, 2600);
        assert_eq!(pulled_a3.sessions.len(), 2);

        // Local aspen1 must remain intact and non-empty at t=2000.
        let kept_a1: HostSnapshot =
            serde_json::from_slice(&std::fs::read(root.join("snapshots/aspen1.json")).unwrap())
                .unwrap();
        assert_eq!(kept_a1.captured_at_ms, 2000);
        assert_eq!(kept_a1.sessions.len(), 1);
    }

    #[test]
    fn from_machine_filter_and_dedup_hash_behavior() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();

        let (_, desk_a3) = encode_desk_envelope("aspen3", &sample_desk(5000, "aspen3")).unwrap();
        let (_, desk_bd) =
            encode_desk_envelope("britton-desktop", &sample_desk(4000, "britton-desktop")).unwrap();
        let (_, snap_a3, _) =
            encode_snapshot_envelope("aspen3", &sample_snapshot("aspen3", 5000, 1)).unwrap();
        let (_, snap_bd, _) = encode_snapshot_envelope(
            "britton-desktop",
            &sample_snapshot("britton-desktop", 4000, 1),
        )
        .unwrap();

        let articles = vec![
            make_article(1, "DESK aspen3", desk_a3),
            make_article(2, "DESK britton-desktop", desk_bd),
            make_article(3, "SNAPSHOT aspen3", snap_a3),
            make_article(4, "SNAPSHOT britton-desktop", snap_bd),
        ];

        // Filter to britton-desktop only: must ignore newer aspen3 articles.
        let report = apply_pulled_articles_in(
            root,
            "bots.liquid",
            "britton-air",
            Some("britton-desktop"),
            &articles,
        )
        .unwrap();
        assert!(report.desk_updated);
        assert_eq!(report.desk_saved_at_ms, Some(4000));
        assert_eq!(report.desk_from_machine.as_deref(), Some("britton-desktop"));
        assert_eq!(report.snapshots_updated, vec!["britton-desktop".to_owned()]);
        assert!(!root.join("snapshots/aspen3.json").exists());

        // Canonical hash ignores volatile timestamps, so identical layout/sessions match recorded pull hash.
        let desk_same_content = sample_desk(9999, "britton-desktop");
        let desk_hash = canonical_desk_hash(&desk_same_content).unwrap();
        assert_eq!(
            get_recorded_hash(root, &desk_hash_key("bots.liquid")).as_deref(),
            Some(desk_hash.as_str())
        );

        let snap_same_content = sample_snapshot("britton-desktop", 9999, 1);
        let snap_hash = canonical_snapshot_hash(&snap_same_content, "britton-desktop").unwrap();
        assert_eq!(
            get_recorded_hash(root, &snapshot_hash_key("bots.liquid", "britton-desktop"))
                .as_deref(),
            Some(snap_hash.as_str())
        );

        // Changing windows/sessions changes the canonical hash so next push will post.
        let mut desk_changed = desk_same_content;
        desk_changed.windows[0].focused = false;
        assert_ne!(canonical_desk_hash(&desk_changed).unwrap(), desk_hash);

        let mut snap_changed = snap_same_content;
        snap_changed.sessions[0].label = "renamed".to_owned();
        assert_ne!(
            canonical_snapshot_hash(&snap_changed, "britton-desktop").unwrap(),
            snap_hash
        );
    }

    #[test]
    fn sync_status_reports_local_desk_and_snapshots() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        atomic_write_0600(
            &root.join("desk.json"),
            &serde_json::to_vec_pretty(&sample_desk(1234, "aspen3")).unwrap(),
        )
        .unwrap();
        atomic_write_0600(
            &root.join("snapshots/aspen3.json"),
            &serde_json::to_vec_pretty(&sample_snapshot("aspen3", 5678, 2)).unwrap(),
        )
        .unwrap();

        let status = sync_status_in(root, "bots.liquid");
        assert!(status.group_valid);
        assert_eq!(status.group, "bots.liquid");
        assert_eq!(status.local_desk_saved_at_ms, Some(1234));
        assert_eq!(status.local_desk_windows, 1);
        assert_eq!(
            status.synced_snapshots,
            vec![SyncedSnapshotInfo {
                host: "aspen3".to_owned(),
                captured_at_ms: 5678,
                sessions: 2,
            }]
        );
    }

    #[test]
    fn rejects_reserved_local_machine_and_localhost_spoofs() {
        let (_, desk_body) = encode_desk_envelope("aspen3", &sample_desk(1000, "aspen3")).unwrap();
        for reserved in ["local", "LOCAL", "localhost", "LocalHost"] {
            let mut val: Value = serde_json::from_str(&desk_body).unwrap();
            val["machine"] = Value::String(reserved.to_owned());
            assert!(
                parse_sync_envelope(&val.to_string()).is_err(),
                "desk machine {reserved:?} must be rejected"
            );
        }

        let (_, snap_body, _) =
            encode_snapshot_envelope("aspen3", &sample_snapshot("aspen3", 2000, 1)).unwrap();
        for reserved in ["local", "LOCAL", "localhost", "LocalHost"] {
            let mut val_machine: Value = serde_json::from_str(&snap_body).unwrap();
            val_machine["machine"] = Value::String(reserved.to_owned());
            assert!(
                parse_sync_envelope(&val_machine.to_string()).is_err(),
                "snapshot machine {reserved:?} must be rejected"
            );

            let mut val_host: Value = serde_json::from_str(&snap_body).unwrap();
            val_host["host"] = Value::String(reserved.to_owned());
            val_host["snapshot"]["host"] = Value::String(reserved.to_owned());
            assert!(
                parse_sync_envelope(&val_host.to_string()).is_err(),
                "snapshot host {reserved:?} must be rejected"
            );
        }

        // Verify pull never writes snapshots/local.json or snapshots/localhost.json from spoofed articles.
        let tmp = tempfile::tempdir().unwrap();
        let mut spoof_m: Value = serde_json::from_str(&snap_body).unwrap();
        spoof_m["machine"] = Value::String("local".to_owned());
        let mut spoof_h: Value = serde_json::from_str(&snap_body).unwrap();
        spoof_h["host"] = Value::String("localhost".to_owned());
        spoof_h["snapshot"]["host"] = Value::String("localhost".to_owned());
        let report = apply_pulled_articles_in(
            tmp.path(),
            "bots.liquid",
            "britton-air",
            None,
            &[
                make_article(1, "SNAPSHOT local", spoof_m.to_string()),
                make_article(2, "SNAPSHOT localhost", spoof_h.to_string()),
            ],
        )
        .unwrap();
        assert_eq!(report.malformed_articles, 2);
        assert!(report.snapshots_updated.is_empty());
        assert!(!tmp.path().join("snapshots/local.json").exists());
        assert!(!tmp.path().join("snapshots/localhost.json").exists());
    }

    #[test]
    fn validates_snapshot_fields_bounds_and_control_chars() {
        let base = sample_snapshot("aspen3", 1000, 1);

        // Control chars in cwd / resume_cwd / resume_program rejected.
        let mut bad_cwd = base.clone();
        bad_cwd.sessions[0].blocks[0].cwd = Some("/tmp/bad\nrm -rf".to_owned());
        assert!(encode_snapshot_envelope("aspen3", &bad_cwd).is_err());

        let mut bad_rcwd = base.clone();
        bad_rcwd.sessions[0].blocks[0].resume_cwd = Some("/tmp/\x1b[31m".to_owned());
        assert!(encode_snapshot_envelope("aspen3", &bad_rcwd).is_err());

        // Leading '-' or control chars in resume_program / resume_command[0] rejected.
        let mut dash_prog = base.clone();
        dash_prog.sessions[0].blocks[0].resume_program = Some("--evil".to_owned());
        assert!(encode_snapshot_envelope("aspen3", &dash_prog).is_err());

        let mut dash_cmd = base.clone();
        dash_cmd.sessions[0].blocks[0].resume_command = Some(vec!["-oProxyCommand=x".to_owned()]);
        assert!(encode_snapshot_envelope("aspen3", &dash_cmd).is_err());

        // Deeply nested layout exceeding MAX_LAYOUT_DEPTH rejected.
        let mut deep = SnapshotLayoutNode::Block {
            block_id: "block:0".to_owned(),
        };
        for _ in 0..=MAX_LAYOUT_DEPTH {
            deep = SnapshotLayoutNode::Split {
                direction: "horizontal".to_owned(),
                ratio: 0.5,
                before: Box::new(deep),
                after: Box::new(SnapshotLayoutNode::Block {
                    block_id: "block:0".to_owned(),
                }),
            };
        }
        let mut deep_snap = base.clone();
        deep_snap.sessions[0].layout = Some(deep);
        assert!(encode_snapshot_envelope("aspen3", &deep_snap).is_err());

        // Oversized article body (> 512 KiB) rejected.
        let oversized = format!(
            r#"{{"kind":"snapshot","version":1,"pad":"{}"}}"#,
            "a".repeat(MAX_ENVELOPE_BYTES + 1)
        );
        assert!(parse_sync_envelope(&oversized).is_err());
    }

    #[test]
    fn sanitize_session_label_strips_angle_brackets_and_controls() {
        assert_eq!(
            sanitize_session_label("aspen3<script>\n\x1b[31m>"),
            "rex-niri on aspen3script[31m"
        );
        assert_eq!(sanitize_session_label("<>"), "rex-niri on local");
        assert_eq!(
            sanitize_session_label("britton-air"),
            "rex-niri on britton-air"
        );
    }

    #[test]
    fn concurrent_record_hashes_preserves_all_keys() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path().to_path_buf();
        let handles: Vec<_> = (0..8)
            .map(|i| {
                let r = root.clone();
                std::thread::spawn(move || {
                    let key = format!("bots.liquid:snapshot:host-{i}");
                    let val = format!("{i:064x}");
                    record_hashes(&r, &[(key, val)]).unwrap();
                })
            })
            .collect();
        for h in handles {
            h.join().unwrap();
        }
        for i in 0..8 {
            let key = format!("bots.liquid:snapshot:host-{i}");
            assert_eq!(get_recorded_hash(&root, &key), Some(format!("{i:064x}")));
        }
        assert!(is_mode_0600(&root.join(HASHES_FILENAME)));
    }
}
