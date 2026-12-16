//! Desktop integration daemon (`rex-niri daemon`): serialized fuzzel prompts with
//! origin attribution, trust-gated URL opening, rate-limited OSC 7501 desktop
//! notifications, live daemon-cached fleet status, and Noctalia widget refresh triggers.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::hash::{Hash as _, Hasher as _};
use std::io::Write as _;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Component, Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, LazyLock};
use std::time::{Duration, Instant, SystemTime};

use anyhow::{Context as _, Result, bail, ensure};
use rexrs::ClientKind;
use rexrs::api::{BlockMethod, client, hosts, server, session, terminal};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, BufReader};
use tokio::process::Command;
use tokio::sync::{Mutex, Notify, Semaphore, mpsc, oneshot, watch};
use url::Url;

use crate::beam::{is_non_desktop_mobile_client, is_non_desktop_mobile_client_info};
use crate::continuity::{
    ContinuityStore, DevicePresence, MAX_CONTINUITY_CLIPBOARD_BYTES, MirroredNotification,
};
use crate::endpoint::{
    RexEndpoint, connect_control, daemon_status_cache_path, discover_remote_fleet_endpoints,
    download_bytes_stream_to_file, fleet_dir, local_hostname, local_socket_path,
    resolve_attach_endpoint_async, rex_open_dir, runtime_dir,
};
use crate::niri::{NiriWindow, get_focused_window, run_niri_focus_watcher};
use crate::pids::{has_live_rex_attach_for_candidates, signal_app_id, signal_session_rex_attach};
use crate::port_mesh::{
    SharedClipboardState, configured_port_mesh_port, format_mesh_url,
    run_port_mesh_with_continuity,
};
use crate::snapshot::{HostSnapshot, capture_host_snapshot, save_host_snapshot};
use crate::status::{
    HostProbeResult, PortInfo, SessionStatus, collect_view_block_ids, extract_ports_from_response,
    find_matching_session, merge_ports, now_epoch_ms, probe_session_status,
    write_daemon_status_cache_with_mesh_port,
};
use crate::sync::{
    iroh_sync_enabled, iroh_sync_group, pull_state_via_iroh, push_snapshot_via_iroh,
};
use crate::terminal_launcher::{LaunchCommand, resolve_rex_niri_bin, spawn_detached};
use crate::validate::{
    app_id_matches_candidates, generate_uuid_v4, highest_program_state, is_local_host_label,
    is_remote_open_allowed, normalize_program_state, parse_file_open_url,
    sanitize_download_filename, sanitize_ui_text, session_app_id_candidates, validate_host_label,
    validate_open_url, validate_rex_id_token, validate_safe_download_filename,
};
use crate::wm::{
    MenuPickOutcome, WmBackend, command_on_path, confirm_dialog_async, copy_to_clipboard,
    detect_wm_backend, open_desktop_target, pick_menu_async, prompt_input_async,
    run_omniwm_focus_watcher,
};

const SOCKET_SCAN_INTERVAL: Duration = Duration::from_secs(5);
const MAX_RECONNECT_BACKOFF: Duration = Duration::from_secs(30);
const NOTIFY_COOLDOWN: Duration = Duration::from_secs(30);
const NOCTALIA_DEBOUNCE: Duration = Duration::from_millis(400);
const CACHE_DEBOUNCE: Duration = Duration::from_millis(150);
const CACHE_HEARTBEAT: Duration = Duration::from_secs(20);
const SNAPSHOT_INTERVAL: Duration = Duration::from_secs(60);
const IROH_PULL_INTERVAL: Duration = Duration::from_secs(120);
const MOBILE_CLIENT_POLL_INTERVAL: Duration = Duration::from_secs(5);
const DEFAULT_PROMPT_TIMEOUT_MS: u64 = 60_000;
const MIN_PROMPT_TIMEOUT_MS: u64 = 1_000;
const MAX_PROMPT_TIMEOUT_MS: u64 = 3_600_000;
const REMOTE_OPEN_CONFIRM_TIMEOUT: Duration = Duration::from_secs(20);
const MAX_FILE_OPEN_BYTES: usize = 100 * 1024 * 1024;
const MAX_CLIPBOARD_BYTES: usize = 1024 * 1024;
const CLICKABLE_NOTIFY_TIMEOUT: Duration = Duration::from_secs(300);
const AWAY_LOCK_CHECK_TIMEOUT: Duration = Duration::from_millis(500);
const AWAY_NOTIFY_CMD_TIMEOUT: Duration = Duration::from_secs(5);
const AWAY_ALERTS_MAX_RECORDS: usize = 20;
const WAYLAND_LOCKER_NAMES: &[&str] = &["swaylock", "hyprlock", "gtklock", "waylock"];

#[derive(Debug, Clone)]
struct ParsedPrompt {
    call_id: String,
    timeout: Duration,
    spec: PromptSpec,
}

#[derive(Debug, Clone)]
enum PromptSpec {
    Input {
        title: String,
        placeholder: Option<String>,
        value: Option<String>,
    },
    Pick {
        title: String,
        allow_other: bool,
        items: Vec<PromptPickItem>,
    },
}

enum DaemonMsg {
    Reply(client::Reply),
    PromptFinished {
        call_id: String,
        reply: Option<client::Reply>,
    },
}

#[derive(Debug, Clone)]
struct PromptPickItem {
    id: String,
    display: String,
}

#[derive(Debug)]
struct NotifyState {
    last_sent: HashMap<(String, String, String), Instant>,
    last_state: HashMap<(String, String), String>,
}

impl NotifyState {
    fn new() -> Self {
        Self {
            last_sent: HashMap::new(),
            last_state: HashMap::new(),
        }
    }

    /// Returns true if a notification should fire for `(host, session_id, state)`.
    fn should_notify(&mut self, host: &str, session_id: &str, state: &str, now: Instant) -> bool {
        let state_key = (host.to_owned(), session_id.to_owned());
        let prev = self.last_state.insert(state_key, state.to_owned());

        if !matches!(state, "blocked" | "error" | "done") {
            return false;
        }
        if prev.as_deref() == Some(state) {
            return false;
        }

        let rate_key = (host.to_owned(), session_id.to_owned(), state.to_owned());
        if let Some(prev_time) = self.last_sent.get(&rate_key)
            && now.duration_since(*prev_time) < NOTIFY_COOLDOWN
        {
            return false;
        }
        self.last_sent.insert(rate_key, now);
        true
    }

    /// Removes state tracking for a destroyed session so maps remain bounded.
    fn remove_session(&mut self, host: &str, session_id: &str) {
        self.last_state
            .remove(&(host.to_owned(), session_id.to_owned()));
        self.last_sent
            .retain(|(h, s, _), _| !(h == host && s == session_id));
    }
}

/// Formats a host-attributed prompt title so remote hosts cannot spoof local desktop prompts.
fn attributed_prompt_title(host_name: &str, raw_title: Option<&str>) -> String {
    let host_clean = sanitize_ui_text(host_name, 32);
    let host_tag = if host_clean.is_empty() {
        "local".to_owned()
    } else {
        host_clean
    };
    let clean_title = raw_title
        .map(|s| sanitize_ui_text(s, 84))
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "Rex Prompt".to_owned());
    format!("[{host_tag}] {clean_title}")
}

/// Parses a `client_prompt_requested` payload into a sanitized, host-attributed prompt spec.
fn parse_prompt_spec(host_name: &str, payload: &Value) -> Option<ParsedPrompt> {
    let call_id = payload.get("call_id")?.as_str()?.to_owned();
    let timeout_ms = payload
        .get("timeout_ms")
        .and_then(|v| {
            v.as_u64()
                .or_else(|| v.as_i64().map(|_| MIN_PROMPT_TIMEOUT_MS))
        })
        .unwrap_or(DEFAULT_PROMPT_TIMEOUT_MS)
        .clamp(MIN_PROMPT_TIMEOUT_MS, MAX_PROMPT_TIMEOUT_MS);
    let timeout = Duration::from_millis(timeout_ms);
    let prompt = payload.get("prompt")?;
    let kind = prompt.get("kind")?.as_str()?;
    let title = attributed_prompt_title(host_name, prompt.get("title").and_then(Value::as_str));

    let spec = match kind {
        "input" => {
            let placeholder = prompt
                .get("placeholder")
                .and_then(Value::as_str)
                .map(|s| sanitize_ui_text(s, 80))
                .filter(|s| !s.is_empty());
            let value = prompt
                .get("value")
                .and_then(Value::as_str)
                .map(|s| sanitize_ui_text(s, 512))
                .filter(|s| !s.is_empty());
            PromptSpec::Input {
                title,
                placeholder,
                value,
            }
        }
        "pick" => {
            let allow_other = prompt
                .get("allow_other")
                .and_then(Value::as_bool)
                .unwrap_or(false)
                && !prompt
                    .get("multiple")
                    .and_then(Value::as_bool)
                    .unwrap_or(false);
            let mut items = Vec::new();
            if let Some(raw_items) = prompt.get("items").and_then(Value::as_array) {
                for raw in raw_items.iter().take(2000) {
                    let Some(id) = raw.get("id").and_then(Value::as_str) else {
                        continue;
                    };
                    if id.is_empty() {
                        continue;
                    }
                    let item_title = raw
                        .get("title")
                        .and_then(Value::as_str)
                        .map(|s| sanitize_ui_text(s, 160))
                        .filter(|s| !s.is_empty())
                        .unwrap_or_else(|| {
                            let clean_id = sanitize_ui_text(id, 160);
                            if clean_id.is_empty() {
                                "item".to_owned()
                            } else {
                                clean_id
                            }
                        });
                    let subtitle = raw
                        .get("subtitle")
                        .and_then(Value::as_str)
                        .map(|s| sanitize_ui_text(s, 120))
                        .filter(|s| !s.is_empty());
                    let detail = raw
                        .get("detail")
                        .and_then(Value::as_str)
                        .map(|s| sanitize_ui_text(s, 32))
                        .filter(|s| !s.is_empty());
                    let mut display = item_title;
                    if let Some(sub) = subtitle {
                        display.push_str(" — ");
                        display.push_str(&sub);
                    }
                    if let Some(det) = detail {
                        display.push_str(" [");
                        display.push_str(&det);
                        display.push(']');
                    }
                    items.push(PromptPickItem {
                        id: id.to_owned(),
                        display,
                    });
                }
            }
            PromptSpec::Pick {
                title,
                allow_other,
                items,
            }
        }
        _ => return None,
    };
    Some(ParsedPrompt {
        call_id,
        timeout,
        spec,
    })
}

/// Builds a `not_supported` reply for a `client_call_requested` event.
pub fn unsupported_call_reply(payload: &Value) -> Option<client::Reply> {
    let call_id = payload.get("call_id")?.as_str()?;
    Some(client::Reply::new(call_id).error(client::ReplyError::new(
        "not_supported",
        "cross-server client.call is not supported by rex-niri",
    )))
}

/// Synchronous `client_perform_requested` evaluator for local/already-authorized contexts.
pub fn handle_perform_payload(payload: &Value) -> Option<client::Reply> {
    let call_id = payload.get("call_id")?.as_str()?;
    let action = payload.get("action").and_then(Value::as_str).unwrap_or("");
    let args = payload.get("args").unwrap_or(&Value::Null);

    match action {
        "client.url.open" | "open" => {
            let raw_url = match args.get("url").and_then(Value::as_str) {
                Some(u) => u,
                None => {
                    return Some(client::Reply::new(call_id).error(client::ReplyError::new(
                        "bad_request",
                        "missing url argument",
                    )));
                }
            };
            match validate_open_url(raw_url) {
                Ok(safe_url) => spawn_xdg_open(call_id, safe_url),
                Err(err) => Some(
                    client::Reply::new(call_id)
                        .error(client::ReplyError::new("refused", err.to_string())),
                ),
            }
        }
        "client.niri.focus" => match build_niri_focus_command("local", payload, args) {
            Ok(cmd) => match spawn_detached(&cmd) {
                Ok(()) => Some(client::Reply::new(call_id).result(Value::Null)),
                Err(err) => Some(client::Reply::new(call_id).error(client::ReplyError::new(
                    "internal",
                    format!("rex-niri open failed: {err}"),
                ))),
            },
            Err((code, msg)) => {
                Some(client::Reply::new(call_id).error(client::ReplyError::new(code, msg)))
            }
        },
        _ => Some(client::Reply::new(call_id).error(client::ReplyError::new(
            "not_supported",
            format!("action {action:?} is not supported by rex-niri"),
        ))),
    }
}

fn parse_niri_focus_request(
    host_name: &str,
    payload: &Value,
    args: &Value,
) -> std::result::Result<(String, String, Option<String>), (&'static str, String)> {
    let hostname = local_hostname();
    let requested_host = args
        .get("host")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty());

    let canon_host = match requested_host {
        Some(req_host) => {
            if req_host.eq_ignore_ascii_case("local") && host_name != "local" {
                validate_host_label(host_name).map_err(|e| ("refused", e.to_string()))?;
                host_name.to_owned()
            } else if is_local_host_label(req_host, &hostname) {
                "local".to_owned()
            } else {
                validate_host_label(req_host).map_err(|e| ("refused", e.to_string()))?;
                req_host.to_owned()
            }
        }
        None => {
            if is_local_host_label(host_name, &hostname) {
                "local".to_owned()
            } else {
                validate_host_label(host_name).map_err(|e| ("refused", e.to_string()))?;
                host_name.to_owned()
            }
        }
    };

    let session_id = args
        .get("session")
        .and_then(Value::as_str)
        .or_else(|| args.get("session_id").and_then(Value::as_str))
        .or_else(|| payload.get("session_id").and_then(Value::as_str))
        .or_else(|| payload.get("session").and_then(Value::as_str))
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or(("bad_request", "missing session_id argument".to_owned()))?;
    validate_rex_id_token(session_id, "session_id").map_err(|e| ("bad_request", e.to_string()))?;

    let block_id = args
        .get("block_id")
        .and_then(Value::as_str)
        .or_else(|| payload.get("block_id").and_then(Value::as_str))
        .map(str::trim)
        .filter(|s| !s.is_empty());
    if let Some(blk) = block_id {
        validate_rex_id_token(blk, "block_id").map_err(|e| ("bad_request", e.to_string()))?;
    }

    Ok((
        canon_host,
        session_id.to_owned(),
        block_id.map(str::to_owned),
    ))
}

fn build_niri_focus_command(
    host_name: &str,
    payload: &Value,
    args: &Value,
) -> std::result::Result<LaunchCommand, (&'static str, String)> {
    let (canon_host, session_id, block_id) = parse_niri_focus_request(host_name, payload, args)?;
    let mut cmd_args = vec![
        "open".to_owned(),
        canon_host,
        session_id,
        "--existing-only".to_owned(),
    ];
    if let Some(blk) = block_id {
        cmd_args.push("--block".to_owned());
        cmd_args.push(blk);
    }
    Ok(LaunchCommand {
        program: resolve_rex_niri_bin(),
        args: cmd_args,
    })
}

async fn verify_focus_target_exists(
    host_name: &str,
    endpoint: Option<&RexEndpoint>,
    session_query: &str,
    block_id: Option<&str>,
) -> std::result::Result<String, (&'static str, String)> {
    let resolved_ep = match endpoint {
        Some(ep) => ep.clone(),
        None => resolve_attach_endpoint_async(None, Some(host_name))
            .await
            .map(|(e, _)| e)
            .map_err(|e| ("unavailable", e.to_string()))?,
    };
    let fut = async {
        let mut client = connect_control(
            &resolved_ep,
            ClientKind::Other,
            "rex-niri-focus-check",
            Duration::from_secs(2),
        )
        .await
        .map_err(|e| ("unavailable", e.to_string()))?;

        let res = async {
            let list = client
                .call(session::List::new())
                .await
                .map_err(|e| ("unavailable", e.to_string()))?;
            let matched =
                find_matching_session(&list.sessions, session_query).ok_or_else(|| {
                    (
                        "not_found",
                        format!("session {session_query:?} not found on {host_name}"),
                    )
                })?;
            if let Some(blk) = block_id {
                let view = client
                    .call(session::View::new(&matched.session_id))
                    .await
                    .map_err(|e| ("unavailable", e.to_string()))?;
                let blocks = collect_view_block_ids(&view);
                if !blocks.iter().any(|b| b == blk) {
                    return Err((
                        "not_found",
                        format!(
                            "block {blk:?} not found in session {:?}",
                            matched.session_id
                        ),
                    ));
                }
            }
            Ok(matched.session_id)
        }
        .await;
        let _ = tokio::time::timeout(Duration::from_millis(150), client.close()).await;
        res
    };
    tokio::time::timeout(Duration::from_secs(3), fut)
        .await
        .map_err(|_| ("unavailable", "timed out verifying session".to_owned()))?
}

fn spawn_xdg_open(call_id: &str, safe_url: String) -> Option<client::Reply> {
    match open_desktop_target(&safe_url) {
        Ok(()) => Some(client::Reply::new(call_id).result(Value::Null)),
        Err(err) => Some(client::Reply::new(call_id).error(client::ReplyError::new(
            "internal",
            format!("desktop open failed: {err}"),
        ))),
    }
}

fn is_file_url(raw_url: &str) -> bool {
    Url::parse(raw_url.trim())
        .ok()
        .is_some_and(|u| u.scheme() == "file")
}

async fn download_remote_file_to_local(
    host_name: &str,
    endpoint: Option<&RexEndpoint>,
    session_id: &str,
    block_id: &str,
    remote_path: &str,
) -> Result<PathBuf> {
    let resolved_ep = match endpoint {
        Some(ep) => ep.clone(),
        None => {
            resolve_attach_endpoint_async(None, Some(host_name))
                .await?
                .0
        }
    };
    let mut client = connect_control(
        &resolved_ep,
        ClientKind::Other,
        "rex-niri-download",
        Duration::from_secs(5),
    )
    .await?;

    let res = async {
        client
            .call(session::Attach::new(session_id))
            .await
            .context("session.attach for file download failed")?;

        let uuid = generate_uuid_v4()?;
        let dl_ref = format!("download:{uuid}");
        let dl = client
            .call(terminal::DownloadBegin::new(dl_ref, remote_path).on(session_id, block_id))
            .await
            .context("com.superlogical.terminal.download_begin failed")?;
        let ticket = dl
            .ticket
            .as_deref()
            .filter(|t| !t.is_empty())
            .ok_or_else(|| anyhow::anyhow!("download_begin did not return a data ticket"))?;

        ensure!(
            dl.size >= 0 && (dl.size as usize) <= MAX_FILE_OPEN_BYTES,
            "file size ({} bytes) exceeds 100 MiB limit",
            dl.size
        );

        let basename = sanitize_download_filename(remote_path);
        validate_safe_download_filename(&basename)?;
        let dest = rex_open_dir().join(format!("{uuid}-{basename}"));
        download_bytes_stream_to_file(&resolved_ep, ticket, &dest, MAX_FILE_OPEN_BYTES).await?;
        Ok::<_, anyhow::Error>(dest)
    }
    .await;

    let _ = tokio::time::timeout(Duration::from_millis(200), client.close()).await;
    res
}

