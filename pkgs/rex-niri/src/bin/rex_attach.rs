//! Terminal-emulator-agnostic POSIX TTY client for Rex (`rex-attach`).

use std::collections::HashMap;
use std::io::{self, Write as _};
use std::os::fd::RawFd;
use std::time::{Duration, Instant};

use anyhow::{Context, Result};
use clap::Parser;
use futures_util::StreamExt;
use rexrs::ClientKind;
use rexrs::api::{BlockMethod, Layout, client, data, session, terminal};
use serde_json::Value;
use tokio::signal::unix::{SignalKind, signal};
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::Message;

use rex_niri::daemon::{daemon_keymap, handle_perform_payload_for_host, unsupported_call_reply};
use rex_niri::endpoint::{
    RexEndpoint, connect_control, open_data_stream, resolve_attach_endpoint_async,
};
use rex_niri::pids::{PidFileGuard, validate_app_id};
use rex_niri::resize::{
    ResizeScheduler, build_resize_request, in_post_resize_sync_window, is_sane_size,
    trace_resize_enabled, trace_resize_event, wrap_post_resize_chunk, wrap_sync_frame,
};
use rex_niri::status::{collect_view_block_ids, find_matching_session, session_not_found_err};
use rex_niri::tty::{RawModeGuard, query_winsize};
use rex_niri::validate::{
    app_id, block_app_id, format_osc2_title, highest_program_state, normalize_program_state,
};
use rex_niri::wire::{ApcParser, DATA_PROTOCOL, SnapshotSkipper, StreamPart};

#[derive(Debug, Parser)]
#[command(
    name = "rex-attach",
    about = "Terminal-emulator-agnostic Rex TTY client"
)]
struct Cli {
    /// Explicit Rex server endpoint (`unix://`, `ws://`, `wss://`, or path).
    #[arg(long)]
    endpoint: Option<String>,
    /// Target host label (`local`, hostname, or `$XDG_RUNTIME_DIR/rex-fleet/<host>.sock`).
    #[arg(long)]
    host: Option<String>,
    /// Existing session label or ID to attach to.
    #[arg(long)]
    session: Option<String>,
    /// Specific block ID inside the session.
    #[arg(long)]
    block: Option<String>,
    /// Create a new session (optionally with the given label).
    #[arg(long, num_args = 0..=1, default_missing_value = "", value_name = "LABEL")]
    new: Option<String>,
    /// Working directory when creating a new session.
    #[arg(long)]
    cwd: Option<String>,
    /// Explicit Niri Wayland `app_id` used to register `$XDG_RUNTIME_DIR/rex-fleet/pids/<app_id>.pid`.
    #[arg(long)]
    app_id: Option<String>,
}

async fn fetch_vt_restore(
    client: &mut rexrs::AsyncRexClient<rex_niri::endpoint::WsTransport>,
    session_id: &str,
    block_id: &str,
) -> Result<String> {
    let resp = client
        .call(
            terminal::Format::new()
                .format("vt")
                .extra_cursor(true)
                .extra_modes(true)
                .extra_kitty_keyboard(true)
                .extra_keyboard(true)
                .extra_style(true)
                .extra_scrolling_region(true)
                .extra_hyperlink(true)
                .extra_pwd(true)
                .max_bytes(512 * 1024)
                .on(session_id, block_id),
        )
        .await
        .context("com.superlogical.terminal.format failed")?;

    let mut content = resp.content;
    if let Some(blob_id) = resp.id {
        let mut offset = content.len() as i64;
        loop {
            let chunk = client
                .call(
                    terminal::BlobRead::new()
                        .id(blob_id)
                        .offset(offset)
                        .on(session_id, block_id),
                )
                .await
                .context("com.superlogical.terminal.blob_read failed")?;
            offset += chunk.data.len() as i64;
            content.push_str(&chunk.data);
            if chunk.eof || chunk.data.is_empty() {
                break;
            }
        }
    }
    Ok(content)
}

fn write_stdout_bytes(bytes: &[u8]) -> io::Result<()> {
    let mut out = io::stdout().lock();
    out.write_all(bytes)?;
    out.flush()
}

fn contains_osc_title(vt: &[u8]) -> bool {
    vt.windows(4).any(|w| w == b"\x1b]0;" || w == b"\x1b]2;")
}

