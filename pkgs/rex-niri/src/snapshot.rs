//! OSC 7577 workspace snapshots (`~/.local/state/rex-niri/snapshots/<host>.json`) and reboot resurrection.
//!
//! Snapshots deliberately NEVER persist `ProgramResumeRecords.env` to avoid writing secrets to disk.

use std::collections::HashMap;
use std::io::Write as _;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

use anyhow::{Context, Result, ensure};
use rexrs::api::{BlockMethod, Direction, Layout, session, terminal};
use rexrs::{AsyncRexClient, ClientKind};
use serde::{Deserialize, Serialize};

use crate::endpoint::{
    RexEndpoint, WsTransport, connect_control, resolve_attach_endpoint_async, runtime_dir,
};
use crate::status::{collect_view_block_ids, now_epoch_ms};
use crate::validate::{parse_pwd_to_path, validate_host_label};

pub const SNAPSHOT_VERSION: u32 = 1;

/// Returns `$XDG_STATE_HOME/rex-niri` (or `$HOME/.local/state/rex-niri`).
pub fn state_dir() -> PathBuf {
    if let Some(dir) = std::env::var_os("XDG_STATE_HOME").filter(|v| !v.is_empty()) {
        return PathBuf::from(dir).join("rex-niri");
    }
    if let Some(home) = std::env::var_os("HOME").filter(|v| !v.is_empty()) {
        return PathBuf::from(home)
            .join(".local")
            .join("state")
            .join("rex-niri");
    }
    runtime_dir().join("rex-niri-state")
}

/// Returns `~/.local/state/rex-niri/snapshots`.
pub fn snapshots_dir() -> PathBuf {
    state_dir().join("snapshots")
}

/// Returns `~/.local/state/rex-niri/snapshots/<host>.json` after validating `<host>`.
pub fn snapshot_path_for_host(host: &str) -> Result<PathBuf> {
    validate_host_label(host)?;
    Ok(snapshots_dir().join(format!("{host}.json")))
}

static ATOMIC_WRITE_SEQ: AtomicU64 = AtomicU64::new(0);

/// Atomically writes `bytes` to `path` with `0700` parent directory and `0600` file permissions.
pub fn atomic_write_0600(path: &Path, bytes: &[u8]) -> Result<()> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
        std::fs::set_permissions(parent, std::fs::Permissions::from_mode(0o700))?;
    }
    let seq = ATOMIC_WRITE_SEQ.fetch_add(1, Ordering::Relaxed);
    let stem = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("state.json");
    let tmp = path.with_file_name(format!(".{stem}.tmp.{}.{seq}", std::process::id()));
    let mut file = std::fs::OpenOptions::new()
        .create_new(true)
        .write(true)
        .mode(0o600)
        .open(&tmp)?;
    let write_res = (|| {
        file.write_all(bytes)?;
        file.sync_all()?;
        drop(file);
        std::fs::rename(&tmp, path)?;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
        Ok::<(), std::io::Error>(())
    })();
    if let Err(err) = write_res {
        let _ = std::fs::remove_file(&tmp);
        return Err(err.into());
    }
    Ok(())
}

/// Layout tree node persisted inside a session snapshot.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "snake_case")]
pub enum SnapshotLayoutNode {
    Block {
        block_id: String,
    },
    Split {
        direction: String,
        ratio: f64,
        before: Box<SnapshotLayoutNode>,
        after: Box<SnapshotLayoutNode>,
    },
}

/// Secret-free block snapshot (never stores `env` maps).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct BlockSnapshot {
    pub block_id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cwd: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub resume_command: Option<Vec<String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub resume_program: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub resume_cwd: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub trusted: Option<bool>,
}

/// Snapshot of a single Rex session (label, split tree, block CWDs, and OSC 7577 resume argv).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct SessionSnapshot {
    pub session_id: String,
    pub label: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub layout: Option<SnapshotLayoutNode>,
    #[serde(default)]
    pub blocks: Vec<BlockSnapshot>,
}

/// Atomic per-host workspace snapshot written to `~/.local/state/rex-niri/snapshots/<host>.json`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct HostSnapshot {
    pub version: u32,
    pub host: String,
    pub captured_at_ms: u64,
    pub sessions: Vec<SessionSnapshot>,
}

/// Chosen OSC 7577 resume command without environment secrets.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChosenResume {
    pub command: Vec<String>,
    pub program: String,
    pub cwd: Option<String>,
    pub trusted: Option<bool>,
}

