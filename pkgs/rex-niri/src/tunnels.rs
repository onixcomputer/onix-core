//! Persistent SSH Unix-socket tunnel supervisor for `rex-niri tunnels`.

use std::collections::HashMap;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::{Duration, Instant};

use anyhow::{Context, Result, bail};
use serde::Deserialize;
use tokio::process::Command;
use tokio::sync::watch;

use crate::endpoint::{
    extract_direct_remote_endpoints, fetch_local_hosts_registry, fleet_dir, fleet_socket_path,
    local_hostname,
};
use crate::validate::{
    SshEndpoint, is_local_host_label, parse_ssh_endpoint, strip_local_mdns_suffix,
    validate_host_label, validate_remote_socket_path,
};

const REFRESH_INTERVAL: Duration = Duration::from_secs(15);
const MAX_BACKOFF: Duration = Duration::from_secs(120);

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TunnelSpec {
    pub label: String,
    pub local_sock: PathBuf,
    pub ssh: SshEndpoint,
}

#[derive(Debug, Deserialize)]
struct RemoteServerStatus {
    #[serde(default)]
    endpoint: Option<String>,
    #[serde(default)]
    listeners: Vec<RemoteListener>,
}

#[derive(Debug, Deserialize)]
struct RemoteListener {
    #[serde(default)]
    transport: String,
    #[serde(default)]
    endpoint: String,
    #[serde(default)]
    addresses: Vec<String>,
}

/// Ensures `$XDG_RUNTIME_DIR/rex-fleet` exists with strict mode `0700`.
pub fn ensure_fleet_dir(dir: &Path) -> Result<()> {
    std::fs::create_dir_all(dir)
        .with_context(|| format!("failed to create fleet dir {}", dir.display()))?;
    std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))
        .with_context(|| format!("failed to chmod 0700 {}", dir.display()))?;
    Ok(())
}

/// Safely removes a stale Unix socket file before binding or during shutdown.
pub fn remove_stale_socket(path: &Path) {
    if let Ok(meta) = std::fs::symlink_metadata(path)
        && !meta.is_dir()
    {
        let _ = std::fs::remove_file(path);
    }
}

/// Extracts validated `TunnelSpec` entries from a list of `(label, endpoints)` pairs.
pub fn extract_ssh_tunnels(
    entries: impl IntoIterator<Item = (String, Vec<String>)>,
    fleet_path: &Path,
) -> Vec<TunnelSpec> {
    let mut specs = Vec::new();
    for (label, endpoints) in entries {
        if is_local_host_label(&label, "") || validate_host_label(&label).is_err() {
            continue;
        }
        let Some(ssh) = endpoints.iter().find_map(|ep| parse_ssh_endpoint(ep).ok()) else {
            continue;
        };
        let local_sock = fleet_path.join(format!("{label}.sock"));
        specs.push(TunnelSpec {
            label,
            local_sock,
            ssh,
        });
    }
    specs.sort_by(|a, b| a.label.cmp(&b.label));
    specs
}

/// Discovers raw `(label, endpoints)` pairs from the local Rex control socket, falling back to `rex hosts list --json`.
async fn fetch_host_endpoints() -> Vec<(String, Vec<String>)> {
    fetch_local_hosts_registry(Duration::from_secs(3)).await
}

/// Discovers SSH hosts from the local Rex control socket, falling back to `rex hosts list --json`.
async fn discover_ssh_tunnels(fleet_path: &Path) -> Vec<TunnelSpec> {
    let hostname = local_hostname();
    let pairs = fetch_host_endpoints()
        .await
        .into_iter()
        .filter(|(label, _)| !is_local_host_label(label, &hostname))
        .collect::<Vec<_>>();
    extract_ssh_tunnels(pairs, fleet_path)
}

