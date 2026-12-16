//! Cockpit RPC engine: live terminal peek, quick-reply input, file upload,
//! Kiln control-plane integration, Speaches STT proxy, liquid spawn, and session teleport.

use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::PathBuf;
use std::time::Duration;

use anyhow::{Context, Result, bail, ensure};
use rexrs::ClientKind;
use rexrs::api::{BlockMethod, Layout, session, terminal};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;
use url::Url;

use crate::endpoint::{
    RexEndpoint, connect_control, fleet_socket_path, local_hostname, local_socket_path,
    resolve_attach_endpoint_async, runtime_dir, upload_file_with_client,
};
use crate::placement::compute_placement;
use crate::snapshot::{pick_chosen_resume_record, shell_quote_argv};
use crate::status::{HostProbeResult, SessionStatus, collect_fleet_status, collect_view_block_ids};
use crate::validate::{
    generate_uuid_v4, is_local_host_label, parse_pwd_to_path, sanitize_download_filename,
    sanitize_slug, sanitize_ui_text, validate_host_label, validate_rex_id_token,
};

pub const KILN_URL_ENV: &str = "REX_NIRI_KILN_URL";
pub const DEFAULT_KILN_URL: &str = "http://100.110.43.11:8095";
pub const SPEACHES_URL_ENV: &str = "REX_NIRI_SPEACHES_URL";
pub const SPEACHES_MODEL_ENV: &str = "REX_NIRI_SPEACHES_MODEL";
pub const DEFAULT_SPEACHES_MODEL: &str = "Systran/faster-whisper-small.en";

pub const MAX_COCKPIT_UPLOAD_BYTES: usize = 10 * 1024 * 1024;
const MAX_STT_AUDIO_BYTES: usize = 25 * 1024 * 1024;
const PEEK_MAX_BYTES: usize = 256 * 1024;
const MAX_HTTP_RESPONSE_BYTES: usize = 2 * 1024 * 1024;
const MAX_INPUT_TEXT_BYTES: usize = 4096;
const KILN_SNAPSHOT_TIMEOUT: Duration = Duration::from_millis(1500);
const KILN_ANSWER_TIMEOUT: Duration = Duration::from_secs(3);
const SPEACHES_TIMEOUT: Duration = Duration::from_secs(15);

/// Result of a live terminal peek capture.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PeekResult {
    pub host: String,
    pub session_id: String,
    pub block_id: String,
    pub pwd: Option<String>,
    pub lines: Vec<String>,
    pub text: String,
}

/// Resolves a cockpit host label (`"local"`, current hostname, or a validated fleet host)
/// to its Rex Unix socket endpoint (synchronous fast-path helper).
pub fn endpoint_for_host(host: &str) -> Result<RexEndpoint> {
    let trimmed = host.trim();
    ensure!(!trimmed.is_empty(), "host must not be empty");
    let local_name = local_hostname();
    if is_local_host_label(trimmed, &local_name) {
        return Ok(RexEndpoint::Unix(local_socket_path()));
    }
    validate_host_label(trimmed)?;
    Ok(RexEndpoint::Unix(fleet_socket_path(trimmed)?))
}

/// Resolves a cockpit host label to a live Rex endpoint, preferring an active Unix tunnel socket
/// and falling back to direct `https://` / `wss://` endpoints from local `rex hosts`.
pub async fn resolve_endpoint_for_host(host: &str) -> Result<RexEndpoint> {
    let trimmed = host.trim();
    ensure!(!trimmed.is_empty(), "host must not be empty");
    let (ep, _) = resolve_attach_endpoint_async(None, Some(trimmed)).await?;
    Ok(ep)
}

/// Strips ANSI CSI/OSC/DCS/ESC escape sequences and control characters, normalizes `\r\n`,
/// drops trailing empty blank lines, and returns the last `max_lines.clamp(1, 100)` lines.
pub fn strip_ansi_and_tail(raw: &str, max_lines: usize) -> Vec<String> {
    let limit = max_lines.clamp(1, 100);
    let mut cleaned = String::with_capacity(raw.len());
    let bytes = raw.as_bytes();
    let mut i = 0usize;

    while i < bytes.len() {
        let b = bytes[i];
        if b == 0x1b {
            i += 1;
            if i >= bytes.len() {
                break;
            }
            match bytes[i] {
                // CSI: ESC [ <params 0x30..=0x3F>* <interm 0x20..=0x2F>* <final 0x40..=0x7E>
                b'[' => {
                    i += 1;
                    while i < bytes.len() && (0x20..=0x3f).contains(&bytes[i]) {
                        i += 1;
                    }
                    if i < bytes.len() && (0x40..=0x7e).contains(&bytes[i]) {
                        i += 1;
                    }
                }
                // OSC / DCS / SOS / PM / APC: terminated by BEL (0x07) or ST (ESC \)
                b']' | b'P' | b'X' | b'^' | b'_' => {
                    i += 1;
                    while i < bytes.len() {
                        if bytes[i] == 0x07 {
                            i += 1;
                            break;
                        }
                        if bytes[i] == 0x1b && i + 1 < bytes.len() && bytes[i + 1] == b'\\' {
                            i += 2;
                            break;
                        }
                        i += 1;
                    }
                }
                // 2-byte / nF escape sequences: intermediates (0x20..=0x2F)* + final (0x30..=0x7E)
                0x20..=0x2f => {
                    i += 1;
                    while i < bytes.len() && (0x20..=0x2f).contains(&bytes[i]) {
                        i += 1;
                    }
                    if i < bytes.len() && (0x30..=0x7e).contains(&bytes[i]) {
                        i += 1;
                    }
                }
                _ => {
                    i += 1;
                }
            }
            continue;
        }

        if b == b'\r' {
            if i + 1 < bytes.len() && bytes[i + 1] == b'\n' {
                cleaned.push('\n');
                i += 2;
            } else {
                i += 1;
            }
            continue;
        }

        if b == b'\n' || b == b'\t' {
            cleaned.push(b as char);
            i += 1;
            continue;
        }

        if b < 0x20 || b == 0x7f {
            i += 1;
            continue;
        }

        // Valid UTF-8 character slice from `raw[i..]`.
        let ch = raw[i..].chars().next().expect("valid utf8 boundary");
        if !ch.is_control() {
            cleaned.push(ch);
        }
        i += ch.len_utf8();
    }

    let mut lines: Vec<String> = cleaned.split('\n').map(str::to_owned).collect();
    while lines.last().is_some_and(|l| l.trim().is_empty()) {
        lines.pop();
    }
    if lines.len() > limit {
        lines.drain(..lines.len() - limit);
    }
    lines
}

/// Captures a bounded plain-text tail of the focused block in `(host, session_id)`.
pub async fn capture_session_peek(
    host: &str,
    session_id: &str,
    max_lines: usize,
) -> Result<PeekResult> {
    validate_rex_id_token(session_id, "session_id")?;
    let endpoint = resolve_endpoint_for_host(host).await?;
    let mut client = connect_control(
        &endpoint,
        ClientKind::Other,
        "rex-niri-cockpit-peek",
        Duration::from_secs(3),
    )
    .await?;

    let res = tokio::time::timeout(Duration::from_secs(3), async {
        client
            .call(session::Attach::new(session_id))
            .await
            .context("session.attach failed")?;
        let view = client
            .call(session::View::new(session_id))
            .await
            .context("session.view failed")?;
        let block_id = collect_view_block_ids(&view)
            .into_iter()
            .next()
            .ok_or_else(|| anyhow::anyhow!("session {session_id:?} has no terminal block"))?;

        let pwd = client
            .call(terminal::Pwd::new().on(session_id, &block_id))
            .await
            .ok()
            .and_then(|r| r.pwd.as_deref().and_then(parse_pwd_to_path));

        let fmt_resp = client
            .call(
                terminal::Format::new()
                    .format("text")
                    .max_bytes(PEEK_MAX_BYTES as i64)
                    .on(session_id, &block_id),
            )
            .await
            .context("com.superlogical.terminal.format failed")?;

        let mut content = fmt_resp.content;
        if content.len() > PEEK_MAX_BYTES {
            let cut = floor_char_boundary(&content, PEEK_MAX_BYTES);
            content.truncate(cut);
        }
        if let Some(blob_id) = fmt_resp.id {
            let mut offset = content.len() as i64;
            while content.len() < PEEK_MAX_BYTES {
                let remaining = PEEK_MAX_BYTES - content.len();
                let chunk = client
                    .call(
                        terminal::BlobRead::new()
                            .id(blob_id)
                            .offset(offset)
                            .max_bytes(remaining as i64)
                            .on(session_id, &block_id),
                    )
                    .await
                    .context("com.superlogical.terminal.blob_read failed")?;
                if chunk.data.is_empty() {
                    break;
                }
                offset += chunk.data.len() as i64;
                if content.len() + chunk.data.len() <= PEEK_MAX_BYTES {
                    content.push_str(&chunk.data);
                } else {
                    let take = floor_char_boundary(&chunk.data, remaining);
                    content.push_str(&chunk.data[..take]);
                    break;
                }
                if chunk.eof {
                    break;
                }
            }
        }

        let lines = strip_ansi_and_tail(&content, max_lines);
        let text = lines.join("\n");
        Ok::<_, anyhow::Error>(PeekResult {
            host: host.trim().to_owned(),
            session_id: session_id.to_owned(),
            block_id,
            pwd,
            lines,
            text,
        })
    })
    .await
    .context("session peek timed out")?;

    let _ = tokio::time::timeout(Duration::from_millis(150), client.close()).await;
    res
}

