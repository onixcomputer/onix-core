//! Multi-subcommand Rex-to-Niri/Noctalia CLI and background supervisors (`rex-niri`).

use std::io::Write as _;
use std::process::Stdio;
use std::time::Duration;

use anyhow::{Context, Result, bail, ensure};
use clap::{Args, Parser, Subcommand};
use rexrs::ClientKind;
use rexrs::api::{BlockMethod, Layout, session, terminal};

use rex_niri::endpoint::{RexEndpoint, connect_control, local_hostname, resolve_attach_endpoint};
use rex_niri::niri::{
    consume_window_into_column, find_window_by_app_ids, focus_window, get_focused_window,
    list_windows,
};
use rex_niri::pids::signal_all_rex_attach;
use rex_niri::status::{
    DEFAULT_STATUS_TIMEOUT_MS, FleetStatus, collect_fleet_status_with_options,
    collect_view_block_ids, format_human_status, quick_resolve_session,
};
use rex_niri::terminal_launcher::{
    AttachInvocation, LaunchCommand, build_terminal_command, resolve_rex_attach_bin,
    select_terminal, spawn_detached,
};
use rex_niri::tunnels::{
    build_ssh_port_forward_args, lookup_ssh_endpoint_for_host, pick_free_local_port,
};
use rex_niri::validate::{
    app_id, block_app_id, is_local_host_label, parse_pwd_to_path, sanitize_ui_text, status_glyph,
    validate_host_label,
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
    /// Spawn a new Rex session on the focused Niri tile's host and working directory.
    SpawnHere(SpawnHereArgs),
    /// Jump directly to the highest-priority blocked/error Rex session across the fleet.
    NextAttention(NextAttentionArgs),
    /// Release Rex block resize ownership on all local `rex-attach` windows (`SIGUSR2`).
    DisownAll,
    /// Forward a listening dev-server port from a Rex host to localhost and open it in the browser.
    Forward(ForwardArgs),
    /// Probe local and tunnelled Rex hosts and report status.
    Status(StatusArgs),
    /// Open a fuzzel dmenu picker over all hosts, sessions, and listening ports.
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
    /// Open every block of a multi-pane session stacked into one Niri column.
    #[arg(long)]
    all_panes: bool,
    /// Require the target session/block to already exist; fail instead of spawning a fallback shell.
    #[arg(long)]
    existing_only: bool,
    /// Rex host label (`local` or remote tunnel host name).
    host: String,
    /// Target session label or ID (or label when `--new` is passed without `=LABEL`).
    session: Option<String>,
}

#[derive(Debug, Args)]
struct SpawnHereArgs {
    /// Terminal emulator binary override for spawning the new tile.
    #[arg(long)]
    terminal: Option<String>,
}

#[derive(Debug, Args)]
struct NextAttentionArgs {
    /// Terminal emulator binary override for spawning a new tile.
    #[arg(long)]
    terminal: Option<String>,
}

#[derive(Debug, Args)]
struct ForwardArgs {
    /// Remote bind address reported by `com.superlogical.terminal.ports` (e.g. `127.0.0.1` or `::1`).
    #[arg(long)]
    addr: Option<String>,
    /// Rex host label (`local` or remote SSH host label from `hosts.list`).
    host: String,
    /// Remote TCP port number to forward and open.
    port: u16,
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

        if args.existing_only {
            let sess = resolved.as_ref().ok_or_else(|| {
                anyhow::anyhow!(
                    "session {:?} not found on host {:?}",
                    session_arg.as_deref().unwrap_or(""),
                    canon_host
                )
            })?;
            if let Some(ref blk) = args.block {
                let (ep, _) = endpoint_res
                    .as_ref()
                    .map_err(|e| anyhow::anyhow!("{e:#}"))?;
                let blocks = resolve_session_block_ids(ep, &sess.session_id)
                    .await
                    .unwrap_or_default();
                ensure!(
                    blocks.iter().any(|b| b == blk),
                    "block {blk:?} not found in session {:?}",
                    sess.session_id
                );
            }
        }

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