/// Evaluates `client_perform_requested` with host-aware trust enforcement:
/// - `local` and hosts listed in `REX_NIRI_ALLOW_REMOTE_OPEN` open immediately.
/// - Other remote hosts require an interactive `fuzzel` confirmation showing `[<host>]` and URL/file.
/// - `file://` URLs require `session_id` + `block_id`, reject dangerous extensions, download via
///   `com.superlogical.terminal.download_begin` + `rex.data.bytes.v1`, and open the local copy.
/// - `client.niri.focus` beams a remote/mobile session or block into Niri via `rex-niri open`.
pub async fn handle_perform_payload_for_host(
    host_name: &str,
    payload: &Value,
    fuzzel_lock: Option<&Arc<Semaphore>>,
    endpoint: Option<&RexEndpoint>,
) -> Option<client::Reply> {
    let call_id = payload.get("call_id")?.as_str()?;
    let action = payload.get("action").and_then(Value::as_str).unwrap_or("");
    let args = payload.get("args").unwrap_or(&Value::Null);

    match action {
        "client.url.open" | "open" => {
            let raw_url = match args.get("url").and_then(Value::as_str) {
                Some(u) => u,
                None => {
                    return Some(client::Reply::new(call_id).error(client::ReplyError::new(
                        "bad_request",
                        "missing url argument",
                    )));
                }
            };

            if is_file_url(raw_url) {
                let Some(session_id) = payload
                    .get("session_id")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                else {
                    return Some(client::Reply::new(call_id).error(client::ReplyError::new(
                        "refused",
                        "file:// open requires session_id and block_id",
                    )));
                };
                let Some(block_id) = payload
                    .get("block_id")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                else {
                    return Some(client::Reply::new(call_id).error(client::ReplyError::new(
                        "refused",
                        "file:// open requires session_id and block_id",
                    )));
                };

                let remote_path = match parse_file_open_url(raw_url) {
                    Ok(p) => p,
                    Err(err) => {
                        return Some(
                            client::Reply::new(call_id)
                                .error(client::ReplyError::new("refused", err.to_string())),
                        );
                    }
                };

                let allow_env = std::env::var("REX_NIRI_ALLOW_REMOTE_OPEN").ok();
                let allowed_direct =
                    is_remote_open_allowed(host_name, &local_hostname(), allow_env.as_deref());
                let basename = sanitize_download_filename(&remote_path);
                if let Err(err) = validate_safe_download_filename(&basename) {
                    return Some(
                        client::Reply::new(call_id)
                            .error(client::ReplyError::new("refused", err.to_string())),
                    );
                }
                if !allowed_direct {
                    let confirmed = confirm_remote_open(
                        host_name,
                        &format!("Open file: {basename}"),
                        "Open file?",
                        "Open",
                        fuzzel_lock,
                    )
                    .await;
                    if !confirmed {
                        return Some(client::Reply::new(call_id).error(client::ReplyError::new(
                            "refused",
                            format!("declined opening remote file from {host_name}"),
                        )));
                    }
                }

                return match download_remote_file_to_local(
                    host_name,
                    endpoint,
                    session_id,
                    block_id,
                    &remote_path,
                )
                .await
                {
                    Ok(local_path) => {
                        spawn_xdg_open(call_id, local_path.to_string_lossy().into_owned())
                    }
                    Err(err) => Some(client::Reply::new(call_id).error(client::ReplyError::new(
                        "internal",
                        format!("remote file download failed: {err:#}"),
                    ))),
                };
            }

            let safe_url = match validate_open_url(raw_url) {
                Ok(u) => u,
                Err(err) => {
                    return Some(
                        client::Reply::new(call_id)
                            .error(client::ReplyError::new("refused", err.to_string())),
                    );
                }
            };

            let allow_env = std::env::var("REX_NIRI_ALLOW_REMOTE_OPEN").ok();
            let allowed_direct =
                is_remote_open_allowed(host_name, &local_hostname(), allow_env.as_deref());
            if !allowed_direct {
                let confirmed =
                    confirm_remote_open(host_name, &safe_url, "Open URL?", "Open", fuzzel_lock)
                        .await;
                if !confirmed {
                    return Some(client::Reply::new(call_id).error(client::ReplyError::new(
                        "refused",
                        format!("declined opening remote URL from {host_name}"),
                    )));
                }
            }
            spawn_xdg_open(call_id, safe_url)
        }
        "client.niri.focus" => {
            let (canon_host, session_query, block_id) =
                match parse_niri_focus_request(host_name, payload, args) {
                    Ok(v) => v,
                    Err((code, msg)) => {
                        return Some(
                            client::Reply::new(call_id).error(client::ReplyError::new(code, msg)),
                        );
                    }
                };

            let allow_env = std::env::var("REX_NIRI_ALLOW_REMOTE_OPEN").ok();
            let local_host = local_hostname();
            let allowed_direct =
                is_remote_open_allowed(&canon_host, &local_host, allow_env.as_deref())
                    && (host_name == "local"
                        || is_remote_open_allowed(host_name, &local_host, allow_env.as_deref()));
            if !allowed_direct {
                let prompt_host = if canon_host == "local" {
                    host_name
                } else {
                    canon_host.as_str()
                };
                let confirmed = confirm_remote_open(
                    prompt_host,
                    &format!("Focus session: {session_query}"),
                    "Focus Niri window?",
                    "Focus",
                    fuzzel_lock,
                )
                .await;
                if !confirmed {
                    return Some(client::Reply::new(call_id).error(client::ReplyError::new(
                        "refused",
                        format!("declined focusing Niri window from {prompt_host}"),
                    )));
                }
            }

            let same_host = canon_host == host_name
                || (canon_host == "local" && is_local_host_label(host_name, &local_host));
            let verify_ep = if same_host { endpoint } else { None };
            let resolved_session_id = match verify_focus_target_exists(
                &canon_host,
                verify_ep,
                &session_query,
                block_id.as_deref(),
            )
            .await
            {
                Ok(id) => id,
                Err((code, msg)) => {
                    return Some(
                        client::Reply::new(call_id).error(client::ReplyError::new(code, msg)),
                    );
                }
            };

            let mut cmd_args = vec![
                "open".to_owned(),
                canon_host,
                resolved_session_id,
                "--existing-only".to_owned(),
            ];
            if let Some(blk) = block_id {
                cmd_args.push("--block".to_owned());
                cmd_args.push(blk);
            }
            let cmd = LaunchCommand {
                program: resolve_rex_niri_bin(),
                args: cmd_args,
            };
            match spawn_detached(&cmd) {
                Ok(()) => Some(client::Reply::new(call_id).result(Value::Null)),
                Err(err) => Some(client::Reply::new(call_id).error(client::ReplyError::new(
                    "internal",
                    format!("rex-niri open failed: {err}"),
                ))),
            }
        }
        _ => Some(client::Reply::new(call_id).error(client::ReplyError::new(
            "not_supported",
            format!("action {action:?} is not supported by rex-niri"),
        ))),
    }
}

async fn confirm_remote_open(
    host_name: &str,
    target_display: &str,
    prompt_verb: &str,
    action_word: &str,
    fuzzel_lock: Option<&Arc<Semaphore>>,
) -> bool {
    let (_permit, _unused) = match fuzzel_lock {
        Some(sem) => match tokio::time::timeout(REMOTE_OPEN_CONFIRM_TIMEOUT, sem.acquire()).await {
            Ok(Ok(p)) => (Some(p), ()),
            _ => return false,
        },
        None => (None, ()),
    };

    confirm_dialog_async(
        host_name,
        prompt_verb,
        action_word,
        target_display,
        REMOTE_OPEN_CONFIRM_TIMEOUT,
    )
    .await
}

/// Launches the cross-OS prompt UI (`fuzzel` on Linux, `choose`/`osascript` on macOS),
/// serialized by `fuzzel_lock`, enforcing `timeout` and `cancel`.
/// Returns `None` when cancelled externally (`client_prompt_ended`) or expired on `timeout`.
async fn run_fuzzel_prompt(
    spec: PromptSpec,
    timeout: Duration,
    mut cancel: oneshot::Receiver<()>,
    fuzzel_lock: Arc<Semaphore>,
) -> Option<Value> {
    let deadline = tokio::time::Instant::now() + timeout;
    let _permit = tokio::select! {
        _ = &mut cancel => return None,
        _ = tokio::time::sleep_until(deadline) => return None,
        permit = fuzzel_lock.acquire() => permit.ok()?,
    };
    let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());

    match spec {
        PromptSpec::Input {
            title,
            placeholder,
            value,
        } => {
            match prompt_input_async(
                &title,
                placeholder.as_deref(),
                value.as_deref(),
                remaining,
                Some(cancel),
            )
            .await
            {
                Some(text) => Some(json!({ "text": text })),
                None => Some(json!({ "cancelled": true })),
            }
        }
        PromptSpec::Pick {
            title,
            allow_other,
            items,
        } => {
            let rows: Vec<String> = items.iter().map(|i| i.display.clone()).collect();
            match pick_menu_async(&title, &rows, allow_other, remaining, Some(cancel)).await {
                MenuPickOutcome::SelectedIndex(idx) => items
                    .get(idx)
                    .map(|item| json!({ "ids": [item.id] }))
                    .or_else(|| Some(json!({ "cancelled": true }))),
                MenuPickOutcome::CustomText(choice) => Some(json!({ "text": choice })),
                MenuPickOutcome::Cancelled => Some(json!({ "cancelled": true })),
            }
        }
    }
}

fn build_notify_send_args(host: &str, session_label: &str, state: &str, msg: &str) -> Vec<String> {
    let urgency = match state {
        "blocked" | "error" => "critical",
        _ => "normal",
    };
    let summary = sanitize_ui_text(&format!("Rex [{host}] {session_label}: {state}"), 120);
    let body = sanitize_ui_text(msg, 240);
    let mut args = vec![
        "--wait".to_owned(),
        "--action=focus=Jump".to_owned(),
        "-a".to_owned(),
        "rex-niri".to_owned(),
        "-u".to_owned(),
        urgency.to_owned(),
        "--".to_owned(),
        summary,
    ];
    if !body.is_empty() {
        args.push(body);
    }
    args
}

/// Returns true if `focused_app_id` currently points at a Niri window for `(host, session)`.
pub fn is_session_focused(
    focused_app_id: Option<&str>,
    host: &str,
    session_label: &str,
    session_id: &str,
    local_hostname: &str,
) -> bool {
    let Some(focused) = focused_app_id.filter(|s| !s.is_empty()) else {
        return false;
    };
    let candidates = session_app_id_candidates(host, session_label, session_id, local_hostname);
    app_id_matches_candidates(focused, &candidates)
}

/// Returns true if `client` is a live, verified mobile client (`Chompy`, `Rhubarb`,
/// or `android`/`ios`/`ipados` platform), explicitly excluding desktop/CLI clients
/// (`rex-niri`, `rex-attach`, `rex`).
pub fn is_mobile_app_client(c: &client::Client) -> bool {
    if c.connection_state.as_deref() == Some("lost") {
        return false;
    }
    is_non_desktop_mobile_client(c)
}

/// Mobile-yield reconciliation action triggered by a Rex daemon event.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MobileYieldTrigger {
    None,
    Sessions(Vec<String>),
    All,
}

/// Classifies whether a Rex client/view event should trigger mobile PTY yield checks.
///
/// Explicitly ignores events whose client metadata identifies a non-mobile client
/// (`rex-niri`, `rex-attach`, `rex`, or desktop apps).
pub fn classify_client_event_mobile_yield(
    event_name: &str,
    event_session_id: Option<&str>,
    payload: &Value,
) -> MobileYieldTrigger {
    let payload_client = payload.get("client").unwrap_or(payload);
    let info = payload_client.get("info");

    match event_name {
        "client_left" => MobileYieldTrigger::All,
        "client_joined" | "client_changed" => {
            if let Some(info_obj) = info {
                let kind = info_obj.get("kind").and_then(Value::as_str);
                let name = info_obj.get("name").and_then(Value::as_str);
                let platform = info_obj.get("platform").and_then(Value::as_str);
                if !is_non_desktop_mobile_client_info(kind, name, platform) {
                    return MobileYieldTrigger::None;
                }
                if let Some(sids) = payload_client.get("session_ids").and_then(Value::as_array) {
                    let list: Vec<String> = sids
                        .iter()
                        .filter_map(Value::as_str)
                        .filter(|s| !s.is_empty())
                        .map(str::to_owned)
                        .collect();
                    if !list.is_empty() {
                        return MobileYieldTrigger::Sessions(list);
                    }
                }
                if let Some(sid) = event_session_id
                    .or_else(|| payload.get("session_id").and_then(Value::as_str))
                    .filter(|s| !s.is_empty())
                {
                    return MobileYieldTrigger::Sessions(vec![sid.to_owned()]);
                }
                return MobileYieldTrigger::All;
            }
            MobileYieldTrigger::All
        }
        "client_connected" | "client_attached" | "block_owner_changed" => {
            if let Some(info_obj) = info {
                let kind = info_obj.get("kind").and_then(Value::as_str);
                let name = info_obj.get("name").and_then(Value::as_str);
                let platform = info_obj.get("platform").and_then(Value::as_str);
                if !is_non_desktop_mobile_client_info(kind, name, platform) {
                    return MobileYieldTrigger::None;
                }
            }
            if let Some(sid) = event_session_id
                .or_else(|| payload.get("session_id").and_then(Value::as_str))
                .filter(|s| !s.is_empty())
            {
                MobileYieldTrigger::Sessions(vec![sid.to_owned()])
            } else {
                MobileYieldTrigger::All
            }
        }
        "session_view_changed" => {
            if let Some(sid) = event_session_id
                .or_else(|| payload.get("session_id").and_then(Value::as_str))
                .filter(|s| !s.is_empty())
            {
                MobileYieldTrigger::Sessions(vec![sid.to_owned()])
            } else {
                MobileYieldTrigger::None
            }
        }
        _ => MobileYieldTrigger::None,
    }
}

/// Computes the current set of `(client_id, session_id)` mobile attachments and the set of
/// `session_id`s that gained a newly connected/attached verified mobile client since `prev`.
pub fn detect_newly_attached_mobile_sessions(
    clients: &[client::Client],
    prev_mobile_sessions: &HashSet<(String, String)>,
) -> (HashSet<(String, String)>, HashSet<String>) {
    let mut current = HashSet::new();
    let mut newly_attached_sessions = HashSet::new();
    for c in clients {
        if !is_mobile_app_client(c) {
            continue;
        }
        for sid in &c.session_ids {
            let key = (c.client_id.clone(), sid.clone());
            if !prev_mobile_sessions.contains(&key) {
                newly_attached_sessions.insert(sid.clone());
            }
            current.insert(key);
        }
    }
    (current, newly_attached_sessions)
}

/// Returns true when a verified mobile client (`Chompy`, `Rhubarb`, `android`/`ios`/`ipados`)
/// has just newly connected/attached to `session_id` and a non-mobile client currently owns
/// at least one block — triggering immediate frame-1 `SIGUSR2` desktop disown without waiting
/// for desktop idle or unfocus.
pub fn should_instant_disown_on_mobile_connect(
    clients: &[client::Client],
    session_id: &str,
    prev_mobile_sessions: &HashSet<(String, String)>,
    block_owners: &[Option<String>],
) -> bool {
    let mut mobile_ids: HashSet<&str> = HashSet::new();
    let mut has_newly_attached_mobile = false;

    for c in clients {
        if !is_mobile_app_client(c) {
            continue;
        }
        if c.session_ids.iter().any(|s| s == session_id) {
            mobile_ids.insert(c.client_id.as_str());
            if !prev_mobile_sessions.contains(&(c.client_id.clone(), session_id.to_owned())) {
                has_newly_attached_mobile = true;
            }
        }
    }

    if !has_newly_attached_mobile || mobile_ids.is_empty() {
        return false;
    }

    block_owners.iter().any(|owner| match owner {
        Some(owner_id) => !mobile_ids.contains(owner_id.as_str()),
        None => false,
    })
}

/// Extracts every block's current owner `client_id` from a `session.view` response.
pub fn collect_view_block_owners(view: &session::ViewResponse) -> Vec<Option<String>> {
    let mut owners = Vec::new();
    for win in &view.windows {
        for layer in &win.layers {
            for blk in &layer.blocks {
                owners.push(blk.owner.clone());
            }
        }
    }
    owners
}

/// Decides whether local `rex-attach` PTY ownership for `(host, session_id)` should yield (`SIGUSR2`)
/// to a connected mobile/app client (`Rhubarb`, `Chompy`, `Rex` iOS, etc.).
pub fn should_yield_pty_to_mobile(
    clients: &[client::Client],
    host: &str,
    session_id: &str,
    session_label: &str,
    focused_app_id: Option<&str>,
    local_hostname: &str,
    block_owners: &[Option<String>],
) -> bool {
    if is_session_focused(
        focused_app_id,
        host,
        session_label,
        session_id,
        local_hostname,
    ) {
        return false;
    }

    let mobile_ids: HashSet<&str> = clients
        .iter()
        .filter(|c| is_mobile_app_client(c) && c.session_ids.iter().any(|s| s == session_id))
        .map(|c| c.client_id.as_str())
        .collect();
    if mobile_ids.is_empty() {
        return false;
    }

    block_owners.iter().any(|owner| match owner {
        Some(owner_id) => !mobile_ids.contains(owner_id.as_str()),
        None => false,
    })
}

/// A sanitized critical alert persisted to `$XDG_RUNTIME_DIR/rex-niri-alerts.json`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AwayAlertRecord {
    pub ts_ms: u64,
    pub host: String,
    pub session_id: String,
    pub session_label: String,
    pub state: String,
    pub message: String,
    pub away: bool,
}

impl AwayAlertRecord {
    fn sanitized(
        ts_ms: u64,
        host: &str,
        session_id: &str,
        session_label: &str,
        state: &str,
        message: &str,
        away: bool,
    ) -> Self {
        Self {
            ts_ms,
            host: sanitize_ui_text(host, 64),
            session_id: sanitize_ui_text(session_id, 128),
            session_label: sanitize_ui_text(session_label, 120),
            state: sanitize_ui_text(state, 32),
            message: sanitize_ui_text(message, 240),
            away,
        }
    }
}

static AWAY_ALERTS_LOCK: LazyLock<std::sync::Mutex<()>> =
    LazyLock::new(|| std::sync::Mutex::new(()));
static AWAY_ALERTS_TMP_SEQ: AtomicU64 = AtomicU64::new(0);

/// Returns `$XDG_RUNTIME_DIR/rex-niri-alerts.json`.
pub fn away_alerts_path() -> PathBuf {
    runtime_dir().join("rex-niri-alerts.json")
}

/// Parses `REX_NIRI_AWAY_FORCE`: `"1"`/`"true"` -> `Some(true)`, `"0"`/`"false"` -> `Some(false)`.
pub fn parse_away_force_env(raw: Option<&str>) -> Option<bool> {
    let val = raw?.trim();
    if val == "1" || val.eq_ignore_ascii_case("true") {
        Some(true)
    } else if val == "0" || val.eq_ignore_ascii_case("false") {
        Some(false)
    } else {
        None
    }
}

/// Parses `loginctl show-session ... -p LockedHint --value` stdout (`"yes"` -> `true`).
pub fn parse_locked_hint(raw: &str) -> bool {
    raw.trim().eq_ignore_ascii_case("yes")
}