fn floor_char_boundary(s: &str, max_bytes: usize) -> usize {
    if max_bytes >= s.len() {
        return s.len();
    }
    let mut idx = max_bytes;
    while idx > 0 && !s.is_char_boundary(idx) {
        idx -= 1;
    }
    idx
}

/// Resolves a quick-reply / control action into the exact byte string written to a terminal block.
pub fn resolve_input_payload(
    action: &str,
    text: Option<&str>,
    press_enter: bool,
) -> Result<String> {
    match action.trim() {
        "approve" => Ok("y\r".to_owned()),
        "deny" => Ok("n\r".to_owned()),
        "interrupt" => Ok("\x03".to_owned()),
        "enter" => Ok("\r".to_owned()),
        "text" => {
            let raw = text.ok_or_else(|| anyhow::anyhow!("text action requires non-empty text"))?;
            ensure!(!raw.is_empty(), "input text must not be empty");
            ensure!(
                raw.len() <= MAX_INPUT_TEXT_BYTES,
                "input text exceeds {MAX_INPUT_TEXT_BYTES} byte limit"
            );
            ensure!(!raw.contains('\0'), "input text must not contain NUL bytes");
            if press_enter {
                Ok(format!("{raw}\r"))
            } else {
                Ok(raw.to_owned())
            }
        }
        other => bail!("unsupported input action {other:?}"),
    }
}

/// Sends a quick-reply, approval, denial, interrupt, or text payload to the focused block of `(host, session_id)`.
pub async fn send_session_input(
    host: &str,
    session_id: &str,
    action: &str,
    text: Option<&str>,
    press_enter: bool,
) -> Result<Value> {
    validate_rex_id_token(session_id, "session_id")?;
    let payload = resolve_input_payload(action, text, press_enter)?;
    let endpoint = resolve_endpoint_for_host(host).await?;
    let mut client = connect_control(
        &endpoint,
        ClientKind::Cli,
        "rex-niri-cockpit-input",
        Duration::from_secs(3),
    )
    .await?;

    let res = tokio::time::timeout(Duration::from_secs(3), async {
        client
            .call(session::Attach::new(session_id))
            .await
            .context("session.attach failed")?;
        let view = client
            .call(session::View::new(session_id))
            .await
            .context("session.view failed")?;
        let block_id = collect_view_block_ids(&view)
            .into_iter()
            .next()
            .ok_or_else(|| anyhow::anyhow!("session {session_id:?} has no terminal block"))?;

        let bytes = payload.len();
        client
            .call(terminal::Write::new(payload).on(session_id, &block_id))
            .await
            .context("com.superlogical.terminal.write failed")?;

        Ok::<_, anyhow::Error>(json!({
            "ok": true,
            "host": host.trim(),
            "session_id": session_id,
            "block_id": block_id,
            "bytes": bytes,
        }))
    })
    .await
    .context("session input timed out")?;

    let _ = tokio::time::timeout(Duration::from_millis(150), client.close()).await;
    res
}

struct TempUploadGuard {
    file_path: PathBuf,
    dir_path: PathBuf,
}

impl Drop for TempUploadGuard {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.file_path);
        let _ = std::fs::remove_dir(&self.dir_path);
    }
}

fn write_temp_upload_file(clean_filename: &str, bytes: &[u8]) -> Result<TempUploadGuard> {
    let base_dir = runtime_dir().join("rex-niri-uploads");
    std::fs::create_dir_all(&base_dir)?;
    std::fs::set_permissions(&base_dir, std::fs::Permissions::from_mode(0o700))?;

    let uuid = generate_uuid_v4()?;
    let upload_dir = base_dir.join(uuid);
    std::fs::create_dir(&upload_dir)?;
    std::fs::set_permissions(&upload_dir, std::fs::Permissions::from_mode(0o700))?;

    let file_path = upload_dir.join(clean_filename);
    let write_res = (|| {
        use std::io::Write as _;
        let mut f = std::fs::OpenOptions::new()
            .create_new(true)
            .write(true)
            .mode(0o600)
            .open(&file_path)?;
        f.write_all(bytes)?;
        f.sync_all()?;
        Ok::<(), std::io::Error>(())
    })();
    if let Err(err) = write_res {
        let _ = std::fs::remove_file(&file_path);
        let _ = std::fs::remove_dir(&upload_dir);
        return Err(err.into());
    }

    Ok(TempUploadGuard {
        file_path,
        dir_path: upload_dir,
    })
}

/// Uploads `bytes` (up to 10 MiB) into the focused block of `(host, session_id)`.
///
/// Writes to a `0600` temp file under `$XDG_RUNTIME_DIR/rex-niri-uploads/` that is always cleaned
/// up on drop, streams it via `endpoint::upload_file_with_client`, and optionally writes the
/// shell-quoted sanitized filename + space into the terminal block when `paste_path` is true.
pub async fn upload_file_to_session(
    host: &str,
    session_id: &str,
    filename: &str,
    bytes: &[u8],
    paste_path: bool,
) -> Result<Value> {
    validate_rex_id_token(session_id, "session_id")?;
    ensure!(
        bytes.len() <= MAX_COCKPIT_UPLOAD_BYTES,
        "upload exceeds {} byte limit (got {} bytes)",
        MAX_COCKPIT_UPLOAD_BYTES,
        bytes.len()
    );
    let clean_name = sanitize_download_filename(filename);
    let temp_guard = write_temp_upload_file(&clean_name, bytes)?;

    let endpoint = resolve_endpoint_for_host(host).await?;
    let mut client = connect_control(
        &endpoint,
        ClientKind::Cli,
        "rex-niri-cockpit-upload",
        Duration::from_secs(5),
    )
    .await?;

    let res = async {
        client
            .call(session::Attach::new(session_id))
            .await
            .context("session.attach failed")?;
        let view = client
            .call(session::View::new(session_id))
            .await
            .context("session.view failed")?;
        let block_id = collect_view_block_ids(&view)
            .into_iter()
            .next()
            .ok_or_else(|| anyhow::anyhow!("session {session_id:?} has no terminal block"))?;

        let sent = upload_file_with_client(
            &endpoint,
            &mut client,
            session_id,
            &block_id,
            &temp_guard.file_path,
            MAX_COCKPIT_UPLOAD_BYTES,
        )
        .await?;

        if paste_path {
            let quoted = shell_quote_argv(std::slice::from_ref(&clean_name))?;
            client
                .call(terminal::Write::new(format!("{quoted} ")).on(session_id, &block_id))
                .await
                .context("failed to paste uploaded filename into terminal")?;
        }

        Ok::<_, anyhow::Error>(json!({
            "ok": true,
            "host": host.trim(),
            "session_id": session_id,
            "block_id": block_id,
            "filename": clean_name,
            "bytes": sent,
            "pasted": paste_path,
        }))
    }
    .await;

    let _ = tokio::time::timeout(Duration::from_millis(150), client.close()).await;
    drop(temp_guard);
    res
}

fn is_valid_dns_label(label: &str) -> bool {
    !label.is_empty()
        && label.len() <= 63
        && !label.starts_with('-')
        && !label.ends_with('-')
        && label
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-')
}

fn is_tailscale_ts_net(host: &str) -> bool {
    let lower = host.to_ascii_lowercase();
    let Some(prefix) = lower.strip_suffix(".ts.net") else {
        return false;
    };
    !prefix.is_empty() && prefix.split('.').all(is_valid_dns_label)
}

fn is_tailscale_ipv4(ip: Ipv4Addr) -> bool {
    let octets = ip.octets();
    octets[0] == 100 && (octets[1] & 0b1100_0000) == 64
}

fn is_tailscale_ipv6(ip: Ipv6Addr) -> bool {
    let segs = ip.segments();
    segs[0] == 0xfd7a && segs[1] == 0x115c && segs[2] == 0xa1e0
}

fn is_allowed_loopback_or_tailnet_host(host: &str) -> bool {
    let trimmed = host.trim_start_matches('[').trim_end_matches(']');
    if trimmed.eq_ignore_ascii_case("localhost") || is_tailscale_ts_net(trimmed) {
        return true;
    }
    if let Ok(ip) = trimmed.parse::<IpAddr>() {
        return match ip {
            IpAddr::V4(v4) => v4.is_loopback() || is_tailscale_ipv4(v4),
            IpAddr::V6(v6) => v6.is_loopback() || is_tailscale_ipv6(v6),
        };
    }
    false
}

