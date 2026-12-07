//! POSIX TTY raw mode RAII guard and `TIOCGWINSZ` window size helper.

use std::io::{self, Write};
use std::mem::MaybeUninit;
use std::os::fd::RawFd;
use std::sync::{Mutex, Once};

use anyhow::Result;

static SAVED_TERMIOS: Mutex<Option<(RawFd, libc::termios)>> = Mutex::new(None);
static PANIC_HOOK_ONCE: Once = Once::new();

/// Terminal dimensions from `TIOCGWINSZ`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TerminalSize {
    pub cols: u16,
    pub rows: u16,
    pub width_px: u16,
    pub height_px: u16,
}

/// Restores saved `termios` if raw mode was previously entered.
pub fn restore_saved_termios() {
    if let Ok(mut guard) = SAVED_TERMIOS.lock()
        && let Some((fd, orig)) = guard.take()
    {
        unsafe {
            libc::tcsetattr(fd, libc::TCSAFLUSH, &orig);
        }
    }
}

/// Resets intrusive terminal modes (mouse tracking, bracketed paste, kitty keyboard, alt screen)
/// when detaching from a remote session so the local terminal stays usable.
pub fn reset_host_terminal_modes() {
    if is_tty(libc::STDOUT_FILENO) {
        let mut out = io::stdout().lock();
        let _ = out.write_all(
            b"\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?2004l\x1b[<u\x1b[?1049l\x1b[?25h",
        );
        let _ = out.flush();
    }
}

/// Returns true if `fd` refers to a terminal device.
pub fn is_tty(fd: RawFd) -> bool {
    unsafe { libc::isatty(fd) == 1 }
}

/// RAII guard that puts stdin into POSIX raw mode and restores original `termios` on drop/panic.
pub struct RawModeGuard {
    active: bool,
}

impl RawModeGuard {
    /// Enters raw mode on `STDIN_FILENO` when stdin is a TTY; no-op when non-interactive.
    pub fn enter() -> Result<Self> {
        let fd = libc::STDIN_FILENO;
        if !is_tty(fd) {
            return Ok(Self { active: false });
        }

        let mut orig = MaybeUninit::<libc::termios>::uninit();
        if unsafe { libc::tcgetattr(fd, orig.as_mut_ptr()) } != 0 {
            return Err(io::Error::last_os_error().into());
        }
        let orig = unsafe { orig.assume_init() };

        {
            let mut slot = SAVED_TERMIOS.lock().expect("termios lock poisoned");
            *slot = Some((fd, orig));
        }

        PANIC_HOOK_ONCE.call_once(|| {
            let prev = std::panic::take_hook();
            std::panic::set_hook(Box::new(move |info| {
                restore_saved_termios();
                prev(info);
            }));
        });

        let mut raw = orig;
        unsafe {
            libc::cfmakeraw(&mut raw);
        }
        raw.c_cc[libc::VMIN] = 1;
        raw.c_cc[libc::VTIME] = 0;

        if unsafe { libc::tcsetattr(fd, libc::TCSAFLUSH, &raw) } != 0 {
            restore_saved_termios();
            return Err(io::Error::last_os_error().into());
        }

        Ok(Self { active: true })
    }
}

impl Drop for RawModeGuard {
    fn drop(&mut self) {
        if self.active {
            restore_saved_termios();
            reset_host_terminal_modes();
        }
    }
}

/// Queries current terminal size using `TIOCGWINSZ` on stdout (falling back to stdin).
pub fn query_winsize() -> Option<TerminalSize> {
    for fd in [libc::STDOUT_FILENO, libc::STDIN_FILENO] {
        if !is_tty(fd) {
            continue;
        }
        let mut ws = MaybeUninit::<libc::winsize>::zeroed();
        let rc = unsafe { libc::ioctl(fd, libc::TIOCGWINSZ, ws.as_mut_ptr()) };
        if rc == 0 {
            let ws = unsafe { ws.assume_init() };
            if ws.ws_col > 0 && ws.ws_row > 0 {
                return Some(TerminalSize {
                    cols: ws.ws_col,
                    rows: ws.ws_row,
                    width_px: ws.ws_xpixel,
                    height_px: ws.ws_ypixel,
                });
            }
        }
    }
    None
}