fn is_wayland_locker_name(raw: &str) -> bool {
    let trimmed = raw.trim();
    let base = trimmed.rsplit('/').next().unwrap_or(trimmed);
    WAYLAND_LOCKER_NAMES
        .iter()
        .any(|locker| base.eq_ignore_ascii_case(locker))
}

/// Pure screen-lock evaluator combining `REX_NIRI_AWAY_FORCE`, `loginctl` `LockedHint`,
/// and running Wayland locker process names.
pub fn parse_locked_hint_and_lockers(
    force_env: Option<&str>,
    loginctl_stdout: Option<&str>,
    running_lockers: &[String],
) -> bool {
    if let Some(forced) = parse_away_force_env(force_env) {
        return forced;
    }
    if loginctl_stdout.is_some_and(parse_locked_hint) {
        return true;
    }
    running_lockers
        .iter()
        .any(|name| is_wayland_locker_name(name))
}

#[cfg(target_os = "linux")]
fn detect_wayland_lockers_for_uid(uid: u32) -> Vec<String> {
    use std::os::unix::fs::MetadataExt as _;

    let mut found = Vec::new();
    let Ok(entries) = std::fs::read_dir("/proc") else {
        return found;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(pid_str) = name.to_str() else {
            continue;
        };
        if !pid_str.bytes().all(|b| b.is_ascii_digit()) {
            continue;
        }
        let pid_path = entry.path();
        let Ok(meta) = std::fs::metadata(&pid_path) else {
            continue;
        };
        if meta.uid() != uid {
            continue;
        }
        let Ok(comm) = std::fs::read_to_string(pid_path.join("comm")) else {
            continue;
        };
        let comm_trimmed = comm.trim();
        if is_wayland_locker_name(comm_trimmed) {
            found.push(comm_trimmed.to_owned());
        }
    }
    found
}

#[cfg(not(target_os = "linux"))]
fn detect_wayland_lockers_for_uid(_uid: u32) -> Vec<String> {
    Vec::new()
}

/// Detects whether the local desktop session is locked / away.
///
/// Honors `REX_NIRI_AWAY_FORCE` (`1`/`true`/`0`/`false`), then on Linux checks
/// `loginctl show-session "${XDG_SESSION_ID:-auto}" -p LockedHint --value`
/// (bounded to 500ms) or a running Wayland screen locker for the current UID.
pub async fn is_desktop_locked() -> bool {
    let force_env = std::env::var("REX_NIRI_AWAY_FORCE").ok();
    if let Some(forced) = parse_away_force_env(force_env.as_deref()) {
        return forced;
    }
    if !cfg!(target_os = "linux") {
        return false;
    }

    let session_id = std::env::var("XDG_SESSION_ID")
        .ok()
        .map(|s| s.trim().to_owned())
        .filter(|s| {
            !s.is_empty()
                && !s.starts_with('-')
                && !s.chars().any(|c| c.is_control() || c.is_whitespace())
        })
        .unwrap_or_else(|| "auto".to_owned());

    let mut cmd = Command::new("loginctl");
    cmd.args(["show-session", &session_id, "-p", "LockedHint", "--value"])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .kill_on_drop(true);
    let loginctl_out = match tokio::time::timeout(AWAY_LOCK_CHECK_TIMEOUT, cmd.output()).await {
        Ok(Ok(out)) if out.status.success() => {
            Some(String::from_utf8_lossy(&out.stdout).into_owned())
        }
        _ => None,
    };
    if parse_locked_hint_and_lockers(None, loginctl_out.as_deref(), &[]) {
        return true;
    }

    let uid = unsafe { libc::geteuid() };
    let lockers = tokio::time::timeout(
        AWAY_LOCK_CHECK_TIMEOUT,
        tokio::task::spawn_blocking(move || detect_wayland_lockers_for_uid(uid)),
    )
    .await
    .ok()
    .and_then(std::result::Result::ok)
    .unwrap_or_default();

    parse_locked_hint_and_lockers(None, loginctl_out.as_deref(), &lockers)
}

/// Atomically appends a sanitized [`AwayAlertRecord`] to `path` (mode `0600`),
/// retaining only the newest 20 records.
pub fn record_away_alert_to_path(path: &Path, record: AwayAlertRecord) -> Result<()> {
    let _guard = AWAY_ALERTS_LOCK
        .lock()
        .unwrap_or_else(|poison| poison.into_inner());

    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }

    let mut records: Vec<AwayAlertRecord> = std::fs::read(path)
        .ok()
        .and_then(|raw| serde_json::from_slice(&raw).ok())
        .unwrap_or_default();

    records.push(AwayAlertRecord::sanitized(
        record.ts_ms,
        &record.host,
        &record.session_id,
        &record.session_label,
        &record.state,
        &record.message,
        record.away,
    ));
    if records.len() > AWAY_ALERTS_MAX_RECORDS {
        let excess = records.len() - AWAY_ALERTS_MAX_RECORDS;
        records.drain(0..excess);
    }

    let bytes = serde_json::to_vec(&records)?;
    let seq = AWAY_ALERTS_TMP_SEQ.fetch_add(1, Ordering::Relaxed);
    let tmp = path.with_extension(format!("json.tmp.{}.{seq}", std::process::id()));
    let write_res = (|| -> Result<()> {
        let mut file = std::fs::OpenOptions::new()
            .create_new(true)
            .write(true)
            .mode(0o600)
            .open(&tmp)?;
        file.write_all(&bytes)?;
        file.sync_all()?;
        std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o600))?;
        std::fs::rename(&tmp, path)?;
        Ok(())
    })();
    if write_res.is_err() {
        let _ = std::fs::remove_file(&tmp);
    }
    write_res
}

/// Validates `REX_NIRI_AWAY_NOTIFY_CMD`: must be a clean absolute path to an existing
/// executable regular file, with no whitespace, control characters, shell metacharacters,
/// or parent-directory traversal.
pub fn validate_away_notify_cmd(raw: &str) -> Result<PathBuf> {
    ensure!(!raw.is_empty(), "away notify command must not be empty");
    ensure!(
        raw.starts_with('/'),
        "away notify command must be an absolute path"
    );
    for ch in raw.chars() {
        if ch == '\0' || ch.is_control() || ch.is_whitespace() {
            bail!("away notify command contains disallowed whitespace or control characters");
        }
        if matches!(
            ch,
            ';' | '&'
                | '|'
                | '$'
                | '`'
                | '('
                | ')'
                | '<'
                | '>'
                | '*'
                | '?'
                | '['
                | ']'
                | '{'
                | '}'
                | '!'
                | '#'
                | '~'
                | '\\'
                | '\''
                | '"'
        ) {
            bail!("away notify command contains disallowed shell metacharacter");
        }
    }
    let path = PathBuf::from(raw);
    if path.components().any(|c| matches!(c, Component::ParentDir)) {
        bail!("away notify command must not contain '..'");
    }
    let meta = std::fs::metadata(&path)
        .with_context(|| format!("away notify command does not exist: {}", path.display()))?;
    ensure!(
        meta.is_file(),
        "away notify command must be a regular file: {}",
        path.display()
    );
    ensure!(
        meta.permissions().mode() & 0o111 != 0,
        "away notify command is not executable: {}",
        path.display()
    );
    Ok(path)
}

async fn run_away_notify_cmd(cmd_path: &Path, record: &AwayAlertRecord) {
    let mut cmd = Command::new(cmd_path);
    cmd.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .kill_on_drop(true)
        .env("REX_ALERT_HOST", &record.host)
        .env("REX_ALERT_SESSION_ID", &record.session_id)
        .env("REX_ALERT_SESSION_LABEL", &record.session_label)
        .env("REX_ALERT_STATE", &record.state)
        .env("REX_ALERT_MESSAGE", &record.message);
    let _ = tokio::time::timeout(AWAY_NOTIFY_CMD_TIMEOUT, cmd.status()).await;
}

fn send_desktop_notification(
    host: &str,
    session_target: &str,
    session_label: &str,
    state: &str,
    msg: &str,
) {
    let args = build_notify_send_args(host, session_label, state, msg);
    let host_owned = host.to_owned();
    let sess_owned = session_target.to_owned();
    let state_owned = state.to_owned();
    let label_owned = session_label.to_owned();
    let msg_owned = msg.to_owned();
    tokio::spawn(async move {
        if matches!(state_owned.as_str(), "blocked" | "error") {
            let away = is_desktop_locked().await;
            let record = AwayAlertRecord::sanitized(
                now_epoch_ms(),
                &host_owned,
                &sess_owned,
                &label_owned,
                &state_owned,
                &msg_owned,
                away,
            );
            let alerts_path = away_alerts_path();
            let rec_for_disk = record.clone();
            let _ = tokio::task::spawn_blocking(move || {
                record_away_alert_to_path(&alerts_path, rec_for_disk)
            })
            .await;
            if away
                && let Ok(raw_cmd) = std::env::var("REX_NIRI_AWAY_NOTIFY_CMD")
                && let Ok(cmd_path) = validate_away_notify_cmd(&raw_cmd)
            {
                let rec_for_cmd = record;
                tokio::spawn(async move {
                    run_away_notify_cmd(&cmd_path, &rec_for_cmd).await;
                });
            }
        }
        if cfg!(target_os = "macos") {
            let summary = format!("Rex [{host_owned}] {label_owned}: {state_owned}");
            let urgency = match state_owned.as_str() {
                "blocked" | "error" => "critical",
                _ => "normal",
            };
            let _ = crate::wm::send_notification(&summary, &msg_owned, urgency).await;
            return;
        }
        if detect_wm_backend() == WmBackend::None
            && std::env::var_os("WAYLAND_DISPLAY").is_none()
            && std::env::var_os("DISPLAY").is_none()
        {
            return;
        }
        let mut cmd = Command::new("notify-send");
        cmd.args(&args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .kill_on_drop(true);
        if let Ok(Ok(out)) = tokio::time::timeout(CLICKABLE_NOTIFY_TIMEOUT, cmd.output()).await
            && out.status.success()
            && String::from_utf8_lossy(&out.stdout).trim() == "focus"
            && !sess_owned.is_empty()
        {
            let _ = spawn_detached(&LaunchCommand {
                program: resolve_rex_niri_bin(),
                args: vec!["open".to_owned(), host_owned, sess_owned],
            });
        }
    });
}

#[derive(Clone)]
struct ClipboardJob {
    endpoint: RexEndpoint,
    session_id: String,
    block_id: String,
    copy_id: Option<u64>,
    inline_text: Option<String>,
    bytes: Option<u64>,
}

async fn clipboard_sync_worker(
    slot: Arc<Mutex<Option<ClipboardJob>>>,
    clipboard_state: Arc<Mutex<SharedClipboardState>>,
    continuity: Arc<ContinuityStore>,
    notify: Arc<Notify>,
    mut shutdown: watch::Receiver<bool>,
) {
    loop {
        tokio::select! {
            _ = notify.notified() => {}
            _ = shutdown.changed() => break,
        }
        loop {
            if *shutdown.borrow() {
                return;
            }
            let job = {
                let mut guard = slot.lock().await;
                guard.take()
            };
            let Some(job) = job else {
                break;
            };
            sync_clipboard_to_wayland(job, &clipboard_state, &continuity).await;
        }
    }
}

async fn sync_clipboard_to_wayland(
    job: ClipboardJob,
    clipboard_state: &Arc<Mutex<SharedClipboardState>>,
    continuity: &Arc<ContinuityStore>,
) {
    let inline_complete = job
        .inline_text
        .as_deref()
        .filter(|t| !t.is_empty())
        .is_some_and(|t| job.bytes.is_none() || job.bytes == Some(t.len() as u64));

    let mut text = if inline_complete {
        job.inline_text.unwrap_or_default()
    } else {
        let read_res = tokio::time::timeout(Duration::from_secs(5), async {
            let mut client = connect_control(
                &job.endpoint,
                ClientKind::Other,
                "rex-niri-clipboard",
                Duration::from_secs(3),
            )
            .await?;
            let res = async {
                let mut offset = 0i64;
                let mut active_id = job.copy_id;
                let mut out = String::new();
                loop {
                    let mut req = terminal::ClipboardRead::new()
                        .offset(offset)
                        .max_bytes(65_536);
                    if let Some(cid) = active_id {
                        req = req.id(cid);
                    }
                    let resp = client.call(req.on(&job.session_id, &job.block_id)).await?;
                    active_id = Some(resp.id);
                    if resp.data.is_empty() {
                        break;
                    }
                    let remaining = MAX_CLIPBOARD_BYTES.saturating_sub(out.len());
                    if remaining == 0 {
                        break;
                    }
                    if resp.data.len() > remaining {
                        let mut cut = remaining;
                        while cut > 0 && !resp.data.is_char_boundary(cut) {
                            cut -= 1;
                        }
                        out.push_str(&resp.data[..cut]);
                        break;
                    }
                    offset += resp.data.len() as i64;
                    out.push_str(&resp.data);
                    if resp.eof || out.len() >= MAX_CLIPBOARD_BYTES {
                        break;
                    }
                }
                Ok::<_, anyhow::Error>(out)
            }
            .await;
            let _ = tokio::time::timeout(Duration::from_millis(150), client.close()).await;
            res
        })
        .await;

        match read_res {
            Ok(Ok(fetched)) if !fetched.is_empty() => fetched,
            _ => job.inline_text.unwrap_or_default(),
        }
    };

    if text.is_empty() {
        return;
    }
    if text.len() > MAX_CLIPBOARD_BYTES {
        let mut cut = MAX_CLIPBOARD_BYTES;
        while cut > 0 && !text.is_char_boundary(cut) {
            cut -= 1;
        }
        text.truncate(cut);
    }

    let ts_ms = now_epoch_ms();
    {
        let mut guard = clipboard_state.lock().await;
        guard.set(text.clone(), ts_ms);
    }
    let _ = continuity.push_clipboard(&local_hostname(), "text/plain", &text, false, ts_ms);

    if detect_wm_backend() != WmBackend::None {
        let _ = copy_to_clipboard(&text).await;
    }
}

const NIRI_PRESENCE_POLL_INTERVAL: Duration = Duration::from_secs(3);
const NIRI_PRESENCE_REFRESH_INTERVAL: Duration = Duration::from_secs(120);

/// Classifies a focused Niri window into a [`DevicePresence`] for Continuity Handoff.
pub fn build_niri_presence(
    win: &NiriWindow,
    hosts: &[HostProbeResult],
    local_host: &str,
    now_ms: u64,
) -> DevicePresence {
    let app_id = win
        .app_id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let win_title = win
        .title
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());

    let mut kind = "app".to_owned();
    let mut host_out: Option<String> = None;
    let mut session_id_out: Option<String> = None;

    if let Some(aid) = app_id
        && aid.starts_with("rex.")
    {
        kind = "session".to_owned();
        'fleet: for h in hosts {
            for sess in &h.sessions {
                let cands = session_app_id_candidates(&h.name, &sess.label, &sess.id, local_host);
                if app_id_matches_candidates(aid, &cands) {
                    host_out = Some(if h.local && !local_host.is_empty() {
                        local_host.to_owned()
                    } else {
                        h.name.clone()
                    });
                    session_id_out = Some(sess.id.clone());
                    break 'fleet;
                }
            }
        }
        if host_out.is_none() {
            let mut parts = aid.split('.');
            let _prefix = parts.next();
            if let (Some(h_slug), Some(s_slug)) = (parts.next(), parts.next())
                && !h_slug.is_empty()
                && !s_slug.is_empty()
            {
                host_out = Some(if h_slug == "local" && !local_host.is_empty() {
                    local_host.to_owned()
                } else {
                    h_slug.to_owned()
                });
                session_id_out = Some(s_slug.to_owned());
            }
        }
    }

    let title = win_title.or(app_id).unwrap_or("Desktop").to_owned();

    DevicePresence {
        device_id: local_host.to_owned(),
        device_name: local_host.to_owned(),
        platform: "linux".to_owned(),
        active: true,
        kind,
        title,
        subtitle: app_id.map(str::to_owned),
        url: None,
        host: host_out,
        session_id: session_id_out,
        package_name: None,
        updated_ms: now_ms,
    }
}

async fn niri_presence_publisher_worker(
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    continuity: Arc<ContinuityStore>,
    mut shutdown: watch::Receiver<bool>,
) {
    if detect_wm_backend() != WmBackend::Niri {
        return;
    }
    let host_id = local_hostname();
    let mut last_sig: Option<(Option<String>, Option<String>)> = None;
    let mut last_published: Option<Instant> = None;
    let mut tick = tokio::time::interval(NIRI_PRESENCE_POLL_INTERVAL);
    tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);

    loop {
        tokio::select! {
            _ = shutdown.changed() => {
                if *shutdown.borrow() {
                    break;
                }
            }
            _ = tick.tick() => {
                if let Some(win) = get_focused_window(Duration::from_millis(800)).await {
                    let sig = (win.app_id.clone(), win.title.clone());
                    let should_refresh = last_sig.as_ref() != Some(&sig)
                        || last_published
                            .is_none_or(|t| t.elapsed() >= NIRI_PRESENCE_REFRESH_INTERVAL);
                    if should_refresh {
                        let hosts: Vec<HostProbeResult> = {
                            let guard = fleet_cache.lock().await;
                            guard.values().cloned().collect()
                        };
                        let now_ms = now_epoch_ms();
                        let presence = build_niri_presence(&win, &hosts, &host_id, now_ms);
                        let _ = continuity.upsert_presence(presence, now_ms);
                        last_sig = Some(sig);
                        last_published = Some(Instant::now());
                    }
                }
            }
        }
    }
}

fn content_hash_u64(text: &str) -> u64 {
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    text.hash(&mut hasher);
    hasher.finish()
}

fn should_skip_clipboard_state_line(line: &str) -> bool {
    let state = line.trim();
    state.eq_ignore_ascii_case("sensitive")
        || state.eq_ignore_ascii_case("clear")
        || state.eq_ignore_ascii_case("nil")
}

fn trim_truncated_utf8_tail(bytes: &[u8]) -> &[u8] {
    let len = bytes.len();
    if len == 0 {
        return bytes;
    }
    let mut start = len;
    while start > 0 && (len - start) < 4 && (bytes[start - 1] & 0b1100_0000) == 0b1000_0000 {
        start -= 1;
    }
    if start == 0 {
        return if len < 4 { &[] } else { bytes };
    }
    let lead = bytes[start - 1];
    let expected = if lead & 0b1000_0000 == 0 {
        1
    } else if lead & 0b1110_0000 == 0b1100_0000 {
        2
    } else if lead & 0b1111_0000 == 0b1110_0000 {
        3
    } else if lead & 0b1111_1000 == 0b1111_0000 {
        4
    } else {
        return bytes;
    };
    let available = len - (start - 1);
    if available < expected {
        &bytes[..start - 1]
    } else {
        bytes
    }
}

fn decode_bounded_clipboard_bytes(raw: &[u8], max_bytes: usize) -> Option<String> {
    if raw.is_empty() || max_bytes == 0 {
        return None;
    }
    let slice = if raw.len() > max_bytes {
        trim_truncated_utf8_tail(&raw[..max_bytes])
    } else {
        raw
    };
    if slice.is_empty() {
        return None;
    }
    let text = String::from_utf8_lossy(slice).into_owned();
    if text.is_empty() { None } else { Some(text) }
}

