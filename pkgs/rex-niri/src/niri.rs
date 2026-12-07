//! Niri IPC window query, focus helpers, and event-stream watcher (`niri msg`).

use std::collections::HashMap;
use std::os::unix::fs::FileTypeExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime};

use anyhow::{Context, Result, bail};
use serde::Deserialize;
use serde_json::Value;
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::process::Command;
use tokio::sync::{Mutex, mpsc, watch};

use crate::endpoint::runtime_dir;

/// Minimal representation of a window from `niri msg -j windows`.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct NiriWindow {
    pub id: u64,
    #[serde(default)]
    pub app_id: Option<String>,
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub is_focused: bool,
}

/// Discovers a `niri.wayland-*.sock` socket in `dir` when `NIRI_SOCKET` is unset.
pub fn discover_niri_socket_in(dir: &Path) -> Option<PathBuf> {
    let entries = std::fs::read_dir(dir).ok()?;
    let mut best: Option<(SystemTime, PathBuf)> = None;
    for entry in entries.flatten() {
        let path = entry.path();
        let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
            continue;
        };
        if !name.starts_with("niri.wayland-") || !name.ends_with(".sock") {
            continue;
        }
        let Ok(meta) = entry.metadata() else {
            continue;
        };
        if !meta.file_type().is_socket() {
            continue;
        }
        let mtime = meta.modified().unwrap_or(SystemTime::UNIX_EPOCH);
        if best
            .as_ref()
            .is_none_or(|(prev_t, prev_p)| mtime > *prev_t || (mtime == *prev_t && path > *prev_p))
        {
            best = Some((mtime, path));
        }
    }
    best.map(|(_, path)| path)
}

fn niri_command() -> Command {
    let mut cmd = Command::new("niri");
    let has_env = std::env::var_os("NIRI_SOCKET").is_some_and(|v| !v.is_empty());
    if !has_env && let Some(sock) = discover_niri_socket_in(&runtime_dir()) {
        cmd.env("NIRI_SOCKET", sock);
    }
    cmd
}

/// Queries `niri msg -j windows` with a bounded timeout; returns empty if Niri is unavailable.
pub async fn list_windows(timeout: Duration) -> Vec<NiriWindow> {
    let Ok(Ok(output)) = tokio::time::timeout(
        timeout,
        niri_command()
            .args(["msg", "-j", "windows"])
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
    serde_json::from_slice::<Vec<NiriWindow>>(&output.stdout).unwrap_or_default()
}

/// Finds the first Niri window whose `app_id` matches any candidate in priority order.
pub fn find_window_by_app_ids<'a>(
    windows: &'a [NiriWindow],
    candidates: &[String],
) -> Option<&'a NiriWindow> {
    for candidate in candidates {
        if let Some(win) = windows
            .iter()
            .find(|w| w.app_id.as_deref() == Some(candidate.as_str()))
        {
            return Some(win);
        }
    }
    None
}

/// Queries `niri msg -j focused-window` with a bounded timeout; returns `None` if unavailable or unfocused.
pub async fn get_focused_window(timeout: Duration) -> Option<NiriWindow> {
    let Ok(Ok(output)) = tokio::time::timeout(
        timeout,
        niri_command()
            .args(["msg", "-j", "focused-window"])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .output(),
    )
    .await
    else {
        return None;
    };

    if !output.status.success() {
        return None;
    }
    serde_json::from_slice::<Option<NiriWindow>>(&output.stdout)
        .ok()
        .flatten()
}

/// Focuses a Niri window by ID.
pub async fn focus_window(id: u64) -> Result<()> {
    let output = tokio::time::timeout(
        Duration::from_secs(2),
        niri_command()
            .args(["msg", "action", "focus-window", "--id", &id.to_string()])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .output(),
    )
    .await
    .context("niri focus-window timed out")??;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        bail!("niri focus-window --id {id} failed: {}", stderr.trim());
    }
    Ok(())
}

/// Consumes the neighboring window into the focused column (`niri msg action consume-window-into-column`).
pub async fn consume_window_into_column() -> Result<()> {
    let output = tokio::time::timeout(
        Duration::from_secs(2),
        niri_command()
            .args(["msg", "action", "consume-window-into-column"])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .output(),
    )
    .await
    .context("niri consume-window-into-column timed out")??;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        bail!("niri consume-window-into-column failed: {}", stderr.trim());
    }
    Ok(())
}

