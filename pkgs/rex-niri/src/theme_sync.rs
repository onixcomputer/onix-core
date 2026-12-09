//! Canonical desktop <-> Pixel live theme state persistence, allowlist validation,
//! and detached `onix-theme apply` dispatch.

use std::io::Write as _;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, bail, ensure};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::endpoint::runtime_dir;

pub const THEME_STATE_FILE_ENV: &str = "ONIX_THEME_STATE_FILE";
pub const THEME_APPLY_BIN_ENV: &str = "ONIX_THEME_APPLY_BIN";

pub const AVAILABLE_PACKS: &[&str] = &[
    "op-xy",
    "op-1-field",
    "braun-tp1",
    "e-ink-focus",
    "kanagawa",
    "tokyo-night",
];

pub const AVAILABLE_MODES: &[&str] = &["dark", "light"];
pub const AVAILABLE_DENSITIES: &[&str] = &["compact", "studio", "zen"];
pub const AVAILABLE_SHADERS: &[&str] = &["none", "subtle-grain", "crt-lottes"];

/// Canonical theme state persisted at `$XDG_STATE_HOME/onix-theme/state.json`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ThemeState {
    pub pack: String,
    pub mode: String,
    pub density: String,
    pub shader: String,
    pub source: String,
    pub updated_at: u64,
}

impl Default for ThemeState {
    fn default() -> Self {
        Self {
            pack: "op-xy".to_owned(),
            mode: "dark".to_owned(),
            density: "studio".to_owned(),
            shader: "none".to_owned(),
            source: "default".to_owned(),
            updated_at: 0,
        }
    }
}

/// Validates a theme pack against the strict allowlist and returns the canonical static slice.
pub fn validate_pack(raw: &str) -> Result<&'static str> {
    AVAILABLE_PACKS
        .iter()
        .copied()
        .find(|&allowed| allowed == raw)
        .with_context(|| {
            format!(
                "invalid theme pack {raw:?} (allowed: {})",
                AVAILABLE_PACKS.join(", ")
            )
        })
}

/// Infers the default color mode for an allowlisted theme pack.
pub fn default_mode_for_pack(pack: &str) -> &'static str {
    match pack {
        "op-1-field" | "e-ink-focus" => "light",
        _ => "dark",
    }
}

/// Validates a theme mode (`dark` or `light`) against the strict allowlist.
pub fn validate_mode(raw: &str) -> Result<&'static str> {
    AVAILABLE_MODES
        .iter()
        .copied()
        .find(|&allowed| allowed == raw)
        .with_context(|| {
            format!(
                "invalid theme mode {raw:?} (allowed: {})",
                AVAILABLE_MODES.join(", ")
            )
        })
}

/// Validates a UI density (`compact`, `studio`, or `zen`) against the strict allowlist.
pub fn validate_density(raw: &str) -> Result<&'static str> {
    AVAILABLE_DENSITIES
        .iter()
        .copied()
        .find(|&allowed| allowed == raw)
        .with_context(|| {
            format!(
                "invalid theme density {raw:?} (allowed: {})",
                AVAILABLE_DENSITIES.join(", ")
            )
        })
}

/// Validates a compositor shader (`none`, `subtle-grain`, or `crt-lottes`) against the strict allowlist.
pub fn validate_shader(raw: &str) -> Result<&'static str> {
    AVAILABLE_SHADERS
        .iter()
        .copied()
        .find(|&allowed| allowed == raw)
        .with_context(|| {
            format!(
                "invalid theme shader {raw:?} (allowed: {})",
                AVAILABLE_SHADERS.join(", ")
            )
        })
}

/// Validates a theme change `source` tag (`[a-z0-9_-]`, 1..=32 chars, no leading `-`).
pub fn validate_source(raw: &str) -> Result<String> {
    ensure!(!raw.is_empty(), "theme source must not be empty");
    ensure!(
        raw.len() <= 32,
        "theme source exceeds maximum length of 32 characters"
    );
    ensure!(
        !raw.starts_with('-'),
        "theme source must not start with '-'"
    );
    ensure!(
        raw.bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_' || b == b'-'),
        "invalid theme source {raw:?} (allowed characters: [a-z0-9_-])"
    );
    Ok(raw.to_owned())
}

