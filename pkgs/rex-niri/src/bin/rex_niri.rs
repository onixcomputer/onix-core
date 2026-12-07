//! Multi-subcommand Rex-to-Niri/Noctalia CLI and background supervisors (`rex-niri`).

use std::io::Write as _;
use std::process::Stdio;
use std::time::Duration;

use anyhow::{Context, Result, bail};
use clap::{Args, Parser, Subcommand};
use rexrs::ClientKind;
use rexrs::api::{Layout, session};

use rex_niri::endpoint::{RexEndpoint, connect_control, local_hostname, resolve_attach_endpoint};
use rex_niri::niri::{find_window_by_app_ids, focus_window, list_windows};
use rex_niri::status::{
    DEFAULT_STATUS_TIMEOUT_MS, collect_fleet_status_with_options, format_human_status,
    quick_resolve_session,
};
use rex_niri::terminal_launcher::{
    AttachInvocation, build_terminal_command, resolve_rex_attach_bin, select_terminal,
    spawn_detached,
};
use rex_niri::validate::{
    app_id, block_app_id, is_local_host_label, sanitize_ui_text, status_glyph, validate_host_label,
};

#[derive(Debug, Parser)]
#[command(
    name = "rex-niri",
    about = "Terminal-agnostic Rex-to-Niri/Noctalia bridge"
)]
struct Cli {
    #[command(subcommand)]
    command: Commands,
}

#[derive(Debug, Subcommand)]
enum Commands {
    /// Focus an existing Niri tile for (host, session) or spawn a new terminal tile.
    Open(OpenArgs),
    /// Probe local and tunnelled Rex hosts and report status.
    Status(StatusArgs),
    /// Open a fuzzel dmenu picker over all hosts and sessions.
    Picker(PickerArgs),
    /// Supervise persistent SSH Unix-socket tunnels under $XDG_RUNTIME_DIR/rex-fleet.
    Tunnels,
    /// Run desktop integration daemon (fuzzel prompts, xdg-open, notifications, Noctalia refresh).
    Daemon,
}

#[derive(Debug, Args)]
struct OpenArgs {
    /// Terminal emulator binary (`kitty`, `ghostty`, `foot`, `alacritty`, `wezterm`, etc.).
    #[arg(long)]
    terminal: Option<String>,
    /// Target block ID inside the session.
    #[arg(long)]
    block: Option<String>,
    /// Create a new session (`--new` or `--new=LABEL`).
    #[arg(
        long,
        num_args = 0..=1,
        default_missing_value = "",
        require_equals = true,
        value_name = "LABEL"
    )]
    new: Option<String>,
    /// Working directory when creating a new session.
    #[arg(long)]
    cwd: Option<String>,
    /// Rex host label (`local` or remote tunnel host name).
    host: String,
    /// Target session label or ID (or label when `--new` is passed without `=LABEL`).
    session: Option<String>,
}

#[derive(Debug, Args)]
struct StatusArgs {
    /// Output machine-readable JSON for Noctalia / onix-jump.
    #[arg(long)]
    json: bool,
    /// Bounded overall probe timeout in milliseconds.
    #[arg(long, default_value_t = DEFAULT_STATUS_TIMEOUT_MS, value_name = "MS")]
    timeout_ms: u64,
    /// Bypass the daemon status cache and probe all Rex sockets directly.
    #[arg(long)]
    live: bool,
}

#[derive(Debug, Args)]
struct PickerArgs {
    /// Terminal emulator binary override for spawning new tiles.
    #[arg(long)]
    terminal: Option<String>,
}

fn reject_leading_dash(opt: Option<&str>, flag: &str) -> Result<()> {
    if let Some(val) = opt
        && val.starts_with('-')
    {
        bail!("invalid {flag} value {val:?}: must not start with '-'");
    }
    Ok(())
}

