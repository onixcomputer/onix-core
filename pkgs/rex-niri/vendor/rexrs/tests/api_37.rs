//! API 32 through 37 additions in the Rex 1.0.2-preview.1 catalog.
use rexrs::api::{
    BlockMethod, block,
    server::{StatusResponse, TailscaleEnable},
    session::{self, ServerStatus},
    target::{CompleteResponse, ResolveResponse},
    terminal::{Area, Format, Input, InputResponse, Part},
};
use serde::{Serialize, de::DeserializeOwned};
use serde_json::{Value, json};

fn round_trip<T: DeserializeOwned + Serialize>(value: Value) {
    let decoded = serde_json::from_value::<T>(value.clone()).unwrap();
    assert_eq!(serde_json::to_value(decoded).unwrap(), value);
}

#[test]
fn generated_for_revision_37() {
    assert_eq!(rexrs::api::API_REVISION, 37);
}

#[test]
fn api_32_outbound_tailscale_is_optional_in_requests_and_status() {
    let enable = serde_json::to_value(TailscaleEnable::new(false)).unwrap();
    assert!(enable.get("outbound").is_none());
    let enable = serde_json::to_value(TailscaleEnable::new(false).outbound(true)).unwrap();
    assert_eq!(enable["outbound"], json!(true));

    let mut status = json!({
        "pid": 42,
        "instance_id": "fixture",
        "host_id": "fixture-host",
        "started_at": "2026-12-04T22:50:17Z",
        "exit_empty": false,
        "session_count": 0,
        "config": {"generation": 1, "hash": ""},
        "tailscale": {"state": "running", "allow_tailnet_members": false},
    });
    round_trip::<StatusResponse>(status.clone());
    round_trip::<ServerStatus>(status.clone());
    status["tailscale"]["outbound"] = json!(true);
    round_trip::<StatusResponse>(status.clone());
    round_trip::<ServerStatus>(status.clone());
    let decoded: StatusResponse = serde_json::from_value(status).unwrap();
    assert_eq!(decoded.tailscale.unwrap().outbound, Some(true));
}

#[test]
fn api_33_closes_carry_undoable_for_secs_and_never_undoable() {
    let requests = [
        serde_json::to_value(
            block::Close::new("session:1")
                .block_id("block:1")
                .undoable_for_secs(60),
        )
        .unwrap(),
        serde_json::to_value(
            session::CloseWindow::new("session:1")
                .window_id("window:1")
                .undoable_for_secs(600),
        )
        .unwrap(),
        serde_json::to_value(session::Destroy::new("session:1").undoable_for_secs(90)).unwrap(),
    ];
    assert_eq!(requests[0]["undoable_for_secs"], json!(60));
    assert_eq!(requests[1]["undoable_for_secs"], json!(600));
    assert_eq!(requests[2]["undoable_for_secs"], json!(90));
    for request in requests {
        assert!(request.get("undoable").is_none(), "{request}");
    }
    // A revision 33 request never decodes the retired flag into a hold.
    let close: block::Close =
        serde_json::from_value(json!({"session_id": "session:1", "undoable": true})).unwrap();
    assert_eq!(close.undoable_for_secs, None);
}

#[test]
fn api_35_terminal_input_sends_parts_in_one_write() {
    assert_eq!(Input::NAME, "com.superlogical.terminal.input");
    let input = Input::new([
        Part::new().paste("fix the failing test"),
        Part::new().key("enter"),
        Part::new().text("\u{1b}[A"),
    ]);
    assert_eq!(
        serde_json::to_value(&input).unwrap(),
        json!({"parts": [{"paste": "fix the failing test"}, {"key": "enter"}, {"text": "\u{1b}[A"}]})
    );
    let reply: InputResponse = serde_json::from_value(json!({"bytes_written": 21})).unwrap();
    assert_eq!(reply.bytes_written, 21);
}

#[test]
fn api_36_layer_ids_are_optional_on_blocks_and_targets() {
    let placed = json!({
        "block_id": "block:1",
        "creator_name": "com.superlogical.terminal",
        "flavor": "com.superlogical.terminal.shell",
        "label": "shell",
        "host_id": "host",
        "placement": "placed",
        "window_id": "window:1",
        "layer_id": "layer:1",
    });
    let detached = json!({
        "block_id": "block:2",
        "creator_name": "com.superlogical.terminal",
        "label": "shell",
        "host_id": "host",
        "placement": "detached",
    });
    round_trip::<session::ListBlocksResponse>(json!({"blocks": [placed, detached]}));
    let listed: session::ListBlocksResponse =
        serde_json::from_value(json!({"blocks": [placed]})).unwrap();
    assert_eq!(listed.blocks[0].layer_id.as_deref(), Some("layer:1"));

    let candidate = json!({
        "kind": "block",
        "session_id": "session:1",
        "window_id": "window:1",
        "layer_id": "layer:1",
        "block_id": "block:1",
        "label": "man",
        "where": "window 2",
    });
    let resolved: ResolveResponse = serde_json::from_value(json!({
        "results": [{"query": "man", "status": "resolved", "target": candidate}]
    }))
    .unwrap();
    let target = resolved.results[0].target.as_ref().unwrap();
    assert_eq!(target.layer_id.as_deref(), Some("layer:1"));
    let completed: CompleteResponse = serde_json::from_value(json!({
        "completions": [{"value": "man", "form": "label", "target": candidate}]
    }))
    .unwrap();
    assert_eq!(
        completed.completions[0].target.layer_id.as_deref(),
        Some("layer:1")
    );
}

#[test]
fn api_37_format_area_takes_positions_or_cursor() {
    assert_eq!(Format::NAME, "com.superlogical.terminal.format");
    assert!(
        serde_json::to_value(Format::new())
            .unwrap()
            .get("area")
            .is_none()
    );
    let area = Area::new()
        .from(json!({"tag": "active", "x": 0, "y": 0}))
        .to(json!("cursor"));
    assert_eq!(
        serde_json::to_value(Format::new().area(area).trim(true)).unwrap(),
        json!({"area": {"from": {"tag": "active", "x": 0, "y": 0}, "to": "cursor"}, "trim": true})
    );
    let rectangle = Area::new()
        .from(json!({"tag": "active", "x": 0, "y": 0}))
        .to(json!({"tag": "active", "x": 39, "y": 23}))
        .rectangle(true);
    round_trip::<Format>(json!({"area": serde_json::to_value(rectangle).unwrap()}));
    round_trip::<Format>(json!({"area": {}}));
}
