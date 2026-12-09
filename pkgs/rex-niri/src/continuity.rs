//! Cross-device Continuity state store shared between `rex-niri daemon`, Port Mesh HTTP/SSE
//! (`/api/continuity/*`), Android companion (`OnixResearch/rex-android`), and Niri/Noctalia CLI.

use std::collections::{HashMap, HashSet, VecDeque};
use std::io::{Read as _, Write as _};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

use anyhow::{Context, Result, bail, ensure};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::sync::broadcast;

use crate::endpoint::{local_hostname, runtime_dir};
use crate::status::now_epoch_ms;
use crate::validate::{generate_uuid_v4, is_local_host_label, sanitize_ui_text};

pub const PRESENCE_TTL_MS: u64 = 10 * 60 * 1000;
pub const PENDING_REPLY_TTL_MS: u64 = 5 * 60 * 1000;
pub const MAX_DEVICES: usize = 32;
pub const MAX_CLIPBOARD_HISTORY: usize = 15;
pub const MAX_CONTINUITY_CLIPBOARD_BYTES: usize = 128 * 1024;
pub const MAX_NOTIFS_PER_DEVICE: usize = 32;
pub const MAX_PENDING_REPLIES: usize = 32;
pub const MAX_FILE_DROPS: usize = 16;
pub const MAX_FILE_DROP_BYTES: usize = 16 * 1024 * 1024;
const MAX_FILENAME_CHARS: usize = 120;
const BROADCAST_CAPACITY: usize = 64;

static DROP_TMP_SEQ: AtomicU64 = AtomicU64::new(0);
static ID_FALLBACK_SEQ: AtomicU64 = AtomicU64::new(0);

/// Active activity/presence reported by a device (Linux desktop, macOS laptop, Android phone).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct DevicePresence {
    pub device_id: String,
    pub device_name: String,
    pub platform: String,
    pub active: bool,
    pub kind: String,
    pub title: String,
    #[serde(default)]
    pub subtitle: Option<String>,
    #[serde(default)]
    pub url: Option<String>,
    #[serde(default)]
    pub host: Option<String>,
    #[serde(default)]
    pub session_id: Option<String>,
    #[serde(default)]
    pub package_name: Option<String>,
    pub updated_ms: u64,
}

/// One entry in the 15-item cross-device universal clipboard ring.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ClipboardEntry {
    pub id: String,
    pub source: String,
    pub mime: String,
    pub text: String,
    pub preview: String,
    pub is_otp: bool,
    pub ts_ms: u64,
}

/// Active notification mirrored from a mobile device (e.g., Pixel `comet`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct MirroredNotification {
    pub key: String,
    pub device_id: String,
    pub package_name: String,
    pub app_label: String,
    pub title: String,
    pub text: String,
    #[serde(default)]
    pub otp_code: Option<String>,
    #[serde(default)]
    pub can_reply: bool,
    pub ts_ms: u64,
}

/// Queued quick-reply waiting to be dispatched by the target device's notification listener.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PendingReply {
    pub reply_id: String,
    pub device_id: String,
    pub notif_key: String,
    pub text: String,
    pub ts_ms: u64,
}

/// Metadata for a completed desktop drop or pending outgoing phone drop.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct FileDropRecord {
    pub drop_id: String,
    pub from_device: String,
    pub target_device: String,
    pub filename: String,
    pub mime: String,
    pub size_bytes: usize,
    #[serde(default)]
    pub saved_path: Option<String>,
    #[serde(default)]
    pub download_url: Option<String>,
    pub ts_ms: u64,
}

/// Outcome of replacing a device's mirrored notification list.
#[derive(Debug, Clone, Default)]
pub struct NotificationReplaceOutcome {
    pub stored_count: usize,
    pub newly_arrived: Vec<MirroredNotification>,
    pub new_otp_codes: Vec<String>,
}

#[derive(Debug, Default)]
struct ContinuityState {
    updated_ms: u64,
    devices: HashMap<String, DevicePresence>,
    clipboard_history: VecDeque<ClipboardEntry>,
    notifications: HashMap<String, Vec<MirroredNotification>>,
    pending_replies: VecDeque<PendingReply>,
    drops: VecDeque<FileDropRecord>,
    outgoing_drop_paths: HashMap<String, PathBuf>,
}

/// Thread-safe, bounded Continuity state container with SSE broadcast notifications.
pub struct ContinuityStore {
    local_hostname: String,
    desktop_drops_dir: PathBuf,
    outgoing_drops_dir: PathBuf,
    state: Arc<Mutex<ContinuityState>>,
    tx: broadcast::Sender<()>,
}

impl Default for ContinuityStore {
    fn default() -> Self {
        Self::new()
    }
}

impl ContinuityStore {
    /// Creates a store backed by `~/Downloads/FromPixel` and `$XDG_RUNTIME_DIR/rex-continuity-drops`.
    pub fn new() -> Self {
        Self::with_dirs(
            local_hostname(),
            default_desktop_drops_dir(),
            runtime_dir().join("rex-continuity-drops"),
        )
    }

    /// Creates a store with explicit hostname and drop directories (ideal for hermetic tests).
    pub fn with_dirs(
        local_hostname: String,
        desktop_drops_dir: PathBuf,
        outgoing_drops_dir: PathBuf,
    ) -> Self {
        let (tx, _rx) = broadcast::channel(BROADCAST_CAPACITY);
        Self {
            local_hostname,
            desktop_drops_dir,
            outgoing_drops_dir,
            state: Arc::new(Mutex::new(ContinuityState::default())),
            tx,
        }
    }

    /// Subscribes to change notifications for SSE push and daemon alerters.
    pub fn subscribe(&self) -> broadcast::Receiver<()> {
        self.tx.subscribe()
    }

    /// Notifies all subscribers that Continuity state changed.
    pub fn notify(&self) {
        let _ = self.tx.send(());
    }

