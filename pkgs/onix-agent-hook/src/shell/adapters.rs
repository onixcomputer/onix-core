//! Imperative Shell adapters for `onix-agent-hook`.
//!
//! Zero external crates: uses `std::os::unix::net::UnixStream`, `std::net::TcpStream`,
//! atomic `0600` file publication, git config parsing without spawning `git`, and
//! bounded optional CLI invocations (`lattice`, `mneme`, `cairn`, `python3` read-only sqlite3).

use std::collections::{BTreeMap, BTreeSet};
use std::env;
use std::fs::{self, OpenOptions};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{SocketAddr, TcpStream};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use onix_agent_hook::core::{
    ActiveClaim, ClaimScope, infer_claim_scope_from_remote, parse_kiln2_claims,
};
use onix_agent_hook::json::Json;

#[derive(Clone, Debug)]
pub struct Endpoints {
    pub home: PathBuf,
    pub vein_sock: PathBuf,
    pub octet_sock: PathBuf,
    pub mnemed_sock: PathBuf,
    pub kiln2_host_port: String,
    pub mantle_cas_url: String,
    pub cache_dir: PathBuf,
}

impl Endpoints {
    pub fn from_env() -> Self {
        let home = env::var_os("HOME")
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from("/tmp"));
        let runtime_dir = env::var_os("XDG_RUNTIME_DIR")
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from("/run/user/1000"));
        let vein_sock = env::var_os("VEIN_DAEMON_SOCKET")
            .map(PathBuf::from)
            .unwrap_or_else(|| runtime_dir.join("vein-guardd.sock"));
        let octet_sock = env::var_os("OCTET_DAEMON_SOCKET")
            .map(PathBuf::from)
            .unwrap_or_else(|| runtime_dir.join("octet-guardd.sock"));
        let mnemed_sock = env::var_os("MNEME_DAEMON_SOCKET")
            .map(PathBuf::from)
            .unwrap_or_else(|| runtime_dir.join("mneme").join("mnemed.sock"));
        let kiln2_raw = env::var("KILN2_ENDPOINT")
            .or_else(|_| env::var("KILN2_URL"))
            .unwrap_or_else(|_| "http://127.0.0.1:8096".to_owned());
        let kiln2_host_port = strip_http_prefix(&kiln2_raw);
        let mantle_cas_url = env::var("MANTLE_RUST_CACHE_CAS_URL")
            .unwrap_or_else(|_| "http://127.0.0.1:7780".to_owned());
        let cache_dir = home.join(".cache").join("onix-stack");
        Self {
            home,
            vein_sock,
            octet_sock,
            mnemed_sock,
            kiln2_host_port,
            mantle_cas_url,
            cache_dir,
        }
    }
}

fn strip_http_prefix(raw: &str) -> String {
    let s = raw.trim().trim_end_matches('/');
    let rest = s
        .strip_prefix("http://")
        .or_else(|| s.strip_prefix("https://"))
        .unwrap_or(s);
    rest.split('/')
        .next()
        .unwrap_or("127.0.0.1:8096")
        .to_owned()
}

pub fn now_unix_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

pub fn read_stdin_json() -> Json {
    let mut raw = String::new();
    let _ = std::io::stdin().read_to_string(&mut raw);
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Json::obj();
    }
    Json::parse(trimmed).unwrap_or_else(|_| Json::obj())
}

pub fn unix_rpc_json(sock_path: &Path, payload: &Json, timeout_ms: u64) -> Option<(Json, i64)> {
    if !sock_path.exists() {
        return None;
    }
    let t0 = Instant::now();
    let mut stream = UnixStream::connect(sock_path).ok()?;
    let timeout = Duration::from_millis(timeout_ms);
    let _ = stream.set_read_timeout(Some(timeout));
    let _ = stream.set_write_timeout(Some(timeout));

    let mut wire = payload.to_compact_string();
    wire.push('\n');
    stream.write_all(wire.as_bytes()).ok()?;
    let _ = stream.flush();
    let _ = stream.shutdown(std::net::Shutdown::Write);

    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    let n = reader.read_line(&mut line).ok()?;
    if n == 0 {
        return None;
    }
    let parsed = Json::parse(line.trim()).ok()?;
    let elapsed = t0.elapsed().as_millis() as i64;
    Some((parsed, elapsed))
}