fn emit_osc2(host: &str, session_label: &str, statuses: &HashMap<String, String>, title: &str) {
    let state = highest_program_state(statuses.values().map(String::as_str));
    let seq = format_osc2_title(host, session_label, state, title);
    let _ = write_stdout_bytes(seq.as_bytes());
}

struct StdinReaderHandle {
    shutdown_write_fd: RawFd,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl Drop for StdinReaderHandle {
    fn drop(&mut self) {
        let byte = [1u8];
        unsafe {
            libc::write(self.shutdown_write_fd, byte.as_ptr().cast(), 1);
            libc::close(self.shutdown_write_fd);
        }
        if let Some(handle) = self.thread.take() {
            let _ = handle.join();
        }
    }
}

fn spawn_stdin_reader() -> Result<(mpsc::Receiver<String>, StdinReaderHandle)> {
    let mut pipe_fds = [0 as RawFd; 2];
    if unsafe { libc::pipe(pipe_fds.as_mut_ptr()) } != 0 {
        return Err(io::Error::last_os_error().into());
    }
    let read_fd = pipe_fds[0];
    let write_fd = pipe_fds[1];
    let (tx, rx) = mpsc::channel::<String>(256);

    let thread = std::thread::Builder::new()
        .name("rex-attach-stdin".to_owned())
        .spawn(move || {
            let mut buf = [0u8; 4096];
            let mut utf8_pending = Vec::<u8>::new();
            let mut poll_fds = [
                libc::pollfd {
                    fd: libc::STDIN_FILENO,
                    events: libc::POLLIN,
                    revents: 0,
                },
                libc::pollfd {
                    fd: read_fd,
                    events: libc::POLLIN,
                    revents: 0,
                },
            ];

            loop {
                let rc = unsafe { libc::poll(poll_fds.as_mut_ptr(), 2, -1) };
                if rc < 0 {
                    let err = io::Error::last_os_error();
                    if err.kind() == io::ErrorKind::Interrupted {
                        continue;
                    }
                    break;
                }
                if (poll_fds[1].revents & (libc::POLLIN | libc::POLLHUP | libc::POLLERR)) != 0 {
                    break;
                }
                if (poll_fds[0].revents & libc::POLLIN) != 0 {
                    let n = unsafe {
                        libc::read(libc::STDIN_FILENO, buf.as_mut_ptr().cast(), buf.len())
                    };
                    if n < 0 {
                        if io::Error::last_os_error().kind() == io::ErrorKind::Interrupted {
                            continue;
                        }
                        break;
                    }
                    if n == 0 {
                        break;
                    }
                    utf8_pending.extend_from_slice(&buf[..n as usize]);
                    let text = drain_valid_utf8(&mut utf8_pending);
                    if !text.is_empty() && tx.blocking_send(text).is_err() {
                        break;
                    }
                } else if (poll_fds[0].revents & (libc::POLLHUP | libc::POLLERR | libc::POLLNVAL))
                    != 0
                {
                    break;
                }
            }
            unsafe {
                libc::close(read_fd);
            }
        })?;

    Ok((
        rx,
        StdinReaderHandle {
            shutdown_write_fd: write_fd,
            thread: Some(thread),
        },
    ))
}

/// Extracts complete UTF-8 prefix from `buf`, leaving any trailing incomplete multibyte sequence.
fn drain_valid_utf8(buf: &mut Vec<u8>) -> String {
    match std::str::from_utf8(buf) {
        Ok(s) => {
            let out = s.to_owned();
            buf.clear();
            out
        }
        Err(err) => {
            let valid_up_to = err.valid_up_to();
            if err.error_len().is_none() {
                // Incomplete trailing UTF-8 codepoint: emit valid prefix, keep tail.
                let prefix = std::str::from_utf8(&buf[..valid_up_to])
                    .unwrap_or("")
                    .to_owned();
                buf.drain(..valid_up_to);
                prefix
            } else {
                // Invalid UTF-8 byte sequence: lossy-convert everything and clear.
                let out = String::from_utf8_lossy(buf).into_owned();
                buf.clear();
                out
            }
        }
    }
}

#[allow(clippy::too_many_arguments)]
async fn process_stream_chunk(
    chunk: &[u8],
    emit_output: bool,
    sync_output: bool,
    skipper: &mut SnapshotSkipper,
    apc_parser: &mut ApcParser,
    client: &mut rexrs::AsyncRexClient<rex_niri::endpoint::WsTransport>,
    session_id: &str,
    block_id: &str,
    host_label: &str,
    session_label: &str,
    statuses: &HashMap<String, String>,
    current_title: &str,
) -> Result<bool> {
    let mut buf = chunk.to_vec();
    let mut deferred_meta: Vec<Value> = Vec::new();
    loop {
        let post = if !skipper.is_finished() {
            match skipper.push(&buf)? {
                Some(tail) => tail,
                None => return Ok(false),
            }
        } else {
            buf
        };
        if post.is_empty() {
            for meta in deferred_meta.drain(..) {
                if handle_apc_metadata(&meta, skipper, client, session_id, block_id).await? {
                    return Ok(true);
                }
            }
            return Ok(false);
        }

        let parts = apc_parser.feed(&post)?;
        let mut next_buf: Option<Vec<u8>> = None;
        for (idx, part) in parts.iter().enumerate() {
            match part {
                StreamPart::Output(vt) => {
                    if emit_output {
                        if sync_output {
                            write_stdout_bytes(&wrap_post_resize_chunk(vt))?;
                        } else {
                            write_stdout_bytes(vt)?;
                        }
                        if contains_osc_title(vt) {
                            emit_osc2(host_label, session_label, statuses, current_title);
                        }
                    }
                }
                StreamPart::Metadata(meta) => {
                    let was_finished = skipper.is_finished();
                    if handle_apc_metadata(meta, skipper, client, session_id, block_id).await? {
                        return Ok(true);
                    }
                    if was_finished && !skipper.is_finished() {
                        let mut tail = Vec::new();
                        for rem in &parts[idx + 1..] {
                            match rem {
                                StreamPart::Output(b) => tail.extend_from_slice(b),
                                StreamPart::Metadata(m) => deferred_meta.push(m.clone()),
                            }
                        }
                        next_buf = Some(tail);
                        break;
                    }
                }
            }
        }
        match next_buf {
            Some(tail) if !tail.is_empty() => buf = tail,
            _ => {
                for meta in deferred_meta.drain(..) {
                    if handle_apc_metadata(&meta, skipper, client, session_id, block_id).await? {
                        return Ok(true);
                    }
                }
                return Ok(false);
            }
        }
    }
}

async fn run_attach(cli: Cli) -> Result<()> {
    let mut sigwinch = signal(SignalKind::window_change())?;
    let mut sighup = signal(SignalKind::hangup())?;
    let mut sigterm = signal(SignalKind::terminate())?;
    let mut sigint = signal(SignalKind::interrupt())?;
    let mut sigusr1 = signal(SignalKind::user_defined1())?;
    let mut sigusr2 = signal(SignalKind::user_defined2())?;

    let (endpoint, host_label) =
        resolve_attach_endpoint_async(cli.endpoint.as_deref(), cli.host.as_deref()).await?;

    let mut client = connect_control(
        &endpoint,
        ClientKind::Cli,
        "rex-attach",
        Duration::from_secs(8),
    )
    .await?;

    // Declare desktop actions (client.url.open) because rex-attach owns the attached block and
    // `rex open` / `BROWSER=rex-open` routes directly to the block owner.
    let _ = client.call(daemon_keymap()).await;

    let (session_id, initial_label, created_block_id) = if let Some(new_label) = cli.new {
        let mut layout = Layout::shell();
        if let Some(cwd) = cli.cwd.as_deref().filter(|s| !s.trim().is_empty()) {
            layout = layout.cwd(cwd);
        }
        let mut req = session::Create::new()
            .initial_windows([session::CreateInitialWindow::new().layout(layout)]);
        let trimmed = new_label.trim();
        if !trimmed.is_empty() {
            req = req.label(trimmed);
        }
        let created = client.call(req).await.context("session.create failed")?;
        let block_id = created
            .initial_windows
            .first()
            .and_then(|w| w.block_ids.first())
            .cloned();
        let label = if !trimmed.is_empty() {
            trimmed.to_owned()
        } else {
            created.session_id.clone()
        };
        (created.session_id, label, block_id)
    } else {
        let list = client
            .call(session::List::new())
            .await
            .context("session.list failed")?;
        let chosen = if let Some(query) = cli.session.as_deref() {
            find_matching_session(&list.sessions, query)
                .ok_or_else(|| session_not_found_err(query, &list.sessions))?
        } else {
            list.sessions
                .into_iter()
                .next()
                .ok_or_else(|| anyhow::anyhow!("no Rex sessions exist; pass --new to create one"))?
        };
        let label = if chosen.label.trim().is_empty() {
            chosen.session_id.clone()
        } else {
            chosen.label
        };
        (chosen.session_id, label, None)
    };

    let attached = client
        .call(session::Attach::new(&session_id))
        .await
        .context("session.attach failed")?;

    let mut session_label = attached
        .view
        .label
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .unwrap_or(initial_label);

    let live_blocks = collect_view_block_ids(&attached.view);
    let requested_block_live = cli
        .block
        .as_deref()
        .is_some_and(|b| live_blocks.iter().any(|live| live == b));
    let (block_id, explicit_block, used_stale_fallback) = if requested_block_live {
        (cli.block.unwrap(), true, false)
    } else if let Some(created) = created_block_id {
        (created, false, false)
    } else if let Some(first_live) = live_blocks.into_iter().next() {
        (first_live, false, cli.block.is_some())
    } else if let Some(explicit) = cli.block {
        (explicit, true, false)
    } else {
        anyhow::bail!("session {session_id} has no terminal block");
    };

    let effective_app_id = match cli
        .app_id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        Some(explicit) if !used_stale_fallback => {
            validate_app_id(explicit)?;
            explicit.to_owned()
        }
        _ if explicit_block => block_app_id(&host_label, &session_label, &block_id),
        _ => app_id(&host_label, &session_label),
    };
    let _pid_guard = PidFileGuard::create(&effective_app_id).ok();