    if args.all_panes
        && !is_new_request
        && let Some(ref sess_id) = attach_session
        && let Ok((ref ep, _)) = endpoint_res
        && let Some(block_ids) = resolve_session_block_ids(ep, sess_id).await
        && block_ids.len() > 1
    {
        let mut windows = list_windows(Duration::from_millis(600)).await;
        let terminal = select_terminal(args.terminal.as_deref());
        let term_cmd_template = std::env::var("REX_NIRI_TERM_CMD").ok();
        let rex_attach_bin = resolve_rex_attach_bin();
        let mut anchor_window_id: Option<u64> = None;

        for (idx, blk_id) in block_ids.iter().enumerate() {
            let blk_target_app_id = block_app_id(&canon_host, &slug_source, blk_id);
            let mut blk_candidates = vec![blk_target_app_id.clone()];
            if is_local && !hostname.is_empty() {
                blk_candidates.push(block_app_id(&hostname, &slug_source, blk_id));
            }
            if let Some(sess) = attach_session.as_deref()
                && sess != slug_source
            {
                blk_candidates.push(block_app_id(&canon_host, sess, blk_id));
                if is_local && !hostname.is_empty() {
                    blk_candidates.push(block_app_id(&hostname, sess, blk_id));
                }
            }

            if let Some(win) = find_window_by_app_ids(&windows, &blk_candidates) {
                if anchor_window_id.is_none() {
                    anchor_window_id = Some(win.id);
                }
                if idx == 0 {
                    let _ = focus_window(win.id).await;
                }
                continue;
            }

            if idx >= 1
                && let Some(anchor_id) = anchor_window_id
            {
                let _ = focus_window(anchor_id).await;
            }

            let attach = AttachInvocation {
                host: canon_host.clone(),
                session: Some(sess_id.clone()),
                block: Some(blk_id.clone()),
                new_label: None,
                cwd: None,
                app_id: Some(blk_target_app_id.clone()),
            };
            let cmd = build_terminal_command(
                &terminal,
                term_cmd_template.as_deref(),
                &blk_target_app_id,
                &rex_attach_bin,
                &attach.to_args(),
            )?;
            spawn_detached(&cmd)?;

            // Poll until the newly spawned pane maps in Niri (up to 2s).
            let mut mapped_win = None;
            let map_deadline = tokio::time::Instant::now() + Duration::from_secs(2);
            while tokio::time::Instant::now() < map_deadline {
                tokio::time::sleep(Duration::from_millis(50)).await;
                let polled = list_windows(Duration::from_millis(300)).await;
                if let Some(w) = find_window_by_app_ids(&polled, &blk_candidates) {
                    mapped_win = Some(w.id);
                    windows = polled;
                    break;
                }
            }

            if anchor_window_id.is_none() {
                anchor_window_id = mapped_win;
            } else if idx >= 1
                && let Some(anchor_id) = anchor_window_id
            {
                let _ = focus_window(anchor_id).await;
                let _ = consume_window_into_column().await;
            }
        }
        return Ok(());
    }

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
        app_id: Some(target_app_id.clone()),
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

async fn resolve_session_block_ids(
    endpoint: &RexEndpoint,
    session_id: &str,
) -> Option<Vec<String>> {
    let fut = async {
        let mut client = connect_control(
            endpoint,
            ClientKind::Other,
            "rex-niri-view",
            Duration::from_millis(500),
        )
        .await
        .ok()?;
        let view = client.call(session::View::new(session_id)).await.ok()?;
        let _ = client.close().await;
        Some(collect_view_block_ids(&view))
    };
    tokio::time::timeout(Duration::from_millis(750), fut)
        .await
        .ok()
        .flatten()
}

/// Matches a focused Niri `app_id` against `FleetStatus`, returning `(host, session_id, Option<block_id>)`.
fn match_focused_app_id_in_fleet(
    fleet: &FleetStatus,
    focused_app_id: &str,
    local_host: &str,
) -> Option<(String, String, Option<String>)> {
    for host in &fleet.hosts {
        for sess in &host.sessions {
            for blk in &sess.blocks {
                let mut blk_candidates = vec![
                    block_app_id(&host.name, &sess.label, &blk.id),
                    block_app_id(&host.name, &sess.id, &blk.id),
                ];
                if host.local && !local_host.is_empty() {
                    blk_candidates.push(block_app_id(local_host, &sess.label, &blk.id));
                    blk_candidates.push(block_app_id(local_host, &sess.id, &blk.id));
                }
                if blk_candidates.iter().any(|c| c == focused_app_id) {
                    return Some((host.name.clone(), sess.id.clone(), Some(blk.id.clone())));
                }
            }

            let mut sess_candidates = vec![
                app_id(&host.name, &sess.label),
                app_id(&host.name, &sess.id),
            ];
            if host.local && !local_host.is_empty() {
                sess_candidates.push(app_id(local_host, &sess.label));
                sess_candidates.push(app_id(local_host, &sess.id));
            }
            if sess_candidates.iter().any(|c| c == focused_app_id) {
                let block_id = sess.blocks.first().map(|b| b.id.clone());
                return Some((host.name.clone(), sess.id.clone(), block_id));
            }
        }
    }
    None
}

async fn query_block_pwd(host: &str, session_id: &str, block_id: Option<&str>) -> Option<String> {
    let (ep, _) = resolve_attach_endpoint(None, Some(host)).ok()?;
    let fut = async {
        let mut client = connect_control(
            &ep,
            ClientKind::Other,
            "rex-niri-pwd",
            Duration::from_millis(500),
        )
        .await
        .ok()?;
        let bid = match block_id {
            Some(b) => b.to_owned(),
            None => {
                let view = client.call(session::View::new(session_id)).await.ok()?;
                collect_view_block_ids(&view).into_iter().next()?
            }
        };
        let pwd_resp = client
            .call(terminal::Pwd::new().on(session_id, &bid))
            .await
            .ok()?;
        let _ = client.close().await;
        pwd_resp.pwd.as_deref().and_then(parse_pwd_to_path)
    };
    tokio::time::timeout(Duration::from_millis(800), fut)
        .await
        .ok()
        .flatten()
}

async fn run_spawn_here(args: SpawnHereArgs) -> Result<()> {
    let focused = get_focused_window(Duration::from_millis(600)).await;
    let hostname = local_hostname();

    let (target_host, target_cwd) = if let Some(win) = focused
        && let Some(focused_app_id) = win.app_id.as_deref()
        && focused_app_id.starts_with("rex.")
    {
        let fleet = collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, false).await;
        let matched = match_focused_app_id_in_fleet(&fleet, focused_app_id, &hostname);
        let matched = match matched {
            Some(hit) => Some(hit),
            None => {
                let live_fleet =
                    collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, true).await;
                match_focused_app_id_in_fleet(&live_fleet, focused_app_id, &hostname)
            }
        };
        if let Some((host, sess_id, block_id)) = matched {
            let cwd = query_block_pwd(&host, &sess_id, block_id.as_deref()).await;
            (host, cwd)
        } else {
            ("local".to_owned(), None)
        }
    } else {
        ("local".to_owned(), None)
    };

    run_open(OpenArgs {
        terminal: args.terminal,
        block: None,
        new: Some(String::new()),
        cwd: target_cwd,
        all_panes: false,
        existing_only: false,
        host: target_host,
        session: None,
    })
    .await
}