    /// Returns this store's configured local hostname.
    pub fn local_hostname(&self) -> &str {
        &self.local_hostname
    }

    fn lock_state(&self) -> std::sync::MutexGuard<'_, ContinuityState> {
        self.state
            .lock()
            .unwrap_or_else(|poison| poison.into_inner())
    }

    /// Upserts a device presence record, pruning expired devices (> 10 min TTL).
    pub fn upsert_presence(&self, mut presence: DevicePresence, now_ms: u64) -> Result<DevicePresence> {
        let device_id = sanitize_id_field(&presence.device_id, 64);
        ensure!(!device_id.is_empty(), "device_id must not be empty");
        presence.device_id = device_id.clone();
        presence.device_name = non_empty_sanitized(&presence.device_name, 120)
            .unwrap_or_else(|| device_id.clone());
        presence.platform = non_empty_sanitized(&presence.platform, 32)
            .unwrap_or_else(|| "unknown".to_owned());
        presence.kind = non_empty_sanitized(&presence.kind, 32)
            .unwrap_or_else(|| "app".to_owned());
        presence.title = sanitize_ui_text(&presence.title, 240);
        presence.subtitle = presence
            .subtitle
            .as_deref()
            .and_then(|s| non_empty_sanitized(s, 240));
        presence.url = presence
            .url
            .as_deref()
            .and_then(|s| non_empty_url_field(s, 2048));
        presence.host = presence
            .host
            .as_deref()
            .and_then(|s| non_empty_sanitized(s, 64));
        presence.session_id = presence
            .session_id
            .as_deref()
            .and_then(|s| non_empty_sanitized(s, 128));
        presence.package_name = presence
            .package_name
            .as_deref()
            .and_then(|s| non_empty_sanitized(s, 160));
        presence.updated_ms = now_ms;

        {
            let mut st = self.lock_state();
            prune_expired_devices(&mut st.devices, now_ms);
            st.devices.insert(device_id, presence.clone());
            if st.devices.len() > MAX_DEVICES
                && let Some(oldest_key) = st
                    .devices
                    .iter()
                    .min_by_key(|(_, d)| d.updated_ms)
                    .map(|(k, _)| k.clone())
            {
                st.devices.remove(&oldest_key);
            }
            st.updated_ms = st.updated_ms.max(now_ms);
        }
        self.notify();
        Ok(presence)
    }

    /// Pushes a clipboard entry into the 15-item ring, deduplicating by exact text and capping
    /// at 128 KiB UTF-8. Returns `None` if `text` is empty.
    pub fn push_clipboard(
        &self,
        source: &str,
        mime: &str,
        text: &str,
        is_otp: bool,
        now_ms: u64,
    ) -> Option<ClipboardEntry> {
        if text.is_empty() {
            return None;
        }
        let clipped = truncate_utf8_bytes(text, MAX_CONTINUITY_CLIPBOARD_BYTES);
        let entry = ClipboardEntry {
            id: next_continuity_id("clip"),
            source: non_empty_sanitized(source, 64).unwrap_or_else(|| "unknown".to_owned()),
            mime: sanitize_mime_type(mime, "text/plain"),
            preview: build_clipboard_preview(&clipped),
            text: clipped,
            is_otp,
            ts_ms: now_ms,
        };
        {
            let mut st = self.lock_state();
            st.clipboard_history.retain(|e| e.text != entry.text);
            st.clipboard_history.push_front(entry.clone());
            while st.clipboard_history.len() > MAX_CLIPBOARD_HISTORY {
                st.clipboard_history.pop_back();
            }
            st.updated_ms = st.updated_ms.max(now_ms);
        }
        self.notify();
        Some(entry)
    }

    /// Returns the newest clipboard entry's text, if any (used for echo suppression).
    pub fn latest_clipboard_text(&self) -> Option<String> {
        let st = self.lock_state();
        st.clipboard_history.front().map(|e| e.text.clone())
    }

    /// Returns `{ current, history }` JSON payload for `GET /api/continuity/clipboard`.
    pub fn clipboard_json(&self) -> Value {
        let st = self.lock_state();
        let current = st.clipboard_history.front().cloned();
        let history: Vec<ClipboardEntry> = st.clipboard_history.iter().cloned().collect();
        json!({
            "current": current,
            "history": history,
        })
    }

    /// Replaces the mirrored notifications for `device_id` (capped at 32), detecting newly arrived
    /// notifications and any new OTP codes (automatically pushing new OTPs into the clipboard ring).
    pub fn replace_device_notifications(
        &self,
        device_id: &str,
        incoming: Vec<MirroredNotification>,
        now_ms: u64,
    ) -> Result<NotificationReplaceOutcome> {
        let clean_dev = sanitize_id_field(device_id, 64);
        ensure!(!clean_dev.is_empty(), "device_id must not be empty");

        let mut sanitized = Vec::with_capacity(incoming.len().min(MAX_NOTIFS_PER_DEVICE));
        let mut seen_keys = HashSet::new();
        for n in incoming {
            let key = sanitize_id_field(&n.key, 256);
            if key.is_empty() || !seen_keys.insert(key.clone()) {
                continue;
            }
            let otp_code = n
                .otp_code
                .as_deref()
                .map(|s| sanitize_ui_text(s, 16))
                .filter(|s| !s.is_empty());
            sanitized.push(MirroredNotification {
                key,
                device_id: clean_dev.clone(),
                package_name: sanitize_ui_text(&n.package_name, 160),
                app_label: non_empty_sanitized(&n.app_label, 80)
                    .unwrap_or_else(|| sanitize_ui_text(&n.package_name, 80)),
                title: sanitize_ui_text(&n.title, 200),
                text: sanitize_ui_text(&n.text, 600),
                otp_code,
                can_reply: n.can_reply,
                ts_ms: if n.ts_ms > 0 { n.ts_ms } else { now_ms },
            });
            if sanitized.len() >= MAX_NOTIFS_PER_DEVICE {
                break;
            }
        }

        let mut newly_arrived = Vec::new();
        let mut new_otp_codes = Vec::new();

        {
            let mut st = self.lock_state();
            let prev_by_key: HashMap<String, MirroredNotification> = st
                .notifications
                .get(&clean_dev)
                .map(|list| list.iter().cloned().map(|n| (n.key.clone(), n)).collect())
                .unwrap_or_default();

            for n in &sanitized {
                match prev_by_key.get(&n.key) {
                    None => {
                        newly_arrived.push(n.clone());
                        if let Some(ref otp) = n.otp_code
                            && !new_otp_codes.contains(otp)
                        {
                            new_otp_codes.push(otp.clone());
                        }
                    }
                    Some(prev) => {
                        if prev.title != n.title || prev.text != n.text {
                            newly_arrived.push(n.clone());
                        }
                        if let Some(ref otp) = n.otp_code
                            && prev.otp_code.as_deref() != Some(otp.as_str())
                            && !new_otp_codes.contains(otp)
                        {
                            new_otp_codes.push(otp.clone());
                        }
                    }
                }
            }

            if sanitized.is_empty() {
                st.notifications.remove(&clean_dev);
            } else {
                st.notifications.insert(clean_dev.clone(), sanitized.clone());
            }

            // Automatically push newly detected OTP codes into the 15-item clipboard ring.
            for otp in &new_otp_codes {
                let entry = ClipboardEntry {
                    id: next_continuity_id("otp"),
                    source: clean_dev.clone(),
                    mime: "text/plain".to_owned(),
                    preview: build_clipboard_preview(otp),
                    text: otp.clone(),
                    is_otp: true,
                    ts_ms: now_ms,
                };
                st.clipboard_history.retain(|e| e.text != entry.text);
                st.clipboard_history.push_front(entry);
                while st.clipboard_history.len() > MAX_CLIPBOARD_HISTORY {
                    st.clipboard_history.pop_back();
                }
            }

            st.updated_ms = st.updated_ms.max(now_ms);
        }

        self.notify();
        Ok(NotificationReplaceOutcome {
            stored_count: sanitized.len(),
            newly_arrived,
            new_otp_codes,
        })
    }

    /// Returns a cloned snapshot of all currently mirrored notifications for `device_id`.
    pub fn notifications_for_device(&self, device_id: &str) -> Vec<MirroredNotification> {
        let st = self.lock_state();
        st.notifications
            .get(device_id)
            .cloned()
            .unwrap_or_default()
    }

    /// Enqueues a quick-reply for `device_id` / `notif_key` (max 32, 5 min TTL).
    pub fn enqueue_reply(
        &self,
        device_id: &str,
        notif_key: &str,
        text: &str,
        now_ms: u64,
    ) -> Result<PendingReply> {
        let clean_dev = sanitize_id_field(device_id, 64);
        ensure!(!clean_dev.is_empty(), "device_id must not be empty");
        let clean_key = sanitize_id_field(notif_key, 256);
        ensure!(!clean_key.is_empty(), "notif_key must not be empty");
        let clean_text = text.trim();
        ensure!(!clean_text.is_empty(), "reply text must not be empty");
        let bounded_text = truncate_utf8_bytes(clean_text, 2048);

        let reply = PendingReply {
            reply_id: next_continuity_id("reply"),
            device_id: clean_dev,
            notif_key: clean_key,
            text: bounded_text,
            ts_ms: now_ms,
        };
        {
            let mut st = self.lock_state();
            prune_expired_replies(&mut st.pending_replies, now_ms);
            st.pending_replies.push_back(reply.clone());
            while st.pending_replies.len() > MAX_PENDING_REPLIES {
                st.pending_replies.pop_front();
            }
            st.updated_ms = st.updated_ms.max(now_ms);
        }
        self.notify();
        Ok(reply)
    }

    /// Removes a pending reply by `reply_id`, returning `true` if one was removed.
    pub fn ack_reply(&self, reply_id: &str, now_ms: u64) -> bool {
        let removed = {
            let mut st = self.lock_state();
            let before = st.pending_replies.len();
            st.pending_replies.retain(|r| r.reply_id != reply_id);
            let changed = st.pending_replies.len() != before;
            if changed {
                st.updated_ms = st.updated_ms.max(now_ms);
            }
            changed
        };
        if removed {
            self.notify();
        }
        removed
    }

    /// Returns true if `target_device` addresses this local desktop host.
    pub fn is_desktop_drop_target(&self, target_device: &str) -> bool {
        let trimmed = target_device.trim();
        if trimmed.is_empty()
            || trimmed.eq_ignore_ascii_case("desktop")
            || trimmed.eq_ignore_ascii_case("any")
            || trimmed.eq_ignore_ascii_case("local")
        {
            return true;
        }
        is_local_host_label(trimmed, &self.local_hostname)
    }

    /// Stores a file drop (strictly capped `<= 16 MiB`):
    /// - Desktop drops are written atomically to `desktop_drops_dir` (`~/Downloads/FromPixel`)
    ///   without following symlinks, deduplicating with `_2`, `_3`, ...
    /// - Outgoing drops (e.g. `comet`/`pixel`/`android`) are written atomically with mode `0600`
    ///   to `outgoing_drops_dir` (`$XDG_RUNTIME_DIR/rex-continuity-drops`) with LRU pruning at 16.
    pub fn store_file_drop(
        &self,
        from_device: &str,
        target_device: &str,
        raw_filename: &str,
        mime: &str,
        bytes: &[u8],
        now_ms: u64,
    ) -> Result<FileDropRecord> {
        ensure!(
            bytes.len() <= MAX_FILE_DROP_BYTES,
            "file drop size ({} bytes) exceeds 16 MiB limit",
            bytes.len()
        );
        let clean_from = non_empty_sanitized(from_device, 64).unwrap_or_else(|| "unknown".to_owned());
        let clean_target = non_empty_sanitized(target_device, 64)
            .unwrap_or_else(|| self.local_hostname.clone());
        let safe_name = sanitize_drop_filename(raw_filename);
        let safe_mime = sanitize_mime_type(mime, "application/octet-stream");
        let drop_id = next_continuity_id("drop");

        let is_desktop = self.is_desktop_drop_target(&clean_target);

        let (saved_path, download_url, outgoing_path, final_filename) = if is_desktop {
            let written = write_desktop_drop_atomic(&self.desktop_drops_dir, &safe_name, bytes)?;
            let final_name = written
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or(&safe_name)
                .to_owned();
            (
                Some(written.to_string_lossy().into_owned()),
                None,
                None,
                final_name,
            )
        } else {
            let written =
                write_outgoing_drop_atomic(&self.outgoing_drops_dir, &drop_id, &safe_name, bytes)?;
            (
                None,
                Some(format!("/api/continuity/drop/file?id={drop_id}")),
                Some(written),
                safe_name,
            )
        };

        let record = FileDropRecord {
            drop_id: drop_id.clone(),
            from_device: clean_from,
            target_device: clean_target,
            filename: final_filename,
            mime: safe_mime,
            size_bytes: bytes.len(),
            saved_path,
            download_url,
            ts_ms: now_ms,
        };

        let evicted_paths = {
            let mut st = self.lock_state();
            if let Some(p) = outgoing_path {
                st.outgoing_drop_paths.insert(drop_id, p);
            }
            st.drops.push_front(record.clone());

            let mut to_unlink = Vec::new();
            while st.drops.len() > MAX_FILE_DROPS {
                if let Some(evicted) = st.drops.pop_back()
                    && let Some(path) = st.outgoing_drop_paths.remove(&evicted.drop_id)
                {
                    to_unlink.push(path);
                }
            }
            st.updated_ms = st.updated_ms.max(now_ms);
            to_unlink
        };

        for path in evicted_paths {
            let _ = std::fs::remove_file(path);
        }

        self.notify();
        Ok(record)
    }

    /// Reads an outgoing drop file by `drop_id`, returning `(filename, mime, bytes)`.
    pub fn read_drop_file(&self, drop_id: &str) -> Option<(String, String, Vec<u8>)> {
        let (filename, mime, path) = {
            let st = self.lock_state();
            let path = st.outgoing_drop_paths.get(drop_id)?.clone();
            let rec = st.drops.iter().find(|d| d.drop_id == drop_id)?;
            (rec.filename.clone(), rec.mime.clone(), path)
        };

        let mut file = std::fs::OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NOFOLLOW)
            .open(&path)
            .ok()?;
        let meta = file.metadata().ok()?;
        if !meta.is_file() || meta.len() > MAX_FILE_DROP_BYTES as u64 {
            return None;
        }
        let mut buf = Vec::with_capacity(meta.len() as usize);
        let mut bounded = (&mut file).take((MAX_FILE_DROP_BYTES as u64) + 1);
        bounded.read_to_end(&mut buf).ok()?;
        if buf.len() > MAX_FILE_DROP_BYTES {
            return None;
        }
        Some((filename, mime, buf))
    }

    /// Acknowledges a drop by `drop_id`: removes the record and unlinks any outgoing temp file.
    pub fn ack_drop(&self, drop_id: &str, now_ms: u64) -> bool {
        let (removed, temp_path) = {
            let mut st = self.lock_state();
            let before = st.drops.len();
            st.drops.retain(|d| d.drop_id != drop_id);
            let path = st.outgoing_drop_paths.remove(drop_id);
            let changed = st.drops.len() != before || path.is_some();
            if changed {
                st.updated_ms = st.updated_ms.max(now_ms);
            }
            (changed, path)
        };
        if let Some(p) = temp_path {
            let _ = std::fs::remove_file(p);
        }
        if removed {
            self.notify();
        }
        removed
    }

    /// Returns `{ updated_ms, devices, clipboard_history, notifications, pending_replies, drops }`,
    /// pruning expired devices (10 min TTL) and pending replies (5 min TTL).
    pub fn snapshot_json(&self) -> Value {
        self.snapshot_json_at(now_epoch_ms())
    }

    /// Deterministic snapshot helper accepting an explicit timestamp for testing TTL pruning.
    pub fn snapshot_json_at(&self, now_ms: u64) -> Value {
        let mut st = self.lock_state();
        prune_expired_devices(&mut st.devices, now_ms);
        prune_expired_replies(&mut st.pending_replies, now_ms);

        let mut devices: Vec<DevicePresence> = st.devices.values().cloned().collect();
        devices.sort_by(|a, b| {
            b.updated_ms
                .cmp(&a.updated_ms)
                .then_with(|| a.device_id.cmp(&b.device_id))
        });

        let clipboard_history: Vec<ClipboardEntry> = st.clipboard_history.iter().cloned().collect();

        let mut notifications: Vec<MirroredNotification> = st
            .notifications
            .values()
            .flat_map(|list| list.iter().cloned())
            .collect();
        notifications.sort_by(|a, b| b.ts_ms.cmp(&a.ts_ms).then_with(|| a.key.cmp(&b.key)));

        let pending_replies: Vec<PendingReply> = st.pending_replies.iter().cloned().collect();
        let drops: Vec<FileDropRecord> = st.drops.iter().cloned().collect();

        json!({
            "updated_ms": st.updated_ms,
            "devices": devices,
            "clipboard_history": clipboard_history,
            "notifications": notifications,
            "pending_replies": pending_replies,
            "drops": drops,
        })
    }
}

