//! Cross-OS window manager and desktop integration abstraction (`Niri` on Linux, `OmniWM` on macOS).

use std::path::Path;
use std::process::Stdio;
use std::sync::Arc;
use std::time::{Duration, Instant};

use anyhow::{Context, Result, bail, ensure};
use serde_json::Value;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::Command;
use tokio::sync::{Mutex, mpsc, oneshot, watch};

use crate::endpoint::runtime_dir;
pub use crate::niri::{
    NiriFocusTracker, NiriWindow, consume_window_into_column, discover_niri_socket_in,
    find_window_by_app_ids, focus_window, get_focused_window, list_windows, run_niri_focus_watcher,
};
use crate::terminal_launcher::{LaunchCommand, spawn_detached};
use crate::validate::{sanitize_ui_text, synthetic_rex_app_id_from_title};

const CLIPBOARD_TIMEOUT: Duration = Duration::from_secs(2);
const NOTIFY_TIMEOUT: Duration = Duration::from_secs(3);

/// Active window manager backend detected for the current OS/environment.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WmBackend {
    Niri,
    OmniWm,
    None,
}

/// Cross-WM window descriptor matching both Niri and OmniWM queries.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WmWindow {
    pub id: u64,
    pub wm_id: String,
    pub app_id: Option<String>,
    pub title: Option<String>,
    pub is_focused: bool,
}

impl From<NiriWindow> for WmWindow {
    fn from(w: NiriWindow) -> Self {
        Self {
            id: w.id,
            wm_id: w.id.to_string(),
            app_id: w.app_id,
            title: w.title,
            is_focused: w.is_focused,
        }
    }
}

/// Returns true if `bin` resolves to an executable file in `path_env`.
pub fn command_on_path_in(bin: &str, path_env: Option<&str>) -> bool {
    let Some(path_str) = path_env.filter(|s| !s.is_empty()) else {
        return false;
    };
    let bin_path = Path::new(bin);
    if bin_path.components().count() > 1 {
        return is_executable_file(bin_path);
    }
    for dir in std::env::split_paths(path_str) {
        if is_executable_file(&dir.join(bin)) {
            return true;
        }
    }
    false
}

fn is_executable_file(path: &Path) -> bool {
    use std::os::unix::fs::PermissionsExt;
    std::fs::metadata(path)
        .map(|m| m.is_file() && (m.permissions().mode() & 0o111) != 0)
        .unwrap_or(false)
}

/// Returns true if `bin` exists on `PATH`.
pub fn command_on_path(bin: &str) -> bool {
    command_on_path_in(bin, std::env::var("PATH").ok().as_deref())
}

/// Pure backend selection helper for cross-platform unit testing.
pub fn detect_wm_backend_with(
    is_linux: bool,
    is_macos: bool,
    has_niri_socket: bool,
    has_omniwmctl: bool,
) -> WmBackend {
    if is_linux && has_niri_socket {
        WmBackend::Niri
    } else if is_macos && has_omniwmctl {
        WmBackend::OmniWm
    } else {
        WmBackend::None
    }
}

/// Resolves `omniwmctl` on `PATH` or at standard nix-darwin system paths.
fn resolve_omniwmctl_bin() -> Option<String> {
    if command_on_path("omniwmctl") {
        return Some("omniwmctl".to_owned());
    }
    for fallback in [
        "/run/current-system/sw/bin/omniwmctl",
        "/opt/homebrew/bin/omniwmctl",
    ] {
        if is_executable_file(Path::new(fallback)) {
            return Some(fallback.to_owned());
        }
    }
    None
}

/// Auto-detects the active window manager backend for the current host.
pub fn detect_wm_backend() -> WmBackend {
    let is_linux = cfg!(target_os = "linux");
    let is_macos = cfg!(target_os = "macos");
    let has_niri_socket = is_linux
        && (std::env::var_os("NIRI_SOCKET").is_some_and(|v| !v.is_empty())
            || discover_niri_socket_in(&runtime_dir()).is_some());
    let has_omniwmctl = is_macos && resolve_omniwmctl_bin().is_some();
    detect_wm_backend_with(is_linux, is_macos, has_niri_socket, has_omniwmctl)
}