/// Pure resolver choosing an [`SshEndpoint`] for `host` from `hosts.list` entries.
///
/// Prefers an explicit `ssh://` endpoint; when a configured host only exposes direct
/// `https://`/`wss://` endpoints (such as Tailscale Serve `:7443`), falls back safely
/// to the validated host alias so `~/.ssh/config` can open TCP port forwards.
pub fn resolve_ssh_endpoint_from_hosts(
    host: &str,
    pairs: &[(String, Vec<String>)],
) -> Result<SshEndpoint> {
    validate_host_label(host)?;
    let host_norm = strip_local_mdns_suffix(host);

    for (label, endpoints) in pairs {
        if label == host
            && let Some(ssh) = endpoints.iter().find_map(|ep| parse_ssh_endpoint(ep).ok())
        {
            return Ok(ssh);
        }
    }
    for (label, endpoints) in pairs {
        if (label.eq_ignore_ascii_case(host)
            || strip_local_mdns_suffix(label).eq_ignore_ascii_case(host_norm))
            && let Some(ssh) = endpoints.iter().find_map(|ep| parse_ssh_endpoint(ep).ok())
        {
            return Ok(ssh);
        }
    }
    for (label, endpoints) in pairs {
        if (label.eq_ignore_ascii_case(host)
            || strip_local_mdns_suffix(label).eq_ignore_ascii_case(host_norm))
            && !extract_direct_remote_endpoints(endpoints).is_empty()
        {
            let alias = strip_local_mdns_suffix(label);
            validate_host_label(alias)?;
            return Ok(SshEndpoint {
                user: None,
                host: alias.to_owned(),
                port: None,
                remote_socket: None,
            });
        }
    }
    bail!("no ssh:// or remote endpoint configured in local Rex hosts.list for host {host:?}")
}

/// Resolves the `ssh://` endpoint (or `~/.ssh/config` host alias for tailnet hosts) for `host`
/// from the local Rex `hosts.list` registry.
pub async fn lookup_ssh_endpoint_for_host(host: &str) -> Result<SshEndpoint> {
    let pairs = fetch_host_endpoints().await;
    resolve_ssh_endpoint_from_hosts(host, &pairs)
}

/// Picks a free local loopback TCP port, preferring `preferred` when unbound.
pub fn pick_free_local_port(preferred: u16) -> Result<u16> {
    if preferred > 0
        && let Ok(listener) = std::net::TcpListener::bind(("127.0.0.1", preferred))
    {
        let port = listener.local_addr()?.port();
        drop(listener);
        return Ok(port);
    }
    let listener = std::net::TcpListener::bind(("127.0.0.1", 0))
        .context("failed to bind ephemeral loopback port")?;
    let port = listener.local_addr()?.port();
    drop(listener);
    Ok(port)
}

/// Normalizes a listener IP address (`0.0.0.0` -> `127.0.0.1`, `::` -> `::1`) for safe `ssh -L` forwarding.
pub fn normalize_forward_remote_target(addr: Option<&str>, remote_port: u16) -> String {
    let target_host = match addr
        .map(str::trim)
        .and_then(|s| s.parse::<std::net::IpAddr>().ok())
    {
        Some(std::net::IpAddr::V6(v6)) if v6.is_unspecified() || v6.is_loopback() => {
            "[::1]".to_owned()
        }
        Some(std::net::IpAddr::V6(v6)) => format!("[{v6}]"),
        Some(std::net::IpAddr::V4(v4)) if v4.is_unspecified() => "127.0.0.1".to_owned(),
        Some(std::net::IpAddr::V4(v4)) => v4.to_string(),
        None => "127.0.0.1".to_owned(),
    };
    format!("{target_host}:{remote_port}")
}

/// Builds hardened `ssh -N ... -L 127.0.0.1:<local_port>:<remote_target> <dest>` arguments.
pub fn build_ssh_port_forward_args(
    ssh: &SshEndpoint,
    local_port: u16,
    remote_port: u16,
    remote_addr: Option<&str>,
) -> Vec<String> {
    let mut args = vec![
        "-N".to_owned(),
        "-o".to_owned(),
        "BatchMode=yes".to_owned(),
        "-o".to_owned(),
        "StrictHostKeyChecking=yes".to_owned(),
        "-o".to_owned(),
        "ServerAliveInterval=15".to_owned(),
        "-o".to_owned(),
        "ServerAliveCountMax=3".to_owned(),
        "-o".to_owned(),
        "ControlMaster=no".to_owned(),
        "-o".to_owned(),
        "ControlPath=none".to_owned(),
        "-o".to_owned(),
        "ExitOnForwardFailure=yes".to_owned(),
    ];
    if let Some(port) = ssh.port {
        args.push("-p".to_owned());
        args.push(port.to_string());
    }
    let remote_target = normalize_forward_remote_target(remote_addr, remote_port);
    args.push("-L".to_owned());
    args.push(format!("127.0.0.1:{local_port}:{remote_target}"));
    args.push(ssh.destination());
    args
}

