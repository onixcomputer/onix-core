//! Follow-Me Desk (`rex-niri desk save|restore|status`) backed by atomic `0600` `desk.json`.

use std::path::PathBuf;

use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};

use crate::snapshot::{atomic_write_0600, state_dir};
use crate::status::{FleetStatus, now_epoch_ms};
use crate::validate::{app_id, block_app_id};
use crate::wm::{WmWindow, wm_window_rex_app_id};

pub const DESK_VERSION: u32 = 1;

/// Returns `~/.local/state/rex-niri/desk.json`.
pub fn desk_state_path() -> PathBuf {
    state_dir().join("desk.json")
}

/// A saved Rex WM tile entry in visual order.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct DeskWindow {
    pub host: String,
    pub session_id: String,
    pub session_label: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub block_id: Option<String>,
    pub focused: bool,
    pub app_id: String,
}

/// A saved active Port Mesh URL entry.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct DeskMeshPort {
    pub host: String,
    pub session_label: String,
    pub port: u16,
    pub mesh_url: String,
}

/// Complete saved desktop state written to `~/.local/state/rex-niri/desk.json`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct DeskState {
    pub version: u32,
    pub saved_at_ms: u64,
    pub windows: Vec<DeskWindow>,
    #[serde(default)]
    pub port_mesh_urls: Vec<DeskMeshPort>,
}

/// Matches a `rex.*` `app_id` against `FleetStatus`, returning `(host, session_id, session_label, Option<block_id>)`.
pub fn match_app_id_with_label(
    fleet: &FleetStatus,
    target_app_id: &str,
    local_host: &str,
) -> Option<(String, String, String, Option<String>)> {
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
                if blk_candidates.iter().any(|c| c == target_app_id) {
                    return Some((
                        host.name.clone(),
                        sess.id.clone(),
                        sess.label.clone(),
                        Some(blk.id.clone()),
                    ));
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
            if sess_candidates.iter().any(|c| c == target_app_id) {
                let block_id = sess.blocks.first().map(|b| b.id.clone());
                return Some((
                    host.name.clone(),
                    sess.id.clone(),
                    sess.label.clone(),
                    block_id,
                ));
            }
        }
    }
    None
}

/// Builds a [`DeskState`] from current WM windows (in visual order) and `FleetStatus`.
pub fn build_desk_state(windows: &[WmWindow], fleet: &FleetStatus, local_host: &str) -> DeskState {
    let mut saved_windows = Vec::new();
    for win in windows {
        let Some(win_app_id) = wm_window_rex_app_id(win) else {
            continue;
        };
        if let Some((host, session_id, session_label, block_id)) =
            match_app_id_with_label(fleet, &win_app_id, local_host)
        {
            saved_windows.push(DeskWindow {
                host,
                session_id,
                session_label,
                block_id,
                focused: win.is_focused,
                app_id: win_app_id,
            });
        }
    }

    let mut port_mesh_urls = Vec::new();
    for host in &fleet.hosts {
        if !host.reachable {
            continue;
        }
        for sess in &host.sessions {
            for p in &sess.ports {
                if let Some(mesh_url) = &p.mesh_url {
                    port_mesh_urls.push(DeskMeshPort {
                        host: host.name.clone(),
                        session_label: sess.label.clone(),
                        port: p.port,
                        mesh_url: mesh_url.clone(),
                    });
                }
            }
        }
    }

    DeskState {
        version: DESK_VERSION,
        saved_at_ms: now_epoch_ms(),
        windows: saved_windows,
        port_mesh_urls,
    }
}

/// Atomically saves [`DeskState`] (`0600`) to `~/.local/state/rex-niri/desk.json`.
pub fn save_desk_state(state: &DeskState) -> Result<PathBuf> {
    let path = desk_state_path();
    let bytes = serde_json::to_vec_pretty(state)?;
    atomic_write_0600(&path, &bytes)?;
    Ok(path)
}

/// Loads [`DeskState`] from `~/.local/state/rex-niri/desk.json`.
pub fn load_desk_state() -> Result<DeskState> {
    let path = desk_state_path();
    let raw = std::fs::read(&path)
        .with_context(|| format!("failed to read desk state {}", path.display()))?;
    let parsed: DeskState = serde_json::from_slice(&raw)
        .with_context(|| format!("failed to parse desk state {}", path.display()))?;
    Ok(parsed)
}

/// Resolved live target for restoring a single saved tile.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct DeskRestoreTarget {
    pub host: String,
    pub session_id: String,
    pub session_label: String,
    pub block_id: Option<String>,
    pub focused: bool,
}

