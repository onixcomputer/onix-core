//! Wire compatibility for the snapshot 2714 catalog.
use rexrs::api::{
    session::{Create, NewBlock, NewLayer, NewSplit, NewWindow},
    terminal::ProgramResumeRecordsResponse,
};
use serde::{Serialize, de::DeserializeOwned};
use serde_json::{Value, json};

fn check_creation<T: DeserializeOwned + Serialize>(mut payload: Value) {
    let old: T = serde_json::from_value(payload.clone()).unwrap();
    assert!(
        serde_json::to_value(old)
            .unwrap()
            .get("idempotency_key")
            .is_none()
    );
    payload["idempotency_key"] = json!("test-key");
    let new: T = serde_json::from_value(payload).unwrap();
    assert_eq!(
        serde_json::to_value(new).unwrap()["idempotency_key"],
        "test-key"
    );
}

#[test]
fn creation_keys_are_optional_strings_on_all_five_requests() {
    let flavor = "com.superlogical.terminal.shell";
    let layout = json!({"block": {"flavor": flavor}});
    check_creation::<Create>(json!({}));
    check_creation::<NewBlock>(json!({"session_id": "s", "flavor": flavor}));
    check_creation::<NewWindow>(json!({"session_id": "s", "layout": layout}));
    check_creation::<NewLayer>(json!({
        "session_id": "s", "bounds": {"x": 0.2, "y": 0.2, "w": 0.5, "h": 0.5}, "layout": layout
    }));
    check_creation::<NewSplit>(json!({
        "session_id": "s", "direction": "horizontal", "side": "after", "layout": layout
    }));
}

#[test]
fn resume_source_and_reported_command_round_trip_when_present() {
    let mut record = json!({
        "owner": {"pid": 42, "name": "demo"},
        "reported_at": "2026-11-28T15:01:59Z",
        "program": "demo",
        "command": ["demo"],
    });
    let legacy = json!({"records": [record]});
    let decoded: ProgramResumeRecordsResponse = serde_json::from_value(legacy.clone()).unwrap();
    assert_eq!(serde_json::to_value(decoded).unwrap(), legacy);

    record["source"] = json!("detected");
    record["untrusted_reason"] = json!("extra_argument");
    let mut report = record.clone();
    report.as_object_mut().unwrap().remove("source");
    report["reported_command"] = json!(["demo", "test-argument"]);
    let current = json!({"records": [record, report]});
    let decoded: ProgramResumeRecordsResponse = serde_json::from_value(current.clone()).unwrap();
    assert_eq!(serde_json::to_value(decoded).unwrap(), current);
}
