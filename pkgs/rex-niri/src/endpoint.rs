//! Rex endpoint discovery, WebSocket transport (`unix://`, `ws://`, `wss://`), and data stream handshake.

use std::collections::{BTreeMap, HashSet};
use std::io;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::process::Stdio;
use std::sync::Once;
use std::task::{Context, Poll};
use std::time::{Duration, SystemTime};

use anyhow::{Context as _, Result, bail, ensure};
use futures_util::{SinkExt, StreamExt};
use percent_encoding::percent_decode_str;
use rexrs::api::{API_REVISION, BlockMethod, hosts, session, terminal};
use rexrs::transport::{AsyncTransport, Frame};
use rexrs::{AsyncRexClient, CONTROL_PATH, CONTROL_SUBPROTOCOL, ClientKind};
use serde_json::Value;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, ReadBuf};
use tokio::net::{TcpStream, UnixStream};
use tokio::process::Command;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::http::HeaderValue;
use tokio_tungstenite::tungstenite::protocol::frame::coding::CloseCode;
use tokio_tungstenite::tungstenite::{self, Message};
use tokio_tungstenite::{MaybeTlsStream, WebSocketStream};
use url::Url;

use crate::validate::{
    generate_uuid_v4, is_local_host_label, strip_local_mdns_suffix, validate_host_label,
};
use crate::wire::{
    BYTES_PROTOCOL, DATA_PATH, DATA_PROTOCOL, DataWelcome, decode_data_welcome, encode_data_hello,
};

static RUSTLS_INIT: Once = Once::new();

fn ensure_rustls_provider() {
    RUSTLS_INIT.call_once(|| {
        #[allow(deprecated)]
        let _ = rustls::crypto::ring::default_provider().install_default();
    });
}

pub trait BoxedIo: AsyncRead + AsyncWrite + Unpin + Send {}
impl<T: AsyncRead + AsyncWrite + Unpin + Send> BoxedIo for T {}

pub type DataSocket = WebSocketStream<MaybeTlsStream<Box<dyn BoxedIo>>>;

/// Resolved Rex server endpoint (`unix://`, `ws://`, or `wss://`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RexEndpoint {
    Unix(PathBuf),
    WebSocket(Url),
}

impl RexEndpoint {
    /// Parses `--endpoint` or `REX_SERVER`: accepts `unix://`, bare `/path`, `ws://`, `wss://`, `tcp://`, `http://`, `https://`.
    pub fn parse(raw: &str) -> Result<Self> {
        let trimmed = raw.trim();
        ensure!(!trimmed.is_empty(), "endpoint must not be empty");
        if let Some(rest) = trimmed.strip_prefix("unix://") {
            let decoded = percent_decode_str(rest).decode_utf8()?;
            ensure!(!decoded.is_empty(), "unix:// endpoint path is empty");
            return Ok(Self::Unix(PathBuf::from(decoded.as_ref())));
        }
        if trimmed.starts_with('/') {
            return Ok(Self::Unix(PathBuf::from(trimmed)));
        }
        // `url::Url::set_scheme` rejects non-special (`tcp`) -> special (`ws`) conversions,
        // so rewrite `tcp://` to `ws://` prior to parsing.
        let normalized_input = if let Some(rest) = trimmed.strip_prefix("tcp://") {
            format!("ws://{rest}")
        } else {
            trimmed.to_owned()
        };
        let mut parsed = Url::parse(&normalized_input)
            .with_context(|| format!("invalid endpoint URL: {trimmed}"))?;
        let mapped_scheme = match parsed.scheme() {
            "ws" | "http" => "ws",
            "wss" | "https" => "wss",
            other => bail!("unsupported endpoint scheme {other:?}"),
        };
        parsed
            .set_scheme(mapped_scheme)
            .map_err(|()| anyhow::anyhow!("failed to normalize endpoint scheme"))?;
        ensure!(
            parsed.host_str().is_some_and(|h| !h.is_empty()),
            "endpoint URL missing host: {trimmed}"
        );
        Ok(Self::WebSocket(parsed))
    }

    /// Formats the WebSocket request URL for a server HTTP path such as `/api/control` or `/api/data`.
    pub fn ws_url(&self, path: &str) -> Result<String> {
        match self {
            Self::Unix(_) => Ok(format!("ws://localhost{path}")),
            Self::WebSocket(url) => {
                let mut u = url.clone();
                u.set_path(path);
                u.set_query(None);
                u.set_fragment(None);
                Ok(u.into())
            }
        }
    }

    pub fn display_str(&self) -> String {
        match self {
            Self::Unix(p) => format!("unix://{}", p.display()),
            Self::WebSocket(u) => u.to_string(),
        }
    }
}

/// Pure runtime directory resolver (`$XDG_RUNTIME_DIR`, or `$HOME/Library/Caches/rex-niri` on macOS, or `/run/user/<uid>`).
pub fn resolve_runtime_dir_with(
    xdg_runtime_dir: Option<&str>,
    home: Option<&str>,
    uid: u32,
    is_macos: bool,
) -> PathBuf {
    if let Some(dir) = xdg_runtime_dir.map(str::trim).filter(|s| !s.is_empty()) {
        return PathBuf::from(dir);
    }
    if is_macos && let Some(h) = home.map(str::trim).filter(|s| !s.is_empty()) {
        return PathBuf::from(h)
            .join("Library")
            .join("Caches")
            .join("rex-niri");
    }
    PathBuf::from(format!("/run/user/{uid}"))
}

/// Returns `$XDG_RUNTIME_DIR`, falling back to `$HOME/Library/Caches/rex-niri` on macOS or `/run/user/<euid>` on Linux.
pub fn runtime_dir() -> PathBuf {
    let xdg = std::env::var("XDG_RUNTIME_DIR").ok();
    let home = std::env::var("HOME").ok();
    resolve_runtime_dir_with(
        xdg.as_deref(),
        home.as_deref(),
        unsafe { libc::geteuid() },
        cfg!(target_os = "macos"),
    )
}

/// Pure local Rex socket resolver checking `$XDG_RUNTIME_DIR/rex/server.sock`,
/// then `$HOME/Library/Application Support/rex/server.sock` on macOS (or if absent),
/// before falling back to `runtime_dir().join("rex/server.sock")`.
pub fn resolve_local_socket_path_with(
    xdg_runtime_dir: Option<&str>,
    home: Option<&str>,
    uid: u32,
    is_macos: bool,
) -> PathBuf {
    if let Some(dir) = xdg_runtime_dir.map(str::trim).filter(|s| !s.is_empty()) {
        let xdg_sock = PathBuf::from(dir).join("rex").join("server.sock");
        if !is_macos || xdg_sock.exists() {
            return xdg_sock;
        }
    }
    if let Some(h) = home.map(str::trim).filter(|s| !s.is_empty()) {
        let mac_sock = PathBuf::from(h)
            .join("Library")
            .join("Application Support")
            .join("rex")
            .join("server.sock");
        if is_macos || mac_sock.exists() {
            return mac_sock;
        }
    }
    resolve_runtime_dir_with(xdg_runtime_dir, home, uid, is_macos)
        .join("rex")
        .join("server.sock")
}

/// Returns the local Rex control socket path (`$XDG_RUNTIME_DIR/rex/server.sock` or macOS Application Support).
pub fn local_socket_path() -> PathBuf {
    let xdg = std::env::var("XDG_RUNTIME_DIR").ok();
    let home = std::env::var("HOME").ok();
    resolve_local_socket_path_with(
        xdg.as_deref(),
        home.as_deref(),
        unsafe { libc::geteuid() },
        cfg!(target_os = "macos"),
    )
}

/// Returns `$XDG_RUNTIME_DIR/rex-fleet`.
pub fn fleet_dir() -> PathBuf {
    runtime_dir().join("rex-fleet")
}

