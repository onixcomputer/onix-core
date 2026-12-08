//! Teleport/focus any Rex session onto a desktop Niri/OmniWM monitor (`rex-niri beam`).

use std::collections::HashSet;
use std::path::PathBuf;
use std::time::Duration;

use anyhow::{Context, Result, bail, ensure};
use rexrs::ClientKind;
use rexrs::api::{client, session};
use serde::Serialize;
use serde_json::json;

use crate::endpoint::{
    RexEndpoint, connect_control, discover_remote_fleet_endpoints, fleet_dir, fleet_socket_path,
    local_hostname, local_socket_path, resolve_attach_endpoint_async,
};
use crate::status::quick_resolve_session;
use crate::validate::{
    is_local_host_label, strip_local_mdns_suffix, validate_host_label, validate_rex_id_token,
};

const BEAM_CONNECT_TIMEOUT: Duration = Duration::from_secs(2);
const BEAM_CALL_TIMEOUT: Duration = Duration::from_secs(5);

/// Candidate Rex server endpoint to probe for a `client.niri.focus` desktop bridge.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BeamEndpointCandidate {
    pub host_label: String,
    pub is_local_server: bool,
    pub endpoint: RexEndpoint,
}

/// Result returned by [`execute_beam`].
#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct BeamResult {
    pub status: String,
    pub host: String,
    pub session: String,
    pub target_host: String,
    pub client_id: String,
    pub performed_by: String,
}

/// Resolves the session argument for `rex-niri beam`, defaulting to `$REX_SESSION`.
pub fn resolve_beam_session(
    session_arg: Option<&str>,
    env_session: Option<&str>,
) -> Result<String> {
    let raw = session_arg
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or_else(|| env_session.map(str::trim).filter(|s| !s.is_empty()))
        .ok_or_else(|| {
            anyhow::anyhow!(
                "no session specified and $REX_SESSION is not set; pass [SESSION] or run inside a Rex pane"
            )
        })?;
    validate_rex_id_token(raw, "session")?;
    Ok(raw.to_owned())
}

/// Resolves the origin host sent in `client.niri.focus` args (`--host`, else local hostname or `"local"`).
pub fn resolve_beam_origin_host(
    host_arg: Option<&str>,
    local_host: &str,
    targeting_local_server: bool,
) -> Result<String> {
    if let Some(raw) = host_arg.map(str::trim).filter(|s| !s.is_empty()) {
        validate_host_label(raw)?;
        return Ok(strip_local_mdns_suffix(raw).to_owned());
    }
    if targeting_local_server {
        return Ok("local".to_owned());
    }
    let norm_local = strip_local_mdns_suffix(local_host);
    if !norm_local.is_empty() && validate_host_label(norm_local).is_ok() {
        Ok(norm_local.to_owned())
    } else {
        Ok("local".to_owned())
    }
}

/// Builds the ordered list of Rex servers to probe for a `client.niri.focus` bridge client,
/// combining the local server with SSH tunnel sockets and direct tailnet `https://`/`wss://` endpoints.
pub fn build_beam_endpoint_candidates_from_endpoints(
    target: Option<&str>,
    local_ep: Option<RexEndpoint>,
    fleet_endpoints: Vec<(String, Vec<RexEndpoint>)>,
    local_host: &str,
) -> Result<Vec<BeamEndpointCandidate>> {
    let mut out = Vec::new();
    let target_clean = match target.map(str::trim).filter(|s| !s.is_empty()) {
        Some(t) => {
            validate_host_label(t)?;
            Some(t.to_owned())
        }
        None => None,
    };

    if let Some(ep) = local_ep {
        out.push(BeamEndpointCandidate {
            host_label: "local".to_owned(),
            is_local_server: true,
            endpoint: ep,
        });
    }

    match target_clean {
        Some(ref t) if is_local_host_label(t, local_host) => {}
        Some(ref t) => {
            let t_norm = strip_local_mdns_suffix(t);
            for (host, endpoints) in fleet_endpoints {
                if host.eq_ignore_ascii_case(t)
                    || strip_local_mdns_suffix(&host).eq_ignore_ascii_case(t_norm)
                {
                    for ep in endpoints {
                        out.push(BeamEndpointCandidate {
                            host_label: host.clone(),
                            is_local_server: false,
                            endpoint: ep,
                        });
                    }
                }
            }
        }
        None => {
            for (host, endpoints) in fleet_endpoints {
                for ep in endpoints {
                    out.push(BeamEndpointCandidate {
                        host_label: host.clone(),
                        is_local_server: false,
                        endpoint: ep,
                    });
                }
            }
        }
    }

    Ok(out)
}