fn validate_local_or_tailnet_http_url(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.chars().any(|c| c.is_control() || c.is_whitespace()) {
        return None;
    }
    let parsed = Url::parse(trimmed).ok()?;
    if parsed.scheme() != "http"
        || !parsed.username().is_empty()
        || parsed.password().is_some()
        || parsed.query().is_some()
        || parsed.fragment().is_some()
    {
        return None;
    }
    if !parsed.path().is_empty() && parsed.path() != "/" {
        return None;
    }
    let host_raw = parsed.host_str()?;
    if !is_allowed_loopback_or_tailnet_host(host_raw) {
        return None;
    }
    let port = parsed.port_or_known_default().filter(|&p| p > 0)?;
    // Reject explicit `:0` in raw authority (Url::parse rejects `:0` or normalizes port 0).
    let after_scheme = trimmed.split_once("://")?.1;
    let authority = after_scheme.split('/').next()?;
    if let Some((_, p_str)) = authority.rsplit_once(':')
        && !authority.ends_with(']')
        && p_str.parse::<u16>().ok() == Some(0)
    {
        return None;
    }
    let host_norm = host_raw.to_ascii_lowercase();
    Some(format!("http://{host_norm}:{port}"))
}

/// Validates a Kiln control-plane base URL (`http://` loopback or Tailscale `100.64.0.0/10` / `*.ts.net`,
/// no credentials, query, or fragment). Defaults to `DEFAULT_KILN_URL` when `raw` is `None` or empty.
pub fn parse_kiln_base_url(raw: Option<&str>) -> Option<String> {
    match raw.map(str::trim).filter(|s| !s.is_empty()) {
        None => Some(DEFAULT_KILN_URL.to_owned()),
        Some(val) => validate_local_or_tailnet_http_url(val),
    }
}

/// Validates a Speaches STT base URL (`http://` loopback or Tailscale `100.64.0.0/10` / `*.ts.net`,
/// no credentials, query, or fragment). Returns `None` when unset or invalid.
pub fn parse_speaches_base_url(raw: Option<&str>) -> Option<String> {
    let val = raw.map(str::trim).filter(|s| !s.is_empty())?;
    validate_local_or_tailnet_http_url(val)
}

fn resolve_kiln_base_url(kiln_url: Option<&str>) -> Option<String> {
    match kiln_url {
        Some(explicit) => parse_kiln_base_url(Some(explicit)),
        None => {
            let env_val = std::env::var(KILN_URL_ENV).ok();
            parse_kiln_base_url(env_val.as_deref())
        }
    }
}

/// Validates that a Kiln decision ID is exactly 64 lowercase hexadecimal characters.
pub fn validate_decision_id(decision_id: &str) -> Result<()> {
    ensure!(
        decision_id.len() == 64
            && decision_id
                .bytes()
                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b)),
        "decision_id must be 64 lowercase hex characters"
    );
    Ok(())
}

fn decode_chunked_body(raw: &[u8], max_bytes: usize) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    let mut pos = 0usize;
    loop {
        let Some(rel_end) = raw[pos..].windows(2).position(|w| w == b"\r\n") else {
            bail!("malformed chunked HTTP body: missing chunk size CRLF");
        };
        let size_line =
            std::str::from_utf8(&raw[pos..pos + rel_end]).context("invalid UTF-8 in chunk size")?;
        let hex_part = size_line.split(';').next().unwrap_or("").trim();
        let chunk_len = usize::from_str_radix(hex_part, 16)
            .with_context(|| format!("invalid hex chunk size {hex_part:?}"))?;
        pos += rel_end + 2;
        if chunk_len == 0 {
            break;
        }
        ensure!(
            out.len().saturating_add(chunk_len) <= max_bytes,
            "chunked HTTP body exceeds {max_bytes} byte limit"
        );
        ensure!(
            pos.saturating_add(chunk_len) <= raw.len(),
            "truncated chunked HTTP body"
        );
        out.extend_from_slice(&raw[pos..pos + chunk_len]);
        pos += chunk_len;
        if raw.get(pos..pos + 2) == Some(b"\r\n") {
            pos += 2;
        } else {
            bail!("malformed chunked HTTP body: missing trailing CRLF after chunk");
        }
    }
    Ok(out)
}

async fn http_request(
    base_url: &str,
    method: &str,
    path: &str,
    extra_headers: &[(&str, &str)],
    body: &[u8],
    timeout: Duration,
) -> Result<(u16, Vec<u8>)> {
    let parsed = Url::parse(base_url).context("invalid base URL")?;
    let host_str = parsed
        .host_str()
        .ok_or_else(|| anyhow::anyhow!("base URL missing host"))?;
    let connect_host = host_str
        .trim_start_matches('[')
        .trim_end_matches(']')
        .to_owned();
    let port = parsed
        .port_or_known_default()
        .ok_or_else(|| anyhow::anyhow!("base URL missing port"))?;
    let host_header = format!("{host_str}:{port}");

    let mut req =
        format!("{method} {path} HTTP/1.1\r\nHost: {host_header}\r\nConnection: close\r\n")
            .into_bytes();
    for (k, v) in extra_headers {
        req.extend_from_slice(format!("{k}: {v}\r\n").as_bytes());
    }
    if !body.is_empty() || method == "POST" {
        req.extend_from_slice(format!("Content-Length: {}\r\n", body.len()).as_bytes());
    }
    req.extend_from_slice(b"\r\n");
    req.extend_from_slice(body);

    tokio::time::timeout(timeout, async move {
        let mut stream = TcpStream::connect((connect_host.as_str(), port))
            .await
            .with_context(|| format!("failed to connect to {connect_host}:{port}"))?;
        stream.write_all(&req).await?;
        stream.flush().await?;

        let mut buf = Vec::with_capacity(4096);
        let mut tmp = [0u8; 4096];
        loop {
            let n = stream.read(&mut tmp).await?;
            if n == 0 {
                break;
            }
            ensure!(
                buf.len().saturating_add(n) <= MAX_HTTP_RESPONSE_BYTES + 64 * 1024,
                "HTTP response exceeds size limit"
            );
            buf.extend_from_slice(&tmp[..n]);
        }

        let header_end = buf
            .windows(4)
            .position(|w| w == b"\r\n\r\n")
            .ok_or_else(|| anyhow::anyhow!("incomplete HTTP response headers"))?;
        let head_str =
            std::str::from_utf8(&buf[..header_end]).context("non-UTF-8 HTTP response headers")?;
        let mut lines = head_str.split("\r\n");
        let status_line = lines
            .next()
            .ok_or_else(|| anyhow::anyhow!("empty HTTP response"))?;
        let status_code: u16 = status_line
            .split_whitespace()
            .nth(1)
            .and_then(|s| s.parse().ok())
            .ok_or_else(|| anyhow::anyhow!("invalid HTTP status line {status_line:?}"))?;

        let mut is_chunked = false;
        let mut content_length: Option<usize> = None;
        for line in lines {
            if let Some((name, val)) = line.split_once(':') {
                let lower = name.trim().to_ascii_lowercase();
                if lower == "transfer-encoding" && val.to_ascii_lowercase().contains("chunked") {
                    is_chunked = true;
                } else if lower == "content-length" {
                    content_length = val.trim().parse::<usize>().ok();
                }
            }
        }

        let raw_body = &buf[header_end + 4..];
        let decoded = if is_chunked {
            decode_chunked_body(raw_body, MAX_HTTP_RESPONSE_BYTES)?
        } else if let Some(len) = content_length {
            ensure!(
                len <= MAX_HTTP_RESPONSE_BYTES,
                "HTTP body exceeds size limit"
            );
            raw_body[..raw_body.len().min(len)].to_vec()
        } else {
            ensure!(
                raw_body.len() <= MAX_HTTP_RESPONSE_BYTES,
                "HTTP body exceeds size limit"
            );
            raw_body.to_vec()
        };
        Ok::<_, anyhow::Error>((status_code, decoded))
    })
    .await
    .context("HTTP request timed out")?
}

fn extract_json_array(val: Value, key: &str) -> Vec<Value> {
    match val {
        Value::Array(arr) => arr,
        Value::Object(mut map) => match map.remove(key) {
            Some(Value::Array(arr)) => arr,
            _ => Vec::new(),
        },
        _ => Vec::new(),
    }
}

/// Fetches live Kiln decisions and claims within a bounded 1.5s timeout.
///
/// Always degrades gracefully to `{"reachable": false, "decisions": [], "claims_count": 0, "claims": []}`
/// on any timeout, validation error, or network error.
pub async fn fetch_kiln_snapshot(kiln_url: Option<&str>) -> Value {
    let empty = || {
        json!({
            "reachable": false,
            "decisions": [],
            "claims_count": 0,
            "claims": [],
        })
    };

    let Some(base_url) = resolve_kiln_base_url(kiln_url) else {
        return empty();
    };

    let res = tokio::time::timeout(KILN_SNAPSHOT_TIMEOUT, async {
        let dec_fut = http_request(
            &base_url,
            "GET",
            "/v1/decisions",
            &[("Accept", "application/json")],
            &[],
            KILN_SNAPSHOT_TIMEOUT,
        );
        let claims_fut = http_request(
            &base_url,
            "GET",
            "/v1/claims",
            &[("Accept", "application/json")],
            &[],
            KILN_SNAPSHOT_TIMEOUT,
        );
        let (dec_res, claims_res) = tokio::join!(dec_fut, claims_fut);

        let mut reachable = false;
        let decisions = match dec_res {
            Ok((code, body)) if (200..300).contains(&code) => {
                reachable = true;
                serde_json::from_slice::<Value>(&body)
                    .map(|v| extract_json_array(v, "decisions"))
                    .unwrap_or_default()
            }
            _ => Vec::new(),
        };
        let claims = match claims_res {
            Ok((code, body)) if (200..300).contains(&code) => {
                reachable = true;
                serde_json::from_slice::<Value>(&body)
                    .map(|v| extract_json_array(v, "claims"))
                    .unwrap_or_default()
            }
            _ => Vec::new(),
        };

        json!({
            "reachable": reachable,
            "decisions": decisions,
            "claims_count": claims.len(),
            "claims": claims,
        })
    })
    .await;

    res.unwrap_or_else(|_| empty())
}