/// Parses `omniwmctl query windows --json` output into [`WmWindow`] records.
pub fn parse_omniwm_windows(bytes: &[u8]) -> Vec<WmWindow> {
    let Ok(root) = serde_json::from_slice::<Value>(bytes) else {
        return Vec::new();
    };
    let arr = root
        .get("result")
        .and_then(|r| r.get("payload").unwrap_or(r).get("windows"))
        .or_else(|| root.get("windows"))
        .and_then(Value::as_array)
        .or_else(|| root.as_array());

    let Some(items) = arr else {
        return Vec::new();
    };

    let mut out = Vec::with_capacity(items.len());
    for item in items {
        let raw_id = item
            .get("id")
            .and_then(|v| {
                v.as_str()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_owned)
                    .or_else(|| v.as_u64().map(|n| n.to_string()))
            })
            .or_else(|| {
                item.get("windowId")
                    .or_else(|| item.get("window_id"))
                    .and_then(|v| v.as_u64().map(|n| n.to_string()))
            });
        let Some(wm_id) = raw_id else {
            continue;
        };
        let id = item
            .get("windowId")
            .or_else(|| item.get("window_id"))
            .and_then(|v| v.as_u64().or_else(|| v.as_str()?.parse::<u64>().ok()))
            .or_else(|| {
                item.get("id")
                    .and_then(|v| v.as_u64().or_else(|| v.as_str()?.parse::<u64>().ok()))
            })
            .unwrap_or(0);
        let app_id = item
            .get("app_id")
            .or_else(|| item.get("appId"))
            .and_then(Value::as_str)
            .or_else(|| {
                item.get("app")
                    .and_then(|a| a.get("bundleId").or_else(|| a.get("name")))
                    .and_then(Value::as_str)
            })
            .map(str::to_owned);
        let title = item.get("title").and_then(Value::as_str).map(str::to_owned);
        let is_focused = item
            .get("is_focused")
            .or_else(|| item.get("isFocused"))
            .or_else(|| item.get("focused"))
            .and_then(Value::as_bool)
            .unwrap_or(false);
        out.push(WmWindow {
            id,
            wm_id,
            app_id,
            title,
            is_focused,
        });
    }
    out
}