/// Extracts the `chosen == true` OSC 7577 resume record, stripping all `env` secrets.
pub fn pick_chosen_resume_record(
    resp: &terminal::ProgramResumeRecordsResponse,
) -> Option<ChosenResume> {
    let rec = resp.records.iter().find(|r| r.chosen == Some(true))?;
    if rec.command.is_empty() {
        return None;
    }
    if rec.command[0].trim().is_empty() {
        return None;
    }
    if rec
        .command
        .iter()
        .any(|arg| arg.chars().any(|c| c == '\0' || c.is_control()))
    {
        return None;
    }
    let cwd = rec.cwd.as_deref().and_then(parse_pwd_to_path);
    Some(ChosenResume {
        command: rec.command.clone(),
        program: rec.program.clone(),
        cwd,
        trusted: rec.trusted,
    })
}

fn quote_single_arg(arg: &str) -> String {
    if arg.is_empty() {
        return "''".to_owned();
    }
    let mut out = String::with_capacity(arg.len() + 2);
    let mut in_quotes = false;
    for ch in arg.chars() {
        if ch == '\'' || ch == '\\' {
            if in_quotes {
                out.push('\'');
                in_quotes = false;
            }
            out.push('\\');
            out.push(ch);
        } else {
            if !in_quotes {
                out.push('\'');
                in_quotes = true;
            }
            out.push(ch);
        }
    }
    if in_quotes {
        out.push('\'');
    }
    out
}

/// Safely quotes an `argv` slice for both `fish` and POSIX shells (`sh`/`bash`/`zsh`) without ever
/// placing `'` or `\` inside single quotes.
pub fn shell_quote_argv(argv: &[String]) -> Result<String> {
    ensure!(!argv.is_empty(), "resume command argv must not be empty");
    ensure!(
        !argv[0].trim().is_empty(),
        "resume command program must not be empty"
    );
    let mut parts = Vec::with_capacity(argv.len());
    for arg in argv {
        ensure!(
            !arg.chars().any(|c| c == '\0' || c.is_control()),
            "resume argument contains control characters"
        );
        parts.push(quote_single_arg(arg));
    }
    Ok(parts.join(" "))
}

fn convert_view_layout(node: &session::ViewLayoutNode) -> Option<SnapshotLayoutNode> {
    if let Some(id) = node.block_id.as_deref().filter(|s| !s.is_empty()) {
        return Some(SnapshotLayoutNode::Block {
            block_id: id.to_owned(),
        });
    }
    if let Some(split) = &node.split {
        let before = split.before.as_deref().and_then(convert_view_layout);
        let after = split.after.as_deref().and_then(convert_view_layout);
        match (before, after) {
            (Some(b), Some(a)) => {
                let direction = match split.direction {
                    Direction::Vertical => "vertical".to_owned(),
                    _ => "horizontal".to_owned(),
                };
                let ratio = if split.ratio.is_finite() {
                    split.ratio.clamp(0.05, 0.95)
                } else {
                    0.5
                };
                return Some(SnapshotLayoutNode::Split {
                    direction,
                    ratio,
                    before: Box::new(b),
                    after: Box::new(a),
                });
            }
            (Some(only), None) | (None, Some(only)) => return Some(only),
            (None, None) => {}
        }
    }
    None
}

/// Extracts the primary window's split layout tree from a `session.view` response.
pub fn snapshot_layout_from_view(view: &session::ViewResponse) -> Option<SnapshotLayoutNode> {
    let win = view
        .active_window_id
        .as_deref()
        .and_then(|aid| {
            view.windows
                .iter()
                .find(|w| w.window_id.as_deref() == Some(aid))
        })
        .or_else(|| view.windows.first())?;
    let layer = win
        .layers
        .iter()
        .find(|l| l.kind == "tiled")
        .or_else(|| win.layers.first())?;
    layer.layout.as_ref().and_then(convert_view_layout)
}

fn build_block_layout(cwd: Option<&str>) -> Layout {
    let mut l = Layout::shell();
    if let Some(dir) = cwd.map(str::trim).filter(|s| !s.is_empty()) {
        l = l.cwd(dir);
    }
    l
}

