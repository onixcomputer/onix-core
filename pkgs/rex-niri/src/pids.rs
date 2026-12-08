//! PID file tracking and safe signal dispatch for active `rex-attach` windows.

use std::io::Write as _;
#[cfg(target_os = "linux")]
use std::os::unix::fs::MetadataExt;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};

use anyhow::{Context, Result, ensure};

use crate::endpoint::fleet_dir;
use crate::validate::app_id_matches_candidates;

/// Returns `$XDG_RUNTIME_DIR/rex-fleet/pids`.
pub fn pids_dir() -> PathBuf {
    fleet_dir().join("pids")
}

/// Validates an `app_id` before using it as a PID filename stem.
pub fn validate_app_id(app_id: &str) -> Result<()> {
    ensure!(!app_id.is_empty(), "app_id must not be empty");
    ensure!(app_id.len() <= 192, "app_id exceeds 192 bytes");
    ensure!(
        !app_id.starts_with('.') && !app_id.starts_with('-'),
        "app_id {app_id:?} must not start with '.' or '-'"
    );
    ensure!(
        !app_id.contains(".."),
        "app_id {app_id:?} must not contain '..'"
    );
    ensure!(
        app_id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-')),
        "app_id {app_id:?} contains unsupported characters"
    );
    Ok(())
}

/// Returns `$XDG_RUNTIME_DIR/rex-fleet/pids/<app_id>.pid`.
pub fn pid_file_path_in(dir: &Path, app_id: &str) -> Result<PathBuf> {
    validate_app_id(app_id)?;
    Ok(dir.join(format!("{app_id}.pid")))
}

/// Returns `$XDG_RUNTIME_DIR/rex-fleet/pids/<app_id>.pid`.
pub fn pid_file_path(app_id: &str) -> Result<PathBuf> {
    pid_file_path_in(&pids_dir(), app_id)
}

/// Guard that creates `$XDG_RUNTIME_DIR/rex-fleet/pids/<app_id>.pid` (`0600`) and removes it on drop.
#[derive(Debug)]
pub struct PidFileGuard {
    path: PathBuf,
    pid: u32,
}

impl PidFileGuard {
    /// Writes `<pid>\n` into `<dir>/<app_id>.pid` with mode `0600`.
    pub fn create_in(dir: &Path, app_id: &str) -> Result<Self> {
        let path = pid_file_path_in(dir, app_id)?;
        if let Some(parent) = dir.parent()
            && parent.file_name().and_then(|n| n.to_str()) == Some("rex-fleet")
        {
            std::fs::create_dir_all(parent)?;
            let _ = std::fs::set_permissions(parent, std::fs::Permissions::from_mode(0o700));
        }
        std::fs::create_dir_all(dir)
            .with_context(|| format!("failed to create pids dir {}", dir.display()))?;
        std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))
            .with_context(|| format!("failed to chmod 0700 {}", dir.display()))?;

        let pid = std::process::id();
        let mut file = std::fs::OpenOptions::new()
            .create(true)
            .write(true)
            .truncate(true)
            .mode(0o600)
            .custom_flags(libc::O_NOFOLLOW)
            .open(&path)
            .with_context(|| format!("failed to open PID file {}", path.display()))?;
        writeln!(file, "{pid}")?;
        file.flush()?;
        Ok(Self { path, pid })
    }

    /// Writes `<pid>\n` into `$XDG_RUNTIME_DIR/rex-fleet/pids/<app_id>.pid` (`0600`).
    pub fn create(app_id: &str) -> Result<Self> {
        Self::create_in(&pids_dir(), app_id)
    }

    pub fn path(&self) -> &Path {
        &self.path
    }
}

impl Drop for PidFileGuard {
    fn drop(&mut self) {
        if let Ok(raw) = std::fs::read_to_string(&self.path)
            && raw.trim().parse::<u32>().ok() == Some(self.pid)
        {
            let _ = std::fs::remove_file(&self.path);
        }
    }
}

