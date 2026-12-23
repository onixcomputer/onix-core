//! Zero-click local HTTP/1.1 + WebSocket reverse-proxy port mesh (`127.0.0.1:<port>`).
//!
//! Strictly validates every proxy target against live discovered ports in `fleet_cache`
//! so it can never be abused as an open SSRF proxy to arbitrary internal ports.

use std::collections::{BTreeMap, HashMap};
use std::net::IpAddr;
use std::process::Stdio;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant};

use anyhow::{Context, Result, bail, ensure};
use base64::Engine as _;
use serde_json::{Value, json};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::process::{Child, Command};
use tokio::sync::{Mutex, broadcast, watch};
use url::Url;

use crate::cockpit_rpc;
use crate::cockpit_ui;
use crate::continuity::{
    ContinuityStore, DevicePresence, FileDropRecord, MAX_CONTINUITY_CLIPBOARD_BYTES,
    MAX_FILE_DROP_BYTES, MirroredNotification, sanitize_drop_filename,
};
use crate::endpoint::local_hostname;
use crate::status::{HostProbeResult, now_epoch_ms};
use crate::theme_sync::{self, ThemeState, ThemeSyncConfig};
use crate::tunnels::{
    build_ssh_port_forward_args, lookup_ssh_endpoint_for_host, pick_free_local_port,
};
use crate::validate::{sanitize_slug, validate_host_label};
use crate::wm::{WmBackend, copy_to_clipboard, detect_wm_backend};

pub const DEFAULT_PORT_MESH_PORT: u16 = 18080;
pub const PORT_MESH_ENV: &str = "REX_NIRI_PORT_MESH_PORT";
pub const PORT_MESH_BASE_URL_ENV: &str = "REX_NIRI_PORT_MESH_BASE_URL";
pub const MAX_MESH_CLIPBOARD_BYTES: usize = 256 * 1024;
const MAX_HTTP_HEAD_BYTES: usize = 64 * 1024;
const MAX_ACTION_BODY_BYTES: usize = 4 * 1024;
const MAX_CLIPBOARD_JSON_BODY_BYTES: usize = MAX_MESH_CLIPBOARD_BYTES + 16 * 1024;
const MAX_CONTINUITY_JSON_BODY_BYTES: usize = 256 * 1024;
const MAX_CONTINUITY_CLIPBOARD_JSON_BODY_BYTES: usize = MAX_CONTINUITY_CLIPBOARD_BYTES + 16 * 1024;
const MAX_CONTINUITY_DROP_JSON_BODY_BYTES: usize = 23 * 1024 * 1024;
const MAX_UPLOAD_JSON_BODY_BYTES: usize = 14 * 1024 * 1024;
const MAX_HTML_REWRITE_BYTES: usize = 2 * 1024 * 1024;
const HTTP_HEAD_TIMEOUT: Duration = Duration::from_secs(5);
const DROP_BODY_TIMEOUT: Duration = Duration::from_secs(30);
const UPSTREAM_HEAD_TIMEOUT: Duration = Duration::from_secs(60);
const SSE_POLL_INTERVAL: Duration = Duration::from_secs(2);
const SSE_PING_INTERVAL: Duration = Duration::from_secs(15);
const IDLE_TUNNEL_TTL: Duration = Duration::from_secs(600);
const REAP_INTERVAL: Duration = Duration::from_secs(30);

/// Bounded in-memory clipboard buffer (capped at 256 KiB) shared between `rex-niri daemon`
/// (`clipboard_written` events) and Port Mesh (`GET`/`POST /api/clipboard`).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct SharedClipboardState {
    pub text: String,
    pub updated_ms: u64,
}

impl SharedClipboardState {
    /// Stores UTF-8 `text`, truncating cleanly at a UTF-8 boundary if it exceeds 256 KiB.
    pub fn set(&mut self, mut text: String, now_ms: u64) {
        if text.len() > MAX_MESH_CLIPBOARD_BYTES {
            let mut cut = MAX_MESH_CLIPBOARD_BYTES;
            while cut > 0 && !text.is_char_boundary(cut) {
                cut -= 1;
            }
            text.truncate(cut);
        }
        self.text = text;
        self.updated_ms = now_ms;
    }
}

/// Parses `REX_NIRI_PORT_MESH_PORT` (`None`/empty -> `Some(18080)`, `"0"` -> `None`, invalid -> `None`).
pub fn parse_port_mesh_port(raw: Option<&str>) -> Option<u16> {
    match raw.map(str::trim).filter(|s| !s.is_empty()) {
        None => Some(DEFAULT_PORT_MESH_PORT),
        Some("0") => None,
        Some(val) => match val.parse::<u16>() {
            Ok(0) | Err(_) => None,
            Ok(port) => Some(port),
        },
    }
}

/// Returns the configured Port Mesh bind port, or `None` when disabled (`0`).
pub fn configured_port_mesh_port() -> Option<u16> {
    parse_port_mesh_port(std::env::var(PORT_MESH_ENV).ok().as_deref())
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

/// Returns true if `host` is a valid Tailscale MagicDNS hostname (`*.ts.net`, at least one label).
pub fn is_valid_ts_net_host(host: &str) -> bool {
    let lower = host.trim().to_ascii_lowercase();
    let Some(prefix) = lower.strip_suffix(".ts.net") else {
        return false;
    };
    !prefix.is_empty() && prefix.split('.').all(is_valid_dns_label)
}

/// Returns true if `host` is a valid `<sublabels>.localhost` name.
fn is_valid_localhost_sub_host(host: &str) -> bool {
    let lower = host.trim().to_ascii_lowercase();
    let Some(prefix) = lower.strip_suffix(".localhost") else {
        return false;
    };
    !prefix.is_empty() && prefix.split('.').all(is_valid_dns_label)
}

/// Validates `REX_NIRI_PORT_MESH_BASE_URL` strictly to `https://*.ts.net:<port>` or `http://127.0.0.1:<port>`.
pub fn parse_port_mesh_base_url(raw: Option<&str>) -> Option<String> {
    let trimmed = raw.map(str::trim).filter(|s| !s.is_empty())?;
    if trimmed.chars().any(|c| c.is_control() || c.is_whitespace()) {
        return None;
    }
    let parsed = Url::parse(trimmed).ok()?;
    if !parsed.username().is_empty()
        || parsed.password().is_some()
        || parsed.query().is_some()
        || parsed.fragment().is_some()
    {
        return None;
    }
    if !parsed.path().is_empty() && parsed.path() != "/" {
        return None;
    }

    let scheme = parsed.scheme();
    let host = parsed.host_str()?.to_ascii_lowercase();

    // Extract explicit `:<port>` from the raw authority so `:0` and omitted ports are rejected,
    // while `:443` / `:80` (normalized to `None` by `url::Url::port()`) remain explicit.
    let after_scheme = trimmed.split_once("://")?.1;
    let authority = after_scheme.split('/').next()?;
    let (_, port_str) = authority.rsplit_once(':')?;
    if port_str.is_empty() || !port_str.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let port = port_str.parse::<u16>().ok().filter(|&p| p > 0)?;

    match scheme {
        "https" if is_valid_ts_net_host(&host) => Some(format!("https://{host}:{port}")),
        "http" if host == "127.0.0.1" => Some(format!("http://127.0.0.1:{port}")),
        _ => None,
    }
}

/// Returns the validated `REX_NIRI_PORT_MESH_BASE_URL`, if configured.
pub fn configured_port_mesh_base_url() -> Option<String> {
    parse_port_mesh_base_url(std::env::var(PORT_MESH_BASE_URL_ENV).ok().as_deref())
}

/// Returns `http://127.0.0.1:<mesh_port>`.
pub fn local_mesh_dashboard_url(mesh_port: u16) -> String {
    format!("http://127.0.0.1:{mesh_port}")
}

/// Formats `http://<port>.<host-slug>.localhost:<mesh_port>`.
pub fn format_mesh_url(host: &str, port: u16, mesh_port: u16) -> String {
    let host_slug = sanitize_slug(host, "local");
    format!("http://{port}.{host_slug}.localhost:{mesh_port}")
}

/// Formats `/p/<host-slug>/<port>/` for tailnet / path-routed Port Mesh access.
pub fn format_path_mesh_path(host: &str, port: u16) -> String {
    let host_slug = sanitize_slug(host, "local");
    format!("/p/{host_slug}/{port}/")
}

/// Formats `<base_url>/p/<host-slug>/<port>/` from a validated Port Mesh base URL.
pub fn format_tailnet_mesh_url(base_url: &str, host: &str, port: u16) -> String {
    let trimmed = base_url.trim_end_matches('/');
    format!("{trimmed}{}", format_path_mesh_path(host, port))
}

/// Formats `http://<session-slug>.<host-slug>.localhost:<mesh_port>`.
pub fn format_session_mesh_url(host: &str, session_label: &str, mesh_port: u16) -> String {
    let host_slug = sanitize_slug(host, "local");
    let session_slug = sanitize_slug(session_label, "default");
    format!("http://{session_slug}.{host_slug}.localhost:{mesh_port}")
}

/// Validated upstream proxy target present in `fleet_cache`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MeshTarget {
    pub host_name: String,
    pub local: bool,
    pub port: u16,
    pub addr: String,
    pub session_label: String,
}

/// Resolved HTTP route for an incoming Port Mesh request.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MeshRoute {
    Dashboard,
    DashboardApi,
    StatusApi,
    ThemeApi,
    EventsApi,
    PeekApi,
    KilnApi,
    ClipboardGet,
    ClipboardPost,
    ContinuityStateGet,
    ContinuityPresencePost,
    ContinuityClipboardGet,
    ContinuityClipboardPost,
    ContinuityNotificationsPost,
    ContinuityNotifReplyPost,
    ContinuityNotifReplyAckPost,
    ContinuityDropPost,
    ContinuityDropFileGet(Option<String>),
    ContinuityDropAckPost,
    Manifest,
    Icon,
    ServiceWorker,
    ActionBeam,
    ActionDisownAll,
    ActionDeskSave,
    ActionDeskRestore,
    ActionInput,
    ActionUpload,
    ActionKilnAnswer,
    ActionSpawn,
    ActionTeleport,
    ActionTranscribe,
    ActionTheme,
    ActionVoiceDispatch,
    Proxy(MeshTarget),
    PathProxy {
        target: MeshTarget,
        prefix: String,
        upstream_target: String,
    },
    Redirect(String),
    NotFound,
}

/// Strictly validates an incoming HTTP `Host` header against the anti-DNS-rebinding allowlist:
/// `127.0.0.1`, `[::1]`, `localhost`, `*.localhost` (for local Port Mesh proxy routes), or `*.ts.net`,
/// each with an optional valid non-zero port. Returns the normalized lowercase hostname without port.
pub fn validate_mesh_host_header(host_header: Option<&str>) -> Option<String> {
    let raw = host_header?.trim();
    if raw.is_empty() || raw.chars().any(|c| c.is_whitespace() || c.is_control()) {
        return None;
    }

    let host_part = if let Some(rest) = raw.strip_prefix('[') {
        let close = rest.find(']')?;
        let inner = &rest[..close];
        if inner != "::1" {
            return None;
        }
        let after = &rest[close + 1..];
        if !after.is_empty() {
            let port_str = after.strip_prefix(':')?;
            if port_str.is_empty() || !port_str.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            let port = port_str.parse::<u16>().ok()?;
            if port == 0 {
                return None;
            }
        }
        return Some("::1".to_owned());
    } else if let Some((host, port_str)) = raw.split_once(':') {
        if port_str.is_empty() || !port_str.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        let port = port_str.parse::<u16>().ok()?;
        if port == 0 {
            return None;
        }
        host
    } else {
        raw
    };

    let lower = host_part.to_ascii_lowercase();
    if matches!(lower.as_str(), "127.0.0.1" | "localhost")
        || is_valid_ts_net_host(&lower)
        || is_valid_localhost_sub_host(&lower)
    {
        Some(lower)
    } else {
        None
    }
}

fn find_header_end(buf: &[u8]) -> Option<usize> {
    if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
        return Some(pos + 4);
    }
    if let Some(pos) = buf.windows(2).position(|w| w == b"\n\n") {
        return Some(pos + 2);
    }
    None
}

/// Parsed initial HTTP/1.x request head.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParsedHttpHead {
    pub method: String,
    pub target: String,
    pub host: Option<String>,
    pub origin: Option<String>,
    pub referer: Option<String>,
    pub rex_cockpit: Option<String>,
    pub rex_client: Option<String>,
    pub content_type: Option<String>,
    pub content_length: Option<usize>,
}

/// Parses HTTP method, request target, and key headers from raw request head bytes.
pub fn parse_http_head(head_bytes: &[u8]) -> Result<ParsedHttpHead> {
    let text = std::str::from_utf8(head_bytes).context("HTTP request head is not valid UTF-8")?;
    let mut lines = text.lines();
    let req_line = lines.next().context("empty HTTP request")?;
    let mut parts = req_line.split_whitespace();
    let method = parts.next().context("missing HTTP method")?.to_owned();
    let target = parts.next().context("missing HTTP target")?.to_owned();
    let version = parts.next().context("missing HTTP version")?;
    ensure!(
        version.starts_with("HTTP/1.") && parts.next().is_none(),
        "malformed HTTP request line"
    );

    let mut host = None;
    let mut origin = None;
    let mut referer = None;
    let mut rex_cockpit = None;
    let mut rex_client = None;
    let mut content_type = None;
    let mut content_length = None;
    for line in lines {
        if line.is_empty() {
            break;
        }
        if let Some((name, val)) = line.split_once(':') {
            let name = name.trim();
            let val = val.trim();
            if name.eq_ignore_ascii_case("host") {
                ensure!(host.is_none(), "duplicate Host header");
                host = Some(val.to_owned());
            } else if name.eq_ignore_ascii_case("origin") {
                ensure!(origin.is_none(), "duplicate Origin header");
                origin = Some(val.to_owned());
            } else if name.eq_ignore_ascii_case("referer") {
                ensure!(referer.is_none(), "duplicate Referer header");
                referer = Some(val.to_owned());
            } else if name.eq_ignore_ascii_case("x-rex-cockpit") {
                ensure!(rex_cockpit.is_none(), "duplicate X-Rex-Cockpit header");
                rex_cockpit = Some(val.to_owned());
            } else if name.eq_ignore_ascii_case("x-rex-client") {
                ensure!(rex_client.is_none(), "duplicate X-Rex-Client header");
                rex_client = Some(val.to_owned());
            } else if name.eq_ignore_ascii_case("content-type") {
                content_type = Some(val.to_owned());
            } else if name.eq_ignore_ascii_case("content-length") {
                ensure!(content_length.is_none(), "duplicate Content-Length header");
                ensure!(
                    !val.is_empty() && val.bytes().all(|b| b.is_ascii_digit()),
                    "malformed Content-Length header"
                );
                let parsed_len = val
                    .parse::<usize>()
                    .context("invalid Content-Length header")?;
                content_length = Some(parsed_len);
            }
        }
    }

    Ok(ParsedHttpHead {
        method,
        target,
        host,
        origin,
        referer,
        rex_cockpit,
        rex_client,
        content_type,
        content_length,
    })
}

fn parse_host_and_port(raw_host: &str) -> Option<(String, Option<u16>)> {
    let raw = raw_host.trim();
    if raw.is_empty() || raw.chars().any(|c| c.is_whitespace() || c.is_control()) {
        return None;
    }
    if let Some(rest) = raw.strip_prefix('[') {
        let close = rest.find(']')?;
        let inner = &rest[..close];
        if inner != "::1" {
            return None;
        }
        let after = &rest[close + 1..];
        let port = if after.is_empty() {
            None
        } else {
            let port_str = after.strip_prefix(':')?;
            if port_str.is_empty() || !port_str.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            let p = port_str.parse::<u16>().ok()?;
            if p == 0 {
                return None;
            }
            Some(p)
        };
        return Some(("::1".to_owned(), port));
    }
    if let Some((host, port_str)) = raw.split_once(':') {
        if port_str.is_empty() || !port_str.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        let p = port_str.parse::<u16>().ok()?;
        if p == 0 {
            return None;
        }
        return Some((host.to_ascii_lowercase(), Some(p)));
    }
    Some((raw.to_ascii_lowercase(), None))
}

/// Strictly validates CSRF headers on mobile/cockpit `POST /api/action/*`, `POST /api/clipboard`,
/// and `POST /api/continuity/*` requests:
/// - `Host` must be on the cockpit allowlist (`127.0.0.1`, `localhost`, `::1`, or `*.ts.net`)
/// - Either:
///   - Browser cockpit: `X-Rex-Cockpit: 1` (or `X-Rex-Client: rex-bridge`) AND an `Origin` header
///     whose host+port strictly matches `Host`, OR
///   - Native Android companion (`rex-bridge`, which may omit `Origin`/`Referer`):
///     `X-Rex-Client: rex-bridge` with BOTH `Origin` and `Referer` absent.
/// - Any request carrying an untrusted or mismatched `Origin` is always rejected.
pub fn validate_action_post(parsed_headers: &ParsedHttpHead) -> bool {
    let Some(raw_host) = parsed_headers.host.as_deref() else {
        return false;
    };
    let Some(validated_host) = validate_mesh_host_header(Some(raw_host)) else {
        return false;
    };
    if !(matches!(validated_host.as_str(), "127.0.0.1" | "localhost" | "::1")
        || is_valid_ts_net_host(&validated_host))
    {
        return false;
    }
    let has_cockpit_hdr = parsed_headers.rex_cockpit.as_deref() == Some("1");
    let has_bridge_hdr = parsed_headers
        .rex_client
        .as_deref()
        .is_some_and(|v| v.trim().eq_ignore_ascii_case("rex-bridge"));
    if !has_cockpit_hdr && !has_bridge_hdr {
        return false;
    }
    let Some(origin_raw) = parsed_headers.origin.as_deref() else {
        // Native Android `HttpURLConnection` may omit `Origin` and `Referer` while setting
        // `X-Rex-Client: rex-bridge`. Browsers cannot forge custom headers cross-origin without
        // sending `Origin` (and triggering a CORS preflight we never grant).
        return has_bridge_hdr && parsed_headers.referer.is_none();
    };
    let origin_trimmed = origin_raw.trim();
    if origin_trimmed.is_empty()
        || origin_trimmed
            .chars()
            .any(|c| c.is_whitespace() || c.is_control())
    {
        return false;
    }
    let Ok(parsed_origin) = Url::parse(origin_trimmed) else {
        return false;
    };
    if !matches!(parsed_origin.scheme(), "http" | "https")
        || !parsed_origin.username().is_empty()
        || parsed_origin.password().is_some()
        || parsed_origin.query().is_some()
        || parsed_origin.fragment().is_some()
        || (!parsed_origin.path().is_empty() && parsed_origin.path() != "/")
    {
        return false;
    }
    let Some(origin_host_raw) = parsed_origin.host_str() else {
        return false;
    };
    let origin_host = origin_host_raw
        .strip_prefix('[')
        .and_then(|s| s.strip_suffix(']'))
        .unwrap_or(origin_host_raw)
        .to_ascii_lowercase();
    let Some(origin_effective_port) = parsed_origin.port_or_known_default() else {
        return false;
    };
    let Some((host_name, host_port)) = parse_host_and_port(raw_host) else {
        return false;
    };
    let host_effective_port = match host_port {
        Some(p) => p,
        None => match parsed_origin.scheme() {
            "https" => 443,
            "http" => 80,
            _ => return false,
        },
    };
    origin_host == host_name && origin_effective_port == host_effective_port
}

fn host_matches_slug(host: &HostProbeResult, slug: &str, local_hostname: &str) -> bool {
    if sanitize_slug(&host.name, "local") == slug {
        return true;
    }
    if host.local && !local_hostname.is_empty() && sanitize_slug(local_hostname, "local") == slug {
        return true;
    }
    false
}

fn host_matches_path_label(host: &HostProbeResult, label: &str, local_hostname: &str) -> bool {
    if host.name.eq_ignore_ascii_case(label) {
        return true;
    }
    if host.local && !local_hostname.is_empty() && local_hostname.eq_ignore_ascii_case(label) {
        return true;
    }
    let lower = label.to_ascii_lowercase();
    host_matches_slug(host, &lower, local_hostname)
}

fn find_host_port_target(host: &HostProbeResult, port_num: u16) -> Option<MeshTarget> {
    for sess in &host.sessions {
        if let Some(port_info) = sess.ports.iter().find(|p| p.port == port_num) {
            return Some(MeshTarget {
                host_name: host.name.clone(),
                local: host.local,
                port: port_info.port,
                addr: port_info.addr.clone(),
                session_label: sess.label.clone(),
            });
        }
    }
    None
}

fn is_allowed_proxy_method(method: &str) -> bool {
    matches!(
        method,
        "GET" | "HEAD" | "POST" | "PUT" | "PATCH" | "DELETE" | "OPTIONS"
    )
}

fn resolve_path_proxy_route(
    method: &str,
    path_only: &str,
    query_suffix: Option<&str>,
    hosts: &[HostProbeResult],
    local_hostname: &str,
    mesh_port: Option<u16>,
) -> MeshRoute {
    if !is_allowed_proxy_method(method) {
        return MeshRoute::NotFound;
    }
    let Some(after_p) = path_only.strip_prefix("/p/") else {
        return MeshRoute::NotFound;
    };
    let Some((host_seg, after_host)) = after_p.split_once('/') else {
        return MeshRoute::NotFound;
    };
    if validate_host_label(host_seg).is_err() {
        return MeshRoute::NotFound;
    }
    let (port_str, has_slash, rest_after_slash) = match after_host.split_once('/') {
        Some((p, rest)) => (p, true, rest),
        None => (after_host, false, ""),
    };
    if port_str.is_empty()
        || port_str.starts_with('0')
        || !port_str.bytes().all(|b| b.is_ascii_digit())
    {
        return MeshRoute::NotFound;
    }
    let Ok(port_num) = port_str.parse::<u16>() else {
        return MeshRoute::NotFound;
    };
    if port_num == 0 {
        return MeshRoute::NotFound;
    }

    let Some(host) = hosts
        .iter()
        .find(|h| h.reachable && host_matches_path_label(h, host_seg, local_hostname))
    else {
        return MeshRoute::NotFound;
    };
    let self_mesh_port = mesh_port.unwrap_or(DEFAULT_PORT_MESH_PORT);
    if host.local && port_num == self_mesh_port {
        return MeshRoute::NotFound;
    }
    let Some(target) = find_host_port_target(host, port_num) else {
        return MeshRoute::NotFound;
    };

    let prefix = format!("/p/{host_seg}/{port_num}");
    if !has_slash {
        let location = match query_suffix {
            Some(q) => format!("{prefix}/?{q}"),
            None => format!("{prefix}/"),
        };
        return MeshRoute::Redirect(location);
    }

    let rest_path = format!("/{rest_after_slash}");
    let upstream_target = match query_suffix {
        Some(q) => format!("{rest_path}?{q}"),
        None => rest_path,
    };
    MeshRoute::PathProxy {
        target,
        prefix,
        upstream_target,
    }
}

/// Resolves an incoming HTTP request strictly against live discovered ports in `hosts`.
pub fn resolve_mesh_route(
    host_header: Option<&str>,
    method: &str,
    target: &str,
    hosts: &[HostProbeResult],
    local_hostname: &str,
) -> MeshRoute {
    resolve_mesh_route_with_mesh_port(host_header, method, target, hosts, local_hostname, None)
}

pub fn resolve_mesh_route_with_mesh_port(
    host_header: Option<&str>,
    method: &str,
    target: &str,
    hosts: &[HostProbeResult],
    local_hostname: &str,
    mesh_port: Option<u16>,
) -> MeshRoute {
    let Some(host_no_port) = validate_mesh_host_header(host_header) else {
        return MeshRoute::NotFound;
    };
    let (path_only, query_suffix) = match target.split_once('?') {
        Some((p, q)) => (p, Some(q)),
        None => (target, None),
    };

    if matches!(host_no_port.as_str(), "127.0.0.1" | "localhost" | "::1")
        || is_valid_ts_net_host(&host_no_port)
    {
        if matches!(method, "GET" | "HEAD") {
            if let Some(drop_id) = path_only.strip_prefix("/api/continuity/drops/")
                && !drop_id.is_empty()
                && !drop_id.contains('/')
            {
                return MeshRoute::ContinuityDropFileGet(Some(drop_id.to_owned()));
            }
            match path_only {
                "/" => return MeshRoute::Dashboard,
                "/api/ports" => return MeshRoute::DashboardApi,
                "/api/status" => return MeshRoute::StatusApi,
                "/api/theme" => return MeshRoute::ThemeApi,
                "/api/events" => return MeshRoute::EventsApi,
                "/api/peek" => return MeshRoute::PeekApi,
                "/api/kiln" => return MeshRoute::KilnApi,
                "/api/clipboard" => return MeshRoute::ClipboardGet,
                "/api/continuity/state" => return MeshRoute::ContinuityStateGet,
                "/api/continuity/clipboard" => return MeshRoute::ContinuityClipboardGet,
                "/api/continuity/drop/file" => return MeshRoute::ContinuityDropFileGet(None),
                "/manifest.webmanifest" => return MeshRoute::Manifest,
                "/icon.svg" => return MeshRoute::Icon,
                "/sw.js" => return MeshRoute::ServiceWorker,
                _ => {}
            }
        }
        if method == "POST" {
            match path_only {
                "/api/clipboard" => return MeshRoute::ClipboardPost,
                "/api/continuity/presence" => return MeshRoute::ContinuityPresencePost,
                "/api/continuity/clipboard" => return MeshRoute::ContinuityClipboardPost,
                "/api/continuity/notifications" => return MeshRoute::ContinuityNotificationsPost,
                "/api/continuity/notif-reply" => return MeshRoute::ContinuityNotifReplyPost,
                "/api/continuity/notif-reply-ack" => return MeshRoute::ContinuityNotifReplyAckPost,
                "/api/continuity/drop" => return MeshRoute::ContinuityDropPost,
                "/api/continuity/drop-ack" => return MeshRoute::ContinuityDropAckPost,
                "/api/action/beam" => return MeshRoute::ActionBeam,
                "/api/action/disown-all" => return MeshRoute::ActionDisownAll,
                "/api/action/desk-save" => return MeshRoute::ActionDeskSave,
                "/api/action/desk-restore" => return MeshRoute::ActionDeskRestore,
                "/api/action/input" => return MeshRoute::ActionInput,
                "/api/action/upload" => return MeshRoute::ActionUpload,
                "/api/action/kiln-answer" => return MeshRoute::ActionKilnAnswer,
                "/api/action/spawn" => return MeshRoute::ActionSpawn,
                "/api/action/teleport" => return MeshRoute::ActionTeleport,
                "/api/action/transcribe" => return MeshRoute::ActionTranscribe,
                "/api/action/theme" => return MeshRoute::ActionTheme,
                "/api/action/voice-dispatch" => return MeshRoute::ActionVoiceDispatch,
                _ => {}
            }
        }
        return resolve_path_proxy_route(
            method,
            path_only,
            query_suffix,
            hosts,
            local_hostname,
            mesh_port,
        );
    }

    let Some(prefix) = host_no_port.strip_suffix(".localhost") else {
        return MeshRoute::NotFound;
    };
    let mut labels = prefix.split('.');
    let (Some(first), Some(host_slug), None) = (labels.next(), labels.next(), labels.next()) else {
        return MeshRoute::NotFound;
    };
    if first.is_empty() || host_slug.is_empty() {
        return MeshRoute::NotFound;
    }

    let Some(host) = hosts
        .iter()
        .find(|h| h.reachable && host_matches_slug(h, host_slug, local_hostname))
    else {
        return MeshRoute::NotFound;
    };

    let self_mesh_port = mesh_port.unwrap_or(DEFAULT_PORT_MESH_PORT);
    if let Ok(port_num) = first.parse::<u16>() {
        if port_num == 0 || (host.local && port_num == self_mesh_port) {
            return MeshRoute::NotFound;
        }
        return find_host_port_target(host, port_num).map_or(MeshRoute::NotFound, MeshRoute::Proxy);
    }

    for sess in &host.sessions {
        let label_slug = sanitize_slug(&sess.label, "default");
        let id_slug = sanitize_slug(&sess.id, "default");
        if (label_slug == first || id_slug == first)
            && let Some(port_info) = sess
                .ports
                .iter()
                .find(|p| !(host.local && p.port == self_mesh_port))
        {
            return MeshRoute::Proxy(MeshTarget {
                host_name: host.name.clone(),
                local: host.local,
                port: port_info.port,
                addr: port_info.addr.clone(),
                session_label: sess.label.clone(),
            });
        }
    }

    MeshRoute::NotFound
}

