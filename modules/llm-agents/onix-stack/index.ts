/**
 * Native in-process OnixResearch Stack + Mneme extension for `omp`.
 *
 * Connects directly over `node:net` Unix sockets (`<1ms` RTT, zero subprocesses) to:
 *   - `mnemed.sock` (context compiler, playbooks, live `Subscribe` push deltas, COW branches,
 *     Flag-and-Curator consolidation proposals, epistemic warrant audit, `.mneme` DSL check)
 *   - `vein-guardd.sock` + `octet-guardd.sock` (Tier-0 pre-write guards + post-write advisories)
 *   - `kiln2` (`:8096`) hybrid claim fence (hard-block active 409 conflicts, auto-touch own edits)
 *   - `mantle` (`:7780`) CA Rust build cache wrapper injection
 *   - `memory-lab` Shelley + Proof-Evidence retraction-aware `context` compactor
 */

import fs from "node:fs";
import path from "node:path";
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import {
  compactContextMessages,
  type ContextMessage,
  type RetractionTombstone,
} from "./compaction.ts";
import {
  buildProposedSource,
  classifyOctetFindings,
  classifyVeinFindings,
  evaluateKiln2Claims,
  formatFindings,
  isGuardedCodeExt,
  MAX_BRIEF_CHARS,
  parseEnforcementMode,
  resolveTargetScopes,
  rewriteCargoForMantle,
  type GuardFinding,
} from "./core.ts";
import {
  callMnemedTool,
  callOctetGuard,
  callVeinGuard,
  defaultEndpoints,
  detectMantleWrapper,
  digestText,
  fetchKiln2Claims,
  findGitRoot,
  loadAuthorizedScopes,
  persistEvidenceBlob,
  resolveClaimScopeForFile,
  subscribeMnemed,
  touchKiln2ClaimAsync,
  unixRpcJson,
  type MnemedSubscription,
} from "./sockets.ts";

const MAX_INMEM_BYTES = 512 * 1024;
const DEFAULT_COMPACT_THRESHOLD_BYTES = Number(
  process.env.ONIX_COMPACTION_THRESHOLD_BYTES || 122_880,
);

