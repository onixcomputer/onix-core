//! Desktop integration daemon (`rex-niri daemon`): prompts via fuzzel, URL opening,
//! rate-limited OSC 7501 desktop notifications, and Noctalia widget refresh triggers.

use std::collections::{BTreeMap, HashMap};
use std::path::PathBuf;
use std::process::Stdio;
use std::sync::Arc;
use std::time::{Duration, Instant};

use anyhow::Result;
use rexrs::ClientKind;
use rexrs::api::{client, session};
use serde_json::{Value, json};
use tokio::io::AsyncWriteExt;
use tokio::process::Command;
use tokio::sync::{Mutex, Notify, mpsc, oneshot, watch};

use crate::endpoint::{
    RexEndpoint, connect_control, fleet_dir, list_fleet_sockets, local_socket_path,
};
use crate::terminal_launcher::{LaunchCommand, spawn_detached};
use crate::validate::{normalize_program_state, sanitize_ui_text, validate_open_url};

const SOCKET_SCAN_INTERVAL: Duration = Duration::from_secs(5);
const MAX_RECONNECT_BACKOFF: Duration = Duration::from_secs(30);
const NOTIFY_COOLDOWN: Duration = Duration::from_secs(30);
const NOCTALIA_DEBOUNCE: Duration = Duration::from_millis(400);
const DEFAULT_PROMPT_TIMEOUT_MS: u64 = 60_000;
const MIN_PROMPT_TIMEOUT_MS: u64 = 1_000;
const MAX_PROMPT_TIMEOUT_MS: u64 = 3_600_000;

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
}

/// Parses a `client_prompt_requested` payload into a sanitized prompt spec and bounded deadline.
fn parse_prompt_spec(payload: &Value) -> Option<ParsedPrompt> {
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
    let title = prompt
        .get("title")
        .and_then(Value::as_str)
        .map(|s| sanitize_ui_text(s, 100))
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "Rex Prompt".to_owned());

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

/// Evaluates a `client_perform_requested` payload and returns a `client.reply`.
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
                Ok(safe_url) => {
                    let cmd = LaunchCommand {
                        program: "xdg-open".to_owned(),
                        args: vec![safe_url],
                    };
                    match spawn_detached(&cmd) {
                        Ok(()) => Some(client::Reply::new(call_id).result(Value::Null)),
                        Err(err) => Some(client::Reply::new(call_id).error(
                            client::ReplyError::new("internal", format!("xdg-open failed: {err}")),
                        )),
                    }
                }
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

