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
use serde_json::{Value, json};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::process::{Child, Command};
use tokio::sync::{Mutex, watch};
use url::Url;

use crate::endpoint::local_hostname;
use crate::status::HostProbeResult;
use crate::tunnels::{
    build_ssh_port_forward_args, lookup_ssh_endpoint_for_host, pick_free_local_port,
};
use crate::validate::{sanitize_slug, validate_host_label};

pub const DEFAULT_PORT_MESH_PORT: u16 = 18080;
pub const PORT_MESH_ENV: &str = "REX_NIRI_PORT_MESH_PORT";
pub const PORT_MESH_BASE_URL_ENV: &str = "REX_NIRI_PORT_MESH_BASE_URL";
const MAX_HTTP_HEAD_BYTES: usize = 64 * 1024;
const HTTP_HEAD_TIMEOUT: Duration = Duration::from_secs(5);
const UPSTREAM_HEAD_TIMEOUT: Duration = Duration::from_secs(60);
const IDLE_TUNNEL_TTL: Duration = Duration::from_secs(600);
const REAP_INTERVAL: Duration = Duration::from_secs(30);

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
    Manifest,
    Icon,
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
}

/// Parses HTTP method, request target, and `Host` header from raw request head bytes.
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
    for line in lines {
        if line.is_empty() {
            break;
        }
        if let Some((name, val)) = line.split_once(':')
            && name.trim().eq_ignore_ascii_case("host")
        {
            ensure!(host.is_none(), "duplicate Host header");
            host = Some(val.trim().to_owned());
        }
    }

    Ok(ParsedHttpHead {
        method,
        target,
        host,
    })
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
    if port_num == 0 || port_num == DEFAULT_PORT_MESH_PORT {
        return MeshRoute::NotFound;
    }

    let Some(host) = hosts
        .iter()
        .find(|h| h.reachable && host_matches_path_label(h, host_seg, local_hostname))
    else {
        return MeshRoute::NotFound;
    };
    if host.local && mesh_port.is_some_and(|mp| mp == port_num) {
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

fn resolve_mesh_route_with_mesh_port(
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
            match path_only {
                "/" => return MeshRoute::Dashboard,
                "/api/ports" => return MeshRoute::DashboardApi,
                "/api/status" => return MeshRoute::StatusApi,
                "/manifest.webmanifest" => return MeshRoute::Manifest,
                "/icon.svg" => return MeshRoute::Icon,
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

    if let Ok(port_num) = first.parse::<u16>() {
        if port_num == 0 {
            return MeshRoute::NotFound;
        }
        return find_host_port_target(host, port_num).map_or(MeshRoute::NotFound, MeshRoute::Proxy);
    }

    for sess in &host.sessions {
        let label_slug = sanitize_slug(&sess.label, "default");
        let id_slug = sanitize_slug(&sess.id, "default");
        if (label_slug == first || id_slug == first)
            && let Some(port_info) = sess.ports.first()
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

fn escape_html(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            _ => out.push(ch),
        }
    }
    out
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
        host_rows.push(json!({
            "name": host.name,
            "local": host.local,
            "reachable": host.reachable,
            "session_count": host.sessions.len(),
            "attention_count": host_attention,
        }));
        if !host.reachable {
            continue;
        }
        for sess in &host.sessions {
            let rank = session_status_rank(&sess.status);
            let port_nums: Vec<u16> = sess.ports.iter().map(|p| p.port).collect();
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
    let parsed_base = parse_port_mesh_base_url(base_url);
    let request_is_ts_net = request_host
        .and_then(|h| validate_mesh_host_header(Some(h)))
        .is_some_and(|h| is_valid_ts_net_host(&h));
    let prefer_path_links = parsed_base.is_some() || request_is_ts_net;

    let mut host_chips_html = String::new();
    let mut sorted_sessions: Vec<(u8, &HostProbeResult, &crate::status::SessionStatus)> =
        Vec::new();
    let mut attention_count = 0usize;
    let mut rows_html = String::new();
    let mut count = 0usize;

    for host in hosts {
        let chip_cls = if host.reachable {
            "chip ok"
        } else {
            "chip off"
        };
        let chip_meta = if host.reachable {
            format!("{}s", host.sessions.len())
        } else {
            "offline".to_owned()
        };
        host_chips_html.push_str(&format!(
            "<span class=\"{chip_cls}\"><span class=\"dot\"></span>{} <small>{}</small></span>",
            escape_html(&host.name),
            chip_meta,
        ));

        if !host.reachable {
            continue;
        }
        for sess in &host.sessions {
            if matches!(sess.status.as_str(), "blocked" | "error") {
                attention_count += 1;
            }
            sorted_sessions.push((session_status_rank(&sess.status), host, sess));

            for p in &sess.ports {
                count += 1;
                let mesh_url = format_mesh_url(&host.name, p.port, mesh_port);
                let path_url = format_path_mesh_path(&host.name, p.port);
                let sess_url = format_session_mesh_url(&host.name, &sess.label, mesh_port);
                let proc_display = if p.process.is_empty() {
                    "—".to_owned()
                } else {
                    escape_html(&p.process)
                };
                let addr_display = if p.addr.is_empty() {
                    "127.0.0.1".to_owned()
                } else {
                    escape_html(&p.addr)
                };
                let mesh_escaped = escape_html(&mesh_url);
                let path_escaped = escape_html(&path_url);
                let sess_escaped = escape_html(&sess_url);
                let (sess_href, primary_href, primary_label, secondary_href, secondary_label) =
                    if prefer_path_links {
                        (
                            &path_escaped,
                            &path_escaped,
                            &path_escaped,
                            &mesh_escaped,
                            &mesh_escaped,
                        )
                    } else {
                        (
                            &sess_escaped,
                            &mesh_escaped,
                            &mesh_escaped,
                            &path_escaped,
                            &path_escaped,
                        )
                    };
                rows_html.push_str(&format!(
                    "<tr><td>{}</td><td><a href=\"{}\">{}</a></td><td>:{}</td><td>{}</td><td>{}</td><td><a class=\"primary\" href=\"{}\">{}</a><div class=\"sub\"><a href=\"{}\">{}</a></div></td></tr>\n",
                    escape_html(&host.name),
                    sess_href,
                    escape_html(&sess.label),
                    p.port,
                    proc_display,
                    addr_display,
                    primary_href,
                    primary_label,
                    secondary_href,
                    secondary_label,
                ));
            }
        }
    }

    sorted_sessions.sort_by(|a, b| {
        a.0.cmp(&b.0)
            .then(a.1.name.cmp(&b.1.name))
            .then(a.2.label.cmp(&b.2.label))
    });

    let mut sessions_html = String::new();
    for (_, host, sess) in &sorted_sessions {
        let badge_cls = match sess.status.as_str() {
            "blocked" => "badge blocked",
            "error" => "badge error",
            "working" => "badge working",
            "done" => "badge done",
            _ => "badge idle",
        };
        let msg_html = sess
            .attention_message
            .as_deref()
            .filter(|m| !m.is_empty())
            .map(|m| format!("<div class=\"smsg\">{}</div>", escape_html(m)))
            .unwrap_or_default();
        let port_links: String = sess
            .ports
            .iter()
            .map(|p| {
                let href = if prefer_path_links {
                    escape_html(&format_path_mesh_path(&host.name, p.port))
                } else {
                    escape_html(&format_mesh_url(&host.name, p.port, mesh_port))
                };
                format!("<a class=\"port-pill\" href=\"{href}\">:{}</a>", p.port)
            })
            .collect::<Vec<_>>()
            .join(" ");
        let ports_html = if port_links.is_empty() {
            String::new()
        } else {
            format!("<div class=\"sports\">{port_links}</div>")
        };
        sessions_html.push_str(&format!(
            "<div class=\"scard\"><div class=\"shead\"><span class=\"{badge_cls}\">{}</span><span class=\"shost\">{}</span><span class=\"slabel\">{}</span></div>{}{}</div>\n",
            escape_html(&sess.status),
            escape_html(&host.name),
            escape_html(&sess.label),
            msg_html,
            ports_html,
        ));
    }

    let sessions_section = if sorted_sessions.is_empty() {
        String::new()
    } else {
        format!(
            "<h2>Fleet Sessions <small>({} total · {} needs attention)</small></h2>\n<div class=\"sgrid\">\n{}</div>\n",
            sorted_sessions.len(),
            attention_count,
            sessions_html,
        )
    };

    let hosts_bar = if host_chips_html.is_empty() {
        String::new()
    } else {
        format!("<div class=\"chips\">{host_chips_html}</div>\n")
    };

    let table_body = if count == 0 {
        "<tr><td colspan=\"6\" class=\"empty\">No listening dev-server ports discovered across reachable Rex hosts.</td></tr>".to_owned()
    } else {
        rows_html
    };

    let local_url = local_mesh_dashboard_url(mesh_port);
    let local_escaped = escape_html(&local_url);
    let tailnet_segment = match parsed_base {
        Some(ts_url) if ts_url != local_url => {
            let ts_escaped = escape_html(&ts_url);
            format!(" · Tailnet: <a href=\"{ts_escaped}\">{ts_escaped}</a>")
        }
        _ => String::new(),
    };

    format!(
        "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n<meta name=\"theme-color\" content=\"#0d1117\">\n<link rel=\"manifest\" href=\"/manifest.webmanifest\">\n<link rel=\"icon\" type=\"image/svg+xml\" href=\"/icon.svg\">\n<title>Rex Port Mesh ({})</title>\n<style>\n:root {{ color-scheme: dark; }}\nbody {{ margin: 0; padding: 1.25rem; background: #0d1117; color: #e6edf3; font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace; }}\nheader {{ display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 0.75rem; margin-bottom: 0.5rem; }}\nh1 {{ font-size: 1.25rem; margin: 0; }}\nh2 {{ font-size: 0.95rem; margin: 1.25rem 0 0.6rem; color: #c9d1d9; }}\nh2 small {{ color: #8b949e; font-weight: 400; }}\np.meta {{ color: #8b949e; margin: 0 0 0.9rem; font-size: 0.82rem; word-break: break-word; }}\n.refresh {{ display: inline-flex; align-items: center; gap: 0.4rem; font-size: 0.8rem; color: #8b949e; cursor: pointer; user-select: none; }}\n.chips {{ display: flex; flex-wrap: wrap; gap: 0.45rem; margin-bottom: 1rem; }}\n.chip {{ display: inline-flex; align-items: center; gap: 0.35rem; padding: 0.25rem 0.55rem; border-radius: 999px; background: #161b22; border: 1px solid #30363d; font-size: 0.78rem; }}\n.chip small {{ color: #8b949e; }}\n.chip .dot {{ width: 7px; height: 7px; border-radius: 50%; background: #3fb950; }}\n.chip.off {{ opacity: 0.55; }}\n.chip.off .dot {{ background: #6e7681; }}\n.sgrid {{ display: grid; grid-template-columns: repeat(auto-fill, minmax(240px, 1fr)); gap: 0.65rem; margin-bottom: 1rem; }}\n.scard {{ background: #161b22; border: 1px solid #30363d; border-radius: 8px; padding: 0.7rem 0.85rem; }}\n.shead {{ display: flex; align-items: center; gap: 0.45rem; flex-wrap: wrap; }}\n.badge {{ font-size: 0.7rem; font-weight: 700; text-transform: uppercase; padding: 0.12rem 0.42rem; border-radius: 4px; }}\n.badge.blocked {{ background: #d2992233; color: #f0b429; border: 1px solid #d2992288; }}\n.badge.error {{ background: #f8514933; color: #ff7b72; border: 1px solid #f8514988; }}\n.badge.working {{ background: #1f6feb33; color: #79c0ff; border: 1px solid #1f6feb88; }}\n.badge.done {{ background: #23863633; color: #56d364; border: 1px solid #23863688; }}\n.badge.idle {{ background: #30363d88; color: #8b949e; }}\n.shost {{ color: #8b949e; font-size: 0.78rem; }}\n.slabel {{ font-weight: 600; font-size: 0.85rem; word-break: break-word; }}\n.smsg {{ margin-top: 0.35rem; font-size: 0.78rem; color: #c9d1d9; word-break: break-word; }}\n.sports {{ margin-top: 0.45rem; display: flex; flex-wrap: wrap; gap: 0.35rem; }}\n.port-pill {{ display: inline-block; padding: 0.15rem 0.45rem; border-radius: 4px; background: #1f6feb26; border: 1px solid #388bfd66; color: #58a6ff; font-size: 0.78rem; font-weight: 600; }}\n.table-wrap {{ overflow-x: auto; }}\ntable {{ width: 100%; border-collapse: collapse; background: #161b22; border: 1px solid #30363d; border-radius: 6px; overflow: hidden; }}\nth, td {{ text-align: left; padding: 0.7rem 0.9rem; border-bottom: 1px solid #21262d; font-size: 0.875rem; vertical-align: top; }}\nth {{ background: #1f242c; color: #8b949e; font-weight: 600; }}\na {{ color: #58a6ff; text-decoration: none; }}\na:hover {{ text-decoration: underline; }}\na.primary {{ font-weight: 600; }}\ndiv.sub {{ margin-top: 0.2rem; font-size: 0.75rem; color: #8b949e; }}\ndiv.sub a {{ color: #8b949e; }}\ntd.empty {{ color: #8b949e; text-align: center; padding: 1.5rem; }}\n</style>\n</head>\n<body>\n<header><h1>Rex Port Mesh</h1><label class=\"refresh\"><input type=\"checkbox\" id=\"auto-refresh\"> Auto-refresh (5s)</label></header>\n<p class=\"meta\">Host: {} · {} live port(s) · Local: <a href=\"{}\">{}</a>{} · <a href=\"/api/ports\">/api/ports</a> · <a href=\"/api/status\">/api/status</a></p>\n{}{}<h2>Live Dev Ports</h2>\n<div class=\"table-wrap\">\n<table>\n<thead><tr><th>Host</th><th>Session</th><th>Port</th><th>Process</th><th>Bind</th><th>Mesh URL</th></tr></thead>\n<tbody>\n{}</tbody>\n</table>\n</div>\n<script>\n(function(){{var cb=document.getElementById('auto-refresh');if(!cb)return;var t=null;function arm(){{if(t)clearInterval(t);t=cb.checked?setInterval(function(){{location.reload();}},5000):null;}}try{{cb.checked=sessionStorage.getItem('rex_mesh_ar')==='1';}}catch(e){{}}arm();cb.addEventListener('change',function(){{try{{sessionStorage.setItem('rex_mesh_ar',cb.checked?'1':'0');}}catch(e){{}}arm();}});}})();\n</script>\n</body>\n</html>\n",
        escape_html(local_hostname),
        escape_html(local_hostname),
        count,
        local_escaped,
        local_escaped,
        tailnet_segment,
        hosts_bar,
        sessions_section,
        table_body,
    )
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
        if !is_upgrade && name.eq_ignore_ascii_case("connection") {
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

fn rewrite_path_proxy_response_head(
    head_bytes: &[u8],
    prefix: &str,
    is_upgrade_req: bool,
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

async fn handle_mesh_connection(
    mut client: TcpStream,
    mesh_port: u16,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    tunnel_pool: Arc<Mutex<TunnelPool>>,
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
            let html = render_dashboard_html_for_request(
                &hosts,
                mesh_port,
                &hostname,
                configured_port_mesh_base_url().as_deref(),
                parsed.host.as_deref(),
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
            let json = serde_json::to_vec_pretty(&render_status_json(&hosts, mesh_port))?;
            write_http_response(
                &mut client,
                "200 OK",
                "application/json; charset=utf-8",
                &json,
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
    mut shutdown: watch::Receiver<bool>,
) -> Result<()> {
    let mesh_port = listener.local_addr()?.port();
    let tunnel_pool = Arc::new(Mutex::new(TunnelPool::default()));
    let mut reap_tick = tokio::time::interval(REAP_INTERVAL);
    reap_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);

    loop {
        tokio::select! {
            accept_res = listener.accept() => {
                match accept_res {
                    Ok((stream, _)) => {
                        let cache = Arc::clone(&fleet_cache);
                        let pool = Arc::clone(&tunnel_pool);
                        tokio::spawn(async move {
                            let _ = handle_mesh_connection(stream, mesh_port, cache, pool).await;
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
    let listener = TcpListener::bind(("127.0.0.1", port))
        .await
        .with_context(|| format!("failed to bind Port Mesh on 127.0.0.1:{port}"))?;
    serve_port_mesh_listener(listener, fleet_cache, shutdown).await
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::status::{PortInfo, SessionStatus};

    fn sample_hosts() -> Vec<HostProbeResult> {
        vec![
            HostProbeResult {
                name: "local".to_owned(),
                local: true,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "session:1".to_owned(),
                    label: "web-app".to_owned(),
                    status: "working".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: Vec::new(),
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
                    let mut buf = [0u8; 4096];
                    let n = sock.read(&mut buf).await.unwrap_or(0);
                    let req = String::from_utf8_lossy(&buf[..n]);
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
}