fn build_layout_node(
    node: &SnapshotLayoutNode,
    cwds: &HashMap<&str, Option<&str>>,
    ordered_resume_cmds: &mut Vec<Option<Vec<String>>>,
    cmds_by_id: &HashMap<&str, Option<&Vec<String>>>,
) -> Layout {
    match node {
        SnapshotLayoutNode::Block { block_id } => {
            let cwd = cwds.get(block_id.as_str()).copied().flatten();
            let cmd = cmds_by_id
                .get(block_id.as_str())
                .copied()
                .flatten()
                .cloned();
            ordered_resume_cmds.push(cmd);
            build_block_layout(cwd)
        }
        SnapshotLayoutNode::Split {
            direction,
            ratio,
            before,
            after,
        } => {
            let dir = if direction.eq_ignore_ascii_case("vertical") {
                Direction::Vertical
            } else {
                Direction::Horizontal
            };
            let b = build_layout_node(before, cwds, ordered_resume_cmds, cmds_by_id);
            let a = build_layout_node(after, cwds, ordered_resume_cmds, cmds_by_id);
            Layout::split(dir, b, a).ratio(ratio.clamp(0.05, 0.95))
        }
    }
}

/// Reconstructs a `rexrs::api::Layout` from a saved layout tree + block snapshots,
/// returning the `Layout` and the matching per-block resume commands in layout creation order.
pub fn build_rex_layout_and_resumes(
    layout: Option<&SnapshotLayoutNode>,
    blocks: &[BlockSnapshot],
) -> (Layout, Vec<Option<Vec<String>>>) {
    if let Some(tree) = layout {
        let cwds: HashMap<&str, Option<&str>> = blocks
            .iter()
            .map(|b| (b.block_id.as_str(), b.cwd.as_deref()))
            .collect();
        let cmds_by_id: HashMap<&str, Option<&Vec<String>>> = blocks
            .iter()
            .map(|b| (b.block_id.as_str(), b.resume_command.as_ref()))
            .collect();
        let mut ordered = Vec::new();
        let built = build_layout_node(tree, &cwds, &mut ordered, &cmds_by_id);
        return (built, ordered);
    }

    if blocks.is_empty() {
        return (Layout::shell(), vec![None]);
    }

    let mut ordered = Vec::with_capacity(blocks.len());
    let mut iter = blocks.iter();
    let first = iter.next().expect("non-empty blocks");
    ordered.push(first.resume_command.clone());
    let mut acc = build_block_layout(first.cwd.as_deref());
    for blk in iter {
        ordered.push(blk.resume_command.clone());
        let next = build_block_layout(blk.cwd.as_deref());
        acc = Layout::split(Direction::Horizontal, acc, next).ratio(0.5);
    }
    (acc, ordered)
}

/// Captures a single session's snapshot (layout, block CWDs, and chosen OSC 7577 resume argv without env).
pub async fn capture_session_snapshot(
    client: &mut AsyncRexClient<WsTransport>,
    sess: &session::Session,
) -> SessionSnapshot {
    let label = if sess.label.trim().is_empty() {
        sess.session_id.clone()
    } else {
        sess.label.clone()
    };

    let Ok(view) = client.call(session::View::new(&sess.session_id)).await else {
        return SessionSnapshot {
            session_id: sess.session_id.clone(),
            label,
            layout: None,
            blocks: Vec::new(),
        };
    };

    let layout = snapshot_layout_from_view(&view);
    let block_ids = collect_view_block_ids(&view);
    let mut blocks = Vec::with_capacity(block_ids.len());

    for bid in block_ids {
        let cwd = client
            .call(terminal::Pwd::new().on(&sess.session_id, &bid))
            .await
            .ok()
            .and_then(|r| r.pwd.as_deref().and_then(parse_pwd_to_path));

        let chosen = client
            .call(terminal::ProgramResumeRecords::new().on(&sess.session_id, &bid))
            .await
            .ok()
            .and_then(|r| pick_chosen_resume_record(&r));

        let (resume_command, resume_program, resume_cwd, trusted) = match chosen {
            Some(c) => (Some(c.command), Some(c.program), c.cwd, c.trusted),
            None => (None, None, None, None),
        };

        blocks.push(BlockSnapshot {
            block_id: bid,
            cwd,
            resume_command,
            resume_program,
            resume_cwd,
            trusted,
        });
    }

    SessionSnapshot {
        session_id: sess.session_id.clone(),
        label,
        layout,
        blocks,
    }
}