/// Submits an answer to a pending Kiln decision (`POST /v1/decisions/{decision_id}/answer`).
pub async fn answer_kiln_decision(
    kiln_url: Option<&str>,
    decision_id: &str,
    text: &str,
) -> Result<Value> {
    validate_decision_id(decision_id)?;
    ensure!(
        !text.trim().is_empty(),
        "decision answer text must not be empty"
    );
    ensure!(
        text.len() <= MAX_INPUT_TEXT_BYTES,
        "decision answer text exceeds {MAX_INPUT_TEXT_BYTES} byte limit"
    );
    ensure!(
        !text.contains('\0'),
        "decision answer text must not contain NUL bytes"
    );

    let base_url = resolve_kiln_base_url(kiln_url)
        .ok_or_else(|| anyhow::anyhow!("invalid or disallowed Kiln base URL"))?;
    let path = format!("/v1/decisions/{decision_id}/answer");
    let body = serde_json::to_vec(&json!({ "text": text }))?;

    let (status, resp_body) = http_request(
        &base_url,
        "POST",
        &path,
        &[
            ("Content-Type", "application/json"),
            ("Accept", "application/json"),
        ],
        &body,
        KILN_ANSWER_TIMEOUT,
    )
    .await?;

    ensure!(
        (200..300).contains(&status),
        "Kiln decision answer failed with HTTP {status}: {}",
        sanitize_ui_text(&String::from_utf8_lossy(&resp_body), 200)
    );

    if resp_body.is_empty() {
        return Ok(json!({ "ok": true, "decision_id": decision_id }));
    }
    Ok(serde_json::from_slice(&resp_body)
        .unwrap_or_else(|_| json!({ "ok": true, "decision_id": decision_id })))
}

/// Builds a `multipart/form-data` request body for OpenAI/Speaches `/v1/audio/transcriptions`.
pub fn build_speaches_multipart_body(
    boundary: &str,
    model: &str,
    filename: &str,
    content_type: &str,
    audio: &[u8],
) -> Vec<u8> {
    let clean_filename = sanitize_download_filename(filename);
    let clean_model: String = model.trim().chars().filter(|c| !c.is_control()).collect();
    let effective_model = if clean_model.is_empty() {
        DEFAULT_SPEACHES_MODEL
    } else {
        clean_model.as_str()
    };
    let clean_ct: String = content_type
        .trim()
        .chars()
        .filter(|c| !c.is_control())
        .collect();
    let effective_ct = if clean_ct.is_empty() {
        "application/octet-stream"
    } else {
        clean_ct.as_str()
    };

    let mut body = Vec::with_capacity(audio.len() + 512);
    body.extend_from_slice(
        format!(
            "--{boundary}\r\n\
             Content-Disposition: form-data; name=\"model\"\r\n\r\n\
             {effective_model}\r\n\
             --{boundary}\r\n\
             Content-Disposition: form-data; name=\"file\"; filename=\"{clean_filename}\"\r\n\
             Content-Type: {effective_ct}\r\n\r\n"
        )
        .as_bytes(),
    );
    body.extend_from_slice(audio);
    body.extend_from_slice(format!("\r\n--{boundary}--\r\n").as_bytes());
    body
}

/// Proxies an audio buffer to Speaches (`POST <base>/v1/audio/transcriptions`) and returns the transcribed text.
pub async fn transcribe_audio_via_speaches(
    speaches_url: &str,
    model: &str,
    filename: &str,
    content_type: &str,
    audio: &[u8],
) -> Result<String> {
    let base_url = parse_speaches_base_url(Some(speaches_url))
        .ok_or_else(|| anyhow::anyhow!("invalid or disallowed Speaches URL"))?;
    ensure!(!audio.is_empty(), "audio payload must not be empty");
    ensure!(
        audio.len() <= MAX_STT_AUDIO_BYTES,
        "audio payload exceeds {MAX_STT_AUDIO_BYTES} byte limit"
    );

    let boundary = format!("----rex-niri-stt-{}", generate_uuid_v4()?);
    let body = build_speaches_multipart_body(&boundary, model, filename, content_type, audio);
    let ct_header = format!("multipart/form-data; boundary={boundary}");

    let (status, resp_body) = http_request(
        &base_url,
        "POST",
        "/v1/audio/transcriptions",
        &[
            ("Content-Type", ct_header.as_str()),
            ("Accept", "application/json"),
        ],
        &body,
        SPEACHES_TIMEOUT,
    )
    .await?;

    ensure!(
        (200..300).contains(&status),
        "Speaches transcription failed with HTTP {status}: {}",
        sanitize_ui_text(&String::from_utf8_lossy(&resp_body), 200)
    );

    let parsed: Value =
        serde_json::from_slice(&resp_body).context("failed to parse Speaches JSON response")?;
    let text = parsed
        .get("text")
        .and_then(Value::as_str)
        .ok_or_else(|| anyhow::anyhow!("Speaches response missing 'text' field"))?;
    Ok(text.trim().to_owned())
}

/// Strict allowlist mapping cockpit agent intents to command argv.
pub fn resolve_agent_argv(agent: &str) -> Result<Vec<String>> {
    match agent.trim().to_ascii_lowercase().as_str() {
        "claude" => Ok(vec!["claude".to_owned()]),
        "codex" => Ok(vec!["codex".to_owned()]),
        "omp" => Ok(vec!["omp".to_owned()]),
        "gemini" => Ok(vec!["gemini".to_owned()]),
        "agy" | "antigravity" => Ok(vec!["agy".to_owned()]),
        "shell" => Ok(Vec::new()),
        other => {
            bail!("unsupported agent {other:?}; allowed: claude, codex, omp, gemini, agy, shell")
        }
    }
}

fn validate_optional_cwd(cwd: Option<&str>) -> Result<Option<String>> {
    let Some(raw) = cwd.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(None);
    };
    ensure!(raw.starts_with('/'), "cwd {raw:?} must be an absolute path");
    ensure!(
        !raw.chars().any(|c| c == '\0' || c.is_control()),
        "cwd {raw:?} contains control characters"
    );
    Ok(Some(raw.to_owned()))
}

/// Spawns a new Rex session on `host` (or auto-selected host via `placement`) running an allowlisted agent.
pub async fn spawn_liquid_session(
    host: Option<&str>,
    agent: &str,
    cwd: Option<&str>,
    label: Option<&str>,
    prompt: Option<&str>,
) -> Result<Value> {
    let argv = resolve_agent_argv(agent)?;
    let clean_cwd = validate_optional_cwd(cwd)?;
    let clean_label = label
        .map(|l| sanitize_ui_text(l, 64))
        .filter(|s| !s.is_empty());
    let clean_prompt = match prompt.map(str::trim).filter(|s| !s.is_empty()) {
        Some(p) => {
            ensure!(
                p.len() <= MAX_INPUT_TEXT_BYTES,
                "prompt exceeds {MAX_INPUT_TEXT_BYTES} byte limit"
            );
            ensure!(!p.contains('\0'), "prompt must not contain NUL bytes");
            Some(p.to_owned())
        }
        None => None,
    };

    let target_host = match host.map(str::trim).filter(|s| !s.is_empty()) {
        Some(h) if !h.eq_ignore_ascii_case("auto") => h.to_owned(),
        _ => {
            let fleet = collect_fleet_status().await;
            let decision = compute_placement(Some("auto"), &fleet).await;
            if decision.recommended_host.trim().is_empty() {
                "local".to_owned()
            } else {
                decision.recommended_host
            }
        }
    };

    let endpoint = resolve_endpoint_for_host(&target_host).await?;
    let mut client = connect_control(
        &endpoint,
        ClientKind::Cli,
        "rex-niri-cockpit-spawn",
        Duration::from_secs(5),
    )
    .await?;

    let res = async {
        let mut layout = Layout::shell();
        if let Some(dir) = &clean_cwd {
            layout = layout.cwd(dir);
        }
        if !argv.is_empty() {
            layout = layout.command(argv.iter().cloned());
        }

        let mut req = session::Create::new()
            .initial_windows([session::CreateInitialWindow::new().layout(layout)]);
        if let Some(lbl) = &clean_label {
            req = req.label(lbl);
        }
        let created = client.call(req).await.context("session.create failed")?;
        let block_id = created
            .initial_windows
            .first()
            .and_then(|w| w.block_ids.first())
            .cloned();

        if let (Some(p), Some(bid)) = (&clean_prompt, &block_id) {
            let _ = client.call(session::Attach::new(&created.session_id)).await;
            tokio::time::sleep(Duration::from_millis(400)).await;
            let _ = client
                .call(terminal::Write::new(format!("{p}\r")).on(&created.session_id, bid))
                .await;
        }

        Ok::<_, anyhow::Error>(json!({
            "ok": true,
            "host": target_host,
            "session_id": created.session_id,
            "block_id": block_id,
            "agent": agent.trim().to_ascii_lowercase(),
            "label": clean_label,
            "cwd": clean_cwd,
        }))
    }
    .await;

    let _ = tokio::time::timeout(Duration::from_millis(150), client.close()).await;
    res
}

