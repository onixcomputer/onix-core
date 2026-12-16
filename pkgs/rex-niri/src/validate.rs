//! Validation, sanitization, and formatting helpers shared across `rex-niri` and `rex-attach`.

use anyhow::{Result, bail, ensure};
use percent_encoding::percent_decode_str;
use url::Url;

/// Parsed `ssh://[user@]host[:port][/remote/socket/path]` endpoint.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SshEndpoint {
    pub user: Option<String>,
    pub host: String,
    pub port: Option<u16>,
    pub remote_socket: Option<String>,
}

impl SshEndpoint {
    /// Returns `[user@]host` for passing to `ssh`.
    pub fn destination(&self) -> String {
        match &self.user {
            Some(user) => format!("{user}@{}", self.host),
            None => self.host.clone(),
        }
    }
}

/// Sanitizes an arbitrary string into a lowercase `[a-z0-9-]` slug suitable for Wayland `app_id`.
pub fn sanitize_slug(input: &str, fallback: &str) -> String {
    let mut slug = String::new();
    let mut prev_dash = true;
    for ch in input.chars() {
        if ch.is_ascii_alphanumeric() {
            slug.push(ch.to_ascii_lowercase());
            prev_dash = false;
        } else if !prev_dash {
            slug.push('-');
            prev_dash = true;
        }
        if slug.len() >= 64 {
            break;
        }
    }
    while slug.ends_with('-') {
        slug.pop();
    }
    if slug.is_empty() {
        fallback.to_owned()
    } else {
        slug
    }
}

/// Computes the deterministic Wayland `app_id` `rex.<host-slug>.<session-slug>`.
pub fn app_id(host: &str, session: &str) -> String {
    let host_slug = sanitize_slug(host, "local");
    let session_slug = sanitize_slug(session, "default");
    format!("rex.{host_slug}.{session_slug}")
}

/// Computes a deterministic Wayland `app_id` scoped to a specific block/pane:
/// `rex.<host-slug>.<session-slug>.<short-block-slug>`.
pub fn block_app_id(host: &str, session: &str, block: &str) -> String {
    let base = app_id(host, session);
    let clean: String = block
        .chars()
        .filter(char::is_ascii_alphanumeric)
        .map(|c| c.to_ascii_lowercase())
        .collect();
    let short = if clean.len() > 8 {
        &clean[clean.len() - 8..]
    } else if clean.is_empty() {
        "pane"
    } else {
        clean.as_str()
    };
    format!("{base}.{short}")
}

/// Builds all canonical Wayland `app_id` prefixes (`rex.<host>.<session>`) that could identify `(host, session)`.
pub fn session_app_id_candidates(
    host: &str,
    session_label: &str,
    session_id: &str,
    local_hostname: &str,
) -> Vec<String> {
    let mut candidates = Vec::new();
    let mut push_unique = |cand: String| {
        if !candidates.contains(&cand) {
            candidates.push(cand);
        }
    };
    if !session_label.is_empty() {
        push_unique(app_id(host, session_label));
    }
    if !session_id.is_empty() {
        push_unique(app_id(host, session_id));
    }
    if is_local_host_label(host, local_hostname) && !local_hostname.is_empty() {
        if !session_label.is_empty() {
            push_unique(app_id(local_hostname, session_label));
        }
        if !session_id.is_empty() {
            push_unique(app_id(local_hostname, session_id));
        }
        if !host.eq_ignore_ascii_case("local") {
            if !session_label.is_empty() {
                push_unique(app_id("local", session_label));
            }
            if !session_id.is_empty() {
                push_unique(app_id("local", session_id));
            }
        }
    }
    candidates
}

/// Returns true if `candidate_app_id` matches any session `app_id` prefix (exact or `.<block_slug>`).
pub fn app_id_matches_candidates(candidate_app_id: &str, session_candidates: &[String]) -> bool {
    session_candidates.iter().any(|cand| {
        candidate_app_id == cand
            || (candidate_app_id.len() > cand.len()
                && candidate_app_id.starts_with(cand)
                && candidate_app_id.as_bytes()[cand.len()] == b'.')
    })
}

/// Strips an optional case-insensitive trailing `.local` mDNS suffix (common in macOS `gethostname()`).
pub fn strip_local_mdns_suffix(host: &str) -> &str {
    let trimmed = host.trim();
    if trimmed.len() > 6 && trimmed[trimmed.len() - 6..].eq_ignore_ascii_case(".local") {
        &trimmed[..trimmed.len() - 6]
    } else {
        trimmed
    }
}