/// Returns `$XDG_RUNTIME_DIR/rex-fleet/<host>.sock` after validating `<host>`.
pub fn fleet_socket_path(host: &str) -> Result<PathBuf> {
    validate_host_label(host)?;
    Ok(fleet_dir().join(format!("{host}.sock")))
}

/// Returns `$XDG_RUNTIME_DIR/rex-fleet/daemon-status.json` for daemon-cached fleet status.
pub fn daemon_status_cache_path() -> PathBuf {
    fleet_dir().join("daemon-status.json")
}

/// Returns `$XDG_RUNTIME_DIR/rex-open`.
pub fn rex_open_dir() -> PathBuf {
    runtime_dir().join("rex-open")
}

/// Returns the current system hostname.
pub fn local_hostname() -> String {
    gethostname::gethostname().to_string_lossy().into_owned()
}

/// Resolves the Rex endpoint and display host label for `rex-attach`.
///
/// Precedence:
/// 1. `--endpoint <URL>`
/// 2. `$XDG_RUNTIME_DIR/rex-fleet/<host>.sock` when `--host` is given and the socket exists
/// 3. `$XDG_RUNTIME_DIR/rex/server.sock` when `--host` is `local`, current hostname, or omitted
pub fn resolve_attach_endpoint(
    endpoint_arg: Option<&str>,
    host_arg: Option<&str>,
) -> Result<(RexEndpoint, String)> {
    let hostname = local_hostname();
    if let Some(ep) = endpoint_arg {
        let parsed = RexEndpoint::parse(ep)?;
        let label = host_arg
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
            .unwrap_or_else(|| "remote".to_owned());
        return Ok((parsed, label));
    }

    if let Some(host) = host_arg.map(str::trim).filter(|s| !s.is_empty()) {
        validate_host_label(host)?;
        let fleet_sock = fleet_socket_path(host)?;
        if fleet_sock.exists() {
            return Ok((RexEndpoint::Unix(fleet_sock), host.to_owned()));
        }
        if is_local_host_label(host, &hostname) {
            let local_sock = local_socket_path();
            if local_sock.exists() {
                return Ok((RexEndpoint::Unix(local_sock), "local".to_owned()));
            }
            if let Ok(env_ep) = std::env::var(rexrs::endpoint::SERVER_ENV)
                && !env_ep.trim().is_empty()
            {
                return Ok((RexEndpoint::parse(&env_ep)?, "local".to_owned()));
            }
            return Ok((RexEndpoint::Unix(local_sock), "local".to_owned()));
        }
        bail!(
            "no Rex tunnel socket for host {host:?} at {}",
            fleet_sock.display()
        );
    }

    let local_sock = local_socket_path();
    if local_sock.exists() {
        return Ok((RexEndpoint::Unix(local_sock), "local".to_owned()));
    }
    if let Ok(env_ep) = std::env::var(rexrs::endpoint::SERVER_ENV)
        && !env_ep.trim().is_empty()
    {
        return Ok((RexEndpoint::parse(&env_ep)?, "local".to_owned()));
    }
    Ok((RexEndpoint::Unix(local_sock), "local".to_owned()))
}

/// Parses `rex hosts list --json` output into `(label, endpoints)` pairs.
///
/// Accepts both the nested CLI shape (`{"hosts": [{"host": {"label": ..., "endpoints": [...]}}]}`)
/// and the flat shape (`{"hosts": [{"label": ..., "endpoints": [...]}]}`).
pub fn parse_cli_hosts_list(bytes: &[u8]) -> Vec<(String, Vec<String>)> {
    let Ok(root) = serde_json::from_slice::<Value>(bytes) else {
        return Vec::new();
    };
    let Some(items) = root.get("hosts").and_then(Value::as_array) else {
        return Vec::new();
    };
    let mut out = Vec::with_capacity(items.len());
    for item in items {
        let entry = item.get("host").unwrap_or(item);
        let Some(label) = entry
            .get("label")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            continue;
        };
        let endpoints: Vec<String> = entry
            .get("endpoints")
            .and_then(Value::as_array)
            .map(|arr| {
                arr.iter()
                    .filter_map(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_owned)
                    .collect()
            })
            .unwrap_or_default();
        out.push((label.to_owned(), endpoints));
    }
    out
}

/// Extracts direct connectable [`RexEndpoint`]s from a host's endpoint list (skipping `ssh://`).
///
/// Orders TLS endpoints (`https://` / `wss://`, e.g. Tailscale Serve `:7443`) ahead of
/// plaintext/local schemes (`ws://`, `http://`, `tcp://`, `unix://`) and deduplicates.
pub fn extract_direct_remote_endpoints(endpoints: &[String]) -> Vec<RexEndpoint> {
    let mut tls = Vec::new();
    let mut other = Vec::new();
    let mut seen = HashSet::new();

    for raw in endpoints {
        let trimmed = raw.trim();
        if trimmed.is_empty() || trimmed.starts_with("ssh://") {
            continue;
        }
        let Ok(parsed) = RexEndpoint::parse(trimmed) else {
            continue;
        };
        let key = parsed.display_str();
        if !seen.insert(key) {
            continue;
        }
        match &parsed {
            RexEndpoint::WebSocket(u) if u.scheme() == "wss" => tls.push(parsed),
            _ => other.push(parsed),
        }
    }

    tls.extend(other);
    tls
}

/// Returns the preferred direct remote endpoint (preferring `https://` / `wss://`), if any.
pub fn select_direct_remote_endpoint(endpoints: &[String]) -> Option<RexEndpoint> {
    extract_direct_remote_endpoints(endpoints)
        .into_iter()
        .next()
}

/// Queries `rex --autostart=false hosts list --json` within `timeout`.
pub async fn fetch_cli_hosts_registry(timeout: Duration) -> Vec<(String, Vec<String>)> {
    let Ok(Ok(output)) = tokio::time::timeout(
        timeout,
        Command::new("rex")
            .args(["--autostart=false", "hosts", "list", "--json"])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .output(),
    )
    .await
    else {
        return Vec::new();
    };
    if !output.status.success() {
        return Vec::new();
    }
    parse_cli_hosts_list(&output.stdout)
}

/// Fetches `(label, endpoints)` pairs from the local Rex server's `hosts.list` RPC,
/// falling back to `rex --autostart=false hosts list --json`.
pub async fn fetch_local_hosts_registry(timeout: Duration) -> Vec<(String, Vec<String>)> {
    let local_sock = local_socket_path();
    let local_ep = if local_sock.exists() {
        Some(RexEndpoint::Unix(local_sock))
    } else if let Ok(env_ep) = std::env::var(rexrs::endpoint::SERVER_ENV)
        && !env_ep.trim().is_empty()
    {
        RexEndpoint::parse(&env_ep).ok()
    } else {
        None
    };

    if let Some(ep) = local_ep
        && let Ok(mut client) =
            connect_control(&ep, ClientKind::Other, "rex-niri-hosts", timeout).await
    {
        let res = tokio::time::timeout(timeout, client.call(hosts::List::new())).await;
        let _ = tokio::time::timeout(Duration::from_millis(100), client.close()).await;
        if let Ok(Ok(list)) = res {
            return list
                .hosts
                .into_iter()
                .map(|h| (h.label, h.endpoints))
                .collect();
        }
    }

    fetch_cli_hosts_registry(timeout).await
}

fn host_labels_match(a: &str, b: &str) -> bool {
    a.eq_ignore_ascii_case(b)
        || strip_local_mdns_suffix(a).eq_ignore_ascii_case(strip_local_mdns_suffix(b))
}