/// Teleports a session from `source_host` to `target_host`, preserving label, working directory,
/// and the chosen OSC 7577 resume command (without environment secrets).
pub async fn teleport_session(
    source_host: &str,
    session_id: &str,
    target_host: &str,
) -> Result<Value> {
    validate_rex_id_token(session_id, "session_id")?;
    let source_ep = resolve_endpoint_for_host(source_host).await?;
    let target_ep = resolve_endpoint_for_host(target_host).await?;

    let mut src_client = connect_control(
        &source_ep,
        ClientKind::Other,
        "rex-niri-cockpit-teleport-src",
        Duration::from_secs(3),
    )
    .await?;

    let src_info = tokio::time::timeout(Duration::from_secs(3), async {
        src_client
            .call(session::Attach::new(session_id))
            .await
            .context("source session.attach failed")?;
        let view = src_client
            .call(session::View::new(session_id))
            .await
            .context("source session.view failed")?;
        let block_id = collect_view_block_ids(&view)
            .into_iter()
            .next()
            .ok_or_else(|| {
                anyhow::anyhow!("source session {session_id:?} has no terminal block")
            })?;

        let label = view
            .label
            .as_deref()
            .map(|l| sanitize_ui_text(l, 64))
            .filter(|s| !s.is_empty());

        let pwd = src_client
            .call(terminal::Pwd::new().on(session_id, &block_id))
            .await
            .ok()
            .and_then(|r| r.pwd.as_deref().and_then(parse_pwd_to_path));

        let chosen_resume = src_client
            .call(terminal::ProgramResumeRecords::new().on(session_id, &block_id))
            .await
            .ok()
            .and_then(|r| pick_chosen_resume_record(&r));

        Ok::<_, anyhow::Error>((label, pwd, chosen_resume))
    })
    .await
    .context("source session inspection timed out")?;

    let _ = tokio::time::timeout(Duration::from_millis(150), src_client.close()).await;
    let (label, pwd, chosen_resume) = src_info?;

    let effective_cwd = chosen_resume.as_ref().and_then(|c| c.cwd.clone()).or(pwd);

    let mut dst_client = connect_control(
        &target_ep,
        ClientKind::Cli,
        "rex-niri-cockpit-teleport-dst",
        Duration::from_secs(5),
    )
    .await?;

    let dst_res = async {
        let mut layout = Layout::shell();
        if let Some(dir) = &effective_cwd {
            layout = layout.cwd(dir);
        }
        let mut req = session::Create::new()
            .initial_windows([session::CreateInitialWindow::new().layout(layout)]);
        if let Some(lbl) = &label {
            req = req.label(lbl);
        }
        let created = dst_client
            .call(req)
            .await
            .context("target session.create failed")?;
        let new_block_id = created
            .initial_windows
            .first()
            .and_then(|w| w.block_ids.first())
            .cloned();

        let resumed_command = if let (Some(resume), Some(bid)) = (&chosen_resume, &new_block_id) {
            let quoted = shell_quote_argv(&resume.command)?;
            let _ = dst_client
                .call(session::Attach::new(&created.session_id))
                .await;
            dst_client
                .call(terminal::Write::new(format!("{quoted}\n")).on(&created.session_id, bid))
                .await
                .context("failed to run resumed command on target")?;
            Some(resume.command.clone())
        } else {
            None
        };

        Ok::<_, anyhow::Error>(json!({
            "ok": true,
            "source_host": source_host.trim(),
            "source_session_id": session_id,
            "target_host": target_host.trim(),
            "session_id": created.session_id,
            "block_id": new_block_id,
            "label": label,
            "cwd": effective_cwd,
            "resumed_command": resumed_command,
        }))
    }
    .await;

    let _ = tokio::time::timeout(Duration::from_millis(150), dst_client.close()).await;
    dst_res
}

/// Deterministic natural-language fleet command parsed for Android's Voice Walkie-Talkie.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum VoiceCommand {
    Approve {
        target: Option<String>,
    },
    Deny {
        target: Option<String>,
    },
    Interrupt {
        target: Option<String>,
    },
    Beam {
        target: Option<String>,
    },
    Disown,
    Spawn {
        agent: String,
        repo: Option<String>,
        host: Option<String>,
    },
    Tell {
        target: String,
        message: String,
    },
    FallbackInput {
        text: String,
    },
}

/// Session selection policy when resolving a [`VoiceCommand`] target against live fleet state.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VoiceTargetMode {
    BlockedOnly,
    BlockedOrError,
    Interruptible,
    AttentionOrAny,
    NamedOnly,
}

fn strip_voice_edge_punct(s: &str) -> &str {
    s.trim()
        .trim_matches(|c: char| matches!(c, '.' | '!' | '?' | ',' | ';' | ':'))
        .trim()
}

fn clean_voice_target(raw: &str) -> Option<String> {
    let mut s = strip_voice_edge_punct(raw);
    for prefix in ["on ", "to ", "the "] {
        if s.len() > prefix.len() && s[..prefix.len()].eq_ignore_ascii_case(prefix) {
            s = strip_voice_edge_punct(&s[prefix.len()..]);
        }
    }
    if s.is_empty() {
        None
    } else {
        Some(s.to_owned())
    }
}

fn strip_trailing_desk_phrase(raw: &str) -> &str {
    let s = strip_voice_edge_punct(raw);
    let lower = s.to_ascii_lowercase();
    for suffix in [" to desktop", " to desk", "to desktop", "to desk"] {
        if lower.ends_with(suffix) {
            return strip_voice_edge_punct(&s[..s.len() - suffix.len()]);
        }
    }
    s
}

fn split_first_word(s: &str) -> (&str, &str) {
    let trimmed = s.trim_start();
    match trimmed.find(char::is_whitespace) {
        Some(idx) => (&trimmed[..idx], trimmed[idx..].trim_start()),
        None => (trimmed, ""),
    }
}

/// Parses a voice transcript into a deterministic [`VoiceCommand`].
pub fn parse_voice_command(raw: &str) -> Result<VoiceCommand> {
    let trimmed = raw.trim();
    ensure!(!trimmed.is_empty(), "voice command text must not be empty");
    ensure!(
        trimmed.len() <= MAX_INPUT_TEXT_BYTES,
        "voice command exceeds {MAX_INPUT_TEXT_BYTES} byte limit"
    );
    ensure!(
        !trimmed.contains('\0'),
        "voice command must not contain NUL bytes"
    );

    let lower_trimmed = trimmed.to_ascii_lowercase();

    // Multi-word Ctrl-C / Control-C prefixes.
    for prefix in ["ctrl-c", "ctrl c", "control-c", "control c"] {
        if let Some(rest) = lower_trimmed.strip_prefix(prefix) {
            let boundary_ok = rest.is_empty()
                || rest.starts_with(char::is_whitespace)
                || rest.starts_with(['.', '!', '?', ',', ':', ';']);
            if boundary_ok {
                let raw_rest = &trimmed[prefix.len()..];
                return Ok(VoiceCommand::Interrupt {
                    target: clean_voice_target(raw_rest),
                });
            }
        }
    }

    let (first_raw, rest_raw) = split_first_word(trimmed);
    let verb = strip_voice_edge_punct(first_raw).to_ascii_lowercase();

    match verb.as_str() {
        "approve" => Ok(VoiceCommand::Approve {
            target: clean_voice_target(rest_raw),
        }),
        "deny" => Ok(VoiceCommand::Deny {
            target: clean_voice_target(rest_raw),
        }),
        "interrupt" | "stop" => Ok(VoiceCommand::Interrupt {
            target: clean_voice_target(rest_raw),
        }),
        "beam" => {
            let cleaned = strip_trailing_desk_phrase(rest_raw);
            Ok(VoiceCommand::Beam {
                target: clean_voice_target(cleaned),
            })
        }
        "disown" => {
            let tail = strip_voice_edge_punct(rest_raw).to_ascii_lowercase();
            if tail.is_empty() || matches!(tail.as_str(), "all" | "desk" | "desktop" | "tiles") {
                Ok(VoiceCommand::Disown)
            } else {
                Ok(VoiceCommand::FallbackInput {
                    text: trimmed.to_owned(),
                })
            }
        }
        "spawn" => {
            let tokens: Vec<String> = rest_raw
                .split_whitespace()
                .map(|t| strip_voice_edge_punct(t).to_owned())
                .filter(|t| !t.is_empty())
                .collect();
            ensure!(
                !tokens.is_empty(),
                "spawn requires an agent (claude, codex, omp, gemini, agy, shell)"
            );
            let mut idx = 0usize;
            let raw_agent = tokens[idx].to_ascii_lowercase();
            idx += 1;
            let agent = if raw_agent == "claude"
                && tokens
                    .get(idx)
                    .is_some_and(|next| next.eq_ignore_ascii_case("code"))
            {
                idx += 1;
                "claude".to_owned()
            } else if raw_agent == "antigravity" {
                "agy".to_owned()
            } else {
                raw_agent
            };
            resolve_agent_argv(&agent)?;

            let mut repo: Option<String> = None;
            let mut host: Option<String> = None;
            while idx < tokens.len() {
                let kw = tokens[idx].to_ascii_lowercase();
                if kw == "in" && idx + 1 < tokens.len() && repo.is_none() {
                    let mut parts = vec![tokens[idx + 1].clone()];
                    idx += 2;
                    while idx < tokens.len() && !tokens[idx].eq_ignore_ascii_case("on") {
                        parts.push(tokens[idx].clone());
                        idx += 1;
                    }
                    repo = Some(parts.join("-"));
                } else if kw == "on" && idx + 1 < tokens.len() && host.is_none() {
                    host = Some(tokens[idx + 1].clone());
                    idx += 2;
                } else {
                    idx += 1;
                }
            }
            Ok(VoiceCommand::Spawn { agent, repo, host })
        }
        "tell" | "send" => {
            let after_to = if verb == "send" {
                let (maybe_to, after) = split_first_word(rest_raw);
                if strip_voice_edge_punct(maybe_to).eq_ignore_ascii_case("to") {
                    after
                } else {
                    rest_raw
                }
            } else {
                rest_raw
            };
            let (target_raw, msg_raw) = split_first_word(after_to);
            let target = strip_voice_edge_punct(target_raw);
            let message = msg_raw.trim();
            ensure!(
                !target.is_empty() && !message.is_empty(),
                "usage: {verb} <session> <message>"
            );
            Ok(VoiceCommand::Tell {
                target: target.to_owned(),
                message: message.to_owned(),
            })
        }
        _ => Ok(VoiceCommand::FallbackInput {
            text: trimmed.to_owned(),
        }),
    }
}