export default function onixStackExtension(pi: ExtensionAPI) {
  pi.setLabel("OnixStack + Mneme");

  const endpoints = defaultEndpoints();
  const enforcement = parseEnforcementMode(process.env.ONIX_STACK_ENFORCEMENT);

  let deliveredBrief = false;
  let activeScope: string | undefined;
  let activeRepoRoot: string | undefined;
  let activeMnemeBranch: string | undefined;
  let subscription: MnemedSubscription | undefined;
  let claimsCache:
    | { at: number; claims: Awaited<ReturnType<typeof fetchKiln2Claims>> }
    | undefined;

  const pendingAdvisories: string[] = [];
  const tombstones: RetractionTombstone[] = [];
  const editedFiles = new Set<string>();
  const commandFailures: Array<{ cmd: string; error: string }> = [];

  function resolveActiveScope(cwd: string): string | undefined {
    const root = findGitRoot(cwd);
    activeRepoRoot = root ?? cwd;
    const repoName = path.basename(activeRepoRoot).toLowerCase();
    const auth = loadAuthorizedScopes(endpoints);
    return resolveTargetScopes(repoName, auth)[0];
  }

  function startSubscription(scope: string | undefined) {
    subscription?.close();
    subscription = undefined;
    if (!scope) return;
    subscription = subscribeMnemed(endpoints.mnemedSock, scope, (ev) => {
      if (ev.ok === true && ev.subscribed === true) return;
      const rev = Number(ev.revision ?? ev.head_revision ?? 0);
      const retractedId =
        typeof ev.retracted_id === "string"
          ? ev.retracted_id
          : typeof ev.record_id === "string"
            ? ev.record_id
            : undefined;
      if (retractedId) {
        tombstones.push({
          id: retractedId,
          revision: rev,
          reason:
            typeof ev.reason === "string" ? ev.reason : "invalidated by mnemed",
        });
      }
      pendingAdvisories.push(
        `Mneme live invalidation (\`${scope}\` rev ${rev}): workspace state changed; re-check assumptions via \`mneme_recall\`.`,
      );
    });
  }

  async function getKiln2ClaimsFresh() {
    const now = Date.now();
    if (claimsCache && now - claimsCache.at < 2000) return claimsCache.claims;
    const res = await fetchKiln2Claims(endpoints);
    claimsCache = { at: now, claims: res };
    return res;
  }

  function buildPinnedInvariants(): string[] {
    const pins: string[] = [];
    if (activeScope) pins.push(`Mneme scope: ${activeScope}`);
    if (activeMnemeBranch)
      pins.push(`Active COW Mneme branch: ${activeMnemeBranch}`);
    if (editedFiles.size > 0) {
      pins.push(
        `Edited files (${editedFiles.size}): ${[...editedFiles].slice(-6).join(", ")}`,
      );
    }
    if (commandFailures.length > 0) {
      const last = commandFailures[commandFailures.length - 1];
      pins.push(
        `Latest failure: ${last.cmd.slice(0, 80)} -> ${last.error.slice(0, 80)}`,
      );
    }
    return pins;
  }

  pi.on("session_start", (_event, ctx) => {
    const cwd = (ctx as { cwd?: string }).cwd || process.cwd();
    activeScope = resolveActiveScope(cwd);
    startSubscription(activeScope);
  });

  pi.on("session_clear", () => {
    deliveredBrief = false;
    pendingAdvisories.length = 0;
    editedFiles.clear();
    commandFailures.length = 0;
  });

  pi.on("session_shutdown", () => {
    subscription?.close();
    subscription = undefined;
  });

  // Phase 3: Fork isolated O(1) COW Mneme branch whenever the OMP session branches.
  pi.on("session_branch", async (_event, ctx) => {
    if (!activeScope) return;
    const sid = ctx.sessionManager.getSessionId().slice(0, 12);
    const branchName = `omp-branch-${sid}-${Date.now() % 10000}`;
    const res = await callMnemedTool(
      endpoints,
      activeScope,
      "mneme_branch_create",
      {
        contract_version: 1,
        request_id: `omp-branch-${sid}`,
        scope: activeScope,
        name: branchName,
      },
    );
    if (res.result) {
      activeMnemeBranch = branchName;
      pendingAdvisories.push(
        `Forked COW Mneme epistemic branch \`${branchName}\` in \`${activeScope}\`.`,
      );
    }
  });

  // Turn-0 task-targeted context compilation via `mnemed.sock`.
  pi.on("before_agent_start", async (event, ctx) => {
    if ((ctx.agent?.kind ?? "main") !== "main" || deliveredBrief) return;
    deliveredBrief = true;
    const cwd = (ctx as { cwd?: string }).cwd || process.cwd();
    if (!activeScope) {
      activeScope = resolveActiveScope(cwd);
      startSubscription(activeScope);
    }

    const lines: string[] = [];
    const promptTask =
      typeof (event as { prompt?: unknown }).prompt === "string"
        ? (event as { prompt: string }).prompt.slice(0, 240)
        : path.basename(cwd);

    if (activeScope) {
      const [ctxRes, pbRes] = await Promise.all([
        callMnemedTool(endpoints, activeScope, "mneme_compile_context", {
          contract_version: 1,
          request_id: `omp-session-ctx-${Date.now()}`,
          scope: activeScope,
          task: promptTask,
          token_budget: 900,
        }),
        callMnemedTool(endpoints, activeScope, "mneme_playbook_list", {
          contract_version: 1,
          request_id: `omp-session-pb-${Date.now()}`,
          scope: activeScope,
          limit: 6,
        }),
      ]);

      if (ctxRes.result?.format === "mneme.context-packet") {
        const rev = String(ctxRes.result.revision ?? "").slice(0, 12);
        const decisions = Array.isArray(ctxRes.result.decisions)
          ? ctxRes.result.decisions.length
          : 0;
        const direction = Array.isArray(ctxRes.result.direction)
          ? ctxRes.result.direction.length
          : 0;
        const conflicts = Array.isArray(ctxRes.result.conflicts)
          ? ctxRes.result.conflicts.length
          : 0;
        const evidence = Array.isArray(ctxRes.result.evidence)
          ? ctxRes.result.evidence.length
          : 0;
        lines.push(
          `- Mneme Context (\`${activeScope}\` rev \`${rev}\`, ${ctxRes.rttMs}ms): decisions=${decisions}, direction=${direction}, conflicts=${conflicts}, evidence=${evidence}.`,
        );
      } else {
        const items =
          (ctxRes.result?.items as unknown[] | undefined) ??
          (ctxRes.result?.entries as unknown[] | undefined);
        if (Array.isArray(items) && items.length > 0) {
          lines.push(
            `- Mneme Compiled Context (\`${activeScope}\`, ${ctxRes.rttMs}ms): ${items.length} active evidence-linked item(s).`,
          );
        }
      }
      const playbooks = pbRes.result?.playbooks as
        Array<Record<string, unknown>> | undefined;
      if (Array.isArray(playbooks)) {
        const eligible = playbooks
          .filter((p) => p.eligible !== false && typeof p.title === "string")
          .map((p) => String(p.title))
          .slice(0, 3);
        if (eligible.length > 0) {
          lines.push(
            `- Active Mneme Playbooks (\`${activeScope}\`): ${eligible.join("; ")}`,
          );
        }
      }
    }

    const claimsRes = await getKiln2ClaimsFresh();
    if (claimsRes && claimsRes.claims.length > 0) {
      lines.push(
        `- Live \`kiln2\` Claims: ${claimsRes.claims.length} active (${enforcement} fence: 409 conflicts hard-blocked).`,
      );
    }

    lines.push(
      "- OnixStack direct-socket bus active (`mnemed`, `vein-guardd`, `octet-guardd`, `kiln2`, `mantle`, Shelley compaction). Run `/onix-status` for RTTs.",
    );

    const brief = `OnixStack + Mneme T-0 Brief:\n${lines.join("\n")}`.slice(
      0,
      MAX_BRIEF_CHARS,
    );
    pendingAdvisories.push(brief);
  });

  // Pre-tool gate: `<1ms` vein/octet/mneme-dsl guards, hybrid kiln2 409 fence, Mantle CAS, branchfs COW coupling.
  pi.on("tool_call", async (event, ctx) => {
    const toolName = event.toolName;
    const input = (event.input ?? {}) as Record<string, unknown>;

    // 1. Coupled COW Mneme branch lifecycle for `branchfs` tool.
    if (toolName === "branchfs" && activeScope) {
      const action = String(input.action ?? "");
      const name = typeof input.name === "string" ? input.name : undefined;
      if (action === "create" && name) {
        const bname = `bfs-${name}`;
        await callMnemedTool(endpoints, activeScope, "mneme_branch_create", {
          contract_version: 1,
          request_id: `bfs-create-${name}`,
          scope: activeScope,
          name: bname,
        });
        activeMnemeBranch = bname;
      } else if (action === "commit" && activeMnemeBranch) {
        const diff = await callMnemedTool(
          endpoints,
          activeScope,
          "mneme_branch_diff",
          {
            contract_version: 1,
            request_id: `bfs-diff-${activeMnemeBranch}`,
            scope: activeScope,
            branch: activeMnemeBranch,
          },
        );
        const conflicts =
          (diff.result?.conflicts as unknown[] | undefined) ?? [];
        if (conflicts.length > 0 && enforcement !== "advisory") {
          return {
            block: true,
            reason: `Blocked branchfs commit: COW Mneme branch \`${activeMnemeBranch}\` has ${conflicts.length} epistemic conflict(s). Run \`mneme_branch_diff\` / \`mneme_decompose_disagreement\` first.`,
          };
        }
        await callMnemedTool(endpoints, activeScope, "mneme_branch_merge", {
          contract_version: 1,
          request_id: `bfs-merge-${activeMnemeBranch}`,
          scope: activeScope,
          branch: activeMnemeBranch,
        });
        activeMnemeBranch = undefined;
      } else if (action === "abort" && activeMnemeBranch) {
        await callMnemedTool(endpoints, activeScope, "mneme_branch_abort", {
          contract_version: 1,
          request_id: `bfs-abort-${activeMnemeBranch}`,
          scope: activeScope,
          branch: activeMnemeBranch,
        });
        activeMnemeBranch = undefined;
      }
      return;
    }

    // 2. Transparent Mantle CAS injection on `bash` Cargo commands.
    if (
      toolName === "bash" &&
      typeof input.command === "string" &&
      activeRepoRoot
    ) {
      const wrapper = detectMantleWrapper(endpoints, activeRepoRoot);
      if (wrapper) {
        const sid = ctx.sessionManager.getSessionId().slice(0, 12);
        const rewritten = rewriteCargoForMantle(
          input.command,
          true,
          wrapper,
          endpoints.mantleCasUrl,
          `/tmp/onix-cargo-omp-${sid}`,
        );
        if (rewritten) {
          input.command = rewritten;
        }
      }
      return;
    }

    if (toolName !== "edit" && toolName !== "write") return;
    const targetPath = typeof input.path === "string" ? input.path : undefined;
    if (!targetPath || /^(?:xd|agent|history):\/\//.test(targetPath)) return;

    // 3. Hybrid `kiln2` claim fence check.
    const wantScope = resolveClaimScopeForFile(targetPath);
    if (wantScope) {
      const claimsRes = await getKiln2ClaimsFresh();
      if (claimsRes) {
        const ownHolder =
          process.env.KILN2_HOLDER ||
          `omp-${ctx.sessionManager.getSessionId().slice(0, 8)}`;
        const verdict = evaluateKiln2Claims(
          claimsRes.claims,
          wantScope,
          ownHolder,
        );
        if (verdict.kind === "conflict" && enforcement !== "advisory") {
          return {
            block: true,
            reason: `Blocked by kiln2 claim fence BEFORE write: \`${wantScope.target} ${wantScope.unit}\` overlaps active claim \`${verdict.holderClaimId}\` held by \`${verdict.holderSession}\` (\`${verdict.conflictingScope.target} ${verdict.conflictingScope.unit}\`).`,
          };
        }
        if (verdict.kind === "unclaimed") {
          pendingAdvisories.push(
            `kiln2 advisory: editing unclaimed unit \`${wantScope.target} ${wantScope.unit}\`.`,
          );
        }
      }
    }

    if (!isGuardedCodeExt(targetPath)) return;

    let existing: string | undefined;
    try {
      if (fs.existsSync(targetPath)) {
        const st = fs.lstatSync(targetPath);
        if (st.isFile() && !st.isSymbolicLink() && st.size <= MAX_INMEM_BYTES) {
          existing = fs.readFileSync(targetPath, "utf8");
        }
      }
    } catch {
      existing = undefined;
    }

    const proposed = buildProposedSource(toolName, input, existing);
    if (proposed === undefined) return;

    const [veinRes, octetRes] = await Promise.all([
      callVeinGuard(endpoints, targetPath, proposed),
      callOctetGuard(endpoints, targetPath, proposed),
    ]);

    const blockers: GuardFinding[] = [
      ...classifyVeinFindings(veinRes?.data, true),
      ...classifyOctetFindings(octetRes?.data, true),
    ];

    if (
      activeScope &&
      (targetPath.endsWith(".mneme") ||
        (targetPath.endsWith(".adoc") && proposed.includes("[mneme]")))
    ) {
      const dslRes = await callMnemedTool(
        endpoints,
        activeScope,
        "mneme_check_dsl",
        {
          contract_version: 1,
          request_id: "omp-dsl-check",
          scope: activeScope,
          source: proposed,
        },
      );
      if (dslRes.result?.passed === false || dslRes.result?.ok === false) {
        blockers.push({
          kind: "mneme.dsl",
          symbol: path.basename(targetPath),
          line: "?",
          detail: "mneme_check_dsl reported consistency error",
          blocking: true,
        });
      }
    }

    if (blockers.length > 0) {
      const elapsed = Math.max(veinRes?.rttMs ?? 0, octetRes?.rttMs ?? 0);
      return {
        block: true,
        reason: formatFindings(targetPath, elapsed, blockers, true),
      };
    }
  });

  // Post-tool: kiln2 auto-touch, post-edit advisories, failure witness capture.
  pi.on("tool_result", async (event, ctx) => {
    const input = (event.input ?? {}) as Record<string, unknown>;
    if (event.toolName === "bash" && event.isError) {
      const cmd =
        typeof input.command === "string"
          ? input.command.slice(0, 160)
          : "bash";
      const firstText = event.content.find((p) => p.type === "text");
      const err =
        firstText && "text" in firstText
          ? String(firstText.text).slice(0, 160)
          : "error";
      if (commandFailures.length < 12)
        commandFailures.push({ cmd, error: err });
      return;
    }

    if (event.toolName !== "edit" && event.toolName !== "write") return;
    const targetPath = typeof input.path === "string" ? input.path : undefined;
    if (
      !targetPath ||
      event.isError ||
      /^(?:xd|agent|history):\/\//.test(targetPath)
    )
      return;

    editedFiles.add(targetPath);
    claimsCache = undefined;

    const wantScope = resolveClaimScopeForFile(targetPath);
    if (wantScope) {
      const claimsRes = await getKiln2ClaimsFresh();
      if (claimsRes) {
        const ownHolder =
          process.env.KILN2_HOLDER ||
          `omp-${ctx.sessionManager.getSessionId().slice(0, 8)}`;
        const verdict = evaluateKiln2Claims(
          claimsRes.claims,
          wantScope,
          ownHolder,
        );
        if (verdict.kind === "covered") {
          touchKiln2ClaimAsync(
            endpoints,
            verdict.claimId,
            verdict.fence,
            wantScope.target,
            wantScope.unit,
          );
        }
      }
    }

    if (!isGuardedCodeExt(targetPath) || !fs.existsSync(targetPath)) return;
    try {
      const source = fs.readFileSync(targetPath, "utf8");
      const [veinRes, octetRes] = await Promise.all([
        callVeinGuard(endpoints, targetPath),
        callOctetGuard(endpoints, targetPath, source),
      ]);
      const advisories = [
        ...classifyVeinFindings(veinRes?.data, false),
        ...classifyOctetFindings(octetRes?.data, false),
      ];
      if (advisories.length > 0) {
        const elapsed = Math.max(veinRes?.rttMs ?? 0, octetRes?.rttMs ?? 0);
        pendingAdvisories.push(
          formatFindings(targetPath, elapsed, advisories, false),
        );
      }
    } catch {
      // fail-open
    }
  });

  // Live context injection + Shelley/Proof-Evidence retraction-aware compaction.
  pi.on("context", (event) => {
    const incoming = (event.messages ?? []) as ContextMessage[];
    const compacted = compactContextMessages(incoming, {
      thresholdBytes: DEFAULT_COMPACT_THRESHOLD_BYTES,
      preserveRecentCount: 8,
      minToolOutputBytes: 2048,
      tombstones,
      pinnedInvariants: buildPinnedInvariants(),
      digestFn: digestText,
      archivePathForDigest: (d) => path.join(endpoints.evidenceDir, `${d}.txt`),
    });
    for (const arch of compacted.archives) {
      persistEvidenceBlob(arch.path, arch.text);
    }

    if (!compacted.compacted && pendingAdvisories.length === 0) return;

    const messages = [...compacted.messages];
    if (pendingAdvisories.length > 0) {
      const combined = pendingAdvisories
        .splice(0, pendingAdvisories.length)
        .join("\n\n")
        .slice(0, MAX_BRIEF_CHARS);
      messages.push({
        role: "custom",
        customType: "onix-stack-advisory",
        content: combined,
        display: false,
        timestamp: Date.now(),
      });
    }
    return { messages };
  });

  // Flag-and-Curator session capture + hybrid epistemic warrant audit on turn completion.
  pi.on("agent_end", async (event, ctx) => {
    if (event.willContinue || !activeScope) return;
    if (editedFiles.size === 0 && commandFailures.length === 0) return;
    const sid = ctx.sessionManager.getSessionId().slice(0, 12);
    const files = [...editedFiles];
    const summary =
      `OMP session ${sid} edited ${files.length} file(s), observed ${commandFailures.length} command failure(s).` +
      (commandFailures[0]
        ? ` First failure: ${commandFailures[0].cmd} -> ${commandFailures[0].error}`
        : "");

    await callMnemedTool(
      endpoints,
      activeScope,
      "mneme_propose_consolidation",
      {
        contract_version: 1,
        request_id: `omp-stop-${sid}`,
        scope: activeScope,
        proposal: {
          kind: "agent-session-discovery",
          title: `OMP session (${activeScope})`,
          summary,
          source: "omp:onix-stack",
          evidence_refs: files.slice(0, 16),
          provisional: true,
        },
      },
    );

    if (files.length > 0) {
      const warrant = await callMnemedTool(
        endpoints,
        activeScope,
        "mneme_audit_warrant",
        {
          contract_version: 1,
          request_id: `omp-warrant-${sid}`,
          scope: activeScope,
          claimed_posture: "verified",
          read_set: files.slice(0, 16),
        },
      );
      if (
        warrant.result?.warranted === false ||
        warrant.result?.passed === false
      ) {
        ctx.ui.notify(
          `OnixStack warrant advisory (${activeScope}): ${String(warrant.result.reason ?? "read_set incomplete")}`,
          "warning",
        );
      }
    }
    commandFailures.length = 0;
  });

  pi.registerCommand("onix-status", {
    description:
      "Show live OnixStack + Mneme Unix-socket daemon RTTs, active scope, and kiln2 claims.",
    handler: async (_args, ctx) => {
      const [mStat, vStat, oStat, kStat] = await Promise.all([
        unixRpcJson(endpoints.mnemedSock, { v: 1, op: "status" }, 350),
        unixRpcJson(endpoints.veinSock, { op: "status" }, 350),
        unixRpcJson(endpoints.octetSock, { op: "status" }, 350),
        fetchKiln2Claims(endpoints, 350),
      ]);
      const fmt = (ok: boolean, ms?: number) =>
        ok ? `OK (${ms ?? 0}ms)` : "OFFLINE";
      ctx.ui.notify(
        [
          `OnixStack (${enforcement}) | scope=${activeScope ?? "none"} | branch=${activeMnemeBranch ?? "main"}`,
          `mnemed=${fmt(mStat?.data.ok === true, mStat?.rttMs)} vein-guardd=${fmt(Boolean(vStat), vStat?.rttMs)} octet-guardd=${fmt(Boolean(oStat), oStat?.rttMs)} kiln2=${fmt(Boolean(kStat), kStat?.rttMs)} (${kStat?.claims.length ?? 0} claims)`,
          `tombstones=${tombstones.length} edited=${editedFiles.size}`,
        ].join("\n"),
        "info",
      );
    },
  });

  pi.registerCommand("onix-compact", {
    description:
      "Report current retraction tombstones and pinned invariants for Shelley/Proof-Evidence compaction.",
    handler: async (_args, ctx) => {
      ctx.ui.notify(
        `OnixStack compaction threshold=${DEFAULT_COMPACT_THRESHOLD_BYTES}B | tombstones=${tombstones.length} | pins=${buildPinnedInvariants().length}`,
        "info",
      );
    },
  });
}
