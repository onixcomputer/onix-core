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
    for entry in raw.split(',') {
        let trimmed = entry.trim();
        if trimmed == "*" || (!trimmed.is_empty() && trimmed.eq_ignore_ascii_case(host)) {
            return true;
        }
    }
    false
}

/// Returns true when `host` refers to the local machine.
pub fn is_local_host_label(host: &str, local_hostname: &str) -> bool {
    let trimmed = host.trim();
    trimmed.is_empty()
        || trimmed.eq_ignore_ascii_case("local")
        || trimmed.eq_ignore_ascii_case("localhost")
        || (!local_hostname.is_empty() && trimmed.eq_ignore_ascii_case(local_hostname))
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
    }
}
