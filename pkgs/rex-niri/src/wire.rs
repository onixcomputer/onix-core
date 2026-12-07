//! Pure-Rust Rex data stream handshake, `GHOSTSNP` TLV snapshot skipper, and `rex1` APC parser.

use anyhow::{Context, Result, bail, ensure};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use serde_json::Value;

pub const DATA_PROTOCOL: &str = "rex.data.terminal.v1";
pub const BYTES_PROTOCOL: &str = "rex.data.bytes.v1";
pub const DATA_PATH: &str = "/api/data";
pub const GHOSTSNP_MAGIC: &[u8; 10] = b"GHOSTSNP\x01\x00";
pub const TLV_TAG_FINISH: u16 = 6;
const MAX_SNAPSHOT_BYTES: usize = 256 * 1024 * 1024;
const MAX_APC_BYTES: usize = 1024 * 1024;

/// Decoded `0x81` Welcome frame from `rex.data.terminal.v1`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DataWelcome {
    pub token: [u8; 16],
    pub retention_ms: u32,
    pub nonce: u64,
}

/// Builds the 17-byte binary data-stream HELLO payload (`[1] || raw_16B_ticket`).
pub fn encode_data_hello(ticket: &str) -> Result<Vec<u8>> {
    let decoded = URL_SAFE_NO_PAD
        .decode(ticket)
        .context("invalid base64url ticket")?;
    ensure!(
        decoded.len() == 16,
        "invalid data ticket length: expected 16 bytes, got {}",
        decoded.len()
    );
    let mut msg = Vec::with_capacity(17);
    msg.push(1);
    msg.extend_from_slice(&decoded);
    Ok(msg)
}

/// Decodes the 32-byte `0x81` WELCOME (or `0x82` REJECT) frame from `/api/data`.
pub fn decode_data_welcome(bytes: &[u8]) -> Result<DataWelcome> {
    if bytes.first() == Some(&0x82) {
        let reason = bytes.get(1).copied().unwrap_or(0);
        bail!("Rex rejected data handshake (reason 0x{reason:02x})");
    }
    ensure!(
        bytes.len() == 32 && bytes[0] == 0x81,
        "invalid data WELCOME frame (len={}, tag={:?})",
        bytes.len(),
        bytes.first()
    );
    let token: [u8; 16] = bytes[1..17].try_into()?;
    let retention_ms = u32::from_le_bytes(bytes[20..24].try_into()?);
    let nonce = u64::from_le_bytes(bytes[24..32].try_into()?);
    ensure!(nonce != 0, "invalid channel nonce (0)");
    Ok(DataWelcome {
        token,
        retention_ms,
        nonce,
    })
}

/// Pure-Rust `GHOSTSNP\x01\x00` TLV snapshot envelope skipper.
///
/// Consumes bytes from the start of a `rex.data.terminal.v1` stream up to and including
/// the `tag == 6` (`FINISH`) TLV record, returning any remaining post-snapshot VT bytes.
#[derive(Debug, Default)]
pub struct SnapshotSkipper {
    bytes: Vec<u8>,
    scan: usize,
    finished: bool,
}

impl SnapshotSkipper {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn reset(&mut self) {
        self.bytes.clear();
        self.scan = 0;
        self.finished = false;
    }

    pub fn is_finished(&self) -> bool {
        self.finished
    }

    /// Feeds incoming binary data bytes.
    ///
    /// Returns `Ok(None)` while more snapshot bytes are needed.
    /// Returns `Ok(Some(tail))` once `FINISH` (`tag == 6`) is reached, where `tail` contains
    /// all bytes immediately following the snapshot envelope.
    pub fn push(&mut self, chunk: &[u8]) -> Result<Option<Vec<u8>>> {
        if self.finished {
            return Ok(Some(chunk.to_vec()));
        }
        ensure!(
            self.bytes.len() + chunk.len() <= MAX_SNAPSHOT_BYTES,
            "snapshot exceeds 256 MiB"
        );
        self.bytes.extend_from_slice(chunk);

        if self.scan == 0 {
            if self.bytes.len() < GHOSTSNP_MAGIC.len() {
                return Ok(None);
            }
            ensure!(
                &self.bytes[..10] == GHOSTSNP_MAGIC,
                "unsupported Ghostty snapshot envelope header"
            );
            self.scan = GHOSTSNP_MAGIC.len();
        }

        while self.bytes.len() >= self.scan + 10 {
            let header = &self.bytes[self.scan..self.scan + 10];
            let tag = u16::from_le_bytes(header[0..2].try_into()?);
            let len = u32::from_le_bytes(header[2..6].try_into()?) as usize;
            // header[6..10] is CRC/reserved.
            ensure!(
                len <= MAX_SNAPSHOT_BYTES - self.scan - 10,
                "snapshot record exceeds size limit"
            );
            let end = self.scan + 10 + len;
            if end > self.bytes.len() {
                return Ok(None);
            }
            self.scan = end;
            if tag == TLV_TAG_FINISH {
                let tail = self.bytes[end..].to_vec();
                self.bytes.clear();
                self.finished = true;
                return Ok(Some(tail));
            }
        }

        Ok(None)
    }
}

/// Output segment produced by [`ApcParser`].
#[derive(Debug, Clone, PartialEq)]
pub enum StreamPart {
    Output(Vec<u8>),
    Metadata(Value),
}

/// Strips nonce-authenticated transport APCs (`\x1b_rex1;<nonce>;<json>\x1b\\`) across chunk boundaries.
#[derive(Debug)]
pub struct ApcParser {
    prefix: Vec<u8>,
    pending: Vec<u8>,
}