pub fn call_mnemed_status(ep: &Endpoints, timeout_ms: u64) -> Option<(Json, i64)> {
    let req = Json::from_pairs([("v", Json::Int(1)), ("op", Json::Str("status".to_owned()))]);
    unix_rpc_json(&ep.mnemed_sock, &req, timeout_ms)
}

pub fn call_mnemed_tool(
    ep: &Endpoints,
    scope: &str,
    tool_name: &str,
    args: Json,
    timeout_ms: u64,
) -> Option<(Json, i64)> {
    let body = Json::from_pairs([
        ("jsonrpc", Json::Str("2.0".to_owned())),
        ("id", Json::Int(1)),
        ("method", Json::Str("tools/call".to_owned())),
        (
            "params",
            Json::from_pairs([
                ("name", Json::Str(tool_name.to_owned())),
                ("arguments", args),
            ]),
        ),
    ]);
    let frame = Json::from_pairs([
        ("v", Json::Int(1)),
        ("op", Json::Str("mcp".to_owned())),
        ("scope", Json::Str(scope.to_owned())),
        ("body", body),
    ]);
    let (resp, rtt) = unix_rpc_json(&ep.mnemed_sock, &frame, timeout_ms)?;
    if resp.get_bool("ok") != Some(true) {
        return None;
    }
    let result = resp.get("body")?.get("result")?;
    if let Some(sc) = result.get("structuredContent") {
        if sc.as_object().is_some() {
            return Some((sc.clone(), rtt));
        }
    }
    if let Some(arr) = result.get_array("content") {
        for item in arr {
            if let Some(txt) = item.get_str("text") {
                if let Ok(parsed) = Json::parse(txt) {
                    if parsed.as_object().is_some() {
                        return Some((parsed, rtt));
                    }
                }
                return Some((Json::from_pairs([("text", Json::Str(txt.to_owned()))]), rtt));
            }
        }
    }
    Some((result.clone(), rtt))
}

pub fn call_vein_guard(
    ep: &Endpoints,
    file_path: &str,
    source: Option<&str>,
    timeout_ms: u64,
) -> Option<(Json, i64)> {
    let mut req = Json::from_pairs([
        ("op", Json::Str("guard".to_owned())),
        ("path", Json::Str(file_path.to_owned())),
    ]);
    if let Some(src) = source {
        req.insert("source", Json::Str(src.to_owned()));
    }
    let (resp, rtt) = unix_rpc_json(&ep.vein_sock, &req, timeout_ms)?;
    let report = resp
        .get("report")
        .filter(|v| v.as_object().is_some())
        .cloned()
        .unwrap_or(resp);
    Some((report, rtt))
}

pub fn call_octet_guard(
    ep: &Endpoints,
    file_path: &str,
    source: &str,
    timeout_ms: u64,
) -> Option<(Json, i64)> {
    let req = Json::from_pairs([
        ("op", Json::Str("guard".to_owned())),
        ("path", Json::Str(file_path.to_owned())),
        ("source", Json::Str(source.to_owned())),
    ]);
    let (resp, rtt) = unix_rpc_json(&ep.octet_sock, &req, timeout_ms)?;
    let report = resp
        .get("report")
        .filter(|v| v.as_object().is_some())
        .cloned()
        .unwrap_or(resp);
    Some((report, rtt))
}