async fn precreate_session(
    endpoint: &RexEndpoint,
    label: Option<&str>,
    cwd: Option<&str>,
) -> Result<(String, String, Option<String>)> {
    let mut client = connect_control(
        endpoint,
        ClientKind::Cli,
        "rex-niri-open",
        Duration::from_secs(3),
    )
    .await?;
    let mut layout = Layout::shell();
    if let Some(dir) = cwd.map(str::trim).filter(|s| !s.is_empty()) {
        layout = layout.cwd(dir);
    }
    let mut req = session::Create::new()
        .initial_windows([session::CreateInitialWindow::new().layout(layout)]);
    if let Some(lbl) = label.map(str::trim).filter(|s| !s.is_empty()) {
        req = req.label(lbl);
    }
    let created = client.call(req).await.context("session.create failed")?;
    let block_id = created
        .initial_windows
        .first()
        .and_then(|w| w.block_ids.first())
        .cloned();
    let assigned_label = client
        .call(session::List::new())
        .await
        .ok()
        .and_then(|list| {
            list.sessions
                .into_iter()
                .find(|s| s.session_id == created.session_id)
                .map(|s| s.label)
        })
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .or_else(|| {
            label
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_owned)
        })
        .unwrap_or_else(|| created.session_id.clone());
    let _ = client.close().await;
    Ok((created.session_id, assigned_label, block_id))
}

async fn resolve_default_session(endpoint: &RexEndpoint) -> Result<Option<session::Session>> {
    let Ok(mut client) = connect_control(
        endpoint,
        ClientKind::Other,
        "rex-niri-open",
        Duration::from_millis(450),
    )
    .await
    else {
        return Ok(None);
    };
    let first = client
        .call(session::List::new())
        .await
        .ok()
        .and_then(|list| list.sessions.into_iter().next());
    let _ = client.close().await;
    Ok(first)
}

async fn run_open(args: OpenArgs) -> Result<()> {
    let hostname = local_hostname();
    let is_local = is_local_host_label(&args.host, &hostname);
    let canon_host = if is_local {
        "local".to_owned()
    } else {
        validate_host_label(&args.host)?;
        args.host.clone()
    };

    reject_leading_dash(args.block.as_deref(), "--block")?;
    reject_leading_dash(args.cwd.as_deref(), "--cwd")?;

    // Determine effective new-session request and session argument.
    let (new_label, session_arg) = match args.new {
        Some(lbl) if !lbl.is_empty() => {
            reject_leading_dash(Some(&lbl), "--new")?;
            (Some(Some(lbl)), None)
        }
        Some(_) => {
            reject_leading_dash(args.session.as_deref(), "--new")?;
            (Some(args.session.clone()), None)
        }
        None => (None, args.session.clone()),
    };

    reject_leading_dash(session_arg.as_deref(), "session")?;

    let is_new_request = new_label.is_some();
    let endpoint_res = resolve_attach_endpoint(None, Some(&canon_host));

    // Resolve or pre-create the target session so app_id matches status.rs 100%.
    let (
        attach_session,
        attach_block,
        attach_new_label,
        attach_cwd,
        slug_source,
        window_candidates,
    ) = if let Some(req_label) = new_label {
        if let Ok((ref ep, _)) = endpoint_res
            && let Ok((sess_id, actual_label, created_block)) =
                precreate_session(ep, req_label.as_deref(), args.cwd.as_deref()).await
        {
            (
                Some(sess_id),
                args.block.or(created_block),
                None,
                None,
                actual_label,
                Vec::new(),
            )
        } else {
            let fallback_slug = req_label
                .clone()
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| "new".to_owned());
            (
                None,
                args.block,
                Some(req_label),
                args.cwd,
                fallback_slug,
                Vec::new(),
            )
        }
    } else {
        let resolved = match (&session_arg, &endpoint_res) {
            (Some(sess), Ok((ep, _))) => quick_resolve_session(ep, sess).await,
            (None, Ok((ep, _))) => resolve_default_session(ep).await.ok().flatten(),
            _ => None,
        };

        if session_arg.is_none()
            && resolved.is_none()
            && let Ok((ref ep, _)) = endpoint_res
            && let Ok((sess_id, actual_label, created_block)) =
                precreate_session(ep, None, args.cwd.as_deref()).await
        {
            (
                Some(sess_id),
                args.block.or(created_block),
                None,
                None,
                actual_label,
                Vec::new(),
            )
        } else {
            let mut candidates = Vec::new();
            let mut slug = session_arg.clone().unwrap_or_else(|| "default".to_owned());
            let mut attach_sess = session_arg.clone();
            let make_id = |h: &str, s: &str| match args.block.as_deref() {
                Some(blk) => block_app_id(h, s, blk),
                None => app_id(h, s),
            };

            if let Some(ref sess) = resolved {
                attach_sess = Some(sess.session_id.clone());
                let label_non_empty = sess.label.trim();
                if !label_non_empty.is_empty() {
                    slug = label_non_empty.to_owned();
                    candidates.push(make_id(&canon_host, label_non_empty));
                    if is_local && !hostname.is_empty() {
                        candidates.push(make_id(&hostname, label_non_empty));
                    }
                } else {
                    slug = sess.session_id.clone();
                }
                candidates.push(make_id(&canon_host, &sess.session_id));
                if is_local && !hostname.is_empty() {
                    candidates.push(make_id(&hostname, &sess.session_id));
                }
            }
            if let Some(raw_sess) = session_arg.as_deref() {
                candidates.push(make_id(&canon_host, raw_sess));
                if is_local && !hostname.is_empty() {
                    candidates.push(make_id(&hostname, raw_sess));
                }
            }

            (attach_sess, args.block, None, args.cwd, slug, candidates)
        }
    };

    if !window_candidates.is_empty() {
        let windows = list_windows(Duration::from_millis(600)).await;
        if let Some(win) = find_window_by_app_ids(&windows, &window_candidates) {
            focus_window(win.id).await?;
            return Ok(());
        }
    }

    let target_app_id = match (!is_new_request, attach_block.as_deref()) {
        (true, Some(blk)) => block_app_id(&canon_host, &slug_source, blk),
        _ => app_id(&canon_host, &slug_source),
    };

    let attach = AttachInvocation {
        host: canon_host,
        session: attach_session,
        block: attach_block,
        new_label: attach_new_label,
        cwd: attach_cwd,
    };

    let terminal = select_terminal(args.terminal.as_deref());
    let term_cmd_template = std::env::var("REX_NIRI_TERM_CMD").ok();
    let rex_attach_bin = resolve_rex_attach_bin();
    let cmd = build_terminal_command(
        &terminal,
        term_cmd_template.as_deref(),
        &target_app_id,
        &rex_attach_bin,
        &attach.to_args(),
    )?;

    spawn_detached(&cmd)
}