/// Returns true if `host` is allowed to open desktop URLs (`client.url.open`) without
/// an interactive confirmation prompt.
///
/// Local hosts are always allowed. Remote hosts require an explicit match in
/// `REX_NIRI_ALLOW_REMOTE_OPEN` (comma-separated host labels, or `*`).
pub fn is_remote_open_allowed(host: &str, local_hostname: &str, allow_env: Option<&str>) -> bool {
    if is_local_host_label(host, local_hostname) {
        return true;
    }
    let Some(raw) = allow_env else {
        return false;
    };
    let host_norm = strip_local_mdns_suffix(host);
    for entry in raw.split(',') {
        let trimmed = entry.trim();
        if trimmed == "*"
            || (!trimmed.is_empty()
                && (trimmed.eq_ignore_ascii_case(host.trim())
                    || strip_local_mdns_suffix(trimmed).eq_ignore_ascii_case(host_norm)))
        {
            return true;
        }
    }
    false
}

/// Returns true when `host` refers to the local machine (handling macOS `.local` mDNS suffixes).
pub fn is_local_host_label(host: &str, local_hostname: &str) -> bool {
    let trimmed = host.trim();
    if trimmed.is_empty()
        || trimmed.eq_ignore_ascii_case("local")
        || trimmed.eq_ignore_ascii_case("localhost")
    {
        return true;
    }
    let local_trimmed = local_hostname.trim();
    if local_trimmed.is_empty() {
        return false;
    }
    trimmed.eq_ignore_ascii_case(local_trimmed)
        || strip_local_mdns_suffix(trimmed)
            .eq_ignore_ascii_case(strip_local_mdns_suffix(local_trimmed))
}

/// Validates a host label used as a socket filename stem under `$XDG_RUNTIME_DIR/rex-fleet/`.
pub fn validate_host_label(label: &str) -> Result<()> {
    ensure!(!label.is_empty(), "host label must not be empty");
    ensure!(label.len() <= 64, "host label exceeds 64 bytes");
    ensure!(
        !label.starts_with('-') && !label.starts_with('.'),
        "host label {label:?} must not start with '-' or '.'"
    );
    ensure!(
        label
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-')),
        "host label {label:?} contains unsupported characters"
    );
    ensure!(
        !label.contains(".."),
        "host label {label:?} must not contain '..'"
    );
    Ok(())
}

fn validate_ssh_token(value: &str, field: &str) -> Result<()> {
    ensure!(!value.is_empty(), "ssh {field} must not be empty");
    ensure!(
        !value.starts_with('-'),
        "ssh {field} {value:?} must not start with '-'"
    );
    ensure!(
        value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b':' | b'-')),
        "ssh {field} {value:?} contains unsafe characters"
    );
    Ok(())
}

/// Validates and parses an `ssh://[user@]host[:port][/remote/socket/path]` endpoint URL.
pub fn parse_ssh_endpoint(raw: &str) -> Result<SshEndpoint> {
    let trimmed = raw.trim();
    ensure!(trimmed.starts_with("ssh://"), "not an ssh:// endpoint");
    let parsed = Url::parse(trimmed)?;
    ensure!(parsed.scheme() == "ssh", "expected ssh:// scheme");
    ensure!(
        parsed.query().is_none() && parsed.fragment().is_none(),
        "ssh endpoint must not carry query or fragment"
    );
    ensure!(
        parsed.password().is_none(),
        "ssh endpoint must not embed a password"
    );

    let host = parsed
        .host_str()
        .map(|h| h.trim_start_matches('[').trim_end_matches(']'))
        .ok_or_else(|| anyhow::anyhow!("ssh endpoint missing host"))?;
    validate_ssh_token(host, "host")?;
    ensure!(
        !host.contains('@'),
        "ssh host {host:?} must not contain '@'"
    );

    let user = if parsed.username().is_empty() {
        None
    } else {
        let decoded = percent_decode_str(parsed.username()).decode_utf8()?;
        validate_ssh_token(&decoded, "user")?;
        ensure!(
            !decoded.contains('@') && !decoded.contains(':'),
            "ssh user {decoded:?} contains invalid characters"
        );
        Some(decoded.into_owned())
    };

    let port = match parsed.port() {
        Some(0) => bail!("ssh port must not be 0"),
        other => other,
    };

    let raw_path = parsed.path();
    let remote_socket = if raw_path.is_empty() || raw_path == "/" {
        None
    } else {
        let decoded = percent_decode_str(raw_path).decode_utf8()?.into_owned();
        validate_remote_socket_path(&decoded)?;
        Some(decoded)
    };

    Ok(SshEndpoint {
        user,
        host: host.to_owned(),
        port,
        remote_socket,
    })
}