/// Picks the highest-priority `(host, session)` needing attention (`blocked` before `error`).
fn pick_next_attention_target(fleet: &FleetStatus) -> Option<(String, String)> {
    let rank = |status: &str| match status {
        "blocked" => 2u8,
        "error" => 1u8,
        _ => 0u8,
    };

    let mut best: Option<(u8, String, String)> = None;
    for host in &fleet.hosts {
        for sess in &host.sessions {
            let r = rank(&sess.status);
            if r > 0 && best.as_ref().is_none_or(|(br, _, _)| r > *br) {
                let target = if sess.id.is_empty() {
                    sess.label.clone()
                } else {
                    sess.id.clone()
                };
                best = Some((r, host.name.clone(), target));
            }
        }
    }
    if let Some((_, h, s)) = best {
        return Some((h, s));
    }
    for alert in &fleet.blocked {
        let r = rank(&alert.status);
        if r > 0 && best.as_ref().is_none_or(|(br, _, _)| r > *br) {
            best = Some((r, alert.host.clone(), alert.session.clone()));
        }
    }
    best.map(|(_, h, s)| (h, s))
}

async fn run_next_attention(args: NextAttentionArgs) -> Result<()> {
    let fleet = collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, false).await;
    if let Some((host, session)) = pick_next_attention_target(&fleet) {
        return run_open(OpenArgs {
            terminal: args.terminal,
            block: None,
            new: None,
            cwd: None,
            all_panes: false,
            existing_only: false,
            host,
            session: Some(session),
        })
        .await;
    }

    let _ = tokio::time::timeout(
        Duration::from_secs(2),
        tokio::process::Command::new("notify-send")
            .args([
                "-a",
                "rex-niri",
                "-u",
                "low",
                "--",
                "Rex fleet",
                "All clear — no blocked agents",
            ])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status(),
    )
    .await;
    Ok(())
}