fn default_desktop_drops_dir() -> PathBuf {
    let home = std::env::var("HOME")
        .ok()
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(runtime_dir);
    home.join("Downloads").join("FromPixel")
}

fn next_continuity_id(prefix: &str) -> String {
    match generate_uuid_v4() {
        Ok(uuid) => format!("{prefix}-{uuid}"),
        Err(_) => {
            let seq = ID_FALLBACK_SEQ.fetch_add(1, Ordering::Relaxed);
            format!("{prefix}-{}-{seq}", now_epoch_ms())
        }
    }
}

fn prune_expired_devices(devices: &mut HashMap<String, DevicePresence>, now_ms: u64) {
    devices.retain(|_, d| now_ms.saturating_sub(d.updated_ms) <= PRESENCE_TTL_MS);
}

fn prune_expired_replies(replies: &mut VecDeque<PendingReply>, now_ms: u64) {
    replies.retain(|r| now_ms.saturating_sub(r.ts_ms) <= PENDING_REPLY_TTL_MS);
}

fn truncate_utf8_bytes(input: &str, max_bytes: usize) -> String {
    if input.len() <= max_bytes {
        return input.to_owned();
    }
    let mut cut = max_bytes;
    while cut > 0 && !input.is_char_boundary(cut) {
        cut -= 1;
    }
    input[..cut].to_owned()
}