async fn run_status(args: StatusArgs) -> Result<()> {
    let status = collect_fleet_status_with_options(args.timeout_ms, args.live).await;
    if args.json {
        println!("{}", serde_json::to_string_pretty(&status)?);
    } else {
        print!("{}", format_human_status(&status));
    }
    Ok(())
}

#[derive(Debug, Clone)]
enum PickerTarget {
    Open {
        host: String,
        session_id: String,
        session_label: String,
        block_id: Option<String>,
    },
    New {
        host: String,
    },
}

async fn run_picker(args: PickerArgs) -> Result<()> {
    let status = collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, false).await;
    let mut rows = Vec::new();
    let mut targets = Vec::new();

    for host in &status.hosts {
        if !host.reachable {
            continue;
        }
        for sess in &host.sessions {
            if sess.blocks.len() > 1 {
                for (pane_idx, blk) in sess.blocks.iter().enumerate() {
                    let glyph = status_glyph(&blk.status);
                    let open_tag = if blk.open_in_niri { " [open]" } else { "" };
                    let title_suffix = if blk.title.is_empty() {
                        String::new()
                    } else {
                        format!(" — {}", sanitize_ui_text(&blk.title, 48))
                    };
                    let line = format!(
                        "{glyph} {}: {} / pane {}{title_suffix} [{}]{open_tag}",
                        sanitize_ui_text(&host.name, 48),
                        sanitize_ui_text(&sess.label, 48),
                        pane_idx + 1,
                        blk.status
                    );
                    rows.push(line);
                    targets.push(PickerTarget::Open {
                        host: host.name.clone(),
                        session_id: sess.id.clone(),
                        session_label: sess.label.clone(),
                        block_id: Some(blk.id.clone()),
                    });
                }
            } else {
                let glyph = status_glyph(&sess.status);
                let open_tag = if sess.open_in_niri { " [open]" } else { "" };
                let line = format!(
                    "{glyph} {}: {} [{}]{open_tag}",
                    sanitize_ui_text(&host.name, 48),
                    sanitize_ui_text(&sess.label, 64),
                    sess.status
                );
                rows.push(line);
                targets.push(PickerTarget::Open {
                    host: host.name.clone(),
                    session_id: sess.id.clone(),
                    session_label: sess.label.clone(),
                    block_id: None,
                });
            }
        }
    }

    for host in &status.hosts {
        if host.reachable {
            rows.push(format!(
                "+ new session on {}",
                sanitize_ui_text(&host.name, 48)
            ));
            targets.push(PickerTarget::New {
                host: host.name.clone(),
            });
        }
    }

    if rows.is_empty() {
        rows.push("+ new session on local".to_owned());
        targets.push(PickerTarget::New {
            host: "local".to_owned(),
        });
    }

    let mut child = std::process::Command::new("fuzzel")
        .args(["--dmenu", "--index", "--only-match", "--prompt", "rex> "])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .spawn()
        .context("failed to launch fuzzel --dmenu")?;

    if let Some(mut stdin) = child.stdin.take() {
        for row in &rows {
            writeln!(stdin, "{row}")?;
        }
    }

    let output = child.wait_with_output()?;
    if !output.status.success() {
        return Ok(());
    }

    let choice = String::from_utf8_lossy(&output.stdout).trim().to_owned();
    let Ok(idx) = choice.parse::<usize>() else {
        return Ok(());
    };
    let Some(target) = targets.get(idx) else {
        return Ok(());
    };

    match target {
        PickerTarget::Open {
            host,
            session_id,
            session_label,
            block_id,
        } => {
            let arg = if session_id.is_empty() {
                session_label.clone()
            } else {
                session_id.clone()
            };
            run_open(OpenArgs {
                terminal: args.terminal,
                block: block_id.clone(),
                new: None,
                cwd: None,
                host: host.clone(),
                session: Some(arg),
            })
            .await
        }
        PickerTarget::New { host } => {
            run_open(OpenArgs {
                terminal: args.terminal,
                block: None,
                new: Some(String::new()),
                cwd: None,
                host: host.clone(),
                session: None,
            })
            .await
        }
    }
}

