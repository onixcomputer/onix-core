//! Live integration test against a running local Rex server (run with `-- --ignored`).

use std::time::Duration;

use futures_util::StreamExt;
use rex_niri::endpoint::{
    RexEndpoint, connect_control, download_bytes_stream_to_file, local_socket_path,
    open_data_stream, upload_file_to_block,
};
use rex_niri::validate::generate_uuid_v4;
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

        // Verify OwnBlock / DisownBlock, Pwd, Ports, DownloadBegin + rex.data.bytes.v1, and ClipboardRead.
        client
            .call(session::OwnBlock::new(&session_id).block_ids([Some(block_id.clone())]))
            .await?;
        client
            .call(session::DisownBlock::new(&session_id).block_ids([Some(block_id.clone())]))
            .await?;

        let _pwd = client
            .call(terminal::Pwd::new().on(&session_id, &block_id))
            .await?;
        let ports = client
            .call(terminal::Ports::new().on(&session_id, &block_id))
            .await?;
        assert!(!ports.status.is_empty());

        // File download over rex.data.bytes.v1.
        let tmp_dir = tempfile::tempdir()?;
        let src_file = tmp_dir.path().join("sample.txt");
        std::fs::write(&src_file, b"REX_BYTES_SMOKE_PAYLOAD\n")?;
        let dl_uuid = generate_uuid_v4()?;
        let dl = client
            .call(
                terminal::DownloadBegin::new(
                    format!("download:{dl_uuid}"),
                    src_file.to_string_lossy().into_owned(),
                )
                .on(&session_id, &block_id),
            )
            .await?;
        let dl_ticket = dl.ticket.expect("download_begin ticket");
        let dst_file = tmp_dir.path().join("downloaded.txt");
        let written =
            download_bytes_stream_to_file(&endpoint, &dl_ticket, &dst_file, 1024 * 1024).await?;
        assert_eq!(written, b"REX_BYTES_SMOKE_PAYLOAD\n".len());
        assert_eq!(std::fs::read(&dst_file)?, b"REX_BYTES_SMOKE_PAYLOAD\n");

        // Verify OSC 7577 ProgramResumeRecords RPC works on the live block.
        let _resume_records = client
            .call(terminal::ProgramResumeRecords::new().on(&session_id, &block_id))
            .await?;

        // Two-way file upload over com.superlogical.terminal.upload_begin + rex.data.bytes.v1.
        let upload_src = tmp_dir.path().join("upload_sample.txt");
        let upload_payload = b"REX_UPLOAD_SMOKE_OK\n";
        std::fs::write(&upload_src, upload_payload)?;
        let sent =
            upload_file_to_block(&endpoint, &session_id, &block_id, &upload_src, 1024 * 1024)
                .await?;
        assert_eq!(sent, upload_payload.len());

        // Trigger OSC 52 clipboard write and read back via ClipboardRead.
        client
            .call(
                terminal::Write::new("printf '\\033]52;c;UkVYX0NMSVBfT0s=\\007'\n")
                    .on(&session_id, &block_id),
            )
            .await?;
        let mut clip_ok = false;
        let clip_deadline = tokio::time::Instant::now() + Duration::from_secs(4);
        while tokio::time::Instant::now() < clip_deadline {
            if let Ok(clip) = client
                .call(terminal::ClipboardRead::new().on(&session_id, &block_id))
                .await
                && clip.data == "REX_CLIP_OK"
            {
                clip_ok = true;
                break;
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        assert!(clip_ok, "did not observe REX_CLIP_OK via ClipboardRead");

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