async fn read_wayland_clipboard_text_bounded() -> Option<String> {
    let mut cmd = Command::new("wl-paste");
    cmd.args(["--type", "text", "--no-newline"])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .kill_on_drop(true);
    let mut child = cmd.spawn().ok()?;
    let mut stdout = child.stdout.take()?;
    let mut buf = Vec::new();
    let read_res = tokio::time::timeout(Duration::from_secs(2), async {
        let mut bounded = (&mut stdout).take((MAX_CONTINUITY_CLIPBOARD_BYTES as u64) + 1);
        bounded.read_to_end(&mut buf).await
    })
    .await;
    drop(stdout);
    let _ = tokio::time::timeout(Duration::from_millis(200), child.wait()).await;
    if !matches!(read_res, Ok(Ok(_))) {
        return None;
    }
    decode_bounded_clipboard_bytes(&buf, MAX_CONTINUITY_CLIPBOARD_BYTES)
}

async fn wayland_clipboard_watcher_worker(
    clipboard_state: Arc<Mutex<SharedClipboardState>>,
    continuity: Arc<ContinuityStore>,
    mut shutdown: watch::Receiver<bool>,
) {
    if !cfg!(target_os = "linux")
        || !command_on_path("wl-paste")
        || (detect_wm_backend() == WmBackend::None && std::env::var_os("WAYLAND_DISPLAY").is_none())
    {
        return;
    }

    let local_host = local_hostname();
    let mut last_hash: Option<u64> = None;
    let mut backoff = Duration::from_secs(1);

    loop {
        if *shutdown.borrow() {
            break;
        }
        let started = Instant::now();
        let mut child = match Command::new("wl-paste")
            .args([
                "--type",
                "text",
                "--no-newline",
                "--watch",
                "sh",
                "-c",
                r#"printf "%s\n" "${CLIPBOARD_STATE:-data}""#,
            ])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .spawn()
        {
            Ok(c) => c,
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => break,
            Err(_) => {
                tokio::select! {
                    _ = shutdown.changed() => break,
                    _ = tokio::time::sleep(backoff) => {}
                }
                backoff = (backoff * 2).min(MAX_RECONNECT_BACKOFF);
                continue;
            }
        };

        let Some(stdout) = child.stdout.take() else {
            let _ = child.kill().await;
            let _ = child.wait().await;
            continue;
        };
        let mut lines = BufReader::new(stdout).lines();

        loop {
            tokio::select! {
                _ = shutdown.changed() => {
                    let _ = child.kill().await;
                    let _ = child.wait().await;
                    return;
                }
                line_res = lines.next_line() => {
                    match line_res {
                        Ok(Some(state_line)) => {
                            if should_skip_clipboard_state_line(&state_line) {
                                continue;
                            }
                            if let Some(text) = read_wayland_clipboard_text_bounded().await {
                                let h = content_hash_u64(&text);
                                if last_hash == Some(h) {
                                    continue;
                                }
                                last_hash = Some(h);
                                // Ignore echoes of text already at the top of Continuity's ring
                                // (e.g. written by remote phone clipboard or OTP auto-copy).
                                if continuity.latest_clipboard_text().as_deref() == Some(text.as_str()) {
                                    continue;
                                }
                                let ts_ms = now_epoch_ms();
                                let _ = continuity.push_clipboard(
                                    &local_host,
                                    "text/plain",
                                    &text,
                                    false,
                                    ts_ms,
                                );
                                let mut guard = clipboard_state.lock().await;
                                guard.set(text, ts_ms);
                            }
                        }
                        Ok(None) | Err(_) => break,
                    }
                }
            }
        }

        let _ = child.kill().await;
        let _ = child.wait().await;
        if started.elapsed() >= Duration::from_secs(30) {
            backoff = Duration::from_secs(1);
        }
        tokio::select! {
            _ = shutdown.changed() => break,
            _ = tokio::time::sleep(backoff) => {}
        }
        backoff = (backoff * 2).min(MAX_RECONNECT_BACKOFF);
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct MirroredNotifDiff {
    to_notify: Vec<MirroredNotification>,
    new_otps: Vec<(String, String, String)>, // (otp_code, app_label, title)
}

fn diff_mirrored_notifications(
    seen: &mut HashMap<String, (String, String, Option<String>)>,
    current: &[MirroredNotification],
) -> MirroredNotifDiff {
    let active_keys: HashSet<&str> = current.iter().map(|n| n.key.as_str()).collect();
    seen.retain(|k, _| active_keys.contains(k.as_str()));

    let mut to_notify = Vec::new();
    let mut new_otps = Vec::new();

    for n in current {
        let prev = seen.get(&n.key);
        let content_changed = match prev {
            None => true,
            Some((prev_title, prev_text, _)) => prev_title != &n.title || prev_text != &n.text,
        };
        if content_changed {
            to_notify.push(n.clone());
        }
        if let Some(ref otp) = n.otp_code {
            let prev_otp = prev.and_then(|(_, _, o)| o.as_deref());
            if prev_otp != Some(otp.as_str()) {
                new_otps.push((otp.clone(), n.app_label.clone(), n.title.clone()));
            }
        }
        seen.insert(
            n.key.clone(),
            (n.title.clone(), n.text.clone(), n.otp_code.clone()),
        );
    }

    MirroredNotifDiff {
        to_notify,
        new_otps,
    }
}

async fn send_mirrored_notify_send(summary: &str, body: &str) {
    if detect_wm_backend() == WmBackend::None
        && std::env::var_os("WAYLAND_DISPLAY").is_none()
        && std::env::var_os("DISPLAY").is_none()
        && !cfg!(target_os = "macos")
    {
        return;
    }
    if cfg!(target_os = "macos") {
        let _ = crate::wm::send_notification(summary, body, "normal").await;
        return;
    }
    let clean_summary = sanitize_ui_text(summary, 140);
    let clean_body = sanitize_ui_text(body, 280);
    let mut cmd = Command::new("notify-send");
    cmd.args(["-a", "Rex Pixel", "--", &clean_summary, &clean_body])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .kill_on_drop(true);
    let _ = tokio::time::timeout(Duration::from_secs(3), cmd.status()).await;
}

async fn mirrored_pixel_notification_alerter_worker(
    continuity: Arc<ContinuityStore>,
    mut shutdown: watch::Receiver<bool>,
) {
    let mut rx = continuity.subscribe();
    let mut seen: HashMap<String, (String, String, Option<String>)> = HashMap::new();

    loop {
        tokio::select! {
            _ = shutdown.changed() => {
                if *shutdown.borrow() {
                    break;
                }
            }
            recv = rx.recv() => {
                if matches!(recv, Err(tokio::sync::broadcast::error::RecvError::Closed)) {
                    break;
                }
                let current = continuity.notifications_for_device("comet");
                let diff = diff_mirrored_notifications(&mut seen, &current);

                for notif in diff.to_notify {
                    let label = if notif.app_label.is_empty() {
                        "Pixel"
                    } else {
                        notif.app_label.as_str()
                    };
                    let summary = if notif.title.is_empty() {
                        format!("📱 {label}")
                    } else {
                        format!("📱 {label}: {}", notif.title)
                    };
                    send_mirrored_notify_send(&summary, &notif.text).await;
                }

                for (otp, app_label, title) in diff.new_otps {
                    if detect_wm_backend() != WmBackend::None {
                        let _ = copy_to_clipboard(&otp).await;
                    }
                    let summary = format!("🔑 2FA code {otp} copied to clipboard");
                    let body = if title.is_empty() {
                        app_label
                    } else {
                        format!("{app_label}: {title}")
                    };
                    send_mirrored_notify_send(&summary, &body).await;
                }
            }
        }
    }
}

async fn noctalia_refresh_worker(notify: Arc<Notify>, mut shutdown: watch::Receiver<bool>) {
    loop {
        tokio::select! {
            _ = notify.notified() => {}
            _ = shutdown.changed() => break,
        }
        // Coalesce burst updates within NOCTALIA_DEBOUNCE.
        tokio::select! {
            _ = tokio::time::sleep(NOCTALIA_DEBOUNCE) => {}
            _ = shutdown.changed() => break,
        }
        if detect_wm_backend() == WmBackend::None {
            continue;
        }
        let _ = tokio::time::timeout(
            Duration::from_secs(2),
            Command::new("noctalia")
                .args([
                    "msg",
                    "plugin",
                    "brittonr/rex-fleet:fleet",
                    "all",
                    "refresh",
                ])
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status(),
        )
        .await;
    }
}

async fn cache_writer_worker(
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    cache_notify: Arc<Notify>,
    mut shutdown: watch::Receiver<bool>,
) {
    let cache_path = daemon_status_cache_path();
    let mut heartbeat = tokio::time::interval(CACHE_HEARTBEAT);
    heartbeat.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);

    loop {
        tokio::select! {
            _ = cache_notify.notified() => {
                tokio::select! {
                    _ = tokio::time::sleep(CACHE_DEBOUNCE) => {}
                    _ = shutdown.changed() => break,
                }
            }
            _ = heartbeat.tick() => {}
            _ = shutdown.changed() => break,
        }
        let snapshot: Vec<HostProbeResult> = {
            let guard = fleet_cache.lock().await;
            guard.values().cloned().collect()
        };
        if !snapshot.is_empty() {
            let _ = write_daemon_status_cache_with_mesh_port(
                &cache_path,
                snapshot,
                configured_port_mesh_port(),
            );
        }
    }
}

/// Declares desktop actions offered by `rex-niri daemon` and `rex-attach` (`client.url.open`, `client.niri.focus`).
pub fn daemon_keymap() -> client::Keymap {
    let open_url = client::InspectResponseAction::new("client.url.open")
        .kind("client")
        .title("Open URL")
        .description("Open an HTTP, HTTPS, mailto, or file URL on this desktop.")
        .args(json!({
            "type": "object",
            "properties": {
                "url": { "type": "string" }
            },
            "required": ["url"],
            "additionalProperties": false
        }));
    let niri_focus = client::InspectResponseAction::new("client.niri.focus")
        .kind("client")
        .title("Beam to Niri")
        .description("Focus or open this Rex session or block in Niri on the desktop.")
        .args(json!({
            "type": "object",
            "properties": {
                "host": { "type": "string" },
                "session": { "type": "string" },
                "session_id": { "type": "string" },
                "block_id": { "type": "string" }
            },
            "additionalProperties": false
        }));
    client::Keymap::new().actions([open_url, niri_focus])
}

#[derive(Clone)]
struct SharedDaemonCtx {
    notify_state: Arc<Mutex<NotifyState>>,
    noctalia_notify: Arc<Notify>,
    fuzzel_lock: Arc<Semaphore>,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    cache_notify: Arc<Notify>,
    focused_app_id: Arc<Mutex<Option<String>>>,
    focus_gen_tx: watch::Sender<u64>,
    clipboard_slot: Arc<Mutex<Option<ClipboardJob>>>,
    clipboard_state: Arc<Mutex<SharedClipboardState>>,
    clipboard_notify: Arc<Notify>,
}

async fn update_host_cache(ctx: &SharedDaemonCtx, entry: HostProbeResult) {
    {
        let mut guard = ctx.fleet_cache.lock().await;
        guard.insert(entry.name.clone(), entry);
    }
    ctx.cache_notify.notify_one();
}

async fn run_host_daemon(
    host_name: String,
    endpoints: Vec<RexEndpoint>,
    ctx: SharedDaemonCtx,
    mut shutdown: watch::Receiver<bool>,
) {
    let mut backoff = Duration::from_secs(1);
    let is_local = host_name == "local";

    loop {
        if *shutdown.borrow() {
            break;
        }
        let mut any_attempted = false;
        let mut long_lived = false;
        let mut last_err: Option<anyhow::Error> = None;

        for endpoint in &endpoints {
            if *shutdown.borrow() {
                break;
            }
            if let RexEndpoint::Unix(sock_path) = endpoint
                && !sock_path.exists()
            {
                continue;
            }
            any_attempted = true;
            let started = Instant::now();
            let session_res = run_host_session(&host_name, endpoint, &ctx, &mut shutdown).await;
            if started.elapsed() >= Duration::from_secs(30) {
                long_lived = true;
            }
            if *shutdown.borrow() {
                break;
            }
            match session_res {
                Ok(()) => break,
                Err(err) => {
                    last_err = Some(err);
                }
            }
        }

        update_host_cache(
            &ctx,
            HostProbeResult {
                name: host_name.clone(),
                host_id: None,
                local: is_local,
                reachable: false,
                sessions: Vec::new(),
                configured_remote_hosts: Vec::new(),
            },
        )
        .await;

        if *shutdown.borrow() {
            break;
        }
        if !any_attempted {
            tokio::select! {
                _ = tokio::time::sleep(Duration::from_secs(2)) => continue,
                _ = shutdown.changed() => break,
            }
        }
        if let Some(err) = last_err {
            eprintln!("rex-niri daemon [{host_name}]: {err:#}");
        }

        if long_lived {
            backoff = Duration::from_secs(1);
        } else {
            backoff = (backoff * 2).min(MAX_RECONNECT_BACKOFF);
        }
        tokio::select! {
            _ = tokio::time::sleep(backoff) => {}
            _ = shutdown.changed() => break,
        }
    }
}

struct HostSessionState {
    local: bool,
    host_id: Option<String>,
    configured_remote_hosts: Vec<String>,
    sessions: BTreeMap<String, SessionStatus>,
    /// `(session_id, block_id) -> record_id -> (state, message)`
    block_statuses: HashMap<(String, String), HashMap<String, (String, String)>>,
    /// `(session_id, block_id) -> listening TCP ports`
    block_ports: HashMap<(String, String), Vec<PortInfo>>,
    /// Live `(client_id, session_id)` attachments for verified mobile clients (`Chompy`, `Rhubarb`, etc.).
    known_mobile_sessions: HashSet<(String, String)>,
    /// Whether `known_mobile_sessions` has been seeded from the initial `client.list`.
    mobile_sessions_seeded: bool,
}

impl HostSessionState {
    fn to_probe_result(&self, host_name: &str) -> HostProbeResult {
        let mesh_port = configured_port_mesh_port();
        let mut sessions: Vec<SessionStatus> = self.sessions.values().cloned().collect();
        if let Some(mp) = mesh_port {
            for sess in &mut sessions {
                for p in &mut sess.ports {
                    p.mesh_url = Some(format_mesh_url(host_name, p.port, mp));
                }
            }
        }
        HostProbeResult {
            name: host_name.to_owned(),
            host_id: self.host_id.clone(),
            local: self.local,
            reachable: true,
            sessions,
            configured_remote_hosts: self.configured_remote_hosts.clone(),
        }
    }

    fn recompute_session_ports(&mut self, session_id: &str) {
        let Some(sess) = self.sessions.get_mut(session_id) else {
            return;
        };
        let mut all = Vec::new();
        for ((sid, _), ports) in &self.block_ports {
            if sid == session_id {
                all.extend(ports.iter().cloned());
            }
        }
        sess.ports = merge_ports(all);
    }

    fn recompute_session_status(&mut self, session_id: &str) {
        let Some(sess) = self.sessions.get_mut(session_id) else {
            return;
        };
        let mut all_states: Vec<&str> = Vec::new();
        let mut best_msg: Option<(u8, String)> = None;

        for blk in &mut sess.blocks {
            let mut blk_states: Vec<&str> = Vec::new();
            if let Some(records) = self
                .block_statuses
                .get(&(session_id.to_owned(), blk.id.clone()))
            {
                for (state, msg) in records.values() {
                    let norm = normalize_program_state(state);
                    blk_states.push(norm);
                    all_states.push(norm);
                    let prio = match norm {
                        "blocked" => 2,
                        "error" => 1,
                        _ => 0,
                    };
                    if prio > 0 && best_msg.as_ref().is_none_or(|(p, _)| prio > *p) {
                        let clean = sanitize_ui_text(msg, 120);
                        best_msg = Some((
                            prio,
                            if clean.is_empty() {
                                norm.to_owned()
                            } else {
                                clean
                            },
                        ));
                    }
                }
            }
            blk.status = highest_program_state(blk_states).to_owned();
        }
        // Also cover any block_id not yet present in `sess.blocks`.
        for ((sid, bid), records) in &self.block_statuses {
            if sid == session_id && !sess.blocks.iter().any(|b| &b.id == bid) {
                for (state, msg) in records.values() {
                    let norm = normalize_program_state(state);
                    all_states.push(norm);
                    let prio = match norm {
                        "blocked" => 2,
                        "error" => 1,
                        _ => 0,
                    };
                    if prio > 0 && best_msg.as_ref().is_none_or(|(p, _)| prio > *p) {
                        let clean = sanitize_ui_text(msg, 120);
                        best_msg = Some((
                            prio,
                            if clean.is_empty() {
                                norm.to_owned()
                            } else {
                                clean
                            },
                        ));
                    }
                }
            }
        }
        sess.status = highest_program_state(all_states).to_owned();
        sess.attention_message = best_msg.map(|(_, m)| m);
    }
}

const HOST_CONNECT_TIMEOUT: Duration = Duration::from_secs(5);
const HOST_RPC_TIMEOUT: Duration = Duration::from_secs(5);
const HOST_PROBE_TIMEOUT: Duration = Duration::from_secs(10);
const HOST_SNAPSHOT_TIMEOUT: Duration = Duration::from_secs(15);
const HOST_LIVENESS_INTERVAL: Duration = Duration::from_secs(20);
const HOST_LIVENESS_TIMEOUT: Duration = Duration::from_secs(5);

#[derive(Debug, Clone, Copy)]
struct HostSessionTiming {
    connect_timeout: Duration,
    rpc_timeout: Duration,
    probe_timeout: Duration,
    snapshot_timeout: Duration,
    liveness_interval: Duration,
    liveness_timeout: Duration,
}

impl Default for HostSessionTiming {
    fn default() -> Self {
        Self {
            connect_timeout: HOST_CONNECT_TIMEOUT,
            rpc_timeout: HOST_RPC_TIMEOUT,
            probe_timeout: HOST_PROBE_TIMEOUT,
            snapshot_timeout: HOST_SNAPSHOT_TIMEOUT,
            liveness_interval: HOST_LIVENESS_INTERVAL,
            liveness_timeout: HOST_LIVENESS_TIMEOUT,
        }
    }
}

fn is_fatal_control_error(err: &rexrs::Error) -> bool {
    matches!(
        err,
        rexrs::Error::Transport(_)
            | rexrs::Error::Closed { .. }
            | rexrs::Error::TimedOut
            | rexrs::Error::Protocol(_)
    )
}

fn should_probe_liveness(
    last_activity: Instant,
    last_activity_wall: SystemTime,
    interval: Duration,
    now_mono: Instant,
    now_wall: SystemTime,
) -> bool {
    let mono_idle = now_mono.saturating_duration_since(last_activity) >= interval;
    let wall_jumped = match now_wall.duration_since(last_activity_wall) {
        Ok(elapsed) => elapsed >= interval,
        Err(_) => true,
    };
    mono_idle || wall_jumped
}

async fn call_bounded<M: rexrs::api::Method>(
    client: &mut rexrs::AsyncRexClient<crate::endpoint::WsTransport>,
    request: M,
    timeout: Duration,
    op: &str,
) -> Result<M::Response> {
    tokio::time::timeout(timeout, client.call(request))
        .await
        .with_context(|| format!("{op} timed out after {timeout:?}"))?
        .with_context(|| format!("{op} failed"))
}

async fn call_optional_bounded<M: rexrs::api::Method>(
    client: &mut rexrs::AsyncRexClient<crate::endpoint::WsTransport>,
    request: M,
    timeout: Duration,
    op: &str,
) -> Result<Option<M::Response>> {
    match tokio::time::timeout(timeout, client.call(request)).await {
        Ok(Ok(resp)) => Ok(Some(resp)),
        Ok(Err(err)) if !is_fatal_control_error(&err) => Ok(None),
        Ok(Err(err)) => Err(err).with_context(|| format!("{op} failed")),
        Err(_) => bail!("{op} timed out after {timeout:?}"),
    }
}

async fn capture_and_persist_snapshot_bounded(
    client: &mut rexrs::AsyncRexClient<crate::endpoint::WsTransport>,
    host_name: &str,
    timeout: Duration,
    phase: &str,
) -> Result<()> {
    match tokio::time::timeout(timeout, capture_host_snapshot(client, host_name)).await {
        Ok(Ok(snap)) => {
            if !snap.sessions.is_empty()
                && save_host_snapshot(&snap).is_ok()
                && host_name == "local"
            {
                spawn_iroh_snapshot_push(snap);
            }
            Ok(())
        }
        Ok(Err(err)) => {
            if err.chain().any(|cause| {
                cause
                    .downcast_ref::<rexrs::Error>()
                    .is_some_and(is_fatal_control_error)
            }) {
                Err(err).with_context(|| format!("{phase} capture_host_snapshot failed"))
            } else {
                Ok(())
            }
        }
        Err(_) => bail!("{phase} capture_host_snapshot timed out after {timeout:?}"),
    }
}

async fn run_host_session(
    host_name: &str,
    endpoint: &RexEndpoint,
    ctx: &SharedDaemonCtx,
    shutdown: &mut watch::Receiver<bool>,
) -> Result<()> {
    run_host_session_with_timing(
        host_name,
        endpoint,
        ctx,
        shutdown,
        HostSessionTiming::default(),
    )
    .await
}

async fn run_host_session_with_timing(
    host_name: &str,
    endpoint: &RexEndpoint,
    ctx: &SharedDaemonCtx,
    shutdown: &mut watch::Receiver<bool>,
    timing: HostSessionTiming,
) -> Result<()> {
    let is_local = host_name == "local";
    let mut client = connect_control(
        endpoint,
        ClientKind::App,
        "rex-niri",
        timing.connect_timeout,
    )
    .await?;
    let attached = call_bounded(
        &mut client,
        session::AttachAll::new("all"),
        timing.rpc_timeout,
        "session.attach_all",
    )
    .await?;
    if detect_wm_backend() != WmBackend::None {
        let _ = call_optional_bounded(
            &mut client,
            daemon_keymap(),
            timing.rpc_timeout,
            "client.keymap",
        )
        .await?;
    }

    let host_id = call_optional_bounded(
        &mut client,
        server::Status::new(),
        timing.rpc_timeout,
        "server.status",
    )
    .await?
    .and_then(|st| st.host_id)
    .map(|s| s.trim().to_owned())
    .filter(|s| !s.is_empty());

    let configured_remote_hosts = if is_local {
        call_optional_bounded(
            &mut client,
            hosts::List::new(),
            timing.rpc_timeout,
            "hosts.list",
        )
        .await?
        .map(|r| r.hosts.into_iter().map(|h| h.label).collect())
        .unwrap_or_default()
    } else {
        Vec::new()
    };

    let mut state = HostSessionState {
        local: is_local,
        host_id,
        configured_remote_hosts,
        sessions: BTreeMap::new(),
        block_statuses: HashMap::new(),
        block_ports: HashMap::new(),
        known_mobile_sessions: HashSet::new(),
        mobile_sessions_seeded: false,
    };

    for s in attached.sessions {
        let label = if s.label.trim().is_empty() {
            s.session_id.clone()
        } else {
            s.label
        };
        let probe = tokio::time::timeout(
            timing.probe_timeout,
            probe_session_status(&mut client, &s.session_id),
        )
        .await
        .with_context(|| {
            format!(
                "initial probe_session_status({}) timed out after {:?}",
                s.session_id, timing.probe_timeout
            )
        })?;
        for (bid, ports) in probe.block_ports {
            state.block_ports.insert((s.session_id.clone(), bid), ports);
        }
        state.sessions.insert(
            s.session_id.clone(),
            SessionStatus {
                id: s.session_id,
                label,
                status: probe.status,
                open_in_niri: false,
                niri_window_id: None,
                blocks: probe.blocks,
                attention_message: probe.attention_message,
                ports: probe.ports,
            },
        );
    }

    update_host_cache(ctx, state.to_probe_result(host_name)).await;
    ctx.noctalia_notify.notify_one();

    capture_and_persist_snapshot_bounded(&mut client, host_name, timing.snapshot_timeout, "initial")
        .await?;

    let (reply_tx, mut reply_rx) = mpsc::unbounded_channel::<DaemonMsg>();
    let mut active_prompts: HashMap<String, oneshot::Sender<()>> = HashMap::new();
    let mut pending_session_refresh: Vec<String> = Vec::new();
    let mut pending_mobile_yield: HashSet<String> = HashSet::new();
    let mut yield_check_all = !state.sessions.is_empty();
    let mut focus_gen_rx = ctx.focus_gen_tx.subscribe();
    let mut snapshot_dirty = false;
    let mut snapshot_tick = tokio::time::interval(SNAPSHOT_INTERVAL);
    snapshot_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    snapshot_tick.tick().await;
    let mut snapshot_debounce = tokio::time::interval(Duration::from_secs(1));
    snapshot_debounce.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    let mut liveness_tick = tokio::time::interval(timing.liveness_interval);
    liveness_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    liveness_tick.tick().await;
    let mut last_activity = Instant::now();
    let mut last_activity_wall = SystemTime::now();
    let mut mobile_poll_tick = tokio::time::interval(MOBILE_CLIENT_POLL_INTERVAL);
    mobile_poll_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    mobile_poll_tick.tick().await;

    loop {
        // Dropping a partially consumed drain discards the rest of the batch,
        // including session_destroyed events queued during status probes.
        for ev in client.drain_events() {
            last_activity = Instant::now();
            last_activity_wall = SystemTime::now();
            let mut cache_dirty = false;
            if matches!(
                ev.name.as_str(),
                "session_created" | "session_destroyed" | "session_view_changed"
            ) {
                snapshot_dirty = true;
            }
            handle_daemon_event(
                host_name,
                endpoint,
                ev,
                &mut state,
                &mut active_prompts,
                &reply_tx,
                ctx,
                &mut cache_dirty,
                &mut pending_session_refresh,
                &mut pending_mobile_yield,
                &mut yield_check_all,
            )
            .await;
            if cache_dirty {
                update_host_cache(ctx, state.to_probe_result(host_name)).await;
            }
        }

        if !pending_session_refresh.is_empty() {
            let to_refresh = std::mem::take(&mut pending_session_refresh);
            for sid in to_refresh {
                let probe = tokio::time::timeout(
                    timing.probe_timeout,
                    probe_session_status(&mut client, &sid),
                )
                .await
                .with_context(|| {
                    format!(
                        "refresh probe_session_status({sid}) timed out after {:?}",
                        timing.probe_timeout
                    )
                })?;
                last_activity = Instant::now();
                last_activity_wall = SystemTime::now();
                state.block_ports.retain(|(s, _), _| s != &sid);
                for (bid, ports) in probe.block_ports {
                    state.block_ports.insert((sid.clone(), bid), ports);
                }
                if let Some(sess) = state.sessions.get_mut(&sid) {
                    sess.status = probe.status;
                    sess.attention_message = probe.attention_message;
                    sess.blocks = probe.blocks;
                    sess.ports = probe.ports;
                }
            }
            update_host_cache(ctx, state.to_probe_result(host_name)).await;
        }

        if yield_check_all || !pending_mobile_yield.is_empty() {
            let check_all = std::mem::take(&mut yield_check_all);
            let check_ids = std::mem::take(&mut pending_mobile_yield);
            reconcile_mobile_pty_yield(
                &mut client,
                host_name,
                &mut state,
                ctx,
                check_all,
                &check_ids,
            )
            .await;
        }

        tokio::select! {
            ev_res = client.next_event() => {
                let ev = ev_res?;
                last_activity = Instant::now();
                last_activity_wall = SystemTime::now();
                let mut cache_dirty = false;
                if matches!(
                    ev.name.as_str(),
                    "session_created" | "session_destroyed" | "session_view_changed"
                ) {
                    snapshot_dirty = true;
                }
                handle_daemon_event(
                    host_name,
                    endpoint,
                    ev,
                    &mut state,
                    &mut active_prompts,
                    &reply_tx,
                    ctx,
                    &mut cache_dirty,
                    &mut pending_session_refresh,
                    &mut pending_mobile_yield,
                    &mut yield_check_all,
                ).await;
                if cache_dirty {
                    update_host_cache(ctx, state.to_probe_result(host_name)).await;
                }
            }
            Ok(()) = focus_gen_rx.changed() => {
                yield_check_all = true;
            }
            _ = liveness_tick.tick() => {
                if should_probe_liveness(
                    last_activity,
                    last_activity_wall,
                    timing.liveness_interval,
                    Instant::now(),
                    SystemTime::now(),
                ) {
                    call_bounded(
                        &mut client,
                        server::Version::new(),
                        timing.liveness_timeout,
                        "liveness probe (server.version)",
                    )
                    .await?;
                    last_activity = Instant::now();
                    last_activity_wall = SystemTime::now();
                }
            }
            _ = mobile_poll_tick.tick() => {
                if !state.sessions.is_empty()
                    && (!state.known_mobile_sessions.is_empty()
                        || state.sessions.values().any(|sess| {
                            let cands = session_app_id_candidates(
                                host_name,
                                &sess.label,
                                &sess.id,
                                &local_hostname(),
                            );
                            has_live_rex_attach_for_candidates(&cands)
                        }))
                {
                    yield_check_all = true;
                }
            }
            _ = snapshot_tick.tick() => {
                snapshot_dirty = false;
                capture_and_persist_snapshot_bounded(
                    &mut client,
                    host_name,
                    timing.snapshot_timeout,
                    "periodic",
                )
                .await?;
                last_activity = Instant::now();
                last_activity_wall = SystemTime::now();
            }
            _ = snapshot_debounce.tick(), if snapshot_dirty => {
                snapshot_dirty = false;
                capture_and_persist_snapshot_bounded(
                    &mut client,
                    host_name,
                    timing.snapshot_timeout,
                    "debounced",
                )
                .await?;
                last_activity = Instant::now();
                last_activity_wall = SystemTime::now();
            }
            Some(msg) = reply_rx.recv() => {
                match msg {
                    DaemonMsg::Reply(reply) => {
                        call_optional_bounded(
                            &mut client,
                            reply,
                            timing.rpc_timeout,
                            "client.reply",
                        )
                        .await?;
                        last_activity = Instant::now();
                        last_activity_wall = SystemTime::now();
                    }
                    DaemonMsg::PromptFinished { call_id, reply } => {
                        active_prompts.remove(&call_id);
                        if let Some(reply) = reply {
                            call_optional_bounded(
                                &mut client,
                                reply,
                                timing.rpc_timeout,
                                "client.reply (prompt)",
                            )
                            .await?;
                            last_activity = Instant::now();
                            last_activity_wall = SystemTime::now();
                        }
                    }
                }
            }
            _ = shutdown.changed() => {
                let _ = tokio::time::timeout(Duration::from_millis(200), client.close()).await;
                return Ok(());
            }
        }
    }
}

fn extract_session_created_fields(payload: &Value) -> Option<(String, String)> {
    let source = payload.get("session").unwrap_or(payload);
    let id = source
        .get("session_id")
        .or_else(|| payload.get("session_id"))
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())?;
    let label = source
        .get("label")
        .or_else(|| payload.get("label"))
        .and_then(Value::as_str)
        .filter(|s| !s.trim().is_empty())
        .unwrap_or(id);
    Some((id.to_owned(), label.to_owned()))
}