/// Launches `fuzzel --dmenu` for a prompt, enforcing `timeout` and `cancel`.
/// Returns `None` when cancelled externally (`client_prompt_ended`) or expired on `timeout`.
async fn run_fuzzel_prompt(
    spec: PromptSpec,
    timeout: Duration,
    mut cancel: oneshot::Receiver<()>,
) -> Option<Value> {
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
                _ = tokio::time::sleep(timeout) => None,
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
                _ = tokio::time::sleep(timeout) => None,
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

fn daemon_keymap() -> client::Keymap {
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

async fn run_host_daemon(
    host_name: String,
    sock_path: PathBuf,
    notify_state: Arc<Mutex<NotifyState>>,
    noctalia_notify: Arc<Notify>,
    mut shutdown: watch::Receiver<bool>,
) {
    let mut backoff = Duration::from_secs(1);

    loop {
        if *shutdown.borrow() {
            break;
        }
        if !sock_path.exists() {
            tokio::select! {
                _ = tokio::time::sleep(Duration::from_secs(2)) => continue,
                _ = shutdown.changed() => break,
            }
        }

        let started = Instant::now();
        let endpoint = RexEndpoint::Unix(sock_path.clone());
        let session_res = run_host_session(
            &host_name,
            &endpoint,
            &notify_state,
            &noctalia_notify,
            &mut shutdown,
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

async fn run_host_session(
    host_name: &str,
    endpoint: &RexEndpoint,
    notify_state: &Arc<Mutex<NotifyState>>,
    noctalia_notify: &Arc<Notify>,
    shutdown: &mut watch::Receiver<bool>,
) -> Result<()> {
    let mut client = connect_control(
        endpoint,
        ClientKind::App,
        "rex-niri",
        Duration::from_secs(5),
    )
    .await?;
    let attached = client.call(session::AttachAll::new("all")).await?;
    let _ = client.call(daemon_keymap()).await;

    let mut session_labels: HashMap<String, String> = attached
        .sessions
        .into_iter()
        .map(|s| {
            let label = if s.label.trim().is_empty() {
                s.session_id.clone()
            } else {
                s.label
            };
            (s.session_id, label)
        })
        .collect();

    let (reply_tx, mut reply_rx) = mpsc::channel::<DaemonMsg>(32);
    let mut active_prompts: HashMap<String, oneshot::Sender<()>> = HashMap::new();

    loop {
        while let Some(ev) = client.drain_events().next() {
            handle_daemon_event(
                host_name,
                ev,
                &mut session_labels,
                &mut active_prompts,
                &reply_tx,
                notify_state,
                noctalia_notify,
            )
            .await;
        }

        tokio::select! {
            ev_res = client.next_event() => {
                let ev = ev_res?;
                handle_daemon_event(
                    host_name,
                    ev,
                    &mut session_labels,
                    &mut active_prompts,
                    &reply_tx,
                    notify_state,
                    noctalia_notify,
                ).await;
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

async fn handle_daemon_event(
    host_name: &str,
    event: rexrs::Event,
    session_labels: &mut HashMap<String, String>,
    active_prompts: &mut HashMap<String, oneshot::Sender<()>>,
    reply_tx: &mpsc::Sender<DaemonMsg>,
    notify_state: &Arc<Mutex<NotifyState>>,
    noctalia_notify: &Arc<Notify>,
) {
    match event.name.as_str() {
        "client_prompt_requested" => {
            if let Some(parsed) = parse_prompt_spec(&event.payload) {
                let (cancel_tx, cancel_rx) = oneshot::channel();
                active_prompts.insert(parsed.call_id.clone(), cancel_tx);
                let tx = reply_tx.clone();
                let call_id = parsed.call_id;
                tokio::spawn(async move {
                    let result = run_fuzzel_prompt(parsed.spec, parsed.timeout, cancel_rx).await;
                    let reply = result.map(|val| client::Reply::new(call_id.clone()).result(val));
                    let _ = tx.send(DaemonMsg::PromptFinished { call_id, reply }).await;
                });
            } else if let Some(call_id) = event.payload.get("call_id").and_then(Value::as_str) {
                let _ = reply_tx.try_send(DaemonMsg::Reply(client::Reply::new(call_id).error(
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
            if let Some(reply) = handle_perform_payload(&event.payload) {
                let _ = reply_tx.try_send(DaemonMsg::Reply(reply));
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
                session_labels.insert(id.to_owned(), label);
                noctalia_notify.notify_one();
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
                session_labels.insert(id.to_owned(), label);
                noctalia_notify.notify_one();
            }
        }
        "session_destroyed" => {
            if let Some(id) = event
                .session_id
                .as_deref()
                .or_else(|| event.payload.get("session_id").and_then(Value::as_str))
            {
                session_labels.remove(id);
                noctalia_notify.notify_one();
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
            match ev_name {
                "program_status_changed" => {
                    let body = &event.payload["payload"];
                    let rec = &body["record"];
                    let state = normalize_program_state(
                        rec.get("state").and_then(Value::as_str).unwrap_or(""),
                    );
                    let sess_id = event.session_id.as_deref().unwrap_or("unknown");
                    let sess_label = session_labels
                        .get(sess_id)
                        .map(String::as_str)
                        .unwrap_or(sess_id);
                    let msg = rec
                        .get("msg")
                        .and_then(Value::as_str)
                        .or_else(|| rec.get("title").and_then(Value::as_str))
                        .or_else(|| rec.get("effective_app").and_then(Value::as_str))
                        .or_else(|| rec.get("app").and_then(Value::as_str))
                        .unwrap_or("");

                    let should_notify = {
                        let mut guard = notify_state.lock().await;
                        guard.should_notify(host_name, sess_id, state, Instant::now())
                    };
                    if should_notify {
                        send_desktop_notification(host_name, sess_label, state, msg);
                    }
                    noctalia_notify.notify_one();
                }
                "program_status_removed" => {
                    noctalia_notify.notify_one();
                }
                _ => {}
            }
        }
        _ => {}
    }
}

/// Runs the `rex-niri daemon` event supervisor across local and fleet Rex sockets.
pub async fn run_daemon() -> Result<()> {
    let notify_state = Arc::new(Mutex::new(NotifyState::new()));
    let noctalia_notify = Arc::new(Notify::new());
    let (global_tx, global_rx) = watch::channel(false);

    let refresh_handle = tokio::spawn(noctalia_refresh_worker(
        Arc::clone(&noctalia_notify),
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
                    }
                }

                for (name, path) in desired {
                    if let std::collections::hash_map::Entry::Vacant(entry) = workers.entry(name) {
                        let (stop_tx, stop_rx) = watch::channel(false);
                        let handle = tokio::spawn(run_host_daemon(
                            entry.key().clone(),
                            path.clone(),
                            Arc::clone(&notify_state),
                            Arc::clone(&noctalia_notify),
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
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_input_and_pick_prompts_safely() {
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
        let parsed = parse_prompt_spec(&input).unwrap();
        assert_eq!(parsed.call_id, "c1");
        assert_eq!(parsed.timeout, Duration::from_millis(MAX_PROMPT_TIMEOUT_MS));
        assert!(matches!(
            parsed.spec,
            PromptSpec::Input { ref title, .. } if title == "Branch[31m name"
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
        let parsed_pick = parse_prompt_spec(&pick).unwrap();
        assert_eq!(
            parsed_pick.timeout,
            Duration::from_millis(MIN_PROMPT_TIMEOUT_MS)
        );
        match parsed_pick.spec {
            PromptSpec::Pick { items, .. } => {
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
    fn perform_rejects_disallowed_urls() {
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
    }

    #[test]
    fn notify_limiter_deduplicates_and_rate_limits() {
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
    }
}