/// Captures a complete [`HostSnapshot`] over an open Rex control connection.
pub async fn capture_host_snapshot(
    client: &mut AsyncRexClient<WsTransport>,
    host_name: &str,
) -> Result<HostSnapshot> {
    let list = client
        .call(session::List::new())
        .await
        .context("session.list failed")?;
    let mut sessions = Vec::with_capacity(list.sessions.len());
    for sess in &list.sessions {
        sessions.push(capture_session_snapshot(client, sess).await);
    }
    Ok(HostSnapshot {
        version: SNAPSHOT_VERSION,
        host: host_name.to_owned(),
        captured_at_ms: now_epoch_ms(),
        sessions,
    })
}

/// Saves a [`HostSnapshot`] atomically (`0600`) to `~/.local/state/rex-niri/snapshots/<host>.json`.
pub fn save_host_snapshot(snapshot: &HostSnapshot) -> Result<PathBuf> {
    let path = snapshot_path_for_host(&snapshot.host)?;
    let bytes = serde_json::to_vec_pretty(snapshot)?;
    atomic_write_0600(&path, &bytes)?;
    Ok(path)
}

/// Loads a saved [`HostSnapshot`] from `~/.local/state/rex-niri/snapshots/<host>.json`.
pub fn load_host_snapshot(host: &str) -> Result<HostSnapshot> {
    let path = snapshot_path_for_host(host)?;
    let raw = std::fs::read(&path)
        .with_context(|| format!("failed to read snapshot {}", path.display()))?;
    let parsed: HostSnapshot = serde_json::from_slice(&raw)
        .with_context(|| format!("failed to parse snapshot {}", path.display()))?;
    Ok(parsed)
}

/// Connects to `endpoint`, captures a fresh snapshot for `host_name`, and saves it atomically.
pub async fn capture_and_save_host_snapshot(
    host_name: &str,
    endpoint: &RexEndpoint,
) -> Result<(HostSnapshot, PathBuf)> {
    let mut client = connect_control(
        endpoint,
        ClientKind::Other,
        "rex-niri-snapshot",
        Duration::from_secs(5),
    )
    .await?;
    let _ = client.call(session::AttachAll::new("session")).await;
    let snap = capture_host_snapshot(&mut client, host_name).await;
    let _ = tokio::time::timeout(Duration::from_millis(150), client.close()).await;
    let snap = snap?;
    let path = save_host_snapshot(&snap)?;
    Ok((snap, path))
}

/// Outcome for a single session evaluated by `rex-niri resurrect`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ResurrectedSession {
    pub label: String,
    pub previous_session_id: String,
    pub new_session_id: Option<String>,
    pub pane_count: usize,
    pub cwds: Vec<Option<String>>,
    pub resumed_commands: Vec<Vec<String>>,
    pub status: String,
}

/// Full report returned by `rex-niri resurrect`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ResurrectReport {
    pub host: String,
    pub dry_run: bool,
    pub resume_programs: bool,
    pub already_live: usize,
    pub recreated: Vec<ResurrectedSession>,
}

/// Finds sessions in `snapshot` that are not currently live in `live_sessions`.
pub fn find_missing_sessions<'a>(
    snapshot: &'a HostSnapshot,
    live_sessions: &[session::Session],
) -> Vec<&'a SessionSnapshot> {
    snapshot
        .sessions
        .iter()
        .filter(|saved| {
            let live_match = live_sessions.iter().any(|live| {
                live.session_id == saved.session_id
                    || (!saved.label.is_empty()
                        && saved.label != saved.session_id
                        && live.label == saved.label)
            });
            !live_match
        })
        .collect()
}

