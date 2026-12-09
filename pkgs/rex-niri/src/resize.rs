//! Deterministic terminal resize scheduling, rounded cell geometry, and DEC Mode 2026 helpers.

use std::borrow::Cow;
use std::time::{Duration, Instant};

use rexrs::api::terminal;

use crate::tty::TerminalSize;

/// Minimum sane terminal columns to filter transient Wayland/monitor-switch glitches.
pub const MIN_SANE_COLS: u16 = 10;
/// Minimum sane terminal rows to filter transient Wayland/monitor-switch glitches.
pub const MIN_SANE_ROWS: u16 = 4;

/// Default trailing-edge debounce window for rapid `SIGWINCH` bursts (e.g., Niri spring animations).
pub const DEFAULT_DEBOUNCE_MS: u64 = 45;
/// Upper bound for `REX_ATTACH_RESIZE_DEBOUNCE_MS`.
pub const MAX_DEBOUNCE_MS: u64 = 500;
/// Environment variable overriding the trailing-edge resize debounce window in milliseconds.
pub const ENV_DEBOUNCE_MS: &str = "REX_ATTACH_RESIZE_DEBOUNCE_MS";
/// Environment variable enabling structured resize tracing to `stderr`.
pub const ENV_TRACE_RESIZE: &str = "REX_ATTACH_TRACE_RESIZE";

/// Duration after sending a resize during which incoming VT chunks are bracketed with DEC 2026.
pub const POST_RESIZE_SYNC_WINDOW: Duration = Duration::from_millis(150);

/// DEC Mode 2026 Begin Synchronized Update (`CSI ? 2026 h`).
pub const BSU: &[u8] = b"\x1b[?2026h";
/// DEC Mode 2026 End Synchronized Update (`CSI ? 2026 l`).
pub const ESU: &[u8] = b"\x1b[?2026l";

/// Returns `true` if `ws` represents a usable terminal grid (rejecting `0x0` and tiny
/// transient Wayland/compositor glitch sizes such as `cols < 10 || rows < 4`).
pub fn is_sane_size(ws: TerminalSize) -> bool {
    ws.cols >= MIN_SANE_COLS && ws.rows >= MIN_SANE_ROWS
}

/// Computes rounded cell pixel dimensions `(cell_width_px, cell_height_px)` from `TIOCGWINSZ`.
///
/// Uses nearest-integer rounding (`(px + dim / 2) / dim`, clamped to `>= 1`) instead of truncating
/// division so fractional-DPI Wayland surfaces report accurate cell geometry to Ghostty/Rex.
/// Returns `None` when pixel geometry or grid dimensions are zero.
pub fn compute_cell_px(ws: TerminalSize) -> Option<(u64, u64)> {
    if ws.cols == 0 || ws.rows == 0 || ws.width_px == 0 || ws.height_px == 0 {
        return None;
    }
    let cols = u64::from(ws.cols);
    let rows = u64::from(ws.rows);
    let cell_w = ((u64::from(ws.width_px) + cols / 2) / cols).max(1);
    let cell_h = ((u64::from(ws.height_px) + rows / 2) / rows).max(1);
    Some((cell_w, cell_h))
}

/// Builds a `com.superlogical.terminal.resize` request with rounded cell pixel geometry.
pub fn build_resize_request(ws: TerminalSize) -> terminal::Resize {
    let mut req = terminal::Resize::new(u64::from(ws.cols), u64::from(ws.rows));
    if let Some((cell_w, cell_h)) = compute_cell_px(ws) {
        req = req.cell_width_px(cell_w).cell_height_px(cell_h);
    }
    req
}

/// Parses `REX_ATTACH_RESIZE_DEBOUNCE_MS` into a clamped `Duration` (`0..=500ms`).
pub fn parse_debounce_ms(raw: Option<&str>) -> Duration {
    let ms = raw
        .and_then(|s| s.trim().parse::<u64>().ok())
        .map(|v| v.min(MAX_DEBOUNCE_MS))
        .unwrap_or(DEFAULT_DEBOUNCE_MS);
    Duration::from_millis(ms)
}

/// Returns `true` when `REX_ATTACH_TRACE_RESIZE` is explicitly enabled (`1`, `true`, `yes`).
pub fn trace_resize_enabled() -> bool {
    parse_trace_flag(std::env::var(ENV_TRACE_RESIZE).ok().as_deref())
}