fn http_request_loopback(
    host_port: &str,
    method: &str,
    path: &str,
    body: Option<&str>,
    timeout_ms: u64,
) -> Option<(u16, String, i64)> {
    let t0 = Instant::now();
    let addr: SocketAddr = host_port.parse().ok()?;
    let timeout = Duration::from_millis(timeout_ms);
    let mut stream = TcpStream::connect_timeout(&addr, timeout).ok()?;
    let _ = stream.set_read_timeout(Some(timeout));
    let _ = stream.set_write_timeout(Some(timeout));

    let payload = body.unwrap_or("");
    let req = if body.is_some() {
        format!(
            "{method} {path} HTTP/1.1\r\nHost: {host_port}\r\nAccept: application/json\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{payload}",
            payload.len()
        )
    } else {
        format!(
            "{method} {path} HTTP/1.1\r\nHost: {host_port}\r\nAccept: application/json\r\nConnection: close\r\n\r\n"
        )
    };
    stream.write_all(req.as_bytes()).ok()?;
    let _ = stream.flush();

    let mut raw = Vec::new();
    let _ = stream.read_to_end(&mut raw);
    let elapsed = t0.elapsed().as_millis() as i64;
    let text = String::from_utf8_lossy(&raw);
    let split_idx = text.find("\r\n\r\n")?;
    let header_block = &text[..split_idx];
    let body_raw = &text[split_idx + 4..];

    let status_line = header_block.lines().next()?;
    let status_code: u16 = status_line.split_whitespace().nth(1)?.parse().ok()?;

    let is_chunked = header_block.lines().any(|l| {
        let lower = l.to_ascii_lowercase();
        lower.starts_with("transfer-encoding:") && lower.contains("chunked")
    });
    let decoded = if is_chunked {
        decode_http_chunked(body_raw)
    } else {
        body_raw.to_owned()
    };
    Some((status_code, decoded, elapsed))
}

fn decode_http_chunked(raw: &str) -> String {
    let mut out = String::new();
    let mut rest = raw;
    while let Some(pos) = rest.find("\r\n") {
        let size_hex = rest[..pos].trim().split(';').next().unwrap_or("");
        let Ok(size) = usize::from_str_radix(size_hex, 16) else {
            break;
        };
        if size == 0 {
            break;
        }
        let after = &rest[pos + 2..];
        if after.len() < size {
            out.push_str(after);
            break;
        }
        out.push_str(&after[..size]);
        rest = after[size..].strip_prefix("\r\n").unwrap_or(&after[size..]);
    }
    out
}

pub fn fetch_kiln2_claims(ep: &Endpoints, timeout_ms: u64) -> Option<(Vec<ActiveClaim>, i64)> {
    let (code, body, rtt) =
        http_request_loopback(&ep.kiln2_host_port, "GET", "/v1/claims", None, timeout_ms)?;
    if !(200..300).contains(&code) {
        return None;
    }
    let parsed = Json::parse(body.trim()).ok()?;
    Some((parse_kiln2_claims(&parsed), rtt))
}

pub fn touch_kiln2_claim(
    ep: &Endpoints,
    claim_id: &str,
    fence: i64,
    target: &str,
    rel_path: &str,
    timeout_ms: u64,
) -> bool {
    let payload = Json::from_pairs([
        ("claim_id", Json::Str(claim_id.to_owned())),
        ("fence", Json::Int(fence)),
        ("target", Json::Str(target.to_owned())),
        ("paths", Json::Array(vec![Json::Str(rel_path.to_owned())])),
    ]);
    let compact = payload.to_compact_string();
    http_request_loopback(
        &ep.kiln2_host_port,
        "POST",
        "/v1/claims/touch",
        Some(&compact),
        timeout_ms,
    )
    .is_some_and(|(code, _, _)| (200..300).contains(&code))
}

pub fn probe_mantle_cas(ep: &Endpoints, timeout_ms: u64) -> Option<i64> {
    let host_port = strip_http_prefix(&ep.mantle_cas_url);
    let t0 = Instant::now();
    let addr: SocketAddr = host_port.parse().ok()?;
    let timeout = Duration::from_millis(timeout_ms);
    let _stream = TcpStream::connect_timeout(&addr, timeout).ok()?;
    Some(t0.elapsed().as_millis() as i64)
}

pub fn find_git_root(target: &Path) -> Option<PathBuf> {
    let start = if target.is_dir() {
        target.to_path_buf()
    } else {
        target.parent().unwrap_or(target).to_path_buf()
    };
    let mut cur = fs::canonicalize(&start).unwrap_or(start);
    loop {
        if cur.join(".git").exists() {
            return Some(cur);
        }
        if !cur.pop() {
            return None;
        }
    }
}

