//! Optional additions in the snapshot 2870 catalog.
use rexrs::api::{
    server::StatusResponse, session::ServerStatus, terminal::ProgramResumeRecordsResponse,
    tunnel::InfoResponse,
};
use serde::{Serialize, de::DeserializeOwned};
use serde_json::{Value, json};

fn round_trip<T: DeserializeOwned + Serialize>(value: Value) {
    let decoded = serde_json::from_value::<T>(value.clone()).unwrap();
    assert_eq!(serde_json::to_value(decoded).unwrap(), value);
}

#[test]
fn pairing_status_is_optional_on_status_and_bootstrap() {
    let mut status = json!({
        "pid": 42,
        "instance_id": "fixture",
        "host_id": "fixture-host",
        "started_at": "2026-12-01T21:29:44Z",
        "exit_empty": false,
        "session_count": 0,
        "config": {"generation": 1, "hash": ""},
    });
    round_trip::<StatusResponse>(status.clone());
    round_trip::<ServerStatus>(status.clone());
    status["pairing"] = json!({"state": "off"});
    round_trip::<StatusResponse>(status.clone());
    round_trip::<ServerStatus>(status);
}

#[test]
fn tunnel_info_can_describe_tcp_unix_and_session_agents() {
    for info in [
        json!({"flavor": "listen", "address": "127.0.0.1:9000", "connections": 0}),
        json!({"flavor": "dial", "target": "/home/test/a.sock",
               "requested_path": "~/a.sock", "connections": 0}),
        json!({"flavor": "listen", "address": "/tmp/rex/agent.sock",
               "ssh_agent": true, "connections": 0}),
    ] {
        round_trip::<InfoResponse>(info);
    }
}

#[test]
fn program_resume_environment_is_optional_on_the_full_wire_record() {
    let mut record = json!({
        "owner": {"pid": 42, "name": "demo"},
        "reported_at": "2026-12-01T21:29:44Z",
        "program": "demo",
        "trusted": true,
        "rule": "demo",
        "command": ["demo"],
    });
    round_trip::<ProgramResumeRecordsResponse>(json!({"records": [record]}));
    record["env"] = json!(["RESUME_SYNTHETIC=fixture"]);
    round_trip::<ProgramResumeRecordsResponse>(json!({"records": [record]}));
}