/// Builds JSON payload for `GET /api/ports`.
pub fn render_ports_json(hosts: &[HostProbeResult], mesh_port: u16) -> Value {
    render_ports_json_with_base_url(hosts, mesh_port, configured_port_mesh_base_url().as_deref())
}

/// Builds JSON payload for `GET /api/ports` with an explicit optional `base_url`.
pub fn render_ports_json_with_base_url(
    hosts: &[HostProbeResult],
    mesh_port: u16,
    base_url: Option<&str>,
) -> Value {
    let validated_base = parse_port_mesh_base_url(base_url);
    let tailnet_url = validated_base
        .as_ref()
        .filter(|u| u.starts_with("https://"))
        .cloned();
    let local_url = local_mesh_dashboard_url(mesh_port);

    let mut rows = Vec::new();
    for host in hosts {
        if !host.reachable {
            continue;
        }
        for sess in &host.sessions {
            for p in &sess.ports {
                let mesh_url = format_mesh_url(&host.name, p.port, mesh_port);
                let path_url = format_path_mesh_path(&host.name, p.port);
                let mut row = json!({
                    "host": host.name,
                    "local": host.local,
                    "session_id": sess.id,
                    "session_label": sess.label,
                    "port": p.port,
                    "addr": p.addr,
                    "process": p.process,
                    "mesh_url": mesh_url,
                    "local_url": format!("{mesh_url}/"),
                    "path_url": path_url,
                    "session_mesh_url": format_session_mesh_url(&host.name, &sess.label, mesh_port),
                });
                if let Some(ts_base) = tailnet_url.as_deref() {
                    row["tailnet_url"] =
                        json!(format_tailnet_mesh_url(ts_base, &host.name, p.port));
                }
                rows.push(row);
            }
        }
    }
    let mut payload = json!({
        "mesh_port": mesh_port,
        "local_url": local_url,
        "ports": rows,
    });
    if let Some(base) = validated_base {
        payload["base_url"] = json!(base);
    }
    if let Some(ts) = tailnet_url {
        payload["tailnet_url"] = json!(ts);
    }
    payload
}

const COCKPIT_ICON_SVG: &str = r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">
  <rect width="64" height="64" rx="14" fill="#0d1117"/>
  <rect x="6" y="6" width="52" height="52" rx="10" fill="#161b22" stroke="#30363d" stroke-width="2"/>
  <path d="M18 24l10 8-10 8" fill="none" stroke="#58a6ff" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/>
  <line x1="32" y1="40" x2="46" y2="40" stroke="#3fb950" stroke-width="4" stroke-linecap="round"/>
</svg>
"##;

const COCKPIT_SERVICE_WORKER_JS: &str = r##"// Rex Cockpit minimal Service Worker (no fetch caching of /api/* or /p/*).
self.addEventListener('install', function() {
  self.skipWaiting();
});
self.addEventListener('activate', function(event) {
  event.waitUntil(self.clients.claim());
});
self.addEventListener('notificationclick', function(event) {
  event.notification.close();
  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(function(list) {
      for (var i = 0; i < list.length; i++) {
        var client = list[i];
        if ('focus' in client) {
          return client.focus();
        }
      }
      if (self.clients.openWindow) {
        return self.clients.openWindow('/');
      }
      return undefined;
    })
  );
});
"##;

fn session_status_rank(status: &str) -> u8 {
    match status {
        "blocked" => 0,
        "error" => 1,
        "working" => 2,
        "done" => 3,
        _ => 4,
    }
}

/// Builds PWA Web App Manifest JSON for `GET /manifest.webmanifest`.
pub fn render_manifest_json(local_hostname: &str) -> Value {
    json!({
        "name": format!("Rex Cockpit ({local_hostname})"),
        "short_name": "Rex Cockpit",
        "start_url": "/",
        "display": "standalone",
        "background_color": "#0d1117",
        "theme_color": "#0d1117",
        "icons": [
            {
                "src": "/icon.svg",
                "sizes": "any",
                "type": "image/svg+xml",
                "purpose": "any maskable"
            }
        ]
    })
}

/// Builds JSON payload for `GET /api/status` combining hosts, attention-sorted sessions, and live ports.
pub fn render_status_json(hosts: &[HostProbeResult], mesh_port: u16) -> Value {
    render_status_json_with_base_url(hosts, mesh_port, configured_port_mesh_base_url().as_deref())
}

/// Builds JSON payload for `GET /api/status` with an explicit optional `base_url`.
pub fn render_status_json_with_base_url(
    hosts: &[HostProbeResult],
    mesh_port: u16,
    base_url: Option<&str>,
) -> Value {
    render_status_json_with_theme(hosts, mesh_port, base_url, &theme_sync::load_theme_state())
}

fn render_status_json_with_theme(
    hosts: &[HostProbeResult],
    mesh_port: u16,
    base_url: Option<&str>,
    theme: &ThemeState,
) -> Value {
    let mut payload = render_ports_json_with_base_url(hosts, mesh_port, base_url);
    let mut host_rows = Vec::new();
    let mut session_rows: Vec<(u8, String, String, Value)> = Vec::new();
    let mut attention_count = 0usize;

    for host in hosts {
        let host_attention = host
            .sessions
            .iter()
            .filter(|s| matches!(s.status.as_str(), "blocked" | "error"))
            .count();
        attention_count += host_attention;
        let host_id = host.host_id.as_deref().filter(|s| !s.trim().is_empty());
        let mut host_row = json!({
            "name": host.name,
            "local": host.local,
            "reachable": host.reachable,
            "session_count": host.sessions.len(),
            "attention_count": host_attention,
        });
        if let Some(hid) = host_id {
            host_row["host_id"] = json!(hid);
        }
        host_rows.push(host_row);
        if !host.reachable {
            continue;
        }
        for sess in &host.sessions {
            let rank = session_status_rank(&sess.status);
            let port_nums: Vec<u16> = sess.ports.iter().map(|p| p.port).collect();
            let first_block_id = sess
                .blocks
                .first()
                .map(|b| b.id.as_str())
                .filter(|s| !s.is_empty());
            let mut row = json!({
                "host": host.name,
                "local": host.local,
                "id": sess.id,
                "label": sess.label,
                "status": sess.status,
                "open_in_niri": sess.open_in_niri,
                "block_count": sess.blocks.len(),
                "ports": port_nums,
            });
            if let Some(hid) = host_id {
                row["host_id"] = json!(hid);
            }
            if let Some(bid) = first_block_id {
                row["block_id"] = json!(bid);
            }
            if let Some(msg) = sess.attention_message.as_deref().filter(|m| !m.is_empty()) {
                row["attention_message"] = json!(msg);
            }
            session_rows.push((rank, host.name.clone(), sess.label.clone(), row));
        }
    }

    session_rows.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.cmp(&b.1)).then(a.2.cmp(&b.2)));
    let sessions: Vec<Value> = session_rows.into_iter().map(|(_, _, _, v)| v).collect();

    payload["attention_count"] = json!(attention_count);
    payload["hosts"] = json!(host_rows);
    payload["sessions"] = json!(sessions);
    payload["theme"] =
        serde_json::to_value(theme).unwrap_or_else(|_| json!(ThemeState::default()));
    payload
}

/// Builds dark-mode HTML dashboard for `GET /`.
pub fn render_dashboard_html(
    hosts: &[HostProbeResult],
    mesh_port: u16,
    local_hostname: &str,
) -> String {
    render_dashboard_html_with_base_url(
        hosts,
        mesh_port,
        local_hostname,
        configured_port_mesh_base_url().as_deref(),
    )
}

/// Builds dark-mode HTML dashboard for `GET /` with an explicit optional `base_url`.
pub fn render_dashboard_html_with_base_url(
    hosts: &[HostProbeResult],
    mesh_port: u16,
    local_hostname: &str,
    base_url: Option<&str>,
) -> String {
    render_dashboard_html_for_request(hosts, mesh_port, local_hostname, base_url, None)
}

/// Builds dark-mode HTML dashboard for `GET /` adapting primary links to `request_host` (`*.ts.net`) or `base_url`.
pub fn render_dashboard_html_for_request(
    hosts: &[HostProbeResult],
    mesh_port: u16,
    local_hostname: &str,
    base_url: Option<&str>,
    request_host: Option<&str>,
) -> String {
    cockpit_ui::render_cockpit_html(
        hosts,
        mesh_port,
        local_hostname,
        base_url,
        request_host,
        None,
        configured_speaches_url().is_some(),
    )
}

fn configured_kiln_url() -> Option<String> {
    cockpit_rpc::parse_kiln_base_url(std::env::var(cockpit_rpc::KILN_URL_ENV).ok().as_deref())
}

fn configured_speaches_url() -> Option<String> {
    cockpit_rpc::parse_speaches_base_url(
        std::env::var(cockpit_rpc::SPEACHES_URL_ENV).ok().as_deref(),
    )
}

fn configured_speaches_model() -> String {
    std::env::var(cockpit_rpc::SPEACHES_MODEL_ENV)
        .ok()
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| cockpit_rpc::DEFAULT_SPEACHES_MODEL.to_owned())
}

fn parse_query_params(target: &str) -> HashMap<String, String> {
    let mut out = HashMap::new();
    let Some((_, query)) = target.split_once('?') else {
        return out;
    };
    for pair in query.split('&') {
        if pair.is_empty() {
            continue;
        }
        let (k, v) = pair.split_once('=').unwrap_or((pair, ""));
        let key = percent_encoding::percent_decode_str(&k.replace('+', " "))
            .decode_utf8_lossy()
            .into_owned();
        let val = percent_encoding::percent_decode_str(&v.replace('+', " "))
            .decode_utf8_lossy()
            .into_owned();
        out.insert(key, val);
    }
    out
}

struct CachedPortTunnel {
    local_port: u16,
    remote_addr: String,
    child: Child,
    last_used: Instant,
    active_conns: Arc<AtomicUsize>,
}

struct ActiveTunnelGuard {
    active_conns: Arc<AtomicUsize>,
}

impl Drop for ActiveTunnelGuard {
    fn drop(&mut self) {
        self.active_conns.fetch_sub(1, Ordering::AcqRel);
    }
}

#[derive(Default)]
struct TunnelPool {
    tunnels: HashMap<(String, u16), CachedPortTunnel>,
}

impl TunnelPool {
    fn try_reuse(
        &mut self,
        host_name: &str,
        remote_port: u16,
        remote_addr: &str,
    ) -> Option<(u16, ActiveTunnelGuard)> {
        let key = (host_name.to_owned(), remote_port);
        let entry = self.tunnels.get_mut(&key)?;
        let alive = matches!(entry.child.try_wait(), Ok(None));
        if alive && entry.remote_addr == remote_addr {
            entry.last_used = Instant::now();
            entry.active_conns.fetch_add(1, Ordering::AcqRel);
            return Some((
                entry.local_port,
                ActiveTunnelGuard {
                    active_conns: Arc::clone(&entry.active_conns),
                },
            ));
        }
        None
    }

    async fn reap_idle(&mut self, ttl: Duration) {
        let now = Instant::now();
        let mut expired = Vec::new();
        for (key, entry) in &mut self.tunnels {
            if entry.active_conns.load(Ordering::Acquire) > 0 {
                continue;
            }
            let exited = !matches!(entry.child.try_wait(), Ok(None));
            if exited || now.duration_since(entry.last_used) >= ttl {
                expired.push(key.clone());
            }
        }
        for key in expired {
            if let Some(mut entry) = self.tunnels.remove(&key) {
                let _ = entry.child.kill().await;
                let _ = entry.child.wait().await;
            }
        }
    }

    async fn shutdown_all(&mut self) {
        for (_, mut entry) in self.tunnels.drain() {
            let _ = entry.child.kill().await;
            let _ = entry.child.wait().await;
        }
    }
}