fn sanitize_id_field(raw: &str, max_chars: usize) -> String {
    let mut out = String::new();
    for ch in raw.trim().chars() {
        if ch == '\0' || ch.is_control() {
            continue;
        }
        out.push(ch);
        if out.chars().count() >= max_chars {
            break;
        }
    }
    out
}

fn non_empty_sanitized(raw: &str, max_chars: usize) -> Option<String> {
    let cleaned = sanitize_ui_text(raw, max_chars);
    if cleaned.is_empty() {
        None
    } else {
        Some(cleaned)
    }
}

fn non_empty_url_field(raw: &str, max_chars: usize) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || trimmed.len() > max_chars
        || trimmed.chars().any(|c| c.is_control() || c.is_whitespace())
    {
        return None;
    }
    Some(trimmed.to_owned())
}

fn sanitize_mime_type(raw: &str, fallback: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.len() > 128 {
        return fallback.to_owned();
    }
    if trimmed
        .chars()
        .any(|c| c.is_control() || matches!(c, '\r' | '\n' | '"'))
    {
        return fallback.to_owned();
    }
    let media = trimmed.split(';').next().unwrap_or("").trim();
    if !media.contains('/') || media.starts_with('/') || media.ends_with('/') {
        return fallback.to_owned();
    }
    media.to_owned()
}

