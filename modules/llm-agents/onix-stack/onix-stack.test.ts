import assert from "node:assert/strict";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { compactContextMessages, type ContextMessage } from "./compaction.ts";
import {
  buildProposedSource,
  classifyOctetFindings,
  classifyVeinFindings,
  evaluateKiln2Claims,
  inferClaimScopeFromRemote,
  resolveTargetScopes,
  rewriteCargoForMantle,
  type ActiveClaim,
} from "./core.ts";
import {
  callMnemedTool,
  callOctetGuard,
  digestText,
  subscribeMnemed,
  type StackEndpoints,
} from "./sockets.ts";

test("kiln2 claim fence detects conflict, covered, and unclaimed", () => {
  const claims: ActiveClaim[] = [
    {
      claimId: "claim-10",
      sessionId: "peer-agent",
      host: "britton-desktop",
      fence: 10,
      scopes: [
        { target: "onixcomputer/onix-core", unit: "modules/llm-agents" },
      ],
    },
    {
      claimId: "claim-11",
      sessionId: "omp-self",
      host: "britton-desktop",
      fence: 11,
      scopes: [
        { target: "onixcomputer/onix-core", unit: "pkgs/onix-agent-hook" },
      ],
    },
  ];

  const conflict = evaluateKiln2Claims(
    claims,
    {
      target: "onixcomputer/onix-core",
      unit: "modules/llm-agents/default.nix",
    },
    "omp-self",
  );
  assert.equal(conflict.kind, "conflict");
  if (conflict.kind === "conflict") {
    assert.equal(conflict.holderSession, "peer-agent");
  }

  const covered = evaluateKiln2Claims(
    claims,
    {
      target: "onixcomputer/onix-core",
      unit: "pkgs/onix-agent-hook/src/core.rs",
    },
    "omp-self",
  );
  assert.equal(covered.kind, "covered");

  const unclaimed = evaluateKiln2Claims(
    claims,
    { target: "onixcomputer/onix-core", unit: "modules/rex/default.nix" },
    "omp-self",
  );
  assert.equal(unclaimed.kind, "unclaimed");
});

test("Mantle CAS Cargo rewriter handles positive and negative cases", () => {
  const rewritten = rewriteCargoForMantle(
    "cargo test --workspace",
    true,
    "/home/brittonr/.local/bin/mantle-rustc-wrapper",
    "http://127.0.0.1:7780",
    "/tmp/onix-cargo-omp-1",
  );
  assert.ok(rewritten);
  assert.match(rewritten, /RUSTC_WRAPPER=/);
  assert.match(
    rewritten,
    /MANTLE_RUST_CACHE_CAS_URL=http:\/\/127\.0\.0\.1:7780/,
  );
  assert.match(rewritten, /CARGO_TARGET_DIR=\/tmp\/onix-cargo-omp-1/);

  // Negative cases: non-Mantle repo, already wrapped, non-Cargo command.
  assert.equal(
    rewriteCargoForMantle(
      "cargo test",
      false,
      "/bin/w",
      "http://127.0.0.1:7780",
      "/tmp/t",
    ),
    undefined,
  );
  assert.equal(
    rewriteCargoForMantle(
      "RUSTC_WRAPPER=sccache cargo test",
      true,
      "/bin/w",
      "http://127.0.0.1:7780",
      "/tmp/t",
    ),
    undefined,
  );
  assert.equal(
    rewriteCargoForMantle(
      "git status",
      true,
      "/bin/w",
      "http://127.0.0.1:7780",
      "/tmp/t",
    ),
    undefined,
  );
});

test("inferClaimScopeFromRemote and resolveTargetScopes", () => {
  const s = inferClaimScopeFromRemote(
    "git@github.com:OnixResearch/mneme.git",
    "crates/mneme-cli/src/main.rs",
  );
  assert.deepEqual(s, {
    target: "OnixResearch/mneme",
    unit: "crates/mneme-cli/src/main.rs",
  });
  assert.equal(
    inferClaimScopeFromRemote("file:///tmp/repo", "a.rs"),
    undefined,
  );

  const scopes = resolveTargetScopes("workday-rs", [
    "project:workday-rs",
    "project:workday-dev",
    "project:onixresearch",
  ]);
  assert.deepEqual(scopes, [
    "project:workday-rs",
    "project:workday-dev",
    "project:onixresearch",
  ]);
});