/// Validates a remote Unix socket path before passing it to `ssh -L`.
pub fn validate_remote_socket_path(path: &str) -> Result<()> {
    ensure!(!path.is_empty(), "remote socket path must not be empty");
    ensure!(
        path.starts_with('/'),
        "remote socket path {path:?} must be absolute"
    );
    ensure!(
        !path.starts_with('-'),
        "remote socket path {path:?} must not start with '-'"
    );
    ensure!(
        !path.contains(':')
            && !path
                .chars()
                .any(|c| c.is_control() || c == '\n' || c == '\r'),
        "remote socket path {path:?} contains unsafe characters"
    );
    Ok(())
}

/// Dangerous executable/library extensions rejected for `file://` desktop bridge downloads.
const DANGEROUS_FILE_EXTENSIONS: &[&str] = &[
    "desktop", "sh", "bash", "zsh", "fish", "exe", "bat", "cmd", "appimage", "run", "msi", "deb",
    "rpm", "so",
];

/// Strictly validates an external URL for `xdg-open`: only `http://`, `https://`, and `mailto:`.
pub fn validate_open_url(raw: &str) -> Result<String> {
    let trimmed = raw.trim();
    ensure!(!trimmed.is_empty(), "URL must not be empty");
    ensure!(!trimmed.starts_with('-'), "URL must not start with '-'");
    ensure!(
        !trimmed.chars().any(|c| c.is_control() || c.is_whitespace()),
        "URL contains whitespace or control characters"
    );
    let parsed = Url::parse(trimmed)?;
    match parsed.scheme() {
        "http" | "https" => {
            ensure!(
                parsed.host_str().is_some_and(|h| !h.is_empty()),
                "HTTP(S) URL must include a host"
            );
        }
        "mailto" => {
            ensure!(
                !parsed.path().is_empty(),
                "mailto URL must include an address"
            );
        }
        other => bail!("disallowed URL scheme {other:?}; only http, https, and mailto are allowed"),
    }
    Ok(parsed.into())
}

/// Checks that `filename` does not end with '.' or whitespace and its final extension is not blocked.
pub fn validate_safe_download_filename(filename: &str) -> Result<()> {
    ensure!(!filename.is_empty(), "filename must not be empty");
    ensure!(
        filename.trim_end() == filename && !filename.ends_with('.'),
        "refusing filename with trailing dot or whitespace"
    );
    if let Some(ext) = std::path::Path::new(filename)
        .extension()
        .and_then(|e| e.to_str())
    {
        let lower = ext.to_ascii_lowercase();
        ensure!(
            !DANGEROUS_FILE_EXTENSIONS.contains(&lower.as_str()),
            "refusing to open potentially executable file extension .{lower}"
        );
    }
    Ok(())
}

/// Parses and validates a `file://` URL for `com.superlogical.terminal.download_begin`.
/// Returns the percent-decoded filesystem path after rejecting dangerous executable extensions.
pub fn parse_file_open_url(raw: &str) -> Result<String> {
    let trimmed = raw.trim();
    ensure!(!trimmed.is_empty(), "file URL must not be empty");
    ensure!(
        !trimmed.starts_with('-'),
        "file URL must not start with '-'"
    );
    ensure!(
        !trimmed.chars().any(char::is_control),
        "file URL contains control characters"
    );
    let parsed = Url::parse(trimmed)?;
    ensure!(parsed.scheme() == "file", "not a file:// URL");
    let decoded = percent_decode_str(parsed.path())
        .decode_utf8()
        .map_err(|e| anyhow::anyhow!("file URL path is not valid UTF-8: {e}"))?
        .into_owned();
    ensure!(!decoded.is_empty(), "file URL path must not be empty");
    ensure!(
        decoded != "/" && !decoded.ends_with('/'),
        "file URL must point to a file, not a directory"
    );
    ensure!(
        !decoded.chars().any(|c| c.is_control() || c == '\0'),
        "file path contains control characters"
    );
    ensure!(
        decoded.trim_end() == decoded && !decoded.ends_with('.'),
        "refusing file path with trailing dot or whitespace"
    );
    let raw_name = std::path::Path::new(&decoded)
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or_else(|| anyhow::anyhow!("file URL missing filename"))?;
    validate_safe_download_filename(raw_name)?;
    let sanitized = sanitize_download_filename(&decoded);
    validate_safe_download_filename(&sanitized)?;
    Ok(decoded)
}