fn resolve_git_config_path(repo_root: &Path) -> Option<PathBuf> {
    let dot_git = repo_root.join(".git");
    if dot_git.is_dir() {
        let cfg = dot_git.join("config");
        return cfg.is_file().then_some(cfg);
    }
    if dot_git.is_file() {
        let raw = fs::read_to_string(&dot_git).ok()?;
        let gitdir_str = raw.trim().strip_prefix("gitdir:")?.trim();
        let gitdir = if Path::new(gitdir_str).is_absolute() {
            PathBuf::from(gitdir_str)
        } else {
            repo_root.join(gitdir_str)
        };
        let direct = gitdir.join("config");
        if direct.is_file() {
            return Some(direct);
        }
        let commondir_raw = fs::read_to_string(gitdir.join("commondir")).ok()?;
        let common = gitdir.join(commondir_raw.trim());
        let cfg = common.join("config");
        if cfg.is_file() {
            return Some(cfg);
        }
    }
    None
}

pub fn git_origin_url(repo_root: &Path) -> Option<String> {
    let cfg_path = resolve_git_config_path(repo_root)?;
    let raw = fs::read_to_string(cfg_path).ok()?;
    let mut in_origin = false;
    for line in raw.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with('[') {
            in_origin = trimmed == r#"[remote "origin"]"#;
            continue;
        }
        if in_origin {
            if let Some(rest) = trimmed.strip_prefix("url") {
                let after = rest.trim_start();
                if let Some(val) = after.strip_prefix('=') {
                    let url = val.trim();
                    if !url.is_empty() {
                        return Some(url.to_owned());
                    }
                }
            }
        }
    }
    None
}

pub fn resolve_claim_scope_for_file(file_path: &Path) -> Option<ClaimScope> {
    let root = find_git_root(file_path)?;
    let abs = if file_path.is_absolute() {
        file_path.to_path_buf()
    } else {
        env::current_dir().ok()?.join(file_path)
    };
    let rel = abs.strip_prefix(&root).ok()?;
    let rel_str = rel.to_str()?;
    let url = git_origin_url(&root)?;
    infer_claim_scope_from_remote(&url, rel_str)
}

pub fn repo_name_from_cwd(cwd: &Path) -> Option<(PathBuf, String)> {
    let root = find_git_root(cwd)?;
    let name = root.file_name()?.to_str()?.to_ascii_lowercase();
    Some((root, name))
}

pub fn load_authorized_scopes(ep: &Endpoints) -> Vec<String> {
    for fname in [
        "antigravity-session.json",
        "mnemed-session.json",
        "omp-session.json",
    ] {
        let path = ep.home.join(".config").join("mneme").join(fname);
        if let Ok(raw) = fs::read_to_string(&path) {
            if let Ok(doc) = Json::parse(&raw) {
                if let Some(arr) = doc.get_array("scopes") {
                    return arr
                        .iter()
                        .filter_map(Json::as_str)
                        .map(ToOwned::to_owned)
                        .collect();
                }
            }
        }
    }
    Vec::new()
}

pub fn write_atomic_0600(target: &Path, content: &str) -> std::io::Result<()> {
    if let Some(parent) = target.parent() {
        fs::create_dir_all(parent)?;
    }
    let pid = std::process::id();
    let ts = now_unix_secs();
    let file_name = target.file_name().and_then(|s| s.to_str()).unwrap_or("tmp");
    let tmp = target.with_file_name(format!(".{file_name}.tmp.{pid}.{ts}"));
    let mut fh = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&tmp)?;
    fh.write_all(content.as_bytes())?;
    fh.sync_all()?;
    drop(fh);
    fs::rename(&tmp, target)?;
    Ok(())
}

