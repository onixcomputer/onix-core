//! Battery- and Kiln-aware intent placement (`rex-niri place [--need <CAP>]`).

use std::collections::{HashMap, HashSet};
use std::time::Duration;

use serde::{Deserialize, Serialize};
use serde_json::Value;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;
use url::Url;

use crate::endpoint::local_hostname;
use crate::status::{FleetStatus, HostStatus};
use crate::validate::is_local_host_label;

const KILN_CONSULT_TIMEOUT: Duration = Duration::from_millis(400);

/// Evaluated candidate host for intent placement.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PlacementCandidate {
    pub host: String,
    pub reachable: bool,
    pub local: bool,
    pub matched_capability: bool,
    pub reason: String,
}

/// Output contract for `rex-niri place [--need <CAP>] [--json]`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PlacementDecision {
    pub recommended_host: String,
    pub reason: String,
    pub on_battery: bool,
    pub need: String,
    pub candidates: Vec<PlacementCandidate>,
}

/// Pure helper evaluating whether Linux `/sys/class/power_supply/*/status` strings indicate battery discharge.
pub fn parse_linux_power_supply_statuses(statuses: &[&str]) -> bool {
    statuses
        .iter()
        .any(|s| s.trim().eq_ignore_ascii_case("Discharging"))
}

/// Pure helper evaluating `pmset -g batt` output on macOS.
pub fn parse_pmset_on_battery(stdout: &str) -> bool {
    stdout.contains("Battery Power")
}

/// Detects whether the local machine is currently running on battery power.
pub async fn detect_on_battery() -> bool {
    #[cfg(target_os = "linux")]
    {
        let mut statuses = Vec::new();
        if let Ok(entries) = std::fs::read_dir("/sys/class/power_supply") {
            for entry in entries.flatten() {
                let p = entry.path();
                let name = p
                    .file_name()
                    .and_then(|n| n.to_str())
                    .unwrap_or_default()
                    .to_owned();
                let supply_type = std::fs::read_to_string(p.join("type")).unwrap_or_default();
                let is_battery =
                    supply_type.trim().eq_ignore_ascii_case("Battery") || name.starts_with("BAT");
                if !is_battery {
                    continue;
                }
                if let Ok(status) = std::fs::read_to_string(p.join("status")) {
                    statuses.push(status);
                }
            }
        }
        let refs: Vec<&str> = statuses.iter().map(String::as_str).collect();
        parse_linux_power_supply_statuses(&refs)
    }

    #[cfg(target_os = "macos")]
    {
        use std::process::Stdio;
        use tokio::process::Command;
        let Ok(Ok(output)) = tokio::time::timeout(
            Duration::from_millis(400),
            Command::new("pmset")
                .args(["-g", "batt"])
                .stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::null())
                .output(),
        )
        .await
        else {
            return false;
        };
        if !output.status.success() {
            return false;
        }
        parse_pmset_on_battery(&String::from_utf8_lossy(&output.stdout))
    }

    #[cfg(not(any(target_os = "linux", target_os = "macos")))]
    {
        false
    }
}

/// Built-in capability preference list, ordered by priority.
pub fn builtin_capability_hosts(need: &str, on_battery: bool) -> Vec<&'static str> {
    match need.trim().to_ascii_lowercase().as_str() {
        "p150" => vec!["britton-desktop"],
        "rocm" | "gpu" => vec!["aspen1", "aspen2"],
        "macos" | "mlx" => vec!["britton-air", "cproof-brittonr"],
        "fast-build" | "ram" => vec!["britton-desktop", "aspen1"],
        "local" => vec!["local"],
        "" | "auto" => {
            if on_battery {
                vec!["britton-desktop"]
            } else {
                vec!["local"]
            }
        }
        _ => Vec::new(),
    }
}

/// Parses Kiln's `/v1/placement/capabilities` JSON response into a capability -> hosts map.
pub fn parse_kiln_capabilities_json(body: &[u8]) -> HashMap<String, Vec<String>> {
    let mut map: HashMap<String, Vec<String>> = HashMap::new();
    let Ok(val) = serde_json::from_slice::<Value>(body) else {
        return map;
    };

    if let Some(obj) = val.get("capabilities").and_then(Value::as_object) {
        for (cap, hosts_val) in obj {
            if let Some(arr) = hosts_val.as_array() {
                let hosts: Vec<String> = arr
                    .iter()
                    .filter_map(Value::as_str)
                    .map(str::to_owned)
                    .collect();
                if !hosts.is_empty() {
                    map.insert(cap.to_ascii_lowercase(), hosts);
                }
            }
        }
    }

    if let Some(hosts_arr) = val.get("hosts").and_then(Value::as_array) {
        for item in hosts_arr {
            let Some(host_name) = item
                .get("name")
                .or_else(|| item.get("host"))
                .and_then(Value::as_str)
            else {
                continue;
            };
            if let Some(caps) = item.get("capabilities").and_then(Value::as_array) {
                for cap in caps.iter().filter_map(Value::as_str) {
                    map.entry(cap.to_ascii_lowercase())
                        .or_default()
                        .push(host_name.to_owned());
                }
            }
        }
    }

    map
}