    let trace_resize = trace_resize_enabled();
    let mut resize_sched = ResizeScheduler::from_env();
    let own_client_id = client.welcome().client.as_ref().map(|c| c.id.clone());
    let mut last_resize_sent_at: Option<Instant> = None;

    // Claim ownership so resize takes effect immediately.
    let mut owns_block = client
        .call(session::OwnBlock::new(&session_id).block_ids([Some(block_id.clone())]))
        .await
        .is_ok();

    let mut current_title = client
        .call(terminal::Title::new().on(&session_id, &block_id))
        .await
        .map(|t| t.title)
        .unwrap_or_default();

    let mut statuses: HashMap<String, String> = HashMap::new();
    if let Ok(ps) = client
        .call(terminal::ProgramStatus::new().on(&session_id, &block_id))
        .await
    {
        for rec in ps.records {
            let id = rec.id.unwrap_or_default();
            statuses.insert(id, normalize_program_state(&rec.state).to_owned());
        }
    }

    // Open `rex.data.terminal.v1` WebSocket first and consume the initial `GHOSTSNP` TLV
    // snapshot envelope BEFORE sending initial `terminal.resize` and fetching VT restore,
    // so no resize-triggered redraw is ever swallowed by `SnapshotSkipper`.
    let data_ticket = client
        .call(data::Connect::new(&session_id, &block_id, "terminal").subprotocol(DATA_PROTOCOL))
        .await
        .context("data.connect failed")?;
    let (mut data_socket, welcome) = open_data_stream(&endpoint, &data_ticket.ticket).await?;