fn voice_status_rank(status: &str) -> u8 {
    match status {
        "blocked" => 0,
        "error" => 1,
        "working" => 2,
        "done" => 3,
        _ => 4,
    }
}

fn voice_host_matches(host: &HostProbeResult, query: &str, local_hostname: &str) -> bool {
    if host.name.eq_ignore_ascii_case(query) {
        return true;
    }
    if host.local && !local_hostname.is_empty() && local_hostname.eq_ignore_ascii_case(query) {
        return true;
    }
    let q_slug = sanitize_slug(query, "");
    !q_slug.is_empty()
        && (sanitize_slug(&host.name, "local") == q_slug
            || (host.local
                && !local_hostname.is_empty()
                && sanitize_slug(local_hostname, "local") == q_slug))
}

/// Resolves a voice target (named or priority-selected) against live reachable fleet sessions.
pub fn select_voice_target_session<'a>(
    hosts: &'a [HostProbeResult],
    target: Option<&str>,
    mode: VoiceTargetMode,
    local_hostname: &str,
) -> Option<(&'a HostProbeResult, &'a SessionStatus)> {
    let mut all: Vec<(u8, &'a HostProbeResult, &'a SessionStatus)> = Vec::new();
    for host in hosts {
        if !host.reachable {
            continue;
        }
        for sess in &host.sessions {
            all.push((voice_status_rank(&sess.status), host, sess));
        }
    }
    all.sort_by(|a, b| {
        a.0.cmp(&b.0)
            .then_with(|| a.1.name.cmp(&b.1.name))
            .then_with(|| a.2.label.cmp(&b.2.label))
            .then_with(|| a.2.id.cmp(&b.2.id))
    });

    if let Some(raw_target) = target.map(str::trim).filter(|s| !s.is_empty()) {
        // 1. Explicit `host/session` or `host:session` (ignoring `session:...` IDs).
        let explicit_pair = raw_target.split_once('/').or_else(|| {
            raw_target
                .split_once(':')
                .filter(|(lhs, _)| !lhs.eq_ignore_ascii_case("session"))
        });
        if let Some((h_q, s_q)) = explicit_pair {
            let s_slug = sanitize_slug(s_q, "");
            if let Some((_, h, s)) = all.iter().find(|(_, h, s)| {
                voice_host_matches(h, h_q, local_hostname)
                    && (s.id.eq_ignore_ascii_case(s_q)
                        || s.label.eq_ignore_ascii_case(s_q)
                        || (!s_slug.is_empty() && sanitize_slug(&s.label, "") == s_slug))
            }) {
                return Some((h, s));
            }
        }

        // 2. Exact session ID or label (case-insensitive).
        if let Some((_, h, s)) = all.iter().find(|(_, _, s)| {
            s.id.eq_ignore_ascii_case(raw_target) || s.label.eq_ignore_ascii_case(raw_target)
        }) {
            return Some((h, s));
        }

        // 3. Slug match (e.g. "onix core" -> "onix-core").
        let q_slug = sanitize_slug(raw_target, "");
        if !q_slug.is_empty()
            && let Some((_, h, s)) = all
                .iter()
                .find(|(_, _, s)| sanitize_slug(&s.label, "") == q_slug)
        {
            return Some((h, s));
        }

        // 4. Prefix or substring match on session label, or host name match.
        let q_lower = raw_target.to_ascii_lowercase();
        if let Some((_, h, s)) = all
            .iter()
            .find(|(_, _, s)| s.label.to_ascii_lowercase().starts_with(&q_lower))
        {
            return Some((h, s));
        }
        if let Some((_, h, s)) = all
            .iter()
            .find(|(_, _, s)| s.label.to_ascii_lowercase().contains(&q_lower))
        {
            return Some((h, s));
        }
        if let Some((_, h, s)) = all
            .iter()
            .find(|(_, h, _)| voice_host_matches(h, raw_target, local_hostname))
        {
            return Some((h, s));
        }
        return None;
    }

    match mode {
        VoiceTargetMode::NamedOnly => None,
        VoiceTargetMode::BlockedOnly => all
            .into_iter()
            .find(|(_, _, s)| s.status == "blocked")
            .map(|(_, h, s)| (h, s)),
        VoiceTargetMode::BlockedOrError => all
            .into_iter()
            .find(|(_, _, s)| matches!(s.status.as_str(), "blocked" | "error"))
            .map(|(_, h, s)| (h, s)),
        VoiceTargetMode::Interruptible => all
            .into_iter()
            .find(|(_, _, s)| matches!(s.status.as_str(), "blocked" | "error" | "working"))
            .map(|(_, h, s)| (h, s)),
        VoiceTargetMode::AttentionOrAny => all.into_iter().next().map(|(_, h, s)| (h, s)),
    }
}