pub fn sync_mneme_scopes(ep: &Endpoints) -> Result<Json, String> {
    let cfg_dir = ep.home.join(".config").join("mneme");
    fs::create_dir_all(&cfg_dir).map_err(|e| format!("mkdir {}: {e}", cfg_dir.display()))?;
    let _ = fs::set_permissions(&cfg_dir, fs::Permissions::from_mode(0o700));

    let mut scopes: BTreeSet<String> = [
        "user:britton-desktop",
        "project:onixresearch",
        "project:onix-core",
        "project:workday-rs",
        "project:workday-dev",
        "project:ksi",
    ]
    .into_iter()
    .map(ToOwned::to_owned)
    .collect();

    let mut ws_root = ep
        .home
        .join(".local")
        .join("share")
        .join("mneme")
        .join("britton-desktop")
        .to_string_lossy()
        .into_owned();

    let agy_path = cfg_dir.join("antigravity-session.json");
    if agy_path.is_file() && !agy_path.is_symlink() {
        if let Ok(raw) = fs::read_to_string(&agy_path) {
            if let Ok(doc) = Json::parse(&raw) {
                if let Some(wr) = doc.get_str("workspace_root") {
                    ws_root = wr.to_owned();
                }
                if let Some(arr) = doc.get_array("scopes") {
                    for s in arr.iter().filter_map(Json::as_str) {
                        if is_valid_mneme_scope(s) {
                            scopes.insert(s.to_owned());
                        }
                    }
                }
            }
        }
    }

    let onix_root = ep.home.join("git").join("OnixResearch");
    if let Ok(entries) = fs::read_dir(&onix_root) {
        for entry in entries.flatten() {
            let path = entry.path();
            if !path.is_dir() {
                continue;
            }
            let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
                continue;
            };
            if name.starts_with('.')
                || matches!(name, "archive" | "generated" | "public" | "result")
                || name.ends_with("-worktrees")
                || name.contains("-2026")
                || name.contains("-anonymous-acquisition-")
            {
                continue;
            }
            if path.join(".git").exists()
                || path.join("Cargo.toml").exists()
                || path.join("flake.nix").exists()
            {
                scopes.insert(format!("project:{}", name.to_ascii_lowercase()));
            }
        }
    }

    let sorted: Vec<Json> = scopes.iter().map(|s| Json::Str(s.clone())).collect();
    let mut updated = Vec::new();
    for (principal, fname) in [
        ("mnemed-britton-desktop", "mnemed-session.json"),
        ("antigravity-britton-desktop", "antigravity-session.json"),
        ("omp-britton-desktop", "omp-session.json"),
    ] {
        let target = cfg_dir.join(fname);
        if target.is_symlink() {
            continue;
        }
        let doc = Json::from_pairs([
            ("principal", Json::Str(principal.to_owned())),
            ("workspace_root", Json::Str(ws_root.clone())),
            ("scopes", Json::Array(sorted.clone())),
        ]);
        let mut pretty = doc.to_pretty_string();
        pretty.push('\n');
        write_atomic_0600(&target, &pretty)
            .map_err(|e| format!("write {}: {e}", target.display()))?;
        updated.push(Json::Str(target.to_string_lossy().into_owned()));
    }

    Ok(Json::from_pairs([
        ("scope_count", Json::Int(scopes.len() as i64)),
        ("workspace_root", Json::Str(ws_root)),
        ("updated_files", Json::Array(updated)),
    ]))
}

fn is_valid_mneme_scope(s: &str) -> bool {
    let Some((prefix, rest)) = s.split_once(':') else {
        return false;
    };
    !rest.is_empty() && matches!(prefix, "user" | "project" | "team" | "shared" | "session")
}

pub fn detect_mantle_wrapper(ep: &Endpoints, repo_root: &Path) -> Option<String> {
    let is_mantle = repo_root.join("mantle.ncl").exists()
        || repo_root.join("mantle-project.ncl").exists()
        || repo_root.join(".mantle").exists();
    if !is_mantle {
        return None;
    }
    for cand in [
        ep.home.join(".local/bin/mantle-rustc-wrapper"),
        PathBuf::from("/run/current-system/sw/bin/mantle-rustc-wrapper"),
    ] {
        if cand.is_file() {
            return Some(cand.to_string_lossy().into_owned());
        }
    }
    None
}

pub fn load_session_state(ep: &Endpoints, conv_id: &str) -> Json {
    let path = ep
        .cache_dir
        .join("sessions")
        .join(format!("{conv_id}.json"));
    fs::read_to_string(path)
        .ok()
        .and_then(|s| Json::parse(&s).ok())
        .filter(|j| j.as_object().is_some())
        .unwrap_or_else(Json::obj)
}