/// Builds the ordered list of Rex servers to probe for a `client.niri.focus` bridge client.
///
/// Always checks the local Rex server first, then tunnelled hosts under `$XDG_RUNTIME_DIR/rex-fleet/`.
pub fn build_beam_endpoint_candidates(
    target: Option<&str>,
    local_ep: Option<RexEndpoint>,
    fleet_sockets: Vec<(String, PathBuf)>,
    local_host: &str,
) -> Result<Vec<BeamEndpointCandidate>> {
    let converted = fleet_sockets
        .into_iter()
        .map(|(h, p)| (h, vec![RexEndpoint::Unix(p)]))
        .collect();
    build_beam_endpoint_candidates_from_endpoints(target, local_ep, converted, local_host)
}

/// Returns true if `(kind, name, platform)` metadata identifies a verified mobile / non-desktop
/// client (`Rhubarb`, `Chompy`, Android/iOS/iPadOS apps), while explicitly excluding desktop/CLI
/// clients (`rex-niri`, `rex-attach`, `rex` CLI).
pub fn is_non_desktop_mobile_client_info(
    kind: Option<&str>,
    name: Option<&str>,
    platform: Option<&str>,
) -> bool {
    let norm_name = name.map(|s| s.trim().to_ascii_lowercase());
    let norm_kind = kind.map(|s| s.trim().to_ascii_lowercase());
    if let Some(n) = norm_name.as_deref() {
        if matches!(
            n,
            "rex-niri"
                | "rex-attach"
                | "rex-niri-beam"
                | "rex-niri-status"
                | "rex-niri-clipboard"
                | "rex-niri-cockpit-peek"
                | "rex-niri-cockpit-input"
                | "rex-niri-cockpit-spawn"
                | "rex-niri-cockpit-teleport-src"
        ) {
            return false;
        }
        if n == "rex" && norm_kind.as_deref() == Some("cli") {
            return false;
        }
        if n.contains("rhubarb") || n.contains("chompy") || matches!(n, "rex-ios" | "rex-android") {
            return true;
        }
    }
    if let Some(raw_platform) = platform {
        let p = raw_platform.trim().to_ascii_lowercase();
        if matches!(p.as_str(), "android" | "ios" | "ipados") {
            return true;
        }
    }
    false
}

/// Returns true if `client` is a known mobile / non-desktop client (`Rhubarb`, `Chompy`,
/// Android/iOS apps) that must never be mistaken for a desktop Niri/OmniWM focus bridge.
pub fn is_non_desktop_mobile_client(c: &client::Client) -> bool {
    let Some(info) = c.info.as_ref() else {
        return false;
    };
    is_non_desktop_mobile_client_info(
        info.kind.as_deref(),
        info.name.as_deref(),
        info.platform.as_deref(),
    )
}

/// Returns true if the session to beam lives on the same Rex server as `candidate`,
/// meaning `client.perform` can safely carry a top-level `session_id` on that server.
pub fn should_attach_perform_session_id(
    origin_host: &str,
    local_host: &str,
    candidate: &BeamEndpointCandidate,
) -> bool {
    if candidate.is_local_server {
        is_local_host_label(origin_host, local_host)
    } else {
        strip_local_mdns_suffix(origin_host)
            .eq_ignore_ascii_case(strip_local_mdns_suffix(&candidate.host_label))
    }
}

fn default_local_beam_endpoint() -> Option<RexEndpoint> {
    let sock = local_socket_path();
    if sock.exists() {
        return Some(RexEndpoint::Unix(sock));
    }
    if let Ok(env_ep) = std::env::var(rexrs::endpoint::SERVER_ENV)
        && !env_ep.trim().is_empty()
        && let Ok(parsed) = RexEndpoint::parse(&env_ep)
    {
        return Some(parsed);
    }
    None
}

fn client_target_matches(c: &client::Client, target: Option<&str>) -> bool {
    let Some(t) = target.map(str::trim).filter(|s| !s.is_empty()) else {
        return true;
    };
    let t_norm = strip_local_mdns_suffix(t);
    c.info
        .as_ref()
        .and_then(|i| i.label.as_deref())
        .is_some_and(|lbl| {
            lbl.eq_ignore_ascii_case(t) || strip_local_mdns_suffix(lbl).eq_ignore_ascii_case(t_norm)
        })
}