async fn reconcile_mobile_pty_yield(
    client: &mut rexrs::AsyncRexClient<crate::endpoint::WsTransport>,
    host_name: &str,
    state: &mut HostSessionState,
    ctx: &SharedDaemonCtx,
    check_all: bool,
    check_ids: &HashSet<String>,
) {
    let focused_app_id = ctx.focused_app_id.lock().await.clone();
    let local_host = local_hostname();

    let mut targets: Vec<(String, String, Vec<String>)> = Vec::new();
    for sess in state.sessions.values() {
        if !check_all && !check_ids.contains(&sess.id) {
            continue;
        }
        let candidates = session_app_id_candidates(host_name, &sess.label, &sess.id, &local_host);
        if has_live_rex_attach_for_candidates(&candidates) {
            targets.push((sess.id.clone(), sess.label.clone(), candidates));
        }
    }

    let need_state_sync = !targets.is_empty()
        || !state.known_mobile_sessions.is_empty()
        || !state.mobile_sessions_seeded;
    if !need_state_sync {
        return;
    }

    let Ok(Ok(list)) = tokio::time::timeout(
        Duration::from_millis(1200),
        client.call(client::List::new()),
    )
    .await
    else {
        return;
    };

    let (next_mobile_sessions, _) =
        detect_newly_attached_mobile_sessions(&list.clients, &state.known_mobile_sessions);
    let prev_mobile_sessions = if !state.mobile_sessions_seeded {
        state.mobile_sessions_seeded = true;
        state.known_mobile_sessions = next_mobile_sessions.clone();
        next_mobile_sessions
    } else {
        std::mem::replace(&mut state.known_mobile_sessions, next_mobile_sessions)
    };

    for (sess_id, sess_label, candidates) in targets {
        let has_mobile_viewer = list
            .clients
            .iter()
            .any(|c| is_mobile_app_client(c) && c.session_ids.iter().any(|s| s == &sess_id));
        if !has_mobile_viewer {
            continue;
        }
        let Ok(Ok(view)) = tokio::time::timeout(
            Duration::from_millis(1200),
            client.call(session::View::new(&sess_id)),
        )
        .await
        else {
            continue;
        };
        let block_owners = collect_view_block_owners(&view);
        let instant_disown = should_instant_disown_on_mobile_connect(
            &list.clients,
            &sess_id,
            &prev_mobile_sessions,
            &block_owners,
        );
        let steady_yield = should_yield_pty_to_mobile(
            &list.clients,
            host_name,
            &sess_id,
            &sess_label,
            focused_app_id.as_deref(),
            &local_host,
            &block_owners,
        );
        if instant_disown || steady_yield {
            let _ = signal_session_rex_attach(&candidates, libc::SIGUSR2);
        }
    }
}