/// Compares the saved snapshot for `host_name` against live sessions and recreates missing ones.
pub async fn resurrect_host(
    host_name: &str,
    dry_run: bool,
    resume_programs: bool,
) -> Result<ResurrectReport> {
    let snapshot = load_host_snapshot(host_name)?;
    let (endpoint, _) = resolve_attach_endpoint_async(None, Some(host_name)).await?;
    let mut client = connect_control(
        &endpoint,
        ClientKind::Cli,
        "rex-niri-resurrect",
        Duration::from_secs(5),
    )
    .await?;

    let res = async {
        let live = client.call(session::List::new()).await?;
        let missing = find_missing_sessions(&snapshot, &live.sessions);
        let already_live = snapshot.sessions.len().saturating_sub(missing.len());
        let mut recreated = Vec::with_capacity(missing.len());

        for saved in missing {
            let (layout, ordered_resumes) =
                build_rex_layout_and_resumes(saved.layout.as_ref(), &saved.blocks);
            let pane_count = ordered_resumes.len();
            let cwds: Vec<Option<String>> = saved.blocks.iter().map(|b| b.cwd.clone()).collect();
            let mut resumed_commands = Vec::new();

            if dry_run {
                if resume_programs {
                    for cmd in ordered_resumes.into_iter().flatten() {
                        resumed_commands.push(cmd);
                    }
                }
                recreated.push(ResurrectedSession {
                    label: saved.label.clone(),
                    previous_session_id: saved.session_id.clone(),
                    new_session_id: None,
                    pane_count,
                    cwds,
                    resumed_commands,
                    status: "planned".to_owned(),
                });
                continue;
            }

            let mut req = session::Create::new()
                .initial_windows([session::CreateInitialWindow::new().layout(layout)]);
            if !saved.label.trim().is_empty() && saved.label != saved.session_id {
                req = req.label(&saved.label);
            }
            let created = client
                .call(req)
                .await
                .with_context(|| format!("failed to recreate session {:?}", saved.label))?;

            let new_blocks = created
                .initial_windows
                .first()
                .map(|w| w.block_ids.as_slice())
                .unwrap_or(&[]);

            if resume_programs {
                for (idx, cmd_opt) in ordered_resumes.into_iter().enumerate() {
                    if let Some(cmd) = cmd_opt
                        && let Some(new_bid) = new_blocks.get(idx)
                        && let Ok(quoted) = shell_quote_argv(&cmd)
                    {
                        let _ = client
                            .call(
                                terminal::Write::new(format!("{quoted}\n"))
                                    .on(&created.session_id, new_bid),
                            )
                            .await;
                        resumed_commands.push(cmd);
                    }
                }
            }

            recreated.push(ResurrectedSession {
                label: saved.label.clone(),
                previous_session_id: saved.session_id.clone(),
                new_session_id: Some(created.session_id),
                pane_count,
                cwds,
                resumed_commands,
                status: "recreated".to_owned(),
            });
        }

        Ok::<_, anyhow::Error>(ResurrectReport {
            host: host_name.to_owned(),
            dry_run,
            resume_programs,
            already_live,
            recreated,
        })
    }
    .await;

    let _ = tokio::time::timeout(Duration::from_millis(150), client.close()).await;
    res
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chosen_resume_strips_env_secrets_and_validates_argv() {
        let resp: terminal::ProgramResumeRecordsResponse =
            serde_json::from_value(serde_json::json!({
                "records": [
                    {
                        "owner": { "pid": 10, "name": "zsh" },
                        "program": "zsh",
                        "reported_at": "2026-12-07T00:00:00Z",
                        "chosen": false,
                        "command": ["zsh"]
                    },
                    {
                        "owner": { "pid": 20, "name": "claude" },
                        "program": "claude",
                        "cwd": "file://local/home/brittonr/repo",
                        "reported_at": "2026-12-07T00:01:00Z",
                        "chosen": true,
                        "trusted": true,
                        "command": ["claude", "--resume", "abc'123"],
                        "env": ["ANTHROPIC_API_KEY=super-secret-value"]
                    }
                ]
            }))
            .unwrap();

        let chosen = pick_chosen_resume_record(&resp).unwrap();
        assert_eq!(chosen.program, "claude");
        assert_eq!(chosen.command, vec!["claude", "--resume", "abc'123"]);
        assert_eq!(chosen.cwd.as_deref(), Some("/home/brittonr/repo"));
        assert_eq!(
            shell_quote_argv(&chosen.command).unwrap(),
            "'claude' '--resume' 'abc'\\''123'"
        );
        assert_eq!(
            shell_quote_argv(&[
                "cmd".to_owned(),
                "a\\".to_owned(),
                "; echo INJECTED; echo '".to_owned(),
                String::new(),
            ])
            .unwrap(),
            "'cmd' 'a'\\\\ '; echo INJECTED; echo '\\' ''"
        );

        let snap = HostSnapshot {
            version: SNAPSHOT_VERSION,
            host: "local".to_owned(),
            captured_at_ms: 1234,
            sessions: vec![SessionSnapshot {
                session_id: "session:1".to_owned(),
                label: "work".to_owned(),
                layout: None,
                blocks: vec![BlockSnapshot {
                    block_id: "block:1".to_owned(),
                    cwd: chosen.cwd.clone(),
                    resume_command: Some(chosen.command.clone()),
                    resume_program: Some(chosen.program.clone()),
                    resume_cwd: chosen.cwd,
                    trusted: chosen.trusted,
                }],
            }],
        };
        let json = serde_json::to_string(&snap).unwrap();
        assert!(!json.contains("super-secret-value"));
        assert!(!json.contains("ANTHROPIC_API_KEY"));
    }

    #[test]
    fn atomic_write_sets_0600_and_resurrect_finds_missing_sessions() {
        let tmp = tempfile::tempdir().unwrap();
        let file = tmp.path().join("snapshots").join("local.json");
        atomic_write_0600(&file, b"{}").unwrap();
        let mode = std::fs::metadata(&file).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);

        let snap = HostSnapshot {
            version: SNAPSHOT_VERSION,
            host: "local".to_owned(),
            captured_at_ms: 100,
            sessions: vec![
                SessionSnapshot {
                    session_id: "session:1".to_owned(),
                    label: "alive-label".to_owned(),
                    layout: None,
                    blocks: vec![BlockSnapshot {
                        block_id: "b1".to_owned(),
                        cwd: Some("/tmp".to_owned()),
                        resume_command: None,
                        resume_program: None,
                        resume_cwd: None,
                        trusted: None,
                    }],
                },
                SessionSnapshot {
                    session_id: "session:2".to_owned(),
                    label: "dead-session".to_owned(),
                    layout: Some(SnapshotLayoutNode::Split {
                        direction: "horizontal".to_owned(),
                        ratio: 0.5,
                        before: Box::new(SnapshotLayoutNode::Block {
                            block_id: "b2".to_owned(),
                        }),
                        after: Box::new(SnapshotLayoutNode::Block {
                            block_id: "b3".to_owned(),
                        }),
                    }),
                    blocks: vec![
                        BlockSnapshot {
                            block_id: "b2".to_owned(),
                            cwd: Some("/home/brittonr/a".to_owned()),
                            resume_command: Some(vec!["cargo".to_owned(), "test".to_owned()]),
                            resume_program: Some("cargo".to_owned()),
                            resume_cwd: None,
                            trusted: Some(true),
                        },
                        BlockSnapshot {
                            block_id: "b3".to_owned(),
                            cwd: Some("/home/brittonr/b".to_owned()),
                            resume_command: None,
                            resume_program: None,
                            resume_cwd: None,
                            trusted: None,
                        },
                    ],
                },
            ],
        };
        let live = vec![session::Session {
            session_id: "session:new-id".to_owned(),
            label: "alive-label".to_owned(),
        }];
        let missing = find_missing_sessions(&snap, &live);
        assert_eq!(missing.len(), 1);
        assert_eq!(missing[0].label, "dead-session");

        let (layout, cmds) =
            build_rex_layout_and_resumes(missing[0].layout.as_ref(), &missing[0].blocks);
        assert!(matches!(layout, Layout::Split(_)));
        assert_eq!(cmds.len(), 2);
        assert_eq!(
            cmds[0].as_deref(),
            Some(&["cargo".to_owned(), "test".to_owned()][..])
        );
        assert_eq!(cmds[1], None);
    }

    #[test]
    fn concurrent_atomic_write_0600_never_clobbers_temp_files() {
        let dir = tempfile::tempdir().unwrap();
        let target = dir.path().join("snapshots/aspen3.json");
        let handles: Vec<_> = (0..16)
            .map(|tid| {
                let p = target.clone();
                std::thread::spawn(move || {
                    for iter in 0..10 {
                        let payload = format!(r#"{{"tid":{tid},"iter":{iter}}}"#);
                        atomic_write_0600(&p, payload.as_bytes()).unwrap();
                    }
                })
            })
            .collect();
        for h in handles {
            h.join().unwrap();
        }
        let final_bytes = std::fs::read(&target).unwrap();
        let parsed: serde_json::Value = serde_json::from_slice(&final_bytes).unwrap();
        assert!(parsed.get("tid").is_some());
        let mode = std::fs::metadata(&target).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);
        // No leftover temp files.
        let leftover: Vec<_> = std::fs::read_dir(target.parent().unwrap())
            .unwrap()
            .filter_map(|e| e.ok())
            .filter(|e| e.file_name().to_string_lossy().contains(".tmp."))
            .collect();
        assert!(leftover.is_empty(), "leftover tmp files: {leftover:?}");
    }
}