/// Parses the output of our fixed remote socket probe script.
pub fn parse_remote_socket_probe(stdout: &str) -> Option<String> {
    let (json_part, candidates_part) = stdout.split_once("SOCK_CANDIDATES").unwrap_or((stdout, ""));

    let json_trimmed = json_part.trim();
    if !json_trimmed.is_empty()
        && let Ok(status) = serde_json::from_str::<RemoteServerStatus>(json_trimmed)
    {
        for listener in &status.listeners {
            if listener.transport == "unix"
                && let Some(addr) = listener.addresses.first()
                && validate_remote_socket_path(addr).is_ok()
            {
                return Some(addr.clone());
            }
            if let Some(path) = listener.endpoint.strip_prefix("unix://")
                && validate_remote_socket_path(path).is_ok()
            {
                return Some(path.to_owned());
            }
        }
        if let Some(ep) = status.endpoint.as_deref()
            && let Some(path) = ep.strip_prefix("unix://")
            && validate_remote_socket_path(path).is_ok()
        {
            return Some(path.to_owned());
        }
    }

    for line in candidates_part.lines() {
        let trimmed = line.trim();
        if !trimmed.is_empty() && validate_remote_socket_path(trimmed).is_ok() {
            return Some(trimmed.to_owned());
        }
    }
    None
}

const REMOTE_PROBE_SCRIPT: &str = r#"sh -c 'if command -v rex >/dev/null 2>&1; then rex server status --autostart=false --json 2>/dev/null || true; fi; echo ""; echo SOCK_CANDIDATES; for p in "${XDG_RUNTIME_DIR:-}/rex/server.sock" "/run/user/$(id -u)/rex/server.sock" "$HOME/Library/Application Support/rex/server.sock"; do [ -S "$p" ] && echo "$p" && break; done'"#;

fn format_ssh_probe_error(destination: &str, stderr: &str) -> String {
    let detail = stderr
        .lines()
        .map(str::trim)
        .find(|line| !line.is_empty())
        .unwrap_or("unreachable or timed out");
    if detail.to_ascii_lowercase().contains("timed out")
        || detail.to_ascii_lowercase().contains("no route to host")
        || detail.to_ascii_lowercase().contains("connection refused")
    {
        format!("ssh probe failed for {destination}: host unreachable ({detail})")
    } else {
        format!("ssh probe failed for {destination}: {detail}")
    }
}

async fn resolve_remote_socket(ssh: &SshEndpoint) -> Result<String> {
    if let Some(explicit) = &ssh.remote_socket {
        validate_remote_socket_path(explicit)?;
        return Ok(explicit.clone());
    }

    let mut cmd = Command::new("ssh");
    cmd.args([
        "-o",
        "BatchMode=yes",
        "-o",
        "StrictHostKeyChecking=yes",
        "-o",
        "ConnectTimeout=5",
        "-o",
        "ControlMaster=no",
        "-o",
        "ControlPath=none",
    ]);
    if let Some(port) = ssh.port {
        cmd.args(["-p", &port.to_string()]);
    }
    cmd.arg(ssh.destination());
    cmd.arg(REMOTE_PROBE_SCRIPT);
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    let output = tokio::time::timeout(Duration::from_secs(8), cmd.output())
        .await
        .map_err(|_| anyhow::anyhow!("{}", format_ssh_probe_error(&ssh.destination(), "")))??;
    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        bail!("{}", format_ssh_probe_error(&ssh.destination(), &stderr));
    }

    let stdout = String::from_utf8_lossy(&output.stdout);
    parse_remote_socket_probe(&stdout).ok_or_else(|| {
        anyhow::anyhow!(
            "could not locate remote Rex Unix socket on {}",
            ssh.destination()
        )
    })
}