/// Optionally queries `$KILN_FLEET_SERVER/v1/placement/capabilities` within a strict 400ms timeout.
async fn fetch_kiln_capabilities() -> HashMap<String, Vec<String>> {
    let Ok(raw) = std::env::var("KILN_FLEET_SERVER") else {
        return HashMap::new();
    };
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return HashMap::new();
    }
    let normalized = if trimmed.contains("://") {
        trimmed.to_owned()
    } else {
        format!("http://{trimmed}")
    };
    let Ok(url) = Url::parse(&normalized) else {
        return HashMap::new();
    };
    if url.scheme() != "http" {
        return HashMap::new();
    }
    let Some(host) = url.host_str().map(str::to_owned) else {
        return HashMap::new();
    };
    let port = url.port_or_known_default().unwrap_or(80);

    let res = tokio::time::timeout(KILN_CONSULT_TIMEOUT, async move {
        let mut stream = TcpStream::connect((host.as_str(), port)).await?;
        let req = format!(
            "GET /v1/placement/capabilities HTTP/1.1\r\nHost: {host}:{port}\r\nAccept: application/json\r\nConnection: close\r\n\r\n"
        );
        stream.write_all(req.as_bytes()).await?;
        stream.flush().await?;

        let mut buf = Vec::with_capacity(4096);
        let mut tmp = [0u8; 2048];
        while buf.len() < 64 * 1024 {
            let n = stream.read(&mut tmp).await?;
            if n == 0 {
                break;
            }
            buf.extend_from_slice(&tmp[..n]);
        }
        let body = if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
            &buf[pos + 4..]
        } else {
            return Ok::<_, anyhow::Error>(HashMap::new());
        };
        Ok(parse_kiln_capabilities_json(body))
    })
    .await;

    res.ok().and_then(Result::ok).unwrap_or_default()
}

fn find_fleet_host<'a>(
    fleet: &'a FleetStatus,
    candidate: &str,
    local_host: &str,
) -> Option<&'a HostStatus> {
    if is_local_host_label(candidate, local_host) {
        return fleet
            .hosts
            .iter()
            .find(|h| h.local || is_local_host_label(&h.name, local_host));
    }
    fleet
        .hosts
        .iter()
        .find(|h| h.name.eq_ignore_ascii_case(candidate))
}

/// Pure placement evaluation combining capability preferences, battery state, Kiln overrides, and live `FleetStatus`.
pub fn evaluate_placement(
    need: Option<&str>,
    on_battery: bool,
    fleet: &FleetStatus,
    kiln_caps: &HashMap<String, Vec<String>>,
    local_host: &str,
) -> PlacementDecision {
    let norm_need = need
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or("auto")
        .to_ascii_lowercase();

    let mut preferred: Vec<String> = Vec::new();
    if let Some(kiln_hosts) = kiln_caps.get(&norm_need) {
        for h in kiln_hosts {
            if !preferred.iter().any(|p| p.eq_ignore_ascii_case(h)) {
                preferred.push(h.clone());
            }
        }
    }
    for h in builtin_capability_hosts(&norm_need, on_battery) {
        if !preferred.iter().any(|p| p.eq_ignore_ascii_case(h)) {
            preferred.push(h.to_owned());
        }
    }
    if preferred.is_empty() {
        preferred.push(norm_need.clone());
    }

    let mut candidates = Vec::new();
    let mut seen_hosts = HashSet::new();
    let mut chosen: Option<(String, String)> = None;

    for cand in &preferred {
        if let Some(host_entry) = find_fleet_host(fleet, cand, local_host) {
            if !seen_hosts.insert(host_entry.name.clone()) {
                continue;
            }
            let reason = if host_entry.reachable {
                if norm_need == "auto" {
                    if on_battery {
                        "on battery: offloading to britton-desktop".to_owned()
                    } else {
                        "on AC power: running locally".to_owned()
                    }
                } else {
                    format!("matches capability '{norm_need}' and is reachable")
                }
            } else {
                format!("matches capability '{norm_need}' but is currently unreachable")
            };
            if chosen.is_none() && host_entry.reachable {
                chosen = Some((host_entry.name.clone(), reason.clone()));
            }
            candidates.push(PlacementCandidate {
                host: host_entry.name.clone(),
                reachable: host_entry.reachable,
                local: host_entry.local,
                matched_capability: true,
                reason,
            });
        } else {
            if !seen_hosts.insert(cand.clone()) {
                continue;
            }
            candidates.push(PlacementCandidate {
                host: cand.clone(),
                reachable: false,
                local: is_local_host_label(cand, local_host),
                matched_capability: true,
                reason: format!("preferred for '{norm_need}' but not in live fleet"),
            });
        }
    }

    // Add remaining reachable hosts as fallback candidates.
    for host_entry in &fleet.hosts {
        if !seen_hosts.insert(host_entry.name.clone()) {
            continue;
        }
        let reason = if host_entry.reachable {
            "reachable fallback host".to_owned()
        } else {
            "offline".to_owned()
        };
        if chosen.is_none() && host_entry.reachable && norm_need == "auto" {
            chosen = Some((
                host_entry.name.clone(),
                if on_battery {
                    "on battery: preferred offload unavailable, falling back to reachable host"
                        .to_owned()
                } else {
                    "reachable fallback host".to_owned()
                },
            ));
        }
        candidates.push(PlacementCandidate {
            host: host_entry.name.clone(),
            reachable: host_entry.reachable,
            local: host_entry.local,
            matched_capability: false,
            reason,
        });
    }

    let (recommended_host, reason) = match chosen {
        Some((h, r)) => (h, r),
        None => {
            if let Some(local_entry) = fleet.hosts.iter().find(|h| h.local && h.reachable) {
                (
                    local_entry.name.clone(),
                    format!("no reachable host for '{norm_need}'; falling back to local"),
                )
            } else {
                (
                    preferred
                        .first()
                        .cloned()
                        .unwrap_or_else(|| "local".to_owned()),
                    format!("no reachable hosts matched '{norm_need}'"),
                )
            }
        }
    };

    PlacementDecision {
        recommended_host,
        reason,
        on_battery,
        need: norm_need,
        candidates,
    }
}