pub fn save_session_state(ep: &Endpoints, conv_id: &str, state: &Json) {
    let path = ep
        .cache_dir
        .join("sessions")
        .join(format!("{conv_id}.json"));
    let mut text = state.to_compact_string();
    text.push('\n');
    let _ = write_atomic_0600(&path, &text);
}

pub fn kamacite_brief_for_repo(ep: &Endpoints, repo_lower: &str) -> Option<String> {
    let receipt_path = ep.home.join(".cache/vein/fleet-domain-types-receipt.json");
    let meta = fs::metadata(&receipt_path).ok()?;
    if meta.len() > 2 * 1024 * 1024 {
        return None;
    }
    let raw = fs::read_to_string(&receipt_path).ok()?;
    let doc = Json::parse(&raw).ok()?;
    let entries = doc
        .get_array("entries")
        .or_else(|| doc.get_array("types"))
        .or_else(|| doc.get_array("domain_types"))?;
    let mut matched = Vec::new();
    for item in entries {
        let crate_name = item
            .get_str("crate")
            .or_else(|| item.get_str("repo"))
            .unwrap_or("");
        let name = item
            .get_str("name")
            .or_else(|| item.get_str("type"))
            .unwrap_or("");
        if !name.is_empty()
            && (crate_name.to_ascii_lowercase().contains(repo_lower) || matched.len() < 4)
        {
            matched.push(format!("{crate_name}::{name}"));
            if matched.len() >= 8 {
                break;
            }
        }
    }
    if matched.is_empty() {
        None
    } else {
        Some(matched.join(", "))
    }
}

pub fn run_cli_capture(program: &Path, args: &[&str]) -> Option<(i32, String)> {
    if !program.is_file() {
        return None;
    }
    let output = Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .output()
        .ok()?;
    let code = output.status.code().unwrap_or(1);
    let mut combined = String::from_utf8_lossy(&output.stdout).into_owned();
    if combined.trim().is_empty() {
        combined = String::from_utf8_lossy(&output.stderr).into_owned();
    }
    Some((code, combined))
}

#[derive(Clone, Debug)]
pub struct BackfillCandidate {
    pub id: String,
    pub source_db: String,
    pub title: String,
    pub summary: String,
    pub scope: String,
}