/// Builds the exact `ssh -N ... -L <local>:<remote> <dest>` command arguments.
pub fn build_ssh_tunnel_args(spec: &TunnelSpec, remote_sock: &str) -> Result<Vec<String>> {
    validate_remote_socket_path(remote_sock)?;
    let local_str = spec.local_sock.to_string_lossy();
    anyhow::ensure!(
        !local_str.contains(':'),
        "local socket path must not contain ':'"
    );
    let forward = format!("{local_str}:{remote_sock}");
    let mut args = vec![
        "-N".to_owned(),
        "-o".to_owned(),
        "BatchMode=yes".to_owned(),
        "-o".to_owned(),
        "StrictHostKeyChecking=yes".to_owned(),
        "-o".to_owned(),
        "ExitOnForwardFailure=yes".to_owned(),
        "-o".to_owned(),
        "ServerAliveInterval=15".to_owned(),
        "-o".to_owned(),
        "ServerAliveCountMax=3".to_owned(),
        "-o".to_owned(),
        "ControlMaster=no".to_owned(),
        "-o".to_owned(),
        "ControlPath=none".to_owned(),
        "-o".to_owned(),
        "StreamLocalBindUnlink=yes".to_owned(),
    ];
    if let Some(port) = spec.ssh.port {
        args.push("-p".to_owned());
        args.push(port.to_string());
    }
    args.push("-L".to_owned());
    args.push(forward);
    args.push(spec.ssh.destination());
    Ok(args)
}

async fn run_single_tunnel(spec: TunnelSpec, mut shutdown: watch::Receiver<bool>) {
    let mut backoff = Duration::from_secs(1);
    let mut last_error: Option<String> = None;

    loop {
        if *shutdown.borrow() {
            break;
        }

        let started = Instant::now();
        let outcome = async {
            let remote_sock = resolve_remote_socket(&spec.ssh).await?;
            remove_stale_socket(&spec.local_sock);
            let args = build_ssh_tunnel_args(&spec, &remote_sock)?;
            let mut child = Command::new("ssh")
                .args(&args)
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .kill_on_drop(true)
                .spawn()
                .context("failed to spawn ssh tunnel")?;

            if last_error.take().is_some() {
                eprintln!("rex-niri tunnels: tunnel for {} recovered", spec.label);
            }

            tokio::select! {
                status = child.wait() => {
                    let st = status?;
                    remove_stale_socket(&spec.local_sock);
                    bail!("ssh tunnel for {} exited with {st}", spec.label);
                }
                _ = shutdown.changed() => {
                    let _ = child.kill().await;
                    let _ = child.wait().await;
                    remove_stale_socket(&spec.local_sock);
                    Ok(())
                }
            }
        }
        .await;

        if outcome.is_ok() || *shutdown.borrow() {
            break;
        }

        if let Err(err) = outcome {
            let msg = format!("{err:#}");
            // Log once per outage transition so sleeping hosts (e.g. britton-air)
            // don't spam the journal when timeout phrasing alternates.
            if last_error.is_none() {
                eprintln!("rex-niri tunnels: {msg}");
                last_error = Some(msg);
            }
        }

        if started.elapsed() >= Duration::from_secs(30) {
            backoff = Duration::from_secs(1);
        } else {
            backoff = (backoff * 2).min(MAX_BACKOFF);
        }

        tokio::select! {
            _ = tokio::time::sleep(backoff) => {}
            _ = shutdown.changed() => break,
        }
    }

    remove_stale_socket(&spec.local_sock);
}