test("Shelley + Proof-Evidence compaction collapses old tool outputs and injects retraction tombstones", () => {
  const bigOutput = "line-of-compiler-output\n".repeat(200);
  const messages: ContextMessage[] = [
    { role: "user", content: "Fix belief claim-abc-123 in kiln2" },
    { role: "toolResult", toolName: "bash", content: bigOutput },
    {
      role: "assistant",
      content: "Previously we assumed claim-abc-123 holds.",
    },
    { role: "user", content: "Recent message 1" },
    { role: "assistant", content: "Recent message 2" },
  ];

  const res = compactContextMessages(messages, {
    thresholdBytes: 1000,
    preserveRecentCount: 2,
    minToolOutputBytes: 512,
    tombstones: [{ id: "claim-abc-123", revision: 42, reason: "superseded" }],
    pinnedInvariants: ["Mneme scope: project:kiln2"],
    digestFn: digestText,
    archivePathForDigest: (d) => `/tmp/evidence/${d}.txt`,
  });

  assert.equal(res.compacted, true);
  assert.equal(res.collapsedCount, 1);
  assert.equal(res.archives.length, 1);
  assert.ok(res.tombstonesApplied >= 2);
  assert.ok(res.compactedBytes < res.originalBytes);
  // Pinned invariants custom block appended
  assert.ok(res.messages.some((m) => m.customType === "onix-compaction-pins"));
  // Retraction tombstone propagated into historical assistant message
  const assistantMsg = res.messages[2];
  assert.match(
    String(assistantMsg.content),
    /\[RETRACTED in Mneme rev 42: claim-abc-123\]/,
  );
});

test("direct Unix-socket clients speak mnemed v1 mcp + subscribe and octet-guardd", async () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "onix-stack-sock-"));
  const mnemedSock = path.join(tmpDir, "mnemed.sock");
  const octetSock = path.join(tmpDir, "octet-guardd.sock");

  const mnemedServer = net.createServer((conn) => {
    let buf = "";
    conn.on("data", (chunk) => {
      buf += chunk.toString("utf8");
      const nl = buf.indexOf("\n");
      if (nl < 0) return;
      const req = JSON.parse(buf.slice(0, nl));
      if (req.op === "mcp") {
        conn.end(
          `${JSON.stringify({
            v: 1,
            ok: true,
            body: {
              jsonrpc: "2.0",
              id: 1,
              result: { structuredContent: { items: [{ id: "b1" }] } },
            },
          })}\n`,
        );
      } else if (req.op === "subscribe") {
        conn.write(`${JSON.stringify({ v: 1, ok: true, subscribed: true })}\n`);
        conn.write(
          `${JSON.stringify({ v: 1, revision: 9, retracted_id: "assert-77", reason: "retracted" })}\n`,
        );
      }
    });
  });

  const octetServer = net.createServer((conn) => {
    conn.on("data", () => {
      conn.end(
        `${JSON.stringify({
          ok: true,
          report: {
            elapsed_ms: 1,
            findings: [
              {
                rule_id: "octet.guard.ambient_clock",
                symbol: "now",
                line: 2,
                message: "forbidden clock",
              },
            ],
          },
        })}\n`,
      );
    });
  });

  await new Promise<void>((r) => mnemedServer.listen(mnemedSock, r));
  await new Promise<void>((r) => octetServer.listen(octetSock, r));

  try {
    const endpoints: StackEndpoints = {
      home: tmpDir,
      runtimeDir: tmpDir,
      veinSock: path.join(tmpDir, "missing-vein.sock"),
      octetSock,
      mnemedSock,
      kiln2Url: "http://127.0.0.1:1",
      mantleCasUrl: "http://127.0.0.1:7780",
      evidenceDir: path.join(tmpDir, "evidence"),
    };

    const mcpRes = await callMnemedTool(
      endpoints,
      "project:mneme",
      "mneme_compile_context",
      {
        contract_version: 1,
        request_id: "t1",
        scope: "project:mneme",
        task: "test",
      },
    );
    assert.equal((mcpRes.result?.items as unknown[]).length, 1);

    const octetRes = await callOctetGuard(
      endpoints,
      "/tmp/core.rs",
      "fn f() {}",
    );
    const blockers = classifyOctetFindings(octetRes?.data, true);
    assert.equal(blockers.length, 1);
    assert.equal(blockers[0].kind, "octet.guard.ambient_clock");

    const received: Record<string, unknown>[] = [];
    const sub = subscribeMnemed(mnemedSock, "project:mneme", (ev) =>
      received.push(ev),
    );
    await new Promise((r) => setTimeout(r, 80));
    sub?.close();
    assert.ok(received.some((e) => e.retracted_id === "assert-77"));
  } finally {
    mnemedServer.close();
    octetServer.close();
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test("buildProposedSource and vein/octet classifiers handle edge cases", () => {
  assert.equal(
    buildProposedSource("edit", { oldText: "foo", newText: "bar" }, "foo foo"),
    "bar foo",
  );
  assert.equal(
    buildProposedSource(
      "edit",
      { oldText: "foo", newText: "bar", replace_all: true },
      "foo foo",
    ),
    "bar bar",
  );
  assert.equal(
    buildProposedSource("edit", { oldText: "missing", newText: "x" }, "abc"),
    undefined,
  );

  const veinBlock = classifyVeinFindings(
    {
      findings: [
        {
          kind: "weaker-drift",
          symbol: "f",
          line: 10,
          full_input_witness: "0000",
        },
        { kind: "duplicate-primitive", symbol: "g", line: 20, jaccard: 0.95 },
      ],
    },
    true,
  );
  assert.equal(veinBlock.length, 1);
  assert.equal(veinBlock[0].symbol, "f");
});