/// Pure merger combining `$XDG_RUNTIME_DIR/rex-fleet/*.sock` tunnel sockets with direct remote
/// endpoints (`https://` / `wss://` / `ws://` / `tcp://`) from `hosts.list`.
///
/// For each remote host, any SSH tunnel socket is placed first, followed by direct endpoints
/// as first-class fallback when tunnels are absent or down.
pub fn merge_remote_fleet_endpoints(
    fleet_sockets: Vec<(String, PathBuf)>,
    host_entries: Vec<(String, Vec<String>)>,
    local_host: &str,
) -> Vec<(String, Vec<RexEndpoint>)> {
    let mut by_host: BTreeMap<String, Vec<RexEndpoint>> = BTreeMap::new();

    for (label, path) in fleet_sockets {
        if is_local_host_label(&label, local_host) || validate_host_label(&label).is_err() {
            continue;
        }
        by_host
            .entry(label)
            .or_default()
            .push(RexEndpoint::Unix(path));
    }

    for (label, raw_endpoints) in host_entries {
        if is_local_host_label(&label, local_host) || validate_host_label(&label).is_err() {
            continue;
        }
        let direct = extract_direct_remote_endpoints(&raw_endpoints);
        if direct.is_empty() {
            continue;
        }
        let target_key = by_host
            .keys()
            .find(|existing| host_labels_match(existing, &label))
            .cloned()
            .unwrap_or(label);
        let list = by_host.entry(target_key).or_default();
        for ep in direct {
            let key = ep.display_str();
            if !list.iter().any(|existing| existing.display_str() == key) {
                list.push(ep);
            }
        }
    }

    by_host.into_iter().collect()
}

/// Discovers all remote fleet hosts and their ordered candidate endpoints (SSH tunnel sockets
/// plus direct `https://`/`wss://` endpoints from local `rex hosts`).
pub async fn discover_remote_fleet_endpoints(
    fleet_path: &Path,
    local_host: &str,
    timeout: Duration,
) -> Vec<(String, Vec<RexEndpoint>)> {
    let sockets = list_fleet_sockets(fleet_path);
    let registry = fetch_local_hosts_registry(timeout).await;
    merge_remote_fleet_endpoints(sockets, registry, local_host)
}

/// Pure single-host endpoint resolver combining local socket, `$REX_SERVER`, optional fleet
/// tunnel socket, and `hosts.list` entries into ordered candidate endpoints.
pub fn resolve_host_endpoints_from_sources(
    host: &str,
    local_host: &str,
    local_sock: &Path,
    env_server: Option<&str>,
    fleet_sock: Option<PathBuf>,
    host_entries: &[(String, Vec<String>)],
) -> Result<(Vec<RexEndpoint>, String)> {
    let trimmed = host.trim();
    if is_local_host_label(trimmed, local_host) {
        let mut out = Vec::new();
        if local_sock.exists() {
            out.push(RexEndpoint::Unix(local_sock.to_path_buf()));
        }
        if let Some(ep) = env_server.map(str::trim).filter(|s| !s.is_empty()) {
            let parsed = RexEndpoint::parse(ep)?;
            if !out
                .iter()
                .any(|existing| existing.display_str() == parsed.display_str())
            {
                out.push(parsed);
            }
        }
        if out.is_empty() {
            out.push(RexEndpoint::Unix(local_sock.to_path_buf()));
        }
        return Ok((out, "local".to_owned()));
    }

    validate_host_label(trimmed)?;
    let mut out = Vec::new();
    let mut resolved_label = trimmed.to_owned();

    if let Some(sock) = fleet_sock {
        out.push(RexEndpoint::Unix(sock));
    }

    let matched = host_entries
        .iter()
        .find(|(lbl, _)| lbl == trimmed)
        .or_else(|| {
            host_entries
                .iter()
                .find(|(lbl, _)| host_labels_match(lbl, trimmed))
        });

    if let Some((lbl, raw_eps)) = matched {
        resolved_label = lbl.clone();
        for ep in extract_direct_remote_endpoints(raw_eps) {
            let key = ep.display_str();
            if !out.iter().any(|existing| existing.display_str() == key) {
                out.push(ep);
            }
        }
    }

    ensure!(
        !out.is_empty(),
        "no Rex tunnel socket or direct endpoint in rex hosts for host {trimmed:?}"
    );
    Ok((out, resolved_label))
}

async fn is_unix_socket_live(path: &Path, timeout: Duration) -> bool {
    if !path.exists() {
        return false;
    }
    matches!(
        tokio::time::timeout(timeout, UnixStream::connect(path)).await,
        Ok(Ok(_))
    )
}

/// Async version of [`resolve_attach_endpoint`] with first-class fallback to direct
/// `https://` / `wss://` endpoints registered in local `rex hosts` when an SSH tunnel
/// socket is absent or down.
pub async fn resolve_attach_endpoint_async(
    endpoint_arg: Option<&str>,
    host_arg: Option<&str>,
) -> Result<(RexEndpoint, String)> {
    let hostname = local_hostname();
    if let Some(ep) = endpoint_arg {
        let parsed = RexEndpoint::parse(ep)?;
        let label = host_arg
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
            .unwrap_or_else(|| "remote".to_owned());
        return Ok((parsed, label));
    }

    let Some(host) = host_arg.map(str::trim).filter(|s| !s.is_empty()) else {
        return resolve_attach_endpoint(None, None);
    };

    if is_local_host_label(host, &hostname) {
        return resolve_attach_endpoint(None, Some(host));
    }

    validate_host_label(host)?;
    let fleet_sock = fleet_socket_path(host)?;
    let sock_exists = fleet_sock.exists();
    if sock_exists && is_unix_socket_live(&fleet_sock, Duration::from_millis(250)).await {
        return Ok((RexEndpoint::Unix(fleet_sock), host.to_owned()));
    }

    let host_entries = fetch_local_hosts_registry(Duration::from_secs(2)).await;
    let env_server = std::env::var(rexrs::endpoint::SERVER_ENV).ok();
    let local_sock = local_socket_path();
    let (candidates, label) = resolve_host_endpoints_from_sources(
        host,
        &hostname,
        &local_sock,
        env_server.as_deref(),
        sock_exists.then_some(fleet_sock.clone()),
        &host_entries,
    )
    .with_context(|| {
        format!(
            "no Rex tunnel socket at {} and no reachable endpoint in rex hosts for host {host:?}",
            fleet_sock.display()
        )
    })?;

    // If the Unix socket was stale (failed the quick liveness probe above), prefer the first
    // direct remote endpoint (e.g. `wss://*.bison-tailor.ts.net:7443`) over the dead socket.
    if let Some(direct) = candidates
        .iter()
        .find(|ep| !matches!(ep, RexEndpoint::Unix(p) if sock_exists && p == &fleet_sock))
    {
        return Ok((direct.clone(), label));
    }

    Ok((candidates[0].clone(), label))
}

/// Connects an [`AsyncRexClient`] to the first reachable endpoint in `endpoints` within `timeout`.
pub async fn connect_control_any(
    endpoints: &[RexEndpoint],
    kind: ClientKind,
    name: &str,
    timeout: Duration,
) -> Result<(AsyncRexClient<WsTransport>, RexEndpoint)> {
    ensure!(!endpoints.is_empty(), "no candidate Rex endpoints provided");
    let deadline = tokio::time::Instant::now() + timeout;
    let mut last_err: Option<anyhow::Error> = None;

    for ep in endpoints {
        if let RexEndpoint::Unix(p) = ep
            && !p.exists()
        {
            last_err = Some(anyhow::anyhow!(
                "Unix socket {} does not exist",
                p.display()
            ));
            continue;
        }
        let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
        if remaining.is_zero() {
            break;
        }
        match connect_control(ep, kind, name, remaining).await {
            Ok(client) => return Ok((client, ep.clone())),
            Err(err) => last_err = Some(err),
        }
    }

    Err(last_err.unwrap_or_else(|| anyhow::anyhow!("timed out connecting to Rex endpoints")))
}