    let mut skipper = SnapshotSkipper::new();
    let mut apc_parser = ApcParser::new(welcome.nonce);
    let mut initial_tail = Vec::new();
    let mut early_detach = false;

    while !skipper.is_finished() {
        tokio::select! {
            frame = data_socket.next() => {
                match frame {
                    Some(Ok(Message::Binary(bytes))) => {
                        if let Some(tail) = skipper.push(&bytes)? {
                            initial_tail = tail;
                            break;
                        }
                    }
                    Some(Ok(Message::Close(_))) | None => {
                        early_detach = true;
                        break;
                    }
                    Some(Ok(_)) => {}
                    Some(Err(err)) => return Err(err.into()),
                }
            }
            _ = sighup.recv() => {
                early_detach = true;
                break;
            }
            _ = sigterm.recv() => {
                early_detach = true;
                break;
            }
            _ = sigint.recv() => {
                early_detach = true;
                break;
            }
        }
    }

    if early_detach {
        let _ = tokio::time::timeout(Duration::from_secs(1), async {
            let _ = client.call(session::Detach::new(&session_id)).await;
            let _ = client.close().await;
        })
        .await;
        return Ok(());
    }

    // Process any metadata APCs in `initial_tail` without emitting its raw VT bytes, because
    // `fetch_vt_restore` below captures the full current screen state (including `initial_tail`).
    if !initial_tail.is_empty()
        && process_stream_chunk(
            &initial_tail,
            false,
            false,
            &mut skipper,
            &mut apc_parser,
            &mut client,
            &session_id,
            &block_id,
            &host_label,
            &session_label,
            &statuses,
            &current_title,
        )
        .await?
    {
        let _ = tokio::time::timeout(Duration::from_secs(1), client.close()).await;
        return Ok(());
    }