/// Strictly read-only SQLite transcript scan via `python3` stdlib `sqlite3` (`uri=True`, `mode=ro`).
/// Never opens any writable handle on `omp` or `agy` databases.
pub fn scan_transcripts_readonly(
    ep: &Endpoints,
    limit: usize,
    scope_override: Option<&str>,
) -> Result<(Vec<BackfillCandidate>, BTreeMap<String, usize>), String> {
    let omp_db = ep.home.join(".omp/agent/transcripts.db");
    let agy_db = ep
        .home
        .join(".gemini/antigravity-cli/conversation_summaries.db");
    let script = r#"
import json, os, sqlite3, sys
from pathlib import Path

omp_db, agy_db, limit_str, scope_override = sys.argv[1:5]
limit = max(1, int(limit_str))
out = {"candidates": [], "stats": {}}

def open_ro(path_str):
    p = Path(path_str)
    if not p.is_file():
        return None
    uri = f"file:{p}?mode=ro"
    try:
        conn = sqlite3.connect(uri, uri=True, timeout=1.5)
        conn.execute("PRAGMA query_only = ON;")
        return conn
    except Exception:
        try:
            conn = sqlite3.connect(f"file:{p}?mode=ro&immutable=1", uri=True, timeout=1.5)
            return conn
        except Exception:
            return None

def infer_scope(text, fallback):
    if scope_override:
        return scope_override
    low = (text or "").lower()
    for repo in ("onix-core", "mneme", "vein", "octet", "kiln2", "mantle", "lattice", "cairn", "valence", "noble", "workday-rs"):
        if repo in low:
            return f"project:{repo}"
    return fallback

conn = open_ro(agy_db)
if conn is not None:
    try:
        tables = [r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()]
        count = 0
        for tbl in tables:
            cols = [r[1] for r in conn.execute(f"PRAGMA table_info('{tbl}')").fetchall()]
            text_cols = [c for c in cols if any(k in c.lower() for k in ("summary", "title", "content", "text", "body"))]
            id_col = next((c for c in cols if "id" in c.lower()), "rowid")
            if not text_cols:
                continue
            sel = ", ".join([id_col] + text_cols[:2])
            rows = conn.execute(f"SELECT {sel} FROM '{tbl}' ORDER BY rowid DESC LIMIT ?", (limit,)).fetchall()
            for row in rows:
                rid = str(row[0])
                title = str(row[1] or "").strip()[:140]
                body = str(row[2] if len(row) > 2 else row[1] or "").strip()[:600]
                if len(body) < 40:
                    continue
                out["candidates"].append({
                    "id": f"agy:{tbl}:{rid}",
                    "source_db": "agy",
                    "title": title or f"agy conversation {rid}",
                    "summary": body,
                    "scope": infer_scope(title + " " + body, "project:onixresearch"),
                })
                count += 1
                if len(out["candidates"]) >= limit:
                    break
            if len(out["candidates"]) >= limit:
                break
        out["stats"]["agy_scanned"] = count
    finally:
        conn.close()

rem = max(0, limit - len(out["candidates"]))
conn2 = open_ro(omp_db)
if conn2 is not None and rem > 0:
    try:
        tables = [r[0] for r in conn2.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()]
        count = 0
        for tbl in tables:
            cols = [r[1] for r in conn2.execute(f"PRAGMA table_info('{tbl}')").fetchall()]
            text_cols = [c for c in cols if any(k in c.lower() for k in ("content", "text", "summary", "title", "message"))]
            id_col = next((c for c in cols if "id" in c.lower()), "rowid")
            if not text_cols:
                continue
            sel = ", ".join([id_col] + text_cols[:2])
            rows = conn2.execute(f"SELECT {sel} FROM '{tbl}' ORDER BY rowid DESC LIMIT ?", (rem * 2,)).fetchall()
            for row in rows:
                rid = str(row[0])
                t1 = str(row[1] or "").strip()
                t2 = str(row[2] if len(row) > 2 else t1 or "").strip()
                if len(t2) < 60:
                    continue
                out["candidates"].append({
                    "id": f"omp:{tbl}:{rid}",
                    "source_db": "omp",
                    "title": (t1.splitlines()[0] if t1 else f"omp transcript {rid}")[:140],
                    "summary": t2[:600],
                    "scope": infer_scope(t1 + " " + t2, "project:onixresearch"),
                })
                count += 1
                if count >= rem:
                    break
            if count >= rem:
                break
        out["stats"]["omp_scanned"] = count
    finally:
        conn2.close()

print(json.dumps(out))
"#;
    let output = Command::new("python3")
        .args([
            "-c",
            script,
            &omp_db.to_string_lossy(),
            &agy_db.to_string_lossy(),
            &limit.to_string(),
            scope_override.unwrap_or(""),
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .output()
        .map_err(|e| format!("failed to run python3 readonly sqlite scanner: {e}"))?;
    if !output.status.success() {
        return Err(String::from_utf8_lossy(&output.stderr).trim().to_owned());
    }
    let parsed = Json::parse(String::from_utf8_lossy(&output.stdout).trim())?;
    let mut candidates = Vec::new();
    if let Some(arr) = parsed.get_array("candidates") {
        for item in arr {
            candidates.push(BackfillCandidate {
                id: item.get_str("id").unwrap_or("").to_owned(),
                source_db: item.get_str("source_db").unwrap_or("unknown").to_owned(),
                title: item.get_str("title").unwrap_or("").to_owned(),
                summary: item.get_str("summary").unwrap_or("").to_owned(),
                scope: item
                    .get_str("scope")
                    .unwrap_or("project:onixresearch")
                    .to_owned(),
            });
        }
    }
    let mut stats = BTreeMap::new();
    if let Some(obj) = parsed.get("stats").and_then(Json::as_object) {
        for (k, v) in obj {
            if let Some(n) = v.as_i64() {
                stats.insert(k.clone(), n.max(0) as usize);
            }
        }
    }
    Ok((candidates, stats))
}
