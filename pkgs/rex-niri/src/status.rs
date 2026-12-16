//! Bounded concurrent Rex fleet status probing and Niri window correlation.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::io::Write as _;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use rexrs::ClientKind;
use rexrs::api::{BlockMethod, hosts, server, session, terminal};
use serde::{Deserialize, Serialize};
use tokio::task::JoinSet;

use crate::endpoint::{
    RexEndpoint, connect_control, connect_control_any, daemon_status_cache_path,
    extract_direct_remote_endpoints, fetch_cli_hosts_registry, fleet_dir, list_fleet_sockets,
    local_hostname, local_socket_path,
};
use crate::niri::NiriWindow;
use crate::port_mesh::{
    DEFAULT_PORT_MESH_PORT, PORT_MESH_ENV, configured_port_mesh_port, format_mesh_url,
    parse_port_mesh_port,
};
use crate::validate::{
    app_id, block_app_id, highest_program_state, is_local_host_label, normalize_program_state,
    sanitize_ui_text, status_glyph, strip_local_mdns_suffix, validate_host_label,
};
use crate::wm::{WmWindow, find_wm_window_by_app_ids, list_wm_windows};

pub const DEFAULT_STATUS_TIMEOUT_MS: u64 = 900;
/// A selected host can need multiple SSH or tailnet round trips. Don't use
/// the short background refresh budget to decide whether a session exists.
pub const SESSION_LOOKUP_TIMEOUT: Duration = Duration::from_secs(5);
const DAEMON_CACHE_MAX_AGE_MS: u64 = 45_000;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct FleetStatus {
    pub hosts: Vec<HostStatus>,
    pub total_hosts: usize,
    pub reachable_hosts: usize,
    pub total_sessions: usize,
    pub open_windows: usize,
    pub attention_count: usize,
    pub blocked: Vec<BlockedAlert>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct HostStatus {
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub host_id: Option<String>,
    pub local: bool,
    pub reachable: bool,
    pub sessions: Vec<SessionStatus>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct BlockStatus {
    pub id: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub title: String,
    pub status: String,
    #[serde(default)]
    pub open_in_niri: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub niri_window_id: Option<u64>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PortInfo {
    pub port: u16,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub addr: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub process: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mesh_url: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct SessionStatus {
    pub id: String,
    pub label: String,
    pub status: String,
    pub open_in_niri: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub niri_window_id: Option<u64>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub blocks: Vec<BlockStatus>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub attention_message: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub ports: Vec<PortInfo>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct BlockedAlert {
    pub host: String,
    pub session: String,
    pub status: String,
    pub message: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HostProbeResult {
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub host_id: Option<String>,
    pub local: bool,
    pub reachable: bool,
    pub sessions: Vec<SessionStatus>,
    #[serde(default)]
    pub configured_remote_hosts: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct DaemonStatusCache {
    updated_at_ms: u64,
    hosts: Vec<HostProbeResult>,
    #[serde(default)]
    mesh_port_configured: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    mesh_port: Option<u16>,
}

pub fn now_epoch_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// Atomically writes the daemon's cached fleet snapshot (`0600`) for instant `rex-niri status` reads.
pub fn write_daemon_status_cache(path: &Path, hosts: Vec<HostProbeResult>) -> anyhow::Result<()> {
    write_daemon_status_cache_with_mesh_port(path, hosts, configured_port_mesh_port())
}

/// Atomically writes the daemon's cached fleet snapshot (`0600`) together with its active Port Mesh port.
pub fn write_daemon_status_cache_with_mesh_port(
    path: &Path,
    hosts: Vec<HostProbeResult>,
    mesh_port: Option<u16>,
) -> anyhow::Result<()> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let payload = DaemonStatusCache {
        updated_at_ms: now_epoch_ms(),
        hosts,
        mesh_port_configured: true,
        mesh_port,
    };
    let bytes = serde_json::to_vec(&payload)?;
    let tmp = path.with_extension(format!("json.tmp.{}", std::process::id()));
    let mut file = std::fs::OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(true)
        .mode(0o600)
        .open(&tmp)?;
    file.write_all(&bytes)?;
    file.sync_all()?;
    std::fs::rename(&tmp, path)?;
    Ok(())
}

fn read_fresh_daemon_cache_full(path: &Path, max_age_ms: u64) -> Option<DaemonStatusCache> {
    let raw = std::fs::read(path).ok()?;
    let parsed: DaemonStatusCache = serde_json::from_slice(&raw).ok()?;
    let now = now_epoch_ms();
    if now.saturating_sub(parsed.updated_at_ms) > max_age_ms {
        return None;
    }
    Some(parsed)
}

#[cfg(test)]
fn read_fresh_daemon_cache(path: &Path, max_age_ms: u64) -> Option<Vec<HostProbeResult>> {
    read_fresh_daemon_cache_full(path, max_age_ms).map(|c| c.hosts)
}

/// Collects fleet status concurrently within the default 900ms wall-clock budget.
pub async fn collect_fleet_status() -> FleetStatus {
    collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, false).await
}

/// Collects fleet status concurrently within `overall_timeout_ms` wall-clock budget.
pub async fn collect_fleet_status_with_timeout(overall_timeout_ms: u64) -> FleetStatus {
    collect_fleet_status_with_options(overall_timeout_ms, false).await
}

/// Resolves effective Port Mesh port for `rex-niri status`:
/// explicit `REX_NIRI_PORT_MESH_PORT` env wins; otherwise uses daemon-cached port if known;
/// otherwise falls back to [`DEFAULT_PORT_MESH_PORT`].
pub fn resolve_effective_status_mesh_port(
    env_raw: Option<&str>,
    cached_mesh_port: Option<Option<u16>>,
) -> Option<u16> {
    if let Some(raw) = env_raw.map(str::trim).filter(|s| !s.is_empty()) {
        return parse_port_mesh_port(Some(raw));
    }
    match cached_mesh_port {
        Some(port) => port,
        None => Some(DEFAULT_PORT_MESH_PORT),
    }
}

/// Collects fleet status, using the fresh daemon cache unless `force_live` is set,
/// while always querying Niri live for up-to-date window correlation.
pub async fn collect_fleet_status_with_options(
    overall_timeout_ms: u64,
    force_live: bool,
) -> FleetStatus {
    let overall_ms = overall_timeout_ms.max(100);
    let overall = Duration::from_millis(overall_ms);
    let per_host = Duration::from_millis((overall_ms * 4 / 5).clamp(80, overall_ms.min(5000)));
    let niri_budget = Duration::from_millis((overall_ms * 3 / 4).clamp(80, 650));

    let hostname = local_hostname();
    let env_mesh_raw = std::env::var(PORT_MESH_ENV).ok();

    if !force_live
        && let Some(cached) =
            read_fresh_daemon_cache_full(&daemon_status_cache_path(), DAEMON_CACHE_MAX_AGE_MS)
    {
        let windows = list_wm_windows(niri_budget).await;
        let cached_port = cached.mesh_port_configured.then_some(cached.mesh_port);
        let effective_port =
            resolve_effective_status_mesh_port(env_mesh_raw.as_deref(), cached_port);
        return assemble_fleet_status_with_mesh_port(
            cached.hosts,
            &windows,
            &hostname,
            effective_port,
        );
    }

    let local_ep = if local_socket_path().exists() {
        RexEndpoint::Unix(local_socket_path())
    } else if let Ok(env_ep) = std::env::var(rexrs::endpoint::SERVER_ENV)
        && !env_ep.trim().is_empty()
        && let Ok(parsed) = RexEndpoint::parse(&env_ep)
    {
        parsed
    } else {
        RexEndpoint::Unix(local_socket_path())
    };
    let fleet_socks = list_fleet_sockets(&fleet_dir());

    let niri_fut = list_wm_windows(niri_budget);
    let hosts_fut =
        probe_all_hosts_with_endpoints(local_ep, fleet_socks, &hostname, overall, per_host, true);

    let (windows, probed) = tokio::join!(niri_fut, hosts_fut);
    let effective_port = resolve_effective_status_mesh_port(env_mesh_raw.as_deref(), None);
    assemble_fleet_status_with_mesh_port(probed, &windows, &hostname, effective_port)
}

async fn probe_all_hosts_with_endpoints(
    local_ep: RexEndpoint,
    fleet_socks: Vec<(String, PathBuf)>,
    local_host: &str,
    overall_budget: Duration,
    per_host_budget: Duration,
    allow_cli_fallback: bool,
) -> Vec<HostProbeResult> {
    let mut set = JoinSet::new();
    let (hosts_tx, mut hosts_rx) = tokio::sync::oneshot::channel::<Vec<(String, Vec<String>)>>();

    set.spawn(probe_single_host(
        "local".to_owned(),
        true,
        vec![local_ep],
        per_host_budget,
        Some(hosts_tx),
    ));

    let mut queued_hosts: HashSet<String> = HashSet::new();
    for (name, sock) in fleet_socks {
        queued_hosts.insert(strip_local_mdns_suffix(&name).to_ascii_lowercase());
        set.spawn(probe_single_host(
            name,
            false,
            vec![RexEndpoint::Unix(sock)],
            per_host_budget,
            None,
        ));
    }

    let mut results_by_name: BTreeMap<String, HostProbeResult> = BTreeMap::new();
    let mut direct_fallbacks: HashMap<String, (String, Vec<RexEndpoint>)> = HashMap::new();
    let mut probed_direct: HashSet<String> = HashSet::new();
    let deadline = tokio::time::Instant::now() + overall_budget;
    let mut hosts_rx_open = true;

    let spawn_discovered_remotes =
        |entries: Vec<(String, Vec<String>)>,
         set: &mut JoinSet<HostProbeResult>,
         queued_hosts: &mut HashSet<String>,
         direct_fallbacks: &mut HashMap<String, (String, Vec<RexEndpoint>)>,
         probed_direct: &mut HashSet<String>,
         results_by_name: &BTreeMap<String, HostProbeResult>| {
            let now = tokio::time::Instant::now();
            let rem = deadline.saturating_duration_since(now);
            if rem.is_zero() {
                return;
            }
            let budget = per_host_budget.min(rem);
            for (label, raw_eps) in entries {
                if is_local_host_label(&label, local_host) || validate_host_label(&label).is_err() {
                    continue;
                }
                let direct = extract_direct_remote_endpoints(&raw_eps);
                if direct.is_empty() {
                    continue;
                }
                let key = strip_local_mdns_suffix(&label).to_ascii_lowercase();
                if !queued_hosts.contains(&key) {
                    queued_hosts.insert(key.clone());
                    probed_direct.insert(key);
                    set.spawn(probe_single_host(label, false, direct, budget, None));
                } else {
                    // Already queued via Unix tunnel socket; if that socket already failed as
                    // unreachable, immediately spawn a direct fallback probe now.
                    let already_failed = results_by_name.values().any(|r| {
                        !r.local
                            && !r.reachable
                            && strip_local_mdns_suffix(&r.name).eq_ignore_ascii_case(&key)
                    });
                    if already_failed && probed_direct.insert(key.clone()) {
                        set.spawn(probe_single_host(label, false, direct, budget, None));
                    } else {
                        direct_fallbacks.insert(key, (label, direct));
                    }
                }
            }
        };

    let collect = async {
        loop {
            if set.is_empty() && !hosts_rx_open {
                break;
            }
            tokio::select! {
                biased;
                res = &mut hosts_rx, if hosts_rx_open => {
                    hosts_rx_open = false;
                    let entries = match res {
                        Ok(list) if !list.is_empty() => list,
                        _ if allow_cli_fallback => {
                            let rem = deadline.saturating_duration_since(tokio::time::Instant::now());
                            let cli_budget = rem.min(Duration::from_millis(350));
                            if cli_budget >= Duration::from_millis(50) {
                                fetch_cli_hosts_registry(cli_budget).await
                            } else {
                                Vec::new()
                            }
                        }
                        _ => Vec::new(),
                    };
                    spawn_discovered_remotes(
                        entries,
                        &mut set,
                        &mut queued_hosts,
                        &mut direct_fallbacks,
                        &mut probed_direct,
                        &results_by_name,
                    );
                }
                joined = set.join_next(), if !set.is_empty() => {
                    if let Some(Ok(res)) = joined {
                        let norm_key = strip_local_mdns_suffix(&res.name).to_ascii_lowercase();
                        if !res.local
                            && !res.reachable
                            && let Some((fallback_label, direct_eps)) = direct_fallbacks.remove(&norm_key)
                            && probed_direct.insert(norm_key.clone())
                        {
                            let rem = deadline.saturating_duration_since(tokio::time::Instant::now());
                            if !rem.is_zero() {
                                set.spawn(probe_single_host(
                                    fallback_label,
                                    false,
                                    direct_eps,
                                    per_host_budget.min(rem),
                                    None,
                                ));
                            }
                        }
                        let existing_reachable = results_by_name
                            .get(&res.name)
                            .is_some_and(|cur| cur.reachable);
                        if res.reachable || !existing_reachable {
                            results_by_name.insert(res.name.clone(), res);
                        }
                    }
                }
            }
        }
    };
    let _ = tokio::time::timeout_at(deadline, collect).await;
    results_by_name.into_values().collect()
}

type DiscoveredHostList = Vec<(String, Vec<String>)>;

async fn probe_single_host(
    name: String,
    local: bool,
    endpoints: Vec<RexEndpoint>,
    per_host_budget: Duration,
    hosts_tx: Option<tokio::sync::oneshot::Sender<DiscoveredHostList>>,
) -> HostProbeResult {
    let empty = HostProbeResult {
        name: name.clone(),
        host_id: None,
        local,
        reachable: false,
        sessions: Vec::new(),
        configured_remote_hosts: Vec::new(),
    };

    if endpoints.is_empty() {
        return empty;
    }

    let deadline = tokio::time::Instant::now() + per_host_budget;
    let has_remote_ws = endpoints
        .iter()
        .any(|ep| matches!(ep, RexEndpoint::WebSocket(_)));
    let connect_budget = if has_remote_ws {
        (per_host_budget * 2 / 3).max(Duration::from_millis(200))
    } else {
        (per_host_budget / 2).max(Duration::from_millis(120))
    };

    let init_res = tokio::time::timeout(connect_budget, async {
        let (mut client, _) = connect_control_any(
            &endpoints,
            ClientKind::Other,
            "rex-niri-status",
            connect_budget,
        )
        .await?;

        let attached = client.call(session::AttachAll::new("session")).await?;
        let host_id = client
            .call(server::Status::new())
            .await
            .ok()
            .and_then(|st| st.host_id)
            .map(|s| s.trim().to_owned())
            .filter(|s| !s.is_empty());
        let (configured_remote_hosts, raw_host_entries) = if local {
            match client.call(hosts::List::new()).await {
                Ok(resp) => {
                    let labels: Vec<String> = resp.hosts.iter().map(|h| h.label.clone()).collect();
                    let pairs: Vec<(String, Vec<String>)> = resp
                        .hosts
                        .into_iter()
                        .map(|h| (h.label, h.endpoints))
                        .collect();
                    (labels, pairs)
                }
                Err(_) => (Vec::new(), Vec::new()),
            }
        } else {
            (Vec::new(), Vec::new())
        };
        if let Some(tx) = hosts_tx {
            let _ = tx.send(raw_host_entries);
        }
        Ok::<_, anyhow::Error>((client, attached.sessions, configured_remote_hosts, host_id))
    })
    .await;

    let Ok(Ok((mut client, raw_sessions, configured_remote_hosts, host_id))) = init_res else {
        return empty;
    };

    // Preserve the fetched session list even if per-session status probes hit the per-host deadline.
    let mut sessions: Vec<SessionStatus> = raw_sessions
        .into_iter()
        .map(|sess| {
            let label = if sess.label.trim().is_empty() {
                sess.session_id.clone()
            } else {
                sess.label
            };
            SessionStatus {
                id: sess.session_id,
                label,
                status: "idle".to_owned(),
                open_in_niri: false,
                niri_window_id: None,
                blocks: Vec::new(),
                attention_message: None,
                ports: Vec::new(),
            }
        })
        .collect();

    let _ = tokio::time::timeout_at(deadline, async {
        for sess in &mut sessions {
            let probe = probe_session_status(&mut client, &sess.id).await;
            sess.status = probe.status;
            sess.attention_message = probe.attention_message;
            sess.blocks = probe.blocks;
            sess.ports = probe.ports;
        }
    })
    .await;

    let _ = tokio::time::timeout(Duration::from_millis(80), client.close()).await;
    HostProbeResult {
        name,
        host_id,
        local,
        reachable: true,
        sessions,
        configured_remote_hosts,
    }
}

/// Result of probing a single Rex session across its blocks.
#[derive(Debug, Clone, Default)]
pub struct SessionProbe {
    pub status: String,
    pub attention_message: Option<String>,
    pub blocks: Vec<BlockStatus>,
    pub ports: Vec<PortInfo>,
    pub block_ports: Vec<(String, Vec<PortInfo>)>,
}

fn should_replace_port(existing: &PortInfo, candidate: &PortInfo) -> bool {
    let candidate_prefers_ipv4 = existing.addr.contains(':') && !candidate.addr.contains(':');
    let candidate_adds_process = existing.process.is_empty() && !candidate.process.is_empty();
    candidate_prefers_ipv4 || candidate_adds_process
}

/// Extracts deduplicated, sorted [`PortInfo`] entries from a `com.superlogical.terminal.ports` reply or `ports_changed` event.
pub fn extract_ports_from_response(resp: &terminal::PortsResponse) -> Vec<PortInfo> {
    let mut proc_names: HashMap<i64, String> = HashMap::new();
    for proc_info in &resp.processes {
        let label = if proc_info.name.trim().is_empty() {
            proc_info
                .argv0
                .as_deref()
                .or(proc_info.script.as_deref())
                .unwrap_or("")
        } else {
            proc_info.name.as_str()
        };
        let clean = sanitize_ui_text(label, 32);
        if !clean.is_empty() {
            proc_names.insert(proc_info.pid, clean);
        }
    }

    let items = resp.ports.iter().filter_map(|entry| {
        if !entry.protocol.eq_ignore_ascii_case("tcp") {
            return None;
        }
        let port = u16::try_from(entry.port).ok().filter(|&p| p > 0)?;
        Some(PortInfo {
            port,
            addr: sanitize_ui_text(&entry.address, 64),
            process: entry
                .pid
                .and_then(|pid| proc_names.get(&pid).cloned())
                .unwrap_or_default(),
            mesh_url: None,
        })
    });
    merge_ports(items)
}

/// Merges multiple per-block [`PortInfo`] lists into a sorted, port-deduplicated vector.
pub fn merge_ports(items: impl IntoIterator<Item = PortInfo>) -> Vec<PortInfo> {
    let mut by_port: BTreeMap<u16, PortInfo> = BTreeMap::new();
    for item in items {
        if item.port == 0 {
            continue;
        }
        match by_port.get(&item.port) {
            Some(existing) if !should_replace_port(existing, &item) => {}
            _ => {
                by_port.insert(item.port, item);
            }
        }
    }
    by_port.into_values().collect()
}

pub async fn probe_session_status(
    client: &mut rexrs::AsyncRexClient<crate::endpoint::WsTransport>,
    session_id: &str,
) -> SessionProbe {
    let Ok(view) = client.call(session::View::new(session_id)).await else {
        return SessionProbe {
            status: "idle".to_owned(),
            ..Default::default()
        };
    };
    let block_ids = collect_view_block_ids(&view);
    if block_ids.is_empty() {
        return SessionProbe {
            status: "idle".to_owned(),
            ..Default::default()
        };
    }

    let mut states = Vec::new();
    let mut best_msg: Option<(u8, String)> = None;
    let mut blocks = Vec::with_capacity(block_ids.len());
    let mut block_ports = Vec::with_capacity(block_ids.len());
    let mut all_ports = Vec::new();
    for block_id in block_ids {
        let mut block_states = Vec::new();
        if let Ok(status_resp) = client
            .call(terminal::ProgramStatus::new().on(session_id, &block_id))
            .await
        {
            for rec in status_resp.records {
                let norm = normalize_program_state(&rec.state);
                states.push(norm);
                block_states.push(norm);
                let prio = match norm {
                    "blocked" => 2,
                    "error" => 1,
                    _ => 0,
                };
                if prio > 0 {
                    let raw_msg = rec
                        .msg
                        .as_deref()
                        .or(rec.title.as_deref())
                        .or(rec.effective_app.as_deref())
                        .or(rec.app.as_deref())
                        .unwrap_or(norm);
                    let clean = sanitize_ui_text(raw_msg, 120);
                    if best_msg.as_ref().is_none_or(|(p, _)| prio > *p) {
                        best_msg = Some((prio, clean));
                    }
                }
            }
        }
        let title = client
            .call(terminal::Title::new().on(session_id, &block_id))
            .await
            .map(|t| sanitize_ui_text(&t.title, 80))
            .unwrap_or_default();
        let ports_for_block = match client
            .call(terminal::Ports::new().on(session_id, &block_id))
            .await
        {
            Ok(resp) => extract_ports_from_response(&resp),
            Err(_) => Vec::new(),
        };
        all_ports.extend(ports_for_block.iter().cloned());
        block_ports.push((block_id.clone(), ports_for_block));
        blocks.push(BlockStatus {
            id: block_id,
            title,
            status: highest_program_state(block_states).to_owned(),
            open_in_niri: false,
            niri_window_id: None,
        });
    }

    let summary = highest_program_state(states).to_owned();
    SessionProbe {
        status: summary,
        attention_message: best_msg.map(|(_, m)| m),
        blocks,
        ports: merge_ports(all_ports),
        block_ports,
    }
}

/// Extracts candidate block IDs from a `session.view`, placing the active window's focused block first.
pub fn collect_view_block_ids(view: &session::ViewResponse) -> Vec<String> {
    let mut ordered = Vec::new();
    let mut seen = HashSet::new();

    if let Some(active_id) = view.active_window_id.as_deref()
        && let Some(win) = view
            .windows
            .iter()
            .find(|w| w.window_id.as_deref() == Some(active_id))
        && let Some(focused) = win.focused_block_id.as_deref()
        && seen.insert(focused.to_owned())
    {
        ordered.push(focused.to_owned());
    }

    for win in &view.windows {
        if let Some(focused) = win.focused_block_id.as_deref()
            && seen.insert(focused.to_owned())
        {
            ordered.push(focused.to_owned());
        }
        for layer in &win.layers {
            for blk in &layer.blocks {
                if let Some(id) = blk.block_id.as_deref()
                    && seen.insert(id.to_owned())
                {
                    ordered.push(id.to_owned());
                }
            }
            if let Some(node) = &layer.layout {
                collect_layout_blocks(node, &mut ordered, &mut seen);
            }
        }
    }
    ordered
}

fn collect_layout_blocks(
    node: &session::ViewLayoutNode,
    ordered: &mut Vec<String>,
    seen: &mut HashSet<String>,
) {
    if let Some(id) = node.block_id.as_deref()
        && seen.insert(id.to_owned())
    {
        ordered.push(id.to_owned());
    }
    if let Some(split) = &node.split {
        if let Some(before) = &split.before {
            collect_layout_blocks(before, ordered, seen);
        }
        if let Some(after) = &split.after {
            collect_layout_blocks(after, ordered, seen);
        }
    }
}

/// Resolves a matching session (ID + label) quickly on an endpoint.
pub async fn quick_resolve_session(
    endpoint: &RexEndpoint,
    session_arg: &str,
) -> Option<session::Session> {
    let fut = async {
        let mut client = connect_control(
            endpoint,
            ClientKind::Other,
            "rex-niri-resolve",
            SESSION_LOOKUP_TIMEOUT,
        )
        .await
        .ok()?;
        let list = client.call(session::List::new()).await.ok()?;
        let _ = client.close().await;
        find_matching_session(&list.sessions, session_arg)
    };
    tokio::time::timeout(SESSION_LOOKUP_TIMEOUT, fut)
        .await
        .ok()
        .flatten()
}

/// Resolves a session label quickly on an endpoint if `session_arg` matches a session ID or label.
pub async fn quick_resolve_session_label(
    endpoint: &RexEndpoint,
    session_arg: &str,
) -> Option<String> {
    quick_resolve_session(endpoint, session_arg).await.map(|s| {
        if s.label.trim().is_empty() {
            s.session_id
        } else {
            s.label
        }
    })
}

/// Finds a session matching `query` by exact ID, exact label, or unique case-insensitive label.
pub fn find_matching_session(
    sessions: &[session::Session],
    query: &str,
) -> Option<session::Session> {
    if let Some(exact_id) = sessions.iter().find(|s| s.session_id == query) {
        return Some(exact_id.clone());
    }
    if let Some(exact_label) = sessions.iter().find(|s| s.label == query) {
        return Some(exact_label.clone());
    }
    let matches: Vec<&session::Session> = sessions
        .iter()
        .filter(|s| s.label.eq_ignore_ascii_case(query))
        .collect();
    if matches.len() == 1 {
        return Some(matches[0].clone());
    }
    None
}

pub fn assemble_fleet_status(
    probed: Vec<HostProbeResult>,
    windows: &[NiriWindow],
    local_hostname: &str,
) -> FleetStatus {
    let wm_windows: Vec<WmWindow> = windows.iter().cloned().map(WmWindow::from).collect();
    assemble_fleet_status_with_windows(probed, &wm_windows, local_hostname)
}

pub fn assemble_fleet_status_with_windows(
    probed: Vec<HostProbeResult>,
    windows: &[WmWindow],
    local_hostname: &str,
) -> FleetStatus {
    assemble_fleet_status_with_mesh_port(
        probed,
        windows,
        local_hostname,
        configured_port_mesh_port(),
    )
}

pub fn assemble_fleet_status_with_mesh_port(
    probed: Vec<HostProbeResult>,
    windows: &[WmWindow],
    local_hostname: &str,
    mesh_port: Option<u16>,
) -> FleetStatus {
    let mut by_name: BTreeMap<String, HostProbeResult> = BTreeMap::new();
    let mut configured = Vec::new();
    for item in probed {
        configured.extend(item.configured_remote_hosts.clone());
        by_name.insert(item.name.clone(), item);
    }
    for remote in configured {
        let already_present = by_name.keys().any(|k| {
            k.eq_ignore_ascii_case(&remote)
                || strip_local_mdns_suffix(k).eq_ignore_ascii_case(strip_local_mdns_suffix(&remote))
        });
        if !remote.is_empty() && !is_local_host_label(&remote, local_hostname) && !already_present {
            by_name.insert(
                remote.clone(),
                HostProbeResult {
                    name: remote,
                    host_id: None,
                    local: false,
                    reachable: false,
                    sessions: Vec::new(),
                    configured_remote_hosts: Vec::new(),
                },
            );
        }
    }

    let mut hosts = Vec::with_capacity(by_name.len());
    if let Some(local_entry) = by_name.remove("local") {
        hosts.push(local_entry);
    }
    hosts.extend(by_name.into_values());

    let mut out_hosts = Vec::with_capacity(hosts.len());
    let mut reachable_hosts = 0usize;
    let mut total_sessions = 0usize;
    let mut matched_window_ids = HashSet::new();
    let mut blocked = Vec::new();

    for mut host in hosts {
        if host.reachable {
            reachable_hosts += 1;
        }
        for sess in &mut host.sessions {
            total_sessions += 1;
            sess.open_in_niri = false;
            sess.niri_window_id = None;

            let mut candidates = vec![
                app_id(&host.name, &sess.label),
                app_id(&host.name, &sess.id),
            ];
            if host.local && !local_hostname.is_empty() {
                candidates.push(app_id(local_hostname, &sess.label));
                candidates.push(app_id(local_hostname, &sess.id));
            }
            if let Some(win) = find_wm_window_by_app_ids(windows, &candidates) {
                sess.open_in_niri = true;
                sess.niri_window_id = Some(win.id);
                matched_window_ids.insert(win.id);
            }

            match mesh_port {
                Some(mp) => {
                    for p in &mut sess.ports {
                        p.mesh_url = Some(format_mesh_url(&host.name, p.port, mp));
                    }
                }
                None => {
                    for p in &mut sess.ports {
                        p.mesh_url = None;
                    }
                }
            }

            for blk in &mut sess.blocks {
                blk.open_in_niri = false;
                blk.niri_window_id = None;
                let mut blk_candidates = vec![
                    block_app_id(&host.name, &sess.label, &blk.id),
                    block_app_id(&host.name, &sess.id, &blk.id),
                ];
                if host.local && !local_hostname.is_empty() {
                    blk_candidates.push(block_app_id(local_hostname, &sess.label, &blk.id));
                    blk_candidates.push(block_app_id(local_hostname, &sess.id, &blk.id));
                }
                if let Some(win) = find_wm_window_by_app_ids(windows, &blk_candidates) {
                    blk.open_in_niri = true;
                    blk.niri_window_id = Some(win.id);
                    sess.open_in_niri = true;
                    if sess.niri_window_id.is_none() {
                        sess.niri_window_id = Some(win.id);
                    }
                    matched_window_ids.insert(win.id);
                }
            }

            if matches!(sess.status.as_str(), "blocked" | "error") {
                blocked.push(BlockedAlert {
                    host: host.name.clone(),
                    session: sess.label.clone(),
                    status: sess.status.clone(),
                    message: sess
                        .attention_message
                        .clone()
                        .unwrap_or_else(|| sess.status.clone()),
                });
            }
        }
        out_hosts.push(HostStatus {
            name: host.name,
            host_id: host.host_id,
            local: host.local,
            reachable: host.reachable,
            sessions: host.sessions,
        });
    }

    let total_hosts = out_hosts.len();
    let open_windows = matched_window_ids.len();
    let attention_count = blocked.len();

    FleetStatus {
        hosts: out_hosts,
        total_hosts,
        reachable_hosts,
        total_sessions,
        open_windows,
        attention_count,
        blocked,
    }
}

/// Formats [`FleetStatus`] as a compact human-readable table.
pub fn format_human_status(status: &FleetStatus) -> String {
    let mut out = format!(
        "rex-fleet: {}/{} hosts reachable, {} sessions ({} open in Niri, {} need attention)\n",
        status.reachable_hosts,
        status.total_hosts,
        status.total_sessions,
        status.open_windows,
        status.attention_count
    );
    for host in &status.hosts {
        let state = if host.reachable { "up" } else { "offline" };
        out.push_str(&format!("\n[{}] ({state})\n", host.name));
        if host.sessions.is_empty() {
            out.push_str("  (no sessions)\n");
            continue;
        }
        for sess in &host.sessions {
            let glyph = status_glyph(&sess.status);
            let niri_tag = match sess.niri_window_id {
                Some(id) => format!(" [niri:{id}]"),
                None => String::new(),
            };
            out.push_str(&format!(
                "  {glyph} {} [{}]{niri_tag}\n",
                sess.label, sess.status
            ));
        }
    }
    out
}

/// Helper for Result-returning session lookup error formatting.
pub fn session_not_found_err(query: &str, sessions: &[session::Session]) -> anyhow::Error {
    let avail: Vec<String> = sessions
        .iter()
        .map(|s| {
            if s.label.is_empty() {
                s.session_id.clone()
            } else {
                format!("{} ({})", s.label, s.session_id)
            }
        })
        .collect();
    if avail.is_empty() {
        anyhow::anyhow!("no sessions found matching {query:?} (server has 0 sessions)")
    } else {
        anyhow::anyhow!(
            "no session matching {query:?}; available: {}",
            avail.join(", ")
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn assembles_status_json_contract_and_matches_niri_windows() {
        let probed = vec![
            HostProbeResult {
                name: "local".to_owned(),
                host_id: Some("host:local-uuid".to_owned()),
                local: true,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "session:1".to_owned(),
                    label: "redox".to_owned(),
                    status: "working".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: vec![
                        BlockStatus {
                            id: "block:01a25207-1791-73d5-80d6-aab57ac6064f".to_owned(),
                            title: "~/g/redox".to_owned(),
                            status: "working".to_owned(),
                            open_in_niri: false,
                            niri_window_id: None,
                        },
                        BlockStatus {
                            id: "block:01a25207-17ca-7e2f-8a23-0c02a3f9f5ff".to_owned(),
                            title: "~/g/vein".to_owned(),
                            status: "idle".to_owned(),
                            open_in_niri: false,
                            niri_window_id: None,
                        },
                    ],
                    attention_message: None,
                    ports: Vec::new(),
                }],
                configured_remote_hosts: vec![
                    "instantfill-vm".to_owned(),
                    "offline-box".to_owned(),
                ],
            },
            HostProbeResult {
                name: "instantfill-vm".to_owned(),
                host_id: Some("host:vm-uuid".to_owned()),
                local: false,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "session:2".to_owned(),
                    label: "britton".to_owned(),
                    status: "blocked".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: Vec::new(),
                    attention_message: Some("Waiting for permission".to_owned()),
                    ports: Vec::new(),
                }],
                configured_remote_hosts: Vec::new(),
            },
        ];
        let windows = vec![
            NiriWindow {
                id: 42,
                app_id: Some("rex.local.redox".to_owned()),
                title: None,
                is_focused: false,
            },
            NiriWindow {
                id: 43,
                app_id: Some("rex.local.redox.a3f9f5ff".to_owned()),
                title: None,
                is_focused: false,
            },
        ];

        let fleet = assemble_fleet_status(probed.clone(), &windows, "britton-desktop");
        assert_eq!(fleet.total_hosts, 3);
        assert_eq!(fleet.reachable_hosts, 2);
        assert_eq!(fleet.total_sessions, 2);
        assert_eq!(fleet.open_windows, 2);
        assert_eq!(fleet.attention_count, 1);
        assert_eq!(fleet.hosts[0].name, "local");
        assert_eq!(fleet.hosts[0].host_id.as_deref(), Some("host:local-uuid"));
        assert_eq!(fleet.hosts[1].host_id.as_deref(), Some("host:vm-uuid"));
        assert_eq!(fleet.hosts[2].host_id, None);
        assert!(fleet.hosts[0].sessions[0].open_in_niri);
        assert_eq!(fleet.hosts[0].sessions[0].niri_window_id, Some(42));
        assert!(fleet.hosts[0].sessions[0].blocks[1].open_in_niri);
        assert_eq!(
            fleet.hosts[0].sessions[0].blocks[1].niri_window_id,
            Some(43)
        );
        assert_eq!(fleet.blocked[0].host, "instantfill-vm");
        assert_eq!(fleet.blocked[0].status, "blocked");
        assert_eq!(fleet.blocked[0].message, "Waiting for permission");
        assert!(!fleet.hosts[2].reachable);
        assert_eq!(fleet.hosts[2].name, "offline-box");

        let tmp = tempfile::tempdir().unwrap();
        let cache = tmp.path().join("daemon-status.json");
        write_daemon_status_cache(&cache, probed).unwrap();
        let loaded = read_fresh_daemon_cache(&cache, 60_000).unwrap();
        assert_eq!(loaded.len(), 2);
        assert_eq!(loaded[0].sessions[0].blocks.len(), 2);
    }

    #[test]
    fn collects_focused_block_first_from_view() {
        let view = session::ViewResponse {
            revision: 1,
            session_id: Some("session:1".to_owned()),
            label: Some("dev".to_owned()),
            active_window_id: Some("win:1".to_owned()),
            windows: vec![session::Window {
                window_id: Some("win:1".to_owned()),
                label: None,
                focused_block_id: Some("block:focused".to_owned()),
                zoomed_block_id: None,
                tiled_zoomed_block_id: None,
                layers: vec![session::Layer {
                    layer_id: Some("layer:1".to_owned()),
                    kind: "tiled".to_owned(),
                    bounds: Vec::new(),
                    state: None,
                    layout: Some(session::ViewLayoutNode {
                        rect: Vec::new(),
                        block_id: None,
                        split: Some(session::Split {
                            split_id: None,
                            direction: rexrs::api::Direction::Horizontal,
                            ratio: 0.5,
                            before: Some(Box::new(session::ViewLayoutNode {
                                rect: Vec::new(),
                                block_id: Some("block:other".to_owned()),
                                split: None,
                            })),
                            after: Some(Box::new(session::ViewLayoutNode {
                                rect: Vec::new(),
                                block_id: Some("block:focused".to_owned()),
                                split: None,
                            })),
                        }),
                    }),
                    blocks: Vec::new(),
                }],
            }],
        };
        let ids = collect_view_block_ids(&view);
        assert_eq!(ids, vec!["block:focused", "block:other"]);
    }

    #[test]
    fn session_matching_prefers_id_then_label() {
        let sessions = vec![
            session::Session {
                session_id: "session:aaa".to_owned(),
                label: "Work".to_owned(),
            },
            session::Session {
                session_id: "session:bbb".to_owned(),
                label: "redox".to_owned(),
            },
        ];
        assert_eq!(
            find_matching_session(&sessions, "session:bbb")
                .unwrap()
                .label,
            "redox"
        );
        assert_eq!(
            find_matching_session(&sessions, "work").unwrap().session_id,
            "session:aaa"
        );
        assert!(find_matching_session(&sessions, "missing").is_none());
    }

    #[test]
    fn extracts_and_deduplicates_tcp_ports() {
        let resp: terminal::PortsResponse = serde_json::from_value(serde_json::json!({
            "status": "ok",
            "ports": [
                {"port": 3000, "address": "::1", "protocol": "tcp", "first_seen_at": "2026-12-07T00:00:00Z", "pid": 42},
                {"port": 3000, "address": "127.0.0.1", "protocol": "tcp", "first_seen_at": "2026-12-07T00:00:00Z", "pid": 42},
                {"port": 8080, "address": "0.0.0.0", "protocol": "tcp", "first_seen_at": "2026-12-07T00:00:00Z"}
            ],
            "processes": [
                {"pid": 42, "user_id": 1000, "name": "node"}
            ]
        }))
        .unwrap();
        let ports = extract_ports_from_response(&resp);
        assert_eq!(
            ports,
            vec![
                PortInfo {
                    port: 3000,
                    addr: "127.0.0.1".to_owned(),
                    process: "node".to_owned(),
                    mesh_url: None,
                },
                PortInfo {
                    port: 8080,
                    addr: "0.0.0.0".to_owned(),
                    process: String::new(),
                    mesh_url: None,
                },
            ]
        );
    }

    #[test]
    fn status_mesh_port_respects_custom_port_and_daemon_cache() {
        assert_eq!(
            resolve_effective_status_mesh_port(Some("18088"), None),
            Some(18088)
        );
        assert_eq!(
            resolve_effective_status_mesh_port(Some("0"), Some(Some(18088))),
            None
        );
        assert_eq!(
            resolve_effective_status_mesh_port(None, Some(Some(18088))),
            Some(18088)
        );
        assert_eq!(resolve_effective_status_mesh_port(None, Some(None)), None);
        assert_eq!(resolve_effective_status_mesh_port(None, None), Some(18080));

        let probed = vec![HostProbeResult {
            name: "local".to_owned(),
            host_id: Some("host:bd".to_owned()),
            local: true,
            reachable: true,
            sessions: vec![SessionStatus {
                id: "session:1".to_owned(),
                label: "web".to_owned(),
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
            configured_remote_hosts: vec!["britton-air".to_owned()],
        }];

        let fleet_18088 = assemble_fleet_status_with_mesh_port(
            probed.clone(),
            &[],
            "britton-desktop",
            Some(18088),
        );
        assert_eq!(
            fleet_18088.hosts[0].sessions[0].ports[0]
                .mesh_url
                .as_deref(),
            Some("http://3000.local.localhost:18088")
        );

        let fleet_disabled =
            assemble_fleet_status_with_mesh_port(probed.clone(), &[], "britton-desktop", None);
        assert_eq!(fleet_disabled.hosts[0].sessions[0].ports[0].mesh_url, None);

        // Daemon cache persists custom mesh_port (18088) across CLI invocations.
        let tmp = tempfile::tempdir().unwrap();
        let cache_path = tmp.path().join("daemon-status.json");
        write_daemon_status_cache_with_mesh_port(&cache_path, probed, Some(18088)).unwrap();
        let loaded = read_fresh_daemon_cache_full(&cache_path, 60_000).unwrap();
        assert!(loaded.mesh_port_configured);
        assert_eq!(loaded.mesh_port, Some(18088));
    }

    #[tokio::test]
    async fn probes_remote_hosts_from_hosts_list_without_ssh_sockets_and_recovers_stale_sock() {
        use futures_util::{SinkExt, StreamExt};
        use serde_json::{Value, json};
        use tokio_tungstenite::tungstenite::Message;

        async fn spawn_mock_rex(
            sessions_json: Value,
            hosts_json: Value,
        ) -> (String, tokio::task::JoinHandle<()>) {
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let addr = listener.local_addr().unwrap();
            let handle = tokio::spawn(async move {
                let (stream, _) = listener.accept().await.unwrap();
                let mut ws = tokio_tungstenite::accept_hdr_async(
                    stream,
                    |req: &tokio_tungstenite::tungstenite::handshake::server::Request,
                     mut resp: tokio_tungstenite::tungstenite::handshake::server::Response| {
                        let proto = req.headers().get("Sec-WebSocket-Protocol").unwrap().clone();
                        resp.headers_mut().insert("Sec-WebSocket-Protocol", proto);
                        Ok(resp)
                    },
                )
                .await
                .unwrap();
                let _hello = ws.next().await.unwrap().unwrap();
                ws.send(Message::text(
                    json!({
                        "type": "welcome",
                        "protocol": "rex.control.v1",
                        "limits": { "max_message_bytes": 1048576 },
                        "client": { "id": "client:probe", "reconnect_token": "tok" },
                        "api_revision": 31,
                        "api_server_revision": 31
                    })
                    .to_string(),
                ))
                .await
                .unwrap();
                while let Some(Ok(Message::Text(txt))) = ws.next().await {
                    let req: Value = serde_json::from_str(txt.as_str()).unwrap();
                    let id = req["id"].as_str().unwrap().to_owned();
                    let payload = match req["method"].as_str().unwrap_or("") {
                        "session.attach_all" => json!({ "sessions": sessions_json }),
                        "hosts.list" => json!({ "hosts": hosts_json, "hash": "mock-hash" }),
                        "session.view" => json!({ "revision": 1, "windows": [] }),
                        _ => json!({}),
                    };
                    ws.send(Message::text(
                        json!({
                            "type": "response",
                            "id": id,
                            "seq": 1,
                            "payload": payload,
                        })
                        .to_string(),
                    ))
                    .await
                    .unwrap();
                }
            });
            (format!("http://{addr}"), handle)
        }

        let (aspen3_url, aspen3_srv) = spawn_mock_rex(
            json!([{ "session_id": "session:a3", "label": "noble" }]),
            json!([]),
        )
        .await;
        let (air_url, air_srv) = spawn_mock_rex(
            json!([{ "session_id": "session:air", "label": "macos-dev" }]),
            json!([]),
        )
        .await;
        let (local_url, local_srv) = spawn_mock_rex(
            json!([{ "session_id": "session:loc", "label": "workday" }]),
            json!([
                { "id": "h1", "label": "aspen3", "endpoints": [aspen3_url] },
                { "id": "h2", "label": "britton-air", "endpoints": [air_url] }
            ]),
        )
        .await;

        // `aspen3` has NO socket at all (like britton-desktop); `britton-air` has a stale socket
        // file that fails to connect and must automatically fall back to its direct endpoint.
        let tmp = tempfile::tempdir().unwrap();
        let stale_air_sock = tmp.path().join("britton-air.sock");
        std::fs::write(&stale_air_sock, b"").unwrap();

        let probed = probe_all_hosts_with_endpoints(
            RexEndpoint::parse(&local_url).unwrap(),
            vec![("britton-air".to_owned(), stale_air_sock)],
            "britton-desktop",
            Duration::from_secs(3),
            Duration::from_secs(2),
            false,
        )
        .await;

        let fleet =
            assemble_fleet_status_with_mesh_port(probed, &[], "britton-desktop", Some(18088));
        assert_eq!(fleet.total_hosts, 3);
        assert_eq!(fleet.reachable_hosts, 3);
        assert!(
            fleet
                .hosts
                .iter()
                .any(|h| h.name == "aspen3" && h.reachable && h.sessions.len() == 1)
        );
        assert!(
            fleet
                .hosts
                .iter()
                .any(|h| h.name == "britton-air" && h.reachable && h.sessions.len() == 1)
        );

        local_srv.await.unwrap();
        aspen3_srv.await.unwrap();
        air_srv.await.unwrap();
    }
}