/// Validates every field of a [`ThemeState`] against the strict allowlists.
pub fn validate_theme_state(state: &ThemeState) -> Result<()> {
    validate_pack(&state.pack)?;
    validate_mode(&state.mode)?;
    validate_density(&state.density)?;
    validate_shader(&state.shader)?;
    validate_source(&state.source)?;
    Ok(())
}

/// Pure resolver for the theme state file path.
pub fn resolve_state_file_path_from(
    override_file: Option<&str>,
    xdg_state_home: Option<&str>,
    home: Option<&str>,
) -> PathBuf {
    if let Some(path) = override_file.map(str::trim).filter(|s| !s.is_empty()) {
        return PathBuf::from(path);
    }
    if let Some(dir) = xdg_state_home.map(str::trim).filter(|s| !s.is_empty()) {
        return PathBuf::from(dir).join("onix-theme").join("state.json");
    }
    if let Some(home_dir) = home.map(str::trim).filter(|s| !s.is_empty()) {
        return PathBuf::from(home_dir)
            .join(".local")
            .join("state")
            .join("onix-theme")
            .join("state.json");
    }
    runtime_dir().join("onix-theme").join("state.json")
}

/// Returns the configured canonical theme state path from environment variables.
pub fn theme_state_file_path() -> PathBuf {
    let override_file = std::env::var(THEME_STATE_FILE_ENV).ok();
    let xdg_state_home = std::env::var("XDG_STATE_HOME").ok();
    let home = std::env::var("HOME").ok();
    resolve_state_file_path_from(
        override_file.as_deref(),
        xdg_state_home.as_deref(),
        home.as_deref(),
    )
}

/// Pure resolver for the `onix-theme` apply binary from `ONIX_THEME_APPLY_BIN`.
/// Returns `None` when explicitly disabled (`"none"` or empty).
pub fn resolve_apply_bin_from(override_bin: Option<&str>) -> Option<PathBuf> {
    match override_bin {
        None => Some(PathBuf::from("onix-theme")),
        Some(raw) => {
            let trimmed = raw.trim();
            if trimmed.is_empty() || trimmed.eq_ignore_ascii_case("none") {
                None
            } else {
                Some(PathBuf::from(trimmed))
            }
        }
    }
}

/// Loads [`ThemeState`] from `path`, falling back safely to [`ThemeState::default`]
/// if the file does not exist, cannot be parsed, or contains invalid values.
pub fn load_theme_state_from_path(path: &Path) -> ThemeState {
    let Ok(raw) = std::fs::read(path) else {
        return ThemeState::default();
    };
    let Ok(parsed) = serde_json::from_slice::<ThemeState>(&raw) else {
        return ThemeState::default();
    };
    if validate_theme_state(&parsed).is_err() {
        return ThemeState::default();
    }
    parsed
}

/// Loads [`ThemeState`] from the environment-configured canonical state file.
pub fn load_theme_state() -> ThemeState {
    load_theme_state_from_path(&theme_state_file_path())
}

static THEME_ATOMIC_WRITE_SEQ: AtomicU64 = AtomicU64::new(0);

/// Atomically persists `state` to `path` via temp file + rename with `0600` permissions.
pub fn save_theme_state_to_path(path: &Path, state: &ThemeState) -> Result<()> {
    validate_theme_state(state)?;
    let mut bytes = serde_json::to_vec_pretty(state).context("failed to serialize ThemeState")?;
    bytes.push(b'\n');

    if let Some(parent) = path.parent()
        && !parent.as_os_str().is_empty()
        && !parent.exists()
    {
        std::fs::create_dir_all(parent)
            .with_context(|| format!("failed to create theme state dir {}", parent.display()))?;
        let _ = std::fs::set_permissions(parent, std::fs::Permissions::from_mode(0o700));
    }

    let seq = THEME_ATOMIC_WRITE_SEQ.fetch_add(1, Ordering::Relaxed);
    let stem = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("state.json");
    let tmp = path.with_file_name(format!(".{stem}.tmp.{}.{seq}", std::process::id()));
    let mut file = std::fs::OpenOptions::new()
        .create_new(true)
        .write(true)
        .mode(0o600)
        .open(&tmp)
        .with_context(|| format!("failed to create temp theme state file {}", tmp.display()))?;

    let write_res = (|| {
        file.write_all(&bytes)?;
        file.sync_all()?;
        drop(file);
        std::fs::rename(&tmp, path)?;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
        Ok::<(), std::io::Error>(())
    })();

    if let Err(err) = write_res {
        let _ = std::fs::remove_file(&tmp);
        return Err(err)
            .with_context(|| format!("failed to atomically write {}", path.display()));
    }
    Ok(())
}