/// Sanitizes a file path's basename into a safe local filename component (`[A-Za-z0-9._-]`),
/// preserving the outer extension so truncation never exposes a blocked inner extension.
pub fn sanitize_download_filename(path: &str) -> String {
    let raw_name = std::path::Path::new(path)
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("file");
    let mut clean: String = raw_name
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-') {
                c
            } else {
                '_'
            }
        })
        .collect();
    while clean.starts_with('.') || clean.starts_with('-') {
        clean.remove(0);
    }
    while clean.ends_with('.') {
        clean.pop();
    }
    if clean.len() > 96 {
        if let Some(dot) = clean.rfind('.')
            && dot > 0
        {
            let ext = &clean[dot..];
            let ext_kept = if ext.len() <= 48 { ext } else { &ext[..48] };
            let prefix_len = 96usize.saturating_sub(ext_kept.len());
            let prefix = clean[..prefix_len].trim_end_matches('.');
            clean = format!("{prefix}{ext_kept}");
        } else {
            clean.truncate(96);
        }
    }
    if clean.is_empty() {
        "file".to_owned()
    } else {
        clean
    }
}

#[cfg(target_os = "linux")]
fn fill_random_bytes(bytes: &mut [u8]) -> Result<()> {
    let mut filled = 0usize;
    while filled < bytes.len() {
        let rc = unsafe {
            libc::getrandom(bytes[filled..].as_mut_ptr().cast(), bytes.len() - filled, 0)
        };
        if rc < 0 {
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            return Err(err.into());
        }
        if rc == 0 {
            bail!("getrandom returned 0 bytes");
        }
        filled += rc as usize;
    }
    Ok(())
}

#[cfg(not(target_os = "linux"))]
fn fill_random_bytes(bytes: &mut [u8]) -> Result<()> {
    use std::io::Read as _;
    let mut file = std::fs::File::open("/dev/urandom")?;
    file.read_exact(bytes)?;
    Ok(())
}

/// Generates a lowercase canonical RFC 4122 UUIDv4 using OS entropy (`getrandom(2)` on Linux, `/dev/urandom` on other Unix).
pub fn generate_uuid_v4() -> Result<String> {
    let mut bytes = [0u8; 16];
    fill_random_bytes(&mut bytes)?;
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    Ok(format!(
        "{:02x}{:02x}{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}",
        bytes[0],
        bytes[1],
        bytes[2],
        bytes[3],
        bytes[4],
        bytes[5],
        bytes[6],
        bytes[7],
        bytes[8],
        bytes[9],
        bytes[10],
        bytes[11],
        bytes[12],
        bytes[13],
        bytes[14],
        bytes[15]
    ))
}

/// Converts a `com.superlogical.terminal.pwd` value (`file://host/path`, `file:///path`, or plain path)
/// into a plain filesystem path, percent-decoding `file://` URLs.
pub fn parse_pwd_to_path(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.starts_with('-') || trimmed.chars().any(char::is_control) {
        return None;
    }
    if trimmed.starts_with("file://") {
        let parsed = Url::parse(trimmed).ok()?;
        if parsed.scheme() != "file" {
            return None;
        }
        let decoded = percent_decode_str(parsed.path())
            .decode_utf8()
            .ok()?
            .into_owned();
        if decoded.is_empty() || decoded.starts_with('-') || decoded.chars().any(char::is_control) {
            return None;
        }
        return Some(decoded);
    }
    Some(trimmed.to_owned())
}