fn parse_trace_flag(raw: Option<&str>) -> bool {
    raw.is_some_and(|v| {
        matches!(
            v.trim().to_ascii_lowercase().as_str(),
            "1" | "true" | "yes" | "on"
        )
    })
}

/// Logs one structured resize trace line to `stderr`.
pub fn trace_resize_event(reason: &str, ws: TerminalSize, coalesced: u64, rtt: Duration) {
    let (cell_w, cell_h) = compute_cell_px(ws).unwrap_or((0, 0));
    eprintln!(
        "[rex-attach:resize] reason={reason} cols={} rows={} cell_px={}x{} coalesced={} rtt_ms={:.2}",
        ws.cols,
        ws.rows,
        cell_w,
        cell_h,
        coalesced,
        rtt.as_secs_f64() * 1000.0
    );
}

/// Ready resize emitted by [`ResizeScheduler::take_ready_with_stats`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ReadyResize {
    pub size: TerminalSize,
    /// Number of intermediate `SIGWINCH` events coalesced into this resize.
    pub coalesced: u64,
    /// Whether this resize was forced by focus regain, disown, or remote size divergence.
    pub forced: bool,
}

/// Trailing-edge debounced resize scheduler with focus-regain and remote-drift convergence.
#[derive(Debug, Clone)]
pub struct ResizeScheduler {
    debounce: Duration,
    last_sent: Option<TerminalSize>,
    pending: Option<(TerminalSize, Instant)>,
    force_next: bool,
    dirty_remote: bool,
    coalesced_events: u64,
}

impl ResizeScheduler {
    /// Creates a scheduler with an explicit debounce window (for deterministic tests).
    pub fn new(debounce: Duration) -> Self {
        Self {
            debounce: debounce.min(Duration::from_millis(MAX_DEBOUNCE_MS)),
            last_sent: None,
            pending: None,
            force_next: false,
            dirty_remote: false,
            coalesced_events: 0,
        }
    }

    /// Creates a scheduler configured from `REX_ATTACH_RESIZE_DEBOUNCE_MS` (default `45ms`).
    pub fn from_env() -> Self {
        let raw = std::env::var(ENV_DEBOUNCE_MS).ok();
        Self::new(parse_debounce_ms(raw.as_deref()))
    }

    /// Configured trailing-edge debounce duration.
    pub fn debounce(&self) -> Duration {
        self.debounce
    }

    /// Last size sent to the Rex server.
    pub fn last_sent(&self) -> Option<TerminalSize> {
        self.last_sent
    }

    /// Deadline at which the next pending resize becomes ready, if any.
    pub fn next_deadline(&self) -> Option<Instant> {
        self.pending.map(|(_, deadline)| deadline)
    }

    /// Returns `true` if a remote drift or forced re-sync is flagged.
    pub fn is_dirty(&self) -> bool {
        self.force_next || self.dirty_remote
    }

    /// Records the initial resize sent during attach startup before VT snapshot restore.
    pub fn record_initial_sent(&mut self, ws: TerminalSize) {
        self.last_sent = Some(ws);
        self.pending = None;
        self.force_next = false;
        self.dirty_remote = false;
        self.coalesced_events = 0;
    }

    /// Records a local `SIGWINCH` size update using trailing-edge coalescing.
    ///
    /// Ignores insane sizes (`cols < 10 || rows < 4`). If `ws` matches `last_sent` and no
    /// forced/remote re-sync is pending, cancels any transient bounce and returns `false`.
    pub fn note_sigwinch(&mut self, ws: TerminalSize, now: Instant) -> bool {
        if !is_sane_size(ws) {
            return false;
        }
        if self.last_sent == Some(ws) && !self.force_next && !self.dirty_remote {
            self.pending = None;
            self.coalesced_events = 0;
            return false;
        }
        if self.pending.is_some() {
            self.coalesced_events = self.coalesced_events.saturating_add(1);
        }
        self.pending = Some((ws, now + self.debounce));
        true
    }