fn run_disown_all() -> Result<()> {
    let _ = signal_all_rex_attach(libc::SIGUSR2);
    Ok(())
}

async fn run_forward(args: ForwardArgs) -> Result<()> {
    use std::os::unix::process::CommandExt;

    ensure!(args.port > 0, "port must be 1..=65535");
    let hostname = local_hostname();
    let is_local = is_local_host_label(&args.host, &hostname);
    let canon_host = if is_local {
        "local".to_owned()
    } else {
        validate_host_label(&args.host)?;
        args.host.clone()
    };

    if is_local {
        let is_v6 = args
            .addr
            .as_deref()
            .map(str::trim)
            .and_then(|s| s.parse::<std::net::IpAddr>().ok())
            .is_some_and(|ip| ip.is_ipv6());
        let host_part = if is_v6 { "[::1]" } else { "127.0.0.1" };
        return spawn_detached(&LaunchCommand {
            program: "xdg-open".to_owned(),
            args: vec![format!("http://{host_part}:{}", args.port)],
        });
    }

    let ssh = lookup_ssh_endpoint_for_host(&canon_host).await?;
    let local_port = pick_free_local_port(args.port)?;
    let ssh_args = build_ssh_port_forward_args(&ssh, local_port, args.port, args.addr.as_deref());

    let mut ssh_cmd = std::process::Command::new("ssh");
    ssh_cmd
        .args(&ssh_args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    unsafe {
        ssh_cmd.pre_exec(|| {
            if libc::setsid() == -1 {
                return Err(std::io::Error::last_os_error());
            }
            Ok(())
        });
    }
    let mut ssh_child = ssh_cmd
        .spawn()
        .context("failed to spawn ssh port forward")?;

    let deadline = tokio::time::Instant::now() + Duration::from_secs(3);
    let mut ready = false;
    while tokio::time::Instant::now() < deadline {
        if let Ok(Some(status)) = ssh_child.try_wait() {
            bail!("ssh port forward exited early with {status}");
        }
        if let Ok(Ok(stream)) = tokio::time::timeout(
            Duration::from_millis(120),
            tokio::net::TcpStream::connect(("127.0.0.1", local_port)),
        )
        .await
        {
            drop(stream);
            ready = true;
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    if !ready {
        let _ = ssh_child.kill();
        let _ = ssh_child.wait();
        bail!(
            "ssh port forward 127.0.0.1:{local_port} -> {canon_host}:{} did not start listening",
            args.port
        );
    }

    spawn_detached(&LaunchCommand {
        program: "xdg-open".to_owned(),
        args: vec![format!("http://127.0.0.1:{local_port}")],
    })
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
    ForwardPort {
        host: String,
        port: u16,
        addr: String,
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
            for port_info in &sess.ports {
                let proc_tag = if port_info.process.is_empty() {
                    String::new()
                } else {
                    format!(" ({})", sanitize_ui_text(&port_info.process, 32))
                };
                rows.push(
                    format!(
                        "↗ {}: {} :{}{} ",
                        sanitize_ui_text(&host.name, 48),
                        sanitize_ui_text(&sess.label, 48),
                        port_info.port,
                        proc_tag
                    )
                    .trim_end()
                    .to_owned(),
                );
                targets.push(PickerTarget::ForwardPort {
                    host: host.name.clone(),
                    port: port_info.port,
                    addr: port_info.addr.clone(),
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
                all_panes: false,
                existing_only: false,
                host: host.clone(),
                session: Some(arg),
            })
            .await
        }
        PickerTarget::ForwardPort { host, port, addr } => {
            run_forward(ForwardArgs {
                addr: (!addr.is_empty()).then(|| addr.clone()),
                host: host.clone(),
                port: *port,
            })
            .await
        }
        PickerTarget::New { host } => {
            run_open(OpenArgs {
                terminal: args.terminal,
                block: None,
                new: Some(String::new()),
                cwd: None,
                all_panes: false,
                existing_only: false,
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
        Commands::SpawnHere(args) => run_spawn_here(args).await,
        Commands::NextAttention(args) => run_next_attention(args).await,
        Commands::DisownAll => run_disown_all(),
        Commands::Forward(args) => run_forward(args).await,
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

    #[test]
    fn cli_parses_new_subcommands_and_all_panes() {
        let all =
            Cli::try_parse_from(["rex-niri", "open", "--all-panes", "aspen1", "redox"]).unwrap();
        match all.command {
            Commands::Open(a) => assert!(a.all_panes),
            _ => panic!("expected Open"),
        }
        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "spawn-here", "--terminal", "foot"])
                .unwrap()
                .command,
            Commands::SpawnHere(_)
        ));
        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "next-attention"])
                .unwrap()
                .command,
            Commands::NextAttention(_)
        ));
        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "disown-all"])
                .unwrap()
                .command,
            Commands::DisownAll
        ));
        match Cli::try_parse_from(["rex-niri", "forward", "aspen1", "3000"])
            .unwrap()
            .command
        {
            Commands::Forward(f) => {
                assert_eq!(f.host, "aspen1");
                assert_eq!(f.port, 3000);
            }
            _ => panic!("expected Forward"),
        }
    }

    #[test]
    fn next_attention_prefers_blocked_over_error_deterministically() {
        use rex_niri::status::{BlockedAlert, HostStatus, SessionStatus};
        let fleet = FleetStatus {
            hosts: vec![
                HostStatus {
                    name: "local".to_owned(),
                    local: true,
                    reachable: true,
                    sessions: vec![SessionStatus {
                        id: "s-err".to_owned(),
                        label: "err-sess".to_owned(),
                        status: "error".to_owned(),
                        open_in_niri: false,
                        niri_window_id: None,
                        blocks: Vec::new(),
                        attention_message: None,
                        ports: Vec::new(),
                    }],
                },
                HostStatus {
                    name: "aspen1".to_owned(),
                    local: false,
                    reachable: true,
                    sessions: vec![SessionStatus {
                        id: "s-blk".to_owned(),
                        label: "blk-sess".to_owned(),
                        status: "blocked".to_owned(),
                        open_in_niri: false,
                        niri_window_id: None,
                        blocks: Vec::new(),
                        attention_message: None,
                        ports: Vec::new(),
                    }],
                },
            ],
            total_hosts: 2,
            reachable_hosts: 2,
            total_sessions: 2,
            open_windows: 0,
            attention_count: 2,
            blocked: Vec::<BlockedAlert>::new(),
        };
        assert_eq!(
            pick_next_attention_target(&fleet),
            Some(("aspen1".to_owned(), "s-blk".to_owned()))
        );
    }

    #[test]
    fn matches_focused_app_id_for_session_and_block() {
        use rex_niri::status::{BlockStatus, HostStatus, SessionStatus};
        let fleet = FleetStatus {
            hosts: vec![HostStatus {
                name: "local".to_owned(),
                local: true,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "session:1".to_owned(),
                    label: "redox".to_owned(),
                    status: "working".to_owned(),
                    open_in_niri: true,
                    niri_window_id: Some(1),
                    blocks: vec![BlockStatus {
                        id: "block:01a25207-17ca-7e2f-8a23-0c02a3f9f5ff".to_owned(),
                        title: String::new(),
                        status: "working".to_owned(),
                        open_in_niri: true,
                        niri_window_id: Some(2),
                    }],
                    attention_message: None,
                    ports: Vec::new(),
                }],
            }],
            total_hosts: 1,
            reachable_hosts: 1,
            total_sessions: 1,
            open_windows: 1,
            attention_count: 0,
            blocked: Vec::new(),
        };
        assert_eq!(
            match_focused_app_id_in_fleet(&fleet, "rex.local.redox.a3f9f5ff", "britton-desktop"),
            Some((
                "local".to_owned(),
                "session:1".to_owned(),
                Some("block:01a25207-17ca-7e2f-8a23-0c02a3f9f5ff".to_owned())
            ))
        );
        assert_eq!(
            match_focused_app_id_in_fleet(&fleet, "rex.britton-desktop.redox", "britton-desktop"),
            Some((
                "local".to_owned(),
                "session:1".to_owned(),
                Some("block:01a25207-17ca-7e2f-8a23-0c02a3f9f5ff".to_owned())
            ))
        );
    }
}