    // Enter raw mode before writing VT restore sequences so error/signal paths always reset modes.
    let _raw_guard = RawModeGuard::enter()?;

    // Send initial terminal size (with rounded cell pixel geometry) BEFORE fetching VT restore so
    // the server reflows to our exact cols x rows and `vt_restore` renders cleanly on the first frame.
    if let Some(ws) = query_winsize()
        && is_sane_size(ws)
    {
        let started = Instant::now();
        let _ = client
            .call(build_resize_request(ws).on(&session_id, &block_id))
            .await;
        let finished = Instant::now();
        resize_sched.record_initial_sent(ws);
        last_resize_sent_at = Some(finished);
        if trace_resize {
            trace_resize_event(
                "initial_attach",
                ws,
                0,
                finished.saturating_duration_since(started),
            );
        }
    }

    let vt_restore = fetch_vt_restore(&mut client, &session_id, &block_id).await?;
    if !vt_restore.is_empty() {
        write_stdout_bytes(&wrap_sync_frame(vt_restore.as_bytes()))?;
    }
    emit_osc2(&host_label, &session_label, &statuses, &current_title);

    let (mut stdin_rx, _stdin_handle) = spawn_stdin_reader()?;
    let (reply_tx, mut reply_rx) = mpsc::unbounded_channel::<client::Reply>();
    let mut should_detach = false;

    let resize_sleep = tokio::time::sleep(Duration::from_secs(86_400));
    tokio::pin!(resize_sleep);
    let mut armed_deadline: Option<Instant> = None;

    loop {
        while let Some(ev) = client.drain_events().next() {
            if handle_control_event(
                ev,
                &endpoint,
                &session_id,
                &block_id,
                own_client_id.as_deref(),
                &host_label,
                &mut session_label,
                &mut current_title,
                &mut statuses,
                &mut owns_block,
                &mut resize_sched,
                &reply_tx,
            ) {
                should_detach = true;
                break;
            }
        }
        if should_detach {
            break;
        }

        let pending_deadline = resize_sched.next_deadline();
        if pending_deadline != armed_deadline {
            if let Some(deadline) = pending_deadline {
                resize_sleep
                    .as_mut()
                    .reset(tokio::time::Instant::from_std(deadline));
            }
            armed_deadline = pending_deadline;
        }

        tokio::select! {
            frame = data_socket.next() => {
                match frame {
                    Some(Ok(Message::Binary(bytes))) => {
                        let sync_output =
                            in_post_resize_sync_window(last_resize_sent_at, Instant::now());
                        if process_stream_chunk(
                            &bytes,
                            true,
                            sync_output,
                            &mut skipper,
                            &mut apc_parser,
                            &mut client,
                            &session_id,
                            &block_id,
                            &host_label,
                            &session_label,
                            &statuses,
                            &current_title,
                        ).await? {
                            should_detach = true;
                            break;
                        }
                    }
                    Some(Ok(Message::Close(_))) | None => break,
                    Some(Ok(_)) => {}
                    Some(Err(err)) => return Err(err.into()),
                }
            }
            ev_res = client.next_event() => {
                match ev_res {
                    Ok(ev) => {
                        if handle_control_event(
                            ev,
                            &endpoint,
                            &session_id,
                            &block_id,
                            own_client_id.as_deref(),
                            &host_label,
                            &mut session_label,
                            &mut current_title,
                            &mut statuses,
                            &mut owns_block,
                            &mut resize_sched,
                            &reply_tx,
                        ) {
                            break;
                        }
                    }
                    Err(rexrs::Error::Closed { .. }) => break,
                    Err(err) => return Err(err.into()),
                }
            }
            Some(reply) = reply_rx.recv() => {
                let _ = client.call(reply).await;
            }
            Some(mut input) = stdin_rx.recv() => {
                while input.len() < 4096 {
                    match stdin_rx.try_recv() {
                        Ok(more) => input.push_str(&more),
                        Err(_) => break,
                    }
                }
                client
                    .call(terminal::Write::new(input).on(&session_id, &block_id))
                    .await
                    .context("terminal.write failed")?;
            }
            _ = &mut resize_sleep, if pending_deadline.is_some() => {
                let deadline = pending_deadline.expect("pending_deadline guarded by select");
                armed_deadline = None;
                let now = Instant::now().max(deadline);
                if let Some(ready) = resize_sched.take_ready_with_stats(now) {
                    if !owns_block
                        && client
                            .call(session::OwnBlock::new(&session_id).block_ids([Some(block_id.clone())]))
                            .await
                            .is_ok()
                    {
                        owns_block = true;
                    }
                    let started = Instant::now();
                    let _ = client
                        .call(build_resize_request(ready.size).on(&session_id, &block_id))
                        .await;
                    let finished = Instant::now();
                    last_resize_sent_at = Some(finished);
                    if trace_resize {
                        let reason = if ready.forced { "focus_or_sync" } else { "sigwinch" };
                        trace_resize_event(
                            reason,
                            ready.size,
                            ready.coalesced,
                            finished.saturating_duration_since(started),
                        );
                    }
                }
            }
            _ = sigwinch.recv() => {
                if let Some(ws) = query_winsize() {
                    resize_sched.note_sigwinch(ws, Instant::now());
                }
            }
            _ = sigusr1.recv() => {
                if client
                    .call(session::OwnBlock::new(&session_id).block_ids([Some(block_id.clone())]))
                    .await
                    .is_ok()
                {
                    owns_block = true;
                }
                if let Some(ws) = query_winsize() {
                    let now = Instant::now();
                    resize_sched.note_focus_regained(ws, now);
                    if let Some(ready) = resize_sched.take_ready_with_stats(now) {
                        let started = Instant::now();
                        let _ = client
                            .call(build_resize_request(ready.size).on(&session_id, &block_id))
                            .await;
                        let finished = Instant::now();
                        last_resize_sent_at = Some(finished);
                        if trace_resize {
                            trace_resize_event(
                                "focus_regained",
                                ready.size,
                                ready.coalesced,
                                finished.saturating_duration_since(started),
                            );
                        }
                    }
                }
            }
            _ = sigusr2.recv() => {
                let _ = client
                    .call(session::DisownBlock::new(&session_id).block_ids([Some(block_id.clone())]))
                    .await;
                owns_block = false;
                resize_sched.note_disowned();
            }
            _ = sighup.recv() => {
                should_detach = true;
                break;
            }
            _ = sigterm.recv() => {
                should_detach = true;
                break;
            }
            _ = sigint.recv() => {
                should_detach = true;
                break;
            }
        }
    }

