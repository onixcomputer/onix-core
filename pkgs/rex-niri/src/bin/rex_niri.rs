//! Multi-subcommand Rex-to-Niri/Noctalia CLI and background supervisors (`rex-niri`).

use std::path::PathBuf;
use std::process::Stdio;
use std::time::Duration;

use anyhow::{Context, Result, bail, ensure};
use clap::{Args, Parser, Subcommand};
use rexrs::ClientKind;
use rexrs::api::{BlockMethod, Layout, session, terminal};
use serde::Serialize;

use rex_niri::beam::execute_beam;
use rex_niri::desk::{build_desk_state, load_desk_state, plan_desk_restore, save_desk_state};
use rex_niri::endpoint::{
    MAX_UPLOAD_BYTES, RexEndpoint, connect_control, fleet_dir, list_fleet_sockets, local_hostname,
    local_socket_path, resolve_attach_endpoint, upload_file_to_block,
};
use rex_niri::migrate::{
    GitSyncPlan, MigratedConversation, detect_migratable_conversations, quiesce_source_blocks,
    sync_session_git_repos, transfer_conversation,
};
use rex_niri::pids::signal_all_rex_attach;
use rex_niri::placement::compute_placement;
use rex_niri::port_mesh::{configured_port_mesh_port, format_mesh_url};
use rex_niri::snapshot::{
    build_rex_layout_and_resumes, capture_and_save_host_snapshot, capture_session_snapshot,
    resurrect_host, shell_quote_argv,
};
use rex_niri::status::{
    DEFAULT_STATUS_TIMEOUT_MS, FleetStatus, collect_fleet_status_with_options,
    collect_view_block_ids, format_human_status, quick_resolve_session,
};
use rex_niri::sync::{
    iroh_sync_enabled, iroh_sync_group, pull_state_via_iroh_with_timeout,
    push_all_local_state_via_iroh, push_desk_via_iroh_with_timeout, sync_status,
    validate_iroh_group,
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
use rex_niri::wm::{
    command_on_path, consume_window_into_column, find_wm_window_by_app_ids, focus_wm_window,
    get_focused_wm_window, list_wm_windows, open_desktop_target, pick_menu_blocking,
    send_notification, wm_window_rex_app_id,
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
    /// Focus an existing Niri/OmniWM tile for (host, session) or spawn a new terminal tile.
    Open(OpenArgs),
    /// Spawn a new Rex session on the focused tile's host and working directory.
    SpawnHere(SpawnHereArgs),
    /// Pour (clone/migrate) a live Rex session onto another host while preserving CWD and splits.
    Pour(PourArgs),
    /// Capture an immediate OSC 7577 workspace snapshot for a host (or all reachable hosts).
    Snapshot(SnapshotArgs),
    /// Compare saved OSC 7577 snapshot against live sessions on a host and recreate missing ones.
    Resurrect(ResurrectArgs),
    /// Upload a local file into a Rex terminal block over `rex.data.bytes.v1`.
    Upload(UploadArgs),
    /// Save, restore, or inspect open Rex desktop tiles and Port Mesh URLs.
    Desk(DeskArgs),
    /// Sync desk layout and secret-free host snapshots over Iroh (`swarm-news`).
    Sync(SyncArgs),
    /// Recommend the best Rex host for a capability or battery state.
    Place(PlaceArgs),
    /// Open a dev-server port preview using Port Mesh (falling back to SSH port forward).
    Preview(PreviewArgs),
    /// Jump directly to the highest-priority blocked/error Rex session across the fleet.
    NextAttention(NextAttentionArgs),
    /// Teleport/focus a Rex session from any pane onto the desktop Niri/OmniWM monitor.
    Beam(BeamArgs),
    /// Release Rex block resize ownership on all local `rex-attach` windows (`SIGUSR2`).
    DisownAll(DisownAllArgs),
    /// Forward a listening dev-server port from a Rex host to localhost and open it in the browser.
    Forward(ForwardArgs),
    /// Probe local and tunnelled Rex hosts and report status.
    Status(StatusArgs),
    /// Open a fuzzel dmenu picker over all hosts, sessions, and listening ports.
    Picker(PickerArgs),
    /// Supervise persistent SSH Unix-socket tunnels under $XDG_RUNTIME_DIR/rex-fleet.
    Tunnels,
    /// Run desktop integration daemon (Port Mesh, snapshots, fuzzel prompts, URL open, notifications).
    Daemon,
}

#[derive(Debug, Args)]
struct OpenArgs {
    /// Terminal emulator binary (`kitty`, `rio`, `ghostty`, `foot`, `alacritty`, `wezterm`, etc.).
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
struct PourArgs {
    /// Target Rex host label (omit when using `--auto`, `--need`, or `--picker`).
    target_host: Option<String>,
    /// Source Rex host label (defaults to focused `rex.*` window host).
    #[arg(long)]
    source_host: Option<String>,
    /// Source session ID or label (defaults to focused `rex.*` window session).
    #[arg(long)]
    session: Option<String>,
    /// Automatically pick the target host via intent placement (`rex-niri place`).
    #[arg(long)]
    auto: bool,
    /// Placement capability requirement (e.g. `p150`, `rocm`, `gpu`, `macos`, `mlx`, `fast-build`).
    #[arg(long, value_name = "CAP")]
    need: Option<String>,
    /// Choose the target host interactively via `fuzzel` over reachable remote hosts.
    #[arg(long)]
    picker: bool,
    /// Print the pour plan without creating a session on the target host.
    #[arg(long)]
    dry_run: bool,
    /// Output machine-readable JSON.
    #[arg(long)]
    json: bool,
    /// Also launch the safe chosen OSC 7577 resume command in each poured block.
    #[arg(long)]
    resume_programs: bool,
    /// Live-migrate agent conversations (`agy`, `claude`, `omp`) and their per-conversation state files to the target host (implies `--resume-programs`).
    #[arg(long)]
    migrate: bool,
    /// Transfer unpushed git commits (`git bundle`) and tracked dirty diffs for unique repo CWDs (fails closed if target is dirty).
    #[arg(long)]
    sync_git: bool,
    /// Close/destroy the source Rex session after the target session is created and resumed cleanly.
    #[arg(long)]
    close_source: bool,
    /// Terminal emulator binary override for opening the poured tile.
    #[arg(long)]
    terminal: Option<String>,
}

impl PourArgs {
    /// Returns true when OSC 7577 resume commands should be launched (`--resume-programs` or `--migrate`).
    fn effective_resume_programs(&self) -> bool {
        self.resume_programs || self.migrate
    }
}

#[derive(Debug, Args)]
struct SnapshotArgs {
    /// Host to snapshot (`local` or remote host label; omit to snapshot all reachable hosts).
    host: Option<String>,
    /// Output machine-readable JSON.
    #[arg(long)]
    json: bool,
}

#[derive(Debug, Args)]
struct ResurrectArgs {
    /// Host to resurrect from saved snapshot (defaults to `local`).
    #[arg(default_value = "local")]
    host: String,
    /// Print the resurrection plan without creating any sessions.
    #[arg(long)]
    dry_run: bool,
    /// Send chosen OSC 7577 resume commands safely to recreated blocks.
    #[arg(long)]
    resume_programs: bool,
    /// Output machine-readable JSON.
    #[arg(long)]
    json: bool,
}

#[derive(Debug, Args)]
struct UploadArgs {
    /// Local file path to upload (max 100 MiB).
    file: PathBuf,
    /// Target host label (defaults to focused `rex.*` window host).
    #[arg(long)]
    host: Option<String>,
    /// Target session ID or label (defaults to focused `rex.*` window session).
    #[arg(long)]
    session: Option<String>,
    /// Target block ID (defaults to focused window block or first block in session).
    #[arg(long)]
    block: Option<String>,
    /// Output machine-readable JSON.
    #[arg(long)]
    json: bool,
}

#[derive(Debug, Args)]
struct DeskArgs {
    /// Output machine-readable JSON.
    #[arg(long, global = true)]
    json: bool,
    /// Terminal emulator binary override when restoring tiles.
    #[arg(long, global = true)]
    terminal: Option<String>,
    #[command(subcommand)]
    action: DeskAction,
}

#[derive(Debug, Subcommand)]
enum DeskAction {
    /// Save open `rex.*` tiles and active Port Mesh URLs to `~/.local/state/rex-niri/desk.json`.
    Save,
    /// Focus/open saved tiles that currently exist on their hosts, restoring focus last.
    Restore {
        /// Skip best-effort Iroh pull and restore strictly from local `desk.json`.
        #[arg(long)]
        local_only: bool,
    },
    /// Show the currently saved desk layout.
    Status,
}

#[derive(Debug, Args)]
struct SyncArgs {
    /// Iroh newsgroup name (defaults to `REX_NIRI_IROH_GROUP` or `bots.liquid`).
    #[arg(long, global = true)]
    group: Option<String>,
    /// Output machine-readable JSON.
    #[arg(long, global = true)]
    json: bool,
    #[command(subcommand)]
    action: SyncAction,
}

#[derive(Debug, Subcommand)]
enum SyncAction {
    /// Push local desk layout and non-empty host snapshots to Iroh when changed.
    Push,
    /// Pull newer desk layout and host snapshots from Iroh.
    Pull {
        /// Only accept state published by this machine hostname.
        #[arg(long, value_name = "MACHINE")]
        from: Option<String>,
    },
    /// Show Iroh sync readiness, group name, and local desk/snapshot timestamps.
    Status,
}

#[derive(Debug, Args)]
struct PlaceArgs {
    /// Capability requirement (`p150`, `rocm`, `gpu`, `macos`, `mlx`, `fast-build`, `ram`, `local`, `auto`).
    #[arg(long, value_name = "CAP")]
    need: Option<String>,
    /// Output machine-readable JSON.
    #[arg(long)]
    json: bool,
}

#[derive(Debug, Args)]
struct PreviewArgs {
    /// Remote bind address fallback when Port Mesh is unavailable.
    #[arg(long)]
    addr: Option<String>,
    /// Rex host label (`local` or remote host).
    host: String,
    /// Listening TCP port number on that host.
    port: u16,
}

#[derive(Debug, Args)]
struct NextAttentionArgs {
    /// Terminal emulator binary override for spawning a new tile.
    #[arg(long)]
    terminal: Option<String>,
    /// Also spawn `onix-deck --spawn` beside the tile when pending cards exist.
    #[arg(long)]
    pair: bool,
}

#[derive(Debug, Args)]
struct BeamArgs {
    /// Rex session label or ID (defaults to `$REX_SESSION`).
    session: Option<String>,
    /// Origin Rex host label where the session runs (defaults to local hostname or `"local"`).
    #[arg(long)]
    host: Option<String>,
    /// Target desktop host running the Niri/OmniWM bridge (e.g. `aspen3`).
    #[arg(long)]
    target: Option<String>,
    /// Output machine-readable JSON.
    #[arg(long)]
    json: bool,
}

#[derive(Debug, Args)]
struct DisownAllArgs {
    /// Capture local snapshot, save desk layout, and best-effort push via Iroh before disowning.
    #[arg(long)]
    handoff: bool,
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
        let mut windows = list_wm_windows(Duration::from_millis(600)).await;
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

            if let Some(win) = find_wm_window_by_app_ids(&windows, &blk_candidates) {
                if anchor_window_id.is_none() {
                    anchor_window_id = Some(win.id);
                }
                if idx == 0 {
                    let _ = focus_wm_window(win.id).await;
                }
                continue;
            }

            if idx >= 1
                && let Some(anchor_id) = anchor_window_id
            {
                let _ = focus_wm_window(anchor_id).await;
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

            // Poll until the newly spawned pane maps in the WM (up to 2s).
            let mut mapped_win = None;
            let map_deadline = tokio::time::Instant::now() + Duration::from_secs(2);
            while tokio::time::Instant::now() < map_deadline {
                tokio::time::sleep(Duration::from_millis(50)).await;
                let polled = list_wm_windows(Duration::from_millis(300)).await;
                if let Some(w) = find_wm_window_by_app_ids(&polled, &blk_candidates) {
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
                let _ = focus_wm_window(anchor_id).await;
                let _ = consume_window_into_column().await;
            }
        }
        return Ok(());
    }

    if !window_candidates.is_empty() {
        let windows = list_wm_windows(Duration::from_millis(600)).await;
        if let Some(win) = find_wm_window_by_app_ids(&windows, &window_candidates) {
            focus_wm_window(win.id).await?;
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

async fn resolve_focused_rex_target() -> Option<(String, String, Option<String>)> {
    let win = get_focused_wm_window(Duration::from_millis(600)).await?;
    let focused_app_id = wm_window_rex_app_id(&win)?;
    let hostname = local_hostname();
    let fleet = collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, false).await;
    match match_focused_app_id_in_fleet(&fleet, &focused_app_id, &hostname) {
        Some(hit) => Some(hit),
        None => {
            let live_fleet =
                collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, true).await;
            match_focused_app_id_in_fleet(&live_fleet, &focused_app_id, &hostname)
        }
    }
}

async fn run_spawn_here(args: SpawnHereArgs) -> Result<()> {
    let (target_host, target_cwd) =
        if let Some((host, sess_id, block_id)) = resolve_focused_rex_target().await {
            let cwd = query_block_pwd(&host, &sess_id, block_id.as_deref()).await;
            (host, cwd)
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

async fn spawn_onix_deck_if_pending() {
    if !command_on_path("onix-deck") {
        return;
    }
    let Ok(Ok(out)) = tokio::time::timeout(
        Duration::from_secs(2),
        tokio::process::Command::new("onix-deck")
            .arg("--count")
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .output(),
    )
    .await
    else {
        return;
    };
    if !out.status.success() {
        return;
    }
    let count: usize = String::from_utf8_lossy(&out.stdout)
        .trim()
        .parse()
        .unwrap_or(0);
    if count > 0 {
        let _ = spawn_detached(&LaunchCommand {
            program: "onix-deck".to_owned(),
            args: vec!["--spawn".to_owned()],
        });
    }
}

async fn run_next_attention(args: NextAttentionArgs) -> Result<()> {
    let fleet = collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, false).await;
    if let Some((host, session)) = pick_next_attention_target(&fleet) {
        run_open(OpenArgs {
            terminal: args.terminal,
            block: None,
            new: None,
            cwd: None,
            all_panes: false,
            existing_only: false,
            host,
            session: Some(session),
        })
        .await?;
        if args.pair {
            spawn_onix_deck_if_pending().await;
        }
        return Ok(());
    }

    let _ = send_notification("Rex fleet", "All clear — no blocked agents", "low").await;
    Ok(())
}

async fn run_beam(args: BeamArgs) -> Result<()> {
    reject_leading_dash(args.session.as_deref(), "SESSION")?;
    reject_leading_dash(args.host.as_deref(), "--host")?;
    reject_leading_dash(args.target.as_deref(), "--target")?;

    let result = execute_beam(
        args.session.as_deref(),
        args.host.as_deref(),
        args.target.as_deref(),
    )
    .await?;

    if args.json {
        println!("{}", serde_json::to_string_pretty(&result)?);
    } else {
        println!(
            "beamed {}:{} -> {} ({})",
            result.host, result.session, result.target_host, result.client_id
        );
    }
    Ok(())
}

async fn run_disown_all(args: DisownAllArgs) -> Result<()> {
    if args.handoff {
        if let Ok((ep, _)) = resolve_attach_endpoint(None, Some("local"))
            && let Ok(Err(err)) = tokio::time::timeout(
                Duration::from_secs(3),
                capture_and_save_host_snapshot("local", &ep),
            )
            .await
        {
            eprintln!("rex-niri disown-all --handoff: snapshot warning: {err:#}");
        }

        let (windows, fleet) = tokio::join!(
            list_wm_windows(Duration::from_millis(600)),
            collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, false)
        );
        let state = build_desk_state(&windows, &fleet, &local_hostname());
        if let Err(err) = save_desk_state(&state) {
            eprintln!("rex-niri disown-all --handoff: desk save warning: {err:#}");
        }

        if iroh_sync_enabled() {
            let group = iroh_sync_group();
            if validate_iroh_group(&group).is_ok() {
                match tokio::time::timeout(
                    Duration::from_secs(4),
                    push_all_local_state_via_iroh(&group),
                )
                .await
                {
                    Ok(Ok(_)) => {}
                    Ok(Err(err)) => {
                        eprintln!("rex-niri disown-all --handoff: iroh push warning: {err:#}");
                    }
                    Err(_) => {
                        eprintln!("rex-niri disown-all --handoff: iroh push timed out (offline?)");
                    }
                }
            }
        }
    }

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
        return open_desktop_target(&format!("http://{host_part}:{}", args.port));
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

    open_desktop_target(&format!("http://127.0.0.1:{local_port}"))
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

    let Some(idx) = pick_menu_blocking("rex>", &rows)? else {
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

fn canonicalize_host(raw: &str) -> Result<String> {
    let hostname = local_hostname();
    if is_local_host_label(raw, &hostname) {
        Ok("local".to_owned())
    } else {
        validate_host_label(raw)?;
        Ok(raw.to_owned())
    }
}

#[derive(Debug, Serialize)]
struct PourBlockPlan {
    source_block_id: String,
    cwd: Option<String>,
    resume_command: Option<Vec<String>>,
}

#[derive(Debug, Serialize)]
struct PourPlan {
    source_host: String,
    source_session_id: String,
    source_label: String,
    target_host: String,
    target_label: String,
    pane_count: usize,
    blocks: Vec<PourBlockPlan>,
    resume_programs: bool,
    migrate: bool,
    sync_git: bool,
    close_source: bool,
    migrated_conversations: Vec<MigratedConversation>,
    git_sync_plans: Vec<GitSyncPlan>,
    source_closed: bool,
}

async fn run_pour(args: PourArgs) -> Result<()> {
    reject_leading_dash(args.target_host.as_deref(), "TARGET_HOST")?;
    reject_leading_dash(args.source_host.as_deref(), "--source-host")?;
    reject_leading_dash(args.session.as_deref(), "--session")?;

    let effective_resume_programs = args.effective_resume_programs();

    let (src_host, src_session_query) = match (args.source_host.as_deref(), args.session.as_deref())
    {
        (Some(h), Some(s)) => (canonicalize_host(h)?, s.to_owned()),
        (None, Some(s)) => {
            let focused_host = resolve_focused_rex_target()
                .await
                .map(|(h, _, _)| h)
                .unwrap_or_else(|| "local".to_owned());
            (focused_host, s.to_owned())
        }
        (Some(h), None) => {
            let ch = canonicalize_host(h)?;
            if let Some((fh, sid, _)) = resolve_focused_rex_target().await
                && fh == ch
            {
                (ch, sid)
            } else {
                let (ep, _) = resolve_attach_endpoint(None, Some(&ch))?;
                let first = resolve_default_session(&ep).await?.ok_or_else(|| {
                    anyhow::anyhow!("no sessions found on source host {ch:?}; specify --session")
                })?;
                (ch, first.session_id)
            }
        }
        (None, None) => {
            let (h, sid, _) = resolve_focused_rex_target().await.ok_or_else(|| {
                anyhow::anyhow!("no focused rex.* window; specify --source-host and --session")
            })?;
            (h, sid)
        }
    };

    let fleet = collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, false).await;
    let target_host = if let Some(ref th) = args.target_host {
        canonicalize_host(th)?
    } else if args.auto || args.need.is_some() {
        let decision = compute_placement(args.need.as_deref(), &fleet).await;
        decision.recommended_host
    } else if args.picker {
        let choices: Vec<String> = fleet
            .hosts
            .iter()
            .filter(|h| h.reachable && h.name != src_host)
            .map(|h| h.name.clone())
            .collect();
        ensure!(
            !choices.is_empty(),
            "no other reachable Rex hosts available to pour into"
        );
        let Some(idx) = pick_menu_blocking("pour ->", &choices)? else {
            return Ok(());
        };
        choices
            .get(idx)
            .cloned()
            .ok_or_else(|| anyhow::anyhow!("picker choice out of range"))?
    } else {
        bail!("specify TARGET_HOST, --auto, --need <CAP>, or --picker");
    };

    let (src_ep, _) = resolve_attach_endpoint(None, Some(&src_host))?;
    let mut src_client = connect_control(
        &src_ep,
        ClientKind::Other,
        "rex-niri-pour-src",
        Duration::from_secs(5),
    )
    .await?;
    let src_list = src_client.call(session::List::new()).await?;
    let src_sess = rex_niri::status::find_matching_session(&src_list.sessions, &src_session_query)
        .ok_or_else(|| {
            rex_niri::status::session_not_found_err(&src_session_query, &src_list.sessions)
        })?;
    let _ = src_client
        .call(session::Attach::new(&src_sess.session_id))
        .await;
    let snap = capture_session_snapshot(&mut src_client, &src_sess).await;

    let detected_conversations = if args.migrate {
        detect_migratable_conversations(&snap.blocks)?
    } else {
        Vec::new()
    };

    let (layout, ordered_resumes) =
        build_rex_layout_and_resumes(snap.layout.as_ref(), &snap.blocks);
    let pane_count = ordered_resumes.len();
    let target_label = if snap.label.trim().is_empty() || snap.label == snap.session_id {
        String::new()
    } else {
        snap.label.clone()
    };

    if args.dry_run {
        let _ = tokio::time::timeout(Duration::from_millis(150), src_client.close()).await;

        let mut migrated_conversations = Vec::with_capacity(detected_conversations.len());
        for conv in &detected_conversations {
            migrated_conversations.push(
                transfer_conversation(&src_host, &target_host, conv, false, true).await?,
            );
        }

        let git_sync_plans = if args.sync_git {
            sync_session_git_repos(&src_host, &target_host, &snap.blocks, true).await?
        } else {
            Vec::new()
        };

        let plan = PourPlan {
            source_host: src_host.clone(),
            source_session_id: snap.session_id.clone(),
            source_label: snap.label.clone(),
            target_host: target_host.clone(),
            target_label: if target_label.is_empty() {
                "(auto)".to_owned()
            } else {
                target_label.clone()
            },
            pane_count,
            blocks: snap
                .blocks
                .iter()
                .map(|b| PourBlockPlan {
                    source_block_id: b.block_id.clone(),
                    cwd: b.cwd.clone(),
                    resume_command: b.resume_command.clone(),
                })
                .collect(),
            resume_programs: effective_resume_programs,
            migrate: args.migrate,
            sync_git: args.sync_git,
            close_source: args.close_source,
            migrated_conversations,
            git_sync_plans,
            source_closed: false,
        };

        if args.json {
            println!("{}", serde_json::to_string_pretty(&plan)?);
        } else {
            println!(
                "dry-run pour: {}:{} ({}) -> {} ({} pane(s), resume={}, migrate={}, sync_git={}, close_source={})",
                plan.source_host,
                plan.source_session_id,
                plan.source_label,
                plan.target_host,
                plan.pane_count,
                plan.resume_programs,
                plan.migrate,
                plan.sync_git,
                plan.close_source
            );
            for (i, blk) in plan.blocks.iter().enumerate() {
                println!(
                    "  pane {}: cwd={} resume={:?}",
                    i + 1,
                    blk.cwd.as_deref().unwrap_or("(default)"),
                    blk.resume_command
                );
            }
            for conv in &plan.migrated_conversations {
                println!(
                    "  migrate {} {} [{}]: {:?}",
                    conv.agent.as_str(),
                    conv.conversation_id,
                    conv.status,
                    conv.relative_paths
                );
            }
            for gp in &plan.git_sync_plans {
                println!(
                    "  git-sync {} [{}]: branch={:?} unpushed={} dirty_bytes={} actions={:?}",
                    gp.repo_root,
                    gp.status,
                    gp.branch,
                    gp.unpushed_commits,
                    gp.tracked_dirty_bytes,
                    gp.actions
                );
            }
        }
        return Ok(());
    }

    // Live migration step 1: quiesce source agent blocks cleanly before copying conversation state.
    let quiesced_map = if args.migrate && !detected_conversations.is_empty() {
        quiesce_source_blocks(&mut src_client, &snap.session_id, &detected_conversations).await
    } else {
        std::collections::HashMap::new()
    };
    let _ = tokio::time::timeout(Duration::from_millis(150), src_client.close()).await;

    // Live migration step 2: per-conversation state transfer (deduplicated by (agent, uuid)).
    let mut migrated_conversations = Vec::with_capacity(detected_conversations.len());
    let mut transferred_keys = std::collections::HashSet::new();
    for conv in &detected_conversations {
        let quiesced = quiesced_map.get(&conv.block_id).copied().unwrap_or(false);
        let key = (conv.agent, conv.conversation_id.clone());
        if transferred_keys.insert(key) {
            migrated_conversations.push(
                transfer_conversation(&src_host, &target_host, conv, quiesced, false).await?,
            );
        } else {
            migrated_conversations.push(MigratedConversation {
                block_id: conv.block_id.clone(),
                agent: conv.agent,
                conversation_id: conv.conversation_id.clone(),
                relative_paths: Vec::new(),
                quiesced,
                status: "deduplicated".to_owned(),
                detail: Some("conversation already transferred for another block".to_owned()),
            });
        }
    }

    // Live migration step 3: optional `--sync-git` delta transfer (fail-closed on dirty target).
    let git_sync_plans = if args.sync_git {
        sync_session_git_repos(&src_host, &target_host, &snap.blocks, false).await?
    } else {
        Vec::new()
    };

    let (target_ep, _) = resolve_attach_endpoint(None, Some(&target_host))?;
    let mut target_client = connect_control(
        &target_ep,
        ClientKind::Cli,
        "rex-niri-pour-dst",
        Duration::from_secs(5),
    )
    .await?;

    let create_res = async {
        let mut req = session::Create::new()
            .initial_windows([session::CreateInitialWindow::new().layout(layout.clone())]);
        if !target_label.is_empty() {
            req = req.label(&target_label);
        }
        let created = match target_client.call(req).await {
            Ok(c) => c,
            Err(_) if !target_label.is_empty() => {
                let fallback_req = session::Create::new()
                    .initial_windows([session::CreateInitialWindow::new().layout(layout)]);
                target_client
                    .call(fallback_req)
                    .await
                    .context("session.create on target host failed")?
            }
            Err(e) => {
                return Err(anyhow::anyhow!(e)).context("session.create on target host failed");
            }
        };

        let new_blocks = created
            .initial_windows
            .first()
            .map(|w| w.block_ids.as_slice())
            .unwrap_or(&[]);
        let mut resumed_commands = Vec::new();
        if effective_resume_programs {
            for (idx, cmd_opt) in ordered_resumes.into_iter().enumerate() {
                if let Some(cmd) = cmd_opt
                    && let Some(new_bid) = new_blocks.get(idx)
                    && let Ok(quoted) = shell_quote_argv(&cmd)
                {
                    let _ = target_client
                        .call(
                            terminal::Write::new(format!("{quoted}\n"))
                                .on(&created.session_id, new_bid),
                        )
                        .await;
                    resumed_commands.push(cmd);
                }
            }
        }
        Ok::<_, anyhow::Error>((created.session_id, resumed_commands))
    }
    .await;
    let _ = tokio::time::timeout(Duration::from_millis(150), target_client.close()).await;
    let (new_session_id, resumed_commands) = create_res?;

    run_open(OpenArgs {
        terminal: args.terminal,
        block: None,
        new: None,
        cwd: None,
        all_panes: pane_count > 1,
        existing_only: true,
        host: target_host.clone(),
        session: Some(new_session_id.clone()),
    })
    .await?;

    // Live migration step 4: optional `--close-source` after target is created and resumed cleanly.
    let source_closed = if args.close_source
        && (src_host != target_host || snap.session_id != new_session_id)
    {
        let mut close_client = connect_control(
            &src_ep,
            ClientKind::Cli,
            "rex-niri-pour-close-src",
            Duration::from_secs(5),
        )
        .await
        .context("failed to reconnect to source host to close source session")?;
        let destroy_res = close_client
            .call(session::Destroy::new(&snap.session_id))
            .await
            .with_context(|| format!("failed to destroy source session {:?}", snap.session_id));
        let _ = tokio::time::timeout(Duration::from_millis(150), close_client.close()).await;
        destroy_res?;
        true
    } else {
        false
    };

    if args.json {
        println!(
            "{}",
            serde_json::to_string_pretty(&serde_json::json!({
                "status": "poured",
                "source_host": src_host,
                "source_session_id": snap.session_id,
                "target_host": target_host,
                "target_session_id": new_session_id,
                "pane_count": pane_count,
                "resume_programs": effective_resume_programs,
                "migrate": args.migrate,
                "sync_git": args.sync_git,
                "resumed_commands": resumed_commands,
                "migrated_conversations": migrated_conversations,
                "git_sync_plans": git_sync_plans,
                "source_closed": source_closed,
            }))?
        );
    } else {
        println!(
            "poured {}:{} -> {}:{}{}",
            src_host,
            snap.session_id,
            target_host,
            new_session_id,
            if source_closed { " (source closed)" } else { "" }
        );
    }
    Ok(())
}

async fn run_snapshot(args: SnapshotArgs) -> Result<()> {
    let mut targets: Vec<(String, RexEndpoint)> = Vec::new();
    if let Some(ref raw_host) = args.host {
        let host = canonicalize_host(raw_host)?;
        let (ep, _) = resolve_attach_endpoint(None, Some(&host))?;
        targets.push((host, ep));
    } else {
        let local_sock = local_socket_path();
        if local_sock.exists() {
            targets.push(("local".to_owned(), RexEndpoint::Unix(local_sock)));
        }
        for (host, path) in list_fleet_sockets(&fleet_dir()) {
            targets.push((host, RexEndpoint::Unix(path)));
        }
    }

    ensure!(!targets.is_empty(), "no Rex host sockets found to snapshot");

    let mut saved = Vec::new();
    for (host, ep) in targets {
        match capture_and_save_host_snapshot(&host, &ep).await {
            Ok((snap, path)) => {
                saved.push(serde_json::json!({
                    "host": host,
                    "sessions": snap.sessions.len(),
                    "path": path.display().to_string(),
                }));
            }
            Err(err) => {
                if args.host.is_some() {
                    return Err(err);
                }
                eprintln!("rex-niri snapshot [{host}]: {err:#}");
            }
        }
    }

    if args.json {
        println!("{}", serde_json::to_string_pretty(&saved)?);
    } else {
        for item in &saved {
            println!(
                "snapshot [{}]: {} session(s) -> {}",
                item["host"].as_str().unwrap_or(""),
                item["sessions"].as_u64().unwrap_or(0),
                item["path"].as_str().unwrap_or("")
            );
        }
    }
    Ok(())
}

async fn run_resurrect(args: ResurrectArgs) -> Result<()> {
    let host = canonicalize_host(&args.host)?;
    let report = resurrect_host(&host, args.dry_run, args.resume_programs).await?;
    if args.json {
        println!("{}", serde_json::to_string_pretty(&report)?);
    } else {
        println!(
            "resurrect [{}]: {} already live, {} {}",
            report.host,
            report.already_live,
            report.recreated.len(),
            if report.dry_run {
                "planned"
            } else {
                "recreated"
            }
        );
        for item in &report.recreated {
            println!(
                "  {} [{}] ({} pane(s), cwds={:?}) -> {}",
                item.label,
                item.status,
                item.pane_count,
                item.cwds,
                item.new_session_id.as_deref().unwrap_or("(dry-run)")
            );
        }
    }
    Ok(())
}

async fn run_upload(args: UploadArgs) -> Result<()> {
    reject_leading_dash(args.host.as_deref(), "--host")?;
    reject_leading_dash(args.session.as_deref(), "--session")?;
    reject_leading_dash(args.block.as_deref(), "--block")?;

    let (host, session_query, focused_block) = match (args.host.as_deref(), args.session.as_deref())
    {
        (Some(h), Some(s)) => (canonicalize_host(h)?, s.to_owned(), None),
        (None, Some(s)) => {
            let host = resolve_focused_rex_target()
                .await
                .map(|(h, _, _)| h)
                .unwrap_or_else(|| "local".to_owned());
            (host, s.to_owned(), None)
        }
        (Some(h), None) => {
            let ch = canonicalize_host(h)?;
            let (fh, sid, bid) = resolve_focused_rex_target()
                .await
                .ok_or_else(|| anyhow::anyhow!("no focused rex.* window; specify --session"))?;
            ensure!(
                fh == ch,
                "focused window is on {fh:?}, not {ch:?}; specify --session explicitly"
            );
            (ch, sid, bid)
        }
        (None, None) => resolve_focused_rex_target().await.ok_or_else(|| {
            anyhow::anyhow!("no focused rex.* window; specify --host and --session")
        })?,
    };

    let (endpoint, _) = resolve_attach_endpoint(None, Some(&host))?;
    let session_id = match quick_resolve_session(&endpoint, &session_query).await {
        Some(s) => s.session_id,
        None => session_query,
    };

    let block_id = match args.block.or(focused_block) {
        Some(b) => b,
        None => resolve_session_block_ids(&endpoint, &session_id)
            .await
            .and_then(|v| v.into_iter().next())
            .ok_or_else(|| anyhow::anyhow!("session {session_id:?} on {host:?} has no blocks"))?,
    };

    let sent = upload_file_to_block(
        &endpoint,
        &session_id,
        &block_id,
        &args.file,
        MAX_UPLOAD_BYTES,
    )
    .await?;

    if args.json {
        println!(
            "{}",
            serde_json::to_string_pretty(&serde_json::json!({
                "status": "uploaded",
                "file": args.file.display().to_string(),
                "bytes": sent,
                "host": host,
                "session_id": session_id,
                "block_id": block_id,
            }))?
        );
    } else {
        println!(
            "uploaded {} bytes from {} -> {}:{}:{}",
            sent,
            args.file.display(),
            host,
            session_id,
            block_id
        );
    }
    Ok(())
}

async fn run_desk(args: DeskArgs) -> Result<()> {
    match args.action {
        DeskAction::Save => {
            let (windows, fleet) = tokio::join!(
                list_wm_windows(Duration::from_millis(600)),
                collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, false)
            );
            let state = build_desk_state(&windows, &fleet, &local_hostname());
            let path = save_desk_state(&state)?;
            let iroh_pushed = if iroh_sync_enabled() {
                let group = iroh_sync_group();
                push_desk_via_iroh_with_timeout(&state, &group, Duration::from_secs(3))
                    .await
                    .unwrap_or(false)
            } else {
                false
            };
            if args.json {
                println!(
                    "{}",
                    serde_json::to_string_pretty(&serde_json::json!({
                        "status": "saved",
                        "path": path.display().to_string(),
                        "iroh_pushed": iroh_pushed,
                        "desk": state,
                    }))?
                );
            } else {
                println!(
                    "desk saved: {} window(s), {} port mesh URL(s) -> {}",
                    state.windows.len(),
                    state.port_mesh_urls.len(),
                    path.display()
                );
            }
        }
        DeskAction::Restore { local_only } => {
            let iroh_pulled = if !local_only && iroh_sync_enabled() {
                let group = iroh_sync_group();
                pull_state_via_iroh_with_timeout(&group, None, Duration::from_secs(3))
                    .await
                    .map(|r| r.desk_updated)
                    .unwrap_or(false)
            } else {
                false
            };
            let state = load_desk_state()?;
            let fleet = collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, false).await;
            let (targets, skipped) = plan_desk_restore(&state, &fleet);
            let mut restored = 0usize;
            for target in &targets {
                run_open(OpenArgs {
                    terminal: args.terminal.clone(),
                    block: target.block_id.clone(),
                    new: None,
                    cwd: None,
                    all_panes: false,
                    existing_only: true,
                    host: target.host.clone(),
                    session: Some(target.session_id.clone()),
                })
                .await?;
                restored += 1;
            }
            if args.json {
                println!(
                    "{}",
                    serde_json::to_string_pretty(&serde_json::json!({
                        "status": "restored",
                        "iroh_pulled": iroh_pulled,
                        "restored": restored,
                        "skipped": skipped,
                        "targets": targets,
                    }))?
                );
            } else {
                println!("desk restored: {restored} tile(s), skipped {skipped}");
            }
        }
        DeskAction::Status => match load_desk_state() {
            Ok(state) => {
                if args.json {
                    println!("{}", serde_json::to_string_pretty(&state)?);
                } else {
                    println!(
                        "desk: {} window(s), {} Port Mesh URL(s)",
                        state.windows.len(),
                        state.port_mesh_urls.len()
                    );
                    for w in &state.windows {
                        let focus_tag = if w.focused { " [focused]" } else { "" };
                        println!(
                            "  {}: {} ({}){focus_tag}",
                            w.host, w.session_label, w.app_id
                        );
                    }
                    for p in &state.port_mesh_urls {
                        println!("  mesh {}:{} -> {}", p.host, p.port, p.mesh_url);
                    }
                }
            }
            Err(_) => {
                if args.json {
                    println!(
                        "{}",
                        serde_json::json!({ "exists": false, "windows": [], "port_mesh_urls": [] })
                    );
                } else {
                    println!("desk: no saved desk state");
                }
            }
        },
    }
    Ok(())
}

async fn run_sync(args: SyncArgs) -> Result<()> {
    let group = args.group.unwrap_or_else(iroh_sync_group);
    validate_iroh_group(&group)?;
    match args.action {
        SyncAction::Push => {
            let report = push_all_local_state_via_iroh(&group).await?;
            if args.json {
                println!("{}", serde_json::to_string_pretty(&report)?);
            } else if !report.enabled {
                println!("iroh sync disabled (REX_NIRI_IROH_SYNC=0)");
            } else {
                println!(
                    "iroh push ({}): desk={}, snapshots_pushed={}, snapshots_unchanged={}",
                    report.group,
                    if report.desk_pushed {
                        "posted"
                    } else {
                        "unchanged"
                    },
                    report.snapshots_pushed.len(),
                    report.snapshots_unchanged
                );
            }
        }
        SyncAction::Pull { from } => {
            if let Some(ref m) = from {
                validate_host_label(m)?;
            }
            let report =
                pull_state_via_iroh_with_timeout(&group, from.as_deref(), Duration::from_secs(4))
                    .await?;
            if args.json {
                println!("{}", serde_json::to_string_pretty(&report)?);
            } else if !report.enabled {
                println!("iroh sync disabled (REX_NIRI_IROH_SYNC=0)");
            } else {
                println!(
                    "iroh pull ({}): read={} article(s), desk={}, snapshots_updated={:?}, skipped={}",
                    report.group,
                    report.articles_read,
                    if report.desk_updated {
                        "updated"
                    } else {
                        "unchanged"
                    },
                    report.snapshots_updated,
                    report.snapshots_skipped
                );
            }
        }
        SyncAction::Status => {
            let status = sync_status(&group);
            if args.json {
                println!("{}", serde_json::to_string_pretty(&status)?);
            } else {
                println!(
                    "iroh sync: enabled={}, group={} (valid={}), swarm-news={}",
                    status.enabled,
                    status.group,
                    status.group_valid,
                    if status.swarm_news_available {
                        "ok"
                    } else {
                        "missing"
                    }
                );
                match status.local_desk_saved_at_ms {
                    Some(ts) => println!(
                        "  desk: {} window(s), saved_at_ms={}",
                        status.local_desk_windows, ts
                    ),
                    None => println!("  desk: none"),
                }
                for snap in &status.synced_snapshots {
                    println!(
                        "  snapshot {}: {} session(s), captured_at_ms={}",
                        snap.host, snap.sessions, snap.captured_at_ms
                    );
                }
            }
        }
    }
    Ok(())
}

async fn run_place(args: PlaceArgs) -> Result<()> {
    let fleet = collect_fleet_status_with_options(DEFAULT_STATUS_TIMEOUT_MS, false).await;
    let decision = compute_placement(args.need.as_deref(), &fleet).await;
    if args.json {
        println!("{}", serde_json::to_string_pretty(&decision)?);
    } else {
        println!(
            "recommended: {} (need={}, on_battery={}) — {}",
            decision.recommended_host, decision.need, decision.on_battery, decision.reason
        );
        for cand in &decision.candidates {
            let state = if cand.reachable { "up" } else { "offline" };
            println!("  {} ({state}): {}", cand.host, cand.reason);
        }
    }
    Ok(())
}

async fn run_preview(args: PreviewArgs) -> Result<()> {
    ensure!(args.port > 0, "port must be 1..=65535");
    let canon_host = canonicalize_host(&args.host)?;
    if let Some(mesh_port) = configured_port_mesh_port()
        && let Ok(Ok(stream)) = tokio::time::timeout(
            Duration::from_millis(150),
            tokio::net::TcpStream::connect(("127.0.0.1", mesh_port)),
        )
        .await
    {
        drop(stream);
        let url = format_mesh_url(&canon_host, args.port, mesh_port);
        return open_desktop_target(&url);
    }
    run_forward(ForwardArgs {
        addr: args.addr,
        host: canon_host,
        port: args.port,
    })
    .await
}

#[tokio::main]
async fn main() {
    let cli = Cli::parse();
    let res = match cli.command {
        Commands::Open(args) => run_open(args).await,
        Commands::SpawnHere(args) => run_spawn_here(args).await,
        Commands::Pour(args) => run_pour(args).await,
        Commands::Snapshot(args) => run_snapshot(args).await,
        Commands::Resurrect(args) => run_resurrect(args).await,
        Commands::Upload(args) => run_upload(args).await,
        Commands::Desk(args) => run_desk(args).await,
        Commands::Sync(args) => run_sync(args).await,
        Commands::Place(args) => run_place(args).await,
        Commands::Preview(args) => run_preview(args).await,
        Commands::NextAttention(args) => run_next_attention(args).await,
        Commands::Beam(args) => run_beam(args).await,
        Commands::DisownAll(args) => run_disown_all(args).await,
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
            Commands::DisownAll(d) if !d.handoff
        ));
        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "disown-all", "--handoff"])
                .unwrap()
                .command,
            Commands::DisownAll(d) if d.handoff
        ));
        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "beam"])
                .unwrap()
                .command,
            Commands::Beam(b) if b.session.is_none() && b.host.is_none() && b.target.is_none() && !b.json
        ));
        assert!(matches!(
            Cli::try_parse_from([
                "rex-niri",
                "beam",
                "dev",
                "--host",
                "britton-desktop",
                "--target",
                "aspen3",
                "--json"
            ])
            .unwrap()
            .command,
            Commands::Beam(b)
                if b.session.as_deref() == Some("dev")
                    && b.host.as_deref() == Some("britton-desktop")
                    && b.target.as_deref() == Some("aspen3")
                    && b.json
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
    fn cli_parses_liquid_compute_subcommands() {
        match Cli::try_parse_from([
            "rex-niri",
            "pour",
            "aspen1",
            "--source-host",
            "local",
            "--session",
            "redox",
            "--dry-run",
            "--json",
        ])
        .unwrap()
        .command
        {
            Commands::Pour(p) => {
                assert_eq!(p.target_host.as_deref(), Some("aspen1"));
                assert_eq!(p.source_host.as_deref(), Some("local"));
                assert_eq!(p.session.as_deref(), Some("redox"));
                assert!(p.dry_run);
                assert!(p.json);
            }
            _ => panic!("expected Pour"),
        }

        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "pour", "--auto", "--need", "p150"])
                .unwrap()
                .command,
            Commands::Pour(p) if p.auto && p.need.as_deref() == Some("p150") && !p.migrate && !p.sync_git && !p.close_source && !p.effective_resume_programs()
        ));

        match Cli::try_parse_from([
            "rex-niri",
            "pour",
            "--migrate",
            "--sync-git",
            "--close-source",
            "--dry-run",
            "aspen3",
        ])
        .unwrap()
        .command
        {
            Commands::Pour(p) => {
                assert_eq!(p.target_host.as_deref(), Some("aspen3"));
                assert!(p.migrate);
                assert!(p.sync_git);
                assert!(p.close_source);
                assert!(p.dry_run);
                assert!(!p.resume_programs);
                assert!(
                    p.effective_resume_programs(),
                    "--migrate must imply --resume-programs"
                );
            }
            _ => panic!("expected Pour"),
        }

        let plan = PourPlan {
            source_host: "local".to_owned(),
            source_session_id: "session:1".to_owned(),
            source_label: "agent".to_owned(),
            target_host: "aspen3".to_owned(),
            target_label: "agent".to_owned(),
            pane_count: 1,
            blocks: Vec::new(),
            resume_programs: true,
            migrate: true,
            sync_git: true,
            close_source: true,
            migrated_conversations: Vec::new(),
            git_sync_plans: Vec::new(),
            source_closed: false,
        };
        let plan_json = serde_json::to_value(&plan).unwrap();
        assert!(plan_json.get("migrated_conversations").is_some());
        assert!(plan_json.get("git_sync_plans").is_some());
        assert_eq!(plan_json.get("source_closed"), Some(&serde_json::json!(false)));
        assert_eq!(plan_json.get("resume_programs"), Some(&serde_json::json!(true)));

        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "snapshot", "local", "--json"])
                .unwrap()
                .command,
            Commands::Snapshot(s) if s.host.as_deref() == Some("local") && s.json
        ));

        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "resurrect", "--dry-run", "--resume-programs"])
                .unwrap()
                .command,
            Commands::Resurrect(r) if r.host == "local" && r.dry_run && r.resume_programs
        ));

        assert!(matches!(
            Cli::try_parse_from([
                "rex-niri",
                "upload",
                "/tmp/a.txt",
                "--host",
                "aspen1",
                "--session",
                "s1",
                "--block",
                "b1"
            ])
            .unwrap()
            .command,
            Commands::Upload(u) if u.file == std::path::Path::new("/tmp/a.txt")
        ));

        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "desk", "status", "--json"])
                .unwrap()
                .command,
            Commands::Desk(d) if d.json && matches!(d.action, DeskAction::Status)
        ));

        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "desk", "restore", "--local-only"])
                .unwrap()
                .command,
            Commands::Desk(d) if matches!(d.action, DeskAction::Restore { local_only: true })
        ));

        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "sync", "push", "--group", "bots.liquid", "--json"])
                .unwrap()
                .command,
            Commands::Sync(s) if s.json && s.group.as_deref() == Some("bots.liquid") && matches!(s.action, SyncAction::Push)
        ));

        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "sync", "pull", "--from", "aspen3", "--json"])
                .unwrap()
                .command,
            Commands::Sync(s) if s.json && matches!(s.action, SyncAction::Pull { ref from } if from.as_deref() == Some("aspen3"))
        ));

        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "sync", "status", "--json"])
                .unwrap()
                .command,
            Commands::Sync(s) if s.json && matches!(s.action, SyncAction::Status)
        ));

        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "place", "--need", "rocm", "--json"])
                .unwrap()
                .command,
            Commands::Place(p) if p.need.as_deref() == Some("rocm") && p.json
        ));

        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "preview", "aspen1", "3000"])
                .unwrap()
                .command,
            Commands::Preview(p) if p.host == "aspen1" && p.port == 3000
        ));

        assert!(matches!(
            Cli::try_parse_from(["rex-niri", "next-attention", "--pair"])
                .unwrap()
                .command,
            Commands::NextAttention(n) if n.pair
        ));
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