fn build_clipboard_preview(text: &str) -> String {
    let mut single = String::new();
    let mut prev_space = true;
    let mut count = 0usize;
    let mut truncated = false;
    for ch in text.chars() {
        if ch == '\0' {
            continue;
        }
        if ch.is_whitespace() || ch.is_control() {
            if !prev_space && count < 120 {
                single.push(' ');
                count += 1;
                prev_space = true;
            }
            continue;
        }
        if count >= 120 {
            truncated = true;
            break;
        }
        single.push(ch);
        count += 1;
        prev_space = false;
    }
    let trimmed = single.trim_end();
    if truncated {
        format!("{trimmed}…")
    } else {
        trimmed.to_owned()
    }
}

/// Sanitizes an untrusted drop filename:
/// - Strips path separators (`/`, `\`), parent traversal (`..`), NUL, and control characters.
/// - Clamps cleanly to 120 characters (and bytes) while preserving the final file extension.
/// - Falls back to `"drop.bin"` when nothing safe remains.
pub fn sanitize_drop_filename(raw: &str) -> String {
    // Take only the final path segment across both POSIX and Windows separators.
    let last_seg = raw
        .rsplit(['/', '\\'])
        .find(|seg| !seg.is_empty())
        .unwrap_or("");

    let mut clean = String::with_capacity(last_seg.len().min(MAX_FILENAME_CHARS));
    for ch in last_seg.chars() {
        if ch == '\0' || ch.is_control() || matches!(ch, '/' | '\\' | '"' | '\'' | ':') {
            continue;
        }
        clean.push(ch);
    }

    // Eliminate any `..` sequences completely.
    while clean.contains("..") {
        clean = clean.replace("..", "_");
    }

    // Trim whitespace, leading dots/dashes (re-trimming whitespace on each step), and trailing dots.
    clean = clean.trim().to_owned();
    loop {
        let trimmed = clean.trim_start();
        if trimmed.len() != clean.len() {
            clean = trimmed.to_owned();
            continue;
        }
        if clean.starts_with('.') || clean.starts_with('-') {
            clean.remove(0);
            continue;
        }
        break;
    }
    while clean.ends_with('.') || clean.ends_with(' ') {
        clean.pop();
    }

    // Clamp length to MAX_FILENAME_CHARS (preserving extension when reasonable).
    if clean.chars().count() > MAX_FILENAME_CHARS || clean.len() > MAX_FILENAME_CHARS {
        clean = clamp_filename_preserving_ext(&clean, MAX_FILENAME_CHARS);
        while clean.ends_with('.') || clean.ends_with(' ') {
            clean.pop();
        }
    }

    if clean.is_empty() || clean.chars().all(|c| c == '_' || c == '.') {
        "drop.bin".to_owned()
    } else {
        clean
    }
}

fn clamp_filename_preserving_ext(name: &str, max_len: usize) -> String {
    if let Some(dot) = name.rfind('.')
        && dot > 0
    {
        let ext = &name[dot..];
        if ext.len() <= 24 && ext.len() < max_len {
            let budget = max_len - ext.len();
            let prefix = truncate_utf8_bytes(&name[..dot], budget);
            let trimmed_prefix = prefix.trim_end_matches('.');
            if !trimmed_prefix.is_empty() {
                return format!("{trimmed_prefix}{ext}");
            }
        }
    }
    truncate_utf8_bytes(name, max_len)
}

