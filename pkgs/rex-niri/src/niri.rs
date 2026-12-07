//! Niri IPC window query and focus helpers (`niri msg`).

use std::os::unix::fs::FileTypeExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::{Duration, SystemTime};

use anyhow::{Context, Result, bail};
use serde::Deserialize;
use tokio::process::Command;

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
}