struct TokioStreamWrapper(Box<dyn BoxedIo>);

impl AsyncRead for TokioStreamWrapper {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<io::Result<()>> {
        Pin::new(&mut self.0).poll_read(cx, buf)
    }
}

impl AsyncWrite for TokioStreamWrapper {
    fn poll_write(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &[u8],
    ) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.0).poll_write(cx, buf)
    }

    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.0).poll_flush(cx)
    }

    fn poll_shutdown(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.0).poll_shutdown(cx)
    }
}

const TCP_KEEPALIVE_IDLE_SECS: libc::c_int = 15;
const TCP_KEEPALIVE_INTERVAL_SECS: libc::c_int = 5;
const TCP_KEEPALIVE_PROBE_COUNT: libc::c_int = 3;

/// Enables OS-level TCP keepalive probes on `tcp` so half-open sockets (e.g. after
/// laptop sleep/wake or Tailscale DERP/WireGuard churn) fail promptly instead of
/// remaining wedged in `ESTABLISHED`.
pub(crate) fn configure_tcp_keepalive(tcp: &TcpStream) {
    use std::os::fd::AsRawFd;
    let fd = tcp.as_raw_fd();
    let enable: libc::c_int = 1;
    let idle = TCP_KEEPALIVE_IDLE_SECS;
    let interval = TCP_KEEPALIVE_INTERVAL_SECS;
    let count = TCP_KEEPALIVE_PROBE_COUNT;
    // SAFETY: `fd` is a valid open TCP socket descriptor owned by `tcp`, and every
    // pointer/size pair refers to an initialized `libc::c_int`.
    unsafe {
        let _ = libc::setsockopt(
            fd,
            libc::SOL_SOCKET,
            libc::SO_KEEPALIVE,
            (&enable as *const libc::c_int).cast(),
            std::mem::size_of::<libc::c_int>() as libc::socklen_t,
        );
        #[cfg(target_os = "macos")]
        let _ = libc::setsockopt(
            fd,
            libc::IPPROTO_TCP,
            libc::TCP_KEEPALIVE,
            (&idle as *const libc::c_int).cast(),
            std::mem::size_of::<libc::c_int>() as libc::socklen_t,
        );
        #[cfg(target_os = "linux")]
        let _ = libc::setsockopt(
            fd,
            libc::IPPROTO_TCP,
            libc::TCP_KEEPIDLE,
            (&idle as *const libc::c_int).cast(),
            std::mem::size_of::<libc::c_int>() as libc::socklen_t,
        );
        #[cfg(any(target_os = "linux", target_os = "macos"))]
        {
            let _ = libc::setsockopt(
                fd,
                libc::IPPROTO_TCP,
                libc::TCP_KEEPINTVL,
                (&interval as *const libc::c_int).cast(),
                std::mem::size_of::<libc::c_int>() as libc::socklen_t,
            );
            let _ = libc::setsockopt(
                fd,
                libc::IPPROTO_TCP,
                libc::TCP_KEEPCNT,
                (&count as *const libc::c_int).cast(),
                std::mem::size_of::<libc::c_int>() as libc::socklen_t,
            );
        }
    }
}

/// Opens a raw WebSocket connection to `endpoint` at `path` negotiating `subprotocol`.
pub async fn open_websocket(
    endpoint: &RexEndpoint,
    path: &str,
    subprotocol: &str,
) -> Result<DataSocket> {
    ensure_rustls_provider();
    let ws_url = endpoint.ws_url(path)?;
    let mut request = ws_url.as_str().into_client_request()?;
    request.headers_mut().insert(
        "Sec-WebSocket-Protocol",
        HeaderValue::from_str(subprotocol)?,
    );

    let io: Box<dyn BoxedIo> = match endpoint {
        RexEndpoint::Unix(sock_path) => {
            let stream = UnixStream::connect(sock_path).await.with_context(|| {
                format!("failed to connect to Unix socket {}", sock_path.display())
            })?;
            Box::new(TokioStreamWrapper(Box::new(stream)))
        }
        RexEndpoint::WebSocket(url) => {
            let host = url.host_str().context("WebSocket URL missing host")?;
            let port = url
                .port_or_known_default()
                .context("WebSocket URL missing port")?;
            let tcp = TcpStream::connect((host, port))
                .await
                .with_context(|| format!("failed to connect to {host}:{port}"))?;
            let _ = tcp.set_nodelay(true);
            configure_tcp_keepalive(&tcp);
            Box::new(TokioStreamWrapper(Box::new(tcp)))
        }
    };

    let (socket, response) =
        tokio_tungstenite::client_async_tls_with_config(request, io, None, None)
            .await
            .with_context(|| format!("WebSocket handshake failed for {ws_url}"))?;

    let negotiated = response
        .headers()
        .get("Sec-WebSocket-Protocol")
        .and_then(|v| v.to_str().ok());
    ensure!(
        negotiated == Some(subprotocol),
        "server did not negotiate subprotocol {subprotocol:?} (got {negotiated:?})"
    );
    Ok(socket)
}

/// `rexrs::AsyncTransport` implementation supporting `unix://`, `ws://`, and `wss://`.
pub struct WsTransport {
    socket: DataSocket,
}

impl WsTransport {
    pub fn new(socket: DataSocket) -> Self {
        Self { socket }
    }
}

impl AsyncTransport for WsTransport {
    async fn send(&mut self, text: String) -> rexrs::Result<()> {
        self.socket
            .send(Message::text(text))
            .await
            .map_err(rexrs::Error::transport)
    }

    async fn recv(&mut self) -> rexrs::Result<Frame> {
        loop {
            match self.socket.next().await {
                Some(Ok(Message::Text(text))) => return Ok(Frame::Text(text.as_str().to_owned())),
                Some(Ok(Message::Close(frame))) => {
                    return Ok(match frame {
                        Some(f) => Frame::Closed {
                            code: Some(f.code.into()),
                            reason: f.reason.as_str().to_owned(),
                        },
                        None => Frame::Closed {
                            code: None,
                            reason: String::new(),
                        },
                    });
                }
                Some(Ok(_)) => continue,
                None
                | Some(Err(
                    tungstenite::Error::ConnectionClosed | tungstenite::Error::AlreadyClosed,
                )) => {
                    return Ok(Frame::Closed {
                        code: None,
                        reason: String::new(),
                    });
                }
                Some(Err(err)) => return Err(rexrs::Error::transport(err)),
            }
        }
    }

    async fn close(&mut self) -> rexrs::Result<()> {
        let normal_close = tungstenite::protocol::CloseFrame {
            code: tungstenite::protocol::frame::coding::CloseCode::Normal,
            reason: tungstenite::Utf8Bytes::from_static(""),
        };
        match self.socket.close(Some(normal_close)).await {
            Ok(())
            | Err(tungstenite::Error::ConnectionClosed | tungstenite::Error::AlreadyClosed) => {}
            Err(err) => return Err(rexrs::Error::transport(err)),
        }
        while let Some(msg) = self.socket.next().await {
            match msg {
                Ok(_) => continue,
                Err(tungstenite::Error::ConnectionClosed | tungstenite::Error::AlreadyClosed) => {
                    break;
                }
                Err(err) => return Err(rexrs::Error::transport(err)),
            }
        }
        Ok(())
    }
}