fn ensure_non_symlink_dir(dir: &Path, mode: u32) -> Result<()> {
    if let Ok(meta) = std::fs::symlink_metadata(dir) {
        ensure!(
            !meta.file_type().is_symlink(),
            "refusing to write drop into symlink directory {}",
            dir.display()
        );
        ensure!(
            meta.is_dir(),
            "drop destination {} is not a directory",
            dir.display()
        );
        if mode == 0o700 && (meta.permissions().mode() & 0o777) != 0o700 {
            std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))
                .with_context(|| format!("failed to tighten permissions on {}", dir.display()))?;
        }
        return Ok(());
    }
    std::fs::create_dir_all(dir)
        .with_context(|| format!("failed to create drop directory {}", dir.display()))?;
    let meta = std::fs::symlink_metadata(dir)?;
    ensure!(
        !meta.file_type().is_symlink() && meta.is_dir(),
        "drop destination {} is invalid after creation",
        dir.display()
    );
    let _ = std::fs::set_permissions(dir, std::fs::Permissions::from_mode(mode));
    Ok(())
}

fn split_stem_ext(filename: &str) -> (&str, &str) {
    if let Some(dot) = filename.rfind('.')
        && dot > 0
        && filename.len() - dot <= 24
    {
        (&filename[..dot], &filename[dot..])
    } else {
        (filename, "")
    }
}

fn dedup_candidate_name(sanitized: &str, suffix_num: usize) -> String {
    if suffix_num <= 1 {
        return sanitized.to_owned();
    }
    let suffix = format!("_{suffix_num}");
    let (stem, ext) = split_stem_ext(sanitized);
    let budget = MAX_FILENAME_CHARS.saturating_sub(suffix.len() + ext.len());
    let clipped_stem = truncate_utf8_bytes(stem, budget);
    format!("{clipped_stem}{suffix}{ext}")
}

fn write_desktop_drop_atomic(dir: &Path, sanitized_name: &str, bytes: &[u8]) -> Result<PathBuf> {
    ensure_non_symlink_dir(dir, 0o755)?;
    let seq = DROP_TMP_SEQ.fetch_add(1, Ordering::Relaxed);
    let tmp_path = dir.join(format!(".rex-drop.tmp.{}.{seq}", std::process::id()));

    let write_tmp = (|| -> Result<()> {
        let mut f = std::fs::OpenOptions::new()
            .create_new(true)
            .write(true)
            .custom_flags(libc::O_NOFOLLOW)
            .mode(0o600)
            .open(&tmp_path)
            .with_context(|| format!("failed to create temp drop file {}", tmp_path.display()))?;
        f.write_all(bytes)?;
        f.sync_all()?;
        Ok(())
    })();
    if let Err(err) = write_tmp {
        let _ = std::fs::remove_file(&tmp_path);
        return Err(err);
    }

    // Atomically link into deduplicated destination name without ever following symlinks or overwriting.
    for n in 1usize..=10_000 {
        let candidate = dir.join(dedup_candidate_name(sanitized_name, n));
        match std::fs::hard_link(&tmp_path, &candidate) {
            Ok(()) => {
                let _ = std::fs::remove_file(&tmp_path);
                return Ok(candidate);
            }
            Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(err) => {
                let _ = std::fs::remove_file(&tmp_path);
                return Err(err).with_context(|| {
                    format!("failed to place desktop drop at {}", candidate.display())
                });
            }
        }
    }

    let _ = std::fs::remove_file(&tmp_path);
    bail!("exhausted deduplication suffixes for desktop drop {sanitized_name:?}");
}