/// Resolves an optional voice `in <repo>` token into `(cwd, label)` suitable for [`spawn_liquid_session`].
pub fn resolve_voice_spawn_repo_cwd(
    repo: Option<&str>,
    host: Option<&str>,
    local_hostname: &str,
) -> (Option<String>, Option<String>) {
    let Some(raw) = repo.map(str::trim).filter(|s| !s.is_empty()) else {
        return (None, None);
    };
    if raw.starts_with('/') {
        let label = std::path::Path::new(raw)
            .file_name()
            .and_then(|n| n.to_str())
            .map(|s| sanitize_ui_text(s, 64))
            .filter(|s| !s.is_empty());
        return (Some(raw.to_owned()), label);
    }

    let label = Some(sanitize_ui_text(raw, 64)).filter(|s| !s.is_empty());
    let is_local_target = host
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .is_none_or(|h| h.eq_ignore_ascii_case("auto") || is_local_host_label(h, local_hostname));
    let safe_segment =
        !raw.contains('/') && !raw.contains('\\') && !raw.contains("..") && !raw.starts_with('.');
    if is_local_target
        && safe_segment
        && let Ok(home) = std::env::var("HOME")
        && !home.is_empty()
    {
        for candidate in [
            PathBuf::from(&home).join("git").join(raw),
            PathBuf::from(&home)
                .join("git")
                .join("OnixResearch")
                .join(raw),
        ] {
            if candidate.is_dir()
                && let Some(s) = candidate.to_str()
            {
                return (Some(s.to_owned()), label);
            }
        }
    }
    (None, label)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::net::TcpListener;

    #[test]
    fn strip_ansi_and_tail_strips_escapes_normalizes_crlf_and_clamps() {
        let raw = "\x1b]2;Window Title\x07\
                   \x1b[31;1merror:\x1b[0m build failed\r\n\
                   \x1b]8;;https://example.com\x1b\\link\x1b]8;;\x1b\\\r\n\
                   line3\x07\x08\r\n\
                   \r\n\
                      \r\n";
        let lines = strip_ansi_and_tail(raw, 10);
        assert_eq!(lines, vec!["error: build failed", "link", "line3"]);

        // Clamps max_lines to [1, 100] and takes the tail.
        let many: String = (1..=150).map(|i| format!("row-{i}\n")).collect();
        let clamped_high = strip_ansi_and_tail(&many, 500);
        assert_eq!(clamped_high.len(), 100);
        assert_eq!(clamped_high.first().map(String::as_str), Some("row-51"));
        assert_eq!(clamped_high.last().map(String::as_str), Some("row-150"));

        let clamped_low = strip_ansi_and_tail(&many, 0);
        assert_eq!(clamped_low, vec!["row-150"]);
    }

    #[test]
    fn resolve_input_payload_handles_actions_and_validation() {
        assert_eq!(
            resolve_input_payload("approve", None, false).unwrap(),
            "y\r"
        );
        assert_eq!(resolve_input_payload("deny", None, false).unwrap(), "n\r");
        assert_eq!(
            resolve_input_payload("interrupt", None, false).unwrap(),
            "\x03"
        );
        assert_eq!(resolve_input_payload("enter", None, false).unwrap(), "\r");
        assert_eq!(
            resolve_input_payload("text", Some("cargo test"), true).unwrap(),
            "cargo test\r"
        );
        assert_eq!(
            resolve_input_payload("text", Some("hello"), false).unwrap(),
            "hello"
        );

        assert!(resolve_input_payload("text", None, true).is_err());
        assert!(resolve_input_payload("text", Some(""), true).is_err());
        assert!(resolve_input_payload("text", Some("a\0b"), true).is_err());
        let too_long = "x".repeat(4097);
        assert!(resolve_input_payload("text", Some(&too_long), false).is_err());
        assert!(resolve_input_payload("rm-rf", None, false).is_err());
    }

    #[test]
    fn parse_kiln_and_speaches_urls_enforce_loopback_or_tailnet() {
        assert_eq!(parse_kiln_base_url(None).as_deref(), Some(DEFAULT_KILN_URL));
        assert_eq!(
            parse_kiln_base_url(Some("http://127.0.0.1:8095/")).as_deref(),
            Some("http://127.0.0.1:8095")
        );
        assert_eq!(
            parse_kiln_base_url(Some("http://100.110.43.11:8095")).as_deref(),
            Some("http://100.110.43.11:8095")
        );
        assert_eq!(
            parse_kiln_base_url(Some("http://britton-desktop.tail1234.ts.net:8095")).as_deref(),
            Some("http://britton-desktop.tail1234.ts.net:8095")
        );
        assert_eq!(parse_speaches_base_url(None), None);
        assert_eq!(
            parse_speaches_base_url(Some("http://localhost:8000")).as_deref(),
            Some("http://localhost:8000")
        );

        for bad in [
            "https://127.0.0.1:8095",
            "http://example.com:8095",
            "http://192.168.1.5:8095",
            "http://169.254.169.254:80",
            "http://100.63.0.1:8095",
            "http://100.128.0.1:8095",
            "http://user:pass@127.0.0.1:8095",
            "http://127.0.0.1:8095/v1",
            "http://127.0.0.1:8095?a=1",
            "http://127.0.0.1:8095#frag",
            "http://127.0.0.1:0",
            "http://evil.ts.net.attacker.com:8095",
        ] {
            assert_eq!(
                parse_kiln_base_url(Some(bad)),
                None,
                "kiln URL {bad:?} should be rejected"
            );
            assert_eq!(
                parse_speaches_base_url(Some(bad)),
                None,
                "speaches URL {bad:?} should be rejected"
            );
        }
    }

    #[test]
    fn decision_id_and_agent_argv_validation() {
        let valid_id = "0123456789abcdef".repeat(4);
        assert!(validate_decision_id(&valid_id).is_ok());

        for bad in [
            "",
            "abc",
            &"0123456789ABCDEF".repeat(4), // uppercase rejected
            &format!("{}g", "a".repeat(63)),
            &"a".repeat(65),
            &format!("../{}", "a".repeat(61)),
        ] {
            assert!(
                validate_decision_id(bad).is_err(),
                "decision_id {bad:?} should fail"
            );
        }

        assert_eq!(resolve_agent_argv("claude").unwrap(), vec!["claude"]);
        assert_eq!(resolve_agent_argv("CODEX").unwrap(), vec!["codex"]);
        assert_eq!(resolve_agent_argv("omp").unwrap(), vec!["omp"]);
        assert_eq!(resolve_agent_argv("gemini").unwrap(), vec!["gemini"]);
        assert_eq!(resolve_agent_argv("agy").unwrap(), vec!["agy"]);
        assert_eq!(resolve_agent_argv("antigravity").unwrap(), vec!["agy"]);
        assert!(resolve_agent_argv("shell").unwrap().is_empty());
        for bad in [
            "",
            "bash",
            "sh",
            "claude --dangerously-skip-permissions",
            "rm",
        ] {
            assert!(
                resolve_agent_argv(bad).is_err(),
                "agent {bad:?} should be rejected"
            );
        }
    }

    #[test]
    fn endpoint_for_host_validates_labels() {
        let local = endpoint_for_host("local").unwrap();
        assert_eq!(local, RexEndpoint::Unix(local_socket_path()));
        let remote = endpoint_for_host("aspen1").unwrap();
        assert_eq!(
            remote,
            RexEndpoint::Unix(fleet_socket_path("aspen1").unwrap())
        );
        assert!(endpoint_for_host("").is_err());
        assert!(endpoint_for_host("../etc").is_err());
        assert!(endpoint_for_host("-evil").is_err());
    }

    #[test]
    fn build_speaches_multipart_body_formats_and_sanitizes() {
        let body = build_speaches_multipart_body(
            "BOUNDARY123",
            "Systran/faster-whisper-small.en",
            "../../voice note\r\n.webm",
            "audio/webm\r\nX-Injected: 1",
            b"RIFFDATA",
        );
        let text = String::from_utf8(body).unwrap();
        assert!(text.contains("--BOUNDARY123\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\nSystran/faster-whisper-small.en\r\n"));
        assert!(text.contains("filename=\"voice_note__.webm\""));
        assert!(text.contains(
            "Content-Type: audio/webmX-Injected: 1\r\n\r\nRIFFDATA\r\n--BOUNDARY123--\r\n"
        ));
        assert!(!text.contains("\r\nX-Injected:"));
    }

    #[tokio::test]
    async fn kiln_snapshot_and_answer_work_against_mock_http_server() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let valid_id = "deadbeef".repeat(8);
        let expected_answer_path = format!("/v1/decisions/{valid_id}/answer");

        let server = tokio::spawn(async move {
            for _ in 0..3 {
                let (mut sock, _) = listener.accept().await.unwrap();
                let mut req_buf = vec![0u8; 8192];
                let n = sock.read(&mut req_buf).await.unwrap();
                let req = String::from_utf8_lossy(&req_buf[..n]).into_owned();
                let first_line = req.lines().next().unwrap_or("");

                if first_line.starts_with("GET /v1/decisions ") {
                    // Use chunked transfer encoding to exercise chunked decoder.
                    let payload = r#"{"decisions":[{"id":"dec1","prompt":"Approve?"}]}"#;
                    let chunk = format!("{:x}\r\n{}\r\n0\r\n\r\n", payload.len(), payload);
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n{chunk}"
                    );
                    sock.write_all(resp.as_bytes()).await.unwrap();
                } else if first_line.starts_with("GET /v1/claims ") {
                    let payload =
                        r#"[{"id":1,"scope":"onix-core pkgs"},{"id":2,"scope":"aspen1"}]"#;
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{payload}",
                        payload.len()
                    );
                    sock.write_all(resp.as_bytes()).await.unwrap();
                } else if first_line.starts_with(&format!("POST {expected_answer_path} ")) {
                    assert!(req.contains(r#"{"text":"ship it"}"#));
                    let payload = r#"{"ok":true,"status":"answered"}"#;
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{payload}",
                        payload.len()
                    );
                    sock.write_all(resp.as_bytes()).await.unwrap();
                }
                let _ = sock.shutdown().await;
            }
        });

        let base = format!("http://127.0.0.1:{}", addr.port());
        let snap = fetch_kiln_snapshot(Some(&base)).await;
        assert_eq!(snap["reachable"], true);
        assert_eq!(snap["decisions"].as_array().unwrap().len(), 1);
        assert_eq!(snap["claims_count"], 2);
        assert_eq!(snap["claims"].as_array().unwrap().len(), 2);

        let answered = answer_kiln_decision(Some(&base), &valid_id, "ship it")
            .await
            .unwrap();
        assert_eq!(answered["ok"], true);
        assert_eq!(answered["status"], "answered");

        server.await.unwrap();

        // Unreachable / disallowed URL degrades gracefully for snapshot.
        let offline = fetch_kiln_snapshot(Some("http://evil.example.com:8095")).await;
        assert_eq!(offline["reachable"], false);
        assert_eq!(offline["claims_count"], 0);
    }

    #[tokio::test]
    async fn transcribe_audio_via_speaches_works_against_mock_http_server() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();

        let server = tokio::spawn(async move {
            let (mut sock, _) = listener.accept().await.unwrap();
            let mut buf = Vec::new();
            let mut tmp = [0u8; 4096];
            // Read headers + body until closing boundary appears.
            loop {
                let n = sock.read(&mut tmp).await.unwrap();
                if n == 0 {
                    break;
                }
                buf.extend_from_slice(&tmp[..n]);
                if buf.windows(4).any(|w| w == b"--\r\n") && buf.windows(4).any(|w| w == b"OggS") {
                    break;
                }
            }
            let req = String::from_utf8_lossy(&buf);
            assert!(req.starts_with("POST /v1/audio/transcriptions HTTP/1.1\r\n"));
            assert!(req.contains("multipart/form-data; boundary=----rex-niri-stt-"));
            assert!(req.contains("Systran/faster-whisper-small.en"));
            assert!(req.contains("OggS-audio-bytes"));

            let payload = r#"{"text":"  deploy aspen3 now  "}"#;
            let resp = format!(
                "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{payload}",
                payload.len()
            );
            sock.write_all(resp.as_bytes()).await.unwrap();
            let _ = sock.shutdown().await;
        });

        let base = format!("http://127.0.0.1:{}", addr.port());
        let text = transcribe_audio_via_speaches(
            &base,
            DEFAULT_SPEACHES_MODEL,
            "clip.ogg",
            "audio/ogg",
            b"OggS-audio-bytes",
        )
        .await
        .unwrap();
        assert_eq!(text, "deploy aspen3 now");

        server.await.unwrap();
    }

    #[test]
    fn voice_command_parser_covers_all_intents_and_stt_variants() {
        // Approve / Deny
        assert_eq!(
            parse_voice_command("Approve.").unwrap(),
            VoiceCommand::Approve { target: None }
        );
        assert_eq!(
            parse_voice_command("approve redox!").unwrap(),
            VoiceCommand::Approve {
                target: Some("redox".to_owned())
            }
        );
        assert_eq!(
            parse_voice_command("approve on aspen3/kiln").unwrap(),
            VoiceCommand::Approve {
                target: Some("aspen3/kiln".to_owned())
            }
        );
        assert_eq!(
            parse_voice_command("Deny").unwrap(),
            VoiceCommand::Deny { target: None }
        );
        assert_eq!(
            parse_voice_command("deny onix-core.").unwrap(),
            VoiceCommand::Deny {
                target: Some("onix-core".to_owned())
            }
        );

        // Interrupt / Stop / Ctrl C
        assert_eq!(
            parse_voice_command("interrupt").unwrap(),
            VoiceCommand::Interrupt { target: None }
        );
        assert_eq!(
            parse_voice_command("stop redox.").unwrap(),
            VoiceCommand::Interrupt {
                target: Some("redox".to_owned())
            }
        );
        assert_eq!(
            parse_voice_command("ctrl c").unwrap(),
            VoiceCommand::Interrupt { target: None }
        );
        assert_eq!(
            parse_voice_command("Ctrl-C onix-core!").unwrap(),
            VoiceCommand::Interrupt {
                target: Some("onix-core".to_owned())
            }
        );
        assert_eq!(
            parse_voice_command("Control C aspen3").unwrap(),
            VoiceCommand::Interrupt {
                target: Some("aspen3".to_owned())
            }
        );

        // Beam
        assert_eq!(
            parse_voice_command("beam").unwrap(),
            VoiceCommand::Beam { target: None }
        );
        assert_eq!(
            parse_voice_command("Beam to desk.").unwrap(),
            VoiceCommand::Beam { target: None }
        );
        assert_eq!(
            parse_voice_command("beam redox to desktop").unwrap(),
            VoiceCommand::Beam {
                target: Some("redox".to_owned())
            }
        );

        // Disown
        assert_eq!(parse_voice_command("disown").unwrap(), VoiceCommand::Disown);
        assert_eq!(
            parse_voice_command("Disown all!").unwrap(),
            VoiceCommand::Disown
        );
        assert_eq!(
            parse_voice_command("disown desktop.").unwrap(),
            VoiceCommand::Disown
        );

        // Spawn
        assert_eq!(
            parse_voice_command("spawn claude in onix-core on aspen3.").unwrap(),
            VoiceCommand::Spawn {
                agent: "claude".to_owned(),
                repo: Some("onix-core".to_owned()),
                host: Some("aspen3".to_owned()),
            }
        );
        assert_eq!(
            parse_voice_command("Spawn Claude Code on aspen1 in onix core").unwrap(),
            VoiceCommand::Spawn {
                agent: "claude".to_owned(),
                repo: Some("onix-core".to_owned()),
                host: Some("aspen1".to_owned()),
            }
        );
        assert_eq!(
            parse_voice_command("spawn agy").unwrap(),
            VoiceCommand::Spawn {
                agent: "agy".to_owned(),
                repo: None,
                host: None,
            }
        );
        assert!(parse_voice_command("spawn").is_err());
        assert!(parse_voice_command("spawn bash").is_err());

        // Tell / Send
        assert_eq!(
            parse_voice_command("tell redox, run cargo test --offline").unwrap(),
            VoiceCommand::Tell {
                target: "redox".to_owned(),
                message: "run cargo test --offline".to_owned(),
            }
        );
        assert_eq!(
            parse_voice_command("send to kiln check the build logs").unwrap(),
            VoiceCommand::Tell {
                target: "kiln".to_owned(),
                message: "check the build logs".to_owned(),
            }
        );
        assert!(parse_voice_command("tell redox").is_err());
        assert!(parse_voice_command("send").is_err());

        // Fallback plain instruction
        assert_eq!(
            parse_voice_command("run cargo clippy and fix all warnings").unwrap(),
            VoiceCommand::FallbackInput {
                text: "run cargo clippy and fix all warnings".to_owned(),
            }
        );

        // Empty / NUL rejected
        assert!(parse_voice_command("   ").is_err());
        assert!(parse_voice_command("approve\0bad").is_err());
    }

    #[test]
    fn voice_target_selection_prioritizes_attention_and_matches_slugs() {
        let hosts = vec![
            HostProbeResult {
                name: "local".to_owned(),
                host_id: Some("host:bd".to_owned()),
                local: true,
                reachable: true,
                sessions: vec![
                    SessionStatus {
                        id: "session:1".to_owned(),
                        label: "onix-core".to_owned(),
                        status: "working".to_owned(),
                        open_in_niri: false,
                        niri_window_id: None,
                        blocks: Vec::new(),
                        attention_message: None,
                        ports: Vec::new(),
                    },
                    SessionStatus {
                        id: "session:2".to_owned(),
                        label: "kiln".to_owned(),
                        status: "error".to_owned(),
                        open_in_niri: false,
                        niri_window_id: None,
                        blocks: Vec::new(),
                        attention_message: Some("cargo test failed".to_owned()),
                        ports: Vec::new(),
                    },
                ],
                configured_remote_hosts: Vec::new(),
            },
            HostProbeResult {
                name: "aspen3".to_owned(),
                host_id: Some("host:a3".to_owned()),
                local: false,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "session:3".to_owned(),
                    label: "redox".to_owned(),
                    status: "blocked".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: Vec::new(),
                    attention_message: Some("Approve?".to_owned()),
                    ports: Vec::new(),
                }],
                configured_remote_hosts: Vec::new(),
            },
        ];

        // Default priority picks blocked before error before working.
        let (h, s) =
            select_voice_target_session(&hosts, None, VoiceTargetMode::BlockedOrError, "bd")
                .unwrap();
        assert_eq!((h.name.as_str(), s.id.as_str()), ("aspen3", "session:3"));

        let (h, s) =
            select_voice_target_session(&hosts, None, VoiceTargetMode::BlockedOnly, "bd").unwrap();
        assert_eq!((h.name.as_str(), s.id.as_str()), ("aspen3", "session:3"));

        // Slug match handles STT spaces ("onix core" -> "onix-core").
        let (h, s) = select_voice_target_session(
            &hosts,
            Some("onix core"),
            VoiceTargetMode::NamedOnly,
            "bd",
        )
        .unwrap();
        assert_eq!((h.name.as_str(), s.label.as_str()), ("local", "onix-core"));

        // Explicit host/session pair works.
        let (h, s) = select_voice_target_session(
            &hosts,
            Some("local/kiln"),
            VoiceTargetMode::NamedOnly,
            "bd",
        )
        .unwrap();
        assert_eq!((h.name.as_str(), s.label.as_str()), ("local", "kiln"));

        // When no session is blocked, BlockedOnly returns None while BlockedOrError picks error.
        let mut no_blocked = hosts.clone();
        no_blocked[1].sessions[0].status = "idle".to_owned();
        assert!(
            select_voice_target_session(&no_blocked, None, VoiceTargetMode::BlockedOnly, "bd")
                .is_none()
        );
        let (h, s) =
            select_voice_target_session(&no_blocked, None, VoiceTargetMode::BlockedOrError, "bd")
                .unwrap();
        assert_eq!((h.name.as_str(), s.label.as_str()), ("local", "kiln"));

        // Absolute path repo resolves cwd + basename label.
        let (cwd, lbl) = resolve_voice_spawn_repo_cwd(
            Some("/home/brittonr/git/onix-core"),
            Some("aspen3"),
            "britton-desktop",
        );
        assert_eq!(cwd.as_deref(), Some("/home/brittonr/git/onix-core"));
        assert_eq!(lbl.as_deref(), Some("onix-core"));
    }
}