/// Stateful parser for `niri msg -j event-stream` tracking currently focused `window_id` and `app_id`.
#[derive(Debug, Default)]
pub struct NiriFocusTracker {
    windows: HashMap<u64, NiriWindow>,
    focused_id: Option<u64>,
    focused_app_id: Option<String>,
}

impl NiriFocusTracker {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn focused_window_id(&self) -> Option<u64> {
        self.focused_id
    }

    pub fn focused_app_id(&self) -> Option<&str> {
        self.focused_app_id.as_deref()
    }

    fn recompute_focused_app_id(&mut self) -> Option<Option<String>> {
        let next = self
            .focused_id
            .and_then(|id| self.windows.get(&id))
            .and_then(|w| w.app_id.clone());
        if next != self.focused_app_id {
            self.focused_app_id = next.clone();
            Some(next)
        } else {
            None
        }
    }

    /// Processes a single JSON line from `niri msg -j event-stream`.
    /// Returns `Some(new_focused_app_id)` if the focused `app_id` changed.
    pub fn apply_event_line(&mut self, line: &str) -> Option<Option<String>> {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            return None;
        }
        let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
            return None;
        };

        if let Some(windows_val) = val.get("WindowsChanged").and_then(|v| v.get("windows")) {
            if let Ok(windows) = serde_json::from_value::<Vec<NiriWindow>>(windows_val.clone()) {
                self.windows.clear();
                self.focused_id = None;
                for win in windows {
                    if win.is_focused {
                        self.focused_id = Some(win.id);
                    }
                    self.windows.insert(win.id, win);
                }
                return self.recompute_focused_app_id();
            }
            return None;
        }

        if let Some(win_val) = val
            .get("WindowOpenedOrChanged")
            .and_then(|v| v.get("window"))
        {
            if let Ok(win) = serde_json::from_value::<NiriWindow>(win_val.clone()) {
                if win.is_focused {
                    self.focused_id = Some(win.id);
                } else if self.focused_id == Some(win.id) {
                    // Window lost focus flag during update without WindowFocusChanged yet.
                    self.focused_id = None;
                }
                self.windows.insert(win.id, win);
                return self.recompute_focused_app_id();
            }
            return None;
        }

        if let Some(closed_id) = val
            .get("WindowClosed")
            .and_then(|v| v.get("id"))
            .and_then(Value::as_u64)
        {
            self.windows.remove(&closed_id);
            if self.focused_id == Some(closed_id) {
                self.focused_id = None;
            }
            return self.recompute_focused_app_id();
        }

        if let Some(wfc) = val.get("WindowFocusChanged") {
            let new_id = wfc.get("id").and_then(Value::as_u64);
            if let Some(prev_id) = self.focused_id
                && let Some(prev_win) = self.windows.get_mut(&prev_id)
            {
                prev_win.is_focused = false;
            }
            self.focused_id = new_id;
            if let Some(id) = new_id
                && let Some(win) = self.windows.get_mut(&id)
            {
                win.is_focused = true;
            }
            return self.recompute_focused_app_id();
        }

        None
    }
}

