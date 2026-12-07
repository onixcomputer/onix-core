//! Rex endpoint discovery, WebSocket transport (`unix://`, `ws://`, `wss://`), and data stream handshake.

use std::io;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::Once;
use std::task::{Context, Poll};
use std::time::{Duration, SystemTime};

use anyhow::{Context as _, Result, bail, ensure};
use futures_util::{SinkExt, StreamExt};
use percent_encoding::percent_decode_str;
use rexrs::api::API_REVISION;
use rexrs::transport::{AsyncTransport, Frame};
use rexrs::{AsyncRexClient, CONTROL_PATH, CONTROL_SUBPROTOCOL, ClientKind};
use tokio::io::{AsyncRead, AsyncWrite, AsyncWriteExt, ReadBuf};
use tokio::net::{TcpStream, UnixStream};
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::http::HeaderValue;
use tokio_tungstenite::tungstenite::protocol::frame::coding::CloseCode;
use tokio_tungstenite::tungstenite::{self, Message};
use tokio_tungstenite::{MaybeTlsStream, WebSocketStream};
use url::Url;

use crate::validate::{is_local_host_label, validate_host_label};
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
        let mut parsed =
            Url::parse(trimmed).with_context(|| format!("invalid endpoint URL: {trimmed}"))?;
        let mapped_scheme = match parsed.scheme() {
            "ws" | "http" | "tcp" => "ws",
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

/// Returns `$XDG_RUNTIME_DIR`, or falls back to `/run/user/<euid>`.
pub fn runtime_dir() -> PathBuf {
    if let Some(dir) = std::env::var_os("XDG_RUNTIME_DIR").filter(|v| !v.is_empty()) {
        return PathBuf::from(dir);
    }
    let uid = unsafe { libc::geteuid() };
    PathBuf::from(format!("/run/user/{uid}"))
}

/// Returns `$XDG_RUNTIME_DIR/rex/server.sock`.
pub fn local_socket_path() -> PathBuf {
    runtime_dir().join("rex").join("server.sock")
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
}