/// Verifies that a PID file names a live `rex-attach` process owned by the current effective UID.
pub fn verify_live_rex_attach_pid(pid_path: &Path) -> Option<libc::pid_t> {
    let raw = std::fs::read_to_string(pid_path).ok()?;
    let pid: libc::pid_t = raw.trim().parse().ok()?;
    if pid <= 0 || pid as u32 == std::process::id() {
        return None;
    }
    let current_uid = unsafe { libc::geteuid() };

    #[cfg(target_os = "linux")]
    {
        let proc_dir = PathBuf::from(format!("/proc/{pid}"));
        let meta = std::fs::metadata(&proc_dir).ok()?;
        if meta.uid() != current_uid {
            return None;
        }
        let cmdline = std::fs::read(proc_dir.join("cmdline")).ok()?;
        if !cmdline_is_rex_attach(&cmdline) {
            return None;
        }
    }

    #[cfg(not(target_os = "linux"))]
    {
        let output = std::process::Command::new("ps")
            .args(["-p", &pid.to_string(), "-o", "uid=,comm="])
            .stdin(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .output()
            .ok()?;
        if !output.status.success() {
            return None;
        }
        let line = String::from_utf8_lossy(&output.stdout);
        let mut parts = line.split_whitespace();
        let uid: u32 = parts.next()?.parse().ok()?;
        if uid != current_uid {
            return None;
        }
        let comm = parts.next()?;
        let base = Path::new(comm)
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("");
        if base != "rex-attach" && base != ".rex-attach-wrapped" {
            return None;
        }
    }

    if unsafe { libc::kill(pid, 0) } != 0 {
        return None;
    }
    Some(pid)
}

#[cfg(any(target_os = "linux", test))]
fn cmdline_is_rex_attach(cmdline: &[u8]) -> bool {
    let Some(argv0) = cmdline.split(|&b| b == 0).next().filter(|a| !a.is_empty()) else {
        return false;
    };
    let s = String::from_utf8_lossy(argv0);
    let base = Path::new(s.as_ref())
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("");
    base == "rex-attach" || base == ".rex-attach-wrapped"
}

fn send_signal(pid: libc::pid_t, sig: libc::c_int) -> bool {
    unsafe { libc::kill(pid, sig) == 0 }
}

/// Sends `sig` to the verified `rex-attach` process registered for `app_id`, pruning stale PID files.
pub fn signal_app_id_in(dir: &Path, app_id: &str, sig: libc::c_int) -> bool {
    let Ok(path) = pid_file_path_in(dir, app_id) else {
        return false;
    };
    if !path.exists() {
        return false;
    }
    match verify_live_rex_attach_pid(&path) {
        Some(pid) if send_signal(pid, sig) => true,
        _ => {
            let _ = std::fs::remove_file(&path);
            false
        }
    }
}

/// Sends `sig` to the verified `rex-attach` process registered for `app_id` under `$XDG_RUNTIME_DIR/rex-fleet/pids`.
pub fn signal_app_id(app_id: &str, sig: libc::c_int) -> bool {
    signal_app_id_in(&pids_dir(), app_id, sig)
}

/// Scans `dir/*.pid`, verifies each live `rex-attach` process owned by the current UID,
/// sends `sig`, and prunes stale PID files. Returns the number of signaled processes.
pub fn signal_all_rex_attach_in(dir: &Path, sig: libc::c_int) -> usize {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return 0;
    };
    let mut signaled = 0usize;
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|e| e.to_str()) != Some("pid") {
            continue;
        }
        match verify_live_rex_attach_pid(&path) {
            Some(pid) if send_signal(pid, sig) => {
                signaled += 1;
            }
            _ => {
                let _ = std::fs::remove_file(&path);
            }
        }
    }
    signaled
}

/// Scans `$XDG_RUNTIME_DIR/rex-fleet/pids/*.pid`, sends `sig` to live `rex-attach` processes,
/// and prunes stale PID files.
pub fn signal_all_rex_attach(sig: libc::c_int) -> usize {
    signal_all_rex_attach_in(&pids_dir(), sig)
}

fn matching_session_pid_files_in(dir: &Path, session_candidates: &[String]) -> Vec<PathBuf> {
    if session_candidates.is_empty() {
        return Vec::new();
    }
    let Ok(entries) = std::fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut matches = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|e| e.to_str()) != Some("pid") {
            continue;
        }
        let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else {
            continue;
        };
        if app_id_matches_candidates(stem, session_candidates) {
            matches.push(path);
        }
    }
    matches.sort();
    matches
}

/// Returns true if any verified live `rex-attach` PID file in `dir` matches `session_candidates`,
/// pruning any stale PID files encountered for those candidates.
pub fn has_live_rex_attach_for_candidates_in(dir: &Path, session_candidates: &[String]) -> bool {
    let mut any_live = false;
    for path in matching_session_pid_files_in(dir, session_candidates) {
        if verify_live_rex_attach_pid(&path).is_some() {
            any_live = true;
        } else {
            let _ = std::fs::remove_file(&path);
        }
    }
    any_live
}

/// Returns true if any verified live `rex-attach` PID file under `$XDG_RUNTIME_DIR/rex-fleet/pids`
/// matches `session_candidates`.
pub fn has_live_rex_attach_for_candidates(session_candidates: &[String]) -> bool {
    has_live_rex_attach_for_candidates_in(&pids_dir(), session_candidates)
}