/// Returns current Unix epoch timestamp in seconds.
pub fn now_epoch_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

fn optional_string_field<'a>(obj: &'a serde_json::Map<String, Value>, key: &str) -> Result<Option<&'a str>> {
    match obj.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) => Ok(Some(s.as_str())),
        Some(_) => bail!("field '{key}' must be a string"),
    }
}

/// Validates a `POST /api/action/theme` JSON payload against strict allowlists and
/// computes the next [`ThemeState`].
pub fn parse_and_apply_theme_update(
    current: &ThemeState,
    req_val: &Value,
    now_secs: u64,
) -> Result<ThemeState> {
    let Some(obj) = req_val.as_object() else {
        bail!("theme payload must be a JSON object");
    };

    let pack_raw = match obj.get("pack") {
        Some(Value::String(s)) => s.as_str(),
        Some(_) => bail!("field 'pack' must be a string"),
        None => bail!("missing required string field 'pack'"),
    };
    let pack = validate_pack(pack_raw)?;

    let mode = match optional_string_field(obj, "mode")? {
        Some(m) => validate_mode(m)?,
        None => default_mode_for_pack(pack),
    };

    let density = match optional_string_field(obj, "density")? {
        Some(d) => validate_density(d)?,
        None => validate_density(&current.density).unwrap_or("studio"),
    };

    let shader = match optional_string_field(obj, "shader")? {
        Some(s) => validate_shader(s)?,
        None => validate_shader(&current.shader).unwrap_or("none"),
    };

    let source = match optional_string_field(obj, "source")? {
        Some(s) => validate_source(s)?,
        None => "api".to_owned(),
    };

    let updated_at = now_secs.max(current.updated_at.saturating_add(1));

    Ok(ThemeState {
        pack: pack.to_owned(),
        mode: mode.to_owned(),
        density: density.to_owned(),
        shader: shader.to_owned(),
        source,
        updated_at,
    })
}

/// Renders the `GET /api/theme` response JSON with current state and `available_packs`.
pub fn render_theme_api_json(state: &ThemeState) -> Value {
    json!({
        "pack": state.pack,
        "mode": state.mode,
        "density": state.density,
        "shader": state.shader,
        "source": state.source,
        "updated_at": state.updated_at,
        "available_packs": AVAILABLE_PACKS,
    })
}

/// Builds the strictly validated `onix-theme` argument vector (never invoking a shell).
pub fn build_apply_argv(state: &ThemeState) -> Result<Vec<String>> {
    let pack = validate_pack(&state.pack)?;
    let mode = validate_mode(&state.mode)?;
    let density = validate_density(&state.density)?;
    let shader = validate_shader(&state.shader)?;
    let source = validate_source(&state.source)?;
    Ok(vec![
        "apply".to_owned(),
        "--no-notify-daemon".to_owned(),
        "--pack".to_owned(),
        pack.to_owned(),
        "--mode".to_owned(),
        mode.to_owned(),
        "--density".to_owned(),
        density.to_owned(),
        "--shader".to_owned(),
        shader.to_owned(),
        "--source".to_owned(),
        source,
    ])
}

/// Runtime configuration for theme sync state persistence and `onix-theme` dispatch.
#[derive(Debug, Clone, Default)]
pub struct ThemeSyncConfig {
    pub state_file: Option<PathBuf>,
    /// `None` => resolve from `ONIX_THEME_APPLY_BIN` (default `"onix-theme"`);
    /// `Some(None)` => disabled (`none`);
    /// `Some(Some(path))` => explicit apply binary path.
    pub apply_bin_override: Option<Option<PathBuf>>,
}

impl ThemeSyncConfig {
    pub fn effective_state_file(&self) -> PathBuf {
        self.state_file
            .clone()
            .unwrap_or_else(theme_state_file_path)
    }

    pub fn effective_apply_bin(&self) -> Option<PathBuf> {
        match &self.apply_bin_override {
            Some(explicit) => explicit.clone(),
            None => resolve_apply_bin_from(std::env::var(THEME_APPLY_BIN_ENV).ok().as_deref()),
        }
    }

    pub fn load_state(&self) -> ThemeState {
        load_theme_state_from_path(&self.effective_state_file())
    }