/// Connects an [`AsyncRexClient`] to `endpoint` with bounded timeout and full API revision negotiation.
pub async fn connect_control(
    endpoint: &RexEndpoint,
    kind: ClientKind,
    name: &str,
    timeout: Duration,
) -> Result<AsyncRexClient<WsTransport>> {
    let fut = async {
        let socket = open_websocket(endpoint, CONTROL_PATH, CONTROL_SUBPROTOCOL).await?;
        let client = AsyncRexClient::builder()
            .kind(kind)
            .name(name)
            .version(env!("CARGO_PKG_VERSION"))
            .label(local_hostname())
            .api_revisions(0..=API_REVISION)
            .connect_with(WsTransport::new(socket))
            .await
            .context("Rex control protocol handshake failed")?;
        Ok::<_, anyhow::Error>(client)
    };
    tokio::time::timeout(timeout, fut)
        .await
        .with_context(|| format!("timed out connecting to {}", endpoint.display_str()))?
}

async fn open_data_stream_with_protocol(
    endpoint: &RexEndpoint,
    ticket: &str,
    protocol: &str,
) -> Result<(DataSocket, DataWelcome)> {
    let mut socket = tokio::time::timeout(
        Duration::from_secs(8),
        open_websocket(endpoint, DATA_PATH, protocol),
    )
    .await
    .context("data WebSocket connect timed out")??;

    let hello = encode_data_hello(ticket)?;
    socket.send(Message::Binary(hello.into())).await?;

    let welcome_bytes = tokio::time::timeout(Duration::from_secs(8), next_binary(&mut socket))
        .await
        .context("data WELCOME timed out")??;
    let welcome = decode_data_welcome(&welcome_bytes)?;
    Ok((socket, welcome))
}

/// Opens a `rex.data.terminal.v1` data WebSocket on `/api/data` and completes the binary handshake.
pub async fn open_data_stream(
    endpoint: &RexEndpoint,
    ticket: &str,
) -> Result<(DataSocket, DataWelcome)> {
    open_data_stream_with_protocol(endpoint, ticket, DATA_PROTOCOL).await
}

/// Opens a `rex.data.bytes.v1` data WebSocket on `/api/data` and completes the binary handshake.
pub async fn open_bytes_stream(
    endpoint: &RexEndpoint,
    ticket: &str,
) -> Result<(DataSocket, DataWelcome)> {
    open_data_stream_with_protocol(endpoint, ticket, BYTES_PROTOCOL).await
}

const REX_OPEN_MAX_FILES: usize = 20;
const REX_OPEN_MAX_AGE: Duration = Duration::from_secs(24 * 60 * 60);

/// Prunes stale downloads in `dir` (older than `max_age` or beyond `max_files - 1` most recent)
/// so `$XDG_RUNTIME_DIR/rex-open/` cannot exhaust tmpfs.
pub fn prune_rex_open_dir(dir: &Path, max_files: usize, max_age: Duration) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    let now = SystemTime::now();
    let mut survivors: Vec<(SystemTime, PathBuf)> = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        let Ok(meta) = std::fs::symlink_metadata(&path) else {
            continue;
        };
        if !meta.file_type().is_file() {
            continue;
        }
        let mtime = meta.modified().unwrap_or(SystemTime::UNIX_EPOCH);
        if now.duration_since(mtime).is_ok_and(|age| age > max_age) {
            let _ = std::fs::remove_file(&path);
        } else {
            survivors.push((mtime, path));
        }
    }
    let keep = max_files.saturating_sub(1);
    if survivors.len() > keep {
        survivors.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
        let to_remove = survivors.len() - keep;
        for (_, path) in survivors.into_iter().take(to_remove) {
            let _ = std::fs::remove_file(path);
        }
    }
}

/// Downloads a `rex.data.bytes.v1` stream into `dest_path` (mode `0600`), enforcing `max_bytes`.
pub async fn download_bytes_stream_to_file(
    endpoint: &RexEndpoint,
    ticket: &str,
    dest_path: &Path,
    max_bytes: usize,
) -> Result<usize> {
    if let Some(parent) = dest_path.parent() {
        std::fs::create_dir_all(parent)?;
        std::fs::set_permissions(parent, std::fs::Permissions::from_mode(0o700))?;
        prune_rex_open_dir(parent, REX_OPEN_MAX_FILES, REX_OPEN_MAX_AGE);
    }

    let (mut socket, _welcome) = open_bytes_stream(endpoint, ticket).await?;

    let std_file = std::fs::OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(true)
        .mode(0o600)
        .open(dest_path)
        .with_context(|| format!("failed to create download target {}", dest_path.display()))?;
    let _ = std_file.set_permissions(std::fs::Permissions::from_mode(0o600));
    let mut file = tokio::fs::File::from_std(std_file);

    let res: Result<usize> = tokio::time::timeout(Duration::from_secs(120), async {
        let mut total = 0usize;
        loop {
            match tokio::time::timeout(Duration::from_secs(30), socket.next()).await {
                Ok(Some(Ok(Message::Binary(bytes)))) => {
                    let next_total = total
                        .checked_add(bytes.len())
                        .ok_or_else(|| anyhow::anyhow!("download size overflow"))?;
                    ensure!(
                        next_total <= max_bytes,
                        "downloaded file exceeds {} byte limit",
                        max_bytes
                    );
                    if !bytes.is_empty() {
                        file.write_all(&bytes).await?;
                        total = next_total;
                    }
                }
                Ok(Some(Ok(Message::Close(frame)))) => {
                    if let Some(f) = frame
                        && f.code != CloseCode::Normal
                    {
                        bail!(
                            "download stream closed abnormally ({}): {}",
                            u16::from(f.code),
                            f.reason
                        );
                    }
                    break;
                }
                Ok(Some(Ok(_))) => {}
                Ok(None) => break,
                Ok(Some(Err(err))) => return Err(err.into()),
                Err(_) => bail!("download stream read timed out"),
            }
        }
        file.flush().await?;
        file.sync_all().await?;
        Ok(total)
    })
    .await
    .context("download timed out")?;

    if res.is_err() {
        drop(file);
        let _ = std::fs::remove_file(dest_path);
    }
    res
}

pub const MAX_UPLOAD_BYTES: usize = 100 * 1024 * 1024;
const UPLOAD_CHUNK_BYTES: usize = 64 * 1024;

/// Extracts a safe single-component filename without control characters for `terminal.upload_begin`.
pub fn sanitize_upload_filename(path: &Path) -> Result<String> {
    let raw = path.file_name().and_then(|n| n.to_str()).ok_or_else(|| {
        anyhow::anyhow!("upload path {} has no valid UTF-8 filename", path.display())
    })?;
    let clean: String = raw.chars().filter(|c| !c.is_control()).collect();
    ensure!(
        !clean.is_empty() && clean != "." && clean != "..",
        "invalid upload filename {:?}",
        raw
    );
    Ok(clean)
}

