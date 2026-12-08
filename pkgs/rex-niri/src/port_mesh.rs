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
const MAX_ACTION_BODY_BYTES: usize = 4 * 1024;
const MAX_HTML_REWRITE_BYTES: usize = 2 * 1024 * 1024;
const HTTP_HEAD_TIMEOUT: Duration = Duration::from_secs(5);
const UPSTREAM_HEAD_TIMEOUT: Duration = Duration::from_secs(60);
const SSE_POLL_INTERVAL: Duration = Duration::from_secs(2);
const SSE_PING_INTERVAL: Duration = Duration::from_secs(15);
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
    EventsApi,
    Manifest,
    Icon,
    ServiceWorker,
    ActionBeam,
    ActionDeskSave,
    ActionDeskRestore,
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
    pub rex_cockpit: Option<String>,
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
    let mut rex_cockpit = None;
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
            } else if name.eq_ignore_ascii_case("x-rex-cockpit") {
                ensure!(rex_cockpit.is_none(), "duplicate X-Rex-Cockpit header");
                rex_cockpit = Some(val.to_owned());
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
        rex_cockpit,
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

/// Strictly validates CSRF headers on mobile/cockpit action `POST /api/action/*` requests:
/// - `Host` must be on the cockpit allowlist (`127.0.0.1`, `localhost`, `::1`, or `*.ts.net`)
/// - `X-Rex-Cockpit: 1` must be present
/// - `Origin` must be present and its host+port must strictly match `Host`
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
    if parsed_headers.rex_cockpit.as_deref() != Some("1") {
        return false;
    }
    let Some(origin_raw) = parsed_headers.origin.as_deref() else {
        return false;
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
                "/api/events" => return MeshRoute::EventsApi,
                "/manifest.webmanifest" => return MeshRoute::Manifest,
                "/icon.svg" => return MeshRoute::Icon,
                "/sw.js" => return MeshRoute::ServiceWorker,
                _ => {}
            }
        }
        if method == "POST" {
            match path_only {
                "/api/action/beam" => return MeshRoute::ActionBeam,
                "/api/action/desk-save" => return MeshRoute::ActionDeskSave,
                "/api/action/desk-restore" => return MeshRoute::ActionDeskRestore,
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
        let host_escaped = escape_html(&host.name);
        let sess_id_escaped = escape_html(&sess.id);
        let actions_html = format!(
            "<div class=\"sactions\"><button type=\"button\" class=\"btn beam-btn\" data-host=\"{host_escaped}\" data-session=\"{sess_id_escaped}\">Beam → Desk</button></div>"
        );
        sessions_html.push_str(&format!(
            "<div class=\"scard\"><div class=\"shead\"><span class=\"{badge_cls}\">{}</span><span class=\"shost\">{}</span><span class=\"slabel\">{}</span></div>{}{}{}</div>\n",
            escape_html(&sess.status),
            host_escaped,
            escape_html(&sess.label),
            msg_html,
            ports_html,
            actions_html,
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

    let js_init = DASHBOARD_JS
        .replace(
            "__PREFER_PATH__",
            if prefer_path_links { "true" } else { "false" },
        )
        .replace("__MESH_PORT__", &mesh_port.to_string());

    format!(
        "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n<meta name=\"theme-color\" content=\"#0d1117\">\n<link rel=\"manifest\" href=\"/manifest.webmanifest\">\n<link rel=\"icon\" type=\"image/svg+xml\" href=\"/icon.svg\">\n<title>Rex Port Mesh ({})</title>\n<style>\n{}\n</style>\n</head>\n<body>\n<header><div class=\"htitle\"><h1>Rex Port Mesh</h1><span id=\"sse-pill\" class=\"sse-pill\" title=\"Live SSE stream\">LIVE</span></div><div class=\"hactions\"><button type=\"button\" class=\"btn\" id=\"btn-desk-save\">Desk Save</button><button type=\"button\" class=\"btn\" id=\"btn-desk-restore\">Desk Restore</button><button type=\"button\" class=\"btn\" id=\"btn-alerts\" aria-pressed=\"false\">Alerts: Off</button><label class=\"refresh\"><input type=\"checkbox\" id=\"auto-refresh\"> Auto-refresh (5s)</label></div></header>\n<div id=\"toast\" class=\"toast\" role=\"status\" aria-live=\"polite\"></div>\n<p class=\"meta\">Host: {} · <span id=\"live-port-count\">{}</span> live port(s) · Local: <a href=\"{}\">{}</a>{} · <a href=\"/api/ports\">/api/ports</a> · <a href=\"/api/status\">/api/status</a></p>\n<div id=\"hosts-bar\">{}</div>\n<div id=\"sessions-section\">{}</div>\n<h2>Live Dev Ports</h2>\n<div class=\"table-wrap\">\n<table>\n<thead><tr><th>Host</th><th>Session</th><th>Port</th><th>Process</th><th>Bind</th><th>Mesh URL</th></tr></thead>\n<tbody id=\"ports-tbody\">\n{}</tbody>\n</table>\n</div>\n<script>\n{}\n</script>\n</body>\n</html>\n",
        escape_html(local_hostname),
        DASHBOARD_CSS,
        escape_html(local_hostname),
        count,
        local_escaped,
        local_escaped,
        tailnet_segment,
        hosts_bar,
        sessions_section,
        table_body,
        js_init,
    )
}

const DASHBOARD_CSS: &str = r##":root { color-scheme: dark; }
body { margin: 0; padding: 1.25rem; background: #0d1117; color: #e6edf3; font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace; }
header { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 0.75rem; margin-bottom: 0.5rem; }
.htitle { display: inline-flex; align-items: center; gap: 0.5rem; }
.hactions { display: flex; flex-wrap: wrap; align-items: center; gap: 0.45rem; }
h1 { font-size: 1.25rem; margin: 0; }
h2 { font-size: 0.95rem; margin: 1.25rem 0 0.6rem; color: #c9d1d9; }
h2 small { color: #8b949e; font-weight: 400; }
p.meta { color: #8b949e; margin: 0 0 0.9rem; font-size: 0.82rem; word-break: break-word; }
.sse-pill { font-size: 0.68rem; font-weight: 700; padding: 0.1rem 0.42rem; border-radius: 999px; background: #21262d; color: #8b949e; border: 1px solid #30363d; letter-spacing: 0.04em; }
.sse-pill.on { background: #23863633; color: #56d364; border-color: #23863688; }
.btn { background: #161b22; color: #e6edf3; border: 1px solid #30363d; border-radius: 6px; padding: 0.3rem 0.62rem; font: inherit; font-size: 0.78rem; cursor: pointer; }
.btn:hover { background: #1f242c; border-color: #58a6ff; }
.btn.active { background: #1f6feb33; border-color: #58a6ff; color: #79c0ff; }
.btn:disabled { opacity: 0.55; cursor: default; }
.beam-btn { font-size: 0.74rem; padding: 0.2rem 0.5rem; }
.toast { min-height: 1.1rem; margin-bottom: 0.4rem; font-size: 0.78rem; color: #79c0ff; }
.toast.err { color: #ff7b72; }
.refresh { display: inline-flex; align-items: center; gap: 0.4rem; font-size: 0.8rem; color: #8b949e; cursor: pointer; user-select: none; }
.chips { display: flex; flex-wrap: wrap; gap: 0.45rem; margin-bottom: 1rem; }
.chip { display: inline-flex; align-items: center; gap: 0.35rem; padding: 0.25rem 0.55rem; border-radius: 999px; background: #161b22; border: 1px solid #30363d; font-size: 0.78rem; }
.chip small { color: #8b949e; }
.chip .dot { width: 7px; height: 7px; border-radius: 50%; background: #3fb950; }
.chip.off { opacity: 0.55; }
.chip.off .dot { background: #6e7681; }
.sgrid { display: grid; grid-template-columns: repeat(auto-fill, minmax(240px, 1fr)); gap: 0.65rem; margin-bottom: 1rem; }
.scard { background: #161b22; border: 1px solid #30363d; border-radius: 8px; padding: 0.7rem 0.85rem; }
.shead { display: flex; align-items: center; gap: 0.45rem; flex-wrap: wrap; }
.badge { font-size: 0.7rem; font-weight: 700; text-transform: uppercase; padding: 0.12rem 0.42rem; border-radius: 4px; }
.badge.blocked { background: #d2992233; color: #f0b429; border: 1px solid #d2992288; }
.badge.error { background: #f8514933; color: #ff7b72; border: 1px solid #f8514988; }
.badge.working { background: #1f6feb33; color: #79c0ff; border: 1px solid #1f6feb88; }
.badge.done { background: #23863633; color: #56d364; border: 1px solid #23863688; }
.badge.idle { background: #30363d88; color: #8b949e; }
.shost { color: #8b949e; font-size: 0.78rem; }
.slabel { font-weight: 600; font-size: 0.85rem; word-break: break-word; }
.smsg { margin-top: 0.35rem; font-size: 0.78rem; color: #c9d1d9; word-break: break-word; }
.sports { margin-top: 0.45rem; display: flex; flex-wrap: wrap; gap: 0.35rem; }
.sactions { margin-top: 0.5rem; display: flex; gap: 0.4rem; }
.port-pill { display: inline-block; padding: 0.15rem 0.45rem; border-radius: 4px; background: #1f6feb26; border: 1px solid #388bfd66; color: #58a6ff; font-size: 0.78rem; font-weight: 600; }
.table-wrap { overflow-x: auto; }
table { width: 100%; border-collapse: collapse; background: #161b22; border: 1px solid #30363d; border-radius: 6px; overflow: hidden; }
th, td { text-align: left; padding: 0.7rem 0.9rem; border-bottom: 1px solid #21262d; font-size: 0.875rem; vertical-align: top; }
th { background: #1f242c; color: #8b949e; font-weight: 600; }
a { color: #58a6ff; text-decoration: none; }
a:hover { text-decoration: underline; }
a.primary { font-weight: 600; }
div.sub { margin-top: 0.2rem; font-size: 0.75rem; color: #8b949e; }
div.sub a { color: #8b949e; }
td.empty { color: #8b949e; text-align: center; padding: 1.5rem; }"##;

const DASHBOARD_JS: &str = r##"(function(){
  var preferPath = __PREFER_PATH__;
  var meshPort = __MESH_PORT__;
  var swReg = null;
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.register('/sw.js').then(function(r){ swReg = r; }).catch(function(){});
  }

  var toastEl = document.getElementById('toast');
  var toastTimer = null;
  function showToast(msg, isErr) {
    if (!toastEl) return;
    toastEl.textContent = msg;
    toastEl.className = isErr ? 'toast err' : 'toast';
    if (toastTimer) clearTimeout(toastTimer);
    toastTimer = setTimeout(function(){ toastEl.textContent = ''; }, 3500);
  }

  function esc(s) {
    return String(s == null ? '' : s)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function slug(s, fallback) {
    var out = String(s || '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '');
    return out || fallback;
  }

  function postAction(path, body, btn) {
    if (btn) btn.disabled = true;
    return fetch(path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-Rex-Cockpit': '1' },
      body: body ? JSON.stringify(body) : '{}'
    }).then(function(resp){
      return resp.text().then(function(txt){
        if (!resp.ok) throw new Error(txt || ('HTTP ' + resp.status));
        showToast('OK: ' + path.replace('/api/action/', ''), false);
      });
    }).catch(function(err){
      showToast('Failed: ' + (err && err.message ? err.message : err), true);
    }).finally(function(){
      if (btn) btn.disabled = false;
    });
  }

  var btnSave = document.getElementById('btn-desk-save');
  if (btnSave) btnSave.addEventListener('click', function(){ postAction('/api/action/desk-save', null, btnSave); });
  var btnRestore = document.getElementById('btn-desk-restore');
  if (btnRestore) btnRestore.addEventListener('click', function(){ postAction('/api/action/desk-restore', null, btnRestore); });

  var sessionsEl = document.getElementById('sessions-section');
  if (sessionsEl) {
    sessionsEl.addEventListener('click', function(ev){
      var btn = ev.target && ev.target.closest ? ev.target.closest('.beam-btn') : null;
      if (!btn) return;
      var host = btn.getAttribute('data-host');
      var session = btn.getAttribute('data-session');
      if (host && session) {
        postAction('/api/action/beam', { host: host, session: session }, btn);
      }
    });
  }

  var alertsEnabled = false;
  var btnAlerts = document.getElementById('btn-alerts');
  function syncAlertsBtn() {
    if (!btnAlerts) return;
    btnAlerts.textContent = alertsEnabled ? 'Alerts: On' : 'Alerts: Off';
    btnAlerts.setAttribute('aria-pressed', alertsEnabled ? 'true' : 'false');
    btnAlerts.className = alertsEnabled ? 'btn active' : 'btn';
  }
  try { alertsEnabled = localStorage.getItem('rex_mesh_alerts') === '1' && ('Notification' in window) && Notification.permission === 'granted'; } catch(e) {}
  syncAlertsBtn();
  if (btnAlerts) {
    btnAlerts.addEventListener('click', function(){
      if (!('Notification' in window)) {
        showToast('Browser notifications unsupported', true);
        return;
      }
      if (alertsEnabled) {
        alertsEnabled = false;
        try { localStorage.setItem('rex_mesh_alerts', '0'); } catch(e) {}
        syncAlertsBtn();
        return;
      }
      Notification.requestPermission().then(function(perm){
        alertsEnabled = perm === 'granted';
        try { localStorage.setItem('rex_mesh_alerts', alertsEnabled ? '1' : '0'); } catch(e) {}
        syncAlertsBtn();
        showToast(alertsEnabled ? 'Alerts enabled' : 'Notification permission denied', !alertsEnabled);
      });
    });
  }

  var prevStatuses = null;
  function notifyIfUrgent(sessions) {
    var nextMap = Object.create(null);
    for (var i = 0; i < sessions.length; i++) {
      var s = sessions[i];
      var key = s.host + '\0' + s.id;
      nextMap[key] = s.status;
      if (prevStatuses !== null && alertsEnabled && ('Notification' in window) && Notification.permission === 'granted') {
        var prev = prevStatuses[key];
        if ((s.status === 'blocked' || s.status === 'error') && prev !== 'blocked' && prev !== 'error') {
          var title = 'Rex: ' + String(s.status).toUpperCase() + ' — ' + s.label;
          var body = s.host + (s.attention_message ? ': ' + s.attention_message : '');
          if (swReg && swReg.showNotification) {
            swReg.showNotification(title, { body: body, icon: '/icon.svg', tag: key });
          } else {
            try { new Notification(title, { body: body, icon: '/icon.svg', tag: key }); } catch(e) {}
          }
        }
      }
    }
    prevStatuses = nextMap;
  }

  function renderSnapshot(data) {
    if (!data || typeof data !== 'object') return;
    var hosts = Array.isArray(data.hosts) ? data.hosts : [];
    var sessions = Array.isArray(data.sessions) ? data.sessions : [];
    var ports = Array.isArray(data.ports) ? data.ports : [];

    var hostsBar = document.getElementById('hosts-bar');
    if (hostsBar) {
      if (hosts.length === 0) {
        hostsBar.innerHTML = '';
      } else {
        var ch = '<div class="chips">';
        for (var i = 0; i < hosts.length; i++) {
          var h = hosts[i];
          var cls = h.reachable ? 'chip ok' : 'chip off';
          var meta = h.reachable ? (String(h.session_count || 0) + 's') : 'offline';
          ch += '<span class="' + cls + '"><span class="dot"></span>' + esc(h.name) + ' <small>' + esc(meta) + '</small></span>';
        }
        ch += '</div>';
        hostsBar.innerHTML = ch;
      }
    }

    if (sessionsEl) {
      if (sessions.length === 0) {
        sessionsEl.innerHTML = '';
      } else {
        var sh = '<h2>Fleet Sessions <small>(' + sessions.length + ' total · ' + (data.attention_count || 0) + ' needs attention)</small></h2><div class="sgrid">';
        for (var j = 0; j < sessions.length; j++) {
          var s = sessions[j];
          var bcls = (s.status === 'blocked' || s.status === 'error' || s.status === 'working' || s.status === 'done') ? ('badge ' + s.status) : 'badge idle';
          var msg = s.attention_message ? ('<div class="smsg">' + esc(s.attention_message) + '</div>') : '';
          var phtml = '';
          if (Array.isArray(s.ports) && s.ports.length > 0) {
            var links = [];
            var hslug = slug(s.host, 'local');
            for (var k = 0; k < s.ports.length; k++) {
              var pn = s.ports[k];
              var href = preferPath ? ('/p/' + hslug + '/' + pn + '/') : ('http://' + pn + '.' + hslug + '.localhost:' + meshPort);
              links.push('<a class="port-pill" href="' + esc(href) + '">:' + esc(pn) + '</a>');
            }
            phtml = '<div class="sports">' + links.join(' ') + '</div>';
          }
          var act = '<div class="sactions"><button type="button" class="btn beam-btn" data-host="' + esc(s.host) + '" data-session="' + esc(s.id) + '">Beam → Desk</button></div>';
          sh += '<div class="scard"><div class="shead"><span class="' + bcls + '">' + esc(s.status) + '</span><span class="shost">' + esc(s.host) + '</span><span class="slabel">' + esc(s.label) + '</span></div>' + msg + phtml + act + '</div>';
        }
        sh += '</div>';
        sessionsEl.innerHTML = sh;
      }
    }

    var countEl = document.getElementById('live-port-count');
    if (countEl) countEl.textContent = String(ports.length);
    var tbody = document.getElementById('ports-tbody');
    if (tbody) {
      if (ports.length === 0) {
        tbody.innerHTML = '<tr><td colspan="6" class="empty">No listening dev-server ports discovered across reachable Rex hosts.</td></tr>';
      } else {
        var rh = '';
        for (var m = 0; m < ports.length; m++) {
          var p = ports[m];
          var proc = p.process ? esc(p.process) : '—';
          var addr = p.addr ? esc(p.addr) : '127.0.0.1';
          var murl = esc(p.mesh_url || '');
          var purl = esc(p.path_url || '');
          var surl = esc(p.session_mesh_url || '');
          var sessHref = preferPath ? purl : surl;
          var primHref = preferPath ? purl : murl;
          var secHref = preferPath ? murl : purl;
          rh += '<tr><td>' + esc(p.host) + '</td><td><a href="' + sessHref + '">' + esc(p.session_label) + '</a></td><td>:' + esc(p.port) + '</td><td>' + proc + '</td><td>' + addr + '</td><td><a class="primary" href="' + primHref + '">' + primHref + '</a><div class="sub"><a href="' + secHref + '">' + secHref + '</a></div></td></tr>';
        }
        tbody.innerHTML = rh;
      }
    }

    notifyIfUrgent(sessions);
  }

  var ssePill = document.getElementById('sse-pill');
  if ('EventSource' in window) {
    try {
      var es = new EventSource('/api/events');
      es.addEventListener('open', function(){ if (ssePill) ssePill.className = 'sse-pill on'; });
      es.addEventListener('error', function(){ if (ssePill) ssePill.className = 'sse-pill'; });
      es.addEventListener('status', function(ev){
        if (ssePill) ssePill.className = 'sse-pill on';
        try { renderSnapshot(JSON.parse(ev.data)); } catch(e) {}
      });
    } catch(e) {}
  }

  var cb = document.getElementById('auto-refresh');
  if (!cb) return;
  var t = null;
  function arm(){
    if (t) clearInterval(t);
    t = cb.checked ? setInterval(function(){ location.reload(); }, 5000) : null;
  }
  try { cb.checked = sessionStorage.getItem('rex_mesh_ar') === '1'; } catch(e) {}
  arm();
  cb.addEventListener('change', function(){
    try { sessionStorage.setItem('rex_mesh_ar', cb.checked ? '1' : '0'); } catch(e) {}
    arm();
  });
})();"##;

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
            cmd.args(["open", &host, &session_id]);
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
    if let Some(len) = content_length {
        ensure!(len <= max_bytes, "request body exceeds {max_bytes} bytes");
        let mut body = Vec::with_capacity(len);
        let initial = already_read.len().min(len);
        body.extend_from_slice(&already_read[..initial]);
        if body.len() < len {
            let mut tmp = [0u8; 1024];
            tokio::time::timeout(HTTP_HEAD_TIMEOUT, async {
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

async fn handle_sse_events(
    client: &mut TcpStream,
    mesh_port: u16,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    mut shutdown: watch::Receiver<bool>,
    send_body: bool,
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

    let snapshot_json = |hosts: &[HostProbeResult]| -> Result<String> {
        Ok(serde_json::to_string(&render_status_json(
            hosts, mesh_port,
        ))?)
    };

    let initial_hosts: Vec<HostProbeResult> = {
        let guard = fleet_cache.lock().await;
        guard.values().cloned().collect()
    };
    let mut last_payload = snapshot_json(&initial_hosts)?;
    let initial_event = format!("event: status\ndata: {last_payload}\n\n");
    client.write_all(initial_event.as_bytes()).await?;
    client.flush().await?;

    if *shutdown.borrow() {
        let _ = client.shutdown().await;
        return Ok(());
    }

    let mut last_sent = Instant::now();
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
            _ = poll_tick.tick() => {
                let hosts: Vec<HostProbeResult> = {
                    let guard = fleet_cache.lock().await;
                    guard.values().cloned().collect()
                };
                let next_payload = snapshot_json(&hosts)?;
                if next_payload != last_payload {
                    let event = format!("event: status\ndata: {next_payload}\n\n");
                    if client.write_all(event.as_bytes()).await.is_err()
                        || client.flush().await.is_err()
                    {
                        break;
                    }
                    last_payload = next_payload;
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

async fn handle_mesh_connection(
    mut client: TcpStream,
    mesh_port: u16,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    tunnel_pool: Arc<Mutex<TunnelPool>>,
    shutdown: watch::Receiver<bool>,
    action_executor: ActionExecutor,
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
        MeshRoute::EventsApi => {
            handle_sse_events(&mut client, mesh_port, fleet_cache, shutdown, send_body).await?;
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
    serve_port_mesh_listener_with_executor(
        listener,
        fleet_cache,
        shutdown,
        Arc::new(spawn_rex_niri_action),
    )
    .await
}

async fn serve_port_mesh_listener_with_executor(
    listener: TcpListener,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    mut shutdown: watch::Receiver<bool>,
    action_executor: ActionExecutor,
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
                        let conn_shutdown = shutdown.clone();
                        let exec = Arc::clone(&action_executor);
                        tokio::spawn(async move {
                            let _ = handle_mesh_connection(
                                stream,
                                mesh_port,
                                cache,
                                pool,
                                conn_shutdown,
                                exec,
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

    #[test]
    fn validates_action_post_csrf_headers_strictly() {
        let mk = |host: Option<&str>, origin: Option<&str>, cockpit: Option<&str>| ParsedHttpHead {
            method: "POST".to_owned(),
            target: "/api/action/desk-save".to_owned(),
            host: host.map(str::to_owned),
            origin: origin.map(str::to_owned),
            rex_cockpit: cockpit.map(str::to_owned),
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
            let mut out = String::new();
            s.read_to_string(&mut out).await.unwrap();
            out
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
                    let mut buf = [0u8; 4096];
                    let n = sock.read(&mut buf).await.unwrap_or(0);
                    let req = String::from_utf8_lossy(&buf[..n]);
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
}
