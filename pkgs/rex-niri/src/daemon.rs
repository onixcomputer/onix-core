//! Desktop integration daemon (`rex-niri daemon`): serialized fuzzel prompts with
//! origin attribution, trust-gated URL opening, rate-limited OSC 7501 desktop
//! notifications, live daemon-cached fleet status, and Noctalia widget refresh triggers.

use std::collections::{BTreeMap, HashMap};
use std::path::PathBuf;
use std::process::Stdio;
use std::sync::Arc;
use std::time::{Duration, Instant};

use anyhow::Result;
use rexrs::ClientKind;
use rexrs::api::{client, hosts, session};
use serde_json::{Value, json};
use tokio::io::AsyncWriteExt;
use tokio::process::Command;
use tokio::sync::{Mutex, Notify, Semaphore, mpsc, oneshot, watch};

use crate::endpoint::{
    RexEndpoint, connect_control, daemon_status_cache_path, fleet_dir, list_fleet_sockets,
    local_hostname, local_socket_path,
};
use crate::status::{
    HostProbeResult, SessionStatus, probe_session_status, write_daemon_status_cache,
};
use crate::terminal_launcher::{LaunchCommand, spawn_detached};
use crate::validate::{
    highest_program_state, is_remote_open_allowed, normalize_program_state, sanitize_ui_text,
    validate_open_url,
};

const SOCKET_SCAN_INTERVAL: Duration = Duration::from_secs(5);
const MAX_RECONNECT_BACKOFF: Duration = Duration::from_secs(30);
const NOTIFY_COOLDOWN: Duration = Duration::from_secs(30);
const NOCTALIA_DEBOUNCE: Duration = Duration::from_millis(400);
const CACHE_DEBOUNCE: Duration = Duration::from_millis(150);
const CACHE_HEARTBEAT: Duration = Duration::from_secs(20);
const DEFAULT_PROMPT_TIMEOUT_MS: u64 = 60_000;
const MIN_PROMPT_TIMEOUT_MS: u64 = 1_000;
const MAX_PROMPT_TIMEOUT_MS: u64 = 3_600_000;
const REMOTE_OPEN_CONFIRM_TIMEOUT: Duration = Duration::from_secs(20);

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
        _ => Some(client::Reply::new(call_id).error(client::ReplyError::new(
            "not_supported",
            format!("action {action:?} is not supported by rex-niri"),
        ))),
    }
}

fn spawn_xdg_open(call_id: &str, safe_url: String) -> Option<client::Reply> {
    let cmd = LaunchCommand {
        program: "xdg-open".to_owned(),
        args: vec![safe_url],
    };
    match spawn_detached(&cmd) {
        Ok(()) => Some(client::Reply::new(call_id).result(Value::Null)),
        Err(err) => Some(client::Reply::new(call_id).error(client::ReplyError::new(
            "internal",
            format!("xdg-open failed: {err}"),
        ))),
    }
}

/// Evaluates `client_perform_requested` with host-aware trust enforcement:
/// - `local` and hosts listed in `REX_NIRI_ALLOW_REMOTE_OPEN` open immediately.
/// - Other remote hosts require an interactive `fuzzel` confirmation showing `[<host>]` and URL.
pub async fn handle_perform_payload_for_host(
    host_name: &str,
    payload: &Value,
    fuzzel_lock: Option<&Arc<Semaphore>>,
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
                let confirmed = confirm_remote_url_open(host_name, &safe_url, fuzzel_lock).await;
                if !confirmed {
                    return Some(client::Reply::new(call_id).error(client::ReplyError::new(
                        "refused",
                        format!("declined opening remote URL from {host_name}"),
                    )));
                }
            }
            spawn_xdg_open(call_id, safe_url)
        }
        _ => Some(client::Reply::new(call_id).error(client::ReplyError::new(
            "not_supported",
            format!("action {action:?} is not supported by rex-niri"),
        ))),
    }
}