    let _ = tokio::time::timeout(Duration::from_secs(1), async {
        if should_detach {
            let _ = client.call(session::Detach::new(&session_id)).await;
        }
        let _ = client.close().await;
    })
    .await;
    Ok(())
}

async fn handle_apc_metadata(
    meta: &Value,
    skipper: &mut SnapshotSkipper,
    client: &mut rexrs::AsyncRexClient<rex_niri::endpoint::WsTransport>,
    session_id: &str,
    block_id: &str,
) -> Result<bool> {
    match meta.get("type").and_then(Value::as_str) {
        Some("child_exited" | "block_closed" | "exit") => Ok(true),
        Some("snapshot") => {
            skipper.reset();
            Ok(false)
        }
        Some("resync") => {
            let vt = fetch_vt_restore(client, session_id, block_id).await?;
            let mut redraw = Vec::from(&b"\x1b[2J\x1b[H"[..]);
            redraw.extend_from_slice(vt.as_bytes());
            write_stdout_bytes(&wrap_sync_frame(&redraw))?;
            Ok(false)
        }
        _ => Ok(false),
    }
}

#[allow(clippy::too_many_arguments)]
fn handle_control_event(
    event: rexrs::Event,
    endpoint: &RexEndpoint,
    target_session_id: &str,
    target_block_id: &str,
    own_client_id: Option<&str>,
    host_label: &str,
    session_label: &mut String,
    current_title: &mut String,
    statuses: &mut HashMap<String, String>,
    owns_block: &mut bool,
    resize_sched: &mut ResizeScheduler,
    reply_tx: &mpsc::UnboundedSender<client::Reply>,
) -> bool {
    // Client-scoped requests (`client_perform_requested` / `client_call_requested`) arrive
    // without a session_id or with an arbitrary session_id; handle them before session filtering.
    match event.name.as_str() {
        "client_perform_requested" => {
            let host = host_label.to_owned();
            let ep = endpoint.clone();
            let payload = event.payload;
            let tx = reply_tx.clone();
            tokio::spawn(async move {
                if let Some(reply) =
                    handle_perform_payload_for_host(&host, &payload, None, Some(&ep)).await
                {
                    let _ = tx.send(reply);
                }
            });
            return false;
        }
        "client_call_requested" => {
            if let Some(reply) = unsupported_call_reply(&event.payload) {
                let _ = reply_tx.send(reply);
            }
            return false;
        }
        _ => {}
    }

    if event.session_id.as_deref() != Some(target_session_id)
        && event.payload.get("session_id").and_then(Value::as_str) != Some(target_session_id)
    {
        return false;
    }

    match event.name.as_str() {
        "session_destroyed" => return true,
        "session_label_changed" => {
            if let Some(lbl) = event.payload.get("label").and_then(Value::as_str)
                && !lbl.trim().is_empty()
            {
                *session_label = lbl.to_owned();
                emit_osc2(host_label, session_label, statuses, current_title);
            }
        }
        "block_closed" => {
            if event.payload.get("block_id").and_then(Value::as_str) == Some(target_block_id) {
                return true;
            }
        }
        "block_owner_changed" => {
            if event.payload.get("block_id").and_then(Value::as_str) == Some(target_block_id) {
                let new_owner = event.payload.get("owner").and_then(Value::as_str);
                let is_ours = own_client_id.is_some_and(|me| new_owner == Some(me));
                *owns_block = is_ours;
                if !is_ours {
                    resize_sched.note_disowned();
                }
            }
        }
        "block_event" => {
            if event.payload.get("block_id").and_then(Value::as_str) != Some(target_block_id)
                || event.payload.get("creator_name").and_then(Value::as_str)
                    != Some("com.superlogical.terminal")
            {
                return false;
            }
            let ev_name = event
                .payload
                .get("name")
                .and_then(Value::as_str)
                .unwrap_or("");
            let body = &event.payload["payload"];
            match ev_name {
                "title_changed" => {
                    *current_title = body
                        .get("title")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .trim()
                        .to_owned();
                    emit_osc2(host_label, session_label, statuses, current_title);
                }
                "program_status_changed" => {
                    let rec_id = body
                        .get("id")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_owned();
                    let state = normalize_program_state(
                        body["record"]
                            .get("state")
                            .and_then(Value::as_str)
                            .unwrap_or(""),
                    );
                    statuses.insert(rec_id, state.to_owned());
                    emit_osc2(host_label, session_label, statuses, current_title);
                }
                "program_status_removed" => {
                    if let Some(ids) = body.get("ids").and_then(Value::as_array) {
                        for id in ids.iter().filter_map(Value::as_str) {
                            statuses.remove(id);
                        }
                    }
                    emit_osc2(host_label, session_label, statuses, current_title);
                }
                "resized" | "size_changed" => {
                    let cols = body
                        .get("columns")
                        .or_else(|| body.get("cols"))
                        .and_then(Value::as_u64)
                        .and_then(|v| u16::try_from(v).ok());
                    let rows = body
                        .get("rows")
                        .and_then(Value::as_u64)
                        .and_then(|v| u16::try_from(v).ok());
                    if let (Some(cols), Some(rows)) = (cols, rows) {
                        resize_sched.note_remote_size_changed(cols, rows);
                    }
                }
                _ => {}
            }
        }
        _ => {}
    }
    false
}