#[allow(clippy::too_many_arguments)]
async fn handle_daemon_event(
    host_name: &str,
    endpoint: &RexEndpoint,
    event: rexrs::Event,
    state: &mut HostSessionState,
    active_prompts: &mut HashMap<String, oneshot::Sender<()>>,
    reply_tx: &mpsc::UnboundedSender<DaemonMsg>,
    ctx: &SharedDaemonCtx,
    cache_dirty: &mut bool,
    pending_session_refresh: &mut Vec<String>,
    pending_mobile_yield: &mut HashSet<String>,
    yield_check_all: &mut bool,
) {
    match event.name.as_str() {
        "client_prompt_requested" => {
            if let Some(parsed) = parse_prompt_spec(host_name, &event.payload) {
                let (cancel_tx, cancel_rx) = oneshot::channel();
                active_prompts.insert(parsed.call_id.clone(), cancel_tx);
                let tx = reply_tx.clone();
                let call_id = parsed.call_id;
                let fuzzel_lock = Arc::clone(&ctx.fuzzel_lock);
                tokio::spawn(async move {
                    let result =
                        run_fuzzel_prompt(parsed.spec, parsed.timeout, cancel_rx, fuzzel_lock)
                            .await;
                    let reply = result.map(|val| client::Reply::new(call_id.clone()).result(val));
                    let _ = tx.send(DaemonMsg::PromptFinished { call_id, reply });
                });
            } else if let Some(call_id) = event.payload.get("call_id").and_then(Value::as_str) {
                let _ = reply_tx.send(DaemonMsg::Reply(client::Reply::new(call_id).error(
                    client::ReplyError::new("not_supported", "unsupported prompt"),
                )));
            }
        }
        "client_prompt_ended" => {
            if let Some(call_id) = event.payload.get("call_id").and_then(Value::as_str)
                && let Some(cancel) = active_prompts.remove(call_id)
            {
                let _ = cancel.send(());
            }
        }
        "client_perform_requested" => {
            let host = host_name.to_owned();
            let ep = endpoint.clone();
            let payload = event.payload;
            let tx = reply_tx.clone();
            let fuzzel_lock = Arc::clone(&ctx.fuzzel_lock);
            tokio::spawn(async move {
                if let Some(reply) =
                    handle_perform_payload_for_host(&host, &payload, Some(&fuzzel_lock), Some(&ep))
                        .await
                {
                    let _ = tx.send(DaemonMsg::Reply(reply));
                }
            });
        }
        "client_call_requested" => {
            if let Some(reply) = unsupported_call_reply(&event.payload) {
                let _ = reply_tx.send(DaemonMsg::Reply(reply));
            }
        }
        "session_created" => {
            if let Some((id, label)) = extract_session_created_fields(&event.payload) {
                state.sessions.insert(
                    id.clone(),
                    SessionStatus {
                        id: id.clone(),
                        label,
                        status: "idle".to_owned(),
                        open_in_niri: false,
                        niri_window_id: None,
                        blocks: Vec::new(),
                        attention_message: None,
                        ports: Vec::new(),
                    },
                );
                if !pending_session_refresh.iter().any(|s| s == &id) {
                    pending_session_refresh.push(id);
                }
                *cache_dirty = true;
                ctx.noctalia_notify.notify_one();
            }
        }
        "session_label_changed" => {
            if let Some(id) = event
                .session_id
                .as_deref()
                .or_else(|| event.payload.get("session_id").and_then(Value::as_str))
            {
                let label = event
                    .payload
                    .get("label")
                    .and_then(Value::as_str)
                    .filter(|s| !s.trim().is_empty())
                    .unwrap_or(id)
                    .to_owned();
                if let Some(sess) = state.sessions.get_mut(id) {
                    sess.label = label;
                }
                *cache_dirty = true;
                ctx.noctalia_notify.notify_one();
            }
        }
        "session_destroyed" => {
            if let Some(id) = event
                .session_id
                .as_deref()
                .or_else(|| event.payload.get("session_id").and_then(Value::as_str))
            {
                state.sessions.remove(id);
                state.block_statuses.retain(|(sid, _), _| sid != id);
                state.block_ports.retain(|(sid, _), _| sid != id);
                {
                    let mut guard = ctx.notify_state.lock().await;
                    guard.remove_session(host_name, id);
                }
                *cache_dirty = true;
                ctx.noctalia_notify.notify_one();
            }
        }
        "client_joined"
        | "client_changed"
        | "client_left"
        | "client_connected"
        | "client_attached"
        | "block_owner_changed" => {
            match classify_client_event_mobile_yield(
                &event.name,
                event.session_id.as_deref(),
                &event.payload,
            ) {
                MobileYieldTrigger::None => {}
                MobileYieldTrigger::All => {
                    *yield_check_all = true;
                }
                MobileYieldTrigger::Sessions(sids) => {
                    for sid in sids {
                        pending_mobile_yield.insert(sid);
                    }
                }
            }
        }
        "block_created" | "block_closed" | "session_view_changed" => {
            if let Some(sid) = event
                .session_id
                .as_deref()
                .or_else(|| event.payload.get("session_id").and_then(Value::as_str))
            {
                if event.name == "session_view_changed" {
                    pending_mobile_yield.insert(sid.to_owned());
                }
                if event.name == "block_closed"
                    && let Some(bid) = event.payload.get("block_id").and_then(Value::as_str)
                {
                    state
                        .block_statuses
                        .remove(&(sid.to_owned(), bid.to_owned()));
                    state.block_ports.remove(&(sid.to_owned(), bid.to_owned()));
                    state.recompute_session_ports(sid);
                }
                if !pending_session_refresh.iter().any(|s| s == sid) {
                    pending_session_refresh.push(sid.to_owned());
                }
                *cache_dirty = true;
                ctx.noctalia_notify.notify_one();
            }
        }
        "block_event" => {
            if event.payload.get("creator_name").and_then(Value::as_str)
                != Some("com.superlogical.terminal")
            {
                return;
            }
            let ev_name = event
                .payload
                .get("name")
                .and_then(Value::as_str)
                .unwrap_or("");
            let sess_id = event.session_id.as_deref().unwrap_or("");
            let block_id = event
                .payload
                .get("block_id")
                .and_then(Value::as_str)
                .unwrap_or("");
            let body = &event.payload["payload"];

            match ev_name {
                "title_changed" => {
                    if let Some(sess) = state.sessions.get_mut(sess_id)
                        && let Some(blk) = sess.blocks.iter_mut().find(|b| b.id == block_id)
                    {
                        blk.title = body
                            .get("title")
                            .and_then(Value::as_str)
                            .map(|t| sanitize_ui_text(t, 80))
                            .unwrap_or_default();
                        *cache_dirty = true;
                    }
                }
                "ports_changed" => {
                    if !sess_id.is_empty()
                        && !block_id.is_empty()
                        && let Ok(resp) =
                            serde_json::from_value::<terminal::PortsResponse>(body.clone())
                    {
                        let ports = extract_ports_from_response(&resp);
                        state
                            .block_ports
                            .insert((sess_id.to_owned(), block_id.to_owned()), ports);
                        state.recompute_session_ports(sess_id);
                        *cache_dirty = true;
                        ctx.noctalia_notify.notify_one();
                    }
                }
                "clipboard_written" => {
                    let sync_enabled =
                        std::env::var("REX_NIRI_CLIPBOARD_SYNC").ok().as_deref() != Some("0");
                    if sync_enabled && !sess_id.is_empty() && !block_id.is_empty() {
                        let copy_id = body.get("id").and_then(Value::as_u64);
                        let bytes = body.get("bytes").and_then(Value::as_u64);
                        let inline_text =
                            body.get("text").and_then(Value::as_str).map(str::to_owned);
                        let is_empty = bytes == Some(0)
                            || (inline_text.as_deref() == Some("") && copy_id.is_none());
                        if !is_empty {
                            let job = ClipboardJob {
                                endpoint: endpoint.clone(),
                                session_id: sess_id.to_owned(),
                                block_id: block_id.to_owned(),
                                copy_id,
                                inline_text,
                                bytes,
                            };
                            {
                                let mut guard = ctx.clipboard_slot.lock().await;
                                *guard = Some(job);
                            }
                            ctx.clipboard_notify.notify_one();
                        }
                    }
                }
                "program_status_changed" => {
                    let rec = &body["record"];
                    let rec_id = body
                        .get("id")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_owned();
                    let st = normalize_program_state(
                        rec.get("state").and_then(Value::as_str).unwrap_or(""),
                    );
                    let msg = rec
                        .get("msg")
                        .and_then(Value::as_str)
                        .or_else(|| rec.get("title").and_then(Value::as_str))
                        .or_else(|| rec.get("effective_app").and_then(Value::as_str))
                        .or_else(|| rec.get("app").and_then(Value::as_str))
                        .unwrap_or("");

                    if !sess_id.is_empty() && !block_id.is_empty() {
                        state
                            .block_statuses
                            .entry((sess_id.to_owned(), block_id.to_owned()))
                            .or_default()
                            .insert(rec_id, (st.to_owned(), msg.to_owned()));
                        state.recompute_session_status(sess_id);
                        *cache_dirty = true;
                    }

                    let (sess_label, effective_state, effective_msg) =
                        match state.sessions.get(sess_id) {
                            Some(s) => (
                                s.label.as_str(),
                                s.status.as_str(),
                                s.attention_message.as_deref().unwrap_or(msg),
                            ),
                            None => (
                                if sess_id.is_empty() {
                                    "unknown"
                                } else {
                                    sess_id
                                },
                                st,
                                msg,
                            ),
                        };
                    let session_target = if sess_id.is_empty() {
                        sess_label
                    } else {
                        sess_id
                    };

                    let should_notify = {
                        let mut guard = ctx.notify_state.lock().await;
                        guard.should_notify(host_name, sess_id, effective_state, Instant::now())
                    };
                    if should_notify {
                        let focused = ctx.focused_app_id.lock().await.clone();
                        let suppressed = is_session_focused(
                            focused.as_deref(),
                            host_name,
                            sess_label,
                            sess_id,
                            &local_hostname(),
                        );
                        if !suppressed {
                            send_desktop_notification(
                                host_name,
                                session_target,
                                sess_label,
                                effective_state,
                                effective_msg,
                            );
                        }
                    }
                    ctx.noctalia_notify.notify_one();
                }
                "program_status_removed" => {
                    if !sess_id.is_empty()
                        && !block_id.is_empty()
                        && let Some(records) = state
                            .block_statuses
                            .get_mut(&(sess_id.to_owned(), block_id.to_owned()))
                    {
                        if let Some(ids) = body.get("ids").and_then(Value::as_array) {
                            for id in ids.iter().filter_map(Value::as_str) {
                                records.remove(id);
                            }
                        } else {
                            records.clear();
                        }
                        state.recompute_session_status(sess_id);
                        if let Some(sess) = state.sessions.get(sess_id) {
                            let mut guard = ctx.notify_state.lock().await;
                            let _ = guard.should_notify(
                                host_name,
                                sess_id,
                                &sess.status,
                                Instant::now(),
                            );
                        }
                        *cache_dirty = true;
                    }
                    ctx.noctalia_notify.notify_one();
                }
                _ => {}
            }
        }
        _ => {}
    }
}

static IROH_PUSH_INFLIGHT: LazyLock<std::sync::Mutex<HashSet<String>>> =
    LazyLock::new(|| std::sync::Mutex::new(HashSet::new()));

struct InFlightPushGuard {
    host: String,
}

impl InFlightPushGuard {
    fn try_acquire(host: &str) -> Option<Self> {
        let mut guard = IROH_PUSH_INFLIGHT
            .lock()
            .unwrap_or_else(|poison| poison.into_inner());
        if guard.insert(host.to_owned()) {
            Some(Self {
                host: host.to_owned(),
            })
        } else {
            None
        }
    }
}

impl Drop for InFlightPushGuard {
    fn drop(&mut self) {
        let mut guard = IROH_PUSH_INFLIGHT
            .lock()
            .unwrap_or_else(|poison| poison.into_inner());
        guard.remove(&self.host);
    }
}

fn spawn_iroh_snapshot_push(snap: HostSnapshot) {
    if !iroh_sync_enabled() || snap.sessions.is_empty() {
        return;
    }
    let Some(inflight) = InFlightPushGuard::try_acquire(&snap.host) else {
        return;
    };
    let group = iroh_sync_group();
    tokio::spawn(async move {
        let _guard = inflight;
        let _ = push_snapshot_via_iroh(&snap, &group).await;
    });
}

async fn iroh_sync_pull_worker(mut shutdown: watch::Receiver<bool>) {
    let mut tick = tokio::time::interval(IROH_PULL_INTERVAL);
    tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    loop {
        tokio::select! {
            _ = tick.tick() => {
                if iroh_sync_enabled() {
                    let group = iroh_sync_group();
                    let _ = pull_state_via_iroh(&group, None).await;
                }
            }
            _ = shutdown.changed() => return,
        }
    }
}