async fn confirm_remote_url_open(
    host_name: &str,
    safe_url: &str,
    fuzzel_lock: Option<&Arc<Semaphore>>,
) -> bool {
    let (_permit, _unused) = match fuzzel_lock {
        Some(sem) => match tokio::time::timeout(REMOTE_OPEN_CONFIRM_TIMEOUT, sem.acquire()).await {
            Ok(Ok(p)) => (Some(p), ()),
            _ => return false,
        },
        None => (None, ()),
    };

    let host_clean = sanitize_ui_text(host_name, 32);
    let url_display = sanitize_ui_text(safe_url, 140);
    let mut cmd = Command::new("fuzzel");
    cmd.args([
        "--dmenu",
        "--index",
        "--only-match",
        &format!("--prompt=[{host_clean}] Open URL? "),
    ])
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .stderr(Stdio::null())
    .kill_on_drop(true);

    let Ok(mut child) = cmd.spawn() else {
        return false;
    };
    let stdin_writer = child.stdin.take().map(|mut stdin| {
        let input = format!("Open {url_display}\nCancel\n");
        tokio::spawn(async move {
            let _ = stdin.write_all(input.as_bytes()).await;
            let _ = stdin.shutdown().await;
        })
    });

    let approved = match tokio::time::timeout(REMOTE_OPEN_CONFIRM_TIMEOUT, child.wait_with_output())
        .await
    {
        Ok(Ok(out)) if out.status.success() => String::from_utf8_lossy(&out.stdout).trim() == "0",
        _ => false,
    };
    if let Some(handle) = stdin_writer {
        handle.abort();
    }
    approved
}

/// Launches `fuzzel --dmenu` for a prompt, serialized by `fuzzel_lock`, enforcing `timeout` and `cancel`.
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

    match spec {
        PromptSpec::Input {
            title,
            placeholder,
            value,
        } => {
            let mut cmd = Command::new("fuzzel");
            cmd.arg("--dmenu").arg(format!("--prompt-only={title}: "));
            if let Some(ph) = placeholder {
                cmd.arg(format!("--placeholder={ph}"));
            }
            if let Some(val) = value {
                cmd.arg(format!("--search={val}"));
            }
            cmd.stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::null())
                .kill_on_drop(true);

            let Ok(child) = cmd.spawn() else {
                return Some(json!({ "cancelled": true }));
            };
            tokio::select! {
                _ = &mut cancel => None,
                _ = tokio::time::sleep_until(deadline) => None,
                res = child.wait_with_output() => {
                    match res {
                        Ok(out) if out.status.success() => {
                            let text = String::from_utf8_lossy(&out.stdout)
                                .trim_end_matches(['\r', '\n'])
                                .to_owned();
                            Some(json!({ "text": text }))
                        }
                        _ => Some(json!({ "cancelled": true })),
                    }
                }
            }
        }
        PromptSpec::Pick {
            title,
            allow_other,
            items,
        } => {
            let mut cmd = Command::new("fuzzel");
            cmd.arg("--dmenu").arg(format!("--prompt={title}: "));
            if !allow_other {
                cmd.arg("--index").arg("--only-match");
            }
            cmd.stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .stderr(Stdio::null())
                .kill_on_drop(true);

            let Ok(mut child) = cmd.spawn() else {
                return Some(json!({ "cancelled": true }));
            };
            let stdin_writer = child.stdin.take().map(|mut stdin| {
                let mut input = String::new();
                for item in &items {
                    input.push_str(&item.display);
                    input.push('\n');
                }
                tokio::spawn(async move {
                    let _ = stdin.write_all(input.as_bytes()).await;
                    let _ = stdin.shutdown().await;
                })
            });

            let result = tokio::select! {
                _ = &mut cancel => None,
                _ = tokio::time::sleep_until(deadline) => None,
                res = child.wait_with_output() => {
                    match res {
                        Ok(out) if out.status.success() => {
                            let choice = String::from_utf8_lossy(&out.stdout)
                                .trim_end_matches(['\r', '\n'])
                                .to_owned();
                            if !allow_other {
                                if let Ok(idx) = choice.parse::<usize>()
                                    && let Some(item) = items.get(idx)
                                {
                                    Some(json!({ "ids": [item.id] }))
                                } else {
                                    Some(json!({ "cancelled": true }))
                                }
                            } else if let Some(item) = items.iter().find(|i| i.display == choice) {
                                Some(json!({ "ids": [item.id] }))
                            } else if !choice.is_empty() {
                                Some(json!({ "text": choice }))
                            } else {
                                Some(json!({ "cancelled": true }))
                            }
                        }
                        _ => Some(json!({ "cancelled": true })),
                    }
                }
            };
            if let Some(handle) = stdin_writer {
                handle.abort();
            }
            result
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

fn send_desktop_notification(host: &str, session_label: &str, state: &str, msg: &str) {
    let args = build_notify_send_args(host, session_label, state, msg);
    let _ = spawn_detached(&LaunchCommand {
        program: "notify-send".to_owned(),
        args,
    });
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
            let _ = write_daemon_status_cache(&cache_path, snapshot);
        }
    }
}