#[tokio::main(flavor = "current_thread")]
async fn main() {
    let cli = Cli::parse();
    if let Err(err) = run_attach(cli).await {
        rex_niri::tty::restore_saved_termios();
        rex_niri::tty::reset_host_terminal_modes();
        eprintln!("rex-attach: {err:#}");
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use rex_niri::tty::TerminalSize;
    use serde_json::json;

    #[test]
    fn cli_parses_new_with_and_without_label() {
        let bare = Cli::try_parse_from(["rex-attach", "--new", "--cwd", "/tmp"]).unwrap();
        assert_eq!(bare.new.as_deref(), Some(""));
        assert_eq!(bare.cwd.as_deref(), Some("/tmp"));

        let named = Cli::try_parse_from([
            "rex-attach",
            "--host",
            "aspen1",
            "--new",
            "dev",
            "--app-id",
            "rex.aspen1.dev",
        ])
        .unwrap();
        assert_eq!(named.host.as_deref(), Some("aspen1"));
        assert_eq!(named.new.as_deref(), Some("dev"));
        assert_eq!(named.app_id.as_deref(), Some("rex.aspen1.dev"));
    }

    #[test]
    fn drains_split_multibyte_utf8_cleanly() {
        let rocket = "🚀".as_bytes();
        let mut buf = Vec::from(&b"hi"[..]);
        buf.extend_from_slice(&rocket[..2]);
        assert_eq!(drain_valid_utf8(&mut buf), "hi");
        assert_eq!(buf, &rocket[..2]);
        buf.extend_from_slice(&rocket[2..]);
        assert_eq!(drain_valid_utf8(&mut buf), "🚀");
        assert!(buf.is_empty());
    }

    #[test]
    fn builds_resize_with_rounded_cell_pixel_dimensions() {
        let req = build_resize_request(TerminalSize {
            cols: 120,
            rows: 40,
            width_px: 1260,
            height_px: 800,
        });
        assert_eq!(req.columns, 120);
        assert_eq!(req.rows, 40);
        assert_eq!(req.cell_width_px, Some(11));
        assert_eq!(req.cell_height_px, Some(20));

        let req_down = build_resize_request(TerminalSize {
            cols: 120,
            rows: 40,
            width_px: 1250,
            height_px: 800,
        });
        assert_eq!(req_down.cell_width_px, Some(10));

        let no_px = build_resize_request(TerminalSize {
            cols: 80,
            rows: 24,
            width_px: 0,
            height_px: 0,
        });
        assert_eq!(no_px.cell_width_px, None);
        assert_eq!(no_px.cell_height_px, None);
    }

    #[test]
    fn control_events_track_remote_resize_and_block_owner_changes() {
        let ep = RexEndpoint::Unix(std::path::PathBuf::from("/tmp/rex-test.sock"));
        let mut session_label = "dev".to_owned();
        let mut current_title = String::new();
        let mut statuses = HashMap::new();
        let mut owns_block = true;
        let mut resize_sched = ResizeScheduler::new(Duration::from_millis(45));
        let desktop = TerminalSize {
            cols: 120,
            rows: 40,
            width_px: 1200,
            height_px: 800,
        };
        resize_sched.record_initial_sent(desktop);
        let (reply_tx, _reply_rx) = mpsc::unbounded_channel();

        // Another client takes ownership -> owns_block flips false and scheduler marks dirty.
        let owner_ev = rexrs::Event {
            seq: 1,
            session_id: Some("session:1".to_owned()),
            name: "block_owner_changed".to_owned(),
            payload: json!({
                "block_id": "block:1",
                "owner": "client:pixel"
            }),
        };
        assert!(!handle_control_event(
            owner_ev,
            &ep,
            "session:1",
            "block:1",
            Some("client:desktop"),
            "local",
            &mut session_label,
            &mut current_title,
            &mut statuses,
            &mut owns_block,
            &mut resize_sched,
            &reply_tx,
        ));
        assert!(!owns_block);
        assert!(resize_sched.is_dirty());

        // Reset dirty state, then simulate a remote terminal.resized block_event (48x28).
        resize_sched.record_initial_sent(desktop);
        assert!(!resize_sched.is_dirty());
        let resize_ev = rexrs::Event {
            seq: 2,
            session_id: Some("session:1".to_owned()),
            name: "block_event".to_owned(),
            payload: json!({
                "block_id": "block:1",
                "creator_name": "com.superlogical.terminal",
                "name": "resized",
                "payload": { "columns": 48, "rows": 28 }
            }),
        };
        assert!(!handle_control_event(
            resize_ev,
            &ep,
            "session:1",
            "block:1",
            Some("client:desktop"),
            "local",
            &mut session_label,
            &mut current_title,
            &mut statuses,
            &mut owns_block,
            &mut resize_sched,
            &reply_tx,
        ));
        assert!(resize_sched.is_dirty());

        let now = Instant::now();
        resize_sched.note_focus_regained(desktop, now);
        assert_eq!(resize_sched.take_ready(now), Some(desktop));
    }

    #[test]
    fn detects_osc_title_sequences() {
        assert!(contains_osc_title(b"hello\x1b]2;~/g/mc\x07world"));
        assert!(contains_osc_title(b"\x1b]0;shell\x1b\\"));
        assert!(!contains_osc_title(b"\x1b[32mgreen text\x1b[0m"));
    }
}