#[tokio::main]
async fn main() {
    let cli = Cli::parse();
    let res = match cli.command {
        Commands::Open(args) => run_open(args).await,
        Commands::Status(args) => run_status(args).await,
        Commands::Picker(args) => run_picker(args).await,
        Commands::Tunnels => rex_niri::tunnels::run_tunnels_supervisor().await,
        Commands::Daemon => rex_niri::daemon::run_daemon().await,
    };

    if let Err(err) = res {
        eprintln!("rex-niri: {err:#}");
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cli_parses_open_variants() {
        let normal = Cli::try_parse_from(["rex-niri", "open", "aspen1", "redox"]).unwrap();
        match normal.command {
            Commands::Open(a) => {
                assert_eq!(a.host, "aspen1");
                assert_eq!(a.session.as_deref(), Some("redox"));
                assert_eq!(a.new, None);
            }
            _ => panic!("expected Open"),
        }

        let new_bare = Cli::try_parse_from(["rex-niri", "open", "--new", "local"]).unwrap();
        match new_bare.command {
            Commands::Open(a) => {
                assert_eq!(a.host, "local");
                assert_eq!(a.new.as_deref(), Some(""));
            }
            _ => panic!("expected Open"),
        }

        let new_eq = Cli::try_parse_from(["rex-niri", "open", "--new=work", "local"]).unwrap();
        match new_eq.command {
            Commands::Open(a) => {
                assert_eq!(a.host, "local");
                assert_eq!(a.new.as_deref(), Some("work"));
            }
            _ => panic!("expected Open"),
        }

        let st =
            Cli::try_parse_from(["rex-niri", "status", "--json", "--timeout-ms", "750"]).unwrap();
        match st.command {
            Commands::Status(s) => {
                assert!(s.json);
                assert_eq!(s.timeout_ms, 750);
            }
            _ => panic!("expected Status"),
        }

        assert!(reject_leading_dash(Some("-bad"), "--cwd").is_err());
        assert!(reject_leading_dash(Some("/tmp"), "--cwd").is_ok());
    }
}