/// Evaluates intent placement live (battery state + optional Kiln capabilities + `FleetStatus`).
pub async fn compute_placement(need: Option<&str>, fleet: &FleetStatus) -> PlacementDecision {
    let (on_battery, kiln_caps) = tokio::join!(detect_on_battery(), fetch_kiln_capabilities());
    let hostname = local_hostname();
    evaluate_placement(need, on_battery, fleet, &kiln_caps, &hostname)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_fleet(hosts: &[(&str, bool, bool)]) -> FleetStatus {
        FleetStatus {
            hosts: hosts
                .iter()
                .map(|(name, local, reachable)| HostStatus {
                    name: (*name).to_owned(),
                    host_id: None,
                    local: *local,
                    reachable: *reachable,
                    sessions: Vec::new(),
                })
                .collect(),
            total_hosts: hosts.len(),
            reachable_hosts: hosts.iter().filter(|(_, _, r)| *r).count(),
            total_sessions: 0,
            open_windows: 0,
            attention_count: 0,
            blocked: Vec::new(),
        }
    }

    #[test]
    fn battery_parsers_detect_discharge_and_ac() {
        assert!(parse_linux_power_supply_statuses(&["Discharging"]));
        assert!(!parse_linux_power_supply_statuses(&["Charging", "Full"]));
        assert!(parse_pmset_on_battery(
            "Now drawing from 'Battery Power'\n -InternalBattery-0 82%; discharging;"
        ));
        assert!(!parse_pmset_on_battery(
            "Now drawing from 'AC Power'\n -InternalBattery-0 100%; charged;"
        ));
    }

    #[test]
    fn placement_routes_capabilities_and_battery_offload() {
        let fleet = test_fleet(&[
            ("local", true, true),
            ("britton-desktop", false, true),
            ("aspen1", false, true),
            ("britton-air", false, true),
        ]);
        let empty_kiln = HashMap::new();

        // Auto on battery -> britton-desktop; on AC -> local
        let bat = evaluate_placement(None, true, &fleet, &empty_kiln, "aspen3");
        assert_eq!(bat.recommended_host, "britton-desktop");
        assert!(bat.on_battery);

        let ac = evaluate_placement(Some("auto"), false, &fleet, &empty_kiln, "aspen3");
        assert_eq!(ac.recommended_host, "local");
        assert!(!ac.on_battery);

        // Capability map
        assert_eq!(
            evaluate_placement(Some("p150"), false, &fleet, &empty_kiln, "aspen3").recommended_host,
            "britton-desktop"
        );
        assert_eq!(
            evaluate_placement(Some("rocm"), false, &fleet, &empty_kiln, "aspen3").recommended_host,
            "aspen1"
        );
        assert_eq!(
            evaluate_placement(Some("mlx"), false, &fleet, &empty_kiln, "aspen3").recommended_host,
            "britton-air"
        );

        // Local hostname match (running on britton-desktop itself requesting p150)
        let on_desktop = test_fleet(&[("local", true, true), ("aspen1", false, true)]);
        assert_eq!(
            evaluate_placement(
                Some("p150"),
                false,
                &on_desktop,
                &empty_kiln,
                "britton-desktop"
            )
            .recommended_host,
            "local"
        );
    }

    #[test]
    fn parses_kiln_capabilities_payload() {
        let body = br#"{"capabilities":{"p150":["britton-desktop"],"gpu":["aspen2","aspen1"]}}"#;
        let parsed = parse_kiln_capabilities_json(body);
        assert_eq!(parsed.get("p150").unwrap(), &vec!["britton-desktop"]);
        assert_eq!(parsed.get("gpu").unwrap(), &vec!["aspen2", "aspen1"]);
    }
}