/// Sends `sig` to every verified live `rex-attach` PID in `dir` matching `session_candidates`,
/// pruning stale PID files. Returns the number of signaled processes.
pub fn signal_session_rex_attach_in(
    dir: &Path,
    session_candidates: &[String],
    sig: libc::c_int,
) -> usize {
    let mut signaled = 0usize;
    for path in matching_session_pid_files_in(dir, session_candidates) {
        match verify_live_rex_attach_pid(&path) {
            Some(pid) if send_signal(pid, sig) => {
                signaled += 1;
            }
            _ => {
                let _ = std::fs::remove_file(&path);
            }
        }
    }
    signaled
}

/// Sends `sig` to every verified live `rex-attach` PID under `$XDG_RUNTIME_DIR/rex-fleet/pids`
/// matching `session_candidates`.
pub fn signal_session_rex_attach(session_candidates: &[String], sig: libc::c_int) -> usize {
    signal_session_rex_attach_in(&pids_dir(), session_candidates, sig)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pid_file_guard_writes_0600_and_cleans_up_on_drop() {
        let tmp = tempfile::tempdir().unwrap();
        let pids = tmp.path().join("rex-fleet").join("pids");
        let path = {
            let guard = PidFileGuard::create_in(&pids, "rex.local.redox").unwrap();
            let p = guard.path().to_path_buf();
            assert!(p.exists());
            let meta = std::fs::metadata(&p).unwrap();
            assert_eq!(meta.permissions().mode() & 0o777, 0o600);
            let contents = std::fs::read_to_string(&p).unwrap();
            assert_eq!(contents.trim().parse::<u32>().unwrap(), std::process::id());
            p
        };
        assert!(!path.exists());
    }

    #[test]
    fn rejects_invalid_app_id_and_prunes_non_rex_attach_pid() {
        let tmp = tempfile::tempdir().unwrap();
        assert!(pid_file_path_in(tmp.path(), "../escape").is_err());
        assert!(pid_file_path_in(tmp.path(), "-flag").is_err());
        assert!(pid_file_path_in(tmp.path(), "").is_err());

        // Current test process cmdline does not match "rex-attach", so signaling must reject & prune.
        let pid_path = tmp.path().join("rex.local.test.pid");
        std::fs::write(&pid_path, format!("{}\n", std::process::id())).unwrap();
        assert!(!signal_app_id_in(
            tmp.path(),
            "rex.local.test",
            libc::SIGUSR1
        ));
        assert!(!pid_path.exists());

        // Stale non-existent PID is also pruned by signal_all_rex_attach_in.
        let stale_path = tmp.path().join("rex.local.stale.pid");
        std::fs::write(&stale_path, "99999999\n").unwrap();
        assert_eq!(signal_all_rex_attach_in(tmp.path(), libc::SIGUSR2), 0);
        assert!(!stale_path.exists());
    }

    #[test]
    fn cmdline_check_matches_wrapped_and_direct_rex_attach() {
        assert!(cmdline_is_rex_attach(
            b"/nix/store/abc-rex-niri/bin/rex-attach\0--host\0local\0"
        ));
        assert!(cmdline_is_rex_attach(
            b"/nix/store/abc-rex-niri/bin/.rex-attach-wrapped\0--host\0local\0"
        ));
        assert!(cmdline_is_rex_attach(b"rex-attach\0"));
        assert!(!cmdline_is_rex_attach(b"/bin/bash\0-c\0rex-attach\0"));
        assert!(!cmdline_is_rex_attach(b"/usr/bin/python3\0rex-attach\0"));
    }

    #[test]
    fn matches_session_and_block_pid_files_only() {
        let tmp = tempfile::tempdir().unwrap();
        std::fs::write(tmp.path().join("rex.local.redox.pid"), "99999999\n").unwrap();
        std::fs::write(
            tmp.path().join("rex.local.redox.a3f9f5ff.pid"),
            "99999999\n",
        )
        .unwrap();
        std::fs::write(tmp.path().join("rex.local.redox2.pid"), "99999999\n").unwrap();

        let candidates = vec!["rex.local.redox".to_owned()];
        let matched = matching_session_pid_files_in(tmp.path(), &candidates);
        assert_eq!(matched.len(), 2);
        assert!(!has_live_rex_attach_for_candidates_in(
            tmp.path(),
            &candidates
        ));
        // Stale matched files pruned; unrelated rex.local.redox2.pid untouched.
        assert!(!tmp.path().join("rex.local.redox.pid").exists());
        assert!(!tmp.path().join("rex.local.redox.a3f9f5ff.pid").exists());
        assert!(tmp.path().join("rex.local.redox2.pid").exists());
    }
}