    /// Schedules an immediate (`now`) forced resize upon regaining focus (`SIGUSR1`),
    /// even if local `ws` matches `last_sent` (e.g., after a mobile client shrank the PTY).
    pub fn note_focus_regained(&mut self, ws: TerminalSize, now: Instant) -> bool {
        self.force_next = true;
        if !is_sane_size(ws) {
            return false;
        }
        if self.pending.is_some() {
            self.coalesced_events = self.coalesced_events.saturating_add(1);
        }
        self.pending = Some((ws, now));
        true
    }

    /// Marks remote PTY geometry as potentially diverged after losing block ownership (`SIGUSR2`
    /// or `block_owner_changed`).
    pub fn note_disowned(&mut self) {
        self.dirty_remote = true;
    }

    /// Records a remote PTY size change reported by the server; flags `dirty_remote` whenever
    /// remote `(cols, rows)` differs from `last_sent`.
    pub fn note_remote_size_changed(&mut self, remote_cols: u16, remote_rows: u16) {
        if self
            .last_sent
            .is_none_or(|last| last.cols != remote_cols || last.rows != remote_rows)
        {
            self.dirty_remote = true;
        }
    }

    /// Takes the pending resize if its deadline has elapsed and it needs to be sent.
    pub fn take_ready(&mut self, now: Instant) -> Option<TerminalSize> {
        self.take_ready_with_stats(now).map(|r| r.size)
    }

    /// Takes the pending resize along with coalescing/force metadata when ready.
    pub fn take_ready_with_stats(&mut self, now: Instant) -> Option<ReadyResize> {
        let (ws, deadline) = self.pending?;
        if now < deadline {
            return None;
        }
        self.pending = None;
        let forced = self.force_next || self.dirty_remote;
        let coalesced = self.coalesced_events;
        self.coalesced_events = 0;

        if forced || self.last_sent != Some(ws) {
            self.last_sent = Some(ws);
            self.force_next = false;
            self.dirty_remote = false;
            Some(ReadyResize {
                size: ws,
                coalesced,
                forced,
            })
        } else {
            None
        }
    }
}

/// Wraps a non-empty VT payload in DEC Mode 2026 synchronized output (`BSU + payload + ESU`)
/// without double-wrapping if `bytes` already begins with `BSU`.
pub fn wrap_sync_frame(bytes: &[u8]) -> Vec<u8> {
    if bytes.is_empty() {
        return Vec::new();
    }
    if bytes.starts_with(BSU) {
        return bytes.to_vec();
    }
    let mut out = Vec::with_capacity(BSU.len() + bytes.len() + ESU.len());
    out.extend_from_slice(BSU);
    out.extend_from_slice(bytes);
    out.extend_from_slice(ESU);
    out
}

/// Returns `true` when `now` falls within the post-resize DEC 2026 redraw burst window (`150ms`).
pub fn in_post_resize_sync_window(last_resize_sent_at: Option<Instant>, now: Instant) -> bool {
    last_resize_sent_at.is_some_and(|sent| now.saturating_duration_since(sent) <= POST_RESIZE_SYNC_WINDOW)
}

/// Brackets a plain post-resize VT stream chunk with DEC 2026 BSU/ESU while passing through
/// empty chunks and chunks that already contain explicit DEC 2026 markers untouched.
pub fn wrap_post_resize_chunk(bytes: &[u8]) -> Cow<'_, [u8]> {
    if bytes.is_empty() || contains_subslice(bytes, BSU) || contains_subslice(bytes, ESU) {
        return Cow::Borrowed(bytes);
    }
    Cow::Owned(wrap_sync_frame(bytes))
}