/// Declares desktop actions offered by `rex-niri daemon` and `rex-attach` (`client.url.open`).
pub fn daemon_keymap() -> client::Keymap {
    let open_url = client::InspectResponseAction::new("client.url.open")
        .kind("client")
        .title("Open URL")
        .description("Open an HTTP, HTTPS, or mailto URL on this desktop.")
        .args(json!({
            "type": "object",
            "properties": {
                "url": { "type": "string" }
            },
            "required": ["url"],
            "additionalProperties": false
        }));
    client::Keymap::new().actions([open_url])
}

#[derive(Clone)]
struct SharedDaemonCtx {
    notify_state: Arc<Mutex<NotifyState>>,
    noctalia_notify: Arc<Notify>,
    fuzzel_lock: Arc<Semaphore>,
    fleet_cache: Arc<Mutex<BTreeMap<String, HostProbeResult>>>,
    cache_notify: Arc<Notify>,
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
    sock_path: PathBuf,
    ctx: SharedDaemonCtx,
    mut shutdown: watch::Receiver<bool>,
) {
    let mut backoff = Duration::from_secs(1);
    let is_local = host_name == "local";

    loop {
        if *shutdown.borrow() {
            break;
        }
        if !sock_path.exists() {
            update_host_cache(
                &ctx,
                HostProbeResult {
                    name: host_name.clone(),
                    local: is_local,
                    reachable: false,
                    sessions: Vec::new(),
                    configured_remote_hosts: Vec::new(),
                },
            )
            .await;
            tokio::select! {
                _ = tokio::time::sleep(Duration::from_secs(2)) => continue,
                _ = shutdown.changed() => break,
            }
        }

        let started = Instant::now();
        let endpoint = RexEndpoint::Unix(sock_path.clone());
        let session_res = run_host_session(&host_name, &endpoint, &ctx, &mut shutdown).await;

        update_host_cache(
            &ctx,
            HostProbeResult {
                name: host_name.clone(),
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
        if let Err(err) = session_res {
            eprintln!("rex-niri daemon [{host_name}]: {err:#}");
        }

        if started.elapsed() >= Duration::from_secs(30) {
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
    configured_remote_hosts: Vec<String>,
    sessions: BTreeMap<String, SessionStatus>,
    /// `(session_id, block_id) -> record_id -> (state, message)`
    block_statuses: HashMap<(String, String), HashMap<String, (String, String)>>,
}

impl HostSessionState {
    fn to_probe_result(&self, host_name: &str) -> HostProbeResult {
        HostProbeResult {
            name: host_name.to_owned(),
            local: self.local,
            reachable: true,
            sessions: self.sessions.values().cloned().collect(),
            configured_remote_hosts: self.configured_remote_hosts.clone(),
        }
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

async fn run_host_session(
    host_name: &str,
    endpoint: &RexEndpoint,
    ctx: &SharedDaemonCtx,
    shutdown: &mut watch::Receiver<bool>,
) -> Result<()> {
    let is_local = host_name == "local";
    let mut client = connect_control(
        endpoint,
        ClientKind::App,
        "rex-niri",
        Duration::from_secs(5),
    )
    .await?;
    let attached = client.call(session::AttachAll::new("all")).await?;
    let _ = client.call(daemon_keymap()).await;

    let configured_remote_hosts = if is_local {
        client
            .call(hosts::List::new())
            .await
            .map(|r| r.hosts.into_iter().map(|h| h.label).collect())
            .unwrap_or_default()
    } else {
        Vec::new()
    };

    let mut state = HostSessionState {
        local: is_local,
        configured_remote_hosts,
        sessions: BTreeMap::new(),
        block_statuses: HashMap::new(),
    };

    for s in attached.sessions {
        let label = if s.label.trim().is_empty() {
            s.session_id.clone()
        } else {
            s.label
        };
        let (status, msg, blocks) = probe_session_status(&mut client, &s.session_id).await;
        state.sessions.insert(
            s.session_id.clone(),
            SessionStatus {
                id: s.session_id,
                label,
                status,
                open_in_niri: false,
                niri_window_id: None,
                blocks,
                attention_message: msg,
            },
        );
    }

    update_host_cache(ctx, state.to_probe_result(host_name)).await;
    ctx.noctalia_notify.notify_one();

    let (reply_tx, mut reply_rx) = mpsc::unbounded_channel::<DaemonMsg>();
    let mut active_prompts: HashMap<String, oneshot::Sender<()>> = HashMap::new();
    let mut pending_session_refresh: Vec<String> = Vec::new();

    loop {
        while let Some(ev) = client.drain_events().next() {
            let mut cache_dirty = false;
            handle_daemon_event(
                host_name,
                ev,
                &mut state,
                &mut active_prompts,
                &reply_tx,
                ctx,
                &mut cache_dirty,
                &mut pending_session_refresh,
            )
            .await;
            if cache_dirty {
                update_host_cache(ctx, state.to_probe_result(host_name)).await;
            }
        }

        if !pending_session_refresh.is_empty() {
            let to_refresh = std::mem::take(&mut pending_session_refresh);
            for sid in to_refresh {
                if let Some(sess) = state.sessions.get_mut(&sid) {
                    let (status, msg, blocks) = probe_session_status(&mut client, &sid).await;
                    sess.status = status;
                    sess.attention_message = msg;
                    sess.blocks = blocks;
                }
            }
            update_host_cache(ctx, state.to_probe_result(host_name)).await;
        }

        tokio::select! {
            ev_res = client.next_event() => {
                let ev = ev_res?;
                let mut cache_dirty = false;
                handle_daemon_event(
                    host_name,
                    ev,
                    &mut state,
                    &mut active_prompts,
                    &reply_tx,
                    ctx,
                    &mut cache_dirty,
                    &mut pending_session_refresh,
                ).await;
                if cache_dirty {
                    update_host_cache(ctx, state.to_probe_result(host_name)).await;
                }
            }
            Some(msg) = reply_rx.recv() => {
                match msg {
                    DaemonMsg::Reply(reply) => {
                        let _ = client.call(reply).await;
                    }
                    DaemonMsg::PromptFinished { call_id, reply } => {
                        active_prompts.remove(&call_id);
                        if let Some(reply) = reply {
                            let _ = client.call(reply).await;
                        }
                    }
                }
            }
            _ = shutdown.changed() => {
                let _ = client.close().await;
                return Ok(());
            }
        }
    }
}

#[allow(clippy::too_many_arguments)]
async fn handle_daemon_event(
    host_name: &str,
    event: rexrs::Event,
    state: &mut HostSessionState,
    active_prompts: &mut HashMap<String, oneshot::Sender<()>>,
    reply_tx: &mpsc::UnboundedSender<DaemonMsg>,
    ctx: &SharedDaemonCtx,
    cache_dirty: &mut bool,
    pending_session_refresh: &mut Vec<String>,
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
            let payload = event.payload;
            let tx = reply_tx.clone();
            let fuzzel_lock = Arc::clone(&ctx.fuzzel_lock);
            tokio::spawn(async move {
                if let Some(reply) =
                    handle_perform_payload_for_host(&host, &payload, Some(&fuzzel_lock)).await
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
            if let Some(id) = event.payload.get("session_id").and_then(Value::as_str) {
                let label = event
                    .payload
                    .get("label")
                    .and_then(Value::as_str)
                    .filter(|s| !s.trim().is_empty())
                    .unwrap_or(id)
                    .to_owned();
                state.sessions.insert(
                    id.to_owned(),
                    SessionStatus {
                        id: id.to_owned(),
                        label,
                        status: "idle".to_owned(),
                        open_in_niri: false,
                        niri_window_id: None,
                        blocks: Vec::new(),
                        attention_message: None,
                    },
                );
                pending_session_refresh.push(id.to_owned());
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
                {
                    let mut guard = ctx.notify_state.lock().await;
                    guard.remove_session(host_name, id);
                }
                *cache_dirty = true;
                ctx.noctalia_notify.notify_one();
            }
        }
        "block_created" | "block_closed" => {
            if let Some(sid) = event
                .session_id
                .as_deref()
                .or_else(|| event.payload.get("session_id").and_then(Value::as_str))
            {
                if event.name == "block_closed"
                    && let Some(bid) = event.payload.get("block_id").and_then(Value::as_str)
                {
                    state
                        .block_statuses
                        .remove(&(sid.to_owned(), bid.to_owned()));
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

                    let sess_label = state
                        .sessions
                        .get(sess_id)
                        .map(|s| s.label.as_str())
                        .unwrap_or(if sess_id.is_empty() {
                            "unknown"
                        } else {
                            sess_id
                        });

                    let should_notify = {
                        let mut guard = ctx.notify_state.lock().await;
                        guard.should_notify(host_name, sess_id, st, Instant::now())
                    };
                    if should_notify {
                        send_desktop_notification(host_name, sess_label, st, msg);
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

/// Runs the `rex-niri daemon` event supervisor across local and fleet Rex sockets.
pub async fn run_daemon() -> Result<()> {
    let ctx = SharedDaemonCtx {
        notify_state: Arc::new(Mutex::new(NotifyState::new())),
        noctalia_notify: Arc::new(Notify::new()),
        fuzzel_lock: Arc::new(Semaphore::new(1)),
        fleet_cache: Arc::new(Mutex::new(BTreeMap::new())),
        cache_notify: Arc::new(Notify::new()),
    };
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

    let mut workers: HashMap<String, (PathBuf, watch::Sender<bool>, tokio::task::JoinHandle<()>)> =
        HashMap::new();

    let mut sigterm = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())?;
    let mut sigint = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::interrupt())?;
    let mut scan_tick = tokio::time::interval(SOCKET_SCAN_INTERVAL);
    scan_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);

    loop {
        tokio::select! {
            _ = scan_tick.tick() => {
                let mut desired: BTreeMap<String, PathBuf> = BTreeMap::new();
                desired.insert("local".to_owned(), local_socket_path());
                for (host, path) in list_fleet_sockets(&fleet_dir()) {
                    desired.insert(host, path);
                }

                let existing: Vec<String> = workers.keys().cloned().collect();
                for name in existing {
                    let keep = desired
                        .get(&name)
                        .is_some_and(|p| workers.get(&name).is_some_and(|(cur, _, _)| cur == p));
                    if !keep && let Some((_, stop_tx, handle)) = workers.remove(&name) {
                        let _ = stop_tx.send(true);
                        let _ = handle.await;
                        let mut guard = ctx.fleet_cache.lock().await;
                        guard.remove(&name);
                        ctx.cache_notify.notify_one();
                    }
                }

                for (name, path) in desired {
                    if let std::collections::hash_map::Entry::Vacant(entry) = workers.entry(name) {
                        let (stop_tx, stop_rx) = watch::channel(false);
                        let handle = tokio::spawn(run_host_daemon(
                            entry.key().clone(),
                            path.clone(),
                            ctx.clone(),
                            stop_rx,
                        ));
                        entry.insert((path, stop_tx, handle));
                    }
                }
            }
            _ = sigterm.recv() => break,
            _ = sigint.recv() => break,
        }
    }

    let _ = global_tx.send(true);
    drop(global_rx);
    for (_, (_, stop_tx, handle)) in workers.drain() {
        let _ = stop_tx.send(true);
        let _ = handle.await;
    }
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
        let dd_pos = args.iter().position(|a| a == "--").unwrap();
        assert_eq!(args[dd_pos + 1], "Rex [local] redox: blocked");
        assert_eq!(args[dd_pos + 2], "-u fake-flag");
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
}