/// Orders connected Rex clients by preference for desktop `client.niri.focus` handling:
/// 1. `kind == "app"` named `"rex-niri"` (persistent desktop bridge daemon)
/// 2. Any other desktop `kind == "app"` (excluding mobile clients like `Rhubarb` and `Chompy`)
/// 3. Fallback `cli`/`other` clients (e.g. `rex-attach`)
///
/// Returns `(client_id, is_app_bridge, label_matches_target)`.
pub fn rank_bridge_clients(
    clients: &[client::Client],
    target: Option<&str>,
    self_client_id: Option<&str>,
    strict_target_label: bool,
) -> Vec<(String, bool, bool)> {
    let mut ranked: Vec<(u8, usize, String, bool, bool)> = Vec::new();
    for (idx, c) in clients.iter().enumerate() {
        if Some(c.client_id.as_str()) == self_client_id {
            continue;
        }
        if c.connection_state.as_deref() == Some("lost") {
            continue;
        }
        if is_non_desktop_mobile_client(c) {
            continue;
        }
        let kind = c.info.as_ref().and_then(|i| i.kind.as_deref());
        let name = c.info.as_ref().and_then(|i| i.name.as_deref());
        if name == Some("rex-niri-beam") {
            continue;
        }

        let label_matches = client_target_matches(c, target);
        if strict_target_label && !label_matches {
            continue;
        }

        let is_app = kind == Some("app");
        let tier = match (label_matches, is_app, name) {
            (true, true, Some("rex-niri")) => 0,
            (true, true, _) => 1,
            (false, true, Some("rex-niri")) => 2,
            (false, true, _) => 3,
            (true, false, _) => 4,
            (false, false, _) => 5,
        };
        ranked.push((tier, idx, c.client_id.clone(), is_app, label_matches));
    }

    ranked.sort_by_key(|(tier, idx, _, _, _)| (*tier, *idx));
    ranked
        .into_iter()
        .map(|(_, _, id, is_app, label_matches)| (id, is_app, label_matches))
        .collect()
}

struct DiscoveredBridge {
    candidate: BeamEndpointCandidate,
    client_id: String,
    is_app_bridge: bool,
    target_display_label: String,
}

async fn find_focus_bridge_on_endpoint(
    candidate: &BeamEndpointCandidate,
    target: Option<&str>,
    local_host: &str,
) -> Option<DiscoveredBridge> {
    let mut client = connect_control(
        &candidate.endpoint,
        ClientKind::Cli,
        "rex-niri-beam",
        BEAM_CONNECT_TIMEOUT,
    )
    .await
    .ok()?;

    let res = async {
        let list = client.call(client::List::new()).await.ok()?;
        let self_id = client.welcome().client.as_ref().map(|c| c.id.clone());
        let strict_label = candidate.is_local_server
            && target
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .is_some_and(|t| !is_local_host_label(t, local_host));

        let ordered = rank_bridge_clients(&list.clients, target, self_id.as_deref(), strict_label);
        for (cid, is_app_bridge, _) in ordered {
            let Ok(inspect) = client.call(client::Inspect::new(&cid)).await else {
                continue;
            };
            if is_non_desktop_mobile_client(&inspect.client) {
                continue;
            }
            if inspect
                .actions
                .iter()
                .any(|a| a.name == "client.niri.focus")
            {
                let target_display_label = inspect
                    .client
                    .info
                    .as_ref()
                    .and_then(|i| i.label.as_deref())
                    .map(strip_local_mdns_suffix)
                    .filter(|s| !s.is_empty())
                    .map(str::to_owned)
                    .unwrap_or_else(|| candidate.host_label.clone());
                return Some(DiscoveredBridge {
                    candidate: candidate.clone(),
                    client_id: cid,
                    is_app_bridge,
                    target_display_label,
                });
            }
        }
        None
    }
    .await;

    let _ = tokio::time::timeout(Duration::from_millis(150), client.close()).await;
    res
}