fn contains_subslice(haystack: &[u8], needle: &[u8]) -> bool {
    !needle.is_empty() && haystack.windows(needle.len()).any(|w| w == needle)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ws(cols: u16, rows: u16) -> TerminalSize {
        TerminalSize {
            cols,
            rows,
            width_px: cols.saturating_mul(10),
            height_px: rows.saturating_mul(20),
        }
    }

    #[test]
    fn sane_size_rejects_glitches_and_accepts_valid_grids() {
        assert!(!is_sane_size(TerminalSize {
            cols: 0,
            rows: 0,
            width_px: 0,
            height_px: 0,
        }));
        assert!(!is_sane_size(ws(5, 2)));
        assert!(!is_sane_size(ws(9, 40)));
        assert!(!is_sane_size(ws(80, 3)));
        assert!(is_sane_size(ws(10, 4)));
        assert!(is_sane_size(ws(120, 40)));
    }

    #[test]
    fn computes_rounded_cell_pixel_dimensions() {
        // 1250 / 120 = 10.416 -> rounds to 10
        assert_eq!(
            compute_cell_px(TerminalSize {
                cols: 120,
                rows: 40,
                width_px: 1250,
                height_px: 800,
            }),
            Some((10, 20))
        );
        // 1260 / 120 = 10.5 -> rounds up to 11
        assert_eq!(
            compute_cell_px(TerminalSize {
                cols: 120,
                rows: 40,
                width_px: 1260,
                height_px: 820,
            }),
            Some((11, 21))
        );
        // Zero pixel dimensions -> None
        assert_eq!(
            compute_cell_px(TerminalSize {
                cols: 120,
                rows: 40,
                width_px: 0,
                height_px: 0,
            }),
            None
        );
        // Tiny non-zero pixels clamp to >= 1
        assert_eq!(
            compute_cell_px(TerminalSize {
                cols: 120,
                rows: 40,
                width_px: 1,
                height_px: 1,
            }),
            Some((1, 1))
        );
    }

    #[test]
    fn debounce_env_parsing_and_clamping() {
        assert_eq!(parse_debounce_ms(None), Duration::from_millis(45));
        assert_eq!(parse_debounce_ms(Some("invalid")), Duration::from_millis(45));
        assert_eq!(parse_debounce_ms(Some("0")), Duration::from_millis(0));
        assert_eq!(parse_debounce_ms(Some("80")), Duration::from_millis(80));
        assert_eq!(parse_debounce_ms(Some("9999")), Duration::from_millis(500));

        assert!(!parse_trace_flag(None));
        assert!(!parse_trace_flag(Some("0")));
        assert!(!parse_trace_flag(Some("false")));
        assert!(parse_trace_flag(Some("1")));
        assert!(parse_trace_flag(Some("true")));
        assert!(parse_trace_flag(Some("YES")));
    }

    #[test]
    fn stress_coalesces_50_rapid_sigwinch_events_into_single_final_resize() {
        let mut sched = ResizeScheduler::new(Duration::from_millis(DEFAULT_DEBOUNCE_MS));
        let t0 = Instant::now();
        sched.record_initial_sent(ws(80, 24));

        let mut emitted = Vec::new();
        for i in 0u16..50 {
            let now = t0 + Duration::from_millis(u64::from(i) * 4);
            let frame = ws(81 + i, 24 + (i % 10));
            sched.note_sigwinch(frame, now);
            if let Some(ready) = sched.take_ready(now) {
                emitted.push(ready);
            }
        }

        // Still inside trailing debounce right after the 50th frame (t = 196ms).
        let after_storm = t0 + Duration::from_millis(49 * 4 + 20);
        assert_eq!(sched.take_ready(after_storm), None);

        // Once the 45ms trailing settle expires, exactly one resize fires with the final frame.
        let settled = t0 + Duration::from_millis(49 * 4 + DEFAULT_DEBOUNCE_MS);
        let ready = sched
            .take_ready_with_stats(settled)
            .expect("settled resize should fire");
        emitted.push(ready.size);

        assert!(
            emitted.len() <= 2,
            "expected <= 2 resizes across 50-frame storm, got {}",
            emitted.len()
        );
        assert_eq!(emitted.len(), 1);
        assert_eq!(ready.coalesced, 49);
        assert_eq!(ready.size, ws(130, 33));
        assert_eq!(sched.last_sent(), Some(ws(130, 33)));
        assert_eq!(sched.next_deadline(), None);
    }

    #[test]
    fn dedupes_identical_sizes_and_ignores_glitches() {
        let mut sched = ResizeScheduler::new(Duration::from_millis(45));
        let t0 = Instant::now();
        sched.record_initial_sent(ws(120, 40));

        // Identical size -> no-op.
        assert!(!sched.note_sigwinch(ws(120, 40), t0));
        assert_eq!(sched.next_deadline(), None);
        assert_eq!(sched.take_ready(t0 + Duration::from_secs(1)), None);

        // Transient 0x0 and 5x2 glitches -> ignored.
        assert!(!sched.note_sigwinch(
            TerminalSize {
                cols: 0,
                rows: 0,
                width_px: 0,
                height_px: 0,
            },
            t0 + Duration::from_millis(10)
        ));
        assert!(!sched.note_sigwinch(ws(5, 2), t0 + Duration::from_millis(20)));
        assert_eq!(sched.next_deadline(), None);

        // Transient bounce away and back to last_sent before settle -> cancels cleanly.
        assert!(sched.note_sigwinch(ws(100, 30), t0 + Duration::from_millis(30)));
        assert!(!sched.note_sigwinch(ws(120, 40), t0 + Duration::from_millis(40)));
        assert_eq!(sched.next_deadline(), None);
        assert_eq!(sched.take_ready(t0 + Duration::from_secs(1)), None);
    }

    #[test]
    fn ownership_convergence_resyncs_same_size_after_disown_or_remote_resize() {
        let mut sched = ResizeScheduler::new(Duration::from_millis(45));
        let t0 = Instant::now();
        let desktop = ws(120, 40);
        sched.record_initial_sent(desktop);

        // Case 1: SIGUSR2 disown -> SIGUSR1 focus regain at identical 120x40 MUST emit immediately.
        sched.note_disowned();
        assert!(sched.is_dirty());
        assert!(sched.note_focus_regained(desktop, t0 + Duration::from_millis(10)));
        assert_eq!(sched.next_deadline(), Some(t0 + Duration::from_millis(10)));
        let ready = sched
            .take_ready_with_stats(t0 + Duration::from_millis(10))
            .expect("focus regain after disown must emit resize");
        assert_eq!(ready.size, desktop);
        assert!(ready.forced);
        assert!(!sched.is_dirty());

        // Case 2: Remote client (Pixel) shrank PTY to 48x28 -> focus regain at 120x40 MUST emit immediately.
        sched.note_remote_size_changed(48, 28);
        assert!(sched.is_dirty());
        assert!(sched.note_focus_regained(desktop, t0 + Duration::from_millis(20)));
        let ready2 = sched
            .take_ready(t0 + Duration::from_millis(20))
            .expect("focus regain after remote shrink must emit resize");
        assert_eq!(ready2, desktop);

        // Case 3: Remote resize matching last_sent does NOT mark dirty.
        sched.note_remote_size_changed(120, 40);
        assert!(!sched.is_dirty());

        // Case 4: Remote resize to 48x28 followed by SIGWINCH at 120x40 still converges.
        sched.note_remote_size_changed(48, 28);
        assert!(sched.note_sigwinch(desktop, t0 + Duration::from_millis(50)));
        assert_eq!(
            sched.take_ready(t0 + Duration::from_millis(95)),
            Some(desktop)
        );
    }

    #[test]
    fn dec_2026_sync_framing_wraps_cleanly_without_double_wrapping() {
        assert!(wrap_sync_frame(b"").is_empty());

        let payload = b"\x1b[2J\x1b[Hhello";
        let framed = wrap_sync_frame(payload);
        assert!(framed.starts_with(BSU));
        assert!(framed.ends_with(ESU));
        assert_eq!(&framed[BSU.len()..framed.len() - ESU.len()], payload);

        // Already starts with BSU -> no double-wrapping.
        assert_eq!(wrap_sync_frame(&framed), framed);

        // Post-resize stream chunk helper wraps plain chunks and skips chunks with native DEC 2026.
        assert_eq!(wrap_post_resize_chunk(b"").as_ref(), b"");
        assert_eq!(wrap_post_resize_chunk(payload).as_ref(), framed.as_slice());
        let mid_esu = b"tail\x1b[?2026l";
        assert_eq!(wrap_post_resize_chunk(mid_esu).as_ref(), mid_esu);
        let mid_bsu = b"\x1b[?2026hhead";
        assert_eq!(wrap_post_resize_chunk(mid_bsu).as_ref(), mid_bsu);
    }

    #[test]
    fn post_resize_sync_window_respects_150ms_bound() {
        let t0 = Instant::now();
        assert!(!in_post_resize_sync_window(None, t0));
        assert!(in_post_resize_sync_window(Some(t0), t0));
        assert!(in_post_resize_sync_window(
            Some(t0),
            t0 + Duration::from_millis(150)
        ));
        assert!(!in_post_resize_sync_window(
            Some(t0),
            t0 + Duration::from_millis(151)
        ));
    }
}