/// Lists all open windows from the active WM backend (`Niri`, `OmniWm`, or empty on `None`).
pub async fn list_wm_windows(timeout: Duration) -> Vec<WmWindow> {
    match detect_wm_backend() {
        WmBackend::Niri => list_windows(timeout)
            .await
            .into_iter()
            .map(WmWindow::from)
            .collect(),
        WmBackend::OmniWm => {
            let Some(omniwmctl) = resolve_omniwmctl_bin() else {
                return Vec::new();
            };
            let Ok(Ok(output)) = tokio::time::timeout(
                timeout,
                Command::new(omniwmctl)
                    .args(["query", "windows", "--json"])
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
            parse_omniwm_windows(&output.stdout)
        }
        WmBackend::None => Vec::new(),
    }
}

/// Returns the currently focused window from the active WM backend.
pub async fn get_focused_wm_window(timeout: Duration) -> Option<WmWindow> {
    match detect_wm_backend() {
        WmBackend::Niri => get_focused_window(timeout).await.map(WmWindow::from),
        WmBackend::OmniWm => list_wm_windows(timeout)
            .await
            .into_iter()
            .find(|w| w.is_focused),
        WmBackend::None => None,
    }
}

/// Focuses a window by numeric ID on the active WM backend.
pub async fn focus_wm_window(id: u64) -> Result<()> {
    focus_wm_window_handle(id, &id.to_string()).await
}

/// Focuses a [`WmWindow`] on the active WM backend (using opaque `wm_id` for OmniWM and numeric `id` for Niri).
pub async fn focus_wm_window_ref(win: &WmWindow) -> Result<()> {
    let handle = if win.wm_id.is_empty() {
        win.id.to_string()
    } else {
        win.wm_id.clone()
    };
    focus_wm_window_handle(win.id, &handle).await
}

async fn focus_wm_window_handle(id: u64, wm_id: &str) -> Result<()> {
    match detect_wm_backend() {
        WmBackend::Niri => focus_window(id).await,
        WmBackend::OmniWm => {
            let omniwmctl = resolve_omniwmctl_bin()
                .ok_or_else(|| anyhow::anyhow!("omniwmctl executable not found"))?;
            let output = tokio::time::timeout(
                Duration::from_secs(2),
                Command::new(omniwmctl)
                    .args(["window", "focus", wm_id])
                    .stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .stderr(Stdio::piped())
                    .output(),
            )
            .await
            .context("omniwmctl window focus timed out")??;
            if !output.status.success() {
                let stderr = String::from_utf8_lossy(&output.stderr);
                bail!("omniwmctl window focus {wm_id} failed: {}", stderr.trim());
            }
            Ok(())
        }
        WmBackend::None => bail!("no supported window manager backend detected"),
    }
}

/// Returns the effective `rex.*` identifier for a WM window, falling back to parsing
/// `rex-attach`'s OSC 2 title when `app_id` is a Cocoa `bundleId` (e.g. under OmniWM).
pub fn wm_window_rex_app_id(win: &WmWindow) -> Option<String> {
    if let Some(app_id) = win.app_id.as_deref()
        && app_id.starts_with("rex.")
    {
        return Some(app_id.to_owned());
    }
    win.title
        .as_deref()
        .and_then(synthetic_rex_app_id_from_title)
}

/// Parses one NDJSON line from `omniwmctl subscribe focus --format ndjson`.
///
/// Returns `Some(focused_rex_or_app_id)` for `"focused-window"` events, or `None` for non-focus frames.
pub fn parse_omniwm_focus_event(line: &str) -> Option<Option<String>> {
    let val: Value = serde_json::from_str(line.trim()).ok()?;
    if val.get("kind").and_then(Value::as_str) != Some("event") {
        return None;
    }
    let result = val.get("result")?;
    if result.get("kind").and_then(Value::as_str) != Some("focused-window") {
        return None;
    }
    let payload = result.get("payload")?;
    let Some(win) = payload.get("window").filter(|v| !v.is_null()) else {
        return Some(None);
    };
    let title = win.get("title").and_then(Value::as_str);
    if let Some(rex_id) = title.and_then(synthetic_rex_app_id_from_title) {
        return Some(Some(rex_id));
    }
    let app_id = win
        .get("app_id")
        .or_else(|| win.get("appId"))
        .and_then(Value::as_str)
        .or_else(|| {
            win.get("app")
                .and_then(|a| a.get("bundleId").or_else(|| a.get("name")))
                .and_then(Value::as_str)
        })
        .map(str::to_owned);
    Some(app_id)
}

/// Continuously watches `omniwmctl subscribe focus --reconnect --format ndjson`, updating
/// `focused_app_id` and emitting focus changes on `focus_tx`. Reconnects with backoff if OmniWM restarts.
pub async fn run_omniwm_focus_watcher(
    focused_app_id: Arc<Mutex<Option<String>>>,
    focus_tx: mpsc::UnboundedSender<Option<String>>,
    mut shutdown: watch::Receiver<bool>,
) {
    const MAX_BACKOFF: Duration = Duration::from_secs(30);
    let mut backoff = Duration::from_secs(1);
    let mut last_focused: Option<String> = None;

    loop {
        if *shutdown.borrow() {
            break;
        }
        let Some(omniwmctl) = resolve_omniwmctl_bin() else {
            tokio::select! {
                _ = shutdown.changed() => break,
                _ = tokio::time::sleep(backoff) => {}
            }
            backoff = (backoff * 2).min(MAX_BACKOFF);
            continue;
        };

        let started = Instant::now();
        let mut child = match Command::new(&omniwmctl)
            .args(["subscribe", "focus", "--reconnect", "--format", "ndjson"])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .spawn()
        {
            Ok(c) => c,
            Err(_) => {
                tokio::select! {
                    _ = shutdown.changed() => break,
                    _ = tokio::time::sleep(backoff) => {}
                }
                backoff = (backoff * 2).min(MAX_BACKOFF);
                continue;
            }
        };

        let Some(stdout) = child.stdout.take() else {
            let _ = child.kill().await;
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
                        Ok(Some(line)) => {
                            if let Some(next) = parse_omniwm_focus_event(&line)
                                && next != last_focused
                            {
                                last_focused = next.clone();
                                {
                                    let mut guard = focused_app_id.lock().await;
                                    *guard = next.clone();
                                }
                                let _ = focus_tx.send(next);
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
        backoff = (backoff * 2).min(MAX_BACKOFF);
    }
}

/// Finds the first WM window whose `app_id` (or synthesized OSC 2 title `rex.*` ID) matches any candidate in priority order.
pub fn find_wm_window_by_app_ids<'a>(
    windows: &'a [WmWindow],
    candidates: &[String],
) -> Option<&'a WmWindow> {
    for candidate in candidates {
        if let Some(win) = windows
            .iter()
            .find(|w| w.app_id.as_deref() == Some(candidate.as_str()))
        {
            return Some(win);
        }
    }
    for candidate in candidates {
        if let Some(win) = windows
            .iter()
            .find(|w| wm_window_rex_app_id(w).as_deref() == Some(candidate.as_str()))
        {
            return Some(win);
        }
    }
    None
}

/// Result of a cross-OS menu selection (`fuzzel` on Linux, `choose` on macOS).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MenuPickOutcome {
    SelectedIndex(usize),
    CustomText(String),
    Cancelled,
}

/// Builds `choose` CLI arguments for macOS menu picking.
pub fn build_choose_args(prompt: &str) -> Vec<String> {
    let clean = sanitize_ui_text(prompt, 80);
    if clean.is_empty() {
        Vec::new()
    } else {
        vec!["-p".to_owned(), clean]
    }
}

/// Parses `choose` stdout against `rows` into [`MenuPickOutcome`].
pub fn parse_choose_output(stdout: &[u8], rows: &[String], allow_other: bool) -> MenuPickOutcome {
    let choice = String::from_utf8_lossy(stdout)
        .trim_end_matches(['\r', '\n'])
        .to_owned();
    if choice.is_empty() {
        return MenuPickOutcome::Cancelled;
    }
    if let Some(idx) = rows.iter().position(|r| r == &choice) {
        return MenuPickOutcome::SelectedIndex(idx);
    }
    if allow_other {
        return MenuPickOutcome::CustomText(choice);
    }
    MenuPickOutcome::Cancelled
}

/// Async cross-OS picker menu (`fuzzel --dmenu` on Linux, `choose` on macOS) honoring `timeout` and `cancel`.
pub async fn pick_menu_async(
    prompt: &str,
    rows: &[String],
    allow_other: bool,
    timeout: Duration,
    cancel: Option<oneshot::Receiver<()>>,
) -> MenuPickOutcome {
    let clean_prompt = sanitize_ui_text(prompt, 120);
    let is_macos = cfg!(target_os = "macos");
    let mut cmd = if is_macos {
        let mut c = Command::new("choose");
        c.args(build_choose_args(&clean_prompt));
        c
    } else {
        let mut c = Command::new("fuzzel");
        c.arg("--dmenu").arg(format!("--prompt={clean_prompt}: "));
        if !allow_other {
            c.arg("--index").arg("--only-match");
        }
        c
    };
    cmd.stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .kill_on_drop(true);

    let Ok(mut child) = cmd.spawn() else {
        return MenuPickOutcome::Cancelled;
    };
    let stdin_writer = child.stdin.take().map(|mut stdin| {
        let mut input = String::new();
        for row in rows {
            input.push_str(row);
            input.push('\n');
        }
        tokio::spawn(async move {
            let _ = stdin.write_all(input.as_bytes()).await;
            let _ = stdin.shutdown().await;
        })
    });

    let wait_res = match cancel {
        Some(mut cancel_rx) => {
            tokio::select! {
                _ = &mut cancel_rx => None,
                _ = tokio::time::sleep(timeout) => None,
                res = child.wait_with_output() => Some(res),
            }
        }
        None => tokio::select! {
            _ = tokio::time::sleep(timeout) => None,
            res = child.wait_with_output() => Some(res),
        },
    };
    if let Some(handle) = stdin_writer {
        handle.abort();
    }
    let Some(Ok(out)) = wait_res else {
        return MenuPickOutcome::Cancelled;
    };
    if !out.status.success() {
        return MenuPickOutcome::Cancelled;
    }

    if is_macos {
        return parse_choose_output(&out.stdout, rows, allow_other);
    }

    let choice = String::from_utf8_lossy(&out.stdout)
        .trim_end_matches(['\r', '\n'])
        .to_owned();
    if !allow_other {
        if let Ok(idx) = choice.parse::<usize>()
            && idx < rows.len()
        {
            MenuPickOutcome::SelectedIndex(idx)
        } else {
            MenuPickOutcome::Cancelled
        }
    } else if let Some(idx) = rows.iter().position(|r| r == &choice) {
        MenuPickOutcome::SelectedIndex(idx)
    } else if !choice.is_empty() {
        MenuPickOutcome::CustomText(choice)
    } else {
        MenuPickOutcome::Cancelled
    }
}

/// Blocking cross-OS picker menu (`fuzzel` on Linux, `choose` on macOS) for interactive CLI commands.
pub fn pick_menu_blocking(prompt: &str, rows: &[String]) -> Result<Option<usize>> {
    use std::io::Write as _;
    let is_macos = cfg!(target_os = "macos");
    let clean_prompt = sanitize_ui_text(prompt, 120);
    let mut cmd = if is_macos {
        let mut c = std::process::Command::new("choose");
        c.args(build_choose_args(&clean_prompt));
        c
    } else {
        let mut c = std::process::Command::new("fuzzel");
        c.args([
            "--dmenu",
            "--index",
            "--only-match",
            "--prompt",
            &format!("{clean_prompt} "),
        ]);
        c
    };

    let mut child = cmd
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .spawn()
        .with_context(|| {
            format!(
                "failed to launch {}",
                if is_macos { "choose" } else { "fuzzel --dmenu" }
            )
        })?;

    if let Some(mut stdin) = child.stdin.take() {
        for row in rows {
            writeln!(stdin, "{row}")?;
        }
    }

    let output = child.wait_with_output()?;
    if !output.status.success() {
        return Ok(None);
    }
    if is_macos {
        return Ok(match parse_choose_output(&output.stdout, rows, false) {
            MenuPickOutcome::SelectedIndex(idx) => Some(idx),
            _ => None,
        });
    }
    let choice = String::from_utf8_lossy(&output.stdout).trim().to_owned();
    Ok(choice.parse::<usize>().ok().filter(|&idx| idx < rows.len()))
}

/// Async cross-OS text input prompt (`fuzzel --dmenu --prompt-only` on Linux, `osascript display dialog` on macOS).
pub async fn prompt_input_async(
    title: &str,
    placeholder: Option<&str>,
    value: Option<&str>,
    timeout: Duration,
    cancel: Option<oneshot::Receiver<()>>,
) -> Option<String> {
    let clean_title = sanitize_ui_text(title, 120);
    let mut cmd = if cfg!(target_os = "macos") {
        let default_val = value.or(placeholder).unwrap_or("");
        let mut c = Command::new("osascript");
        c.args([
            "-e",
            "on run argv\nset res to display dialog (item 1 of argv) default answer (item 2 of argv) with title \"Rex\"\nreturn text returned of res\nend run",
            &clean_title,
            default_val,
        ]);
        c
    } else {
        let mut c = Command::new("fuzzel");
        c.arg("--dmenu")
            .arg(format!("--prompt-only={clean_title}: "));
        if let Some(ph) = placeholder {
            c.arg(format!("--placeholder={ph}"));
        }
        if let Some(val) = value {
            c.arg(format!("--search={val}"));
        }
        c
    };
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .kill_on_drop(true);

    let Ok(child) = cmd.spawn() else {
        return None;
    };
    let wait_res = match cancel {
        Some(mut cancel_rx) => {
            tokio::select! {
                _ = &mut cancel_rx => None,
                _ = tokio::time::sleep(timeout) => None,
                res = child.wait_with_output() => Some(res),
            }
        }
        None => tokio::select! {
            _ = tokio::time::sleep(timeout) => None,
            res = child.wait_with_output() => Some(res),
        },
    };
    let Some(Ok(out)) = wait_res else {
        return None;
    };
    if !out.status.success() {
        return None;
    }
    Some(
        String::from_utf8_lossy(&out.stdout)
            .trim_end_matches(['\r', '\n'])
            .to_owned(),
    )
}

/// Async cross-OS yes/cancel confirmation dialog (`fuzzel` on Linux, `osascript display dialog` on macOS).
pub async fn confirm_dialog_async(
    host_tag: &str,
    prompt_verb: &str,
    action_word: &str,
    target_display: &str,
    timeout: Duration,
) -> bool {
    let host_clean = sanitize_ui_text(host_tag, 32);
    let verb_clean = sanitize_ui_text(prompt_verb, 64);
    let action_clean = sanitize_ui_text(action_word, 32);
    let target_clean = sanitize_ui_text(target_display, 140);

    if cfg!(target_os = "macos") {
        let msg = format!("[{host_clean}] {verb_clean}\n{target_clean}");
        let mut cmd = Command::new("osascript");
        cmd.args([
            "-e",
            "on run argv\ndisplay dialog (item 1 of argv) buttons {\"Cancel\", (item 2 of argv)} default button (item 2 of argv) with title \"Rex\"\nend run",
            &msg,
            &action_clean,
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .kill_on_drop(true);
        return matches!(
            tokio::time::timeout(timeout, cmd.status()).await,
            Ok(Ok(status)) if status.success()
        );
    }

    let rows = vec![
        format!("{action_clean} {target_clean}"),
        "Cancel".to_owned(),
    ];
    let prompt = format!("[{host_clean}] {verb_clean}");
    matches!(
        pick_menu_async(&prompt, &rows, false, timeout, None).await,
        MenuPickOutcome::SelectedIndex(0)
    )
}

/// Builds the platform-native desktop open command (`xdg-open` on Linux, `open` on macOS).
pub fn build_open_desktop_command_for_os(target: &str, is_macos: bool) -> Result<LaunchCommand> {
    let trimmed = target.trim();
    ensure!(!trimmed.is_empty(), "desktop open target must not be empty");
    ensure!(
        !trimmed.starts_with('-'),
        "desktop open target {trimmed:?} must not start with '-'"
    );
    let program = if is_macos { "open" } else { "xdg-open" };
    Ok(LaunchCommand {
        program: program.to_owned(),
        args: vec![trimmed.to_owned()],
    })
}

/// Opens a URL or local file via `xdg-open` (Linux) or `open` (macOS).
pub fn open_desktop_target(target: &str) -> Result<()> {
    let cmd = build_open_desktop_command_for_os(target, cfg!(target_os = "macos"))?;
    spawn_detached(&cmd)
}

/// Selects the clipboard binary for the target OS (`pbcopy` on macOS, `wl-copy` on Linux).
pub fn clipboard_program_for_os(is_macos: bool) -> &'static str {
    if is_macos { "pbcopy" } else { "wl-copy" }
}

/// Copies UTF-8 `text` to the system clipboard (`wl-copy` on Linux, `pbcopy` on macOS).
pub async fn copy_to_clipboard(text: &str) -> Result<()> {
    if text.is_empty() {
        return Ok(());
    }
    let prog = clipboard_program_for_os(cfg!(target_os = "macos"));
    let mut cmd = Command::new(prog);
    cmd.stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .kill_on_drop(true);
    let mut child = cmd
        .spawn()
        .with_context(|| format!("failed to spawn {prog}"))?;
    let stdin = child.stdin.take();
    let payload = text.as_bytes().to_vec();
    tokio::time::timeout(CLIPBOARD_TIMEOUT, async move {
        if let Some(mut stdin) = stdin {
            stdin.write_all(&payload).await?;
            stdin.shutdown().await?;
        }
        let status = child.wait().await?;
        ensure!(status.success(), "{prog} exited with {status}");
        Ok::<_, anyhow::Error>(())
    })
    .await
    .with_context(|| format!("{prog} timed out"))??;
    Ok(())
}

/// Builds arguments for a desktop notification command (`notify-send` on Linux, `osascript` on macOS).
pub fn build_notification_command_for_os(
    title: &str,
    body: &str,
    urgency: &str,
    is_macos: bool,
) -> LaunchCommand {
    let clean_title = sanitize_ui_text(title, 120);
    let clean_body = sanitize_ui_text(body, 240);
    if is_macos {
        // Pass title & body via argv so arbitrary text never interpolates into AppleScript.
        return LaunchCommand {
            program: "osascript".to_owned(),
            args: vec![
                "-e".to_owned(),
                "on run argv\ndisplay notification (item 2 of argv) with title (item 1 of argv)\nend run".to_owned(),
                clean_title,
                clean_body,
            ],
        };
    }

    let safe_urgency = match urgency {
        "low" | "normal" | "critical" => urgency,
        _ => "normal",
    };
    let mut args = vec![
        "-a".to_owned(),
        "rex-niri".to_owned(),
        "-u".to_owned(),
        safe_urgency.to_owned(),
        "--".to_owned(),
        clean_title,
    ];
    if !clean_body.is_empty() {
        args.push(clean_body);
    }
    LaunchCommand {
        program: "notify-send".to_owned(),
        args,
    }
}

/// Sends a desktop notification using `notify-send` (Linux) or `osascript` (macOS).
pub async fn send_notification(title: &str, body: &str, urgency: &str) -> Result<()> {
    let cmd_spec =
        build_notification_command_for_os(title, body, urgency, cfg!(target_os = "macos"));
    let status = tokio::time::timeout(
        NOTIFY_TIMEOUT,
        Command::new(&cmd_spec.program)
            .args(&cmd_spec.args)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .status(),
    )
    .await
    .with_context(|| format!("{} timed out", cmd_spec.program))??;
    ensure!(
        status.success(),
        "{} exited with {status}",
        cmd_spec.program
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn backend_detection_matrix() {
        assert_eq!(
            detect_wm_backend_with(true, false, true, false),
            WmBackend::Niri
        );
        assert_eq!(
            detect_wm_backend_with(true, false, false, true),
            WmBackend::None
        );
        assert_eq!(
            detect_wm_backend_with(false, true, false, true),
            WmBackend::OmniWm
        );
        assert_eq!(
            detect_wm_backend_with(false, true, true, false),
            WmBackend::None
        );
    }

    #[test]
    fn parses_omniwm_window_shapes() {
        let json = r#"{
            "result": {
                "payload": {
                    "windows": [
                        {
                            "id": 101,
                            "title": "● [local] redox",
                            "app": { "name": "kitty", "bundleId": "net.kovidgoyal.kitty" },
                            "isFocused": true
                        },
                        {
                            "id": "202",
                            "title": "Docs",
                            "app_id": "rex.aspen1.docs",
                            "focused": false
                        }
                    ]
                }
            }
        }"#
        .as_bytes();
        let parsed = parse_omniwm_windows(json);
        assert_eq!(parsed.len(), 2);
        assert_eq!(parsed[0].id, 101);
        assert_eq!(parsed[0].app_id.as_deref(), Some("net.kovidgoyal.kitty"));
        assert!(parsed[0].is_focused);
        assert_eq!(parsed[1].id, 202);
        assert_eq!(parsed[1].app_id.as_deref(), Some("rex.aspen1.docs"));
        assert!(!parsed[1].is_focused);
    }

    #[test]
    fn desktop_open_clipboard_and_notification_commands_by_os() {
        let linux_open = build_open_desktop_command_for_os("https://example.com", false).unwrap();
        assert_eq!(linux_open.program, "xdg-open");
        assert_eq!(linux_open.args, vec!["https://example.com"]);

        let mac_open = build_open_desktop_command_for_os("https://example.com", true).unwrap();
        assert_eq!(mac_open.program, "open");
        assert_eq!(mac_open.args, vec!["https://example.com"]);

        assert!(build_open_desktop_command_for_os("-flag", false).is_err());
        assert_eq!(clipboard_program_for_os(false), "wl-copy");
        assert_eq!(clipboard_program_for_os(true), "pbcopy");

        let mac_notify = build_notification_command_for_os("Rex", "Build \"ok\"", "critical", true);
        assert_eq!(mac_notify.program, "osascript");
        assert_eq!(mac_notify.args[2], "Rex");
        assert_eq!(mac_notify.args[3], "Build \"ok\"");

        let linux_notify = build_notification_command_for_os("Rex", "Done", "low", false);
        assert_eq!(linux_notify.program, "notify-send");
        assert!(linux_notify.args.contains(&"--".to_owned()));
    }

    #[test]
    fn checks_command_on_path() {
        use std::os::unix::fs::PermissionsExt;
        let tmp = tempfile::tempdir().unwrap();
        let bin = tmp.path().join("omniwmctl");
        std::fs::write(&bin, b"#!/bin/sh\nexit 0\n").unwrap();
        std::fs::set_permissions(&bin, std::fs::Permissions::from_mode(0o755)).unwrap();

        assert!(command_on_path_in(
            "omniwmctl",
            Some(tmp.path().to_str().unwrap())
        ));
        assert!(!command_on_path_in(
            "missing-tool",
            Some(tmp.path().to_str().unwrap())
        ));
    }

    #[test]
    fn omniwm_cocoa_windows_correlate_via_osc2_title_and_choose_parses() {
        let opaque_json = r#"{
            "result": {
                "payload": {
                    "windows": [
                        {
                            "id": "ow_QzgyNzBFNjQtQkRGOS00MDlELThBNDYtRTZBNEY1QTg5MDI1OjU5MDoyMQ",
                            "windowId": 21,
                            "app": { "bundleId": "net.kovidgoyal.kitty", "name": "kitty" },
                            "title": "● [aspen1] redox — cargo test",
                            "isFocused": true
                        }
                    ]
                }
            }
        }"#
        .as_bytes();
        let windows = parse_omniwm_windows(opaque_json);
        assert_eq!(windows.len(), 1);
        assert_eq!(windows[0].id, 21);
        assert_eq!(
            windows[0].wm_id,
            "ow_QzgyNzBFNjQtQkRGOS00MDlELThBNDYtRTZBNEY1QTg5MDI1OjU5MDoyMQ"
        );
        assert_eq!(
            wm_window_rex_app_id(&windows[0]).as_deref(),
            Some("rex.aspen1.redox")
        );
        let hit = find_wm_window_by_app_ids(&windows, &["rex.aspen1.redox".to_owned()]).unwrap();
        assert_eq!(hit.id, 21);
        assert_eq!(
            hit.wm_id,
            "ow_QzgyNzBFNjQtQkRGOS00MDlELThBNDYtRTZBNEY1QTg5MDI1OjU5MDoyMQ"
        );

        let rows = vec!["first".to_owned(), "second".to_owned()];
        assert_eq!(
            parse_choose_output(b"second\n", &rows, false),
            MenuPickOutcome::SelectedIndex(1)
        );
        assert_eq!(
            parse_choose_output(b"custom-val\n", &rows, true),
            MenuPickOutcome::CustomText("custom-val".to_owned())
        );
        assert_eq!(
            parse_choose_output(b"custom-val\n", &rows, false),
            MenuPickOutcome::Cancelled
        );
        assert_eq!(build_choose_args("rex>"), vec!["-p", "rex>"]);
    }

    #[test]
    fn parses_omniwm_focus_subscription_events() {
        let subscribed = r#"{"kind":"subscribe","ok":true,"result":{"kind":"subscribed","payload":{"channels":["focus"]}}}"#;
        assert_eq!(parse_omniwm_focus_event(subscribed), None);

        let kitty_rex = r#"{"channel":"focus","kind":"event","ok":true,"result":{"kind":"focused-window","payload":{"window":{"app":{"bundleId":"net.kovidgoyal.kitty","name":"kitty"},"id":"ow_abc","title":"● [britton-desktop] kiln — agy ~/g/O/kiln"}}}}"#;
        assert_eq!(
            parse_omniwm_focus_event(kitty_rex),
            Some(Some("rex.britton-desktop.kiln".to_owned()))
        );

        let safari = r#"{"channel":"focus","kind":"event","ok":true,"result":{"kind":"focused-window","payload":{"window":{"app":{"bundleId":"com.apple.Safari","name":"Safari"},"id":"ow_def","title":"Zulip"}}}}"#;
        assert_eq!(
            parse_omniwm_focus_event(safari),
            Some(Some("com.apple.Safari".to_owned()))
        );

        let cleared = r#"{"channel":"focus","kind":"event","ok":true,"result":{"kind":"focused-window","payload":{"window":null}}}"#;
        assert_eq!(parse_omniwm_focus_event(cleared), Some(None));
    }
}