    pub fn save_state(&self, state: &ThemeState) -> Result<()> {
        save_theme_state_to_path(&self.effective_state_file(), state)
    }

    /// Spawns detached `onix-theme apply --no-notify-daemon ...` when `state.source != "desktop"`
    /// and the configured apply binary is available.
    ///
    /// Returns `Ok(true)` if a detached child process was spawned, `Ok(false)` if skipped
    /// (`source == "desktop"`, apply bin disabled, or binary not found on `PATH`).
    pub fn spawn_apply_if_needed(&self, state: &ThemeState) -> Result<bool> {
        if state.source == "desktop" {
            return Ok(false);
        }
        let Some(bin) = self.effective_apply_bin() else {
            return Ok(false);
        };
        let argv = build_apply_argv(state)?;

        match tokio::process::Command::new(&bin)
            .args(&argv)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .kill_on_drop(false)
            .spawn()
        {
            Ok(mut child) => {
                // Reap the detached child asynchronously so the daemon never leaves zombies.
                tokio::spawn(async move {
                    let _ = child.wait().await;
                });
                Ok(true)
            }
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(false),
            Err(err) => Err(err)
                .with_context(|| format!("failed to spawn detached {}", bin.display())),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn default_theme_state_matches_schema_when_file_missing() {
        let dir = tempfile::tempdir().unwrap();
        let missing = dir.path().join("onix-theme/state.json");
        let loaded = load_theme_state_from_path(&missing);
        assert_eq!(
            loaded,
            ThemeState {
                pack: "op-xy".to_owned(),
                mode: "dark".to_owned(),
                density: "studio".to_owned(),
                shader: "none".to_owned(),
                source: "default".to_owned(),
                updated_at: 0,
            }
        );
    }

    #[test]
    fn resolves_state_file_and_apply_bin_precedence() {
        assert_eq!(
            resolve_state_file_path_from(
                Some("/custom/theme.json"),
                Some("/xdg"),
                Some("/home/user")
            ),
            PathBuf::from("/custom/theme.json")
        );
        assert_eq!(
            resolve_state_file_path_from(None, Some("/xdg/state"), Some("/home/user")),
            PathBuf::from("/xdg/state/onix-theme/state.json")
        );
        assert_eq!(
            resolve_state_file_path_from(None, None, Some("/home/user")),
            PathBuf::from("/home/user/.local/state/onix-theme/state.json")
        );

        assert_eq!(
            resolve_apply_bin_from(None),
            Some(PathBuf::from("onix-theme"))
        );
        assert_eq!(resolve_apply_bin_from(Some("none")), None);
        assert_eq!(resolve_apply_bin_from(Some("NONE")), None);
        assert_eq!(resolve_apply_bin_from(Some("  ")), None);
        assert_eq!(
            resolve_apply_bin_from(Some("/usr/local/bin/onix-theme")),
            Some(PathBuf::from("/usr/local/bin/onix-theme"))
        );
    }

    #[test]
    fn validates_allowlists_and_rejects_injection_attempts() {
        for pack in AVAILABLE_PACKS {
            assert_eq!(validate_pack(pack).unwrap(), *pack);
        }
        assert_eq!(default_mode_for_pack("op-1-field"), "light");
        assert_eq!(default_mode_for_pack("e-ink-focus"), "light");
        assert_eq!(default_mode_for_pack("op-xy"), "dark");
        assert_eq!(default_mode_for_pack("braun-tp1"), "dark");
        assert_eq!(default_mode_for_pack("kanagawa"), "dark");
        assert_eq!(default_mode_for_pack("tokyo-night"), "dark");

        assert!(validate_pack("op-xy; rm -rf /").is_err());
        assert!(validate_pack("unknown-pack").is_err());
        assert!(validate_mode("sepia").is_err());
        assert!(validate_density("huge").is_err());
        assert!(validate_shader("$(id)").is_err());
        assert!(validate_source("").is_err());
        assert!(validate_source("-flag").is_err());
        assert!(validate_source("pixel;id").is_err());
        assert!(validate_source("UPPERCASE").is_err());
        assert!(validate_source(&"a".repeat(33)).is_err());
        assert_eq!(validate_source("pixel_9-pro").unwrap(), "pixel_9-pro");
    }

    #[test]
    fn parses_update_with_mode_inference_and_current_defaults() {
        let current = ThemeState {
            pack: "op-xy".to_owned(),
            mode: "dark".to_owned(),
            density: "compact".to_owned(),
            shader: "subtle-grain".to_owned(),
            source: "desktop".to_owned(),
            updated_at: 100,
        };

        // Omitting mode infers light for op-1-field; omitting density/shader preserves current.
        let next = parse_and_apply_theme_update(
            &current,
            &json!({ "pack": "op-1-field", "source": "pixel" }),
            1796832860,
        )
        .unwrap();
        assert_eq!(next.pack, "op-1-field");
        assert_eq!(next.mode, "light");
        assert_eq!(next.density, "compact");
        assert_eq!(next.shader, "subtle-grain");
        assert_eq!(next.source, "pixel");
        assert_eq!(next.updated_at, 1796832860);

        // Same-second update advances updated_at monotonically.
        let next2 = parse_and_apply_theme_update(
            &next,
            &json!({ "pack": "e-ink-focus", "density": "zen", "shader": "none", "source": "darkman" }),
            1796832860,
        )
        .unwrap();
        assert_eq!(next2.pack, "e-ink-focus");
        assert_eq!(next2.mode, "light");
        assert_eq!(next2.density, "zen");
        assert_eq!(next2.shader, "none");
        assert_eq!(next2.source, "darkman");
        assert_eq!(next2.updated_at, 1796832861);
    }

    #[test]
    fn atomic_write_persists_with_0600_permissions_and_reloads() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("onix-theme/state.json");
        let state = ThemeState {
            pack: "kanagawa".to_owned(),
            mode: "dark".to_owned(),
            density: "zen".to_owned(),
            shader: "crt-lottes".to_owned(),
            source: "pixel".to_owned(),
            updated_at: 1796832860,
        };
        save_theme_state_to_path(&path, &state).unwrap();

        let mode = std::fs::metadata(&path).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);
        assert_eq!(load_theme_state_from_path(&path), state);

        // Ensure no stray temp files remain in directory.
        let entries: Vec<_> = std::fs::read_dir(path.parent().unwrap())
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        assert_eq!(entries, vec!["state.json".to_owned()]);
    }