/// Runs the persistent SSH tunnel supervisor until `SIGTERM` or `SIGINT`.
pub async fn run_tunnels_supervisor() -> Result<()> {
    let fleet = fleet_dir();
    ensure_fleet_dir(&fleet)?;

    // Validate host socket dir path matches expected helper.
    let _ = fleet_socket_path("local-check");

    let mut tasks: HashMap<String, (TunnelSpec, watch::Sender<bool>, tokio::task::JoinHandle<()>)> =
        HashMap::new();

    let mut sigterm = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())?;
    let mut sigint = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::interrupt())?;
    let mut interval = tokio::time::interval(REFRESH_INTERVAL);
    interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);

    loop {
        tokio::select! {
            _ = interval.tick() => {
                let desired = discover_ssh_tunnels(&fleet).await;
                let mut desired_map: HashMap<String, TunnelSpec> =
                    desired.into_iter().map(|s| (s.label.clone(), s)).collect();

                // Stop removed or changed tunnels.
                let existing_keys: Vec<String> = tasks.keys().cloned().collect();
                for key in existing_keys {
                    let keep = desired_map
                        .get(&key)
                        .is_some_and(|spec| tasks.get(&key).is_some_and(|(cur, _, _)| cur == spec));
                    if !keep && let Some((_, stop_tx, handle)) = tasks.remove(&key) {
                        let _ = stop_tx.send(true);
                        let _ = handle.await;
                    }
                }

                // Start new tunnels.
                for (key, spec) in desired_map.drain() {
                    if let std::collections::hash_map::Entry::Vacant(entry) = tasks.entry(key) {
                        let (stop_tx, stop_rx) = watch::channel(false);
                        let spec_clone = spec.clone();
                        let handle = tokio::spawn(run_single_tunnel(spec_clone, stop_rx));
                        entry.insert((spec, stop_tx, handle));
                    }
                }
            }
            _ = sigterm.recv() => break,
            _ = sigint.recv() => break,
        }
    }

    for (_, (_, stop_tx, handle)) in tasks.drain() {
        let _ = stop_tx.send(true);
        let _ = handle.await;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extracts_only_valid_ssh_hosts() {
        let dir = PathBuf::from("/run/user/1000/rex-fleet");
        let specs = extract_ssh_tunnels(
            [
                (
                    "aspen1".to_owned(),
                    vec!["ssh://britton@aspen1.local".to_owned()],
                ),
                ("bad/label".to_owned(), vec!["ssh://foo".to_owned()]),
                ("tcpbox".to_owned(), vec!["tcp://10.0.0.5:7000".to_owned()]),
                (
                    "aspen2".to_owned(),
                    vec!["ssh://aspen2:2222/tmp/rex.sock".to_owned()],
                ),
            ],
            &dir,
        );
        assert_eq!(specs.len(), 2);
        assert_eq!(specs[0].label, "aspen1");
        assert_eq!(specs[0].local_sock, dir.join("aspen1.sock"));
        assert_eq!(specs[1].label, "aspen2");
        assert_eq!(specs[1].ssh.port, Some(2222));
        assert_eq!(specs[1].ssh.remote_socket.as_deref(), Some("/tmp/rex.sock"));
    }

    #[test]
    fn parses_remote_socket_probe_json_and_fallback() {
        let json_out = r#"{
  "endpoint": "unix:///run/user/1000/rex/server.sock",
  "listeners": [
    {
      "endpoint": "unix:///run/user/1000/rex/server.sock",
      "addresses": ["/run/user/1000/rex/server.sock"],
      "transport": "unix"
    }
  ]
}
SOCK_CANDIDATES
"#;
        assert_eq!(
            parse_remote_socket_probe(json_out).as_deref(),
            Some("/run/user/1000/rex/server.sock")
        );

        let fallback_out =
            "\nSOCK_CANDIDATES\n/Users/britton/Library/Application Support/rex/server.sock\n";
        assert_eq!(
            parse_remote_socket_probe(fallback_out).as_deref(),
            Some("/Users/britton/Library/Application Support/rex/server.sock")
        );
    }

    #[test]
    fn builds_hardened_ssh_tunnel_args() {
        let spec = TunnelSpec {
            label: "aspen1".to_owned(),
            local_sock: PathBuf::from("/run/user/1000/rex-fleet/aspen1.sock"),
            ssh: parse_ssh_endpoint("ssh://britton@aspen1.local:2222").unwrap(),
        };
        let args = build_ssh_tunnel_args(&spec, "/run/user/1000/rex/server.sock").unwrap();
        assert!(args.contains(&"BatchMode=yes".to_owned()));
        assert!(args.contains(&"StrictHostKeyChecking=yes".to_owned()));
        assert!(args.contains(&"ExitOnForwardFailure=yes".to_owned()));
        assert!(args.contains(&"ControlMaster=no".to_owned()));
        assert!(args.contains(&"ControlPath=none".to_owned()));
        assert!(args.contains(&"StreamLocalBindUnlink=yes".to_owned()));
        assert!(args.contains(
            &"/run/user/1000/rex-fleet/aspen1.sock:/run/user/1000/rex/server.sock".to_owned()
        ));
        assert_eq!(
            args.last().map(String::as_str),
            Some("britton@aspen1.local")
        );
    }

    #[test]
    fn remote_probe_script_is_shell_agnostic() {
        let inner = REMOTE_PROBE_SCRIPT
            .strip_prefix("sh -c '")
            .and_then(|s| s.strip_suffix('\''))
            .expect("REMOTE_PROBE_SCRIPT must be wrapped in sh -c '...' for fish/zsh/bash");
        assert!(
            !inner.contains('\''),
            "inner script must not contain single quotes"
        );
        assert!(
            !inner.contains('\\'),
            "inner script must not contain backslashes"
        );
    }

    #[test]
    fn builds_hardened_ssh_port_forward_args_and_picks_free_port() {
        let ssh = parse_ssh_endpoint("ssh://britton@aspen1.local:2222").unwrap();
        let args = build_ssh_port_forward_args(&ssh, 3000, 3000, Some("127.0.0.1"));
        assert!(args.contains(&"BatchMode=yes".to_owned()));
        assert!(args.contains(&"StrictHostKeyChecking=yes".to_owned()));
        assert!(args.contains(&"ServerAliveInterval=15".to_owned()));
        assert!(args.contains(&"ServerAliveCountMax=3".to_owned()));
        assert!(args.contains(&"ControlMaster=no".to_owned()));
        assert!(args.contains(&"ControlPath=none".to_owned()));
        assert!(args.contains(&"ExitOnForwardFailure=yes".to_owned()));
        assert!(args.contains(&"127.0.0.1:3000:127.0.0.1:3000".to_owned()));
        assert_eq!(
            args.last().map(String::as_str),
            Some("britton@aspen1.local")
        );

        let v6_args = build_ssh_port_forward_args(&ssh, 4000, 3000, Some("::1"));
        assert!(v6_args.contains(&"127.0.0.1:4000:[::1]:3000".to_owned()));

        let free = pick_free_local_port(0).unwrap();
        assert_ne!(free, 0);
    }

    #[test]
    fn formats_ssh_probe_errors_cleanly_without_empty_suffix() {
        let empty = format_ssh_probe_error("brittonr@britton-air", "   \n");
        assert!(empty.contains("host unreachable"), "{empty}");
        assert!(!empty.ends_with(": "), "{empty}");

        let timed_out = format_ssh_probe_error(
            "brittonr@britton-air",
            "ssh: connect to host 100.70.100.40 port 22: Connection timed out\n",
        );
        assert!(timed_out.contains("host unreachable"), "{timed_out}");
        assert!(timed_out.contains("Connection timed out"), "{timed_out}");

        let auth = format_ssh_probe_error("brittonr@aspen1", "Permission denied (publickey).");
        assert_eq!(
            auth,
            "ssh probe failed for brittonr@aspen1: Permission denied (publickey)."
        );
    }

    #[test]
    fn resolves_ssh_endpoint_with_tailnet_host_alias_fallback() {
        let pairs = vec![
            (
                "aspen1".to_owned(),
                vec!["https://aspen1.bison-tailor.ts.net:7443".to_owned()],
            ),
            (
                "britton-air".to_owned(),
                vec![
                    "ssh://brittonr@britton-air".to_owned(),
                    "https://brittonrs-macbook-air.bison-tailor.ts.net:7443".to_owned(),
                ],
            ),
        ];

        // Prefers explicit ssh:// when present.
        let air = resolve_ssh_endpoint_from_hosts("britton-air", &pairs).unwrap();
        assert_eq!(air.destination(), "brittonr@britton-air");

        // Falls back to validated alias for https://-only tailnet hosts.
        let aspen1 = resolve_ssh_endpoint_from_hosts("aspen1", &pairs).unwrap();
        assert_eq!(aspen1.destination(), "aspen1");
        assert_eq!(aspen1.port, None);

        // Rejects unknown hosts.
        assert!(resolve_ssh_endpoint_from_hosts("unknown-box", &pairs).is_err());
    }
}