/// Runs the `rex-niri daemon` event supervisor across local and fleet Rex sockets.
pub async fn run_daemon() -> Result<()> {
    let (focus_gen_tx, _focus_gen_rx) = watch::channel(0u64);
    let ctx = SharedDaemonCtx {
        notify_state: Arc::new(Mutex::new(NotifyState::new())),
        noctalia_notify: Arc::new(Notify::new()),
        fuzzel_lock: Arc::new(Semaphore::new(1)),
        fleet_cache: Arc::new(Mutex::new(BTreeMap::new())),
        cache_notify: Arc::new(Notify::new()),
        focused_app_id: Arc::new(Mutex::new(None)),
        focus_gen_tx: focus_gen_tx.clone(),
        clipboard_slot: Arc::new(Mutex::new(None)),
        clipboard_state: Arc::new(Mutex::new(SharedClipboardState::default())),
        clipboard_notify: Arc::new(Notify::new()),
    };
    let continuity = Arc::new(ContinuityStore::new());
    let (global_tx, global_rx) = watch::channel(false);

    let refresh_handle = tokio::spawn(noctalia_refresh_worker(
        Arc::clone(&ctx.noctalia_notify),
        global_rx.clone(),
    ));
    let cache_handle = tokio::spawn(cache_writer_worker(
        Arc::clone(&ctx.fleet_cache),
        Arc::clone(&ctx.cache_notify),
        global_rx.clone(),
    ));
    let clipboard_handle = tokio::spawn(clipboard_sync_worker(
        Arc::clone(&ctx.clipboard_slot),
        Arc::clone(&ctx.clipboard_state),
        Arc::clone(&continuity),
        Arc::clone(&ctx.clipboard_notify),
        global_rx.clone(),
    ));
    let niri_presence_handle = tokio::spawn(niri_presence_publisher_worker(
        Arc::clone(&ctx.fleet_cache),
        Arc::clone(&continuity),
        global_rx.clone(),
    ));
    let wayland_clip_handle = tokio::spawn(wayland_clipboard_watcher_worker(
        Arc::clone(&ctx.clipboard_state),
        Arc::clone(&continuity),
        global_rx.clone(),
    ));
    let pixel_notif_handle = tokio::spawn(mirrored_pixel_notification_alerter_worker(
        Arc::clone(&continuity),
        global_rx.clone(),
    ));
    let iroh_pull_handle = tokio::spawn(iroh_sync_pull_worker(global_rx.clone()));
    let (focus_tx, mut focus_rx) = mpsc::unbounded_channel::<Option<String>>();
    let focus_handle = match detect_wm_backend() {
        WmBackend::Niri => Some(tokio::spawn(run_niri_focus_watcher(
            Arc::clone(&ctx.focused_app_id),
            focus_tx,
            global_rx.clone(),
        ))),
        WmBackend::OmniWm => Some(tokio::spawn(run_omniwm_focus_watcher(
            Arc::clone(&ctx.focused_app_id),
            focus_tx,
            global_rx.clone(),
        ))),
        WmBackend::None => {
            drop(focus_tx);
            None
        }
    };

    let port_mesh_handle = configured_port_mesh_port().map(|mesh_port| {
        let cache = Arc::clone(&ctx.fleet_cache);
        let clip_state = Arc::clone(&ctx.clipboard_state);
        let cont = Arc::clone(&continuity);
        let rx = global_rx.clone();
        tokio::spawn(async move {
            if let Err(err) =
                run_port_mesh_with_continuity(mesh_port, cache, clip_state, cont, rx).await
            {
                eprintln!("rex-niri port-mesh: {err:#}");
            }
        })
    });

    struct HostDaemonWorker {
        endpoints: Vec<RexEndpoint>,
        stop_tx: watch::Sender<bool>,
        handle: tokio::task::JoinHandle<()>,
    }

    let mut workers: HashMap<String, HostDaemonWorker> = HashMap::new();

    let mut sigterm = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())?;
    let mut sigint = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::interrupt())?;
    let mut scan_tick = tokio::time::interval(SOCKET_SCAN_INTERVAL);
    scan_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);

    loop {
        tokio::select! {
            _ = scan_tick.tick() => {
                let mut desired: BTreeMap<String, Vec<RexEndpoint>> = BTreeMap::new();
                let mut local_eps = vec![RexEndpoint::Unix(local_socket_path())];
                if let Ok(env_ep) = std::env::var(rexrs::endpoint::SERVER_ENV)
                    && !env_ep.trim().is_empty()
                    && let Ok(parsed) = RexEndpoint::parse(&env_ep)
                    && !local_eps.contains(&parsed)
                {
                    local_eps.push(parsed);
                }
                desired.insert("local".to_owned(), local_eps);

                let hostname = local_hostname();
                for (host, eps) in
                    discover_remote_fleet_endpoints(&fleet_dir(), &hostname, Duration::from_secs(2))
                        .await
                {
                    desired.insert(host, eps);
                }

                let existing: Vec<String> = workers.keys().cloned().collect();
                for name in existing {
                    let keep = desired
                        .get(&name)
                        .is_some_and(|eps| workers.get(&name).is_some_and(|w| &w.endpoints == eps));
                    if !keep && let Some(worker) = workers.remove(&name) {
                        let _ = worker.stop_tx.send(true);
                        let _ = worker.handle.await;
                        let mut guard = ctx.fleet_cache.lock().await;
                        guard.remove(&name);
                        ctx.cache_notify.notify_one();
                    }
                }

                for (name, eps) in desired {
                    if let std::collections::hash_map::Entry::Vacant(entry) = workers.entry(name) {
                        let (stop_tx, stop_rx) = watch::channel(false);
                        let handle = tokio::spawn(run_host_daemon(
                            entry.key().clone(),
                            eps.clone(),
                            ctx.clone(),
                            stop_rx,
                        ));
                        entry.insert(HostDaemonWorker {
                            endpoints: eps,
                            stop_tx,
                            handle,
                        });
                    }
                }
            }
            Some(next_focus) = focus_rx.recv(), if focus_handle.is_some() => {
                if let Some(app_id) = next_focus
                    && app_id.starts_with("rex.")
                    && !signal_app_id(&app_id, libc::SIGUSR1)
                {
                    let _ = signal_session_rex_attach(&[app_id], libc::SIGUSR1);
                }
                let next_gen = focus_gen_tx.borrow().wrapping_add(1);
                let _ = focus_gen_tx.send(next_gen);
            }
            _ = sigterm.recv() => break,
            _ = sigint.recv() => break,
        }
    }

    let _ = global_tx.send(true);
    drop(global_rx);
    for (_, worker) in workers.drain() {
        let _ = worker.stop_tx.send(true);
        let _ = worker.handle.await;
    }
    if let Some(handle) = port_mesh_handle {
        let _ = handle.await;
    }
    if let Some(handle) = focus_handle {
        let _ = handle.await;
    }
    let _ = clipboard_handle.await;
    let _ = niri_presence_handle.await;
    let _ = wayland_clip_handle.await;
    let _ = pixel_notif_handle.await;
    let _ = iroh_pull_handle.await;
    let _ = refresh_handle.await;
    let _ = cache_handle.await;
    let _ = std::fs::remove_file(daemon_status_cache_path());
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_input_and_pick_prompts_safely_with_host_attribution() {
        let input = json!({
            "call_id": "c1",
            "timeout_ms": 99_999_999u64,
            "prompt": {
                "kind": "input",
                "title": "Branch\x1b[31m name\n",
                "placeholder": "feat/...",
                "value": "main"
            }
        });
        let parsed = parse_prompt_spec("instantfill-vm", &input).unwrap();
        assert_eq!(parsed.call_id, "c1");
        assert_eq!(parsed.timeout, Duration::from_millis(MAX_PROMPT_TIMEOUT_MS));
        assert!(matches!(
            parsed.spec,
            PromptSpec::Input { ref title, .. } if title == "[instantfill-vm] Branch[31m name"
        ));

        let pick = json!({
            "call_id": "c2",
            "timeout_ms": 200,
            "prompt": {
                "kind": "pick",
                "title": "Choose target",
                "allow_other": false,
                "items": [
                    { "id": "item-1", "title": "aspen1", "subtitle": "NixOS", "detail": "up" },
                    { "id": "raw\nline2\x00icon\x1ffoo" }
                ]
            }
        });
        let parsed_pick = parse_prompt_spec("local", &pick).unwrap();
        assert_eq!(
            parsed_pick.timeout,
            Duration::from_millis(MIN_PROMPT_TIMEOUT_MS)
        );
        match parsed_pick.spec {
            PromptSpec::Pick { title, items, .. } => {
                assert_eq!(title, "[local] Choose target");
                assert_eq!(items.len(), 2);
                assert_eq!(items[0].id, "item-1");
                assert_eq!(items[0].display, "aspen1 — NixOS [up]");
                // Opaque id preserved while display fallback is sanitized (single line, no NUL).
                assert_eq!(items[1].id, "raw\nline2\x00icon\x1ffoo");
                assert_eq!(items[1].display, "raw line2iconfoo");
            }
            _ => panic!("expected pick"),
        }
    }

    #[test]
    fn notify_send_separates_options_with_double_dash() {
        let args = build_notify_send_args("local", "redox", "blocked", "-u fake-flag");
        assert!(args.contains(&"--wait".to_owned()));
        assert!(args.contains(&"--action=focus=Jump".to_owned()));
        let dd_pos = args.iter().position(|a| a == "--").unwrap();
        assert_eq!(args[dd_pos + 1], "Rex [local] redox: blocked");
        assert_eq!(args[dd_pos + 2], "-u fake-flag");
    }

    #[test]
    fn session_focus_matching_covers_session_and_block_app_ids() {
        assert!(is_session_focused(
            Some("rex.local.redox"),
            "local",
            "redox",
            "session:1",
            "britton-desktop"
        ));
        assert!(is_session_focused(
            Some("rex.britton-desktop.redox.a3f9f5ff"),
            "local",
            "redox",
            "session:1",
            "britton-desktop"
        ));
        assert!(!is_session_focused(
            Some("rex.local.redox2"),
            "local",
            "redox",
            "session:1",
            "britton-desktop"
        ));
        assert!(!is_session_focused(
            Some("firefox"),
            "local",
            "redox",
            "session:1",
            "britton-desktop"
        ));
    }

    #[test]
    fn daemon_keymap_and_niri_focus_command_validation() {
        let km = daemon_keymap();
        let km_json = serde_json::to_value(&km).unwrap();
        let actions = km_json["actions"].as_array().unwrap();
        assert!(actions.iter().any(|a| a["name"] == "client.url.open"));
        assert!(actions.iter().any(|a| a["name"] == "client.niri.focus"));

        let missing = json!({
            "call_id": "f1",
            "action": "client.niri.focus",
            "args": {}
        });
        let reply = handle_perform_payload(&missing).unwrap();
        assert_eq!(reply.error.unwrap().code, "bad_request");

        let cmd = build_niri_focus_command(
            "aspen1",
            &json!({"session_id": "session:1", "block_id": "block:2"}),
            &json!({}),
        )
        .unwrap();
        assert_eq!(
            cmd.args,
            vec![
                "open",
                "aspen1",
                "session:1",
                "--existing-only",
                "--block",
                "block:2"
            ]
        );
    }

    #[tokio::test]
    async fn niri_focus_gates_untrusted_host_and_rejects_fabricated_session() {
        use futures_util::{SinkExt, StreamExt};
        use tokio_tungstenite::tungstenite::Message;

        // 1. Untrusted remote host (not in REX_NIRI_ALLOW_REMOTE_OPEN) with no fuzzel approval -> refused.
        let untrusted = json!({
            "call_id": "f-untrusted",
            "action": "client.niri.focus",
            "args": { "session_id": "session:1" }
        });
        let reply = handle_perform_payload_for_host("untrusted-box", &untrusted, None, None)
            .await
            .unwrap();
        assert_eq!(reply.error.unwrap().code, "refused");

        // 2. Local host with fabricated session_id against a live mock control server -> not_found.
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let srv = tokio::spawn(async move {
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
                    "client": { "id": "client:1", "reconnect_token": "tok" },
                    "api_revision": 31,
                    "api_server_revision": 31
                })
                .to_string(),
            ))
            .await
            .unwrap();

            while let Some(Ok(Message::Text(txt))) = ws.next().await {
                let req: Value = serde_json::from_str(txt.as_str()).unwrap();
                let id = req["id"].as_str().unwrap();
                if req["method"] == "session.list" {
                    ws.send(Message::text(
                        json!({
                            "type": "response",
                            "id": id,
                            "seq": 1,
                            "payload": { "sessions": [{ "session_id": "session:real", "label": "real" }] }
                        })
                        .to_string(),
                    ))
                    .await
                    .unwrap();
                } else if req["method"] == "session.view" {
                    ws.send(Message::text(
                        json!({
                            "type": "response",
                            "id": id,
                            "seq": 1,
                            "payload": { "revision": 1, "windows": [] }
                        })
                        .to_string(),
                    ))
                    .await
                    .unwrap();
                }
            }
        });

        let ep = RexEndpoint::parse(&format!("ws://{addr}")).unwrap();
        let fabricated = json!({
            "call_id": "f-missing",
            "action": "client.niri.focus",
            "args": { "session_id": "session:fabricated" }
        });
        let reply = handle_perform_payload_for_host("local", &fabricated, None, Some(&ep))
            .await
            .unwrap();
        assert_eq!(reply.error.unwrap().code, "not_found");
        srv.abort();
    }

    #[test]
    fn perform_rejects_disallowed_urls_and_unsupported_calls() {
        let bad = json!({
            "call_id": "p1",
            "action": "client.url.open",
            "args": { "url": "file:///etc/shadow" }
        });
        let reply = handle_perform_payload(&bad).unwrap();
        assert_eq!(reply.error.unwrap().code, "refused");

        let unknown = json!({
            "call_id": "p2",
            "action": "client.tab.new",
            "args": {}
        });
        let reply = handle_perform_payload(&unknown).unwrap();
        assert_eq!(reply.error.unwrap().code, "not_supported");

        let call_req = json!({ "call_id": "call-1", "method": "session.list" });
        let reply = unsupported_call_reply(&call_req).unwrap();
        assert_eq!(reply.call_id, "call-1");
        assert_eq!(reply.error.unwrap().code, "not_supported");
    }

    #[test]
    fn notify_limiter_deduplicates_rate_limits_and_prunes() {
        let mut limiter = NotifyState::new();
        let t0 = Instant::now();
        assert!(limiter.should_notify("local", "s1", "blocked", t0));
        // Repeated same state doesn't re-notify.
        assert!(!limiter.should_notify("local", "s1", "blocked", t0 + Duration::from_secs(5)));
        // Transition to working then back to blocked within cooldown is suppressed.
        assert!(!limiter.should_notify("local", "s1", "working", t0 + Duration::from_secs(6)));
        assert!(!limiter.should_notify("local", "s1", "blocked", t0 + Duration::from_secs(10)));
        // After cooldown elapses, a fresh transition to blocked fires again.
        assert!(!limiter.should_notify("local", "s1", "working", t0 + Duration::from_secs(31)));
        assert!(limiter.should_notify("local", "s1", "blocked", t0 + Duration::from_secs(35)));
        // Pruning clears state so a recreated session starts clean.
        limiter.remove_session("local", "s1");
        assert!(limiter.last_state.is_empty());
        assert!(limiter.last_sent.is_empty());
    }

    #[test]
    fn extracts_nested_and_flat_session_created_payloads() {
        let nested = json!({
            "session": {
                "session_id": "session:01a252b6-590a-7013-a355-a7b395eadf56",
                "label": "e2e-ev-check"
            }
        });
        assert_eq!(
            extract_session_created_fields(&nested),
            Some((
                "session:01a252b6-590a-7013-a355-a7b395eadf56".to_owned(),
                "e2e-ev-check".to_owned()
            ))
        );

        let flat = json!({
            "session_id": "session:flat",
            "label": "  "
        });
        assert_eq!(
            extract_session_created_fields(&flat),
            Some(("session:flat".to_owned(), "session:flat".to_owned()))
        );
    }

    #[test]
    fn niri_focus_supports_host_and_session_beam_args() {
        let km = serde_json::to_value(daemon_keymap()).unwrap();
        let focus_action = km["actions"]
            .as_array()
            .unwrap()
            .iter()
            .find(|a| a["name"] == "client.niri.focus")
            .unwrap();
        let props = focus_action["args"]["properties"].as_object().unwrap();
        assert!(props.contains_key("host"));
        assert!(props.contains_key("session"));
        assert!(props.contains_key("session_id"));
        assert!(props.contains_key("block_id"));

        // Beam from remote origin host onto local daemon.
        let cmd = build_niri_focus_command(
            "local",
            &json!({}),
            &json!({ "host": "remote-workstation", "session": "dev" }),
        )
        .unwrap();
        assert_eq!(
            cmd.args,
            vec!["open", "remote-workstation", "dev", "--existing-only"]
        );

        // Beam from remote Rex server where origin sent host="local".
        let cmd2 = build_niri_focus_command(
            "aspen1",
            &json!({}),
            &json!({ "host": "local", "session": "session:9" }),
        )
        .unwrap();
        assert_eq!(
            cmd2.args,
            vec!["open", "aspen1", "session:9", "--existing-only"]
        );
    }

    #[test]
    fn mobile_app_pty_yield_decision_matrix() {
        let rex_niri = client::Client {
            client_id: "c-daemon".to_owned(),
            info: Some(client::Info {
                kind: Some("app".to_owned()),
                name: Some("rex-niri".to_owned()),
                ..Default::default()
            }),
            session_ids: vec!["session:1".to_owned()],
            ..Default::default()
        };
        let rex_attach = client::Client {
            client_id: "c-attach".to_owned(),
            info: Some(client::Info {
                kind: Some("cli".to_owned()),
                name: Some("rex-attach".to_owned()),
                ..Default::default()
            }),
            session_ids: vec!["session:1".to_owned()],
            ..Default::default()
        };
        let rhubarb = client::Client {
            client_id: "c-rhubarb".to_owned(),
            info: Some(client::Info {
                kind: Some("app".to_owned()),
                name: Some("Rhubarb".to_owned()),
                platform: Some("android".to_owned()),
                ..Default::default()
            }),
            session_ids: vec!["session:1".to_owned()],
            ..Default::default()
        };
        let rhubarb_lost = client::Client {
            connection_state: Some("lost".to_owned()),
            ..rhubarb.clone()
        };

        let owners_attach = vec![Some("c-attach".to_owned())];
        let owners_mobile = vec![Some("c-rhubarb".to_owned())];
        let owners_none = vec![None];

        // 1. Mobile app connected + Niri unfocused + rex-attach owns block -> yield!
        assert!(should_yield_pty_to_mobile(
            &[rex_niri.clone(), rex_attach.clone(), rhubarb.clone()],
            "local",
            "session:1",
            "redox",
            Some("firefox"),
            "aspen3",
            &owners_attach,
        ));
        assert!(should_yield_pty_to_mobile(
            &[rex_attach.clone(), rhubarb.clone()],
            "local",
            "session:1",
            "redox",
            None,
            "aspen3",
            &owners_attach,
        ));

        // 2. Corresponding Niri window IS focused -> keep desktop ownership!
        assert!(!should_yield_pty_to_mobile(
            &[rex_attach.clone(), rhubarb.clone()],
            "local",
            "session:1",
            "redox",
            Some("rex.local.redox"),
            "aspen3",
            &owners_attach,
        ));
        assert!(!should_yield_pty_to_mobile(
            &[rex_attach.clone(), rhubarb.clone()],
            "local",
            "session:1",
            "redox",
            Some("rex.aspen3.redox.a3f9f5ff"),
            "aspen3",
            &owners_attach,
        ));

        // 3. Lost mobile app or only rex-niri daemon -> do not yield.
        assert!(!should_yield_pty_to_mobile(
            &[rex_niri.clone(), rex_attach.clone(), rhubarb_lost],
            "local",
            "session:1",
            "redox",
            None,
            "aspen3",
            &owners_attach,
        ));
        assert!(!should_yield_pty_to_mobile(
            &[rex_niri, rex_attach.clone()],
            "local",
            "session:1",
            "redox",
            None,
            "aspen3",
            &owners_attach,
        ));

        // 4. Already owned by mobile app or unowned -> no redundant SIGUSR2.
        assert!(!should_yield_pty_to_mobile(
            &[rex_attach.clone(), rhubarb.clone()],
            "local",
            "session:1",
            "redox",
            None,
            "aspen3",
            &owners_mobile,
        ));
        assert!(!should_yield_pty_to_mobile(
            &[rex_attach, rhubarb],
            "local",
            "session:1",
            "redox",
            None,
            "aspen3",
            &owners_none,
        ));
    }

    #[test]
    fn away_force_env_locked_hint_and_lockers_decision_matrix() {
        assert_eq!(parse_away_force_env(Some("1")), Some(true));
        assert_eq!(parse_away_force_env(Some("true")), Some(true));
        assert_eq!(parse_away_force_env(Some(" TRUE ")), Some(true));
        assert_eq!(parse_away_force_env(Some("0")), Some(false));
        assert_eq!(parse_away_force_env(Some("false")), Some(false));
        assert_eq!(parse_away_force_env(Some(" False\n")), Some(false));
        assert_eq!(parse_away_force_env(Some("")), None);
        assert_eq!(parse_away_force_env(Some("maybe")), None);
        assert_eq!(parse_away_force_env(None), None);

        assert!(parse_locked_hint("yes"));
        assert!(parse_locked_hint("yes\n"));
        assert!(parse_locked_hint(" YES "));
        assert!(!parse_locked_hint("no"));
        assert!(!parse_locked_hint(""));
        assert!(!parse_locked_hint("1"));

        // Env force overrides both loginctl and Wayland lockers.
        assert!(parse_locked_hint_and_lockers(Some("1"), Some("no"), &[]));
        assert!(!parse_locked_hint_and_lockers(
            Some("0"),
            Some("yes"),
            &["swaylock".to_owned()]
        ));

        // Loginctl LockedHint=yes triggers away mode.
        assert!(parse_locked_hint_and_lockers(None, Some("yes\n"), &[]));
        assert!(!parse_locked_hint_and_lockers(None, Some("no\n"), &[]));

        // Running Wayland screen lockers trigger away mode.
        for locker in ["swaylock", "hyprlock", "gtklock", "waylock"] {
            assert!(parse_locked_hint_and_lockers(
                None,
                Some("no"),
                &[locker.to_owned()]
            ));
        }
        assert!(parse_locked_hint_and_lockers(
            None,
            None,
            &["/run/current-system/sw/bin/hyprlock".to_owned()]
        ));
        assert!(!parse_locked_hint_and_lockers(
            None,
            Some("no"),
            &["firefox".to_owned(), "niri".to_owned()]
        ));
    }

    #[test]
    fn validate_away_notify_cmd_enforces_strict_executable_path() {
        let dir = tempfile::tempdir().unwrap();
        let valid_script = dir.path().join("rex-away-push");
        std::fs::write(&valid_script, "#!/bin/sh\nexit 0\n").unwrap();
        std::fs::set_permissions(&valid_script, std::fs::Permissions::from_mode(0o755)).unwrap();

        let non_exec = dir.path().join("not-exec");
        std::fs::write(&non_exec, "plain file").unwrap();
        std::fs::set_permissions(&non_exec, std::fs::Permissions::from_mode(0o644)).unwrap();

        let ok = validate_away_notify_cmd(valid_script.to_str().unwrap()).unwrap();
        assert_eq!(ok, valid_script);

        // Reject relative paths, whitespace, shell metachars, control chars, traversal, dirs, missing, non-exec.
        let valid_str = valid_script.to_str().unwrap();
        let rejected = [
            "".to_owned(),
            "rex-away-push".to_owned(),
            "./rex-away-push".to_owned(),
            format!("{valid_str} --flag"),
            format!(" {valid_str}"),
            format!("{valid_str};id"),
            format!("{valid_str}|cat"),
            format!("{valid_str}$(id)"),
            format!("{valid_str}\n"),
            format!("{valid_str}\0"),
            format!("{}/../rex-away-push", dir.path().display()),
            dir.path().to_str().unwrap().to_owned(),
            dir.path()
                .join("does-not-exist")
                .to_str()
                .unwrap()
                .to_owned(),
            non_exec.to_str().unwrap().to_owned(),
        ];
        for bad in rejected {
            assert!(
                validate_away_notify_cmd(&bad).is_err(),
                "expected validate_away_notify_cmd to reject {bad:?}"
            );
        }
    }

    #[test]
    fn record_away_alert_caps_ring_buffer_at_20_with_atomic_0600_write() {
        let dir = tempfile::tempdir().unwrap();
        let alerts_path = dir.path().join("rex-niri-alerts.json");

        // Recover gracefully from corrupt pre-existing file.
        std::fs::write(&alerts_path, b"{not-valid-json").unwrap();

        for i in 0..25u64 {
            let rec = AwayAlertRecord {
                ts_ms: 1_700_000_000_000 + i,
                host: "aspen1".to_owned(),
                session_id: format!("session:{i}"),
                session_label: format!("build-{i}\n\x1b[31m"),
                state: if i % 2 == 0 {
                    "blocked".to_owned()
                } else {
                    "error".to_owned()
                },
                message: format!("alert #{i}\x00line"),
                away: i % 3 == 0,
            };
            record_away_alert_to_path(&alerts_path, rec).unwrap();
        }

        let meta = std::fs::metadata(&alerts_path).unwrap();
        assert_eq!(meta.permissions().mode() & 0o777, 0o600);

        // No leftover temp files in directory.
        let entries: Vec<_> = std::fs::read_dir(dir.path())
            .unwrap()
            .flatten()
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        assert_eq!(entries, vec!["rex-niri-alerts.json".to_owned()]);

        let raw = std::fs::read(&alerts_path).unwrap();
        let stored: Vec<AwayAlertRecord> = serde_json::from_slice(&raw).unwrap();
        assert_eq!(stored.len(), AWAY_ALERTS_MAX_RECORDS);
        assert_eq!(stored[0].ts_ms, 1_700_000_000_005);
        assert_eq!(stored[0].session_id, "session:5");
        assert_eq!(stored[19].ts_ms, 1_700_000_000_024);
        assert_eq!(stored[19].session_id, "session:24");
        assert_eq!(stored[19].session_label, "build-24 [31m");
        assert_eq!(stored[19].message, "alert #24line");
        assert!(stored[19].away);
    }

    #[test]
    fn build_niri_presence_classifies_apps_and_rex_sessions() {
        let hosts = vec![HostProbeResult {
            name: "aspen1".to_owned(),
            host_id: None,
            local: false,
            reachable: true,
            sessions: vec![SessionStatus {
                id: "session:42".to_owned(),
                label: "onix-core".to_owned(),
                status: "working".to_owned(),
                open_in_niri: true,
                niri_window_id: Some(7),
                blocks: Vec::new(),
                attention_message: None,
                ports: Vec::new(),
            }],
            configured_remote_hosts: Vec::new(),
        }];

        let rex_win = NiriWindow {
            id: 7,
            app_id: Some("rex.aspen1.onix-core".to_owned()),
            title: Some("cargo test".to_owned()),
            is_focused: true,
        };
        let p_sess = build_niri_presence(&rex_win, &hosts, "britton-desktop", 12345);
        assert_eq!(p_sess.device_id, "britton-desktop");
        assert_eq!(p_sess.platform, "linux");
        assert_eq!(p_sess.kind, "session");
        assert_eq!(p_sess.host.as_deref(), Some("aspen1"));
        assert_eq!(p_sess.session_id.as_deref(), Some("session:42"));
        assert_eq!(p_sess.subtitle.as_deref(), Some("rex.aspen1.onix-core"));

        let app_win = NiriWindow {
            id: 8,
            app_id: Some("firefox".to_owned()),
            title: Some("GitHub".to_owned()),
            is_focused: true,
        };
        let p_app = build_niri_presence(&app_win, &hosts, "britton-desktop", 12346);
        assert_eq!(p_app.kind, "app");
        assert_eq!(p_app.title, "GitHub");
        assert_eq!(p_app.subtitle.as_deref(), Some("firefox"));
        assert!(p_app.host.is_none());
        assert!(p_app.session_id.is_none());
    }

    #[test]
    fn diff_mirrored_notifications_dedups_and_detects_updates_and_otps() {
        let mut seen = HashMap::new();
        let n1 = MirroredNotification {
            key: "k1".to_owned(),
            device_id: "comet".to_owned(),
            package_name: "com.msg".to_owned(),
            app_label: "Messages".to_owned(),
            title: "Bank".to_owned(),
            text: "Code 123456".to_owned(),
            otp_code: Some("123456".to_owned()),
            can_reply: true,
            ts_ms: 100,
        };

        let d1 = diff_mirrored_notifications(&mut seen, std::slice::from_ref(&n1));
        assert_eq!(d1.to_notify.len(), 1);
        assert_eq!(d1.new_otps.len(), 1);
        assert_eq!(d1.new_otps[0].0, "123456");

        // Same notification again produces no duplicate alerts or OTP copies.
        let d2 = diff_mirrored_notifications(&mut seen, std::slice::from_ref(&n1));
        assert!(d2.to_notify.is_empty());
        assert!(d2.new_otps.is_empty());

        // Updated message text triggers notification again, without re-triggering unchanged OTP.
        let mut n1_updated = n1.clone();
        n1_updated.text = "Second message".to_owned();
        let d3 = diff_mirrored_notifications(&mut seen, std::slice::from_ref(&n1_updated));
        assert_eq!(d3.to_notify.len(), 1);
        assert!(d3.new_otps.is_empty());
    }

    #[test]
    fn wayland_clipboard_truncation_preserves_utf8_boundaries_and_skips_sensitive_states() {
        assert!(should_skip_clipboard_state_line("sensitive"));
        assert!(should_skip_clipboard_state_line(" SENSITIVE\n"));
        assert!(should_skip_clipboard_state_line("clear"));
        assert!(should_skip_clipboard_state_line("nil"));
        assert!(!should_skip_clipboard_state_line("data"));
        assert!(!should_skip_clipboard_state_line(""));

        // 4-byte emoji `🦀` (F0 9F A6 80): cutting at 1, 2, or 3 bytes into the next emoji must
        // never emit U+FFFD replacement characters and must match exact char boundaries.
        let crabs = "🦀".repeat(5); // 20 bytes
        for cap in [5usize, 6, 7] {
            let decoded = decode_bounded_clipboard_bytes(crabs.as_bytes(), cap).unwrap();
            assert_eq!(decoded, "🦀", "cap={cap}");
            assert!(!decoded.contains('\u{FFFD}'));
        }
        assert_eq!(
            decode_bounded_clipboard_bytes(crabs.as_bytes(), 8).unwrap(),
            "🦀🦀"
        );

        // 2-byte `é` (C3 A9) and 3-byte `€` (E2 82 AC) boundary checks.
        let mixed = "aé€🦀"; // 1 + 2 + 3 + 4 = 10 bytes
        assert_eq!(
            decode_bounded_clipboard_bytes(mixed.as_bytes(), 2).unwrap(),
            "a"
        );
        assert_eq!(
            decode_bounded_clipboard_bytes(mixed.as_bytes(), 3).unwrap(),
            "aé"
        );
        assert_eq!(
            decode_bounded_clipboard_bytes(mixed.as_bytes(), 5).unwrap(),
            "aé"
        );
        assert_eq!(
            decode_bounded_clipboard_bytes(mixed.as_bytes(), 6).unwrap(),
            "aé€"
        );
        assert_eq!(
            decode_bounded_clipboard_bytes(mixed.as_bytes(), 9).unwrap(),
            "aé€"
        );
        assert_eq!(
            decode_bounded_clipboard_bytes(mixed.as_bytes(), 10).unwrap(),
            "aé€🦀"
        );

        // At 128 KiB limit with multi-byte payload, decoded output contains no U+FFFD and <= 128 KiB.
        let huge = format!("x{}", "🦀".repeat(40_000));
        let clipped =
            decode_bounded_clipboard_bytes(huge.as_bytes(), MAX_CONTINUITY_CLIPBOARD_BYTES)
                .unwrap();
        assert!(clipped.len() <= MAX_CONTINUITY_CLIPBOARD_BYTES);
        assert!(!clipped.contains('\u{FFFD}'));
        assert!(huge.starts_with(&clipped));
    }

    fn test_daemon_ctx() -> SharedDaemonCtx {
        let (focus_gen_tx, _) = watch::channel(0u64);
        SharedDaemonCtx {
            notify_state: Arc::new(Mutex::new(NotifyState::new())),
            noctalia_notify: Arc::new(Notify::new()),
            fuzzel_lock: Arc::new(Semaphore::new(1)),
            fleet_cache: Arc::new(Mutex::new(BTreeMap::new())),
            cache_notify: Arc::new(Notify::new()),
            focused_app_id: Arc::new(Mutex::new(None)),
            focus_gen_tx,
            clipboard_slot: Arc::new(Mutex::new(None)),
            clipboard_state: Arc::new(Mutex::new(SharedClipboardState::default())),
            clipboard_notify: Arc::new(Notify::new()),
        }
    }

    #[test]
    fn should_probe_liveness_triggers_on_monotonic_idle_and_wall_clock_jumps() {
        let interval = Duration::from_secs(20);
        let mono0 = Instant::now();
        let wall0 = SystemTime::UNIX_EPOCH + Duration::from_secs(1_700_000_000);

        // Fresh activity on both clocks: no probe needed.
        assert!(!should_probe_liveness(
            mono0,
            wall0,
            interval,
            mono0 + Duration::from_secs(5),
            wall0 + Duration::from_secs(5),
        ));

        // Monotonic clock idle >= interval: probe.
        assert!(should_probe_liveness(
            mono0,
            wall0,
            interval,
            mono0 + Duration::from_secs(20),
            wall0 + Duration::from_secs(5),
        ));

        // Sleep/wake scenario: macOS monotonic clock barely moved while wall clock jumped.
        assert!(should_probe_liveness(
            mono0,
            wall0,
            interval,
            mono0 + Duration::from_secs(2),
            wall0 + Duration::from_secs(600),
        ));

        // Wall clock stepped backwards: probe defensively.
        assert!(should_probe_liveness(
            mono0,
            wall0,
            interval,
            mono0 + Duration::from_secs(1),
            wall0 - Duration::from_secs(5),
        ));
    }

    async fn accept_control_ws(
        listener: &tokio::net::TcpListener,
    ) -> tokio_tungstenite::WebSocketStream<tokio::net::TcpStream> {
        use futures_util::{SinkExt, StreamExt};
        use tokio_tungstenite::tungstenite::Message;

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
                "client": { "id": "client:1", "reconnect_token": "tok" },
                "api_revision": 31,
                "api_server_revision": 31
            })
            .to_string(),
        ))
        .await
        .unwrap();
        ws
    }

    #[tokio::test]
    async fn run_host_session_times_out_when_attach_all_stalls() {
        use futures_util::StreamExt;

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let (hold_tx, hold_rx) = oneshot::channel::<()>();

        let srv = tokio::spawn(async move {
            let mut ws = accept_control_ws(&listener).await;
            // Read session.attach_all and never reply while holding TCP open.
            let _req = ws.next().await;
            let _ = hold_rx.await;
        });

        let ep = RexEndpoint::parse(&format!("ws://{addr}")).unwrap();
        let ctx = test_daemon_ctx();
        let (_shutdown_tx, mut shutdown_rx) = watch::channel(false);
        let timing = HostSessionTiming {
            connect_timeout: Duration::from_secs(2),
            rpc_timeout: Duration::from_millis(120),
            probe_timeout: Duration::from_millis(150),
            snapshot_timeout: Duration::from_millis(150),
            liveness_interval: Duration::from_millis(100),
            liveness_timeout: Duration::from_millis(100),
        };

        let res = tokio::time::timeout(
            Duration::from_secs(2),
            run_host_session_with_timing("aspen3", &ep, &ctx, &mut shutdown_rx, timing),
        )
        .await
        .expect("run_host_session must not hang on stalled attach_all");

        let err_text = format!("{:#}", res.expect_err("stalled attach_all must fail"));
        assert!(
            err_text.contains("session.attach_all timed out"),
            "unexpected error: {err_text}"
        );
        let _ = hold_tx.send(());
        let _ = srv.await;
    }

    #[tokio::test]
    async fn run_host_session_detects_silent_half_open_socket_via_liveness_probe() {
        use futures_util::{SinkExt, StreamExt};
        use tokio_tungstenite::tungstenite::Message;

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let (hold_tx, hold_rx) = oneshot::channel::<()>();

        let srv = tokio::spawn(async move {
            let mut ws = accept_control_ws(&listener).await;
            while let Some(Ok(Message::Text(txt))) = ws.next().await {
                let req: Value = serde_json::from_str(txt.as_str()).unwrap();
                let id = req["id"].as_str().unwrap();
                let method = req["method"].as_str().unwrap();
                let payload = match method {
                    "session.attach_all" => json!({ "sessions": [] }),
                    "client.keymap" => {
                        serde_json::to_value(client::KeymapResponse::default()).unwrap()
                    }
                    "server.status" => {
                        serde_json::to_value(server::StatusResponse::default()).unwrap()
                    }
                    "session.list" => json!({ "sessions": [] }),
                    "server.version" => {
                        // Simulate a half-open socket after sleep: hold TCP open silently.
                        let _ = hold_rx.await;
                        return;
                    }
                    _ => json!({}),
                };
                ws.send(Message::text(
                    json!({
                        "type": "response",
                        "id": id,
                        "seq": 1,
                        "payload": payload
                    })
                    .to_string(),
                ))
                .await
                .unwrap();
            }
        });

        let ep = RexEndpoint::parse(&format!("ws://{addr}")).unwrap();
        let ctx = test_daemon_ctx();
        let (_shutdown_tx, mut shutdown_rx) = watch::channel(false);
        let timing = HostSessionTiming {
            connect_timeout: Duration::from_secs(2),
            rpc_timeout: Duration::from_millis(500),
            probe_timeout: Duration::from_millis(500),
            snapshot_timeout: Duration::from_millis(500),
            liveness_interval: Duration::from_millis(80),
            liveness_timeout: Duration::from_millis(120),
        };

        let res = tokio::time::timeout(
            Duration::from_secs(3),
            run_host_session_with_timing("aspen3", &ep, &ctx, &mut shutdown_rx, timing),
        )
        .await
        .expect("run_host_session must detect silent half-open socket");

        // Confirm host had completed init and marked reachable before the silent stall.
        {
            let cache = ctx.fleet_cache.lock().await;
            assert!(
                cache.get("aspen3").is_some_and(|h| h.reachable),
                "host should have reached healthy state before liveness stall"
            );
        }

        let err_text = format!("{:#}", res.expect_err("silent socket must trigger error"));
        assert!(
            err_text.contains("liveness probe"),
            "unexpected error: {err_text}"
        );
        let _ = hold_tx.send(());
        let _ = srv.await;
    }

    #[tokio::test]
    async fn run_host_session_stays_alive_when_liveness_probe_succeeds() {
        use futures_util::{SinkExt, StreamExt};
        use tokio_tungstenite::tungstenite::Message;

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let probes = Arc::new(AtomicU64::new(0));
        let probes_srv = Arc::clone(&probes);
        let (two_probes_tx, two_probes_rx) = oneshot::channel::<()>();

        let srv = tokio::spawn(async move {
            let mut ws = accept_control_ws(&listener).await;
            let mut notify = Some(two_probes_tx);
            while let Some(Ok(Message::Text(txt))) = ws.next().await {
                let req: Value = serde_json::from_str(txt.as_str()).unwrap();
                let id = req["id"].as_str().unwrap();
                let method = req["method"].as_str().unwrap();
                let payload = match method {
                    "session.attach_all" => json!({ "sessions": [] }),
                    "client.keymap" => {
                        serde_json::to_value(client::KeymapResponse::default()).unwrap()
                    }
                    "server.status" => {
                        serde_json::to_value(server::StatusResponse::default()).unwrap()
                    }
                    "session.list" => json!({ "sessions": [] }),
                    "server.version" => {
                        let count = probes_srv.fetch_add(1, Ordering::SeqCst) + 1;
                        if count >= 2
                            && let Some(tx) = notify.take()
                        {
                            let _ = tx.send(());
                        }
                        json!({
                            "rex_version": "1.0.1",
                            "platform": "linux_amd64",
                            "dirty": false
                        })
                    }
                    _ => json!({}),
                };
                if ws
                    .send(Message::text(
                        json!({
                            "type": "response",
                            "id": id,
                            "seq": 1,
                            "payload": payload
                        })
                        .to_string(),
                    ))
                    .await
                    .is_err()
                {
                    break;
                }
            }
        });

        let ep = RexEndpoint::parse(&format!("ws://{addr}")).unwrap();
        let ctx = test_daemon_ctx();
        let (shutdown_tx, mut shutdown_rx) = watch::channel(false);
        let timing = HostSessionTiming {
            connect_timeout: Duration::from_secs(2),
            rpc_timeout: Duration::from_millis(500),
            probe_timeout: Duration::from_millis(500),
            snapshot_timeout: Duration::from_millis(500),
            liveness_interval: Duration::from_millis(60),
            liveness_timeout: Duration::from_millis(300),
        };

        let task = tokio::spawn(async move {
            run_host_session_with_timing("aspen3", &ep, &ctx, &mut shutdown_rx, timing).await
        });

        tokio::time::timeout(Duration::from_secs(3), two_probes_rx)
            .await
            .expect("expected >= 2 successful liveness probes")
            .unwrap();
        let _ = shutdown_tx.send(true);
        let res = tokio::time::timeout(Duration::from_secs(2), task)
            .await
            .expect("session should exit cleanly on shutdown")
            .unwrap();
        assert!(res.is_ok(), "healthy session should exit Ok: {res:?}");
        assert!(probes.load(Ordering::SeqCst) >= 2);
        let _ = srv.await;
    }

    #[test]
    fn instant_mobile_connect_disown_guards_mobile_vs_desktop_and_cli_clients() {
        let mk_client = |id: &str,
                         kind: Option<&str>,
                         name: Option<&str>,
                         platform: Option<&str>,
                         sids: &[&str]| {
            client::Client {
                client_id: id.to_owned(),
                info: Some(client::Info {
                    kind: kind.map(str::to_owned),
                    name: name.map(str::to_owned),
                    platform: platform.map(str::to_owned),
                    ..Default::default()
                }),
                session_ids: sids.iter().map(|s| (*s).to_owned()).collect(),
                ..Default::default()
            }
        };

        let chompy = mk_client(
            "c-chompy",
            Some("app"),
            Some("Chompy"),
            Some("android"),
            &["session:1"],
        );
        let rhubarb = mk_client(
            "c-rhubarb",
            Some("app"),
            Some("Rhubarb"),
            Some("android"),
            &["session:1"],
        );
        let ios_app = mk_client(
            "c-ios",
            Some("other"),
            Some("Rex"),
            Some("ios"),
            &["session:1"],
        );
        let rex_niri = mk_client(
            "c-daemon",
            Some("app"),
            Some("rex-niri"),
            Some("linux"),
            &["session:1"],
        );
        let rex_attach = mk_client(
            "c-attach",
            Some("cli"),
            Some("rex-attach"),
            Some("linux"),
            &["session:1"],
        );
        let rex_cli = mk_client(
            "c-cli",
            Some("cli"),
            Some("rex"),
            Some("linux"),
            &["session:1"],
        );
        let desktop_app = mk_client(
            "c-desktop",
            Some("app"),
            Some("Ghostty"),
            Some("macos"),
            &["session:1"],
        );

        // Positive: Chompy, Rhubarb, iOS/Android verified as mobile clients.
        assert!(is_mobile_app_client(&chompy));
        assert!(is_mobile_app_client(&rhubarb));
        assert!(is_mobile_app_client(&ios_app));

        // Negative: rex-niri, rex-attach, rex CLI, and desktop apps are NEVER classified as mobile.
        assert!(!is_mobile_app_client(&rex_niri));
        assert!(!is_mobile_app_client(&rex_attach));
        assert!(!is_mobile_app_client(&rex_cli));
        assert!(!is_mobile_app_client(&desktop_app));

        let owners_attach = vec![Some("c-attach".to_owned())];
        let owners_chompy = vec![Some("c-chompy".to_owned())];
        let empty_prev: HashSet<(String, String)> = HashSet::new();

        // Fresh Chompy/Rhubarb connect triggers instant disown while rex-attach owns the block.
        assert!(should_instant_disown_on_mobile_connect(
            &[rex_niri.clone(), rex_attach.clone(), chompy.clone()],
            "session:1",
            &empty_prev,
            &owners_attach,
        ));
        assert!(should_instant_disown_on_mobile_connect(
            &[rex_attach.clone(), rhubarb.clone()],
            "session:1",
            &empty_prev,
            &owners_attach,
        ));

        // Desktop/CLI clients connecting NEVER trigger instant disown.
        assert!(!should_instant_disown_on_mobile_connect(
            &[
                rex_niri.clone(),
                rex_attach.clone(),
                rex_cli.clone(),
                desktop_app.clone()
            ],
            "session:1",
            &empty_prev,
            &owners_attach,
        ));

        // Once Chompy is already tracked in `prev_mobile_sessions`, steady-state does not re-fire
        // instant disown (so returning to desktop focus lets desktop keep ownership).
        let (tracked, newly) = detect_newly_attached_mobile_sessions(
            &[rex_attach.clone(), chompy.clone()],
            &empty_prev,
        );
        assert!(newly.contains("session:1"));
        assert!(!should_instant_disown_on_mobile_connect(
            &[rex_attach.clone(), chompy.clone()],
            "session:1",
            &tracked,
            &owners_attach,
        ));

        // Already owned by Chompy -> no redundant disown.
        assert!(!should_instant_disown_on_mobile_connect(
            &[rex_attach.clone(), chompy.clone()],
            "session:1",
            &empty_prev,
            &owners_chompy,
        ));

        // After Chompy disconnects (`client_left`) and reconnects later, instant disown fires again.
        let (after_leave, _) =
            detect_newly_attached_mobile_sessions(std::slice::from_ref(&rex_attach), &tracked);
        assert!(after_leave.is_empty());
        assert!(should_instant_disown_on_mobile_connect(
            &[rex_attach, chompy],
            "session:1",
            &after_leave,
            &owners_attach,
        ));
    }

    #[test]
    fn classify_client_event_mobile_yield_filters_desktop_and_cli_clients() {
        assert_eq!(
            classify_client_event_mobile_yield(
                "client_joined",
                None,
                &json!({
                    "client": {
                        "info": { "kind": "app", "name": "Chompy", "platform": "android" },
                        "session_ids": ["session:1"]
                    }
                })
            ),
            MobileYieldTrigger::Sessions(vec!["session:1".to_owned()])
        );
        assert_eq!(
            classify_client_event_mobile_yield(
                "client_changed",
                None,
                &json!({
                    "client": {
                        "info": { "kind": "app", "name": "Rhubarb", "platform": "android" },
                        "session_ids": []
                    }
                })
            ),
            MobileYieldTrigger::All
        );
        // Desktop / CLI clients must NOT trigger yield.
        for (name, kind) in [
            ("rex-niri", "app"),
            ("rex-attach", "cli"),
            ("rex", "cli"),
            ("Ghostty", "app"),
        ] {
            assert_eq!(
                classify_client_event_mobile_yield(
                    "client_joined",
                    None,
                    &json!({
                        "client": {
                            "info": { "kind": kind, "name": name, "platform": "linux" },
                            "session_ids": ["session:1"]
                        }
                    })
                ),
                MobileYieldTrigger::None,
                "expected no mobile yield trigger for {name}"
            );
            assert_eq!(
                classify_client_event_mobile_yield(
                    "client_connected",
                    Some("session:1"),
                    &json!({
                        "client": {
                            "info": { "kind": kind, "name": name, "platform": "linux" }
                        }
                    })
                ),
                MobileYieldTrigger::None,
                "expected no mobile yield trigger on client_connected for {name}"
            );
        }
        // Bare client_connected / session_view_changed without client metadata queues that session.
        assert_eq!(
            classify_client_event_mobile_yield("client_connected", Some("session:7"), &json!({})),
            MobileYieldTrigger::Sessions(vec!["session:7".to_owned()])
        );
        assert_eq!(
            classify_client_event_mobile_yield("client_connected", None, &json!({})),
            MobileYieldTrigger::All
        );
        assert_eq!(
            classify_client_event_mobile_yield("client_left", None, &json!({})),
            MobileYieldTrigger::All
        );
    }
}