/// Validates a Rex session/block identifier token before passing it as a CLI argument.
pub fn validate_rex_id_token(raw: &str, field: &str) -> Result<()> {
    ensure!(!raw.is_empty(), "{field} must not be empty");
    ensure!(raw.len() <= 128, "{field} exceeds 128 bytes");
    ensure!(
        !raw.starts_with('-'),
        "{field} {raw:?} must not start with '-'"
    );
    ensure!(
        !raw.chars().any(|c| c.is_control() || c.is_whitespace()),
        "{field} {raw:?} contains whitespace or control characters"
    );
    Ok(())
}

/// Strips control characters, directional overrides, and zero-width markers, folding whitespace.
pub fn sanitize_ui_text(text: &str, max_chars: usize) -> String {
    let mut cleaned = String::new();
    let mut len = 0usize;
    let mut pending_space = false;
    for c in text.chars() {
        if c.is_whitespace() {
            pending_space = len > 0;
            continue;
        }
        if c.is_control()
            || matches!(
                c,
                '\u{061c}'
                    | '\u{200b}'
                    | '\u{200e}'..='\u{200f}'
                    | '\u{202a}'..='\u{202e}'
                    | '\u{2060}'
                    | '\u{2066}'..='\u{2069}'
                    | '\u{feff}'
                    | '\u{fff9}'..='\u{fffb}'
                    | '\u{e0000}'..='\u{e007f}'
            )
        {
            continue;
        }
        if len + usize::from(pending_space) >= max_chars {
            break;
        }
        if pending_space {
            cleaned.push(' ');
            len += 1;
            pending_space = false;
        }
        cleaned.push(c);
        len += 1;
    }
    cleaned
}

/// Maps a Rex OSC 7501 program status string to a single display glyph.
pub fn status_glyph(state: &str) -> &'static str {
    match state {
        "blocked" => "⚠",
        "error" => "✖",
        "working" => "●",
        "done" => "✓",
        _ => "·",
    }
}

/// Normalizes an OSC 7501 program state string to one of the five canonical states.
pub fn normalize_program_state(state: &str) -> &'static str {
    match state {
        "blocked" => "blocked",
        "error" => "error",
        "working" => "working",
        "done" => "done",
        _ => "idle",
    }
}

/// Returns the highest-priority status among a sequence of states (`blocked` > `error` > `working` > `done` > `idle`).
pub fn highest_program_state<'a>(states: impl IntoIterator<Item = &'a str>) -> &'static str {
    let rank = |s: &str| match s {
        "blocked" => 4,
        "error" => 3,
        "working" => 2,
        "done" => 1,
        _ => 0,
    };
    let mut best = "idle";
    let mut best_rank = 0;
    for state in states {
        let norm = normalize_program_state(state);
        let r = rank(norm);
        if r > best_rank {
            best = norm;
            best_rank = r;
        }
    }
    best
}

/// Formats an OSC 2 window title escape sequence for any Wayland terminal emulator.
pub fn format_osc2_title(host: &str, session: &str, state: &str, title: &str) -> String {
    let glyph = status_glyph(state);
    let host_clean = sanitize_ui_text(host, 48);
    let session_clean = sanitize_ui_text(session, 64);
    let title_clean = sanitize_ui_text(title, 120);
    let body = if title_clean.is_empty() {
        format!("{glyph} [{host_clean}] {session_clean}")
    } else {
        format!("{glyph} [{host_clean}] {session_clean} — {title_clean}")
    };
    format!("\x1b]2;{body}\x07")
}

/// Parses an OSC 2 window title written by `rex-attach` (`<glyph> [<host>] <session>[ — <title>]`)
/// into `(host_slug, session_slug)`.
pub fn parse_rex_osc2_title(title: &str) -> Option<(String, String)> {
    let trimmed = title.trim();
    let open = trimmed.find('[')?;
    let prefix = trimmed[..open].trim();
    if !matches!(prefix, "⚠" | "✖" | "●" | "✓" | "·") {
        return None;
    }
    let after_open = &trimmed[open + 1..];
    let close = after_open.find(']')?;
    let host_raw = after_open[..close].trim();
    if host_raw.is_empty() {
        return None;
    }
    let rest = after_open[close + 1..].trim_start();
    let session_raw = rest.split(" — ").next()?.trim();
    if session_raw.is_empty() {
        return None;
    }
    Some((
        sanitize_slug(host_raw, "local"),
        sanitize_slug(session_raw, "default"),
    ))
}

