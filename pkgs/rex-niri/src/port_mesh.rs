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

use crate::endpoint::local_hostname;
use crate::status::HostProbeResult;
use crate::tunnels::{
    build_ssh_port_forward_args, lookup_ssh_endpoint_for_host, pick_free_local_port,
};
use crate::validate::sanitize_slug;

pub const DEFAULT_PORT_MESH_PORT: u16 = 18080;
pub const PORT_MESH_ENV: &str = "REX_NIRI_PORT_MESH_PORT";
const MAX_HTTP_HEAD_BYTES: usize = 64 * 1024;
const HTTP_HEAD_TIMEOUT: Duration = Duration::from_secs(5);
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

/// Formats `http://<port>.<host-slug>.localhost:<mesh_port>`.
pub fn format_mesh_url(host: &str, port: u16, mesh_port: u16) -> String {
    let host_slug = sanitize_slug(host, "local");
    format!("http://{port}.{host_slug}.localhost:{mesh_port}")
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
    Proxy(MeshTarget),
    NotFound,
}

fn strip_host_port(raw: &str) -> String {
    let trimmed = raw.trim().to_ascii_lowercase();
    if let Some(rest) = trimmed.strip_prefix('[')
        && let Some(end) = rest.find(']')
    {
        return rest[..end].to_owned();
    }
    if let Some((host, port_part)) = trimmed.rsplit_once(':')
        && !host.contains(':')
        && port_part.chars().all(|c| c.is_ascii_digit())
    {
        return host.to_owned();
    }
    trimmed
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
    let _version = parts.next().context("missing HTTP version")?;

    let mut host = None;
    for line in lines {
        if line.is_empty() {
            break;
        }
        if let Some((name, val)) = line.split_once(':')
            && name.trim().eq_ignore_ascii_case("host")
        {
            host = Some(val.trim().to_owned());
            break;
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

/// Resolves an incoming HTTP request strictly against live discovered ports in `hosts`.
pub fn resolve_mesh_route(
    host_header: Option<&str>,
    method: &str,
    target: &str,
    hosts: &[HostProbeResult],
    local_hostname: &str,
) -> MeshRoute {
    let host_no_port = host_header.map(strip_host_port).unwrap_or_default();
    let path_only = target.split('?').next().unwrap_or(target);

    if host_no_port.is_empty() || matches!(host_no_port.as_str(), "127.0.0.1" | "localhost" | "::1")
    {
        if matches!(method, "GET" | "HEAD") {
            return match path_only {
                "/" => MeshRoute::Dashboard,
                "/api/ports" => MeshRoute::DashboardApi,
                _ => MeshRoute::NotFound,
            };
        }
        return MeshRoute::NotFound;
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
        for sess in &host.sessions {
            if let Some(port_info) = sess.ports.iter().find(|p| p.port == port_num) {
                return MeshRoute::Proxy(MeshTarget {
                    host_name: host.name.clone(),
                    local: host.local,
                    port: port_info.port,
                    addr: port_info.addr.clone(),
                    session_label: sess.label.clone(),
                });
            }
        }
        return MeshRoute::NotFound;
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
    let mut rows = Vec::new();
    for host in hosts {
        if !host.reachable {
            continue;
        }
        for sess in &host.sessions {
            for p in &sess.ports {
                rows.push(json!({
                    "host": host.name,
                    "local": host.local,
                    "session_id": sess.id,
                    "session_label": sess.label,
                    "port": p.port,
                    "addr": p.addr,
                    "process": p.process,
                    "mesh_url": format_mesh_url(&host.name, p.port, mesh_port),
                    "session_mesh_url": format_session_mesh_url(&host.name, &sess.label, mesh_port),
                }));
            }
        }
    }
    json!({
        "mesh_port": mesh_port,
        "ports": rows,
    })
}

/// Builds dark-mode HTML dashboard for `GET /`.
pub fn render_dashboard_html(
    hosts: &[HostProbeResult],
    mesh_port: u16,
    local_hostname: &str,
) -> String {
    let mut rows_html = String::new();
    let mut count = 0usize;

    for host in hosts {
        if !host.reachable {
            continue;
        }
        for sess in &host.sessions {
            for p in &sess.ports {
                count += 1;
                let mesh_url = format_mesh_url(&host.name, p.port, mesh_port);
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
                rows_html.push_str(&format!(
                    "<tr><td>{}</td><td><a href=\"{}\">{}</a></td><td>:{}</td><td>{}</td><td>{}</td><td><a href=\"{}\">{}</a></td></tr>\n",
                    escape_html(&host.name),
                    escape_html(&sess_url),
                    escape_html(&sess.label),
                    p.port,
                    proc_display,
                    addr_display,
                    escape_html(&mesh_url),
                    escape_html(&mesh_url),
                ));
            }
        }
    }

    let table_body = if count == 0 {
        "<tr><td colspan=\"6\" class=\"empty\">No listening dev-server ports discovered across reachable Rex hosts.</td></tr>".to_owned()
    } else {
        rows_html
    };

    format!(
        "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n<title>Rex Port Mesh ({})</title>\n<style>\n:root {{ color-scheme: dark; }}\nbody {{ margin: 0; padding: 2rem; background: #0d1117; color: #e6edf3; font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace; }}\nh1 {{ font-size: 1.25rem; margin: 0 0 0.5rem; }}\np.meta {{ color: #8b949e; margin: 0 0 1.5rem; font-size: 0.875rem; }}\ntable {{ width: 100%; border-collapse: collapse; background: #161b22; border: 1px solid #30363d; border-radius: 6px; overflow: hidden; }}\nth, td {{ text-align: left; padding: 0.65rem 0.9rem; border-bottom: 1px solid #21262d; font-size: 0.875rem; }}\nth {{ background: #1f242c; color: #8b949e; font-weight: 600; }}\na {{ color: #58a6ff; text-decoration: none; }}\na:hover {{ text-decoration: underline; }}\ntd.empty {{ color: #8b949e; text-align: center; padding: 1.5rem; }}\n</style>\n</head>\n<body>\n<h1>Rex Port Mesh</h1>\n<p class=\"meta\">Host: {} · {} live port(s) · <a href=\"/api/ports\">/api/ports</a></p>\n<table>\n<thead><tr><th>Host</th><th>Session</th><th>Port</th><th>Process</th><th>Bind</th><th>Mesh URL</th></tr></thead>\n<tbody>\n{}</tbody>\n</table>\n</body>\n</html>\n",
        escape_html(local_hostname),
        escape_html(local_hostname),
        count,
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

async fn write_http_response(
    stream: &mut TcpStream,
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

    let hosts: Vec<HostProbeResult> = {
        let guard = fleet_cache.lock().await;
        guard.values().cloned().collect()
    };
    let hostname = local_hostname();
    let route = resolve_mesh_route(
        parsed.host.as_deref(),
        &parsed.method,
        &parsed.target,
        &hosts,
        &hostname,
    );
    let send_body = !parsed.method.eq_ignore_ascii_case("HEAD");

    match route {
        MeshRoute::Dashboard => {
            let html = render_dashboard_html(&hosts, mesh_port, &hostname);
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
            let (mut upstream, _tunnel_guard) = if target.local {
                match connect_local_target(target.port, &target.addr).await {
                    Ok(s) => (s, None),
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
                }
            } else {
                match open_or_reuse_tunnel(
                    &tunnel_pool,
                    &target.host_name,
                    target.port,
                    &target.addr,
                )
                .await
                {
                    Ok((local_port, guard)) => {
                        match TcpStream::connect(("127.0.0.1", local_port)).await {
                            Ok(s) => {
                                let _ = s.set_nodelay(true);
                                (s, Some(guard))
                            }
                            Err(err) => {
                                let msg = format!("502 Bad Gateway: {err}\n");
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
                        }
                    }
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
                }
            };

            upstream.write_all(&buf).await?;
            upstream.flush().await?;
            let _ = tokio::io::copy_bidirectional(&mut client, &mut upstream).await;
            if !target.local {
                let mut pool = tunnel_pool.lock().await;
                if let Some(entry) = pool.tunnels.get_mut(&(target.host_name, target.port)) {
                    entry.last_used = Instant::now();
                }
            }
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
}