fn write_outgoing_drop_atomic(
    dir: &Path,
    drop_id: &str,
    sanitized_name: &str,
    bytes: &[u8],
) -> Result<PathBuf> {
    ensure_non_symlink_dir(dir, 0o700)?;
    let safe_id = sanitize_drop_filename(drop_id);
    let dest = dir.join(format!("{safe_id}_{sanitized_name}"));
    let seq = DROP_TMP_SEQ.fetch_add(1, Ordering::Relaxed);
    let tmp_path = dir.join(format!(".rex-out.tmp.{}.{seq}", std::process::id()));

    let res = (|| -> Result<PathBuf> {
        let mut f = std::fs::OpenOptions::new()
            .create_new(true)
            .write(true)
            .custom_flags(libc::O_NOFOLLOW)
            .mode(0o600)
            .open(&tmp_path)
            .with_context(|| format!("failed to create temp outgoing drop {}", tmp_path.display()))?;
        f.write_all(bytes)?;
        f.sync_all()?;
        std::fs::set_permissions(&tmp_path, std::fs::Permissions::from_mode(0o600))?;
        std::fs::hard_link(&tmp_path, &dest)
            .with_context(|| format!("failed to link outgoing drop {}", dest.display()))?;
        let _ = std::fs::remove_file(&tmp_path);
        Ok(dest)
    })();
    if res.is_err() {
        let _ = std::fs::remove_file(&tmp_path);
    }
    res
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_store(tmp: &tempfile::TempDir) -> ContinuityStore {
        ContinuityStore::with_dirs(
            "britton-desktop".to_owned(),
            tmp.path().join("FromPixel"),
            tmp.path().join("outgoing"),
        )
    }

    #[test]
    fn sanitize_drop_filename_strips_traversal_control_and_clamps_len() {
        assert_eq!(sanitize_drop_filename("../../etc/passwd"), "passwd");
        assert_eq!(
            sanitize_drop_filename(r"C:\Users\britton\photo.jpg"),
            "photo.jpg"
        );
        assert_eq!(sanitize_drop_filename("a..b..c.png"), "a_b_c.png");
        assert_eq!(sanitize_drop_filename("bad\0name\n\r\t.txt"), "badname.txt");
        assert_eq!(sanitize_drop_filename(".hidden"), "hidden");
        assert_eq!(sanitize_drop_filename("-rf"), "rf");
        assert_eq!(sanitize_drop_filename(". - . sneaky.txt"), "sneaky.txt");
        assert_eq!(sanitize_drop_filename(""), "drop.bin");
        assert_eq!(sanitize_drop_filename("///"), "drop.bin");
        assert_eq!(sanitize_drop_filename("..."), "drop.bin");
        assert_eq!(sanitize_drop_filename("\0\x1b\n"), "drop.bin");

        let long_name = format!("{}.png", "a".repeat(200));
        let sanitized = sanitize_drop_filename(&long_name);
        assert!(sanitized.len() <= MAX_FILENAME_CHARS);
        assert!(sanitized.ends_with(".png"));
        assert!(!sanitized.contains(".."));
    }

    #[test]
    fn presence_upsert_sorts_freshest_first_and_prunes_after_ttl() {
        let tmp = tempfile::tempdir().unwrap();
        let store = test_store(&tmp);
        let t0 = 1_700_000_000_000u64;

        store
            .upsert_presence(
                DevicePresence {
                    device_id: "comet".to_owned(),
                    device_name: "Pixel 9 Pro Fold".to_owned(),
                    platform: "android".to_owned(),
                    active: true,
                    kind: "webapp".to_owned(),
                    title: "Docs".to_owned(),
                    subtitle: Some("docs.rs".to_owned()),
                    url: Some("https://docs.rs/tokio".to_owned()),
                    host: None,
                    session_id: None,
                    package_name: None,
                    updated_ms: 0,
                },
                t0,
            )
            .unwrap();

        store
            .upsert_presence(
                DevicePresence {
                    device_id: "britton-air".to_owned(),
                    device_name: "MacBook Air".to_owned(),
                    platform: "macos".to_owned(),
                    active: true,
                    kind: "session".to_owned(),
                    title: "onix-core".to_owned(),
                    subtitle: None,
                    url: None,
                    host: Some("aspen1".to_owned()),
                    session_id: Some("session:1".to_owned()),
                    package_name: None,
                    updated_ms: 0,
                },
                t0 + 5_000,
            )
            .unwrap();

        let snap = store.snapshot_json_at(t0 + 10_000);
        let devs = snap["devices"].as_array().unwrap();
        assert_eq!(devs.len(), 2);
        assert_eq!(devs[0]["device_id"], "britton-air");
        assert_eq!(devs[1]["device_id"], "comet");

        // After 10 min TTL elapses for `comet`, only `britton-air` remains.
        let snap2 = store.snapshot_json_at(t0 + PRESENCE_TTL_MS + 1_000);
        let devs2 = snap2["devices"].as_array().unwrap();
        assert_eq!(devs2.len(), 1);
        assert_eq!(devs2[0]["device_id"], "britton-air");
    }

    #[test]
    fn clipboard_ring_deduplicates_caps_15_and_truncates_128k() {
        let tmp = tempfile::tempdir().unwrap();
        let store = test_store(&tmp);

        for i in 0..20u64 {
            store
                .push_clipboard("comet", "text/plain", &format!("clip-{i}"), false, 1000 + i)
                .unwrap();
        }
        let clip_json = store.clipboard_json();
        let history = clip_json["history"].as_array().unwrap();
        assert_eq!(history.len(), MAX_CLIPBOARD_HISTORY);
        assert_eq!(history[0]["text"], "clip-19");
        assert_eq!(history[14]["text"], "clip-5");

        // Re-pushing existing text moves it to front without increasing count.
        store
            .push_clipboard("britton-desktop", "text/plain", "clip-10", false, 2000)
            .unwrap();
        let clip_json2 = store.clipboard_json();
        let history2 = clip_json2["history"].as_array().unwrap();
        assert_eq!(history2.len(), MAX_CLIPBOARD_HISTORY);
        assert_eq!(history2[0]["text"], "clip-10");
        assert_eq!(history2[0]["source"], "britton-desktop");
        assert_eq!(
            history2.iter().filter(|e| e["text"] == "clip-10").count(),
            1
        );

        // Oversized text is safely truncated at a UTF-8 boundary <= 128 KiB.
        let huge = "🦀".repeat(40_000); // 160 KB UTF-8
        let entry = store
            .push_clipboard("comet", "text/plain", &huge, false, 3000)
            .unwrap();
        assert!(entry.text.len() <= MAX_CONTINUITY_CLIPBOARD_BYTES);
        assert!(entry.preview.ends_with('…'));
    }

    #[test]
    fn notifications_replace_cap_32_and_push_new_otp_once() {
        let tmp = tempfile::tempdir().unwrap();
        let store = test_store(&tmp);

        let mut batch = Vec::new();
        for i in 0..40 {
            batch.push(MirroredNotification {
                key: format!("k-{i}"),
                device_id: "comet".to_owned(),
                package_name: "com.example.msg".to_owned(),
                app_label: "Messages".to_owned(),
                title: format!("Sender {i}"),
                text: if i == 0 {
                    "Your verification code is 482910".to_owned()
                } else {
                    format!("Hello {i}")
                },
                otp_code: if i == 0 {
                    Some("482910".to_owned())
                } else {
                    None
                },
                can_reply: true,
                ts_ms: 10_000 + i as u64,
            });
        }

        let res1 = store
            .replace_device_notifications("comet", batch.clone(), 20_000)
            .unwrap();
        assert_eq!(res1.stored_count, MAX_NOTIFS_PER_DEVICE);
        assert_eq!(res1.new_otp_codes, vec!["482910".to_owned()]);
        assert_eq!(store.latest_clipboard_text().as_deref(), Some("482910"));
        let clip_top = &store.clipboard_json()["current"];
        assert_eq!(clip_top["is_otp"], true);

        // Re-sending identical batch detects zero new OTPs.
        let res2 = store
            .replace_device_notifications("comet", batch, 21_000)
            .unwrap();
        assert!(res2.newly_arrived.is_empty());
        assert!(res2.new_otp_codes.is_empty());
    }

    #[test]
    fn pending_replies_enqueue_ttl_prune_and_ack() {
        let tmp = tempfile::tempdir().unwrap();
        let store = test_store(&tmp);
        let t0 = 50_000u64;

        let r1 = store
            .enqueue_reply("comet", "notif-1", "On my way!", t0)
            .unwrap();
        let r2 = store
            .enqueue_reply("comet", "notif-2", "Sounds good", t0 + 10_000)
            .unwrap();

        assert!(store.ack_reply(&r1.reply_id, t0 + 11_000));
        assert!(!store.ack_reply(&r1.reply_id, t0 + 12_000));

        let snap = store.snapshot_json_at(t0 + 20_000);
        assert_eq!(snap["pending_replies"].as_array().unwrap().len(), 1);
        assert_eq!(snap["pending_replies"][0]["reply_id"], r2.reply_id);

        // Pruned after 5 min TTL.
        let snap_expired = store.snapshot_json_at(t0 + 10_000 + PENDING_REPLY_TTL_MS + 1);
        assert!(snap_expired["pending_replies"].as_array().unwrap().is_empty());
    }

    #[test]
    fn desktop_drop_writes_atomically_dedups_and_refuses_symlinks() {
        let tmp = tempfile::tempdir().unwrap();
        let store = test_store(&tmp);

        let d1 = store
            .store_file_drop(
                "comet",
                "desktop",
                "../../photo.png",
                "image/png",
                b"png-bytes-1",
                100,
            )
            .unwrap();
        let p1 = PathBuf::from(d1.saved_path.as_deref().unwrap());
        assert_eq!(d1.filename, "photo.png");
        assert!(d1.download_url.is_none());
        assert_eq!(std::fs::read(&p1).unwrap(), b"png-bytes-1");

        let d2 = store
            .store_file_drop(
                "comet",
                "britton-desktop",
                "photo.png",
                "image/png",
                b"png-bytes-2",
                101,
            )
            .unwrap();
        let p2 = PathBuf::from(d2.saved_path.as_deref().unwrap());
        assert_eq!(d2.filename, "photo_2.png");
        assert_eq!(std::fs::read(&p2).unwrap(), b"png-bytes-2");

        // Rejects oversized drops (> 16 MiB).
        let huge = vec![0u8; MAX_FILE_DROP_BYTES + 1];
        assert!(
            store
                .store_file_drop("comet", "desktop", "huge.bin", "application/octet-stream", &huge, 102)
                .is_err()
        );

        // Refuses symlink destination directory.
        let sym_tmp = tempfile::tempdir().unwrap();
        let real_target = sym_tmp.path().join("real");
        std::fs::create_dir_all(&real_target).unwrap();
        let sym_dir = sym_tmp.path().join("FromPixel");
        std::os::unix::fs::symlink(&real_target, &sym_dir).unwrap();
        let sym_store = ContinuityStore::with_dirs(
            "britton-desktop".to_owned(),
            sym_dir,
            sym_tmp.path().join("out"),
        );
        assert!(
            sym_store
                .store_file_drop("comet", "desktop", "a.txt", "text/plain", b"hi", 103)
                .is_err()
        );
    }

    #[test]
    fn outgoing_drop_0600_read_ack_and_lru_pruning() {
        let tmp = tempfile::tempdir().unwrap();
        // Pre-create outgoing dir with loose 0o755 permissions to verify it is tightened to 0o700.
        let out_dir = tmp.path().join("outgoing");
        std::fs::create_dir_all(&out_dir).unwrap();
        std::fs::set_permissions(&out_dir, std::fs::Permissions::from_mode(0o755)).unwrap();
        let store = test_store(&tmp);

        let d1 = store
            .store_file_drop(
                "britton-desktop",
                "comet",
                "notes.txt",
                "text/plain",
                b"hello pixel",
                1000,
            )
            .unwrap();
        assert_eq!(
            std::fs::symlink_metadata(&out_dir)
                .unwrap()
                .permissions()
                .mode()
                & 0o777,
            0o700
        );
        assert!(d1.saved_path.is_none());
        assert_eq!(
            d1.download_url.as_deref(),
            Some(format!("/api/continuity/drop/file?id={}", d1.drop_id).as_str())
        );

        // Verify mode 0600 on disk.
        let out_entries: Vec<_> = std::fs::read_dir(tmp.path().join("outgoing"))
            .unwrap()
            .flatten()
            .collect();
        assert_eq!(out_entries.len(), 1);
        assert_eq!(
            out_entries[0].metadata().unwrap().permissions().mode() & 0o777,
            0o600
        );

        // Read back via read_drop_file.
        let (fname, mime, data) = store.read_drop_file(&d1.drop_id).unwrap();
        assert_eq!(fname, "notes.txt");
        assert_eq!(mime, "text/plain");
        assert_eq!(data, b"hello pixel");

        // Ack unlinks temp file and removes record.
        assert!(store.ack_drop(&d1.drop_id, 1001));
        assert!(store.read_drop_file(&d1.drop_id).is_none());
        assert_eq!(
            std::fs::read_dir(tmp.path().join("outgoing"))
                .unwrap()
                .count(),
            0
        );

        // LRU pruning keeps at most 16 files on disk.
        let mut ids = Vec::new();
        for i in 0..20u64 {
            let rec = store
                .store_file_drop(
                    "britton-desktop",
                    "comet",
                    &format!("f{i}.bin"),
                    "application/octet-stream",
                    b"abc",
                    2000 + i,
                )
                .unwrap();
            ids.push(rec.drop_id);
        }
        assert_eq!(
            std::fs::read_dir(tmp.path().join("outgoing"))
                .unwrap()
                .count(),
            MAX_FILE_DROPS
        );
        assert!(store.read_drop_file(&ids[0]).is_none());
        assert!(store.read_drop_file(&ids[19]).is_some());
    }

    #[tokio::test]
    async fn broadcast_notifies_on_state_mutations() {
        let tmp = tempfile::tempdir().unwrap();
        let store = test_store(&tmp);
        let mut rx = store.subscribe();

        store
            .push_clipboard("comet", "text/plain", "hello", false, 500)
            .unwrap();
        assert!(rx.recv().await.is_ok());
    }
}