/// Synthesizes a canonical `rex.<host-slug>.<session-slug>` ID from an OSC 2 window title.
pub fn synthetic_rex_app_id_from_title(title: &str) -> Option<String> {
    let (host_slug, session_slug) = parse_rex_osc2_title(title)?;
    Some(format!("rex.{host_slug}.{session_slug}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn app_id_sanitization_is_deterministic() {
        assert_eq!(
            app_id("britton-desktop", "redox"),
            "rex.britton-desktop.redox"
        );
        assert_eq!(
            app_id("Aspen_1.local", "my session / #2"),
            "rex.aspen-1-local.my-session-2"
        );
        assert_eq!(app_id("...", "///"), "rex.local.default");
        assert_eq!(
            block_app_id(
                "local",
                "noble",
                "block:01a25207-17ca-7e2f-8a23-0c02a3f9f5ff"
            ),
            "rex.local.noble.a3f9f5ff"
        );
        assert_eq!(block_app_id("local", "noble", "b2"), "rex.local.noble.b2");
    }

    #[test]
    fn remote_open_policy_requires_opt_in_for_remote_hosts() {
        assert!(is_remote_open_allowed("local", "aspen3", None));
        assert!(is_remote_open_allowed("aspen3", "aspen3", None));
        assert!(!is_remote_open_allowed("instantfill-vm", "aspen3", None));
        assert!(is_remote_open_allowed(
            "britton-desktop",
            "aspen3",
            Some("aspen1, britton-desktop")
        ));
        assert!(!is_remote_open_allowed(
            "instantfill-vm",
            "aspen3",
            Some("aspen1, britton-desktop")
        ));
        assert!(is_remote_open_allowed(
            "instantfill-vm",
            "aspen3",
            Some("*")
        ));
    }

    #[test]
    fn host_label_validation_rejects_traversal_and_flags() {
        assert!(validate_host_label("aspen1").is_ok());
        assert!(validate_host_label("britton-desktop.ts").is_ok());
        for bad in [
            "",
            "-oProxyCommand=foo",
            ".hidden",
            "../etc",
            "a/b",
            "a b",
            "x\0y",
        ] {
            assert!(validate_host_label(bad).is_err(), "{bad:?} should fail");
        }
    }

    #[test]
    fn ssh_endpoint_parsing_and_validation() {
        let ep =
            parse_ssh_endpoint("ssh://britton@aspen1.local:2222/run/user/1000/rex/server.sock")
                .unwrap();
        assert_eq!(ep.user.as_deref(), Some("britton"));
        assert_eq!(ep.host, "aspen1.local");
        assert_eq!(ep.port, Some(2222));
        assert_eq!(
            ep.remote_socket.as_deref(),
            Some("/run/user/1000/rex/server.sock")
        );
        assert_eq!(ep.destination(), "britton@aspen1.local");

        let bare = parse_ssh_endpoint("ssh://aspen2").unwrap();
        assert_eq!(bare.user, None);
        assert_eq!(bare.host, "aspen2");
        assert_eq!(bare.port, None);
        assert_eq!(bare.remote_socket, None);

        for bad in [
            "http://example.com",
            "ssh://-oProxyCommand=id@host",
            "ssh://user@-evil",
            "ssh://user:pass@host",
            "ssh://host:0",
            "ssh://host/tmp/a:b.sock",
            "ssh://%r@host",
            "ssh://user@host%n",
        ] {
            assert!(parse_ssh_endpoint(bad).is_err(), "{bad:?} should fail");
        }
    }

    #[test]
    fn open_url_allowlist_is_strict() {
        assert!(validate_open_url("https://example.com/a?b=1&c=2").is_ok());
        assert!(validate_open_url("http://127.0.0.1:8080/callback").is_ok());
        assert!(validate_open_url("mailto:user@example.com").is_ok());
        for bad in [
            "",
            "-h",
            "file:///etc/passwd",
            "javascript:alert(1)",
            "data:text/html,<script>",
            "https://example.com/\nrm -rf /",
            "https://example.com/ with space",
            "ftp://example.com/a",
        ] {
            assert!(
                validate_open_url(bad).is_err(),
                "{bad:?} should be rejected"
            );
        }
    }

    #[test]
    fn sanitize_strips_controls_and_bidi() {
        let dirty = "hello\x1b[31m\u{202e} world\n\t!";
        assert_eq!(sanitize_ui_text(dirty, 64), "hello[31m world !");
    }

    #[test]
    fn program_state_priority_and_osc2() {
        assert_eq!(
            highest_program_state(["idle", "done", "working"]),
            "working"
        );
        assert_eq!(
            highest_program_state(["working", "error", "blocked"]),
            "blocked"
        );
        assert_eq!(highest_program_state(["unknown"]), "idle");
        assert_eq!(
            format_osc2_title("local", "redox", "working", "cargo test\x07"),
            "\x1b]2;● [local] redox — cargo test\x07"
        );
        assert_eq!(
            parse_rex_osc2_title("● [aspen1] redox — cargo test"),
            Some(("aspen1".to_owned(), "redox".to_owned()))
        );
        assert_eq!(
            synthetic_rex_app_id_from_title("⚠ [britton-desktop] my session"),
            Some("rex.britton-desktop.my-session".to_owned())
        );
        assert_eq!(parse_rex_osc2_title("[not-rex] docs"), None);
    }

    #[test]
    fn file_open_url_validates_and_blocks_dangerous_extensions() {
        assert_eq!(
            parse_file_open_url("file:///home/brittonr/my%20report.pdf").unwrap(),
            "/home/brittonr/my report.pdf"
        );
        assert_eq!(
            parse_file_open_url("file://aspen1/tmp/image.png").unwrap(),
            "/tmp/image.png"
        );
        // Long >16-char outer extension must NOT be chopped off to expose an inner blocked extension.
        let long_outer = format!("/tmp/{}.desktop.12345678901234567", "a".repeat(88));
        let sanitized_long = sanitize_download_filename(&long_outer);
        assert!(sanitized_long.ends_with(".12345678901234567"));
        assert!(validate_safe_download_filename(&sanitized_long).is_ok());

        for bad in [
            "file:///tmp/evil.desktop",
            "file:///tmp/run.SH",
            "file:///tmp/evil.sh.",
            "file:///tmp/evil.desktop%20",
            "file:///tmp/evil.sh%09",
            "file:///tmp/x.bash",
            "file:///tmp/x.exe",
            "file:///tmp/x.AppImage",
            "file:///tmp/x.so",
            "file:///tmp/x.deb",
            "http://example.com/a.pdf",
            "file:///",
        ] {
            assert!(parse_file_open_url(bad).is_err(), "{bad:?} should fail");
        }
        assert!(validate_safe_download_filename("payload.DESKTOP").is_err());
    }

    #[test]
    fn sanitize_download_filename_and_uuid_and_pwd() {
        assert_eq!(
            sanitize_download_filename("/tmp/my file (1).png"),
            "my_file__1_.png"
        );
        assert_eq!(sanitize_download_filename("/tmp/..hidden"), "hidden");
        assert_eq!(sanitize_download_filename("/tmp/-flag.txt"), "flag.txt");

        let u = generate_uuid_v4().unwrap();
        assert_eq!(u.len(), 36);
        assert_eq!(u.as_bytes()[14], b'4');
        assert!(matches!(u.as_bytes()[19], b'8' | b'9' | b'a' | b'b'));

        assert_eq!(
            parse_pwd_to_path("file://aspen1/home/brittonr/my%20repo").as_deref(),
            Some("/home/brittonr/my repo")
        );
        assert_eq!(
            parse_pwd_to_path("file:///srv/app").as_deref(),
            Some("/srv/app")
        );
        assert_eq!(
            parse_pwd_to_path("/home/brittonr").as_deref(),
            Some("/home/brittonr")
        );
        assert!(parse_pwd_to_path("-rf").is_none());
        assert!(parse_pwd_to_path("").is_none());
    }

    #[test]
    fn mdns_local_suffix_normalization_handles_britton_air() {
        assert_eq!(strip_local_mdns_suffix("britton-air.local"), "britton-air");
        assert_eq!(strip_local_mdns_suffix("britton-air.LOCAL"), "britton-air");
        assert_eq!(strip_local_mdns_suffix(".local"), ".local");
        assert!(is_local_host_label("britton-air", "britton-air.local"));
        assert!(is_local_host_label("britton-air.local", "britton-air"));
        assert!(!is_local_host_label("britton-air", "britton-desktop"));
        assert!(is_remote_open_allowed(
            "britton-air.local",
            "aspen3",
            Some("britton-desktop,britton-air")
        ));
    }
}