/// Streams a local file to a `rex.data.bytes.v1` WebSocket opened from `UploadBegin`.
pub async fn upload_bytes_stream_from_file(
    endpoint: &RexEndpoint,
    ticket: &str,
    src_path: &Path,
    expected_size: usize,
) -> Result<usize> {
    let (mut socket, _welcome) = open_bytes_stream(endpoint, ticket).await?;
    let mut file = tokio::fs::File::open(src_path)
        .await
        .with_context(|| format!("failed to open upload source {}", src_path.display()))?;

    let sent = tokio::time::timeout(Duration::from_secs(120), async {
        let mut total = 0usize;
        let mut buf = vec![0u8; UPLOAD_CHUNK_BYTES];
        loop {
            let n = file.read(&mut buf).await?;
            if n == 0 {
                break;
            }
            let next_total = total
                .checked_add(n)
                .ok_or_else(|| anyhow::anyhow!("upload byte count overflow"))?;
            ensure!(
                next_total <= expected_size,
                "upload file grew beyond reserved size ({expected_size} bytes)"
            );
            socket
                .send(Message::Binary(buf[..n].to_vec().into()))
                .await?;
            total = next_total;
        }
        ensure!(
            total == expected_size,
            "upload file truncated: sent {total} bytes, expected {expected_size}"
        );

        let normal_close = tungstenite::protocol::CloseFrame {
            code: CloseCode::Normal,
            reason: tungstenite::Utf8Bytes::from_static(""),
        };
        match socket.close(Some(normal_close)).await {
            Ok(())
            | Err(tungstenite::Error::ConnectionClosed | tungstenite::Error::AlreadyClosed) => {}
            Err(err) => return Err(err.into()),
        }

        while let Ok(item) = tokio::time::timeout(Duration::from_secs(15), socket.next()).await {
            match item {
                Some(Ok(Message::Close(frame))) => {
                    if let Some(f) = frame
                        && f.code != CloseCode::Normal
                    {
                        bail!(
                            "upload stream rejected by server ({}): {}",
                            u16::from(f.code),
                            f.reason
                        );
                    }
                    break;
                }
                Some(Ok(_)) => continue,
                Some(Err(
                    tungstenite::Error::ConnectionClosed | tungstenite::Error::AlreadyClosed,
                ))
                | None => break,
                Some(Err(err)) => return Err(err.into()),
            }
        }
        Ok(total)
    })
    .await
    .context("upload timed out")??;

    Ok(sent)
}

/// Uploads `src_path` (up to `max_bytes`) to `(session_id, block_id)` using an existing control client.
pub async fn upload_file_with_client(
    endpoint: &RexEndpoint,
    client: &mut AsyncRexClient<WsTransport>,
    session_id: &str,
    block_id: &str,
    src_path: &Path,
    max_bytes: usize,
) -> Result<usize> {
    let meta = tokio::fs::metadata(src_path)
        .await
        .with_context(|| format!("failed to stat {}", src_path.display()))?;
    ensure!(
        meta.is_file(),
        "upload source {} is not a regular file",
        src_path.display()
    );
    let size_u64 = meta.len();
    let size = usize::try_from(size_u64).context("upload file size exceeds usize")?;
    ensure!(
        size <= max_bytes,
        "upload file {} ({size} bytes) exceeds {} byte limit",
        src_path.display(),
        max_bytes
    );

    let filename = sanitize_upload_filename(src_path)?;
    let uuid = generate_uuid_v4()?;
    let upload_ref = format!("upload:{uuid}");

    client
        .call(session::Attach::new(session_id))
        .await
        .context("session.attach for upload failed")?;

    let resp = client
        .call(
            terminal::UploadBegin::new(upload_ref, filename, size as i64).on(session_id, block_id),
        )
        .await
        .context("com.superlogical.terminal.upload_begin failed")?;
    ensure!(
        !resp.ticket.is_empty(),
        "upload_begin did not return a data ticket"
    );

    upload_bytes_stream_from_file(endpoint, &resp.ticket, src_path, size).await
}

/// Connects to `endpoint` and uploads `src_path` (up to `max_bytes`) into `(session_id, block_id)`.
pub async fn upload_file_to_block(
    endpoint: &RexEndpoint,
    session_id: &str,
    block_id: &str,
    src_path: &Path,
    max_bytes: usize,
) -> Result<usize> {
    let mut client = connect_control(
        endpoint,
        ClientKind::Cli,
        "rex-niri-upload",
        Duration::from_secs(5),
    )
    .await?;
    let res = upload_file_with_client(
        endpoint,
        &mut client,
        session_id,
        block_id,
        src_path,
        max_bytes,
    )
    .await;
    let _ = tokio::time::timeout(Duration::from_millis(200), client.close()).await;
    res
}

/// Reads the next binary WebSocket frame from a data stream.
pub async fn next_binary(socket: &mut DataSocket) -> Result<Vec<u8>> {
    loop {
        match socket.next().await {
            Some(Ok(Message::Binary(bytes))) => return Ok(bytes.to_vec()),
            Some(Ok(Message::Close(frame))) => {
                let (code, reason) = frame
                    .map(|f| (Some(u16::from(f.code)), f.reason.to_string()))
                    .unwrap_or((None, String::new()));
                bail!("data connection closed ({code:?}): {reason}");
            }
            Some(Ok(_)) => {
                let _ = socket.flush().await;
            }
            Some(Err(err)) => return Err(err.into()),
            None => bail!("data connection ended"),
        }
    }
}