async fn open_or_reuse_tunnel(
    pool_arc: &Arc<Mutex<TunnelPool>>,
    host_name: &str,
    remote_port: u16,
    remote_addr: &str,
) -> Result<(u16, ActiveTunnelGuard)> {
    {
        let mut pool = pool_arc.lock().await;
        if let Some(hit) = pool.try_reuse(host_name, remote_port, remote_addr) {
            return Ok(hit);
        }
        if let Some(mut stale) = pool.tunnels.remove(&(host_name.to_owned(), remote_port))
            && (stale.active_conns.load(Ordering::Acquire) == 0
                || !matches!(stale.child.try_wait(), Ok(None)))
        {
            let _ = stale.child.kill().await;
            let _ = stale.child.wait().await;
        }
    }

    // Spawn and wait for SSH readiness WITHOUT holding `pool_arc` so `reap_tick` and other hosts never stall.
    let ssh = lookup_ssh_endpoint_for_host(host_name).await?;
    let local_port = pick_free_local_port(0)?;
    let addr_opt = (!remote_addr.trim().is_empty()).then_some(remote_addr);
    let args = build_ssh_port_forward_args(&ssh, local_port, remote_port, addr_opt);

    let mut child = Command::new("ssh")
        .args(&args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .kill_on_drop(true)
        .spawn()
        .context("failed to spawn lazy SSH port forward")?;

    let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
    let mut ready = false;
    while tokio::time::Instant::now() < deadline {
        if let Ok(Some(status)) = child.try_wait() {
            bail!("lazy ssh port forward for {host_name}:{remote_port} exited with {status}");
        }
        if let Ok(Ok(stream)) = tokio::time::timeout(
            Duration::from_millis(120),
            TcpStream::connect(("127.0.0.1", local_port)),
        )
        .await
        {
            drop(stream);
            ready = true;
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    if !ready {
        let _ = child.kill().await;
        let _ = child.wait().await;
        bail!(
            "lazy ssh port forward 127.0.0.1:{local_port} -> {host_name}:{remote_port} timed out"
        );
    }

    let mut pool = pool_arc.lock().await;
    if let Some(hit) = pool.try_reuse(host_name, remote_port, remote_addr) {
        let _ = child.kill().await;
        let _ = child.wait().await;
        return Ok(hit);
    }

    let active_conns = Arc::new(AtomicUsize::new(1));
    let guard = ActiveTunnelGuard {
        active_conns: Arc::clone(&active_conns),
    };
    pool.tunnels.insert(
        (host_name.to_owned(), remote_port),
        CachedPortTunnel {
            local_port,
            remote_addr: remote_addr.to_owned(),
            child,
            last_used: Instant::now(),
            active_conns,
        },
    );
    Ok((local_port, guard))
}

async fn write_http_response<W: tokio::io::AsyncWrite + Unpin>(
    stream: &mut W,
    status_line: &str,
    content_type: &str,
    body: &[u8],
    send_body: bool,
) -> Result<()> {
    let header = format!(
        "HTTP/1.1 {status_line}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        body.len()
    );
    stream.write_all(header.as_bytes()).await?;
    if send_body && !body.is_empty() {
        stream.write_all(body).await?;
    }
    stream.flush().await?;
    let _ = stream.shutdown().await;
    Ok(())
}

async fn write_download_response<W: tokio::io::AsyncWrite + Unpin>(
    stream: &mut W,
    content_type: &str,
    filename: &str,
    body: &[u8],
    send_body: bool,
) -> Result<()> {
    let safe_ct = if content_type.is_empty()
        || content_type
            .chars()
            .any(|c| c.is_control() || matches!(c, '\r' | '\n'))
    {
        "application/octet-stream"
    } else {
        content_type
    };
    let safe_name = sanitize_drop_filename(filename);
    let header = format!(
        "HTTP/1.1 200 OK\r\nContent-Type: {safe_ct}\r\nContent-Disposition: attachment; filename=\"{safe_name}\"\r\nX-Content-Type-Options: nosniff\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        body.len()
    );
    stream.write_all(header.as_bytes()).await?;
    if send_body && !body.is_empty() {
        stream.write_all(body).await?;
    }
    stream.flush().await?;
    let _ = stream.shutdown().await;
    Ok(())
}

async fn write_redirect_response(
    stream: &mut TcpStream,
    location: &str,
    send_body: bool,
) -> Result<()> {
    ensure!(
        !location.contains(['\r', '\n']),
        "redirect location contains control characters"
    );
    let body = format!("Redirecting to {location}\n");
    let header = format!(
        "HTTP/1.1 307 Temporary Redirect\r\nLocation: {location}\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        body.len()
    );
    stream.write_all(header.as_bytes()).await?;
    if send_body {
        stream.write_all(body.as_bytes()).await?;
    }
    stream.flush().await?;
    let _ = stream.shutdown().await;
    Ok(())
}

async fn connect_local_target(port: u16, addr: &str) -> Result<TcpStream> {
    let prefer_v6 = addr
        .trim()
        .parse::<IpAddr>()
        .ok()
        .is_some_and(|ip| ip.is_ipv6());
    if prefer_v6 && let Ok(stream) = TcpStream::connect(("::1", port)).await {
        let _ = stream.set_nodelay(true);
        return Ok(stream);
    }
    match TcpStream::connect(("127.0.0.1", port)).await {
        Ok(stream) => {
            let _ = stream.set_nodelay(true);
            Ok(stream)
        }
        Err(v4_err) => {
            if !prefer_v6 && let Ok(stream) = TcpStream::connect(("::1", port)).await {
                let _ = stream.set_nodelay(true);
                return Ok(stream);
            }
            Err(v4_err).with_context(|| format!("failed to connect to local port {port}"))
        }
    }
}

async fn connect_mesh_target(
    target: &MeshTarget,
    tunnel_pool: &Arc<Mutex<TunnelPool>>,
) -> Result<(TcpStream, Option<ActiveTunnelGuard>)> {
    if target.local {
        let stream = connect_local_target(target.port, &target.addr).await?;
        Ok((stream, None))
    } else {
        let (local_port, guard) =
            open_or_reuse_tunnel(tunnel_pool, &target.host_name, target.port, &target.addr).await?;
        let stream = TcpStream::connect(("127.0.0.1", local_port))
            .await
            .with_context(|| format!("failed to connect to tunnel port {local_port}"))?;
        let _ = stream.set_nodelay(true);
        Ok((stream, Some(guard)))
    }
}

async fn touch_tunnel_last_used(tunnel_pool: &Arc<Mutex<TunnelPool>>, target: &MeshTarget) {
    if !target.local {
        let mut pool = tunnel_pool.lock().await;
        if let Some(entry) = pool
            .tunnels
            .get_mut(&(target.host_name.clone(), target.port))
        {
            entry.last_used = Instant::now();
        }
    }
}

fn is_mesh_origin_url(url: &Url) -> bool {
    if !matches!(url.scheme(), "http" | "https") {
        return false;
    }
    let Some(host) = url.host_str() else {
        return false;
    };
    validate_mesh_host_header(Some(host)).is_some()
}

fn rewrite_origin_header(value: &str, upstream_port: u16) -> String {
    if let Ok(parsed) = Url::parse(value.trim())
        && is_mesh_origin_url(&parsed)
    {
        return format!("http://127.0.0.1:{upstream_port}");
    }
    value.to_owned()
}

fn rewrite_referer_header(value: &str, prefix: &str, upstream_port: u16) -> String {
    if let Ok(parsed) = Url::parse(value.trim())
        && is_mesh_origin_url(&parsed)
    {
        let raw_path = parsed.path();
        let stripped_path = if raw_path == prefix {
            "/"
        } else if let Some(rest) = raw_path.strip_prefix(prefix)
            && rest.starts_with('/')
        {
            rest
        } else {
            raw_path
        };
        let mut out = format!("http://127.0.0.1:{upstream_port}{stripped_path}");
        if let Some(q) = parsed.query() {
            out.push('?');
            out.push_str(q);
        }
        return out;
    }
    value.to_owned()
}

fn rewrite_set_cookie_header(value: &str, prefix: &str) -> String {
    let mut parts = value.split(';');
    let Some(first) = parts.next() else {
        return value.to_owned();
    };
    let mut out_parts = vec![first.trim().to_owned()];
    let mut saw_path = false;

    for attr in parts {
        let trimmed = attr.trim();
        if trimmed.is_empty() {
            continue;
        }
        if let Some((k, v)) = trimmed.split_once('=') {
            let key = k.trim();
            let val = v.trim();
            if key.eq_ignore_ascii_case("domain") {
                // Scope cookie to the mesh origin rather than a mismatched upstream domain.
                continue;
            }
            if key.eq_ignore_ascii_case("path") {
                saw_path = true;
                let scoped = rewrite_location_header(val, prefix);
                out_parts.push(format!("Path={scoped}"));
                continue;
            }
        }
        out_parts.push(trimmed.to_owned());
    }

    if !saw_path {
        out_parts.push(format!("Path={prefix}/"));
    }
    out_parts.join("; ")
}

fn rewrite_path_proxy_request_head(
    head_bytes: &[u8],
    upstream_target: &str,
    upstream_port: u16,
    prefix: &str,
    request_host: Option<&str>,
) -> Result<(Vec<u8>, bool)> {
    ensure!(
        !upstream_target.contains(['\r', '\n']),
        "upstream target contains control characters"
    );
    let text = std::str::from_utf8(head_bytes).context("HTTP request head is not valid UTF-8")?;
    let mut lines = text.split('\n').map(|l| l.strip_suffix('\r').unwrap_or(l));
    let req_line = lines.next().context("empty HTTP request")?;
    let mut parts = req_line.split_whitespace();
    let method = parts.next().context("missing HTTP method")?;
    let _old_target = parts.next().context("missing HTTP target")?;
    let version = parts.next().context("missing HTTP version")?;

    let mut headers = Vec::new();
    for line in lines {
        if line.is_empty() {
            break;
        }
        let (name, val) = line.split_once(':').context("malformed HTTP header line")?;
        headers.push((name.trim(), val.trim()));
    }

    let is_upgrade = headers
        .iter()
        .any(|(name, val)| name.eq_ignore_ascii_case("upgrade") && !val.is_empty());
    let is_ts_net = request_host
        .and_then(|h| validate_mesh_host_header(Some(h)))
        .is_some_and(|h| is_valid_ts_net_host(&h));

    let mut out = String::with_capacity(head_bytes.len() + 128);
    out.push_str(&format!("{method} {upstream_target} {version}\r\n"));
    out.push_str(&format!("Host: 127.0.0.1:{upstream_port}\r\n"));
    out.push_str(&format!("X-Forwarded-Prefix: {prefix}\r\n"));
    out.push_str(&format!(
        "X-Forwarded-Proto: {}\r\n",
        if is_ts_net { "https" } else { "http" }
    ));

    for (name, val) in headers {
        if name.eq_ignore_ascii_case("host")
            || name.eq_ignore_ascii_case("x-forwarded-prefix")
            || name.eq_ignore_ascii_case("x-forwarded-proto")
        {
            continue;
        }
        if !is_upgrade
            && (name.eq_ignore_ascii_case("connection")
                || name.eq_ignore_ascii_case("accept-encoding"))
        {
            continue;
        }
        if name.eq_ignore_ascii_case("origin") {
            let rewritten = rewrite_origin_header(val, upstream_port);
            out.push_str(&format!("{name}: {rewritten}\r\n"));
            continue;
        }
        if name.eq_ignore_ascii_case("referer") {
            let rewritten = rewrite_referer_header(val, prefix, upstream_port);
            out.push_str(&format!("{name}: {rewritten}\r\n"));
            continue;
        }
        out.push_str(&format!("{name}: {val}\r\n"));
    }
    if !is_upgrade {
        out.push_str("Connection: close\r\n");
    }
    out.push_str("\r\n");
    Ok((out.into_bytes(), is_upgrade))
}

fn rewrite_location_header(value: &str, prefix: &str) -> String {
    if value.starts_with('/') && !value.starts_with("//") {
        let already_prefixed = value == prefix
            || value
                .strip_prefix(prefix)
                .is_some_and(|rest| rest.starts_with('/') || rest.starts_with('?'));
        if already_prefixed {
            value.to_owned()
        } else {
            format!("{prefix}{value}")
        }
    } else {
        value.to_owned()
    }
}

/// Rewrites root-relative `href="/..."`, `src="/..."`, and `action="/..."` attributes
/// (double- or single-quoted) in HTML to be prefixed with `prefix`, skipping protocol-relative
/// `//...` URLs and URLs already prefixed with `prefix`.
pub fn rewrite_html_root_relative_urls(html: &str, prefix: &str) -> String {
    let prefix = prefix.trim_end_matches('/');
    if prefix.is_empty() || html.is_empty() {
        return html.to_owned();
    }
    let bytes = html.as_bytes();
    let len = bytes.len();
    let mut out = String::with_capacity(len + 128);
    let mut i = 0usize;
    let mut last_copied = 0usize;

    while i < len {
        let b = bytes[i].to_ascii_lowercase();
        let attr_len = if b == b'h' && i + 4 <= len && bytes[i..i + 4].eq_ignore_ascii_case(b"href")
        {
            Some(4)
        } else if b == b's' && i + 3 <= len && bytes[i..i + 3].eq_ignore_ascii_case(b"src") {
            Some(3)
        } else if b == b'a' && i + 6 <= len && bytes[i..i + 6].eq_ignore_ascii_case(b"action") {
            Some(6)
        } else {
            None
        };

        if let Some(alen) = attr_len {
            let prev_ok = i == 0 || {
                let prev = bytes[i - 1];
                !(prev.is_ascii_alphanumeric() || prev == b'_' || prev == b'-')
            };
            if prev_ok {
                let mut j = i + alen;
                while j < len && bytes[j].is_ascii_whitespace() {
                    j += 1;
                }
                if j < len && bytes[j] == b'=' {
                    j += 1;
                    while j < len && bytes[j].is_ascii_whitespace() {
                        j += 1;
                    }
                    if j < len && (bytes[j] == b'"' || bytes[j] == b'\'') {
                        let quote = bytes[j];
                        let val_start = j + 1;
                        if let Some(rel_end) = bytes[val_start..].iter().position(|&c| c == quote) {
                            let val_end = val_start + rel_end;
                            let val = &html[val_start..val_end];
                            if val.starts_with('/') && !val.starts_with("//") {
                                let already_prefixed = val == prefix
                                    || val.strip_prefix(prefix).is_some_and(|rest| {
                                        rest.starts_with('/')
                                            || rest.starts_with('?')
                                            || rest.starts_with('#')
                                    });
                                if !already_prefixed {
                                    out.push_str(&html[last_copied..val_start]);
                                    out.push_str(prefix);
                                    out.push_str(val);
                                    last_copied = val_end;
                                }
                            }
                            i = val_end + 1;
                            continue;
                        }
                    }
                }
            }
        }
        i += 1;
    }

    if last_copied == 0 {
        return html.to_owned();
    }
    out.push_str(&html[last_copied..]);
    out
}

fn try_decode_chunked(raw: &[u8]) -> Result<Option<Vec<u8>>> {
    let mut decoded = Vec::new();
    let mut pos = 0usize;

    loop {
        let Some(crlf_rel) = raw[pos..].windows(2).position(|w| w == b"\r\n") else {
            return Ok(None);
        };
        let size_line =
            std::str::from_utf8(&raw[pos..pos + crlf_rel]).context("non-UTF8 chunk size")?;
        let hex_part = size_line.split(';').next().unwrap_or("").trim();
        ensure!(!hex_part.is_empty(), "empty chunk size");
        let chunk_size = usize::from_str_radix(hex_part, 16).context("invalid chunk size hex")?;
        pos += crlf_rel + 2;

        if chunk_size == 0 {
            if raw[pos..].starts_with(b"\r\n") {
                return Ok(Some(decoded));
            }
            if raw[pos..].windows(4).any(|w| w == b"\r\n\r\n") {
                return Ok(Some(decoded));
            }
            return Ok(None);
        }

        ensure!(
            decoded.len().saturating_add(chunk_size) <= MAX_HTML_REWRITE_BYTES,
            "chunked body exceeds rewrite limit"
        );
        if pos.saturating_add(chunk_size).saturating_add(2) > raw.len() {
            return Ok(None);
        }
        ensure!(
            &raw[pos + chunk_size..pos + chunk_size + 2] == b"\r\n",
            "missing CRLF after chunk payload"
        );
        decoded.extend_from_slice(&raw[pos..pos + chunk_size]);
        pos += chunk_size + 2;
    }
}

#[derive(Debug, Default)]
struct UpstreamResponseMeta {
    is_html: bool,
    is_unencoded: bool,
    is_chunked: bool,
    is_no_body_status: bool,
    content_length: Option<usize>,
}

fn inspect_upstream_response_head(head_bytes: &[u8]) -> UpstreamResponseMeta {
    let Ok(text) = std::str::from_utf8(head_bytes) else {
        return UpstreamResponseMeta::default();
    };
    let mut lines = text.split('\n').map(|l| l.strip_suffix('\r').unwrap_or(l));
    let status_line = lines.next().unwrap_or("");
    let status_code = status_line
        .split_whitespace()
        .nth(1)
        .and_then(|s| s.parse::<u16>().ok());
    let is_no_body_status =
        status_code.is_some_and(|c| (100..200).contains(&c) || c == 204 || c == 304);

    let mut is_html = false;
    let mut has_encoding = false;
    let mut encoding_is_identity = true;
    let mut is_chunked = false;
    let mut content_length = None;

    for line in lines {
        if line.is_empty() {
            break;
        }
        if let Some((name, val)) = line.split_once(':') {
            let name = name.trim();
            let val = val.trim();
            if name.eq_ignore_ascii_case("content-type") {
                let media_type = val.split(';').next().unwrap_or("").trim();
                if media_type.eq_ignore_ascii_case("text/html") {
                    is_html = true;
                }
            } else if name.eq_ignore_ascii_case("content-encoding") {
                has_encoding = true;
                if !val.eq_ignore_ascii_case("identity") {
                    encoding_is_identity = false;
                }
            } else if name.eq_ignore_ascii_case("transfer-encoding") {
                if val.to_ascii_lowercase().contains("chunked") {
                    is_chunked = true;
                }
            } else if name.eq_ignore_ascii_case("content-length")
                && let Ok(parsed) = val.parse::<usize>()
            {
                content_length = Some(parsed);
            }
        }
    }

    UpstreamResponseMeta {
        is_html,
        is_unencoded: !has_encoding || encoding_is_identity,
        is_chunked,
        is_no_body_status,
        content_length,
    }
}

fn rewrite_path_proxy_response_head(
    head_bytes: &[u8],
    prefix: &str,
    is_upgrade_req: bool,
) -> Result<(Vec<u8>, bool)> {
    rewrite_path_proxy_response_head_with_body_len(head_bytes, prefix, is_upgrade_req, None)
}

fn rewrite_path_proxy_response_head_with_body_len(
    head_bytes: &[u8],
    prefix: &str,
    is_upgrade_req: bool,
    override_content_length: Option<usize>,
) -> Result<(Vec<u8>, bool)> {
    let text = std::str::from_utf8(head_bytes).context("upstream HTTP head is not valid UTF-8")?;
    let mut lines = text.split('\n').map(|l| l.strip_suffix('\r').unwrap_or(l));
    let status_line = lines.next().context("empty upstream HTTP response")?;
    ensure!(
        status_line.starts_with("HTTP/1."),
        "upstream response is not HTTP/1.x"
    );
    let keep_upgrade = is_upgrade_req && status_line.split_whitespace().nth(1) == Some("101");

    let mut out = String::with_capacity(head_bytes.len() + 64);
    out.push_str(status_line);
    out.push_str("\r\n");

    for line in lines {
        if line.is_empty() {
            break;
        }
        if let Some((name, val)) = line.split_once(':') {
            let name_trimmed = name.trim();
            let val_trimmed = val.trim();
            if !keep_upgrade && name_trimmed.eq_ignore_ascii_case("connection") {
                continue;
            }
            if override_content_length.is_some()
                && (name_trimmed.eq_ignore_ascii_case("content-length")
                    || name_trimmed.eq_ignore_ascii_case("transfer-encoding"))
            {
                continue;
            }
            if name_trimmed.eq_ignore_ascii_case("location") {
                let rewritten = rewrite_location_header(val_trimmed, prefix);
                out.push_str(&format!("{name_trimmed}: {rewritten}\r\n"));
                continue;
            }
            if name_trimmed.eq_ignore_ascii_case("set-cookie") {
                let rewritten = rewrite_set_cookie_header(val_trimmed, prefix);
                out.push_str(&format!("{name_trimmed}: {rewritten}\r\n"));
                continue;
            }
        }
        out.push_str(line);
        out.push_str("\r\n");
    }

    if let Some(new_len) = override_content_length {
        out.push_str(&format!("Content-Length: {new_len}\r\n"));
    }
    if !keep_upgrade {
        out.push_str("Connection: close\r\n");
    }
    out.push_str("\r\n");
    Ok((out.into_bytes(), keep_upgrade))
}

async fn handle_path_proxy(
    client: TcpStream,
    upstream: TcpStream,
    rewritten_req_head: Vec<u8>,
    req_body_prefix: &[u8],
    prefix: String,
    is_upgrade_req: bool,
    send_body: bool,
) -> Result<()> {
    let (mut client_rd, mut client_wr) = tokio::io::split(client);
    let (mut upstream_rd, mut upstream_wr) = tokio::io::split(upstream);

    let mut c2u = std::pin::pin!(async {
        upstream_wr.write_all(&rewritten_req_head).await?;
        if !req_body_prefix.is_empty() {
            upstream_wr.write_all(req_body_prefix).await?;
        }
        upstream_wr.flush().await?;
        let _ = tokio::io::copy(&mut client_rd, &mut upstream_wr).await;
        let _ = upstream_wr.shutdown().await;
        Ok::<(), anyhow::Error>(())
    });

    let mut u2c = std::pin::pin!(async {
        let mut resp_buf = Vec::with_capacity(4096);
        let mut tmp = [0u8; 4096];
        let head_res = tokio::time::timeout(UPSTREAM_HEAD_TIMEOUT, async {
            loop {
                if let Some(end) = find_header_end(&resp_buf) {
                    return Ok::<_, anyhow::Error>(end);
                }
                ensure!(
                    resp_buf.len() < MAX_HTTP_HEAD_BYTES,
                    "upstream HTTP response headers exceed 64 KiB"
                );
                let n = upstream_rd.read(&mut tmp).await?;
                ensure!(n > 0, "upstream closed before completing HTTP response");
                resp_buf.extend_from_slice(&tmp[..n]);
            }
        })
        .await
        .context("upstream HTTP response head read timed out")
        .and_then(|inner| inner);

        let resp_head_end = match head_res {
            Ok(end) => end,
            Err(err) => {
                let msg = format!("502 Bad Gateway: {err:#}\n");
                let _ = write_http_response(
                    &mut client_wr,
                    "502 Bad Gateway",
                    "text/plain; charset=utf-8",
                    msg.as_bytes(),
                    send_body,
                )
                .await;
                return Ok::<bool, anyhow::Error>(false);
            }
        };

        let (rewritten_resp_head, keep_upgrade) = match rewrite_path_proxy_response_head(
            &resp_buf[..resp_head_end],
            &prefix,
            is_upgrade_req,
        ) {
            Ok(res) => res,
            Err(err) => {
                let msg = format!("502 Bad Gateway: {err:#}\n");
                let _ = write_http_response(
                    &mut client_wr,
                    "502 Bad Gateway",
                    "text/plain; charset=utf-8",
                    msg.as_bytes(),
                    send_body,
                )
                .await;
                return Ok(false);
            }
        };

        let meta = inspect_upstream_response_head(&resp_buf[..resp_head_end]);
        let should_try_rewrite = !keep_upgrade
            && send_body
            && meta.is_html
            && meta.is_unencoded
            && !meta.is_no_body_status
            && meta
                .content_length
                .is_none_or(|len| len <= MAX_HTML_REWRITE_BYTES);

        if should_try_rewrite {
            let mut raw_body = resp_buf[resp_head_end..].to_vec();
            let mut exceeded_or_err = raw_body.len() > MAX_HTML_REWRITE_BYTES;
            let mut decoded_chunked: Option<Vec<u8>> = None;

            if !exceeded_or_err {
                if meta.is_chunked {
                    loop {
                        match try_decode_chunked(&raw_body) {
                            Ok(Some(dec)) => {
                                decoded_chunked = Some(dec);
                                break;
                            }
                            Ok(None) => {
                                if raw_body.len() >= MAX_HTML_REWRITE_BYTES {
                                    exceeded_or_err = true;
                                    break;
                                }
                                let n = upstream_rd.read(&mut tmp).await.unwrap_or(0);
                                if n == 0 {
                                    exceeded_or_err = true;
                                    break;
                                }
                                raw_body.extend_from_slice(&tmp[..n]);
                            }
                            Err(_) => {
                                exceeded_or_err = true;
                                break;
                            }
                        }
                    }
                } else {
                    while meta
                        .content_length
                        .is_none_or(|expected| raw_body.len() < expected)
                    {
                        if raw_body.len() > MAX_HTML_REWRITE_BYTES {
                            exceeded_or_err = true;
                            break;
                        }
                        let n = upstream_rd.read(&mut tmp).await.unwrap_or(0);
                        if n == 0 {
                            break;
                        }
                        raw_body.extend_from_slice(&tmp[..n]);
                    }
                    if raw_body.len() > MAX_HTML_REWRITE_BYTES {
                        exceeded_or_err = true;
                    }
                }
            }

            if !exceeded_or_err {
                let plain_bytes: &[u8] = match decoded_chunked.as_deref() {
                    Some(dec) => dec,
                    None => &raw_body,
                };
                if let Ok(html_str) = std::str::from_utf8(plain_bytes) {
                    let rewritten_html = rewrite_html_root_relative_urls(html_str, &prefix);
                    if let Ok((new_head, _)) = rewrite_path_proxy_response_head_with_body_len(
                        &resp_buf[..resp_head_end],
                        &prefix,
                        is_upgrade_req,
                        Some(rewritten_html.len()),
                    ) {
                        client_wr.write_all(&new_head).await?;
                        client_wr.write_all(rewritten_html.as_bytes()).await?;
                        client_wr.flush().await?;
                        let _ = client_wr.shutdown().await;
                        return Ok(false);
                    }
                }
            }

            // Clean fallback to raw pass-through if body exceeded 2 MiB or decoding failed.
            client_wr.write_all(&rewritten_resp_head).await?;
            if !raw_body.is_empty() {
                client_wr.write_all(&raw_body).await?;
            }
            client_wr.flush().await?;
            let _ = tokio::io::copy(&mut upstream_rd, &mut client_wr).await;
            let _ = client_wr.shutdown().await;
            return Ok(keep_upgrade);
        }

        client_wr.write_all(&rewritten_resp_head).await?;
        if resp_buf.len() > resp_head_end {
            client_wr.write_all(&resp_buf[resp_head_end..]).await?;
        }
        client_wr.flush().await?;
        let _ = tokio::io::copy(&mut upstream_rd, &mut client_wr).await;
        let _ = client_wr.shutdown().await;
        Ok(keep_upgrade)
    });

    let mut c2u_done = false;
    let mut keep_upgrade = false;
    let u2c_done = tokio::select! {
        res = &mut u2c => {
            if let Ok(up) = res {
                keep_upgrade = up;
            }
            true
        }
        res = &mut c2u, if !c2u_done => {
            c2u_done = true;
            let _ = res;
            false
        }
    };
    if !u2c_done {
        let _ = (&mut u2c).await;
    } else if keep_upgrade && !c2u_done {
        let _ = (&mut c2u).await;
    }

    Ok(())
}

/// Dispatched mobile/cockpit action invoked by CSRF-validated `POST /api/action/*` endpoints.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MeshAction {
    Beam { host: String, session_id: String },
    DeskSave,
    DeskRestore,
}

type ActionExecutor = Arc<dyn Fn(MeshAction) -> Result<()> + Send + Sync>;
type DropNotifyCallback = Arc<dyn Fn(&FileDropRecord) + Send + Sync>;

fn default_drop_notify(drop: &FileDropRecord) {
    let Some(saved_path) = drop.saved_path.clone() else {
        return;
    };
    if detect_wm_backend() == WmBackend::None
        && std::env::var_os("WAYLAND_DISPLAY").is_none()
        && std::env::var_os("DISPLAY").is_none()
        && !cfg!(target_os = "macos")
    {
        return;
    }
    let from = drop.from_device.clone();
    let filename = drop.filename.clone();
    tokio::spawn(async move {
        let _ = copy_to_clipboard(&saved_path).await;
        let title = format!("📥 Dropped from {from}");
        let body = format!("{filename} → {saved_path} (path copied)");
        let _ = crate::wm::send_notification(&title, &body, "normal").await;
    });
}

type DisownExecutor = Arc<dyn Fn() -> usize + Send + Sync>;

fn default_disown_all() -> usize {
    crate::pids::signal_all_rex_attach(libc::SIGUSR2)
}

fn spawn_rex_niri_action(action: MeshAction) -> Result<()> {
    let exe = std::env::current_exe()
        .ok()
        .filter(|p| {
            p.file_name()
                .and_then(|n| n.to_str())
                .is_some_and(|n| n == "rex-niri")
        })
        .unwrap_or_else(|| std::path::PathBuf::from("rex-niri"));
    let mut cmd = std::process::Command::new(exe);
    match action {
        MeshAction::Beam { host, session_id } => {
            if detect_wm_backend() == WmBackend::None {
                cmd.args(["beam", "--host", &host, &session_id]);
            } else {
                cmd.args(["open", &host, &session_id]);
            }
        }
        MeshAction::DeskSave => {
            cmd.args(["desk", "save"]);
        }
        MeshAction::DeskRestore => {
            cmd.args(["desk", "restore"]);
        }
    }
    cmd.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .context("failed to spawn detached rex-niri action")?;
    Ok(())
}

fn find_reachable_session<'a>(
    hosts: &'a [HostProbeResult],
    host_query: &str,
    session_query: &str,
    local_hostname: &str,
) -> Option<(&'a HostProbeResult, &'a crate::status::SessionStatus)> {
    let host_trimmed = host_query.trim();
    let sess_trimmed = session_query.trim();
    if host_trimmed.is_empty() || sess_trimmed.is_empty() {
        return None;
    }
    let host = hosts
        .iter()
        .find(|h| h.reachable && host_matches_path_label(h, host_trimmed, local_hostname))?;
    if let Some(sess) = host.sessions.iter().find(|s| s.id == sess_trimmed) {
        return Some((host, sess));
    }
    host.sessions
        .iter()
        .find(|s| s.label == sess_trimmed)
        .map(|sess| (host, sess))
}

async fn read_bounded_request_body(
    client: &mut TcpStream,
    already_read: &[u8],
    content_length: Option<usize>,
    max_bytes: usize,
) -> Result<Vec<u8>> {
    read_bounded_request_body_with_timeout(
        client,
        already_read,
        content_length,
        max_bytes,
        HTTP_HEAD_TIMEOUT,
    )
    .await
}

async fn read_bounded_request_body_with_timeout(
    client: &mut TcpStream,
    already_read: &[u8],
    content_length: Option<usize>,
    max_bytes: usize,
    timeout: Duration,
) -> Result<Vec<u8>> {
    if let Some(len) = content_length {
        ensure!(len <= max_bytes, "request body exceeds {max_bytes} bytes");
        let mut body = Vec::with_capacity(len);
        let initial = already_read.len().min(len);
        body.extend_from_slice(&already_read[..initial]);
        if body.len() < len {
            let mut tmp = [0u8; 16 * 1024];
            tokio::time::timeout(timeout, async {
                while body.len() < len {
                    let want = (len - body.len()).min(tmp.len());
                    let n = client.read(&mut tmp[..want]).await?;
                    ensure!(n > 0, "client closed before completing request body");
                    body.extend_from_slice(&tmp[..n]);
                }
                Ok::<(), anyhow::Error>(())
            })
            .await
            .context("HTTP request body read timed out")??;
        }
        return Ok(body);
    }

    ensure!(
        already_read.len() <= max_bytes,
        "request body exceeds {max_bytes} bytes"
    );
    Ok(already_read.to_vec())
}

#[allow(clippy::too_many_arguments)]
async fn handle_sse_events(
    client: &mut TcpStream,
    mesh_port: u16,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    continuity: Arc<ContinuityStore>,
    mut shutdown: watch::Receiver<bool>,
    send_body: bool,
    theme_config: ThemeSyncConfig,
    mut theme_rx: broadcast::Receiver<ThemeState>,
) -> Result<()> {
    let head = concat!(
        "HTTP/1.1 200 OK\r\n",
        "Content-Type: text/event-stream; charset=utf-8\r\n",
        "Cache-Control: no-cache, no-store\r\n",
        "Connection: close\r\n",
        "X-Accel-Buffering: no\r\n",
        "\r\n",
    );
    client.write_all(head.as_bytes()).await?;
    if !send_body {
        client.flush().await?;
        let _ = client.shutdown().await;
        return Ok(());
    }

    let kiln_url = configured_kiln_url();
    let mut cached_kiln: Option<Value> = if let Some(ref url) = kiln_url {
        Some(cockpit_rpc::fetch_kiln_snapshot(Some(url.as_str())).await)
    } else {
        None
    };

    let build_snapshot =
        |hosts: &[HostProbeResult], kiln: Option<&Value>, theme: &ThemeState| -> Result<String> {
            let mut status = render_status_json_with_theme(
                hosts,
                mesh_port,
                configured_port_mesh_base_url().as_deref(),
                theme,
            );
            if let Some(k) = kiln {
                status["kiln"] = k.clone();
            }
            Ok(serde_json::to_string(&status)?)
        };

    let mut continuity_rx = continuity.subscribe();

    let initial_hosts: Vec<HostProbeResult> = {
        let guard = fleet_cache.lock().await;
        guard.values().cloned().collect()
    };
    let mut last_theme = theme_config.load_state();
    let mut last_payload = build_snapshot(&initial_hosts, cached_kiln.as_ref(), &last_theme)?;
    let initial_event = format!("event: status\ndata: {last_payload}\n\n");
    client.write_all(initial_event.as_bytes()).await?;

    let mut last_continuity = serde_json::to_string(&continuity.snapshot_json())?;
    let initial_cont_event = format!("event: continuity\ndata: {last_continuity}\n\n");
    client.write_all(initial_cont_event.as_bytes()).await?;
    client.flush().await?;

    if *shutdown.borrow() {
        let _ = client.shutdown().await;
        return Ok(());
    }

    let mut last_sent = Instant::now();
    let mut poll_count: u64 = 0;
    let mut poll_tick = tokio::time::interval(SSE_POLL_INTERVAL);
    poll_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    // Consume the immediate first tick so subsequent polls happen every 2 seconds.
    poll_tick.tick().await;

    let mut disconnect_buf = [0u8; 64];
    loop {
        tokio::select! {
            biased;
            changed = shutdown.changed() => {
                if changed.is_err() || *shutdown.borrow() {
                    break;
                }
            }
            read_res = client.read(&mut disconnect_buf) => {
                if matches!(read_res, Ok(0) | Err(_)) {
                    break;
                }
            }
            cont_res = continuity_rx.recv() => {
                match cont_res {
                    Ok(()) | Err(broadcast::error::RecvError::Lagged(_)) => {
                        let next_continuity = serde_json::to_string(&continuity.snapshot_json())?;
                        if next_continuity != last_continuity {
                            let event = format!("event: continuity\ndata: {next_continuity}\n\n");
                            if client.write_all(event.as_bytes()).await.is_err()
                                || client.flush().await.is_err()
                            {
                                break;
                            }
                            last_continuity = next_continuity;
                            last_sent = Instant::now();
                        }
                    }
                    Err(broadcast::error::RecvError::Closed) => break,
                }
            }
            theme_res = theme_rx.recv() => {
                let next_theme = match theme_res {
                    Ok(state) => Some(state),
                    Err(broadcast::error::RecvError::Lagged(_)) => Some(theme_config.load_state()),
                    Err(broadcast::error::RecvError::Closed) => None,
                };
                if let Some(next_theme) = next_theme {
                    let theme_json = serde_json::to_string(&next_theme)?;
                    let theme_event = format!("event: theme\ndata: {theme_json}\n\n");
                    if client.write_all(theme_event.as_bytes()).await.is_err() {
                        break;
                    }
                    let hosts: Vec<HostProbeResult> = {
                        let guard = fleet_cache.lock().await;
                        guard.values().cloned().collect()
                    };
                    let next_payload = build_snapshot(&hosts, cached_kiln.as_ref(), &next_theme)?;
                    if next_payload != last_payload {
                        let status_event = format!("event: status\ndata: {next_payload}\n\n");
                        if client.write_all(status_event.as_bytes()).await.is_err() {
                            break;
                        }
                        last_payload = next_payload;
                    }
                    if client.flush().await.is_err() {
                        break;
                    }
                    last_theme = next_theme;
                    last_sent = Instant::now();
                }
            }
            _ = poll_tick.tick() => {
                poll_count = poll_count.wrapping_add(1);
                if poll_count.is_multiple_of(3)
                    && let Some(ref url) = kiln_url
                {
                    cached_kiln = Some(cockpit_rpc::fetch_kiln_snapshot(Some(url.as_str())).await);
                }
                let hosts: Vec<HostProbeResult> = {
                    let guard = fleet_cache.lock().await;
                    guard.values().cloned().collect()
                };
                let current_theme = theme_config.load_state();
                let mut wrote_any = false;
                if current_theme != last_theme {
                    let theme_json = serde_json::to_string(&current_theme)?;
                    let theme_event = format!("event: theme\ndata: {theme_json}\n\n");
                    if client.write_all(theme_event.as_bytes()).await.is_err() {
                        break;
                    }
                    last_theme = current_theme.clone();
                    wrote_any = true;
                }
                let next_payload = build_snapshot(&hosts, cached_kiln.as_ref(), &current_theme)?;
                if next_payload != last_payload {
                    let event = format!("event: status\ndata: {next_payload}\n\n");
                    if client.write_all(event.as_bytes()).await.is_err() {
                        break;
                    }
                    last_payload = next_payload;
                    wrote_any = true;
                }
                if wrote_any {
                    if client.flush().await.is_err() {
                        break;
                    }
                    last_sent = Instant::now();
                } else if last_sent.elapsed() >= SSE_PING_INTERVAL {
                    if client.write_all(b": ping\n\n").await.is_err()
                        || client.flush().await.is_err()
                    {
                        break;
                    }
                    last_sent = Instant::now();
                }
            }
        }
    }

    let _ = client.shutdown().await;
    Ok(())
}

#[allow(clippy::too_many_arguments)]
async fn handle_mesh_connection(
    mut client: TcpStream,
    mesh_port: u16,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    clipboard_state: Arc<Mutex<SharedClipboardState>>,
    continuity: Arc<ContinuityStore>,
    tunnel_pool: Arc<Mutex<TunnelPool>>,
    shutdown: watch::Receiver<bool>,
    action_executor: ActionExecutor,
    drop_notify: DropNotifyCallback,
    theme_config: ThemeSyncConfig,
    theme_tx: broadcast::Sender<ThemeState>,
    theme_lock: Arc<Mutex<()>>,
    disown_executor: DisownExecutor,
) -> Result<()> {
    let _ = client.set_nodelay(true);
    let mut buf = Vec::with_capacity(4096);
    let mut tmp = [0u8; 4096];

    let head_end = tokio::time::timeout(HTTP_HEAD_TIMEOUT, async {
        loop {
            if let Some(end) = find_header_end(&buf) {
                return Ok::<_, anyhow::Error>(end);
            }
            ensure!(
                buf.len() < MAX_HTTP_HEAD_BYTES,
                "HTTP request headers exceed 64 KiB"
            );
            let n = client.read(&mut tmp).await?;
            ensure!(n > 0, "client closed before completing HTTP request");
            buf.extend_from_slice(&tmp[..n]);
        }
    })
    .await
    .context("HTTP request head read timed out")??;

    let parsed = match parse_http_head(&buf[..head_end]) {
        Ok(p) => p,
        Err(err) => {
            let msg = format!("Bad Request: {err}\n");
            let _ = write_http_response(
                &mut client,
                "400 Bad Request",
                "text/plain; charset=utf-8",
                msg.as_bytes(),
                true,
            )
            .await;
            return Ok(());
        }
    };

    let send_body = !parsed.method.eq_ignore_ascii_case("HEAD");
    if validate_mesh_host_header(parsed.host.as_deref()).is_none() {
        let msg = "403 Forbidden — disallowed Host header\n";
        write_http_response(
            &mut client,
            "403 Forbidden",
            "text/plain; charset=utf-8",
            msg.as_bytes(),
            send_body,
        )
        .await?;
        return Ok(());
    }

    let hosts: Vec<HostProbeResult> = {
        let guard = fleet_cache.lock().await;
        guard.values().cloned().collect()
    };
    let hostname = local_hostname();
    let route = resolve_mesh_route_with_mesh_port(
        parsed.host.as_deref(),
        &parsed.method,
        &parsed.target,
        &hosts,
        &hostname,
        Some(mesh_port),
    );

    match route {
        MeshRoute::Dashboard => {
            let kiln_snap = if let Some(url) = configured_kiln_url() {
                Some(cockpit_rpc::fetch_kiln_snapshot(Some(url.as_str())).await)
            } else {
                None
            };
            let html = cockpit_ui::render_cockpit_html(
                &hosts,
                mesh_port,
                &hostname,
                configured_port_mesh_base_url().as_deref(),
                parsed.host.as_deref(),
                kiln_snap.as_ref(),
                configured_speaches_url().is_some(),
            );
            write_http_response(
                &mut client,
                "200 OK",
                "text/html; charset=utf-8",
                html.as_bytes(),
                send_body,
            )
            .await?;
        }
        MeshRoute::DashboardApi => {
            let json = serde_json::to_vec_pretty(&render_ports_json(&hosts, mesh_port))?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &json,
                send_body,
            )
            .await?;
        }
        MeshRoute::StatusApi => {
            let mut status = render_status_json_with_theme(
                &hosts,
                mesh_port,
                configured_port_mesh_base_url().as_deref(),
                &theme_config.load_state(),
            );
            if let Some(url) = configured_kiln_url() {
                status["kiln"] = cockpit_rpc::fetch_kiln_snapshot(Some(url.as_str())).await;
            }
            let json = serde_json::to_vec_pretty(&status)?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &json,
                send_body,
            )
            .await?;
        }
        MeshRoute::ThemeApi => {
            let state = theme_config.load_state();
            let json = serde_json::to_vec_pretty(&theme_sync::render_theme_api_json(&state))?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &json,
                send_body,
            )
            .await?;
        }
        MeshRoute::EventsApi => {
            handle_sse_events(
                &mut client,
                mesh_port,
                fleet_cache,
                continuity,
                shutdown,
                send_body,
                theme_config,
                theme_tx.subscribe(),
            )
            .await?;
        }
        MeshRoute::PeekApi => {
            let params = parse_query_params(&parsed.target);
            let Some(host_req) = params.get("host").map(String::as_str) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing query param 'host'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some(sess_req) = params.get("session").map(String::as_str) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing query param 'session'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let lines = params
                .get("lines")
                .and_then(|s| s.parse::<usize>().ok())
                .unwrap_or(35)
                .clamp(1, 100);
            let Some((matched_host, matched_sess)) =
                find_reachable_session(&hosts, host_req, sess_req, &hostname)
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "session not found in reachable fleet" }),
                )?;
                write_http_response(
                    &mut client,
                    "404 Not Found",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            match cockpit_rpc::capture_session_peek(&matched_host.name, &matched_sess.id, lines)
                .await
            {
                Ok(peek) => {
                    let body = serde_json::to_vec(&peek)?;
                    write_http_response(
                        &mut client,
                        "200 OK",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                Err(err) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                    write_http_response(
                        &mut client,
                        "502 Bad Gateway",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
            }
        }
        MeshRoute::KilnApi => {
            let snap = if let Some(url) = configured_kiln_url() {
                cockpit_rpc::fetch_kiln_snapshot(Some(url.as_str())).await
            } else {
                json!({ "reachable": false, "decisions": [], "claims_count": 0, "claims": [] })
            };
            let body = serde_json::to_vec_pretty(&snap)?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &body,
                send_body,
            )
            .await?;
        }
        MeshRoute::ClipboardGet => {
            let snap = {
                let guard = clipboard_state.lock().await;
                guard.clone()
            };
            let body = serde_json::to_vec(&json!({
                "text": snap.text,
                "updated_ms": snap.updated_ms,
            }))?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &body,
                send_body,
            )
            .await?;
        }
        MeshRoute::ClipboardPost => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_CLIPBOARD_JSON_BODY_BYTES,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized clipboard body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some(text) = req_val.get("text").and_then(Value::as_str) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing string field 'text'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            if text.len() > MAX_MESH_CLIPBOARD_BYTES {
                let body = serde_json::to_vec(&json!({
                    "ok": false,
                    "error": format!("clipboard text exceeds {MAX_MESH_CLIPBOARD_BYTES} byte limit")
                }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let updated_ms = now_epoch_ms();
            let text_owned = text.to_owned();
            let bytes_len = text_owned.len();
            let clip_source = req_val
                .get("source")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| {
                    if parsed
                        .rex_client
                        .as_deref()
                        .is_some_and(|v| v.trim().eq_ignore_ascii_case("rex-bridge"))
                    {
                        "comet"
                    } else {
                        "cockpit"
                    }
                });
            let _ = continuity.push_clipboard(
                clip_source,
                "text/plain",
                &text_owned,
                false,
                updated_ms,
            );
            {
                let mut guard = clipboard_state.lock().await;
                guard.set(text_owned.clone(), updated_ms);
            }
            #[cfg(not(test))]
            if detect_wm_backend() != WmBackend::None && !text_owned.is_empty() {
                tokio::spawn(async move {
                    let _ = copy_to_clipboard(&text_owned).await;
                });
            }
            let body = serde_json::to_vec(&json!({
                "ok": true,
                "bytes": bytes_len,
                "updated_ms": updated_ms,
            }))?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &body,
                send_body,
            )
            .await?;
        }
        MeshRoute::ContinuityStateGet => {
            let body = serde_json::to_vec(&continuity.snapshot_json())?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &body,
                send_body,
            )
            .await?;
        }
        MeshRoute::ContinuityPresencePost => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_CONTINUITY_JSON_BODY_BYTES,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized presence body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some(device_id) = req_val.get("device_id").and_then(Value::as_str) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing string field 'device_id'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let presence = DevicePresence {
                device_id: device_id.to_owned(),
                device_name: req_val
                    .get("device_name")
                    .and_then(Value::as_str)
                    .unwrap_or(device_id)
                    .to_owned(),
                platform: req_val
                    .get("platform")
                    .and_then(Value::as_str)
                    .unwrap_or("unknown")
                    .to_owned(),
                active: req_val
                    .get("active")
                    .and_then(Value::as_bool)
                    .unwrap_or(true),
                kind: req_val
                    .get("kind")
                    .and_then(Value::as_str)
                    .unwrap_or("app")
                    .to_owned(),
                title: req_val
                    .get("title")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned(),
                subtitle: req_val
                    .get("subtitle")
                    .and_then(Value::as_str)
                    .map(str::to_owned),
                url: req_val
                    .get("url")
                    .and_then(Value::as_str)
                    .map(str::to_owned),
                host: req_val
                    .get("host")
                    .and_then(Value::as_str)
                    .map(str::to_owned),
                session_id: req_val
                    .get("session_id")
                    .and_then(Value::as_str)
                    .map(str::to_owned),
                package_name: req_val
                    .get("package_name")
                    .and_then(Value::as_str)
                    .map(str::to_owned),
                updated_ms: 0,
            };
            match continuity.upsert_presence(presence, now_epoch_ms()) {
                Ok(stored) => {
                    let body = serde_json::to_vec(&json!({ "ok": true, "device": stored }))?;
                    write_http_response(
                        &mut client,
                        "200 OK",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                Err(err) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                    write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
            }
        }
        MeshRoute::ContinuityClipboardGet => {
            let body = serde_json::to_vec(&continuity.clipboard_json())?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &body,
                send_body,
            )
            .await?;
        }
        MeshRoute::ContinuityClipboardPost => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_CONTINUITY_CLIPBOARD_JSON_BODY_BYTES,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized clipboard body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some(text) = req_val.get("text").and_then(Value::as_str) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing string field 'text'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            if text.is_empty() || text.len() > MAX_CONTINUITY_CLIPBOARD_BYTES {
                let body = serde_json::to_vec(&json!({
                    "ok": false,
                    "error": format!(
                        "clipboard text must be 1..={MAX_CONTINUITY_CLIPBOARD_BYTES} bytes"
                    )
                }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let source = req_val
                .get("source")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| {
                    if parsed
                        .rex_client
                        .as_deref()
                        .is_some_and(|v| v.trim().eq_ignore_ascii_case("rex-bridge"))
                    {
                        "comet"
                    } else {
                        "cockpit"
                    }
                });
            let mime = req_val
                .get("mime")
                .and_then(Value::as_str)
                .unwrap_or("text/plain");
            let is_otp = req_val
                .get("is_otp")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            let now_ms = now_epoch_ms();
            let entry = continuity
                .push_clipboard(source, mime, text, is_otp, now_ms)
                .expect("non-empty text");
            {
                let mut guard = clipboard_state.lock().await;
                guard.set(entry.text.clone(), now_ms);
            }
            #[cfg(not(test))]
            if detect_wm_backend() != WmBackend::None && !entry.text.is_empty() {
                let copy_text = entry.text.clone();
                tokio::spawn(async move {
                    let _ = copy_to_clipboard(&copy_text).await;
                });
            }
            let body = serde_json::to_vec(&json!({ "ok": true, "entry": entry }))?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &body,
                send_body,
            )
            .await?;
        }
        MeshRoute::ContinuityNotificationsPost => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_CONTINUITY_JSON_BODY_BYTES,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized notifications body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let device_id = req_val
                .get("device_id")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .unwrap_or("comet");
            let Some(arr) = req_val.get("notifications").and_then(Value::as_array) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing array field 'notifications'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let now_ms = now_epoch_ms();
            let mut parsed_notifs = Vec::with_capacity(arr.len());
            for item in arr {
                let Some(key) = item.get("key").and_then(Value::as_str) else {
                    continue;
                };
                parsed_notifs.push(MirroredNotification {
                    key: key.to_owned(),
                    device_id: item
                        .get("device_id")
                        .and_then(Value::as_str)
                        .unwrap_or(device_id)
                        .to_owned(),
                    package_name: item
                        .get("package_name")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_owned(),
                    app_label: item
                        .get("app_label")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_owned(),
                    title: item
                        .get("title")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_owned(),
                    text: item
                        .get("text")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_owned(),
                    otp_code: item
                        .get("otp_code")
                        .and_then(Value::as_str)
                        .map(str::to_owned),
                    can_reply: item
                        .get("can_reply")
                        .and_then(Value::as_bool)
                        .unwrap_or(false),
                    ts_ms: item
                        .get("ts_ms")
                        .and_then(Value::as_u64)
                        .unwrap_or(now_ms),
                });
            }
            match continuity.replace_device_notifications(device_id, parsed_notifs, now_ms) {
                Ok(outcome) => {
                    if let Some(latest_otp) = outcome.new_otp_codes.last() {
                        let mut guard = clipboard_state.lock().await;
                        guard.set(latest_otp.clone(), now_ms);
                    }
                    let body = serde_json::to_vec(&json!({
                        "ok": true,
                        "count": outcome.stored_count,
                        "new_otps": outcome.new_otp_codes,
                    }))?;
                    write_http_response(
                        &mut client,
                        "200 OK",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                Err(err) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                    write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
            }
        }
        MeshRoute::ContinuityNotifReplyPost => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_ACTION_BODY_BYTES,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized reply body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let device_id = req_val
                .get("device_id")
                .and_then(Value::as_str)
                .unwrap_or("comet");
            let (Some(notif_key), Some(text)) = (
                req_val.get("notif_key").and_then(Value::as_str),
                req_val.get("text").and_then(Value::as_str),
            ) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing 'notif_key' or 'text'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            match continuity.enqueue_reply(device_id, notif_key, text, now_epoch_ms()) {
                Ok(reply) => {
                    let body = serde_json::to_vec(&json!({ "ok": true, "reply": reply }))?;
                    write_http_response(
                        &mut client,
                        "200 OK",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                Err(err) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                    write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
            }
        }
        MeshRoute::ContinuityNotifReplyAckPost => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_ACTION_BODY_BYTES,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized ack body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some(reply_id) = req_val.get("reply_id").and_then(Value::as_str) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing string field 'reply_id'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let removed = continuity.ack_reply(reply_id, now_epoch_ms());
            let body = serde_json::to_vec(&json!({ "ok": true, "removed": removed }))?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &body,
                send_body,
            )
            .await?;
        }
        MeshRoute::ContinuityDropPost => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body_with_timeout(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_CONTINUITY_DROP_JSON_BODY_BYTES,
                DROP_BODY_TIMEOUT,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized drop body (max 16 MiB decoded)" }),
                )?;
                write_http_response(
                    &mut client,
                    "413 Payload Too Large",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some(filename) = req_val.get("filename").and_then(Value::as_str) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing string field 'filename'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some(b64) = req_val
                .get("data_base64")
                .or_else(|| req_val.get("content_base64"))
                .and_then(Value::as_str)
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing string field 'data_base64'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(decoded) = base64::engine::general_purpose::STANDARD.decode(b64.trim()) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid base64 payload" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            if decoded.len() > MAX_FILE_DROP_BYTES {
                let body = serde_json::to_vec(&json!({
                    "ok": false,
                    "error": "decoded file exceeds 16 MiB limit"
                }))?;
                write_http_response(
                    &mut client,
                    "413 Payload Too Large",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let from_device = req_val
                .get("from_device")
                .and_then(Value::as_str)
                .unwrap_or("unknown")
                .to_owned();
            let target_device = req_val
                .get("target_device")
                .and_then(Value::as_str)
                .unwrap_or("desktop")
                .to_owned();
            let mime = req_val
                .get("mime")
                .and_then(Value::as_str)
                .unwrap_or("application/octet-stream")
                .to_owned();
            let fname_owned = filename.to_owned();
            let now_ms = now_epoch_ms();
            let store_clone = Arc::clone(&continuity);
            let store_res = tokio::task::spawn_blocking(move || {
                store_clone.store_file_drop(
                    &from_device,
                    &target_device,
                    &fname_owned,
                    &mime,
                    &decoded,
                    now_ms,
                )
            })
            .await;

            match store_res {
                Ok(Ok(drop_rec)) => {
                    if let Some(ref saved) = drop_rec.saved_path {
                        {
                            let mut guard = clipboard_state.lock().await;
                            guard.set(saved.clone(), now_ms);
                        }
                        drop_notify(&drop_rec);
                    }
                    let body = serde_json::to_vec(&json!({ "ok": true, "drop": drop_rec }))?;
                    write_http_response(
                        &mut client,
                        "200 OK",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                Ok(Err(err)) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                    write_http_response(
                        &mut client,
                        "500 Internal Server Error",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                Err(err) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err}") }))?;
                    write_http_response(
                        &mut client,
                        "500 Internal Server Error",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
            }
        }
        MeshRoute::ContinuityDropFileGet(path_drop_id) => {
            let params = parse_query_params(&parsed.target);
            let drop_id_owned = path_drop_id.or_else(|| {
                params
                    .get("id")
                    .map(String::as_str)
                    .filter(|s| !s.is_empty())
                    .map(str::to_owned)
            });
            let Some(id_owned) = drop_id_owned else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing query param 'id'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let store_clone = Arc::clone(&continuity);
            let file_res =
                tokio::task::spawn_blocking(move || store_clone.read_drop_file(&id_owned)).await;
            match file_res {
                Ok(Some((fname, mime, bytes))) => {
                    write_download_response(&mut client, &mime, &fname, &bytes, send_body).await?;
                }
                _ => {
                    let body = serde_json::to_vec(
                        &json!({ "ok": false, "error": "drop file not found" }),
                    )?;
                    write_http_response(
                        &mut client,
                        "404 Not Found",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
            }
        }
        MeshRoute::ContinuityDropAckPost => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_ACTION_BODY_BYTES,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized ack body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some(drop_id) = req_val
                .get("drop_id")
                .or_else(|| req_val.get("id"))
                .and_then(Value::as_str)
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing string field 'drop_id'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let removed = continuity.ack_drop(drop_id, now_epoch_ms());
            let body = serde_json::to_vec(&json!({ "ok": true, "removed": removed }))?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &body,
                send_body,
            )
            .await?;
        }
        MeshRoute::Manifest => {
            let json = serde_json::to_vec_pretty(&render_manifest_json(&hostname))?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/manifest+json; charset=utf-8",
                &json,
                send_body,
            )
            .await?;
        }
        MeshRoute::Icon => {
            write_http_response(
                &mut client,
                "200 OK",
                "image/svg+xml; charset=utf-8",
                COCKPIT_ICON_SVG.as_bytes(),
                send_body,
            )
            .await?;
        }
        MeshRoute::ServiceWorker => {
            write_http_response(
                &mut client,
                "200 OK",
                "application/javascript; charset=utf-8",
                COCKPIT_SERVICE_WORKER_JS.as_bytes(),
                send_body,
            )
            .await?;
        }
        MeshRoute::ActionBeam => {
            if !validate_action_post(&parsed) {
                let body = serde_json::to_vec(&json!({
                    "ok": false,
                    "error": "CSRF validation failed (require matching Origin and X-Rex-Cockpit: 1)"
                }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let body_bytes = match read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_ACTION_BODY_BYTES,
            )
            .await
            {
                Ok(b) => b,
                Err(err) => {
                    let body = serde_json::to_vec(&json!({
                        "ok": false,
                        "error": format!("{err:#}")
                    }))?;
                    write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                    return Ok(());
                }
            };
            let req_val: Value = match serde_json::from_slice(&body_bytes) {
                Ok(v) => v,
                Err(_) => {
                    let body = serde_json::to_vec(&json!({
                        "ok": false,
                        "error": "invalid JSON body"
                    }))?;
                    write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                    return Ok(());
                }
            };
            let Some(host_req) = req_val.get("host").and_then(Value::as_str) else {
                let body = serde_json::to_vec(&json!({
                    "ok": false,
                    "error": "missing string field 'host'"
                }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some(sess_req) = req_val.get("session").and_then(Value::as_str) else {
                let body = serde_json::to_vec(&json!({
                    "ok": false,
                    "error": "missing string field 'session'"
                }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some((matched_host, matched_sess)) =
                find_reachable_session(&hosts, host_req, sess_req, &hostname)
            else {
                let body = serde_json::to_vec(&json!({
                    "ok": false,
                    "error": "session not found in reachable fleet"
                }))?;
                write_http_response(
                    &mut client,
                    "404 Not Found",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let action = MeshAction::Beam {
                host: matched_host.name.clone(),
                session_id: matched_sess.id.clone(),
            };
            if let Err(err) = action_executor(action) {
                let body = serde_json::to_vec(&json!({
                    "ok": false,
                    "error": format!("{err:#}")
                }))?;
                write_http_response(
                    &mut client,
                    "500 Internal Server Error",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let body = serde_json::to_vec(&json!({
                "ok": true,
                "action": "beam",
                "host": matched_host.name,
                "session_id": matched_sess.id,
                "session_label": matched_sess.label,
            }))?;
            write_http_response(
                &mut client,
                "202 Accepted",
                "application/json; charset=utf-8",
                &body,
                send_body,
            )
            .await?;
        }
        MeshRoute::ActionDisownAll => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let _ = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_ACTION_BODY_BYTES,
            )
            .await;
            let disowned = disown_executor();
            let body = serde_json::to_vec(&json!({
                "ok": true,
                "disowned": disowned,
            }))?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &body,
                send_body,
            )
            .await?;
        }
        MeshRoute::ActionDeskSave | MeshRoute::ActionDeskRestore => {
            if !validate_action_post(&parsed) {
                let body = serde_json::to_vec(&json!({
                    "ok": false,
                    "error": "CSRF validation failed (require matching Origin and X-Rex-Cockpit: 1)"
                }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let (action_name, action) = if route == MeshRoute::ActionDeskSave {
                ("desk-save", MeshAction::DeskSave)
            } else {
                ("desk-restore", MeshAction::DeskRestore)
            };
            if let Err(err) = action_executor(action) {
                let body = serde_json::to_vec(&json!({
                    "ok": false,
                    "error": format!("{err:#}")
                }))?;
                write_http_response(
                    &mut client,
                    "500 Internal Server Error",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let body = serde_json::to_vec(&json!({
                "ok": true,
                "action": action_name,
            }))?;
            write_http_response(
                &mut client,
                "202 Accepted",
                "application/json; charset=utf-8",
                &body,
                send_body,
            )
            .await?;
        }
        MeshRoute::ActionInput => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                16 * 1024,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let text_req = req_val.get("text").and_then(Value::as_str);
            let explicit_action = req_val.get("action").and_then(Value::as_str);
            let (Some(host_req), Some(sess_req)) = (
                req_val.get("host").and_then(Value::as_str),
                req_val.get("session").and_then(Value::as_str),
            ) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing host or session" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let (action_req, effective_text, press_enter) = match explicit_action {
                Some(act) => (
                    act,
                    text_req,
                    req_val
                        .get("enter")
                        .and_then(Value::as_bool)
                        .unwrap_or(true),
                ),
                None => match text_req {
                    Some("\x03") => ("interrupt", None, false),
                    Some(raw_text) => {
                        let default_enter = !raw_text.ends_with('\r');
                        let enter = req_val
                            .get("enter")
                            .and_then(Value::as_bool)
                            .unwrap_or(default_enter);
                        ("text", Some(raw_text), enter)
                    }
                    None => {
                        let body = serde_json::to_vec(
                            &json!({ "ok": false, "error": "missing host, session, or action" }),
                        )?;
                        write_http_response(
                            &mut client,
                            "400 Bad Request",
                            "application/json; charset=utf-8",
                            &body,
                            send_body,
                        )
                        .await?;
                        return Ok(());
                    }
                },
            };
            let Some((matched_host, matched_sess)) =
                find_reachable_session(&hosts, host_req, sess_req, &hostname)
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "session not found in reachable fleet" }),
                )?;
                write_http_response(
                    &mut client,
                    "404 Not Found",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            if let Err(err) =
                cockpit_rpc::resolve_input_payload(action_req, effective_text, press_enter)
            {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            match cockpit_rpc::send_session_input(
                &matched_host.name,
                &matched_sess.id,
                action_req,
                effective_text,
                press_enter,
            )
            .await
            {
                Ok(res) => {
                    let body = serde_json::to_vec(&res)?;
                    write_http_response(
                        &mut client,
                        "200 OK",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                Err(err) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                    write_http_response(
                        &mut client,
                        "502 Bad Gateway",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
            }
        }
        MeshRoute::ActionUpload => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_UPLOAD_JSON_BODY_BYTES,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized upload body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let (Some(host_req), Some(sess_req), Some(filename), Some(b64)) = (
                req_val.get("host").and_then(Value::as_str),
                req_val.get("session").and_then(Value::as_str),
                req_val.get("filename").and_then(Value::as_str),
                req_val
                    .get("data_base64")
                    .or_else(|| req_val.get("content_base64"))
                    .and_then(Value::as_str),
            ) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing host, session, filename, or data_base64" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some((matched_host, matched_sess)) =
                find_reachable_session(&hosts, host_req, sess_req, &hostname)
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "session not found in reachable fleet" }),
                )?;
                write_http_response(
                    &mut client,
                    "404 Not Found",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(decoded) = base64::engine::general_purpose::STANDARD.decode(b64.trim()) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid base64 payload" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let paste_path = req_val
                .get("paste_path")
                .and_then(Value::as_bool)
                .unwrap_or(true);
            match cockpit_rpc::upload_file_to_session(
                &matched_host.name,
                &matched_sess.id,
                filename,
                &decoded,
                paste_path,
            )
            .await
            {
                Ok(res) => {
                    let body = serde_json::to_vec(&res)?;
                    write_http_response(
                        &mut client,
                        "200 OK",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                Err(err) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                    write_http_response(
                        &mut client,
                        "502 Bad Gateway",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
            }
        }
        MeshRoute::ActionKilnAnswer => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                16 * 1024,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let (Some(decision_id), Some(text)) = (
                req_val
                    .get("decision_id")
                    .or_else(|| req_val.get("decision"))
                    .and_then(Value::as_str),
                req_val
                    .get("text")
                    .or_else(|| req_val.get("answer"))
                    .and_then(Value::as_str),
            ) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing decision_id or text" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            if let Err(err) = cockpit_rpc::validate_decision_id(decision_id) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            match cockpit_rpc::answer_kiln_decision(
                configured_kiln_url().as_deref(),
                decision_id,
                text,
            )
            .await
            {
                Ok(res) => {
                    let body = serde_json::to_vec(&res)?;
                    write_http_response(
                        &mut client,
                        "200 OK",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                Err(err) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                    write_http_response(
                        &mut client,
                        "502 Bad Gateway",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
            }
        }
        MeshRoute::ActionSpawn => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                16 * 1024,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some(agent) = req_val.get("agent").and_then(Value::as_str) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing string field 'agent'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            if let Err(err) = cockpit_rpc::resolve_agent_argv(agent) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let host = req_val.get("host").and_then(Value::as_str);
            let cwd = req_val
                .get("cwd")
                .or_else(|| req_val.get("repo"))
                .and_then(Value::as_str);
            let label = req_val.get("label").and_then(Value::as_str);
            let prompt = req_val.get("prompt").and_then(Value::as_str);
            match cockpit_rpc::spawn_liquid_session(host, agent, cwd, label, prompt).await {
                Ok(res) => {
                    let body = serde_json::to_vec(&res)?;
                    write_http_response(
                        &mut client,
                        "201 Created",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                Err(err) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                    write_http_response(
                        &mut client,
                        "502 Bad Gateway",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
            }
        }
        MeshRoute::ActionTeleport => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_ACTION_BODY_BYTES,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let (Some(src_host), Some(sess_req), Some(target_host)) = (
                req_val.get("source_host").and_then(Value::as_str),
                req_val.get("session").and_then(Value::as_str),
                req_val.get("target_host").and_then(Value::as_str),
            ) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing source_host, session, or target_host" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some((matched_host, matched_sess)) =
                find_reachable_session(&hosts, src_host, sess_req, &hostname)
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "source session not found in reachable fleet" }),
                )?;
                write_http_response(
                    &mut client,
                    "404 Not Found",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let target_reachable = target_host == "local"
                || target_host.eq_ignore_ascii_case(&hostname)
                || hosts
                    .iter()
                    .any(|h| h.reachable && host_matches_slug(h, target_host, &hostname));
            if !target_reachable {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "target host is not reachable" }),
                )?;
                write_http_response(
                    &mut client,
                    "404 Not Found",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            match cockpit_rpc::teleport_session(&matched_host.name, &matched_sess.id, target_host)
                .await
            {
                Ok(res) => {
                    let body = serde_json::to_vec(&res)?;
                    write_http_response(
                        &mut client,
                        "201 Created",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                Err(err) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                    write_http_response(
                        &mut client,
                        "502 Bad Gateway",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
            }
        }
        MeshRoute::ActionTranscribe => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Some(speaches_url) = configured_speaches_url() else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "REX_NIRI_SPEACHES_URL not configured" }),
                )?;
                write_http_response(
                    &mut client,
                    "501 Not Implemented",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_UPLOAD_JSON_BODY_BYTES,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized audio body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let raw_ct = parsed
                .content_type
                .as_deref()
                .map(|ct| {
                    ct.split(';')
                        .next()
                        .unwrap_or("")
                        .trim()
                        .to_ascii_lowercase()
                })
                .unwrap_or_default();
            let is_raw_audio = raw_ct.starts_with("audio/") || raw_ct == "application/octet-stream";

            let (audio, filename, content_type) = if is_raw_audio {
                if body_bytes.is_empty() {
                    let body = serde_json::to_vec(
                        &json!({ "ok": false, "error": "empty audio payload" }),
                    )?;
                    write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                    return Ok(());
                }
                let fname = match raw_ct.as_str() {
                    "audio/mp4" | "audio/m4a" | "audio/x-m4a" | "audio/aac" => "voice.m4a",
                    "audio/ogg" => "voice.ogg",
                    "audio/wav" | "audio/x-wav" => "voice.wav",
                    "audio/mpeg" => "voice.mp3",
                    "audio/webm" => "voice.webm",
                    _ => "voice.bin",
                };
                (body_bytes, fname.to_owned(), raw_ct)
            } else {
                let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                    write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                    return Ok(());
                };
                let Some(b64) = req_val.get("audio_base64").and_then(Value::as_str) else {
                    let body = serde_json::to_vec(
                        &json!({ "ok": false, "error": "missing audio_base64" }),
                    )?;
                    write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                    return Ok(());
                };
                let Ok(decoded) = base64::engine::general_purpose::STANDARD.decode(b64.trim())
                else {
                    let body = serde_json::to_vec(
                        &json!({ "ok": false, "error": "invalid base64 audio" }),
                    )?;
                    write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                    return Ok(());
                };
                let fname = req_val
                    .get("filename")
                    .and_then(Value::as_str)
                    .unwrap_or("voice.webm")
                    .to_owned();
                let ct = req_val
                    .get("content_type")
                    .and_then(Value::as_str)
                    .unwrap_or("audio/webm")
                    .to_owned();
                (decoded, fname, ct)
            };
            let model = configured_speaches_model();
            match cockpit_rpc::transcribe_audio_via_speaches(
                &speaches_url,
                &model,
                &filename,
                &content_type,
                &audio,
            )
            .await
            {
                Ok(text) => {
                    let body = serde_json::to_vec(&json!({ "ok": true, "text": text }))?;
                    write_http_response(
                        &mut client,
                        "200 OK",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                Err(err) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                    write_http_response(
                        &mut client,
                        "502 Bad Gateway",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
            }
        }
        MeshRoute::ActionTheme => {
            if !validate_action_post(&parsed) {
                let body = serde_json::to_vec(&json!({
                    "ok": false,
                    "error": "CSRF validation failed (require matching Origin and X-Rex-Cockpit: 1)"
                }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let body_bytes = match read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                MAX_ACTION_BODY_BYTES,
            )
            .await
            {
                Ok(b) => b,
                Err(err) => {
                    let body = serde_json::to_vec(&json!({
                        "ok": false,
                        "error": format!("{err:#}")
                    }))?;
                    write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                    return Ok(());
                }
            };
            let req_val: Value = match serde_json::from_slice(&body_bytes) {
                Ok(v) => v,
                Err(_) => {
                    let body = serde_json::to_vec(&json!({
                        "ok": false,
                        "error": "invalid JSON body"
                    }))?;
                    write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                    return Ok(());
                }
            };
            let next_state = {
                let _guard = theme_lock.lock().await;
                let current = theme_config.load_state();
                let next = match theme_sync::parse_and_apply_theme_update(
                    &current,
                    &req_val,
                    theme_sync::now_epoch_secs(),
                ) {
                    Ok(state) => state,
                    Err(err) => {
                        let body = serde_json::to_vec(&json!({
                            "ok": false,
                            "error": format!("{err:#}")
                        }))?;
                        write_http_response(
                            &mut client,
                            "400 Bad Request",
                            "application/json; charset=utf-8",
                            &body,
                            send_body,
                        )
                        .await?;
                        return Ok(());
                    }
                };
                if let Err(err) = theme_config.save_state(&next) {
                    let body = serde_json::to_vec(&json!({
                        "ok": false,
                        "error": format!("{err:#}")
                    }))?;
                    write_http_response(
                        &mut client,
                        "500 Internal Server Error",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                    return Ok(());
                }
                next
            };
            if let Err(err) = theme_config.spawn_apply_if_needed(&next_state) {
                eprintln!("rex-niri theme-sync apply spawn error: {err:#}");
            }
            let _ = theme_tx.send(next_state.clone());
            let body = serde_json::to_vec(&json!({
                "ok": true,
                "theme": next_state,
            }))?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &body,
                send_body,
            )
            .await?;
        }
        MeshRoute::ActionVoiceDispatch => {
            if !validate_action_post(&parsed) {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "CSRF validation failed" }))?;
                write_http_response(
                    &mut client,
                    "403 Forbidden",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            }
            let Ok(body_bytes) = read_bounded_request_body(
                &mut client,
                &buf[head_end..],
                parsed.content_length,
                16 * 1024,
            )
            .await
            else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "invalid or oversized body" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Ok(req_val) = serde_json::from_slice::<Value>(&body_bytes) else {
                let body =
                    serde_json::to_vec(&json!({ "ok": false, "error": "invalid JSON body" }))?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let Some(raw_text) = req_val.get("text").and_then(Value::as_str) else {
                let body = serde_json::to_vec(
                    &json!({ "ok": false, "error": "missing string field 'text'" }),
                )?;
                write_http_response(
                    &mut client,
                    "400 Bad Request",
                    "application/json; charset=utf-8",
                    &body,
                    send_body,
                )
                .await?;
                return Ok(());
            };
            let cmd = match cockpit_rpc::parse_voice_command(raw_text) {
                Ok(c) => c,
                Err(err) => {
                    let body =
                        serde_json::to_vec(&json!({ "ok": false, "error": format!("{err:#}") }))?;
                    write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                    return Ok(());
                }
            };

            match cmd {
                cockpit_rpc::VoiceCommand::Disown => {
                    let disowned = disown_executor();
                    let body = serde_json::to_vec(&json!({
                        "ok": true,
                        "intent": "disown",
                        "disowned": disowned,
                        "summary": format!("Disowned {disowned} desktop tile(s)"),
                    }))?;
                    write_http_response(
                        &mut client,
                        "200 OK",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                cockpit_rpc::VoiceCommand::Beam { target } => {
                    let Some((matched_host, matched_sess)) =
                        cockpit_rpc::select_voice_target_session(
                            &hosts,
                            target.as_deref(),
                            cockpit_rpc::VoiceTargetMode::AttentionOrAny,
                            &hostname,
                        )
                    else {
                        let body = serde_json::to_vec(&json!({
                            "ok": false,
                            "error": "no matching session to beam"
                        }))?;
                        write_http_response(
                            &mut client,
                            "404 Not Found",
                            "application/json; charset=utf-8",
                            &body,
                            send_body,
                        )
                        .await?;
                        return Ok(());
                    };
                    let action = MeshAction::Beam {
                        host: matched_host.name.clone(),
                        session_id: matched_sess.id.clone(),
                    };
                    if let Err(err) = action_executor(action) {
                        let body = serde_json::to_vec(
                            &json!({ "ok": false, "error": format!("{err:#}") }),
                        )?;
                        write_http_response(
                            &mut client,
                            "500 Internal Server Error",
                            "application/json; charset=utf-8",
                            &body,
                            send_body,
                        )
                        .await?;
                        return Ok(());
                    }
                    let body = serde_json::to_vec(&json!({
                        "ok": true,
                        "intent": "beam",
                        "host": matched_host.name,
                        "session_id": matched_sess.id,
                        "session_label": matched_sess.label,
                        "summary": format!("Beamed {}/{} to desk", matched_host.name, matched_sess.label),
                    }))?;
                    write_http_response(
                        &mut client,
                        "200 OK",
                        "application/json; charset=utf-8",
                        &body,
                        send_body,
                    )
                    .await?;
                }
                cockpit_rpc::VoiceCommand::Spawn { agent, repo, host } => {
                    let (cwd, label) = cockpit_rpc::resolve_voice_spawn_repo_cwd(
                        repo.as_deref(),
                        host.as_deref(),
                        &hostname,
                    );
                    match cockpit_rpc::spawn_liquid_session(
                        host.as_deref(),
                        &agent,
                        cwd.as_deref(),
                        label.as_deref(),
                        None,
                    )
                    .await
                    {
                        Ok(mut res) => {
                            res["intent"] = json!("spawn");
                            let target_h = res
                                .get("host")
                                .and_then(Value::as_str)
                                .unwrap_or("local")
                                .to_owned();
                            res["summary"] = json!(format!("Spawned {agent} on {target_h}"));
                            let body = serde_json::to_vec(&res)?;
                            write_http_response(
                                &mut client,
                                "200 OK",
                                "application/json; charset=utf-8",
                                &body,
                                send_body,
                            )
                            .await?;
                        }
                        Err(err) => {
                            let body = serde_json::to_vec(
                                &json!({ "ok": false, "error": format!("{err:#}") }),
                            )?;
                            write_http_response(
                                &mut client,
                                "502 Bad Gateway",
                                "application/json; charset=utf-8",
                                &body,
                                send_body,
                            )
                            .await?;
                        }
                    }
                }
                cockpit_rpc::VoiceCommand::Approve { target } => {
                    let Some((matched_host, matched_sess)) =
                        cockpit_rpc::select_voice_target_session(
                            &hosts,
                            target.as_deref(),
                            cockpit_rpc::VoiceTargetMode::BlockedOrError,
                            &hostname,
                        )
                    else {
                        let body = serde_json::to_vec(&json!({
                            "ok": false,
                            "error": "no matching blocked or error session to approve"
                        }))?;
                        write_http_response(
                            &mut client,
                            "404 Not Found",
                            "application/json; charset=utf-8",
                            &body,
                            send_body,
                        )
                        .await?;
                        return Ok(());
                    };
                    match cockpit_rpc::send_session_input(
                        &matched_host.name,
                        &matched_sess.id,
                        "approve",
                        None,
                        true,
                    )
                    .await
                    {
                        Ok(mut res) => {
                            res["intent"] = json!("approve");
                            res["session_label"] = json!(matched_sess.label);
                            res["summary"] = json!(format!(
                                "Approved {}/{}",
                                matched_host.name, matched_sess.label
                            ));
                            let body = serde_json::to_vec(&res)?;
                            write_http_response(
                                &mut client,
                                "200 OK",
                                "application/json; charset=utf-8",
                                &body,
                                send_body,
                            )
                            .await?;
                        }
                        Err(err) => {
                            let body = serde_json::to_vec(
                                &json!({ "ok": false, "error": format!("{err:#}") }),
                            )?;
                            write_http_response(
                                &mut client,
                                "502 Bad Gateway",
                                "application/json; charset=utf-8",
                                &body,
                                send_body,
                            )
                            .await?;
                        }
                    }
                }
                cockpit_rpc::VoiceCommand::Deny { target } => {
                    let Some((matched_host, matched_sess)) =
                        cockpit_rpc::select_voice_target_session(
                            &hosts,
                            target.as_deref(),
                            cockpit_rpc::VoiceTargetMode::BlockedOrError,
                            &hostname,
                        )
                    else {
                        let body = serde_json::to_vec(&json!({
                            "ok": false,
                            "error": "no matching blocked or error session to deny"
                        }))?;
                        write_http_response(
                            &mut client,
                            "404 Not Found",
                            "application/json; charset=utf-8",
                            &body,
                            send_body,
                        )
                        .await?;
                        return Ok(());
                    };
                    match cockpit_rpc::send_session_input(
                        &matched_host.name,
                        &matched_sess.id,
                        "deny",
                        None,
                        true,
                    )
                    .await
                    {
                        Ok(mut res) => {
                            res["intent"] = json!("deny");
                            res["session_label"] = json!(matched_sess.label);
                            res["summary"] = json!(format!(
                                "Denied {}/{}",
                                matched_host.name, matched_sess.label
                            ));
                            let body = serde_json::to_vec(&res)?;
                            write_http_response(
                                &mut client,
                                "200 OK",
                                "application/json; charset=utf-8",
                                &body,
                                send_body,
                            )
                            .await?;
                        }
                        Err(err) => {
                            let body = serde_json::to_vec(
                                &json!({ "ok": false, "error": format!("{err:#}") }),
                            )?;
                            write_http_response(
                                &mut client,
                                "502 Bad Gateway",
                                "application/json; charset=utf-8",
                                &body,
                                send_body,
                            )
                            .await?;
                        }
                    }
                }
                cockpit_rpc::VoiceCommand::Interrupt { target } => {
                    let Some((matched_host, matched_sess)) =
                        cockpit_rpc::select_voice_target_session(
                            &hosts,
                            target.as_deref(),
                            cockpit_rpc::VoiceTargetMode::Interruptible,
                            &hostname,
                        )
                    else {
                        let body = serde_json::to_vec(&json!({
                            "ok": false,
                            "error": "no matching active session to interrupt"
                        }))?;
                        write_http_response(
                            &mut client,
                            "404 Not Found",
                            "application/json; charset=utf-8",
                            &body,
                            send_body,
                        )
                        .await?;
                        return Ok(());
                    };
                    match cockpit_rpc::send_session_input(
                        &matched_host.name,
                        &matched_sess.id,
                        "interrupt",
                        None,
                        false,
                    )
                    .await
                    {
                        Ok(mut res) => {
                            res["intent"] = json!("interrupt");
                            res["session_label"] = json!(matched_sess.label);
                            res["summary"] = json!(format!(
                                "Interrupted {}/{}",
                                matched_host.name, matched_sess.label
                            ));
                            let body = serde_json::to_vec(&res)?;
                            write_http_response(
                                &mut client,
                                "200 OK",
                                "application/json; charset=utf-8",
                                &body,
                                send_body,
                            )
                            .await?;
                        }
                        Err(err) => {
                            let body = serde_json::to_vec(
                                &json!({ "ok": false, "error": format!("{err:#}") }),
                            )?;
                            write_http_response(
                                &mut client,
                                "502 Bad Gateway",
                                "application/json; charset=utf-8",
                                &body,
                                send_body,
                            )
                            .await?;
                        }
                    }
                }
                cockpit_rpc::VoiceCommand::Tell { target, message } => {
                    let Some((matched_host, matched_sess)) =
                        cockpit_rpc::select_voice_target_session(
                            &hosts,
                            Some(&target),
                            cockpit_rpc::VoiceTargetMode::NamedOnly,
                            &hostname,
                        )
                    else {
                        let body = serde_json::to_vec(&json!({
                            "ok": false,
                            "error": format!("session {target:?} not found in reachable fleet")
                        }))?;
                        write_http_response(
                            &mut client,
                            "404 Not Found",
                            "application/json; charset=utf-8",
                            &body,
                            send_body,
                        )
                        .await?;
                        return Ok(());
                    };
                    match cockpit_rpc::send_session_input(
                        &matched_host.name,
                        &matched_sess.id,
                        "text",
                        Some(&message),
                        true,
                    )
                    .await
                    {
                        Ok(mut res) => {
                            res["intent"] = json!("tell");
                            res["session_label"] = json!(matched_sess.label);
                            res["summary"] = json!(format!(
                                "Sent message to {}/{}",
                                matched_host.name, matched_sess.label
                            ));
                            let body = serde_json::to_vec(&res)?;
                            write_http_response(
                                &mut client,
                                "200 OK",
                                "application/json; charset=utf-8",
                                &body,
                                send_body,
                            )
                            .await?;
                        }
                        Err(err) => {
                            let body = serde_json::to_vec(
                                &json!({ "ok": false, "error": format!("{err:#}") }),
                            )?;
                            write_http_response(
                                &mut client,
                                "502 Bad Gateway",
                                "application/json; charset=utf-8",
                                &body,
                                send_body,
                            )
                            .await?;
                        }
                    }
                }
                cockpit_rpc::VoiceCommand::FallbackInput { text } => {
                    let Some((matched_host, matched_sess)) =
                        cockpit_rpc::select_voice_target_session(
                            &hosts,
                            None,
                            cockpit_rpc::VoiceTargetMode::BlockedOnly,
                            &hostname,
                        )
                    else {
                        let body = serde_json::to_vec(&json!({
                            "ok": false,
                            "error": "no blocked session; prefix with 'tell <session> ...' or 'spawn ...'"
                        }))?;
                        write_http_response(
                            &mut client,
                            "404 Not Found",
                            "application/json; charset=utf-8",
                            &body,
                            send_body,
                        )
                        .await?;
                        return Ok(());
                    };
                    match cockpit_rpc::send_session_input(
                        &matched_host.name,
                        &matched_sess.id,
                        "text",
                        Some(&text),
                        true,
                    )
                    .await
                    {
                        Ok(mut res) => {
                            res["intent"] = json!("fallback");
                            res["session_label"] = json!(matched_sess.label);
                            res["summary"] = json!(format!(
                                "Sent instruction to {}/{}",
                                matched_host.name, matched_sess.label
                            ));
                            let body = serde_json::to_vec(&res)?;
                            write_http_response(
                                &mut client,
                                "200 OK",
                                "application/json; charset=utf-8",
                                &body,
                                send_body,
                            )
                            .await?;
                        }
                        Err(err) => {
                            let body = serde_json::to_vec(
                                &json!({ "ok": false, "error": format!("{err:#}") }),
                            )?;
                            write_http_response(
                                &mut client,
                                "502 Bad Gateway",
                                "application/json; charset=utf-8",
                                &body,
                                send_body,
                            )
                            .await?;
                        }
                    }
                }
            }
        }
        MeshRoute::Redirect(location) => {
            write_redirect_response(&mut client, &location, send_body).await?;
        }
        MeshRoute::NotFound => {
            let msg = "404 Not Found — port or host is not active in Rex fleet\n";
            write_http_response(
                &mut client,
                "404 Not Found",
                "text/plain; charset=utf-8",
                msg.as_bytes(),
                send_body,
            )
            .await?;
        }
        MeshRoute::Proxy(target) => {
            let (mut upstream, _tunnel_guard) =
                match connect_mesh_target(&target, &tunnel_pool).await {
                    Ok(pair) => pair,
                    Err(err) => {
                        let msg = format!("502 Bad Gateway: {err:#}\n");
                        let _ = write_http_response(
                            &mut client,
                            "502 Bad Gateway",
                            "text/plain; charset=utf-8",
                            msg.as_bytes(),
                            send_body,
                        )
                        .await;
                        return Ok(());
                    }
                };

            upstream.write_all(&buf).await?;
            upstream.flush().await?;
            let _ = tokio::io::copy_bidirectional(&mut client, &mut upstream).await;
            touch_tunnel_last_used(&tunnel_pool, &target).await;
        }
        MeshRoute::PathProxy {
            target,
            prefix,
            upstream_target,
        } => {
            let (rewritten_req_head, is_upgrade_req) = match rewrite_path_proxy_request_head(
                &buf[..head_end],
                &upstream_target,
                target.port,
                &prefix,
                parsed.host.as_deref(),
            ) {
                Ok(res) => res,
                Err(err) => {
                    let msg = format!("Bad Request: {err}\n");
                    let _ = write_http_response(
                        &mut client,
                        "400 Bad Request",
                        "text/plain; charset=utf-8",
                        msg.as_bytes(),
                        send_body,
                    )
                    .await;
                    return Ok(());
                }
            };

            let (upstream, _tunnel_guard) = match connect_mesh_target(&target, &tunnel_pool).await {
                Ok(pair) => pair,
                Err(err) => {
                    let msg = format!("502 Bad Gateway: {err:#}\n");
                    let _ = write_http_response(
                        &mut client,
                        "502 Bad Gateway",
                        "text/plain; charset=utf-8",
                        msg.as_bytes(),
                        send_body,
                    )
                    .await;
                    return Ok(());
                }
            };

            handle_path_proxy(
                client,
                upstream,
                rewritten_req_head,
                &buf[head_end..],
                prefix,
                is_upgrade_req,
                send_body,
            )
            .await?;
            touch_tunnel_last_used(&tunnel_pool, &target).await;
        }
    }

    Ok(())
}

/// Runs the Port Mesh listener on an already-bound `listener` until `shutdown` fires.
pub async fn serve_port_mesh_listener(
    listener: TcpListener,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    shutdown: watch::Receiver<bool>,
) -> Result<()> {
    serve_port_mesh_listener_with_hooks(
        listener,
        fleet_cache,
        Arc::new(Mutex::new(SharedClipboardState::default())),
        Arc::new(ContinuityStore::new()),
        shutdown,
        Arc::new(spawn_rex_niri_action),
        Arc::new(default_drop_notify),
        ThemeSyncConfig::default(),
        Arc::new(default_disown_all),
    )
    .await
}

/// Runs the Port Mesh listener on an already-bound `listener` with explicit clipboard and continuity stores.
pub async fn serve_port_mesh_listener_with_continuity(
    listener: TcpListener,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    clipboard_state: Arc<Mutex<SharedClipboardState>>,
    continuity: Arc<ContinuityStore>,
    shutdown: watch::Receiver<bool>,
) -> Result<()> {
    serve_port_mesh_listener_with_hooks(
        listener,
        fleet_cache,
        clipboard_state,
        continuity,
        shutdown,
        Arc::new(spawn_rex_niri_action),
        Arc::new(default_drop_notify),
        ThemeSyncConfig::default(),
        Arc::new(default_disown_all),
    )
    .await
}

#[cfg(test)]
async fn serve_port_mesh_listener_with_executor(
    listener: TcpListener,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    shutdown: watch::Receiver<bool>,
    action_executor: ActionExecutor,
) -> Result<()> {
    serve_port_mesh_listener_with_options(
        listener,
        fleet_cache,
        shutdown,
        action_executor,
        ThemeSyncConfig::default(),
    )
    .await
}

#[cfg(test)]
async fn serve_port_mesh_listener_with_options(
    listener: TcpListener,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    shutdown: watch::Receiver<bool>,
    action_executor: ActionExecutor,
    theme_config: ThemeSyncConfig,
) -> Result<()> {
    serve_port_mesh_listener_with_hooks(
        listener,
        fleet_cache,
        Arc::new(Mutex::new(SharedClipboardState::default())),
        Arc::new(ContinuityStore::new()),
        shutdown,
        action_executor,
        Arc::new(|_| {}),
        theme_config,
        Arc::new(default_disown_all),
    )
    .await
}

#[allow(clippy::too_many_arguments)]
async fn serve_port_mesh_listener_with_hooks(
    listener: TcpListener,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    clipboard_state: Arc<Mutex<SharedClipboardState>>,
    continuity: Arc<ContinuityStore>,
    mut shutdown: watch::Receiver<bool>,
    action_executor: ActionExecutor,
    drop_notify: DropNotifyCallback,
    theme_config: ThemeSyncConfig,
    disown_executor: DisownExecutor,
) -> Result<()> {
    let mesh_port = listener.local_addr()?.port();
    let tunnel_pool = Arc::new(Mutex::new(TunnelPool::default()));
    let (theme_tx, _) = broadcast::channel::<ThemeState>(32);
    let theme_lock = Arc::new(Mutex::new(()));
    let mut reap_tick = tokio::time::interval(REAP_INTERVAL);
    reap_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);

    loop {
        tokio::select! {
            accept_res = listener.accept() => {
                match accept_res {
                    Ok((stream, _)) => {
                        let cache = Arc::clone(&fleet_cache);
                        let clip = Arc::clone(&clipboard_state);
                        let cont = Arc::clone(&continuity);
                        let pool = Arc::clone(&tunnel_pool);
                        let conn_shutdown = shutdown.clone();
                        let exec = Arc::clone(&action_executor);
                        let drop_cb = Arc::clone(&drop_notify);
                        let cfg = theme_config.clone();
                        let tx = theme_tx.clone();
                        let tlock = Arc::clone(&theme_lock);
                        let disown = Arc::clone(&disown_executor);
                        tokio::spawn(async move {
                            let _ = handle_mesh_connection(
                                stream,
                                mesh_port,
                                cache,
                                clip,
                                cont,
                                pool,
                                conn_shutdown,
                                exec,
                                drop_cb,
                                cfg,
                                tx,
                                tlock,
                                disown,
                            )
                            .await;
                        });
                    }
                    Err(err) => {
                        eprintln!("rex-niri port-mesh accept error: {err}");
                        tokio::time::sleep(Duration::from_millis(50)).await;
                    }
                }
            }
            _ = reap_tick.tick() => {
                let mut pool = tunnel_pool.lock().await;
                pool.reap_idle(IDLE_TUNNEL_TTL).await;
            }
            _ = shutdown.changed() => {
                if *shutdown.borrow() {
                    break;
                }
            }
        }
    }

    let mut pool = tunnel_pool.lock().await;
    pool.shutdown_all().await;
    Ok(())
}

/// Binds `127.0.0.1:<port>` and serves Port Mesh until `shutdown` fires.
pub async fn run_port_mesh(
    port: u16,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    shutdown: watch::Receiver<bool>,
) -> Result<()> {
    run_port_mesh_with_clipboard(
        port,
        fleet_cache,
        Arc::new(Mutex::new(SharedClipboardState::default())),
        shutdown,
    )
    .await
}

/// Binds `127.0.0.1:<port>` and serves Port Mesh with a shared clipboard buffer.
pub async fn run_port_mesh_with_clipboard(
    port: u16,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    clipboard_state: Arc<Mutex<SharedClipboardState>>,
    shutdown: watch::Receiver<bool>,
) -> Result<()> {
    run_port_mesh_with_continuity(
        port,
        fleet_cache,
        clipboard_state,
        Arc::new(ContinuityStore::new()),
        shutdown,
    )
    .await
}

/// Binds `127.0.0.1:<port>` and serves Port Mesh with shared clipboard and continuity stores.
pub async fn run_port_mesh_with_continuity(
    port: u16,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    clipboard_state: Arc<Mutex<SharedClipboardState>>,
    continuity: Arc<ContinuityStore>,
    shutdown: watch::Receiver<bool>,
) -> Result<()> {
    let listener = TcpListener::bind(("127.0.0.1", port))
        .await
        .with_context(|| format!("failed to bind Port Mesh on 127.0.0.1:{port}"))?;
    serve_port_mesh_listener_with_continuity(
        listener,
        fleet_cache,
        clipboard_state,
        continuity,
        shutdown,
    )
    .await
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::status::{BlockStatus, PortInfo, SessionStatus};

    fn sample_hosts() -> Vec<HostProbeResult> {
        vec![
            HostProbeResult {
                name: "local".to_owned(),
                host_id: Some("host:local-bd".to_owned()),
                local: true,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "session:1".to_owned(),
                    label: "web-app".to_owned(),
                    status: "working".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: vec![BlockStatus {
                        id: "block:local-1".to_owned(),
                        title: "vite".to_owned(),
                        status: "working".to_owned(),
                        open_in_niri: false,
                        niri_window_id: None,
                    }],
                    attention_message: None,
                    ports: vec![PortInfo {
                        port: 3000,
                        addr: "127.0.0.1".to_owned(),
                        process: "vite".to_owned(),
                        mesh_url: Some("http://3000.local.localhost:18080".to_owned()),
                    }],
                }],
                configured_remote_hosts: Vec::new(),
            },
            HostProbeResult {
                name: "aspen1".to_owned(),
                host_id: Some("host:aspen1-id".to_owned()),
                local: false,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "session:2".to_owned(),
                    label: "api".to_owned(),
                    status: "idle".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: Vec::new(),
                    attention_message: None,
                    ports: vec![PortInfo {
                        port: 8080,
                        addr: "127.0.0.1".to_owned(),
                        process: "uvicorn".to_owned(),
                        mesh_url: Some("http://8080.aspen1.localhost:18080".to_owned()),
                    }],
                }],
                configured_remote_hosts: Vec::new(),
            },
        ]
    }

    #[test]
    fn parses_port_mesh_env_and_formats_urls() {
        assert_eq!(parse_port_mesh_port(None), Some(18080));
        assert_eq!(parse_port_mesh_port(Some("")), Some(18080));
        assert_eq!(parse_port_mesh_port(Some("0")), None);
        assert_eq!(parse_port_mesh_port(Some("19090")), Some(19090));
        assert_eq!(parse_port_mesh_port(Some("bad")), None);
        assert_eq!(
            format_mesh_url("aspen1", 3000, 18080),
            "http://3000.aspen1.localhost:18080"
        );
    }

    #[test]
    fn route_resolution_blocks_ssrf_and_matches_ports_and_sessions() {
        let hosts = sample_hosts();
        assert_eq!(
            resolve_mesh_route(Some("127.0.0.1:18080"), "GET", "/", &hosts, "desktop"),
            MeshRoute::Dashboard
        );
        assert_eq!(
            resolve_mesh_route(
                Some("localhost:18080"),
                "GET",
                "/api/ports",
                &hosts,
                "desktop"
            ),
            MeshRoute::DashboardApi
        );
        assert_eq!(
            resolve_mesh_route(
                Some("3000.local.localhost:18080"),
                "GET",
                "/index.html",
                &hosts,
                "desktop"
            ),
            MeshRoute::Proxy(MeshTarget {
                host_name: "local".to_owned(),
                local: true,
                port: 3000,
                addr: "127.0.0.1".to_owned(),
                session_label: "web-app".to_owned(),
            })
        );
        assert_eq!(
            resolve_mesh_route(
                Some("api.aspen1.localhost:18080"),
                "GET",
                "/",
                &hosts,
                "desktop"
            ),
            MeshRoute::Proxy(MeshTarget {
                host_name: "aspen1".to_owned(),
                local: false,
                port: 8080,
                addr: "127.0.0.1".to_owned(),
                session_label: "api".to_owned(),
            })
        );
        // Arbitrary undiscovered port must be rejected (no SSRF!).
        assert_eq!(
            resolve_mesh_route(
                Some("22.local.localhost:18080"),
                "GET",
                "/",
                &hosts,
                "desktop"
            ),
            MeshRoute::NotFound
        );
        assert_eq!(
            resolve_mesh_route(
                Some("6379.aspen1.localhost:18080"),
                "GET",
                "/",
                &hosts,
                "desktop"
            ),
            MeshRoute::NotFound
        );
        assert_eq!(
            resolve_mesh_route(Some("evil.example.com"), "GET", "/", &hosts, "desktop"),
            MeshRoute::NotFound
        );
    }

    #[tokio::test]
    async fn port_mesh_serves_dashboard_proxies_live_port_and_blocks_unknown_port() {
        // Spawn a mock local HTTP + WebSocket-style echo server.
        let upstream = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let upstream_port = upstream.local_addr().unwrap().port();
        tokio::spawn(async move {
            while let Ok((mut sock, _)) = upstream.accept().await {
                tokio::spawn(async move {
                    let mut buf = [0u8; 1024];
                    let n = sock.read(&mut buf).await.unwrap_or(0);
                    let req = String::from_utf8_lossy(&buf[..n]);
                    let resp = if req.contains("Upgrade: websocket") {
                        "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\nhello-ws"
                            .to_owned()
                    } else {
                        "HTTP/1.1 200 OK\r\nContent-Length: 9\r\nConnection: close\r\n\r\nMESH_OK!\n"
                            .to_owned()
                    };
                    let _ = sock.write_all(resp.as_bytes()).await;
                    let _ = sock.shutdown().await;
                });
            }
        });

        let mut map = BTreeMap::new();
        map.insert(
            "local".to_owned(),
            HostProbeResult {
                name: "local".to_owned(),
                host_id: None,
                local: true,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "session:1".to_owned(),
                    label: "dev".to_owned(),
                    status: "working".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: Vec::new(),
                    attention_message: None,
                    ports: vec![PortInfo {
                        port: upstream_port,
                        addr: "127.0.0.1".to_owned(),
                        process: "mock-dev".to_owned(),
                        mesh_url: None,
                    }],
                }],
                configured_remote_hosts: Vec::new(),
            },
        );
        let cache = Arc::new(Mutex::new(map));
        let mesh_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let mesh_port = mesh_listener.local_addr().unwrap().port();
        let (stop_tx, stop_rx) = watch::channel(false);
        let srv = tokio::spawn(serve_port_mesh_listener(
            mesh_listener,
            Arc::clone(&cache),
            stop_rx,
        ));

        // 1. Dashboard GET /
        let mut s1 = TcpStream::connect(("127.0.0.1", mesh_port)).await.unwrap();
        s1.write_all(format!("GET / HTTP/1.1\r\nHost: 127.0.0.1:{mesh_port}\r\n\r\n").as_bytes())
            .await
            .unwrap();
        let mut out1 = String::new();
        s1.read_to_string(&mut out1).await.unwrap();
        assert!(out1.starts_with("HTTP/1.1 200 OK"));
        assert!(out1.contains(&format!("{upstream_port}.local.localhost:{mesh_port}")));

        // 2. Proxy to discovered port
        let mut s2 = TcpStream::connect(("127.0.0.1", mesh_port)).await.unwrap();
        s2.write_all(
            format!("GET / HTTP/1.1\r\nHost: {upstream_port}.local.localhost:{mesh_port}\r\n\r\n")
                .as_bytes(),
        )
        .await
        .unwrap();
        let mut out2 = String::new();
        s2.read_to_string(&mut out2).await.unwrap();
        assert!(out2.contains("MESH_OK!"));

        // 3. Proxy WebSocket upgrade by session slug
        let mut s3 = TcpStream::connect(("127.0.0.1", mesh_port)).await.unwrap();
        s3.write_all(
            format!(
                "GET /ws HTTP/1.1\r\nHost: dev.local.localhost:{mesh_port}\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n"
            )
            .as_bytes(),
        )
        .await
        .unwrap();
        let mut out3 = String::new();
        s3.read_to_string(&mut out3).await.unwrap();
        assert!(out3.contains("101 Switching Protocols"));
        assert!(out3.contains("hello-ws"));

        // 4. Undiscovered port must return 404 (SSRF block)
        let mut s4 = TcpStream::connect(("127.0.0.1", mesh_port)).await.unwrap();
        s4.write_all(
            format!("GET / HTTP/1.1\r\nHost: 1.local.localhost:{mesh_port}\r\n\r\n").as_bytes(),
        )
        .await
        .unwrap();
        let mut out4 = String::new();
        s4.read_to_string(&mut out4).await.unwrap();
        assert!(out4.starts_with("HTTP/1.1 404 Not Found"));

        let _ = stop_tx.send(true);
        srv.await.unwrap().unwrap();
    }

    #[tokio::test]
    async fn active_conn_guard_protects_tunnel_from_idle_reap() {
        let mut pool = TunnelPool::default();
        let child = Command::new("sleep")
            .arg("30")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .spawn()
            .unwrap();
        let active_conns = Arc::new(AtomicUsize::new(1));
        let guard = ActiveTunnelGuard {
            active_conns: Arc::clone(&active_conns),
        };
        pool.tunnels.insert(
            ("aspen1".to_owned(), 3000),
            CachedPortTunnel {
                local_port: 19999,
                remote_addr: "127.0.0.1".to_owned(),
                child,
                last_used: Instant::now() - Duration::from_secs(3600),
                active_conns,
            },
        );

        // Even though last_used is 1h ago, active_conns == 1 prevents reaping.
        pool.reap_idle(Duration::from_secs(600)).await;
        assert_eq!(pool.tunnels.len(), 1);

        // Once guard drops, idle reap cleans up the tunnel.
        drop(guard);
        pool.reap_idle(Duration::from_secs(600)).await;
        assert!(pool.tunnels.is_empty());
    }

    #[test]
    fn validates_port_mesh_base_url_and_host_headers() {
        assert_eq!(
            parse_port_mesh_base_url(Some("https://aspen3-1.bison-tailor.ts.net:7444/")).as_deref(),
            Some("https://aspen3-1.bison-tailor.ts.net:7444")
        );
        assert_eq!(
            parse_port_mesh_base_url(Some("https://aspen3.tail1234.ts.net:443")).as_deref(),
            Some("https://aspen3.tail1234.ts.net:443")
        );
        assert_eq!(
            parse_port_mesh_base_url(Some("http://127.0.0.1:18080")).as_deref(),
            Some("http://127.0.0.1:18080")
        );

        for bad in [
            "",
            "https://aspen3-1.bison-tailor.ts.net",
            "https://aspen3-1.bison-tailor.ts.net:0",
            "http://aspen3-1.bison-tailor.ts.net:7444",
            "https://127.0.0.1:18080",
            "http://127.0.0.1",
            "https://ts.net:7444",
            "https://evil.com:7444",
            "https://aspen3.ts.net:7444/admin",
            "https://user@aspen3.ts.net:7444",
            "https://aspen3.ts.net:7444?x=1",
        ] {
            assert!(
                parse_port_mesh_base_url(Some(bad)).is_none(),
                "{bad:?} should be rejected"
            );
        }

        assert_eq!(
            validate_mesh_host_header(Some("127.0.0.1:18080")).as_deref(),
            Some("127.0.0.1")
        );
        assert_eq!(
            validate_mesh_host_header(Some("[::1]:18080")).as_deref(),
            Some("::1")
        );
        assert_eq!(
            validate_mesh_host_header(Some("[::1]")).as_deref(),
            Some("::1")
        );
        assert_eq!(
            validate_mesh_host_header(Some("localhost")).as_deref(),
            Some("localhost")
        );
        assert_eq!(
            validate_mesh_host_header(Some("aspen3-1.bison-tailor.ts.net:7444")).as_deref(),
            Some("aspen3-1.bison-tailor.ts.net")
        );
        assert_eq!(
            validate_mesh_host_header(Some("3000.local.localhost:18080")).as_deref(),
            Some("3000.local.localhost")
        );

        for bad_host in [
            None,
            Some(""),
            Some("evil.example.com"),
            Some("rebind.evil.com:18080"),
            Some("ts.net:7444"),
            Some(".ts.net"),
            Some("localhost.evil.com"),
            Some("127.0.0.1:0"),
            Some("127.0.0.1:notaport"),
            Some("[::2]:18080"),
            Some("169.254.169.254"),
        ] {
            assert!(
                validate_mesh_host_header(bad_host).is_none(),
                "{bad_host:?} should be rejected"
            );
        }
    }

    #[test]
    fn renders_both_local_and_tailnet_urls_and_routes_ts_net_dashboard() {
        let hosts = sample_hosts();
        let json_val = render_ports_json_with_base_url(
            &hosts,
            18080,
            Some("https://aspen3-1.bison-tailor.ts.net:7444"),
        );
        assert_eq!(json_val["local_url"], "http://127.0.0.1:18080");
        assert_eq!(
            json_val["tailnet_url"],
            "https://aspen3-1.bison-tailor.ts.net:7444"
        );
        assert_eq!(
            json_val["base_url"],
            "https://aspen3-1.bison-tailor.ts.net:7444"
        );

        let html = render_dashboard_html_with_base_url(
            &hosts,
            18080,
            "aspen3",
            Some("https://aspen3-1.bison-tailor.ts.net:7444"),
        );
        assert!(html.contains("http://127.0.0.1:18080"));
        assert!(html.contains("https://aspen3-1.bison-tailor.ts.net:7444"));

        assert_eq!(
            resolve_mesh_route(
                Some("aspen3-1.bison-tailor.ts.net:7444"),
                "GET",
                "/",
                &hosts,
                "aspen3"
            ),
            MeshRoute::Dashboard
        );
        assert_eq!(
            resolve_mesh_route(
                Some("aspen3-1.bison-tailor.ts.net:7444"),
                "GET",
                "/api/ports",
                &hosts,
                "aspen3"
            ),
            MeshRoute::DashboardApi
        );
    }

    #[tokio::test]
    async fn port_mesh_blocks_dns_rebinding_and_allows_ts_net_dashboard() {
        let cache = Arc::new(Mutex::new(BTreeMap::new()));
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let (stop_tx, stop_rx) = watch::channel(false);
        let srv = tokio::spawn(serve_port_mesh_listener(listener, cache, stop_rx));

        let mut bad = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
        bad.write_all(b"GET /api/ports HTTP/1.1\r\nHost: evil.rebind.test:18080\r\n\r\n")
            .await
            .unwrap();
        let mut bad_resp = String::new();
        bad.read_to_string(&mut bad_resp).await.unwrap();
        assert!(bad_resp.starts_with("HTTP/1.1 403 Forbidden"));

        let mut ts = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
        ts.write_all(b"GET /api/ports HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n")
            .await
            .unwrap();
        let mut ts_resp = String::new();
        ts.read_to_string(&mut ts_resp).await.unwrap();
        assert!(ts_resp.starts_with("HTTP/1.1 200 OK"));
        assert!(ts_resp.contains(&format!("http://127.0.0.1:{port}")));

        let _ = stop_tx.send(true);
        srv.await.unwrap().unwrap();
    }

    #[test]
    fn path_route_resolution_redirects_strips_prefix_and_blocks_ssrf() {
        let hosts = sample_hosts();
        let ts_host = Some("aspen3-1.bison-tailor.ts.net:7444");

        // No trailing slash -> 307 redirect preserving query string
        assert_eq!(
            resolve_mesh_route(ts_host, "GET", "/p/local/3000", &hosts, "desktop"),
            MeshRoute::Redirect("/p/local/3000/".to_owned())
        );
        assert_eq!(
            resolve_mesh_route(ts_host, "GET", "/p/local/3000?x=1", &hosts, "desktop"),
            MeshRoute::Redirect("/p/local/3000/?x=1".to_owned())
        );

        // Trailing slash + subpaths + query string + local_hostname alias + non-GET methods
        assert_eq!(
            resolve_mesh_route(
                ts_host,
                "GET",
                "/p/desktop/3000/api/v1?x=1",
                &hosts,
                "desktop"
            ),
            MeshRoute::PathProxy {
                target: MeshTarget {
                    host_name: "local".to_owned(),
                    local: true,
                    port: 3000,
                    addr: "127.0.0.1".to_owned(),
                    session_label: "web-app".to_owned(),
                },
                prefix: "/p/desktop/3000".to_owned(),
                upstream_target: "/api/v1?x=1".to_owned(),
            }
        );
        for method in ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"] {
            assert!(
                matches!(
                    resolve_mesh_route(ts_host, method, "/p/aspen1/8080/", &hosts, "desktop"),
                    MeshRoute::PathProxy {
                        ref prefix,
                        ref upstream_target,
                        ..
                    } if prefix == "/p/aspen1/8080" && upstream_target == "/"
                ),
                "method {method} should resolve PathProxy"
            );
        }

        // Security rejections: unlisted port, self-loop 18080, path traversal, bad host, CONNECT
        for (host_hdr, method, target) in [
            (ts_host, "GET", "/p/local/9999/"),
            (ts_host, "GET", "/p/local/9999"),
            (ts_host, "GET", "/p/local/18080/"),
            (ts_host, "GET", "/p/local/0/"),
            (ts_host, "GET", "/p/local/03000/"),
            (ts_host, "GET", "/p/../etc/80/"),
            (ts_host, "GET", "/p/%2e%2e/3000/"),
            (ts_host, "CONNECT", "/p/local/3000/"),
            (Some("evil.com"), "GET", "/p/local/3000/"),
        ] {
            assert_eq!(
                resolve_mesh_route(host_hdr, method, target, &hosts, "desktop"),
                MeshRoute::NotFound,
                "expected NotFound for ({host_hdr:?}, {method}, {target})"
            );
        }
    }

    #[test]
    fn dashboard_and_ports_json_emit_clickable_path_and_tailnet_urls() {
        let hosts = sample_hosts();
        let json_val = render_ports_json_with_base_url(
            &hosts,
            18080,
            Some("https://aspen3-1.bison-tailor.ts.net:7444"),
        );
        let first_port = &json_val["ports"][0];
        assert_eq!(first_port["path_url"], "/p/local/3000/");
        assert_eq!(
            first_port["local_url"],
            "http://3000.local.localhost:18080/"
        );
        assert_eq!(
            first_port["tailnet_url"],
            "https://aspen3-1.bison-tailor.ts.net:7444/p/local/3000/"
        );

        let html_with_base = render_dashboard_html_with_base_url(
            &hosts,
            18080,
            "aspen3",
            Some("https://aspen3-1.bison-tailor.ts.net:7444"),
        );
        assert!(html_with_base.contains("href=\"/p/local/3000/\""));
        assert!(html_with_base.contains("href=\"/p/aspen1/8080/\""));
        assert!(html_with_base.contains("http://3000.local.localhost:18080"));

        // Even without base_url env, a *.ts.net Host header links cards directly to /p/<host>/<port>/
        let html_ts_req = render_dashboard_html_for_request(
            &hosts,
            18080,
            "aspen3",
            None,
            Some("aspen3-1.bison-tailor.ts.net:7444"),
        );
        assert!(html_ts_req.contains("href=\"/p/local/3000/\""));
        assert!(html_ts_req.contains("http://3000.local.localhost:18080"));
    }

    #[test]
    fn rewrites_root_relative_location_headers_safely() {
        assert_eq!(
            rewrite_location_header("/login?next=/app", "/p/local/3000"),
            "/p/local/3000/login?next=/app"
        );
        assert_eq!(
            rewrite_location_header("/", "/p/local/3000"),
            "/p/local/3000/"
        );
        assert_eq!(
            rewrite_location_header("https://auth.example.com/cb", "/p/local/3000"),
            "https://auth.example.com/cb"
        );
        assert_eq!(
            rewrite_location_header("http://127.0.0.1:3000/cb", "/p/local/3000"),
            "http://127.0.0.1:3000/cb"
        );
        assert_eq!(
            rewrite_location_header("//evil.example/phish", "/p/local/3000"),
            "//evil.example/phish"
        );
    }

    #[tokio::test]
    async fn path_routed_port_mesh_proxies_http_ws_redirects_and_blocks_ssrf() {
        let upstream = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let upstream_port = upstream.local_addr().unwrap().port();
        tokio::spawn(async move {
            while let Ok((mut sock, _)) = upstream.accept().await {
                tokio::spawn(async move {
                    let mut raw = Vec::new();
                    let mut tmp = [0u8; 4096];
                    loop {
                        let n = sock.read(&mut tmp).await.unwrap_or(0);
                        if n == 0 {
                            break;
                        }
                        raw.extend_from_slice(&tmp[..n]);
                        let s = String::from_utf8_lossy(&raw);
                        if let Some((hdrs, rest)) = s.split_once("\r\n\r\n") {
                            let content_len = hdrs
                                .lines()
                                .find_map(|l| {
                                    let (k, v) = l.split_once(':')?;
                                    if k.trim().eq_ignore_ascii_case("content-length") {
                                        v.trim().parse::<usize>().ok()
                                    } else {
                                        None
                                    }
                                })
                                .unwrap_or(0);
                            if rest.len() >= content_len {
                                break;
                            }
                        }
                    }
                    let req = String::from_utf8_lossy(&raw);
                    let first_line = req.lines().next().unwrap_or("");
                    let has_expected_host = req.lines().any(|l| {
                        l.eq_ignore_ascii_case(&format!("host: 127.0.0.1:{upstream_port}"))
                    });
                    let resp = if req.to_ascii_lowercase().contains("upgrade: websocket") {
                        format!(
                            "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nX-Req: {first_line}\r\n\r\nws-ok:{has_expected_host}"
                        )
                    } else if first_line.starts_with("GET /redir ") {
                        "HTTP/1.1 302 Found\r\nLocation: /login\r\nContent-Length: 0\r\n\r\n"
                            .to_owned()
                    } else if first_line.starts_with("GET /ext-redir ") {
                        "HTTP/1.1 302 Found\r\nLocation: https://external.example/oauth\r\nContent-Length: 0\r\n\r\n"
                            .to_owned()
                    } else if first_line.starts_with("POST /echo ") {
                        let body = req.split_once("\r\n\r\n").map(|(_, b)| b).unwrap_or("");
                        format!(
                            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n{}",
                            body.len(),
                            body
                        )
                    } else {
                        let body = format!("req={first_line}|host_ok={has_expected_host}");
                        format!(
                            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n{}",
                            body.len(),
                            body
                        )
                    };
                    let _ = sock.write_all(resp.as_bytes()).await;
                    let _ = sock.shutdown().await;
                });
            }
        });

        let mut map = BTreeMap::new();
        map.insert(
            "local".to_owned(),
            HostProbeResult {
                name: "local".to_owned(),
                host_id: None,
                local: true,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "session:1".to_owned(),
                    label: "dev".to_owned(),
                    status: "working".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: Vec::new(),
                    attention_message: None,
                    ports: vec![PortInfo {
                        port: upstream_port,
                        addr: "127.0.0.1".to_owned(),
                        process: "vite".to_owned(),
                        mesh_url: None,
                    }],
                }],
                configured_remote_hosts: Vec::new(),
            },
        );
        let cache = Arc::new(Mutex::new(map));
        let mesh_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let mesh_port = mesh_listener.local_addr().unwrap().port();
        let (stop_tx, stop_rx) = watch::channel(false);
        let srv = tokio::spawn(serve_port_mesh_listener(
            mesh_listener,
            Arc::clone(&cache),
            stop_rx,
        ));

        let send_raw = |req: String| async move {
            let mut s = TcpStream::connect(("127.0.0.1", mesh_port)).await.unwrap();
            s.write_all(req.as_bytes()).await.unwrap();
            let mut out = String::new();
            s.read_to_string(&mut out).await.unwrap();
            out
        };

        // 1. Missing trailing slash -> 307 Temporary Redirect
        let r1 = send_raw(format!(
            "GET /p/local/{upstream_port}?tab=logs HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n"
        ))
        .await;
        assert!(r1.starts_with("HTTP/1.1 307 Temporary Redirect"), "{r1}");
        assert!(
            r1.contains(&format!("Location: /p/local/{upstream_port}/?tab=logs\r\n")),
            "{r1}"
        );

        // 2. Stripped path + preserved query + rewritten Host header
        let r2 = send_raw(format!(
            "GET /p/local/{upstream_port}/hello?k=v HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n"
        ))
        .await;
        assert!(r2.starts_with("HTTP/1.1 200 OK"), "{r2}");
        assert!(
            r2.contains("req=GET /hello?k=v HTTP/1.1|host_ok=true"),
            "{r2}"
        );

        // 3. Root-relative Location header rewrite vs external Location untouched
        let r3 = send_raw(format!(
            "GET /p/local/{upstream_port}/redir HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n"
        ))
        .await;
        assert!(r3.starts_with("HTTP/1.1 302 Found"), "{r3}");
        assert!(
            r3.contains(&format!("Location: /p/local/{upstream_port}/login\r\n")),
            "{r3}"
        );

        let r3_ext = send_raw(format!(
            "GET /p/local/{upstream_port}/ext-redir HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n"
        ))
        .await;
        assert!(
            r3_ext.contains("Location: https://external.example/oauth\r\n"),
            "{r3_ext}"
        );

        // 4. POST method with body
        let r4 = send_raw(format!(
            "POST /p/local/{upstream_port}/echo HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\nContent-Length: 10\r\n\r\npayload=42"
        ))
        .await;
        assert!(r4.starts_with("HTTP/1.1 200 OK"), "{r4}");
        assert!(r4.ends_with("payload=42"), "{r4}");

        // 5. WebSocket upgrade over /p/<host>/<port>/ws
        let r5 = send_raw(format!(
            "GET /p/local/{upstream_port}/ws HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n"
        ))
        .await;
        assert!(r5.starts_with("HTTP/1.1 101 Switching Protocols"), "{r5}");
        assert!(r5.contains("X-Req: GET /ws HTTP/1.1"), "{r5}");
        assert!(r5.contains("ws-ok:true"), "{r5}");

        // 6. SSRF & path traversal rejections -> 404 Not Found
        let unlisted_port = upstream_port.saturating_add(1);
        let r6a = send_raw(format!(
            "GET /p/local/{unlisted_port}/ HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n"
        ))
        .await;
        assert!(r6a.starts_with("HTTP/1.1 404 Not Found"), "{r6a}");

        let r6b = send_raw(
            "GET /p/../etc/80/ HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n"
                .to_owned(),
        )
        .await;
        assert!(r6b.starts_with("HTTP/1.1 404 Not Found"), "{r6b}");

        // 7. DNS-rebinding rejection on /p/... -> 403 Forbidden
        let r7 = send_raw(format!(
            "GET /p/local/{upstream_port}/hello HTTP/1.1\r\nHost: evil.com\r\n\r\n"
        ))
        .await;
        assert!(r7.starts_with("HTTP/1.1 403 Forbidden"), "{r7}");

        // 8. Dashboard HTML on *.ts.net renders clickable /p/<host>/<port>/ links
        let r8 = send_raw(
            "GET / HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n".to_owned(),
        )
        .await;
        assert!(r8.starts_with("HTTP/1.1 200 OK"), "{r8}");
        assert!(
            r8.contains(&format!("href=\"/p/local/{upstream_port}/\"")),
            "{r8}"
        );
        assert!(
            r8.contains(&format!(
                "http://{upstream_port}.local.localhost:{mesh_port}"
            )),
            "{r8}"
        );

        // 9. PWA manifest, vector icon, and /api/status endpoints on *.ts.net
        let r9a = send_raw(
            "GET /manifest.webmanifest HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n"
                .to_owned(),
        )
        .await;
        assert!(r9a.starts_with("HTTP/1.1 200 OK"), "{r9a}");
        assert!(r9a.contains("application/manifest+json"), "{r9a}");
        assert!(r9a.contains("\"short_name\": \"Rex Cockpit\""), "{r9a}");

        let r9b = send_raw(
            "GET /icon.svg HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n".to_owned(),
        )
        .await;
        assert!(r9b.starts_with("HTTP/1.1 200 OK"), "{r9b}");
        assert!(r9b.contains("image/svg+xml"), "{r9b}");
        assert!(r9b.contains("<svg"), "{r9b}");

        let r9c = send_raw(
            "GET /api/status HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n"
                .to_owned(),
        )
        .await;
        assert!(r9c.starts_with("HTTP/1.1 200 OK"), "{r9c}");
        assert!(r9c.contains("\"sessions\""), "{r9c}");
        assert!(r9c.contains("\"hosts\""), "{r9c}");

        let _ = stop_tx.send(true);
        srv.await.unwrap().unwrap();
    }

    #[test]
    fn rewrites_origin_referer_forwarded_and_set_cookie_headers_safely() {
        let req = concat!(
            "POST /p/aspen3/5173/api/save HTTP/1.1\r\n",
            "Host: aspen3-1.bison-tailor.ts.net:7444\r\n",
            "Origin: https://aspen3-1.bison-tailor.ts.net:7444\r\n",
            "Referer: https://aspen3-1.bison-tailor.ts.net:7444/p/aspen3/5173/editor?tab=1\r\n",
            "\r\n"
        );
        let (rewritten_req, is_upgrade) = rewrite_path_proxy_request_head(
            req.as_bytes(),
            "/api/save",
            5173,
            "/p/aspen3/5173",
            Some("aspen3-1.bison-tailor.ts.net:7444"),
        )
        .unwrap();
        assert!(!is_upgrade);
        let req_str = String::from_utf8(rewritten_req).unwrap();
        assert!(req_str.contains("Host: 127.0.0.1:5173\r\n"), "{req_str}");
        assert!(
            req_str.contains("Origin: http://127.0.0.1:5173\r\n"),
            "{req_str}"
        );
        assert!(
            req_str.contains("Referer: http://127.0.0.1:5173/editor?tab=1\r\n"),
            "{req_str}"
        );
        assert!(
            req_str.contains("X-Forwarded-Prefix: /p/aspen3/5173\r\n"),
            "{req_str}"
        );
        assert!(
            req_str.contains("X-Forwarded-Proto: https\r\n"),
            "{req_str}"
        );

        // External Origin/Referer must never be rewritten to loopback
        assert_eq!(
            rewrite_origin_header("https://evil.example", 5173),
            "https://evil.example"
        );
        assert_eq!(
            rewrite_referer_header(
                "https://evil.example/p/aspen3/5173/x",
                "/p/aspen3/5173",
                5173
            ),
            "https://evil.example/p/aspen3/5173/x"
        );

        // Set-Cookie scoping and Domain stripping
        assert_eq!(
            rewrite_set_cookie_header(
                "sid=abc; Path=/; Domain=localhost; HttpOnly; SameSite=Lax",
                "/p/aspen3/5173"
            ),
            "sid=abc; Path=/p/aspen3/5173/; HttpOnly; SameSite=Lax"
        );
        assert_eq!(
            rewrite_set_cookie_header("csrf=123; HttpOnly", "/p/aspen3/5173"),
            "csrf=123; HttpOnly; Path=/p/aspen3/5173/"
        );
        assert_eq!(
            rewrite_set_cookie_header("app=ok; Path=/p/aspen3/5173/sub", "/p/aspen3/5173"),
            "app=ok; Path=/p/aspen3/5173/sub"
        );
    }

    #[test]
    fn status_api_and_dashboard_sort_sessions_by_attention_urgency() {
        let mut hosts = sample_hosts();
        hosts[0].sessions[0].status = "idle".to_owned();
        hosts[0].sessions.push(SessionStatus {
            id: "s-blocked".to_owned(),
            label: "claude-fix".to_owned(),
            status: "blocked".to_owned(),
            open_in_niri: false,
            niri_window_id: None,
            blocks: Vec::new(),
            attention_message: Some("Approve <script>alert(1)</script>?".to_owned()),
            ports: Vec::new(),
        });
        hosts.push(HostProbeResult {
            name: "britton-air".to_owned(),
            host_id: None,
            local: false,
            reachable: false,
            sessions: Vec::new(),
            configured_remote_hosts: Vec::new(),
        });

        let status = render_status_json_with_base_url(
            &hosts,
            18080,
            Some("https://aspen3-1.bison-tailor.ts.net:7444"),
        );
        assert_eq!(status["attention_count"], 1);
        assert_eq!(status["sessions"][0]["label"], "claude-fix");
        assert_eq!(status["sessions"][0]["status"], "blocked");
        assert_eq!(status["hosts"][2]["name"], "britton-air");
        assert_eq!(status["hosts"][2]["reachable"], false);

        let html = render_dashboard_html_for_request(
            &hosts,
            18080,
            "aspen3",
            Some("https://aspen3-1.bison-tailor.ts.net:7444"),
            Some("aspen3-1.bison-tailor.ts.net:7444"),
        );
        assert!(html.contains("/manifest.webmanifest"), "{html}");
        assert!(html.contains("Fleet Sessions"), "{html}");
        assert!(html.contains("claude-fix"), "{html}");
        assert!(
            html.contains("Approve &lt;script&gt;alert(1)&lt;/script&gt;?"),
            "{html}"
        );
        assert!(html.contains("britton-air"), "{html}");
        assert!(html.contains("offline"), "{html}");
    }

    #[test]
    fn validates_action_post_csrf_headers_strictly() {
        let mk = |host: Option<&str>, origin: Option<&str>, cockpit: Option<&str>| ParsedHttpHead {
            method: "POST".to_owned(),
            target: "/api/action/desk-save".to_owned(),
            host: host.map(str::to_owned),
            origin: origin.map(str::to_owned),
            referer: None,
            rex_cockpit: cockpit.map(str::to_owned),
            rex_client: None,
            content_type: None,
            content_length: Some(2),
        };

        assert!(validate_action_post(&mk(
            Some("127.0.0.1:18080"),
            Some("http://127.0.0.1:18080"),
            Some("1"),
        )));
        assert!(validate_action_post(&mk(
            Some("aspen3-1.bison-tailor.ts.net:7444"),
            Some("https://aspen3-1.bison-tailor.ts.net:7444"),
            Some("1"),
        )));
        assert!(validate_action_post(&mk(
            Some("[::1]:18080"),
            Some("http://[::1]:18080"),
            Some("1"),
        )));
        assert!(validate_action_post(&mk(
            Some("aspen3.ts.net"),
            Some("https://aspen3.ts.net"),
            Some("1"),
        )));

        // Rejections: missing/wrong X-Rex-Cockpit, missing/mismatched Origin, disallowed Host, subdomain Host
        for bad in [
            mk(
                Some("127.0.0.1:18080"),
                Some("http://127.0.0.1:18080"),
                None,
            ),
            mk(
                Some("127.0.0.1:18080"),
                Some("http://127.0.0.1:18080"),
                Some("0"),
            ),
            mk(Some("127.0.0.1:18080"), None, Some("1")),
            mk(Some("127.0.0.1:18080"), Some("null"), Some("1")),
            mk(
                Some("127.0.0.1:18080"),
                Some("http://127.0.0.1:9999"),
                Some("1"),
            ),
            mk(Some("127.0.0.1:18080"), Some("http://127.0.0.1"), Some("1")),
            mk(
                Some("aspen3.ts.net:7444"),
                Some("https://evil.ts.net:7444"),
                Some("1"),
            ),
            mk(
                Some("evil.example.com"),
                Some("https://evil.example.com"),
                Some("1"),
            ),
            mk(
                Some("3000.local.localhost:18080"),
                Some("http://3000.local.localhost:18080"),
                Some("1"),
            ),
        ] {
            assert!(
                !validate_action_post(&bad),
                "expected CSRF rejection for {bad:?}"
            );
        }
    }

    #[test]
    fn rewrites_html_root_relative_urls_and_strips_accept_encoding() {
        let html = concat!(
            "<!doctype html><head>",
            "<link rel=\"stylesheet\" href=\"/assets/app.css\">",
            "<script type=\"module\" src=\"/@vite/client\"></script>",
            "<script src='/main.js'></script>",
            "<link href=\"//cdn.example/x\">",
            "<a href=\"/p/local/5173/already\">already</a>",
            "<a href=\"https://example.com/ext\">ext</a>",
            "<a href=\"relative/page.html\">rel</a>",
            "<img data-src=\"/should-stay\">",
            "<form action=\"/api/login\"></form>",
            "</head>"
        );
        let rewritten = rewrite_html_root_relative_urls(html, "/p/local/5173");
        assert!(
            rewritten.contains("href=\"/p/local/5173/assets/app.css\""),
            "{rewritten}"
        );
        assert!(
            rewritten.contains("src=\"/p/local/5173/@vite/client\""),
            "{rewritten}"
        );
        assert!(
            rewritten.contains("src='/p/local/5173/main.js'"),
            "{rewritten}"
        );
        assert!(
            rewritten.contains("action=\"/p/local/5173/api/login\""),
            "{rewritten}"
        );
        assert!(
            rewritten.contains("href=\"//cdn.example/x\""),
            "{rewritten}"
        );
        assert!(
            rewritten.contains("href=\"/p/local/5173/already\""),
            "{rewritten}"
        );
        assert!(
            !rewritten.contains("/p/local/5173/p/local/5173"),
            "{rewritten}"
        );
        assert!(
            rewritten.contains("href=\"https://example.com/ext\""),
            "{rewritten}"
        );
        assert!(
            rewritten.contains("href=\"relative/page.html\""),
            "{rewritten}"
        );
        assert!(
            rewritten.contains("data-src=\"/should-stay\""),
            "{rewritten}"
        );

        // Verify Accept-Encoding is stripped for non-upgrade proxy requests.
        let req = concat!(
            "GET /p/local/5173/ HTTP/1.1\r\n",
            "Host: aspen3-1.bison-tailor.ts.net:7444\r\n",
            "Accept-Encoding: gzip, deflate, br\r\n",
            "\r\n"
        );
        let (rewritten_req, is_upgrade) = rewrite_path_proxy_request_head(
            req.as_bytes(),
            "/",
            5173,
            "/p/local/5173",
            Some("aspen3-1.bison-tailor.ts.net:7444"),
        )
        .unwrap();
        assert!(!is_upgrade);
        let req_str = String::from_utf8(rewritten_req).unwrap();
        assert!(
            !req_str.to_ascii_lowercase().contains("accept-encoding"),
            "{req_str}"
        );
    }

    #[test]
    fn decodes_chunked_html_bodies_cleanly() {
        let chunked = b"5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n";
        assert_eq!(
            try_decode_chunked(chunked).unwrap(),
            Some(b"hello world".to_vec())
        );
        // Incomplete chunked body returns Ok(None)
        assert_eq!(try_decode_chunked(b"5\r\nhel").unwrap(), None);
        // Malformed hex returns Err
        assert!(try_decode_chunked(b"ZZ\r\nhello\r\n").is_err());
    }

    #[tokio::test]
    async fn sse_events_and_sw_js_and_interactive_dashboard_work_live() {
        let mut map = BTreeMap::new();
        map.insert("local".to_owned(), sample_hosts().remove(0));
        let cache = Arc::new(Mutex::new(map));
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let (stop_tx, stop_rx) = watch::channel(false);
        let srv = tokio::spawn(serve_port_mesh_listener(
            listener,
            Arc::clone(&cache),
            stop_rx,
        ));

        // 1. GET /sw.js
        let mut sw_sock = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
        sw_sock
            .write_all(format!("GET /sw.js HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n").as_bytes())
            .await
            .unwrap();
        let mut sw_resp = String::new();
        sw_sock.read_to_string(&mut sw_resp).await.unwrap();
        assert!(sw_resp.starts_with("HTTP/1.1 200 OK"), "{sw_resp}");
        assert!(
            sw_resp.contains("Content-Type: application/javascript; charset=utf-8"),
            "{sw_resp}"
        );
        assert!(sw_resp.contains("notificationclick"), "{sw_resp}");
        assert!(!sw_resp.contains("addEventListener('fetch'"), "{sw_resp}");

        // 2. GET / has SW registration, EventSource, Desk Save/Restore, Alerts, Beam -> Desk
        let mut dash_sock = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
        dash_sock
            .write_all(format!("GET / HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n").as_bytes())
            .await
            .unwrap();
        let mut dash_resp = String::new();
        dash_sock.read_to_string(&mut dash_resp).await.unwrap();
        assert!(dash_resp.starts_with("HTTP/1.1 200 OK"), "{dash_resp}");
        assert!(dash_resp.contains("register('/sw.js')"), "{dash_resp}");
        assert!(
            dash_resp.contains("EventSource('/api/events')"),
            "{dash_resp}"
        );
        assert!(dash_resp.contains("Desk Save"), "{dash_resp}");
        assert!(dash_resp.contains("Desk Restore"), "{dash_resp}");
        assert!(dash_resp.contains("Alerts: Off"), "{dash_resp}");
        assert!(dash_resp.contains("Beam → Desk"), "{dash_resp}");
        assert!(dash_resp.contains("auto-refresh"), "{dash_resp}");

        // 3. GET /api/events sends initial status event and exits cleanly on shutdown
        let mut sse_sock = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
        sse_sock
            .write_all(
                b"GET /api/events HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n",
            )
            .await
            .unwrap();

        let mut sse_buf = Vec::new();
        let mut chunk = [0u8; 2048];
        tokio::time::timeout(Duration::from_secs(3), async {
            loop {
                let n = sse_sock.read(&mut chunk).await.unwrap();
                assert!(n > 0, "SSE closed before initial event");
                sse_buf.extend_from_slice(&chunk[..n]);
                let text = String::from_utf8_lossy(&sse_buf);
                if text.contains("event: status\ndata: ") && text.ends_with("\n\n") {
                    break;
                }
            }
        })
        .await
        .expect("timed out waiting for initial SSE status event");

        let sse_initial = String::from_utf8(sse_buf).unwrap();
        assert!(sse_initial.starts_with("HTTP/1.1 200 OK"), "{sse_initial}");
        assert!(
            sse_initial.contains("Content-Type: text/event-stream; charset=utf-8\r\n"),
            "{sse_initial}"
        );
        assert!(
            sse_initial.contains("Cache-Control: no-cache, no-store\r\n"),
            "{sse_initial}"
        );
        assert!(
            sse_initial.contains("X-Accel-Buffering: no\r\n"),
            "{sse_initial}"
        );
        let data_line = sse_initial
            .lines()
            .find_map(|l| l.strip_prefix("data: "))
            .expect("missing SSE data line");
        let parsed_event: Value = serde_json::from_str(data_line).unwrap();
        assert_eq!(parsed_event["sessions"][0]["label"], "web-app");

        // Trigger daemon shutdown -> SSE socket must close promptly
        let _ = stop_tx.send(true);
        let mut rest = Vec::new();
        tokio::time::timeout(Duration::from_secs(2), sse_sock.read_to_end(&mut rest))
            .await
            .expect("SSE stream did not close promptly on shutdown")
            .unwrap();
        srv.await.unwrap().unwrap();
    }

    #[tokio::test]
    async fn csrf_hardened_action_endpoints_validate_and_dispatch() {
        let mut map = BTreeMap::new();
        for h in sample_hosts() {
            map.insert(h.name.clone(), h);
        }
        map.insert(
            "offline-host".to_owned(),
            HostProbeResult {
                name: "offline-host".to_owned(),
                host_id: None,
                local: false,
                reachable: false,
                sessions: vec![SessionStatus {
                    id: "s-off".to_owned(),
                    label: "off".to_owned(),
                    status: "idle".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: Vec::new(),
                    attention_message: None,
                    ports: Vec::new(),
                }],
                configured_remote_hosts: Vec::new(),
            },
        );
        let cache = Arc::new(Mutex::new(map));
        let recorded = Arc::new(std::sync::Mutex::new(Vec::<MeshAction>::new()));
        let recorded_clone = Arc::clone(&recorded);
        let executor: ActionExecutor = Arc::new(move |action| {
            recorded_clone.lock().unwrap().push(action);
            Ok(())
        });

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let (stop_tx, stop_rx) = watch::channel(false);
        let srv = tokio::spawn(serve_port_mesh_listener_with_executor(
            listener, cache, stop_rx, executor,
        ));

        let send = |req: String| async move {
            let mut s = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
            s.write_all(req.as_bytes()).await.unwrap();
            let _ = s.shutdown().await;
            let mut out = String::new();
            match s.read_to_string(&mut out).await {
                Ok(_) => out,
                // On macOS/BSD, closing a server socket after an early 403 rejection
                // while unread POST body bytes remain in the kernel recv buffer can
                // emit ECONNRESET right after delivering the full HTTP response.
                Err(err)
                    if err.kind() == std::io::ErrorKind::ConnectionReset
                        && !out.is_empty() =>
                {
                    out
                }
                Err(err) => panic!("read_to_string failed: {err:?}"),
            }
        };

        // 1. Missing X-Rex-Cockpit -> 403
        let r1 = send(format!(
            "POST /api/action/desk-save HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nContent-Length: 2\r\n\r\n{{}}"
        ))
        .await;
        assert!(r1.starts_with("HTTP/1.1 403 Forbidden"), "{r1}");

        // 2. Mismatched Origin -> 403
        let r2 = send(format!(
            "POST /api/action/desk-restore HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: https://evil.example\r\nX-Rex-Cockpit: 1\r\nContent-Length: 2\r\n\r\n{{}}"
        ))
        .await;
        assert!(r2.starts_with("HTTP/1.1 403 Forbidden"), "{r2}");

        // 3. Valid desk-save & desk-restore -> 202
        let r3 = send(format!(
            "POST /api/action/desk-save HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nX-Rex-Cockpit: 1\r\nContent-Length: 2\r\n\r\n{{}}"
        ))
        .await;
        assert!(r3.starts_with("HTTP/1.1 202 Accepted"), "{r3}");
        assert!(r3.contains("\"desk-save\""), "{r3}");

        let r4 = send(
            "POST /api/action/desk-restore HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\nOrigin: https://aspen3-1.bison-tailor.ts.net:7444\r\nX-Rex-Cockpit: 1\r\nContent-Length: 2\r\n\r\n{}".to_owned(),
        )
        .await;
        assert!(r4.starts_with("HTTP/1.1 202 Accepted"), "{r4}");
        assert!(r4.contains("\"desk-restore\""), "{r4}");

        // 4. Unlisted session -> 404
        let bad_body = r#"{"host":"local","session":"nonexistent"}"#;
        let r5 = send(format!(
            "POST /api/action/beam HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nX-Rex-Cockpit: 1\r\nContent-Length: {}\r\n\r\n{bad_body}",
            bad_body.len()
        ))
        .await;
        assert!(r5.starts_with("HTTP/1.1 404 Not Found"), "{r5}");

        // 5. Unreachable host -> 404
        let off_body = r#"{"host":"offline-host","session":"s-off"}"#;
        let r6 = send(format!(
            "POST /api/action/beam HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nX-Rex-Cockpit: 1\r\nContent-Length: {}\r\n\r\n{off_body}",
            off_body.len()
        ))
        .await;
        assert!(r6.starts_with("HTTP/1.1 404 Not Found"), "{r6}");

        // 6. Valid beam by session label -> 202 and resolves canonical session_id
        let ok_body = r#"{"host":"aspen1","session":"api"}"#;
        let r7 = send(format!(
            "POST /api/action/beam HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nX-Rex-Cockpit: 1\r\nContent-Length: {}\r\n\r\n{ok_body}",
            ok_body.len()
        ))
        .await;
        assert!(r7.starts_with("HTTP/1.1 202 Accepted"), "{r7}");
        assert!(r7.contains("\"session_id\":\"session:2\""), "{r7}");

        let actions = recorded.lock().unwrap().clone();
        assert_eq!(
            actions,
            vec![
                MeshAction::DeskSave,
                MeshAction::DeskRestore,
                MeshAction::Beam {
                    host: "aspen1".to_owned(),
                    session_id: "session:2".to_owned(),
                },
            ]
        );

        let _ = stop_tx.send(true);
        srv.await.unwrap().unwrap();
    }

    #[tokio::test]
    async fn path_proxy_rewrites_html_root_relative_urls_live_including_chunked() {
        let upstream = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let upstream_port = upstream.local_addr().unwrap().port();
        tokio::spawn(async move {
            while let Ok((mut sock, _)) = upstream.accept().await {
                tokio::spawn(async move {
                    let mut raw = Vec::new();
                    let mut tmp = [0u8; 4096];
                    loop {
                        let n = sock.read(&mut tmp).await.unwrap_or(0);
                        if n == 0 {
                            break;
                        }
                        raw.extend_from_slice(&tmp[..n]);
                        let s = String::from_utf8_lossy(&raw);
                        if let Some((hdrs, rest)) = s.split_once("\r\n\r\n") {
                            let content_len = hdrs
                                .lines()
                                .find_map(|l| {
                                    let (k, v) = l.split_once(':')?;
                                    if k.trim().eq_ignore_ascii_case("content-length") {
                                        v.trim().parse::<usize>().ok()
                                    } else {
                                        None
                                    }
                                })
                                .unwrap_or(0);
                            if rest.len() >= content_len {
                                break;
                            }
                        }
                    }
                    let req = String::from_utf8_lossy(&raw);
                    let first_line = req.lines().next().unwrap_or("");
                    let saw_accept_encoding = req
                        .lines()
                        .any(|l| l.to_ascii_lowercase().starts_with("accept-encoding:"));
                    let resp = if first_line.starts_with("GET /app ") {
                        let body = format!(
                            "<html><head><link href=\"/assets/app.css\"><script src=\"/@vite/client\"></script><a href=\"//cdn.example/x\">cdn</a><a href=\"/p/local/{upstream_port}/already\">ok</a></head><body>ae={saw_accept_encoding}</body></html>"
                        );
                        format!(
                            "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\n\r\n{body}",
                            body.len()
                        )
                    } else if first_line.starts_with("GET /chunked ") {
                        let part1 = "<html><link href=\"/assets/app.css\">";
                        let part2 = "<script src='/@vite/client'></script></html>";
                        format!(
                            "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nTransfer-Encoding: chunked\r\n\r\n{:x}\r\n{part1}\r\n{:x}\r\n{part2}\r\n0\r\n\r\n",
                            part1.len(),
                            part2.len()
                        )
                    } else {
                        let body = "<link href=\"/untouched\">";
                        format!(
                            "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Encoding: gzip\r\nContent-Length: {}\r\n\r\n{body}",
                            body.len()
                        )
                    };
                    let _ = sock.write_all(resp.as_bytes()).await;
                    let _ = sock.shutdown().await;
                });
            }
        });

        let mut map = BTreeMap::new();
        map.insert(
            "local".to_owned(),
            HostProbeResult {
                name: "local".to_owned(),
                host_id: None,
                local: true,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "session:1".to_owned(),
                    label: "vite".to_owned(),
                    status: "working".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: Vec::new(),
                    attention_message: None,
                    ports: vec![PortInfo {
                        port: upstream_port,
                        addr: "127.0.0.1".to_owned(),
                        process: "vite".to_owned(),
                        mesh_url: None,
                    }],
                }],
                configured_remote_hosts: Vec::new(),
            },
        );
        let cache = Arc::new(Mutex::new(map));
        let mesh_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let mesh_port = mesh_listener.local_addr().unwrap().port();
        let (stop_tx, stop_rx) = watch::channel(false);
        let srv = tokio::spawn(serve_port_mesh_listener(mesh_listener, cache, stop_rx));

        let send = |req: String| async move {
            let mut s = TcpStream::connect(("127.0.0.1", mesh_port)).await.unwrap();
            s.write_all(req.as_bytes()).await.unwrap();
            let mut out = String::new();
            s.read_to_string(&mut out).await.unwrap();
            out
        };

        // 1. Standard Content-Length text/html rewritten & Accept-Encoding stripped
        let r1 = send(format!(
            "GET /p/local/{upstream_port}/app HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\nAccept-Encoding: gzip, br\r\n\r\n"
        ))
        .await;
        assert!(r1.starts_with("HTTP/1.1 200 OK"), "{r1}");
        let (h1, b1) = r1.split_once("\r\n\r\n").unwrap();
        assert!(b1.contains("ae=false"), "{b1}");
        assert!(
            b1.contains(&format!("href=\"/p/local/{upstream_port}/assets/app.css\"")),
            "{b1}"
        );
        assert!(
            b1.contains(&format!("src=\"/p/local/{upstream_port}/@vite/client\"")),
            "{b1}"
        );
        assert!(b1.contains("href=\"//cdn.example/x\""), "{b1}");
        assert!(
            b1.contains(&format!("href=\"/p/local/{upstream_port}/already\"")),
            "{b1}"
        );
        assert!(
            h1.contains(&format!("Content-Length: {}", b1.len())),
            "Content-Length mismatch: head={h1}, body_len={}",
            b1.len()
        );

        // 2. Chunked text/html decoded, rewritten, Transfer-Encoding stripped, Content-Length set
        let r2 = send(format!(
            "GET /p/local/{upstream_port}/chunked HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n"
        ))
        .await;
        assert!(r2.starts_with("HTTP/1.1 200 OK"), "{r2}");
        let (h2, b2) = r2.split_once("\r\n\r\n").unwrap();
        assert!(
            !h2.to_ascii_lowercase().contains("transfer-encoding"),
            "{h2}"
        );
        assert!(
            h2.contains(&format!("Content-Length: {}", b2.len())),
            "{h2}"
        );
        assert!(
            b2.contains(&format!("href=\"/p/local/{upstream_port}/assets/app.css\"")),
            "{b2}"
        );
        assert!(
            b2.contains(&format!("src='/p/local/{upstream_port}/@vite/client'")),
            "{b2}"
        );

        // 3. Content-Encoding: gzip passed through untouched
        let r3 = send(format!(
            "GET /p/local/{upstream_port}/gzip HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n"
        ))
        .await;
        assert!(r3.contains("Content-Encoding: gzip"), "{r3}");
        assert!(r3.contains("href=\"/untouched\""), "{r3}");

        let _ = stop_tx.send(true);
        srv.await.unwrap().unwrap();
    }

    #[test]
    fn route_resolution_handles_theme_api_and_action_routes() {
        let hosts = sample_hosts();
        assert_eq!(
            resolve_mesh_route(Some("127.0.0.1:18080"), "GET", "/api/theme", &hosts, "aspen3"),
            MeshRoute::ThemeApi
        );
        assert_eq!(
            resolve_mesh_route(
                Some("aspen3-1.bison-tailor.ts.net:7444"),
                "GET",
                "/api/theme",
                &hosts,
                "aspen3"
            ),
            MeshRoute::ThemeApi
        );
        assert_eq!(
            resolve_mesh_route(
                Some("aspen3-1.bison-tailor.ts.net:7444"),
                "POST",
                "/api/action/theme",
                &hosts,
                "aspen3"
            ),
            MeshRoute::ActionTheme
        );
        assert_eq!(
            resolve_mesh_route(
                Some("127.0.0.1:18080"),
                "GET",
                "/api/action/theme",
                &hosts,
                "aspen3"
            ),
            MeshRoute::NotFound
        );
    }

    #[tokio::test]
    async fn theme_api_status_persistence_validation_sse_and_apply_dispatch() {
        use std::os::unix::fs::PermissionsExt;

        let dir = tempfile::tempdir().unwrap();
        let state_file = dir.path().join("onix-theme/state.json");
        let apply_marker = dir.path().join("apply-invocations.log");
        let fake_apply = dir.path().join("fake-onix-theme");
        std::fs::write(
            &fake_apply,
            format!(
                "#!/bin/sh\nprintf '%s\\n' \"$*\" >> {}\n",
                apply_marker.display()
            ),
        )
        .unwrap();
        std::fs::set_permissions(&fake_apply, std::fs::Permissions::from_mode(0o755)).unwrap();

        let mut map = BTreeMap::new();
        map.insert("local".to_owned(), sample_hosts().remove(0));
        let cache = Arc::new(Mutex::new(map));
        let executor: ActionExecutor = Arc::new(|_| Ok(()));
        let theme_cfg = ThemeSyncConfig {
            state_file: Some(state_file.clone()),
            apply_bin_override: Some(Some(fake_apply)),
        };

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let (stop_tx, stop_rx) = watch::channel(false);
        let srv = tokio::spawn(serve_port_mesh_listener_with_options(
            listener, cache, stop_rx, executor, theme_cfg,
        ));

        let send = |req: String| async move {
            let mut s = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
            s.write_all(req.as_bytes()).await.unwrap();
            let _ = s.shutdown().await;
            let mut out = String::new();
            match s.read_to_string(&mut out).await {
                Ok(_) => out,
                // On macOS/BSD, closing a server socket after an early 403 rejection
                // while unread POST body bytes remain in the kernel recv buffer can
                // emit ECONNRESET right after delivering the full HTTP response.
                Err(err)
                    if err.kind() == std::io::ErrorKind::ConnectionReset
                        && !out.is_empty() =>
                {
                    out
                }
                Err(err) => panic!("read_to_string failed: {err:?}"),
            }
        };

        // 1. GET /api/theme returns default state when state file does not exist yet
        let r_default = send(format!(
            "GET /api/theme HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n"
        ))
        .await;
        assert!(r_default.starts_with("HTTP/1.1 200 OK"), "{r_default}");
        let (_, b_default) = r_default.split_once("\r\n\r\n").unwrap();
        let v_default: Value = serde_json::from_str(b_default).unwrap();
        assert_eq!(v_default["pack"], "op-xy");
        assert_eq!(v_default["mode"], "dark");
        assert_eq!(v_default["density"], "studio");
        assert_eq!(v_default["shader"], "none");
        assert_eq!(v_default["source"], "default");
        assert_eq!(v_default["updated_at"], 0);
        assert_eq!(
            v_default["available_packs"],
            json!([
                "op-xy",
                "op-1-field",
                "braun-tp1",
                "e-ink-focus",
                "kanagawa",
                "tokyo-night"
            ])
        );

        // 2. GET /api/status embeds canonical theme object
        let r_status = send(
            "GET /api/status HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n"
                .to_owned(),
        )
        .await;
        assert!(r_status.starts_with("HTTP/1.1 200 OK"), "{r_status}");
        let (_, b_status) = r_status.split_once("\r\n\r\n").unwrap();
        let v_status: Value = serde_json::from_str(b_status).unwrap();
        assert_eq!(v_status["theme"]["pack"], "op-xy");
        assert_eq!(v_status["theme"]["mode"], "dark");
        assert_eq!(v_status["theme"]["density"], "studio");
        assert_eq!(v_status["theme"]["shader"], "none");

        // 3. Connect SSE client before posting theme updates to verify live `event: theme` broadcast
        let mut sse_sock = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
        sse_sock
            .write_all(
                b"GET /api/events HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\n\r\n",
            )
            .await
            .unwrap();
        let mut sse_buf = Vec::new();
        let mut chunk = [0u8; 2048];
        tokio::time::timeout(Duration::from_secs(3), async {
            loop {
                let n = sse_sock.read(&mut chunk).await.unwrap();
                assert!(n > 0);
                sse_buf.extend_from_slice(&chunk[..n]);
                let text = String::from_utf8_lossy(&sse_buf);
                if text.contains("event: status\ndata: ") && text.ends_with("\n\n") {
                    break;
                }
            }
        })
        .await
        .expect("timed out waiting for initial SSE status");

        // 4. CSRF rejection on POST /api/action/theme (missing X-Rex-Cockpit & bad Origin)
        let csrf_body = r#"{"pack":"op-1-field","source":"pixel"}"#;
        let r_csrf = send(format!(
            "POST /api/action/theme HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nContent-Length: {}\r\n\r\n{csrf_body}",
            csrf_body.len()
        ))
        .await;
        assert!(r_csrf.starts_with("HTTP/1.1 403 Forbidden"), "{r_csrf}");

        // 5. Valid POST from Pixel (Tailscale Host) infers `light` for `op-1-field`, persists,
        //    spawns detached `onix-theme apply`, and emits SSE `event: theme`
        let pixel_body = r#"{"pack":"op-1-field","density":"zen","shader":"subtle-grain","source":"pixel"}"#;
        let r_ok = send(format!(
            "POST /api/action/theme HTTP/1.1\r\nHost: aspen3-1.bison-tailor.ts.net:7444\r\nOrigin: https://aspen3-1.bison-tailor.ts.net:7444\r\nX-Rex-Cockpit: 1\r\nContent-Length: {}\r\n\r\n{pixel_body}",
            pixel_body.len()
        ))
        .await;
        assert!(r_ok.starts_with("HTTP/1.1 200 OK"), "{r_ok}");
        let (_, b_ok) = r_ok.split_once("\r\n\r\n").unwrap();
        let v_ok: Value = serde_json::from_str(b_ok).unwrap();
        assert_eq!(v_ok["ok"], true);
        assert_eq!(v_ok["theme"]["pack"], "op-1-field");
        assert_eq!(v_ok["theme"]["mode"], "light");
        assert_eq!(v_ok["theme"]["density"], "zen");
        assert_eq!(v_ok["theme"]["shader"], "subtle-grain");
        assert_eq!(v_ok["theme"]["source"], "pixel");
        assert!(v_ok["theme"]["updated_at"].as_u64().unwrap() > 0);

        // Verify atomic state file persisted with 0600 permissions and reloaded by GET /api/theme + GET /api/status
        let file_mode = std::fs::metadata(&state_file).unwrap().permissions().mode() & 0o777;
        assert_eq!(file_mode, 0o600);
        let persisted = theme_sync::load_theme_state_from_path(&state_file);
        assert_eq!(persisted.pack, "op-1-field");
        assert_eq!(persisted.mode, "light");

        let r_theme_after = send(format!(
            "GET /api/theme HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n"
        ))
        .await;
        let (_, b_theme_after) = r_theme_after.split_once("\r\n\r\n").unwrap();
        let v_theme_after: Value = serde_json::from_str(b_theme_after).unwrap();
        assert_eq!(v_theme_after["pack"], "op-1-field");
        assert_eq!(v_theme_after["mode"], "light");

        let r_status_after = send(format!(
            "GET /api/status HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n"
        ))
        .await;
        let (_, b_status_after) = r_status_after.split_once("\r\n\r\n").unwrap();
        let v_status_after: Value = serde_json::from_str(b_status_after).unwrap();
        assert_eq!(v_status_after["theme"]["pack"], "op-1-field");
        assert_eq!(v_status_after["theme"]["mode"], "light");

        // Verify immediate SSE `event: theme` broadcast arrived on open `/api/events` stream
        let mut live_sse = Vec::new();
        tokio::time::timeout(Duration::from_secs(2), async {
            loop {
                let n = sse_sock.read(&mut chunk).await.unwrap();
                assert!(n > 0);
                live_sse.extend_from_slice(&chunk[..n]);
                let text = String::from_utf8_lossy(&live_sse);
                if text.contains("event: theme\ndata: ") && text.contains("\"op-1-field\"") {
                    break;
                }
            }
        })
        .await
        .expect("timed out waiting for immediate SSE theme broadcast");

        // Verify detached apply script ran with strictly allowlisted arguments
        let apply_log = tokio::time::timeout(Duration::from_secs(3), async {
            loop {
                if let Ok(text) = std::fs::read_to_string(&apply_marker)
                    && text.contains("--source pixel")
                {
                    return text;
                }
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        })
        .await
        .expect("timed out waiting for detached onix-theme apply");
        assert_eq!(
            apply_log.trim(),
            "apply --no-notify-daemon --pack op-1-field --mode light --density zen --shader subtle-grain --source pixel"
        );

        // 6. POST from source == "desktop" updates state without re-spawning onix-theme apply
        let desktop_body = r#"{"pack":"tokyo-night","source":"desktop"}"#;
        let r_desk = send(format!(
            "POST /api/action/theme HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nX-Rex-Cockpit: 1\r\nContent-Length: {}\r\n\r\n{desktop_body}",
            desktop_body.len()
        ))
        .await;
        assert!(r_desk.starts_with("HTTP/1.1 200 OK"), "{r_desk}");
        let (_, b_desk) = r_desk.split_once("\r\n\r\n").unwrap();
        let v_desk: Value = serde_json::from_str(b_desk).unwrap();
        assert_eq!(v_desk["theme"]["pack"], "tokyo-night");
        assert_eq!(v_desk["theme"]["mode"], "dark");
        // Density & shader preserved from previous state
        assert_eq!(v_desk["theme"]["density"], "zen");
        assert_eq!(v_desk["theme"]["shader"], "subtle-grain");
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert_eq!(
            std::fs::read_to_string(&apply_marker).unwrap().lines().count(),
            1,
            "source == desktop must not spawn onix-theme apply"
        );

        // 7. Strict 400 rejections: invalid pack, density, shader, shell-injection, oversized body
        let invalid_payloads = [
            r#"{"pack":"solarized","source":"pixel"}"#,
            r#"{"pack":"op-xy","mode":"sepia","source":"pixel"}"#,
            r#"{"pack":"op-xy","density":"ultra-wide","source":"pixel"}"#,
            r#"{"pack":"op-xy","shader":"bloom","source":"pixel"}"#,
            r#"{"pack":"op-xy; touch /tmp/pwned","source":"pixel"}"#,
            r#"{"pack":"op-xy","source":"pixel; rm -rf /"}"#,
            r#"{"pack":"op-xy","source":"$(whoami)"}"#,
            r#"{"source":"pixel"}"#,
            r#"not-json"#,
        ];
        for bad in invalid_payloads {
            let resp = send(format!(
                "POST /api/action/theme HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nX-Rex-Cockpit: 1\r\nContent-Length: {}\r\n\r\n{bad}",
                bad.len()
            ))
            .await;
            assert!(
                resp.starts_with("HTTP/1.1 400 Bad Request"),
                "expected 400 for payload {bad}, got: {resp}"
            );
            let (_, body) = resp.split_once("\r\n\r\n").unwrap();
            let v: Value = serde_json::from_str(body).unwrap();
            assert_eq!(v["ok"], false);
        }

        // Oversized body (> 4096 bytes) -> 400
        let huge = format!(r#"{{"pack":"op-xy","source":"{}"}}"#, "a".repeat(5000));
        let r_huge = send(format!(
            "POST /api/action/theme HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nX-Rex-Cockpit: 1\r\nContent-Length: {}\r\n\r\n{huge}",
            huge.len()
        ))
        .await;
        assert!(
            r_huge.starts_with("HTTP/1.1 400 Bad Request"),
            "expected 400 for oversized body, got: {r_huge}"
        );

        let _ = stop_tx.send(true);
        let mut rest = Vec::new();
        let _ = tokio::time::timeout(Duration::from_secs(2), sse_sock.read_to_end(&mut rest)).await;
        srv.await.unwrap().unwrap();
    }

    #[tokio::test]
    async fn continuity_api_csrf_roundtrips_drops_and_sse_events() {
        let tmp = tempfile::tempdir().unwrap();
        let continuity = Arc::new(ContinuityStore::with_dirs(
            "britton-desktop".to_owned(),
            tmp.path().join("FromPixel"),
            tmp.path().join("outgoing"),
        ));
        let clipboard = Arc::new(Mutex::new(SharedClipboardState::default()));
        let cache = Arc::new(Mutex::new(BTreeMap::new()));
        let notified_drops = Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
        let notified_clone = Arc::clone(&notified_drops);
        let drop_cb: DropNotifyCallback = Arc::new(move |rec| {
            if let Some(ref p) = rec.saved_path {
                notified_clone.lock().unwrap().push(p.clone());
            }
        });

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let (stop_tx, stop_rx) = watch::channel(false);
        let srv = tokio::spawn(serve_port_mesh_listener_with_hooks(
            listener,
            cache,
            Arc::clone(&clipboard),
            Arc::clone(&continuity),
            stop_rx,
            Arc::new(|_| Ok(())),
            drop_cb,
            ThemeSyncConfig::default(),
            Arc::new(default_disown_all),
        ));

        let send_raw = |req: String| async move {
            let mut s = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
            s.write_all(req.as_bytes()).await.unwrap();
            let mut out = Vec::new();
            s.read_to_end(&mut out).await.unwrap();
            out
        };
        let send = |req: String| async move { String::from_utf8(send_raw(req).await).unwrap() };

        // 1. Host rebind protection rejects evil Host on GET /api/continuity/state.
        let r_host = send(
            "GET /api/continuity/state HTTP/1.1\r\nHost: evil.example.com\r\n\r\n".to_owned(),
        )
        .await;
        assert!(r_host.starts_with("HTTP/1.1 403 Forbidden"), "{r_host}");

        // 2. CSRF protection rejects POST /api/continuity/* without valid headers or mismatched Origin.
        for path in [
            "/api/continuity/presence",
            "/api/continuity/clipboard",
            "/api/continuity/notifications",
            "/api/continuity/notif-reply",
            "/api/continuity/notif-reply-ack",
            "/api/continuity/drop",
            "/api/continuity/drop-ack",
        ] {
            let r_no_hdr = send(format!(
                "POST {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nContent-Length: 2\r\n\r\n{{}}"
            ))
            .await;
            assert!(
                r_no_hdr.starts_with("HTTP/1.1 403 Forbidden"),
                "{path} missing hdr: {r_no_hdr}"
            );
            let r_evil_origin = send(format!(
                "POST {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: https://evil.example\r\nX-Rex-Cockpit: 1\r\nContent-Length: 2\r\n\r\n{{}}"
            ))
            .await;
            assert!(
                r_evil_origin.starts_with("HTTP/1.1 403 Forbidden"),
                "{path} evil origin: {r_evil_origin}"
            );
        }

        // 3. Open SSE connection BEFORE mutations and verify initial `event: continuity` arrives.
        let mut sse = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
        sse.write_all(
            format!("GET /api/events HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n").as_bytes(),
        )
        .await
        .unwrap();
        let mut sse_buf = Vec::new();
        let mut sse_tmp = [0u8; 4096];
        let deadline = tokio::time::Instant::now() + Duration::from_secs(2);
        while tokio::time::Instant::now() < deadline {
            let text = String::from_utf8_lossy(&sse_buf);
            if text.contains("event: status\n") && text.contains("event: continuity\n") {
                break;
            }
            let n = tokio::time::timeout(Duration::from_millis(500), sse.read(&mut sse_tmp))
                .await
                .unwrap()
                .unwrap();
            assert!(n > 0);
            sse_buf.extend_from_slice(&sse_tmp[..n]);
        }
        let initial_sse = String::from_utf8_lossy(&sse_buf).into_owned();
        assert!(
            initial_sse.contains("event: continuity\ndata: "),
            "{initial_sse}"
        );

        // 4. POST /api/continuity/presence updates state AND pushes live SSE `event: continuity`.
        let pres_body = serde_json::to_string(&json!({
            "device_id": "comet",
            "device_name": "Pixel 9 Pro Fold",
            "platform": "android",
            "active": true,
            "kind": "webapp",
            "title": "Rust Docs",
            "url": "https://doc.rust-lang.org"
        }))
        .unwrap();
        let r_pres = send(format!(
            "POST /api/continuity/presence HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Rex-Client: rex-bridge\r\nContent-Length: {}\r\n\r\n{pres_body}",
            pres_body.len()
        ))
        .await;
        assert!(r_pres.starts_with("HTTP/1.1 200 OK"), "{r_pres}");

        let mut live_sse_buf = Vec::new();
        let live_deadline = tokio::time::Instant::now() + Duration::from_secs(2);
        while tokio::time::Instant::now() < live_deadline {
            let text = String::from_utf8_lossy(&live_sse_buf);
            if text.contains("event: continuity\n") && text.contains("Rust Docs") {
                break;
            }
            let n = tokio::time::timeout(Duration::from_millis(500), sse.read(&mut sse_tmp))
                .await
                .unwrap()
                .unwrap();
            assert!(n > 0);
            live_sse_buf.extend_from_slice(&sse_tmp[..n]);
        }
        assert!(
            String::from_utf8_lossy(&live_sse_buf).contains("Rust Docs"),
            "{}",
            String::from_utf8_lossy(&live_sse_buf)
        );
        drop(sse);

        // 5. POST /api/clipboard AND POST /api/continuity/clipboard both populate the 15-item ring.
        let c1 = r#"{"text":"from legacy endpoint"}"#;
        let r_c1 = send(format!(
            "POST /api/clipboard HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Rex-Client: rex-bridge\r\nContent-Length: {}\r\n\r\n{c1}",
            c1.len()
        ))
        .await;
        assert!(r_c1.starts_with("HTTP/1.1 200 OK"), "{r_c1}");

        let c2 = r#"{"source":"comet","text":"from continuity endpoint","is_otp":false}"#;
        let r_c2 = send(format!(
            "POST /api/continuity/clipboard HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nX-Rex-Cockpit: 1\r\nContent-Length: {}\r\n\r\n{c2}",
            c2.len()
        ))
        .await;
        assert!(r_c2.starts_with("HTTP/1.1 200 OK"), "{r_c2}");

        let r_cget = send(format!(
            "GET /api/continuity/clipboard HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n"
        ))
        .await;
        let (_, b_cget) = r_cget.split_once("\r\n\r\n").unwrap();
        let v_cget: Value = serde_json::from_str(b_cget).unwrap();
        assert_eq!(v_cget["current"]["text"], "from continuity endpoint");
        assert_eq!(v_cget["history"].as_array().unwrap().len(), 2);
        assert_eq!(v_cget["history"][1]["text"], "from legacy endpoint");

        // 6. POST /api/continuity/notifications with OTP auto-pushes OTP to clipboard ring + SharedClipboardState.
        let n_body = serde_json::to_string(&json!({
            "device_id": "comet",
            "notifications": [{
                "key": "0|com.msg|1",
                "package_name": "com.msg",
                "app_label": "Messages",
                "title": "Auth",
                "text": "Code: 918273",
                "otp_code": "918273",
                "can_reply": true
            }]
        }))
        .unwrap();
        let r_n = send(format!(
            "POST /api/continuity/notifications HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Rex-Client: rex-bridge\r\nContent-Length: {}\r\n\r\n{n_body}",
            n_body.len()
        ))
        .await;
        assert!(r_n.starts_with("HTTP/1.1 200 OK"), "{r_n}");
        assert_eq!(clipboard.lock().await.text, "918273");
        assert_eq!(continuity.latest_clipboard_text().as_deref(), Some("918273"));

        // 7. POST /api/continuity/notif-reply & notif-reply-ack roundtrip.
        let rep_body = r#"{"device_id":"comet","notif_key":"0|com.msg|1","text":"omw"}"#;
        let r_rep = send(format!(
            "POST /api/continuity/notif-reply HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nX-Rex-Cockpit: 1\r\nContent-Length: {}\r\n\r\n{rep_body}",
            rep_body.len()
        ))
        .await;
        assert!(r_rep.starts_with("HTTP/1.1 200 OK"), "{r_rep}");
        let (_, b_rep) = r_rep.split_once("\r\n\r\n").unwrap();
        let v_rep: Value = serde_json::from_str(b_rep).unwrap();
        let reply_id = v_rep["reply"]["reply_id"].as_str().unwrap().to_owned();

        let ack_body = serde_json::to_string(&json!({ "reply_id": reply_id })).unwrap();
        let r_ack = send(format!(
            "POST /api/continuity/notif-reply-ack HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Rex-Client: rex-bridge\r\nContent-Length: {}\r\n\r\n{ack_body}",
            ack_body.len()
        ))
        .await;
        assert!(r_ack.starts_with("HTTP/1.1 200 OK"), "{r_ack}");
        let (_, b_ack) = r_ack.split_once("\r\n\r\n").unwrap();
        let v_ack: Value = serde_json::from_str(b_ack).unwrap();
        assert_eq!(v_ack["removed"], true);

        // 8. Desktop drop saves file, updates clipboard state, and invokes drop_notify callback.
        let payload_b64 = base64::engine::general_purpose::STANDARD.encode(b"pixel-photo-bytes");
        let drop_desk_body = serde_json::to_string(&json!({
            "from_device": "comet",
            "target_device": "desktop",
            "filename": "shot.png",
            "mime": "image/png",
            "data_base64": payload_b64
        }))
        .unwrap();
        let r_dd = send(format!(
            "POST /api/continuity/drop HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Rex-Client: rex-bridge\r\nContent-Length: {}\r\n\r\n{drop_desk_body}",
            drop_desk_body.len()
        ))
        .await;
        assert!(r_dd.starts_with("HTTP/1.1 200 OK"), "{r_dd}");
        let (_, b_dd) = r_dd.split_once("\r\n\r\n").unwrap();
        let v_dd: Value = serde_json::from_str(b_dd).unwrap();
        let saved_path = v_dd["drop"]["saved_path"].as_str().unwrap();
        assert_eq!(std::fs::read(saved_path).unwrap(), b"pixel-photo-bytes");
        assert_eq!(
            notified_drops.lock().unwrap().as_slice(),
            &[saved_path.to_owned()]
        );
        assert_eq!(clipboard.lock().await.text, saved_path);

        // 9. Outgoing phone drop: GET /api/continuity/drop/file?id=... AND /api/continuity/drops/<id>
        //    stream bytes + headers, drop-ack deletes it.
        let out_b64 = base64::engine::general_purpose::STANDARD.encode(b"\x89PNG\r\n\x1a\nhello");
        let drop_phone_body = serde_json::to_string(&json!({
            "from_device": "britton-desktop",
            "target_device": "comet",
            "filename": "chart.png",
            "mime": "image/png",
            "data_base64": out_b64
        }))
        .unwrap();
        let r_dp = send(format!(
            "POST /api/continuity/drop HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nX-Rex-Cockpit: 1\r\nContent-Length: {}\r\n\r\n{drop_phone_body}",
            drop_phone_body.len()
        ))
        .await;
        assert!(r_dp.starts_with("HTTP/1.1 200 OK"), "{r_dp}");
        let (_, b_dp) = r_dp.split_once("\r\n\r\n").unwrap();
        let v_dp: Value = serde_json::from_str(b_dp).unwrap();
        let drop_id = v_dp["drop"]["drop_id"].as_str().unwrap().to_owned();
        let dl_url = v_dp["drop"]["download_url"].as_str().unwrap().to_owned();
        assert!(dl_url.starts_with("/api/continuity/drop/file?id="));

        for req_path in [dl_url.clone(), format!("/api/continuity/drops/{drop_id}")] {
            let raw_dl = send_raw(format!(
                "GET {req_path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n"
            ))
            .await;
            let sep = raw_dl.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
            let dl_head = std::str::from_utf8(&raw_dl[..sep]).unwrap();
            let dl_body = &raw_dl[sep + 4..];
            assert!(dl_head.starts_with("HTTP/1.1 200 OK"), "{dl_head}");
            assert!(dl_head.contains("Content-Type: image/png"), "{dl_head}");
            assert!(
                dl_head.contains("Content-Disposition: attachment; filename=\"chart.png\""),
                "{dl_head}"
            );
            assert!(
                dl_head.contains("X-Content-Type-Options: nosniff"),
                "{dl_head}"
            );
            assert_eq!(dl_body, b"\x89PNG\r\n\x1a\nhello");
        }

        let dack_body = serde_json::to_string(&json!({ "drop_id": drop_id })).unwrap();
        let r_dack = send(format!(
            "POST /api/continuity/drop-ack HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Rex-Client: rex-bridge\r\nContent-Length: {}\r\n\r\n{dack_body}",
            dack_body.len()
        ))
        .await;
        assert!(r_dack.starts_with("HTTP/1.1 200 OK"), "{r_dack}");

        // Subsequent GET returns 404 after ack.
        let r_dl_gone = send(format!(
            "GET {dl_url} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n"
        ))
        .await;
        assert!(
            r_dl_gone.starts_with("HTTP/1.1 404 Not Found"),
            "{r_dl_gone}"
        );

        let _ = stop_tx.send(true);
        srv.await.unwrap().unwrap();
    }

    #[test]
    fn custom_port_mesh_port_18088_blocks_self_loop_and_allows_18080_and_formats_urls() {
        let hosts = vec![
            HostProbeResult {
                name: "local".to_owned(),
                host_id: None,
                local: true,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "session:1".to_owned(),
                    label: "traefik".to_owned(),
                    status: "working".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: Vec::new(),
                    attention_message: None,
                    ports: vec![
                        PortInfo {
                            port: 18080,
                            addr: "127.0.0.1".to_owned(),
                            process: "traefik".to_owned(),
                            mesh_url: None,
                        },
                        PortInfo {
                            port: 18088,
                            addr: "127.0.0.1".to_owned(),
                            process: "rex-niri".to_owned(),
                            mesh_url: None,
                        },
                    ],
                }],
                configured_remote_hosts: Vec::new(),
            },
            HostProbeResult {
                name: "aspen1".to_owned(),
                host_id: None,
                local: false,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "session:2".to_owned(),
                    label: "app".to_owned(),
                    status: "idle".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: Vec::new(),
                    attention_message: None,
                    ports: vec![PortInfo {
                        port: 18080,
                        addr: "127.0.0.1".to_owned(),
                        process: "app".to_owned(),
                        mesh_url: None,
                    }],
                }],
                configured_remote_hosts: Vec::new(),
            },
        ];

        assert_eq!(parse_port_mesh_port(Some("18088")), Some(18088));

        // Self-loop on configured mesh_port (18088) is blocked on both path and subdomain routes.
        assert_eq!(
            resolve_mesh_route_with_mesh_port(
                Some("britton-desktop.bison-tailor.ts.net:7444"),
                "GET",
                "/p/local/18088/",
                &hosts,
                "britton-desktop",
                Some(18088),
            ),
            MeshRoute::NotFound
        );
        assert_eq!(
            resolve_mesh_route_with_mesh_port(
                Some("18088.local.localhost:18088"),
                "GET",
                "/",
                &hosts,
                "britton-desktop",
                Some(18088),
            ),
            MeshRoute::NotFound
        );

        // Port 18080 on local or remote is allowed when Port Mesh runs on 18088.
        assert!(matches!(
            resolve_mesh_route_with_mesh_port(
                Some("britton-desktop.bison-tailor.ts.net:7444"),
                "GET",
                "/p/local/18080/",
                &hosts,
                "britton-desktop",
                Some(18088),
            ),
            MeshRoute::PathProxy { ref target, .. } if target.port == 18080 && target.local
        ));
        assert!(matches!(
            resolve_mesh_route_with_mesh_port(
                Some("britton-desktop.bison-tailor.ts.net:7444"),
                "GET",
                "/p/aspen1/18080/",
                &hosts,
                "britton-desktop",
                Some(18088),
            ),
            MeshRoute::PathProxy { ref target, .. } if target.port == 18080 && !target.local
        ));

        let ports_json = render_ports_json_with_base_url(&hosts, 18088, None);
        assert_eq!(ports_json["mesh_port"], 18088);
        assert_eq!(ports_json["local_url"], "http://127.0.0.1:18088");
        assert_eq!(
            ports_json["ports"][0]["mesh_url"],
            "http://18080.local.localhost:18088"
        );
    }

    #[test]
    fn status_json_includes_host_id_and_session_block_id() {
        let hosts = sample_hosts();
        let status = render_status_json_with_base_url(
            &hosts,
            18088,
            Some("https://britton-desktop.bison-tailor.ts.net:7444"),
        );
        assert_eq!(status["hosts"][0]["name"], "local");
        assert_eq!(status["hosts"][0]["host_id"], "host:local-bd");
        assert_eq!(status["hosts"][1]["name"], "aspen1");
        assert_eq!(status["hosts"][1]["host_id"], "host:aspen1-id");

        // `web-app` is working (rank 2), `api` is idle (rank 4).
        assert_eq!(status["sessions"][0]["id"], "session:1");
        assert_eq!(status["sessions"][0]["host_id"], "host:local-bd");
        assert_eq!(status["sessions"][0]["block_id"], "block:local-1");
        assert_eq!(status["sessions"][1]["id"], "session:2");
        assert_eq!(status["sessions"][1]["host_id"], "host:aspen1-id");
        assert!(status["sessions"][1].get("block_id").is_none());
    }

    #[test]
    fn csrf_allows_native_rex_bridge_without_origin_and_blocks_cross_site_origins() {
        let mk_bridge =
            |host: Option<&str>, origin: Option<&str>, referer: Option<&str>| ParsedHttpHead {
                method: "POST".to_owned(),
                target: "/api/action/disown-all".to_owned(),
                host: host.map(str::to_owned),
                origin: origin.map(str::to_owned),
                referer: referer.map(str::to_owned),
                rex_cockpit: None,
                rex_client: Some("rex-bridge".to_owned()),
                content_type: Some("application/json".to_owned()),
                content_length: Some(2),
            };

        // Native Android `HttpURLConnection` sends `X-Rex-Client: rex-bridge` and no Origin/Referer.
        assert!(validate_action_post(&mk_bridge(
            Some("britton-desktop.bison-tailor.ts.net:7444"),
            None,
            None,
        )));
        assert!(validate_action_post(&mk_bridge(
            Some("127.0.0.1:18088"),
            None,
            None,
        )));
        // Same-origin Origin with X-Rex-Client is also allowed.
        assert!(validate_action_post(&mk_bridge(
            Some("britton-desktop.bison-tailor.ts.net:7444"),
            Some("https://britton-desktop.bison-tailor.ts.net:7444"),
            None,
        )));

        // Cross-site browser Origin is ALWAYS rejected even if X-Rex-Client is set.
        assert!(!validate_action_post(&mk_bridge(
            Some("britton-desktop.bison-tailor.ts.net:7444"),
            Some("https://evil.example.com"),
            None,
        )));
        assert!(!validate_action_post(&mk_bridge(
            Some("127.0.0.1:18088"),
            Some("http://127.0.0.1:9999"),
            None,
        )));
        // Missing Origin + present Referer is rejected to prevent browser bypasses.
        assert!(!validate_action_post(&mk_bridge(
            Some("britton-desktop.bison-tailor.ts.net:7444"),
            None,
            Some("https://evil.example.com/page"),
        )));
        // Disallowed Host header is rejected even with X-Rex-Client.
        assert!(!validate_action_post(&mk_bridge(
            Some("evil.example.com"),
            None,
            None,
        )));
    }

    #[tokio::test]
    async fn android_companion_disown_clipboard_and_voice_dispatch_endpoints() {
        let mut map = BTreeMap::new();
        for h in sample_hosts() {
            map.insert(h.name.clone(), h);
        }
        let cache = Arc::new(Mutex::new(map));
        let clipboard = Arc::new(Mutex::new(SharedClipboardState::default()));
        let recorded = Arc::new(std::sync::Mutex::new(Vec::<MeshAction>::new()));
        let rec_clone = Arc::clone(&recorded);
        let executor: ActionExecutor = Arc::new(move |act| {
            rec_clone.lock().unwrap().push(act);
            Ok(())
        });
        let disown_calls = Arc::new(AtomicUsize::new(0));
        let disown_clone = Arc::clone(&disown_calls);
        let disown_exec: DisownExecutor = Arc::new(move || {
            disown_clone.fetch_add(1, Ordering::AcqRel);
            3
        });

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let (stop_tx, stop_rx) = watch::channel(false);
        let srv = tokio::spawn(serve_port_mesh_listener_with_hooks(
            listener,
            cache,
            Arc::clone(&clipboard),
            Arc::new(ContinuityStore::new()),
            stop_rx,
            executor,
            Arc::new(|_| {}),
            ThemeSyncConfig::default(),
            disown_exec,
        ));

        let send = |req: String| async move {
            let mut s = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
            s.write_all(req.as_bytes()).await.unwrap();
            let _ = s.shutdown().await;
            let mut out = String::new();
            match s.read_to_string(&mut out).await {
                Ok(_) => out,
                // On macOS/BSD, closing a server socket after an early 403 rejection
                // while unread POST body bytes remain in the kernel recv buffer can
                // emit ECONNRESET right after delivering the full HTTP response.
                Err(err)
                    if err.kind() == std::io::ErrorKind::ConnectionReset
                        && !out.is_empty() =>
                {
                    out
                }
                Err(err) => panic!("read_to_string failed: {err:?}"),
            }
        };

        // 1. POST /api/action/disown-all with X-Rex-Client: rex-bridge (no Origin) succeeds.
        let r_disown = send(format!(
            "POST /api/action/disown-all HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Rex-Client: rex-bridge\r\nContent-Length: 2\r\n\r\n{{}}"
        ))
        .await;
        assert!(r_disown.starts_with("HTTP/1.1 200 OK"), "{r_disown}");
        let (_, b_disown) = r_disown.split_once("\r\n\r\n").unwrap();
        let v_disown: Value = serde_json::from_str(b_disown).unwrap();
        assert_eq!(v_disown["ok"], true);
        assert_eq!(v_disown["disowned"], 3);
        assert_eq!(disown_calls.load(Ordering::Acquire), 1);

        // 2. Cross-site Origin on disown-all is rejected with 403.
        let r_csrf = send(format!(
            "POST /api/action/disown-all HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: https://evil.example\r\nX-Rex-Client: rex-bridge\r\nContent-Length: 2\r\n\r\n{{}}"
        ))
        .await;
        assert!(r_csrf.starts_with("HTTP/1.1 403 Forbidden"), "{r_csrf}");

        // 3. GET /api/clipboard initially empty, POST updates it, GET returns updated buffer.
        let r_clip0 = send(format!(
            "GET /api/clipboard HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n"
        ))
        .await;
        assert!(r_clip0.starts_with("HTTP/1.1 200 OK"), "{r_clip0}");
        let (_, b_clip0) = r_clip0.split_once("\r\n\r\n").unwrap();
        let v_clip0: Value = serde_json::from_str(b_clip0).unwrap();
        assert_eq!(v_clip0["text"], "");
        assert_eq!(v_clip0["updated_ms"], 0);

        let clip_body = r#"{"text":"hello from pixel"}"#;
        let r_clip_post = send(format!(
            "POST /api/clipboard HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Rex-Client: rex-bridge\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{clip_body}",
            clip_body.len()
        ))
        .await;
        assert!(r_clip_post.starts_with("HTTP/1.1 200 OK"), "{r_clip_post}");
        let (_, b_clip_post) = r_clip_post.split_once("\r\n\r\n").unwrap();
        let v_clip_post: Value = serde_json::from_str(b_clip_post).unwrap();
        assert_eq!(v_clip_post["ok"], true);
        assert_eq!(v_clip_post["bytes"], 16);
        assert!(v_clip_post["updated_ms"].as_u64().unwrap() > 0);

        let r_clip1 = send(format!(
            "GET /api/clipboard HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n"
        ))
        .await;
        let (_, b_clip1) = r_clip1.split_once("\r\n\r\n").unwrap();
        let v_clip1: Value = serde_json::from_str(b_clip1).unwrap();
        assert_eq!(v_clip1["text"], "hello from pixel");
        assert_eq!(v_clip1["updated_ms"], v_clip_post["updated_ms"]);

        // Oversized clipboard (> 256 KiB) is rejected cleanly.
        let huge_text = "x".repeat(MAX_MESH_CLIPBOARD_BYTES + 1);
        let huge_body = serde_json::to_string(&json!({ "text": huge_text })).unwrap();
        let r_clip_huge = send(format!(
            "POST /api/clipboard HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Rex-Client: rex-bridge\r\nContent-Length: {}\r\n\r\n{huge_body}",
            huge_body.len()
        ))
        .await;
        assert!(
            r_clip_huge.starts_with("HTTP/1.1 400 Bad Request"),
            "{r_clip_huge}"
        );

        // 4. POST /api/action/voice-dispatch: disown, beam, and fallback with no blocked session.
        let v_disown_body = r#"{"text":"disown"}"#;
        let r_vd = send(format!(
            "POST /api/action/voice-dispatch HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Rex-Client: rex-bridge\r\nContent-Length: {}\r\n\r\n{v_disown_body}",
            v_disown_body.len()
        ))
        .await;
        assert!(r_vd.starts_with("HTTP/1.1 200 OK"), "{r_vd}");
        let (_, b_vd) = r_vd.split_once("\r\n\r\n").unwrap();
        let j_vd: Value = serde_json::from_str(b_vd).unwrap();
        assert_eq!(j_vd["ok"], true);
        assert_eq!(j_vd["intent"], "disown");
        assert_eq!(j_vd["disowned"], 3);

        let v_beam_body = r#"{"text":"beam api"}"#;
        let r_vb = send(format!(
            "POST /api/action/voice-dispatch HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Rex-Client: rex-bridge\r\nContent-Length: {}\r\n\r\n{v_beam_body}",
            v_beam_body.len()
        ))
        .await;
        assert!(r_vb.starts_with("HTTP/1.1 200 OK"), "{r_vb}");
        let (_, b_vb) = r_vb.split_once("\r\n\r\n").unwrap();
        let j_vb: Value = serde_json::from_str(b_vb).unwrap();
        assert_eq!(j_vb["ok"], true);
        assert_eq!(j_vb["intent"], "beam");
        assert_eq!(j_vb["host"], "aspen1");
        assert_eq!(j_vb["session_id"], "session:2");
        assert_eq!(
            recorded.lock().unwrap().as_slice(),
            &[MeshAction::Beam {
                host: "aspen1".to_owned(),
                session_id: "session:2".to_owned()
            }]
        );

        let v_fb_body = r#"{"text":"fix the compiler error"}"#;
        let r_vfb = send(format!(
            "POST /api/action/voice-dispatch HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nX-Rex-Client: rex-bridge\r\nContent-Length: {}\r\n\r\n{v_fb_body}",
            v_fb_body.len()
        ))
        .await;
        assert!(r_vfb.starts_with("HTTP/1.1 404 Not Found"), "{r_vfb}");
        let (_, b_vfb) = r_vfb.split_once("\r\n\r\n").unwrap();
        let j_vfb: Value = serde_json::from_str(b_vfb).unwrap();
        assert_eq!(j_vfb["ok"], false);
        assert_eq!(
            j_vfb["error"],
            "no blocked session; prefix with 'tell <session> ...' or 'spawn ...'"
        );

        let _ = stop_tx.send(true);
        srv.await.unwrap().unwrap();
    }
}
