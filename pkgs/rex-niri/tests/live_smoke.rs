//! Live integration test against a running local Rex server (run with `-- --ignored`).

use std::time::Duration;

use futures_util::StreamExt;
use rex_niri::endpoint::{RexEndpoint, connect_control, local_socket_path, open_data_stream};
use rex_niri::wire::{ApcParser, DATA_PROTOCOL, SnapshotSkipper, StreamPart};
use rexrs::ClientKind;
use rexrs::api::{BlockMethod, Layout, data, session, terminal};
use tokio_tungstenite::tungstenite::Message;

#[tokio::test]
#[ignore = "requires a live local Rex server at $XDG_RUNTIME_DIR/rex/server.sock"]
async fn live_disposable_session_format_data_handshake_and_detach() {
    let sock = local_socket_path();
    assert!(
        sock.exists(),
        "local Rex socket not found at {}",
        sock.display()
    );
    let endpoint = RexEndpoint::Unix(sock);

    let mut client = connect_control(
        &endpoint,
        ClientKind::Cli,
        "rex-niri-smoke",
        Duration::from_secs(5),
    )
    .await
    .expect("connect to local Rex");

    let label = format!("rex-niri-smoke-{}", std::process::id());
    let created = client
        .call(
            session::Create::new()
                .label(&label)
                .initial_windows([session::CreateInitialWindow::new().layout(Layout::shell())]),
        )
        .await
        .expect("session.create");
    let session_id = created.session_id.clone();
    let block_id = created.initial_windows[0].block_ids[0].clone();

    let test_result: anyhow::Result<()> = async {
        client.call(session::Attach::new(&session_id)).await?;

        // Test terminal.format(vt) with all extra_* flags.
        let fmt = client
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
                    .on(&session_id, &block_id),
            )
            .await?;
        assert!(!fmt.content.contains("GHOSTSNP"));

        // Open data stream and verify 0x81 Welcome + GHOSTSNP TLV skip + live write/output.
        let ticket = client
            .call(data::Connect::new(&session_id, &block_id, "terminal").subprotocol(DATA_PROTOCOL))
            .await?;
        let (mut data_ws, welcome) = open_data_stream(&endpoint, &ticket.ticket).await?;
        assert_ne!(welcome.nonce, 0);

        let mut skipper = SnapshotSkipper::new();
        let mut apc = ApcParser::new(welcome.nonce);
        let mut captured = Vec::new();

        // Trigger known output in the disposable shell.
        client
            .call(terminal::Write::new("printf 'REX_SMOKE_OK\\n'\n").on(&session_id, &block_id))
            .await?;

        let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
        while tokio::time::Instant::now() < deadline {
            match tokio::time::timeout(Duration::from_millis(500), data_ws.next()).await {
                Ok(Some(Ok(Message::Binary(bytes)))) => {
                    let post = if !skipper.is_finished() {
                        match skipper.push(&bytes)? {
                            Some(tail) => tail,
                            None => continue,
                        }
                    } else {
                        bytes.to_vec()
                    };
                    for part in apc.feed(&post)? {
                        if let StreamPart::Output(out) = part {
                            captured.extend_from_slice(&out);
                        }
                    }
                    let text = String::from_utf8_lossy(&captured);
                    if text.contains("REX_SMOKE_OK") {
                        assert!(!text.contains("GHOSTSNP"));
                        break;
                    }
                }
                Ok(Some(Ok(_))) => {}
                Ok(None) | Err(_) => continue,
                Ok(Some(Err(e))) => return Err(e.into()),
            }
        }
        assert!(
            String::from_utf8_lossy(&captured).contains("REX_SMOKE_OK"),
            "did not observe REX_SMOKE_OK on data stream"
        );

        // Verify clean detach leaves the session alive, then re-attach to destroy it cleanly.
        client.call(session::Detach::new(&session_id)).await?;
        let list = client.call(session::List::new()).await?;
        assert!(list.sessions.iter().any(|s| s.session_id == session_id));
        client.call(session::Attach::new(&session_id)).await?;
        Ok(())
    }
    .await;

    // Always destroy the disposable session (re-attach in case an earlier step detached).
    let _ = client.call(session::Attach::new(&session_id)).await;
    client
        .call(session::Destroy::new(&session_id))
        .await
        .expect("destroy disposable smoke session");
    let _ = client.close().await;
    test_result.unwrap();
}