/// Continuously watches `niri msg -j event-stream`, updating `focused_app_id` and emitting
/// focus changes on `focus_tx`. Reconnects with exponential backoff if Niri restarts.
pub async fn run_niri_focus_watcher(
    focused_app_id: Arc<Mutex<Option<String>>>,
    focus_tx: mpsc::UnboundedSender<Option<String>>,
    mut shutdown: watch::Receiver<bool>,
) {
    const MAX_BACKOFF: Duration = Duration::from_secs(30);
    let mut backoff = Duration::from_secs(1);

    loop {
        if *shutdown.borrow() {
            break;
        }

        let started = Instant::now();
        let mut child = match niri_command()
            .args(["msg", "-j", "event-stream"])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .spawn()
        {
            Ok(c) => c,
            Err(_) => {
                tokio::select! {
                    _ = tokio::time::sleep(backoff) => {}
                    _ = shutdown.changed() => break,
                }
                backoff = (backoff * 2).min(MAX_BACKOFF);
                continue;
            }
        };

        let Some(stdout) = child.stdout.take() else {
            let _ = child.kill().await;
            tokio::select! {
                _ = tokio::time::sleep(backoff) => {}
                _ = shutdown.changed() => break,
            }
            backoff = (backoff * 2).min(MAX_BACKOFF);
            continue;
        };

        let mut reader = BufReader::new(stdout).lines();
        let mut tracker = NiriFocusTracker::new();

        loop {
            tokio::select! {
                line_res = reader.next_line() => {
                    match line_res {
                        Ok(Some(line)) => {
                            if let Some(next_app_id) = tracker.apply_event_line(&line) {
                                {
                                    let mut guard = focused_app_id.lock().await;
                                    *guard = next_app_id.clone();
                                }
                                let _ = focus_tx.send(next_app_id);
                            }
                        }
                        Ok(None) | Err(_) => break,
                    }
                }
                _ = shutdown.changed() => {
                    let _ = child.kill().await;
                    let _ = child.wait().await;
                    return;
                }
            }
        }

        let _ = child.wait().await;
        {
            let mut guard = focused_app_id.lock().await;
            if guard.is_some() {
                *guard = None;
                let _ = focus_tx.send(None);
            }
        }

        if started.elapsed() >= Duration::from_secs(10) {
            backoff = Duration::from_secs(1);
        } else {
            backoff = (backoff * 2).min(MAX_BACKOFF);
        }

        tokio::select! {
            _ = tokio::time::sleep(backoff) => {}
            _ = shutdown.changed() => break,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_niri_windows_and_matches_app_id() {
        let json = r#"[
            {"id": 10, "app_id": "firefox", "title": "Docs", "is_focused": false},
            {"id": 42, "app_id": "rex.britton-desktop.redox", "title": "● [britton-desktop] redox", "is_focused": true}
        ]"#;
        let windows: Vec<NiriWindow> = serde_json::from_str(json).unwrap();
        let candidates = vec![
            "rex.britton-desktop.redox".to_owned(),
            "rex.britton-desktop.session-123".to_owned(),
        ];
        let hit = find_window_by_app_ids(&windows, &candidates).unwrap();
        assert_eq!(hit.id, 42);
    }

    #[test]
    fn discovers_niri_wayland_socket() {
        let tmp = tempfile::tempdir().unwrap();
        // Regular file is ignored; only Unix sockets match.
        std::fs::write(tmp.path().join("niri.wayland-0.sock"), b"").unwrap();
        assert!(discover_niri_socket_in(tmp.path()).is_none());

        let sock = tmp.path().join("niri.wayland-1.sock");
        let _listener = std::os::unix::net::UnixListener::bind(&sock).unwrap();
        assert_eq!(discover_niri_socket_in(tmp.path()), Some(sock));
    }

    #[test]
    fn focus_tracker_handles_niri_event_stream_safely() {
        let mut tracker = NiriFocusTracker::new();

        // Unknown event is safely ignored.
        assert_eq!(
            tracker.apply_event_line(r#"{"WorkspacesChanged":{"workspaces":[]}}"#),
            None
        );

        // Initial snapshot sets focused app_id.
        let change = tracker.apply_event_line(
            r#"{"WindowsChanged":{"windows":[{"id":1,"app_id":"firefox","is_focused":false},{"id":2,"app_id":"rex.local.redox","is_focused":true}]}}"#,
        );
        assert_eq!(change, Some(Some("rex.local.redox".to_owned())));
        assert_eq!(tracker.focused_window_id(), Some(2));
        assert_eq!(tracker.focused_app_id(), Some("rex.local.redox"));

        // Focus changes to another window.
        let change = tracker.apply_event_line(r#"{"WindowFocusChanged":{"id":1}}"#);
        assert_eq!(change, Some(Some("firefox".to_owned())));
        assert_eq!(tracker.focused_window_id(), Some(1));

        // New rex window opens focused.
        let change = tracker.apply_event_line(
            r#"{"WindowOpenedOrChanged":{"window":{"id":3,"app_id":"rex.aspen1.kiln","is_focused":true}}}"#,
        );
        assert_eq!(change, Some(Some("rex.aspen1.kiln".to_owned())));
        assert_eq!(tracker.focused_window_id(), Some(3));

        // Closing focused window clears focus.
        let change = tracker.apply_event_line(r#"{"WindowClosed":{"id":3}}"#);
        assert_eq!(change, Some(None));
        assert_eq!(tracker.focused_window_id(), None);
        assert_eq!(tracker.focused_app_id(), None);

        // Malformed JSON does not panic.
        assert_eq!(tracker.apply_event_line("{not-json"), None);
    }
}