/// Plans `rex-niri desk restore`, returning existing live targets ordered so focused tile(s) go last.
pub fn plan_desk_restore(desk: &DeskState, fleet: &FleetStatus) -> (Vec<DeskRestoreTarget>, usize) {
    let mut non_focused = Vec::new();
    let mut focused = Vec::new();
    let mut skipped = 0usize;

    for saved in &desk.windows {
        let matched_host = fleet
            .hosts
            .iter()
            .find(|h| h.reachable && h.name == saved.host);
        let Some(host) = matched_host else {
            skipped += 1;
            continue;
        };
        let matched_sess = host
            .sessions
            .iter()
            .find(|s| s.id == saved.session_id)
            .or_else(|| {
                host.sessions
                    .iter()
                    .find(|s| !saved.session_label.is_empty() && s.label == saved.session_label)
            });
        let Some(sess) = matched_sess else {
            skipped += 1;
            continue;
        };
        let block_id = saved.block_id.as_ref().and_then(|bid| {
            sess.blocks
                .iter()
                .find(|b| &b.id == bid)
                .map(|b| b.id.clone())
        });
        let target = DeskRestoreTarget {
            host: host.name.clone(),
            session_id: sess.id.clone(),
            session_label: sess.label.clone(),
            block_id,
            focused: saved.focused,
        };
        if saved.focused {
            focused.push(target);
        } else {
            non_focused.push(target);
        }
    }

    non_focused.extend(focused);
    (non_focused, skipped)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::status::{BlockStatus, HostStatus, PortInfo, SessionStatus};

    fn sample_fleet() -> FleetStatus {
        FleetStatus {
            hosts: vec![
                HostStatus {
                    name: "local".to_owned(),
                    host_id: None,
                    local: true,
                    reachable: true,
                    sessions: vec![SessionStatus {
                        id: "session:1".to_owned(),
                        label: "redox".to_owned(),
                        status: "working".to_owned(),
                        open_in_niri: true,
                        niri_window_id: Some(10),
                        blocks: vec![BlockStatus {
                            id: "block:1".to_owned(),
                            title: String::new(),
                            status: "working".to_owned(),
                            open_in_niri: true,
                            niri_window_id: Some(10),
                        }],
                        attention_message: None,
                        ports: vec![PortInfo {
                            port: 3000,
                            addr: "127.0.0.1".to_owned(),
                            process: "vite".to_owned(),
                            mesh_url: Some("http://3000.local.localhost:18080".to_owned()),
                        }],
                    }],
                },
                HostStatus {
                    name: "aspen1".to_owned(),
                    host_id: None,
                    local: false,
                    reachable: true,
                    sessions: vec![SessionStatus {
                        id: "session:2".to_owned(),
                        label: "kiln".to_owned(),
                        status: "idle".to_owned(),
                        open_in_niri: true,
                        niri_window_id: Some(11),
                        blocks: Vec::new(),
                        attention_message: None,
                        ports: Vec::new(),
                    }],
                },
            ],
            total_hosts: 2,
            reachable_hosts: 2,
            total_sessions: 2,
            open_windows: 2,
            attention_count: 0,
            blocked: Vec::new(),
        }
    }

    #[test]
    fn saves_visual_order_and_restores_focused_last() {
        let fleet = sample_fleet();
        let windows = vec![
            WmWindow {
                id: 10,
                wm_id: "10".to_owned(),
                app_id: Some("rex.local.redox".to_owned()),
                title: None,
                is_focused: true,
            },
            WmWindow {
                id: 99,
                wm_id: "99".to_owned(),
                app_id: Some("firefox".to_owned()),
                title: None,
                is_focused: false,
            },
            WmWindow {
                id: 11,
                wm_id: "11".to_owned(),
                app_id: Some("rex.aspen1.kiln".to_owned()),
                title: None,
                is_focused: false,
            },
        ];

        let desk = build_desk_state(&windows, &fleet, "britton-desktop");
        assert_eq!(desk.windows.len(), 2);
        assert_eq!(desk.windows[0].host, "local");
        assert!(desk.windows[0].focused);
        assert_eq!(desk.windows[1].host, "aspen1");
        assert!(!desk.windows[1].focused);
        assert_eq!(desk.port_mesh_urls.len(), 1);

        let (plan, skipped) = plan_desk_restore(&desk, &fleet);
        assert_eq!(skipped, 0);
        assert_eq!(plan.len(), 2);
        // Focused tile ("local") must be restored LAST so it stays focused.
        assert_eq!(plan[0].host, "aspen1");
        assert_eq!(plan[1].host, "local");
        assert!(plan[1].focused);
    }

    #[test]
    fn saves_omniwm_cocoa_windows_using_osc2_title_fallback() {
        let fleet = sample_fleet();
        let windows = vec![WmWindow {
            id: 21,
            wm_id: "ow_21".to_owned(),
            app_id: Some("net.kovidgoyal.kitty".to_owned()),
            title: Some("● [aspen1] kiln — cargo check".to_owned()),
            is_focused: true,
        }];
        let desk = build_desk_state(&windows, &fleet, "britton-air");
        assert_eq!(desk.windows.len(), 1);
        assert_eq!(desk.windows[0].host, "aspen1");
        assert_eq!(desk.windows[0].session_id, "session:2");
        assert_eq!(desk.windows[0].app_id, "rex.aspen1.kiln");
        assert!(desk.windows[0].focused);
    }
}
