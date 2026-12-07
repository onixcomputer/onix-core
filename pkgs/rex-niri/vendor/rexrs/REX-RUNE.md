# Rex Rune SDK patch

Vendored from `https://github.com/a10y/rexrs` at
`780be3f9f0455c758273e57199af30bdaa145cf1`. The upstream manifest declares
`MIT OR Apache-2.0`; that revision ships no license text files, so the standard
`LICENSE-MIT` and `LICENSE-APACHE` texts were added here.

Local changes:

- `codegen/help.json` and `version.json` capture Rex `1.0.2-preview.1`,
  commit `e4ea8225448e191c2a6bbff3a17cef3fc124c5f0`, API revision 37. Both
  are verbatim outputs of `rex api list --json` and `server.version` on a
  disposable server. `python3 codegen/generate.py`
  regenerates the committed types and example tests. The API additions since
  upstream are `session.bootstrap.data_tickets` (8), layer `state` and
  `session.set_layer_state` (9), the Tailscale `control_url` (10) and
  `terminal.upload_begin` (11), optional `listeners` in `server.status` and
  `session.bootstrap.server_status` (12), `terminal.download_begin` (13), and
  revisions 14 through 21: `com.superlogical.terminal.ports`,
  `com.superlogical.tunnel.info`, `client_prompt_requested` /
  `client_prompt_ended`, `event_dropped`, `focus_history.reverse`,
  `undoable` on `block.close` / `session.close_window` / `session.destroy`
  plus `client.undo_close`, and `tiled_zoomed_block_id` on `session::Window`.
  Revisions 22 through 24 add `session.transfer_window`, the filesystem
  block's upload and download methods, and `program_resume_records` with
  `program_resume_changed`. Revisions 25 through 27 add Program Resume
  `reported_command`, optional `idempotency_key` on the five session creation
  methods, and Program Resume `source`, respectively. The program resume
  schema documents `extra_argument` and `word_excepted` reasons. Revisions
  28 through 31 add Unix socket tunnels, session SSH-agent tunnels, local
  device pairing methods and optional status, and Program Resume `env`.
  Revisions 32 through 37 add optional Tailscale `outbound` on
  `server.tailscale.enable` and in the Tailscale status, replace the boolean
  `undoable` on `block.close`, `session.close_window` and `session.destroy`
  with `undoable_for_secs` (33; the server ignores `undoable` from then on),
  add no control API members for paired-server dialing (34), add
  `com.superlogical.terminal.input` (35), add `layer_id` to blocks from
  `session.list_blocks` and `session.describe_block` and to `target.resolve`
  and `target.complete` candidates (36), and add the optional `area` to
  `com.superlogical.terminal.format` (37). Events stay untyped `Value`s, so
  the API 36 `block_created` and `block_closed` members need no generated
  type.
  Rex Rune's metadata reader does not use the generated Program Resume response type.
  Because `com.superlogical.terminal.ports` shares its process object shape
  with `com.superlogical.terminal.process`, `generate.py` names that shared
  struct `terminal::PortsResponseProcess` instead of `terminal::Ancestor`
  (nothing in `rex-rune` references `Ancestor`). One generator change: an
  `anyOf` that allows a string as well as an object becomes `serde_json::Value`
  instead of the object alone, so `terminal::Area`'s `from` and `to` can be
  either `"cursor"` or a point (they were the only such members in the
  catalog). See `docs/server-api37.md`, `docs/server-api28.md`, `docs/server-api27.md`, `docs/server-api24.md`,
  `docs/server-api21.md`, `docs/server-api13.md` and `docs/server-preview14.md` in the client
  repository for the comparisons.
- `ClientBuilder::api_revisions(min..=max)` passes an explicit supported range
  to HELLO. The SDK default still advertises only its generated revision.
  Rex Rune advertises 0-37, validates WELCOME and keeps per-feature revision
  gates (stop server on 4, bundled bootstrap tickets on 8, uploads on 11, SSH
  setup on 12, floating layers and downloads on 13, and creation
  `idempotency_key` on 26 and later, `undoable` on 20 through 32 and
  `undoable_for_secs` on 33 and later).
- A focused negotiation test accompanies the builder change.
- Hand-written `tests/listeners.rs` covers the optional listener metadata in
  status and bootstrap, including omitted/null lists and unknown enum-like strings.
- Hand-written `tests/download.rs` covers API-13 request serialization, optional
  cache validators, ticket-bearing and not-modified responses, and required
  metadata.
- Hand-written `tests/zoom.rs`, `tests/undo.rs`, `tests/focus_history.rs` and
  `tests/ports.rs` cover API 14-21 types: `tiled_zoomed_block_id`
  absent/null/set on `session::Window`, optional `undoable_for_secs` (API 33's
  replacement for the `undoable` flags) and
  `client.undo_close` responses, minimal and full `focus_history.reverse`
  responses, and `com.superlogical.terminal.ports` responses with unknown
  `status` values and optional `pid`.
- `tests/snapshot_2714.rs` covers optional creation keys and Program Resume
  records with and without `source` and `reported_command`.
- `tests/snapshot_2870.rs` covers optional pairing status, tunnel info for
  TCP, Unix sockets and session SSH agents, and the optional Program Resume
  `env` field.
- `tests/api_37.rs` covers optional Tailscale `outbound`, `undoable_for_secs`
  on the three close requests (and that a retired `undoable` is not read as a
  hold), `terminal.input` parts and reply, `layer_id` on listed blocks and
  target candidates, and `format.area` with a point, `"cursor"` and a
  rectangle. `tests/undo.rs` uses `undoable_for_secs`.
- The generator preserves `attach_session_ids` as `Option<Vec<String>>`:
  omitting it selects a default session, while an explicit `[]` attaches none.
  A serialization test covers this distinction.

Tests: `cargo test --manifest-path vendor/rexrs/Cargo.toml --all-features`.

Remove this patch once upstream has equivalent generated types and negotiation.