impl ApcParser {
    pub fn new(nonce: u64) -> Self {
        Self {
            prefix: format!("\x1b_rex1;{nonce};").into_bytes(),
            pending: Vec::new(),
        }
    }

    pub fn nonce_prefix(&self) -> &[u8] {
        &self.prefix
    }

    /// Feeds raw stream bytes and emits raw VT output segments separated by parsed metadata APCs.
    pub fn feed(&mut self, bytes: &[u8]) -> Result<Vec<StreamPart>> {
        let mut parts = Vec::new();
        let mut output = Vec::new();
        for &byte in bytes {
            self.pending.push(byte);
            loop {
                if self.pending.starts_with(&self.prefix) {
                    ensure!(self.pending.len() <= MAX_APC_BYTES, "Rex APC exceeds 1 MiB");
                    if self.pending.ends_with(b"\x1b\\") {
                        if !output.is_empty() {
                            parts.push(StreamPart::Output(std::mem::take(&mut output)));
                        }
                        let json_bytes = &self.pending[self.prefix.len()..self.pending.len() - 2];
                        let value: Value = serde_json::from_slice(json_bytes)
                            .context("invalid JSON inside Rex APC")?;
                        parts.push(StreamPart::Metadata(value));
                        self.pending.clear();
                    }
                    break;
                }
                if self.prefix.starts_with(&self.pending) {
                    break;
                }
                output.push(self.pending.remove(0));
            }
        }
        if !output.is_empty() {
            parts.push(StreamPart::Output(output));
        }
        Ok(parts)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn make_tlv(tag: u16, payload: &[u8]) -> Vec<u8> {
        let mut out = Vec::with_capacity(10 + payload.len());
        out.extend_from_slice(&tag.to_le_bytes());
        out.extend_from_slice(&(payload.len() as u32).to_le_bytes());
        out.extend_from_slice(&0u32.to_le_bytes());
        out.extend_from_slice(payload);
        out
    }

    #[test]
    fn handshake_encode_and_decode_roundtrip() {
        let raw_ticket = [0x11u8; 16];
        let encoded = URL_SAFE_NO_PAD.encode(raw_ticket);
        let hello = encode_data_hello(&encoded).unwrap();
        assert_eq!(hello.len(), 17);
        assert_eq!(hello[0], 1);
        assert_eq!(&hello[1..], &raw_ticket);

        let mut welcome = [0u8; 32];
        welcome[0] = 0x81;
        welcome[1..17].copy_from_slice(&[0x22u8; 16]);
        welcome[20..24].copy_from_slice(&30_000u32.to_le_bytes());
        welcome[24..32].copy_from_slice(&0xdead_beef_cafe_0001u64.to_le_bytes());

        let parsed = decode_data_welcome(&welcome).unwrap();
        assert_eq!(parsed.token, [0x22u8; 16]);
        assert_eq!(parsed.retention_ms, 30_000);
        assert_eq!(parsed.nonce, 0xdead_beef_cafe_0001);

        assert!(decode_data_welcome(&[0x82, 0x01]).is_err());
        welcome[24..32].copy_from_slice(&0u64.to_le_bytes());
        assert!(decode_data_welcome(&welcome).is_err());
    }

    #[test]
    fn snapshot_skipper_handles_arbitrary_fragmentation() {
        let mut stream = Vec::new();
        stream.extend_from_slice(GHOSTSNP_MAGIC);
        stream.extend_from_slice(&make_tlv(1, b"metadata-bytes"));
        stream.extend_from_slice(&make_tlv(2, &[0xaa; 512]));
        stream.extend_from_slice(&make_tlv(TLV_TAG_FINISH, b""));
        let tail = b"\x1b[32mhello live stream\x1b[0m";
        stream.extend_from_slice(tail);

        for chunk_size in [1, 3, 7, 10, 64, 512, stream.len()] {
            let mut skipper = SnapshotSkipper::new();
            let mut got_tail = None;
            for chunk in stream.chunks(chunk_size) {
                if let Some(t) = skipper.push(chunk).unwrap() {
                    got_tail.get_or_insert_with(Vec::new).extend_from_slice(&t);
                }
            }
            assert!(skipper.is_finished());
            assert_eq!(got_tail.unwrap(), tail);
        }
    }

    #[test]
    fn snapshot_skipper_rejects_bad_magic() {
        let mut skipper = SnapshotSkipper::new();
        assert!(skipper.push(b"BADHEADER!").is_err());
    }

    #[test]
    fn apc_parser_strips_matching_nonce_across_splits_and_ignores_forged_nonce() {
        let msg = b"before\x1b_rex1;12345;{\"type\":\"child_exited\",\"exit_code\":0}\x1b\\after";
        for split in 0..=msg.len() {
            let mut parser = ApcParser::new(12345);
            let mut parts = parser.feed(&msg[..split]).unwrap();
            parts.extend(parser.feed(&msg[split..]).unwrap());
            let out: Vec<u8> = parts
                .iter()
                .filter_map(|p| match p {
                    StreamPart::Output(b) => Some(b.as_slice()),
                    _ => None,
                })
                .flatten()
                .copied()
                .collect();
            assert_eq!(out, b"beforeafter");
            let meta: Vec<&Value> = parts
                .iter()
                .filter_map(|p| match p {
                    StreamPart::Metadata(v) => Some(v),
                    _ => None,
                })
                .collect();
            assert_eq!(meta.len(), 1);
            assert_eq!(meta[0]["type"], "child_exited");
            assert_eq!(meta[0]["exit_code"], 0);
        }

        // Forged nonce must not be parsed as metadata.
        let mut wrong = ApcParser::new(99999);
        assert_eq!(
            wrong.feed(msg).unwrap(),
            vec![StreamPart::Output(msg.to_vec())]
        );
    }
}