/// Checks whether a Unix socket path accepts connections (quickly distinguishing live sockets from stale files).
pub fn list_fleet_sockets(dir: &Path) -> Vec<(String, PathBuf)> {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|e| e.to_str()) != Some("sock") {
            continue;
        }
        let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else {
            continue;
        };
        if validate_host_label(stem).is_err() {
            continue;
        }
        out.push((stem.to_owned(), path));
    }
    out.sort_by(|a, b| a.0.cmp(&b.0));
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_supported_endpoint_schemes() {
        assert_eq!(
            RexEndpoint::parse("unix:///run/user/1000/rex/server.sock").unwrap(),
            RexEndpoint::Unix(PathBuf::from("/run/user/1000/rex/server.sock"))
        );
        assert_eq!(
            RexEndpoint::parse("/tmp/test.sock").unwrap(),
            RexEndpoint::Unix(PathBuf::from("/tmp/test.sock"))
        );
        let ws = RexEndpoint::parse("ws://127.0.0.1:8080/").unwrap();
        assert_eq!(
            ws.ws_url("/api/data").unwrap(),
            "ws://127.0.0.1:8080/api/data"
        );
        let wss = RexEndpoint::parse("wss://rex.example.ts.net").unwrap();
        assert_eq!(
            wss.ws_url("/api/control").unwrap(),
            "wss://rex.example.ts.net/api/control"
        );
        assert!(RexEndpoint::parse("ftp://example.com").is_err());
        assert!(RexEndpoint::parse("").is_err());
    }

    #[test]
    fn resolve_attach_endpoint_precedence() {
        let tmp = tempfile::tempdir().unwrap();
        let fleet = tmp.path().join("rex-fleet");
        std::fs::create_dir_all(&fleet).unwrap();
        let fake_sock = fleet.join("aspen1.sock");
        std::fs::write(&fake_sock, b"").unwrap();

        // Explicit endpoint overrides everything.
        let (ep, label) =
            resolve_attach_endpoint(Some("wss://box.ts.net"), Some("aspen1")).unwrap();
        assert_eq!(label, "aspen1");
        assert!(matches!(ep, RexEndpoint::WebSocket(_)));

        // Rejects invalid host label traversal.
        assert!(resolve_attach_endpoint(None, Some("../bad")).is_err());
    }

    async fn spawn_mock_bytes_server(
        chunks: Vec<Vec<u8>>,
        close_code: CloseCode,
    ) -> (String, tokio::task::JoinHandle<()>) {
        use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let handle = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let mut ws = tokio_tungstenite::accept_hdr_async(
                stream,
                |req: &tokio_tungstenite::tungstenite::handshake::server::Request,
                 mut resp: tokio_tungstenite::tungstenite::handshake::server::Response| {
                    let proto = req
                        .headers()
                        .get("Sec-WebSocket-Protocol")
                        .unwrap()
                        .clone();
                    assert_eq!(proto.to_str().unwrap(), BYTES_PROTOCOL);
                    resp.headers_mut().insert("Sec-WebSocket-Protocol", proto);
                    Ok(resp)
                },
            )
            .await
            .unwrap();

            let hello = ws.next().await.unwrap().unwrap().into_data();
            assert_eq!(hello.len(), 17);
            assert_eq!(hello[0], 1);

            let mut welcome = [0u8; 32];
            welcome[0] = 0x81;
            welcome[1..17].copy_from_slice(&[0x33u8; 16]);
            welcome[20..24].copy_from_slice(&60_000u32.to_le_bytes());
            welcome[24..32].copy_from_slice(&1u64.to_le_bytes());
            ws.send(Message::Binary(welcome.to_vec().into()))
                .await
                .unwrap();

            for c in chunks {
                ws.send(Message::Binary(c.into())).await.unwrap();
            }
            let _ = ws
                .close(Some(tokio_tungstenite::tungstenite::protocol::CloseFrame {
                    code: close_code,
                    reason: tokio_tungstenite::tungstenite::Utf8Bytes::from_static(""),
                }))
                .await;
        });
        let ticket = URL_SAFE_NO_PAD.encode([0x44u8; 16]);
        let ep = format!("ws://{addr}");
        let _ = ticket;
        (ep, handle)
    }

    #[tokio::test]
    async fn download_bytes_stream_writes_0600_and_cleans_up_on_limit_or_error() {
        use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
        let ticket = URL_SAFE_NO_PAD.encode([0x44u8; 16]);
        let tmp = tempfile::tempdir().unwrap();

        // 1. Happy path.
        let (ep_url, srv) = spawn_mock_bytes_server(
            vec![b"hello ".to_vec(), b"world".to_vec(), Vec::new()],
            CloseCode::Normal,
        )
        .await;
        let dest = tmp.path().join("rex-open").join("ok.txt");
        let n = download_bytes_stream_to_file(
            &RexEndpoint::parse(&ep_url).unwrap(),
            &ticket,
            &dest,
            1024,
        )
        .await
        .unwrap();
        assert_eq!(n, 11);
        assert_eq!(std::fs::read(&dest).unwrap(), b"hello world");
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(
            std::fs::metadata(&dest).unwrap().permissions().mode() & 0o777,
            0o600
        );
        srv.await.unwrap();

        // 2. Exceeds max_bytes -> error and partial file removed.
        let (ep_url2, srv2) =
            spawn_mock_bytes_server(vec![vec![b'a'; 64]], CloseCode::Normal).await;
        let dest2 = tmp.path().join("rex-open").join("big.txt");
        assert!(
            download_bytes_stream_to_file(
                &RexEndpoint::parse(&ep_url2).unwrap(),
                &ticket,
                &dest2,
                16
            )
            .await
            .is_err()
        );
        assert!(!dest2.exists());
        srv2.await.unwrap();

        // 3. Abnormal close code -> error and partial file removed.
        let (ep_url3, srv3) =
            spawn_mock_bytes_server(vec![b"partial".to_vec()], CloseCode::Error).await;
        let dest3 = tmp.path().join("rex-open").join("err.txt");
        assert!(
            download_bytes_stream_to_file(
                &RexEndpoint::parse(&ep_url3).unwrap(),
                &ticket,
                &dest3,
                1024
            )
            .await
            .is_err()
        );
        assert!(!dest3.exists());
        srv3.await.unwrap();
    }

    #[test]
    fn prunes_rex_open_dir_to_max_files() {
        let tmp = tempfile::tempdir().unwrap();
        for i in 0..25u32 {
            let p = tmp.path().join(format!("file-{i:02}.txt"));
            std::fs::write(&p, b"x").unwrap();
        }
        prune_rex_open_dir(tmp.path(), 20, Duration::from_secs(3600));
        let remaining = std::fs::read_dir(tmp.path()).unwrap().count();
        assert_eq!(remaining, 19);
    }

    #[tokio::test]
    async fn upload_bytes_stream_sends_chunks_and_normal_close() {
        use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let srv = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let mut ws = tokio_tungstenite::accept_hdr_async(
                stream,
                |req: &tokio_tungstenite::tungstenite::handshake::server::Request,
                 mut resp: tokio_tungstenite::tungstenite::handshake::server::Response| {
                    let proto = req
                        .headers()
                        .get("Sec-WebSocket-Protocol")
                        .unwrap()
                        .clone();
                    assert_eq!(proto.to_str().unwrap(), BYTES_PROTOCOL);
                    resp.headers_mut().insert("Sec-WebSocket-Protocol", proto);
                    Ok(resp)
                },
            )
            .await
            .unwrap();

            let hello = ws.next().await.unwrap().unwrap().into_data();
            assert_eq!(hello.len(), 17);
            assert_eq!(hello[0], 1);

            let mut welcome = [0u8; 32];
            welcome[0] = 0x81;
            welcome[1..17].copy_from_slice(&[0x55u8; 16]);
            welcome[20..24].copy_from_slice(&60_000u32.to_le_bytes());
            welcome[24..32].copy_from_slice(&1u64.to_le_bytes());
            ws.send(Message::Binary(welcome.to_vec().into()))
                .await
                .unwrap();

            let mut received = Vec::new();
            while let Some(msg_res) = ws.next().await {
                match msg_res {
                    Ok(Message::Binary(b)) => received.extend_from_slice(&b),
                    Ok(Message::Close(frame)) => {
                        assert_eq!(frame.map(|f| f.code), Some(CloseCode::Normal));
                        let _ = ws.flush().await;
                        break;
                    }
                    Ok(_) => {}
                    Err(_) => break,
                }
            }
            while let Some(Ok(_)) = ws.next().await {}
            received
        });

        let tmp = tempfile::tempdir().unwrap();
        let src = tmp.path().join("hello.txt");
        std::fs::write(&src, b"UPLOAD_PAYLOAD_OK").unwrap();
        let ticket = URL_SAFE_NO_PAD.encode([0x44u8; 16]);
        let sent = upload_bytes_stream_from_file(
            &RexEndpoint::parse(&format!("ws://{addr}")).unwrap(),
            &ticket,
            &src,
            17,
        )
        .await
        .unwrap();
        assert_eq!(sent, 17);
        assert_eq!(srv.await.unwrap(), b"UPLOAD_PAYLOAD_OK");
    }

    #[test]
    fn macos_runtime_dir_and_local_socket_path_resolution() {
        assert_eq!(
            resolve_runtime_dir_with(None, Some("/Users/britton"), 501, true),
            PathBuf::from("/Users/britton/Library/Caches/rex-niri")
        );
        assert_eq!(
            resolve_runtime_dir_with(None, Some("/home/britton"), 1000, false),
            PathBuf::from("/run/user/1000")
        );
        assert_eq!(
            resolve_local_socket_path_with(None, Some("/Users/britton"), 501, true),
            PathBuf::from("/Users/britton/Library/Application Support/rex/server.sock")
        );
        assert_eq!(
            resolve_local_socket_path_with(
                Some("/run/user/1000"),
                Some("/home/britton"),
                1000,
                false
            ),
            PathBuf::from("/run/user/1000/rex/server.sock")
        );
    }

    #[tokio::test]
    async fn configure_tcp_keepalive_enables_kernel_keepalive_options() {
        use std::os::fd::AsRawFd;

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let accept = tokio::spawn(async move { listener.accept().await.unwrap() });
        let client = TcpStream::connect(addr).await.unwrap();
        let _server = accept.await.unwrap();

        configure_tcp_keepalive(&client);

        let getsock_int = |level: libc::c_int, opt: libc::c_int| -> libc::c_int {
            let mut val: libc::c_int = 0;
            let mut len = std::mem::size_of::<libc::c_int>() as libc::socklen_t;
            // SAFETY: `client` holds a valid socket fd; `val` and `len` match `c_int`.
            let rc = unsafe {
                libc::getsockopt(
                    client.as_raw_fd(),
                    level,
                    opt,
                    (&mut val as *mut libc::c_int).cast(),
                    &mut len,
                )
            };
            assert_eq!(rc, 0, "getsockopt({level}, {opt}) failed");
            val
        };

        assert_ne!(getsock_int(libc::SOL_SOCKET, libc::SO_KEEPALIVE), 0);
        #[cfg(target_os = "linux")]
        assert_eq!(
            getsock_int(libc::IPPROTO_TCP, libc::TCP_KEEPIDLE),
            TCP_KEEPALIVE_IDLE_SECS
        );
        #[cfg(target_os = "macos")]
        assert_eq!(
            getsock_int(libc::IPPROTO_TCP, libc::TCP_KEEPALIVE),
            TCP_KEEPALIVE_IDLE_SECS
        );
        #[cfg(any(target_os = "linux", target_os = "macos"))]
        {
            assert_eq!(
                getsock_int(libc::IPPROTO_TCP, libc::TCP_KEEPINTVL),
                TCP_KEEPALIVE_INTERVAL_SECS
            );
            assert_eq!(
                getsock_int(libc::IPPROTO_TCP, libc::TCP_KEEPCNT),
                TCP_KEEPALIVE_PROBE_COUNT
            );
        }
    }

    #[test]
    fn parses_nested_and_flat_cli_hosts_list_json() {
        let nested = br#"{
          "home": { "endpoint": "unix:///run/user/1555/rex/server.sock", "this_machine": true },
          "hosts": [
            {
              "host": {
                "id": "host:1",
                "label": "aspen1",
                "endpoints": ["https://aspen1.bison-tailor.ts.net:7443"]
              },
              "from": "home",
              "held": false
            },
            {
              "host": {
                "id": "host:2",
                "label": "britton-air",
                "endpoints": ["ssh://brittonr@britton-air", "https://brittonrs-macbook-air.bison-tailor.ts.net:7443"]
              },
              "from": "home",
              "held": false
            }
          ]
        }"#;
        let parsed = parse_cli_hosts_list(nested);
        assert_eq!(parsed.len(), 2);
        assert_eq!(parsed[0].0, "aspen1");
        assert_eq!(
            parsed[0].1,
            vec!["https://aspen1.bison-tailor.ts.net:7443".to_owned()]
        );
        assert_eq!(parsed[1].0, "britton-air");
        assert_eq!(parsed[1].1.len(), 2);

        let flat = br#"{
          "hosts": [
            { "label": "aspen3", "endpoints": ["https://aspen3-1.bison-tailor.ts.net:7443"] }
          ]
        }"#;
        let parsed_flat = parse_cli_hosts_list(flat);
        assert_eq!(parsed_flat.len(), 1);
        assert_eq!(parsed_flat[0].0, "aspen3");
    }

    #[test]
    fn extracts_and_merges_tailnet_https_and_ssh_tunnel_endpoints() {
        let direct = extract_direct_remote_endpoints(&[
            "ssh://brittonr@aspen3".to_owned(),
            "tcp://100.108.13.4:7443".to_owned(),
            "https://aspen3-1.bison-tailor.ts.net:7443".to_owned(),
            "wss://aspen3-1.bison-tailor.ts.net:7443/".to_owned(),
        ]);
        // TLS wss:// is ordered ahead of plaintext ws:// and deduplicated.
        assert_eq!(direct.len(), 2);
        assert_eq!(
            direct[0].display_str(),
            "wss://aspen3-1.bison-tailor.ts.net:7443/"
        );
        assert_eq!(direct[1].display_str(), "ws://100.108.13.4:7443/");

        let merged = merge_remote_fleet_endpoints(
            vec![(
                "aspen1".to_owned(),
                PathBuf::from("/run/user/1555/rex-fleet/aspen1.sock"),
            )],
            vec![
                (
                    "aspen1".to_owned(),
                    vec!["https://aspen1.bison-tailor.ts.net:7443".to_owned()],
                ),
                (
                    "aspen3".to_owned(),
                    vec!["https://aspen3-1.bison-tailor.ts.net:7443".to_owned()],
                ),
                (
                    "britton-air".to_owned(),
                    vec!["https://brittonrs-macbook-air.bison-tailor.ts.net:7443".to_owned()],
                ),
                (
                    "britton-desktop".to_owned(),
                    vec!["https://britton-desktop.bison-tailor.ts.net:7443".to_owned()],
                ),
            ],
            "britton-desktop",
        );
        // Self host (`britton-desktop`) excluded; `aspen1` has sock + wss fallback; `aspen3` and `britton-air` have wss.
        assert_eq!(merged.len(), 3);
        assert_eq!(merged[0].0, "aspen1");
        assert_eq!(merged[0].1.len(), 2);
        assert!(matches!(merged[0].1[0], RexEndpoint::Unix(_)));
        assert_eq!(
            merged[0].1[1].display_str(),
            "wss://aspen1.bison-tailor.ts.net:7443/"
        );
        assert_eq!(merged[1].0, "aspen3");
        assert_eq!(
            merged[1].1[0].display_str(),
            "wss://aspen3-1.bison-tailor.ts.net:7443/"
        );
        assert_eq!(merged[2].0, "britton-air");
        assert_eq!(
            merged[2].1[0].display_str(),
            "wss://brittonrs-macbook-air.bison-tailor.ts.net:7443/"
        );

        // On macOS britton-air.local, britton-air resolves as local.
        let (local_eps, local_lbl) = resolve_host_endpoints_from_sources(
            "britton-air",
            "britton-air.local",
            Path::new("/Users/brittonr/Library/Application Support/rex/server.sock"),
            None,
            None,
            &[],
        )
        .unwrap();
        assert_eq!(local_lbl, "local");
        assert_eq!(local_eps.len(), 1);

        // Headless host with no tunnel sockets resolves aspen3 directly to wss://.
        let (remote_eps, remote_lbl) = resolve_host_endpoints_from_sources(
            "aspen3",
            "britton-desktop",
            Path::new("/run/user/1555/rex/server.sock"),
            None,
            None,
            &[(
                "aspen3".to_owned(),
                vec!["https://aspen3-1.bison-tailor.ts.net:7443".to_owned()],
            )],
        )
        .unwrap();
        assert_eq!(remote_lbl, "aspen3");
        assert_eq!(
            remote_eps,
            vec![RexEndpoint::parse("https://aspen3-1.bison-tailor.ts.net:7443").unwrap()]
        );
    }

    #[tokio::test]
    async fn connect_control_any_falls_back_from_missing_socket_to_ws_endpoint() {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let srv = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let mut ws = tokio_tungstenite::accept_hdr_async(
                stream,
                |req: &tokio_tungstenite::tungstenite::handshake::server::Request,
                 mut resp: tokio_tungstenite::tungstenite::handshake::server::Response| {
                    let proto = req
                        .headers()
                        .get("Sec-WebSocket-Protocol")
                        .unwrap()
                        .clone();
                    resp.headers_mut().insert("Sec-WebSocket-Protocol", proto);
                    Ok(resp)
                },
            )
            .await
            .unwrap();
            let _hello = ws.next().await.unwrap().unwrap();
            ws.send(Message::text(
                serde_json::json!({
                    "type": "welcome",
                    "protocol": "rex.control.v1",
                    "limits": { "max_message_bytes": 1048576 },
                    "client": { "id": "client:test", "reconnect_token": "tok" },
                    "api_revision": 31,
                    "api_server_revision": 31
                })
                .to_string(),
            ))
            .await
            .unwrap();
            while let Some(Ok(_)) = ws.next().await {}
        });

        let tmp = tempfile::tempdir().unwrap();
        let dead_sock = tmp.path().join("missing.sock");
        let ws_ep = RexEndpoint::parse(&format!("ws://{addr}")).unwrap();
        let (client, chosen) = connect_control_any(
            &[RexEndpoint::Unix(dead_sock), ws_ep.clone()],
            ClientKind::Other,
            "rex-niri-test",
            Duration::from_secs(2),
        )
        .await
        .unwrap();
        assert_eq!(chosen, ws_ep);
        let _ = client.close().await;
        srv.await.unwrap();
    }
}