/// Discovers a `client.niri.focus` desktop bridge and invokes `client.perform` to focus/open `session`.
pub async fn execute_beam(
    session_arg: Option<&str>,
    host_arg: Option<&str>,
    target_arg: Option<&str>,
) -> Result<BeamResult> {
    let env_session = std::env::var("REX_SESSION").ok();
    let session = resolve_beam_session(session_arg, env_session.as_deref())?;
    let hostname = local_hostname();

    let mut fleet_endpoints =
        discover_remote_fleet_endpoints(&fleet_dir(), &hostname, BEAM_CONNECT_TIMEOUT).await;
    if let Some(t) = target_arg.map(str::trim).filter(|s| !s.is_empty()) {
        validate_host_label(t)?;
        let t_norm = strip_local_mdns_suffix(t);
        if !is_local_host_label(t, &hostname)
            && !fleet_endpoints.iter().any(|(h, _)| {
                h.eq_ignore_ascii_case(t) || strip_local_mdns_suffix(h).eq_ignore_ascii_case(t_norm)
            })
            && let Ok(sock) = fleet_socket_path(t)
            && sock.exists()
        {
            fleet_endpoints.push((t.to_owned(), vec![RexEndpoint::Unix(sock)]));
        }
    }

    let candidates = build_beam_endpoint_candidates_from_endpoints(
        target_arg,
        default_local_beam_endpoint(),
        fleet_endpoints,
        &hostname,
    )?;
    ensure!(
        !candidates.is_empty(),
        "no local, tunnel, or tailnet Rex server endpoints found (checked {} and rex hosts)",
        fleet_dir().display()
    );

    let mut fallback_non_app: Option<DiscoveredBridge> = None;
    let mut chosen: Option<DiscoveredBridge> = None;
    let mut seen_endpoints: HashSet<String> = HashSet::new();

    for cand in &candidates {
        let ep_key = cand.endpoint.display_str();
        if !seen_endpoints.insert(ep_key) {
            continue;
        }
        if let Some(hit) = find_focus_bridge_on_endpoint(cand, target_arg, &hostname).await {
            if hit.is_app_bridge {
                chosen = Some(hit);
                break;
            }
            if fallback_non_app.is_none() {
                fallback_non_app = Some(hit);
            }
        }
    }

    let bridge = chosen.or(fallback_non_app).ok_or_else(|| {
        match target_arg.map(str::trim).filter(|s| !s.is_empty()) {
            Some(t) => anyhow::anyhow!(
                "no connected desktop bridge exposing client.niri.focus found for target {t:?}"
            ),
            None => anyhow::anyhow!(
                "no connected desktop bridge exposing client.niri.focus found on local or fleet Rex servers"
            ),
        }
    })?;

    let origin_host =
        resolve_beam_origin_host(host_arg, &hostname, bridge.candidate.is_local_server)?;
    let same_server = should_attach_perform_session_id(&origin_host, &hostname, &bridge.candidate);

    let mut client = connect_control(
        &bridge.candidate.endpoint,
        ClientKind::Cli,
        "rex-niri-beam",
        BEAM_CONNECT_TIMEOUT,
    )
    .await
    .with_context(|| {
        format!(
            "failed to connect to Rex server {}",
            bridge.candidate.endpoint.display_str()
        )
    })?;

    let mut resolved_session = session;
    if !resolved_session.starts_with("session:") {
        if same_server {
            if let Ok(Ok(listed)) =
                tokio::time::timeout(BEAM_CONNECT_TIMEOUT, client.call(session::List::new())).await
                && let Some(found) = listed
                    .sessions
                    .iter()
                    .find(|s| s.session_id == resolved_session)
                    .or_else(|| {
                        listed
                            .sessions
                            .iter()
                            .find(|s| s.session_id.ends_with(&resolved_session))
                    })
                    .or_else(|| listed.sessions.iter().find(|s| s.label == resolved_session))
                    .or_else(|| {
                        listed
                            .sessions
                            .iter()
                            .find(|s| s.label.eq_ignore_ascii_case(&resolved_session))
                    })
            {
                resolved_session = found.session_id.clone();
            }
        } else if let Ok((origin_ep, _)) =
            resolve_attach_endpoint_async(None, Some(&origin_host)).await
            && let Some(found) = quick_resolve_session(&origin_ep, &resolved_session).await
        {
            resolved_session = found.session_id;
        }
    }

    let mut req = client::Perform::new(&bridge.client_id, "client.niri.focus")
        .origin("cli")
        .args(json!({
            "host": origin_host,
            "session": resolved_session,
        }));
    if same_server && resolved_session.starts_with("session:") {
        req = req.session_id(&resolved_session);
    }
    let perform_res = tokio::time::timeout(BEAM_CALL_TIMEOUT, client.call(req)).await;
    let _ = tokio::time::timeout(Duration::from_millis(150), client.close()).await;

    let resp = match perform_res {
        Ok(Ok(r)) => r,
        Ok(Err(err)) => bail!("client.niri.focus failed: {err}"),
        Err(_) => bail!("client.niri.focus timed out"),
    };

    Ok(BeamResult {
        status: "beamed".to_owned(),
        host: origin_host,
        session: resolved_session,
        target_host: bridge.target_display_label,
        client_id: bridge.client_id,
        performed_by: resp.performed_by,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use futures_util::{SinkExt, StreamExt};
    use serde_json::Value;
    use tokio_tungstenite::tungstenite::Message;

    fn mk_client(
        id: &str,
        kind: Option<&str>,
        name: Option<&str>,
        label: Option<&str>,
        lost: bool,
    ) -> client::Client {
        client::Client {
            client_id: id.to_owned(),
            info: Some(client::Info {
                kind: kind.map(str::to_owned),
                platform: None,
                name: name.map(str::to_owned),
                version: None,
                label: label.map(str::to_owned),
            }),
            principal: client::Principal::default(),
            connected_at: "2026-12-07T00:00:00Z".to_owned(),
            connection_state: lost.then(|| "lost".to_owned()),
            connection_lost_at: None,
            session_ids: Vec::new(),
        }
    }

    #[test]
    fn resolves_beam_session_and_origin_host() {
        assert_eq!(
            resolve_beam_session(Some("  dev  "), Some("session:env")).unwrap(),
            "dev"
        );
        assert_eq!(
            resolve_beam_session(None, Some("session:01a2")).unwrap(),
            "session:01a2"
        );
        assert!(resolve_beam_session(None, None).is_err());
        assert!(resolve_beam_session(None, Some("   ")).is_err());
        assert!(resolve_beam_session(Some("-bad"), None).is_err());

        assert_eq!(
            resolve_beam_origin_host(None, "britton-desktop", true).unwrap(),
            "local"
        );
        assert_eq!(
            resolve_beam_origin_host(None, "britton-desktop", false).unwrap(),
            "britton-desktop"
        );
        assert_eq!(
            resolve_beam_origin_host(Some("aspen1"), "britton-desktop", false).unwrap(),
            "aspen1"
        );
        assert!(resolve_beam_origin_host(Some("../evil"), "britton-desktop", true).is_err());
    }

    #[test]
    fn builds_endpoint_candidates_and_ranks_bridge_clients() {
        let local_ep = RexEndpoint::Unix(PathBuf::from("/run/user/1000/rex/server.sock"));
        let fleet = vec![
            (
                "aspen1".to_owned(),
                PathBuf::from("/run/user/1000/rex-fleet/aspen1.sock"),
            ),
            (
                "aspen3".to_owned(),
                PathBuf::from("/run/user/1000/rex-fleet/aspen3.sock"),
            ),
        ];

        let all = build_beam_endpoint_candidates(
            None,
            Some(local_ep.clone()),
            fleet.clone(),
            "britton-desktop",
        )
        .unwrap();
        assert_eq!(all.len(), 3);
        assert!(all[0].is_local_server);
        assert_eq!(all[1].host_label, "aspen1");
        assert_eq!(all[2].host_label, "aspen3");

        let targeted = build_beam_endpoint_candidates(
            Some("aspen3"),
            Some(local_ep),
            fleet,
            "britton-desktop",
        )
        .unwrap();
        assert_eq!(targeted.len(), 2);
        assert!(targeted[0].is_local_server);
        assert_eq!(targeted[1].host_label, "aspen3");

        let clients = vec![
            mk_client(
                "c-lost",
                Some("app"),
                Some("rex-niri"),
                Some("aspen3"),
                true,
            ),
            mk_client(
                "c-attach",
                Some("cli"),
                Some("rex-attach"),
                Some("aspen3"),
                false,
            ),
            mk_client("c-self", Some("cli"), Some("rex-niri-beam"), None, false),
            mk_client(
                "c-rhubarb",
                Some("app"),
                Some("Rhubarb"),
                Some("pixel"),
                false,
            ),
            mk_client(
                "c-chompy",
                Some("app"),
                Some("Chompy"),
                Some("aspen3"),
                false,
            ),
            mk_client(
                "c-other-desktop-app",
                Some("app"),
                Some("RexDesktop"),
                Some("britton-air"),
                false,
            ),
            mk_client(
                "c-daemon",
                Some("app"),
                Some("rex-niri"),
                Some("aspen3"),
                false,
            ),
        ];
        let ranked = rank_bridge_clients(&clients, Some("aspen3"), Some("c-self"), false);
        assert_eq!(ranked[0].0, "c-daemon");
        assert!(ranked[0].1);
        // Rhubarb and Chompy are excluded even when Chompy carries a matching target label.
        assert_eq!(
            ranked
                .iter()
                .map(|(id, _, _)| id.as_str())
                .collect::<Vec<_>>(),
            vec!["c-daemon", "c-other-desktop-app", "c-attach"]
        );

        // Strict target filtering excludes non-matching labels on local relay server.
        let strict = rank_bridge_clients(&clients, Some("aspen3"), Some("c-self"), true);
        assert_eq!(
            strict
                .iter()
                .map(|(id, _, _)| id.as_str())
                .collect::<Vec<_>>(),
            vec!["c-daemon", "c-attach"]
        );
    }

    #[test]
    fn filters_mobile_clients_handles_britton_air_and_tailnet_candidates() {
        let mut android_app =
            mk_client("c-android", Some("app"), Some("Rex"), Some("aspen3"), false);
        android_app.info.as_mut().unwrap().platform = Some("android".to_owned());
        let mut ios_app = mk_client(
            "c-ios",
            Some("app"),
            Some("Rex"),
            Some("britton-air"),
            false,
        );
        ios_app.info.as_mut().unwrap().platform = Some("ios".to_owned());
        let rhubarb = mk_client(
            "c-rhubarb",
            Some("app"),
            Some("Rhubarb"),
            Some("aspen3"),
            false,
        );
        let chompy = mk_client(
            "c-chompy",
            Some("app"),
            Some("Chompy"),
            Some("britton-air"),
            false,
        );
        let air_daemon = mk_client(
            "c-air-daemon",
            Some("app"),
            Some("rex-niri"),
            Some("britton-air.local"),
            false,
        );

        assert!(is_non_desktop_mobile_client(&android_app));
        assert!(is_non_desktop_mobile_client(&ios_app));
        assert!(is_non_desktop_mobile_client(&rhubarb));
        assert!(is_non_desktop_mobile_client(&chompy));
        assert!(!is_non_desktop_mobile_client(&air_daemon));

        // Explicit negative guards for desktop/CLI clients even if platform metadata is unusual.
        assert!(!is_non_desktop_mobile_client_info(
            Some("app"),
            Some("rex-niri"),
            Some("linux")
        ));
        assert!(!is_non_desktop_mobile_client_info(
            Some("cli"),
            Some("rex-attach"),
            Some("linux")
        ));
        assert!(!is_non_desktop_mobile_client_info(
            Some("cli"),
            Some("rex"),
            Some("android")
        ));
        assert!(!is_non_desktop_mobile_client_info(
            None,
            Some("rex"),
            Some("linux")
        ));
        assert!(is_non_desktop_mobile_client_info(
            Some("app"),
            Some("Chompy"),
            Some("android")
        ));
        assert!(is_non_desktop_mobile_client_info(
            Some("app"),
            Some("Rhubarb"),
            None
        ));
        assert!(is_non_desktop_mobile_client_info(
            Some("app"),
            Some("RexMobile"),
            Some("ipados")
        ));

        let clients = vec![android_app, ios_app, rhubarb, chompy, air_daemon];
        // Targeting `britton-air` strictly matches `britton-air.local` while excluding all mobile clients.
        let ranked = rank_bridge_clients(&clients, Some("britton-air"), None, true);
        assert_eq!(ranked.len(), 1);
        assert_eq!(ranked[0].0, "c-air-daemon");

        // Origin host strips macOS `.local` suffix.
        assert_eq!(
            resolve_beam_origin_host(None, "britton-air.local", false).unwrap(),
            "britton-air"
        );

        // Tailnet https:// endpoints work without any SSH tunnel sockets.
        let fleet_eps = vec![
            (
                "aspen3".to_owned(),
                vec![RexEndpoint::parse("https://aspen3-1.bison-tailor.ts.net:7443").unwrap()],
            ),
            (
                "britton-air".to_owned(),
                vec![
                    RexEndpoint::parse("https://brittonrs-macbook-air.bison-tailor.ts.net:7443")
                        .unwrap(),
                ],
            ),
        ];
        let to_air = build_beam_endpoint_candidates_from_endpoints(
            Some("britton-air"),
            Some(RexEndpoint::Unix(PathBuf::from(
                "/run/user/1555/rex/server.sock",
            ))),
            fleet_eps.clone(),
            "britton-desktop",
        )
        .unwrap();
        assert_eq!(to_air.len(), 2);
        assert!(to_air[0].is_local_server);
        assert_eq!(to_air[1].host_label, "britton-air");
        assert_eq!(
            to_air[1].endpoint.display_str(),
            "wss://brittonrs-macbook-air.bison-tailor.ts.net:7443/"
        );

        // Cross-server beam (`britton-desktop` -> `aspen3` or `britton-air`) must not attach foreign session_id.
        assert!(!should_attach_perform_session_id(
            "britton-desktop",
            "britton-desktop",
            &to_air[1]
        ));
        assert!(should_attach_perform_session_id(
            "local",
            "britton-desktop",
            &to_air[0]
        ));
        assert!(should_attach_perform_session_id(
            "britton-air",
            "britton-desktop",
            &to_air[1]
        ));
    }

    #[tokio::test]
    async fn finds_bridge_and_calls_client_perform_niri_focus() {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let (seen_tx, seen_rx) = tokio::sync::oneshot::channel::<Value>();

        let srv = tokio::spawn(async move {
            let mut seen_tx = Some(seen_tx);
            for _ in 0..2 {
                let (stream, _) = listener.accept().await.unwrap();
                let mut ws = tokio_tungstenite::accept_hdr_async(
                    stream,
                    |req: &tokio_tungstenite::tungstenite::handshake::server::Request,
                     mut resp: tokio_tungstenite::tungstenite::handshake::server::Response| {
                        let proto = req.headers().get("Sec-WebSocket-Protocol").unwrap().clone();
                        resp.headers_mut().insert("Sec-WebSocket-Protocol", proto);
                        Ok(resp)
                    },
                )
                .await
                .unwrap();

                let _hello = ws.next().await.unwrap().unwrap();
                ws.send(Message::text(
                    json!({
                        "type": "welcome",
                        "protocol": "rex.control.v1",
                        "limits": { "max_message_bytes": 1048576 },
                        "client": { "id": "client:caller", "reconnect_token": "tok" },
                        "api_revision": 31,
                        "api_server_revision": 31
                    })
                    .to_string(),
                ))
                .await
                .unwrap();

                while let Some(Ok(Message::Text(txt))) = ws.next().await {
                    let req: Value = serde_json::from_str(txt.as_str()).unwrap();
                    let id = req["id"].as_str().unwrap().to_owned();
                    match req["method"].as_str().unwrap_or("") {
                        "client.list" => {
                            ws.send(Message::text(
                                json!({
                                    "type": "response",
                                    "id": id,
                                    "seq": 1,
                                    "payload": {
                                        "clients": [
                                            {
                                                "client_id": "client:rhubarb",
                                                "info": { "kind": "app", "name": "Rhubarb" },
                                                "principal": { "kind": "peer", "transport": "unix", "display": "uid 1000" },
                                                "connected_at": "2026-12-07T00:00:00Z"
                                            },
                                            {
                                                "client_id": "client:aspen3-daemon",
                                                "info": { "kind": "app", "name": "rex-niri", "label": "aspen3" },
                                                "principal": { "kind": "peer", "transport": "unix", "display": "uid 1000" },
                                                "connected_at": "2026-12-07T00:00:00Z"
                                            }
                                        ]
                                    }
                                })
                                .to_string(),
                            ))
                            .await
                            .unwrap();
                        }
                        "client.inspect" => {
                            let cid = req["payload"]["client_id"].as_str().unwrap();
                            let actions = if cid == "client:aspen3-daemon" {
                                json!([{ "name": "client.niri.focus", "kind": "client" }])
                            } else {
                                json!([])
                            };
                            ws.send(Message::text(
                                json!({
                                    "type": "response",
                                    "id": id,
                                    "seq": 2,
                                    "payload": {
                                        "client": {
                                            "client_id": cid,
                                            "info": { "kind": "app", "name": "rex-niri", "label": "aspen3" },
                                            "principal": { "kind": "peer", "transport": "unix", "display": "uid 1000" },
                                            "connected_at": "2026-12-07T00:00:00Z"
                                        },
                                        "actions": actions
                                    }
                                })
                                .to_string(),
                            ))
                            .await
                            .unwrap();
                        }
                        "client.perform" => {
                            if let Some(tx) = seen_tx.take() {
                                let _ = tx.send(req["payload"].clone());
                            }
                            ws.send(Message::text(
                                json!({
                                    "type": "response",
                                    "id": id,
                                    "seq": 3,
                                    "payload": {
                                        "performed_by": "client:aspen3-daemon"
                                    }
                                })
                                .to_string(),
                            ))
                            .await
                            .unwrap();
                        }
                        _ => {}
                    }
                }
            }
        });

        let cand = BeamEndpointCandidate {
            host_label: "aspen3".to_owned(),
            is_local_server: false,
            endpoint: RexEndpoint::parse(&format!("ws://{addr}")).unwrap(),
        };
        let bridge = find_focus_bridge_on_endpoint(&cand, Some("aspen3"), "pixel")
            .await
            .unwrap();
        assert_eq!(bridge.client_id, "client:aspen3-daemon");
        assert!(bridge.is_app_bridge);

        let mut client = connect_control(
            &cand.endpoint,
            ClientKind::Cli,
            "rex-niri-beam",
            Duration::from_secs(2),
        )
        .await
        .unwrap();
        let resp = client
            .call(
                client::Perform::new(&bridge.client_id, "client.niri.focus")
                    .origin("cli")
                    .session_id("session:123")
                    .args(json!({ "host": "britton-desktop", "session": "session:123" })),
            )
            .await
            .unwrap();
        assert_eq!(resp.performed_by, "client:aspen3-daemon");
        let _ = client.close().await;

        let performed = seen_rx.await.unwrap();
        assert_eq!(performed["action"], "client.niri.focus");
        assert_eq!(performed["args"]["host"], "britton-desktop");
        assert_eq!(performed["args"]["session"], "session:123");
        srv.await.unwrap();
    }

    #[tokio::test]
    async fn find_focus_bridge_never_picks_rhubarb_or_chompy_and_matches_britton_air() {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();

        let srv = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let mut ws = tokio_tungstenite::accept_hdr_async(
                stream,
                |req: &tokio_tungstenite::tungstenite::handshake::server::Request,
                 mut resp: tokio_tungstenite::tungstenite::handshake::server::Response| {
                    let proto = req.headers().get("Sec-WebSocket-Protocol").unwrap().clone();
                    resp.headers_mut().insert("Sec-WebSocket-Protocol", proto);
                    Ok(resp)
                },
            )
            .await
            .unwrap();

            let _hello = ws.next().await.unwrap().unwrap();
            ws.send(Message::text(
                json!({
                    "type": "welcome",
                    "protocol": "rex.control.v1",
                    "limits": { "max_message_bytes": 1048576 },
                    "client": { "id": "client:caller", "reconnect_token": "tok" },
                    "api_revision": 31,
                    "api_server_revision": 31
                })
                .to_string(),
            ))
            .await
            .unwrap();

            while let Some(Ok(Message::Text(txt))) = ws.next().await {
                let req: Value = serde_json::from_str(txt.as_str()).unwrap();
                let id = req["id"].as_str().unwrap().to_owned();
                match req["method"].as_str().unwrap_or("") {
                    "client.list" => {
                        ws.send(Message::text(
                            json!({
                                "type": "response",
                                "id": id,
                                "seq": 1,
                                "payload": {
                                    "clients": [
                                        {
                                            "client_id": "client:chompy",
                                            "info": { "kind": "app", "name": "Chompy", "label": "britton-air" },
                                            "principal": { "kind": "peer", "transport": "unix", "display": "uid 501" },
                                            "connected_at": "2026-12-08T00:00:00Z"
                                        },
                                        {
                                            "client_id": "client:rhubarb",
                                            "info": { "kind": "app", "name": "Rhubarb", "platform": "android", "label": "britton-air" },
                                            "principal": { "kind": "peer", "transport": "unix", "display": "uid 501" },
                                            "connected_at": "2026-12-08T00:00:00Z"
                                        },
                                        {
                                            "client_id": "client:air-daemon",
                                            "info": { "kind": "app", "name": "rex-niri", "label": "britton-air.local" },
                                            "principal": { "kind": "peer", "transport": "unix", "display": "uid 501" },
                                            "connected_at": "2026-12-08T00:00:00Z"
                                        }
                                    ]
                                }
                            })
                            .to_string(),
                        ))
                        .await
                        .unwrap();
                    }
                    "client.inspect" => {
                        let cid = req["payload"]["client_id"].as_str().unwrap();
                        assert_ne!(
                            cid, "client:chompy",
                            "Chompy must never be inspected as a desktop bridge"
                        );
                        assert_ne!(
                            cid, "client:rhubarb",
                            "Rhubarb must never be inspected as a desktop bridge"
                        );
                        ws.send(Message::text(
                            json!({
                                "type": "response",
                                "id": id,
                                "seq": 2,
                                "payload": {
                                    "client": {
                                        "client_id": cid,
                                        "info": { "kind": "app", "name": "rex-niri", "label": "britton-air.local" },
                                        "principal": { "kind": "peer", "transport": "unix", "display": "uid 501" },
                                        "connected_at": "2026-12-08T00:00:00Z"
                                    },
                                    "actions": [{ "name": "client.niri.focus", "kind": "client" }]
                                }
                            })
                            .to_string(),
                        ))
                        .await
                        .unwrap();
                    }
                    _ => {}
                }
            }
        });

        let cand = BeamEndpointCandidate {
            host_label: "britton-air".to_owned(),
            is_local_server: false,
            endpoint: RexEndpoint::parse(&format!("ws://{addr}")).unwrap(),
        };
        let bridge = find_focus_bridge_on_endpoint(&cand, Some("britton-air"), "britton-desktop")
            .await
            .unwrap();
        assert_eq!(bridge.client_id, "client:air-daemon");
        assert_eq!(bridge.target_display_label, "britton-air");
        assert!(bridge.is_app_bridge);
        srv.await.unwrap();
    }
}