    #[tokio::test]
    async fn spawn_apply_runs_only_for_non_desktop_source_with_exact_argv() {
        let dir = tempfile::tempdir().unwrap();
        let marker = dir.path().join("args.txt");
        let script = dir.path().join("fake-onix-theme");
        std::fs::write(
            &script,
            format!(
                "#!/bin/sh\nprintf '%s\\n' \"$@\" > {}\n",
                marker.display()
            ),
        )
        .unwrap();
        std::fs::set_permissions(&script, std::fs::Permissions::from_mode(0o755)).unwrap();

        let cfg = ThemeSyncConfig {
            state_file: Some(dir.path().join("state.json")),
            apply_bin_override: Some(Some(script)),
        };

        // source == "desktop" must NOT spawn apply.
        let desktop_state = ThemeState {
            pack: "braun-tp1".to_owned(),
            mode: "dark".to_owned(),
            density: "studio".to_owned(),
            shader: "none".to_owned(),
            source: "desktop".to_owned(),
            updated_at: 10,
        };
        assert!(!cfg.spawn_apply_if_needed(&desktop_state).unwrap());
        assert!(!marker.exists());

        // source == "pixel" MUST spawn apply with exact allowlisted args.
        let pixel_state = ThemeState {
            pack: "op-1-field".to_owned(),
            mode: "light".to_owned(),
            density: "zen".to_owned(),
            shader: "subtle-grain".to_owned(),
            source: "pixel".to_owned(),
            updated_at: 11,
        };
        assert!(cfg.spawn_apply_if_needed(&pixel_state).unwrap());

        tokio::time::timeout(std::time::Duration::from_secs(3), async {
            loop {
                if let Ok(content) = std::fs::read_to_string(&marker)
                    && content.contains("--source")
                {
                    return content;
                }
                tokio::time::sleep(std::time::Duration::from_millis(20)).await;
            }
        })
        .await
        .map(|content| {
            let lines: Vec<&str> = content.lines().collect();
            assert_eq!(
                lines,
                vec![
                    "apply",
                    "--no-notify-daemon",
                    "--pack",
                    "op-1-field",
                    "--mode",
                    "light",
                    "--density",
                    "zen",
                    "--shader",
                    "subtle-grain",
                    "--source",
                    "pixel",
                ]
            );
        })
        .expect("timed out waiting for fake onix-theme apply script");
    }
}
