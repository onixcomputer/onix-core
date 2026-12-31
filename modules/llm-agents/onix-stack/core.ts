/**
 * Pure Functional Core for the `omp` `onix-stack` extension.
 * Zero filesystem, network, clock, or environment I/O.
 */

export type EnforcementMode = "advisory" | "hybrid" | "strict";

export interface ClaimScope {
  target: string;
  unit: string;
}

export interface ActiveClaim {
  claimId: string;
  sessionId: string;
  host: string;
  fence: number;
  scopes: ClaimScope[];
}

export type Kiln2Verdict =
  | {
      kind: "conflict";
      want: ClaimScope;
      holderSession: string;
      holderClaimId: string;
      conflictingScope: ClaimScope;
    }
  | {
      kind: "covered";
      claimId: string;
      fence: number;
      want: ClaimScope;
    }
  | {
      kind: "unclaimed";
      want: ClaimScope;
    };

export interface GuardFinding {
  kind: string;
  symbol: string;
  line: string;
  detail: string;
  canonicalImport?: string;
  replacement?: string;
  blocking: boolean;
}

export const MAX_BRIEF_CHARS = 3500;

export function parseEnforcementMode(raw: string | undefined): EnforcementMode {
  const norm = (raw ?? "hybrid").trim().toLowerCase();
  if (norm === "advisory" || norm === "strict") return norm;
  return "hybrid";
}

export function isGuardedCodeExt(filePath: string): boolean {
  const lower = filePath.toLowerCase();
  return (
    lower.endsWith(".rs") ||
    lower.endsWith(".ncl") ||
    lower.endsWith(".nssa") ||
    lower.endsWith(".mneme") ||
    lower.endsWith(".adoc")
  );
}

export function repoExtraScopes(repoLower: string): string[] {
  if (repoLower === "workday-rs") return ["project:workday-dev", "project:ksi"];
  return [];
}

export function resolveTargetScopes(
  repoLower: string,
  authorized: readonly string[],
): string[] {
  const authSet = new Set(authorized);
  const candidates = [
    `project:${repoLower}`,
    ...repoExtraScopes(repoLower),
    "project:onixresearch",
  ];
  const out: string[] = [];
  for (const c of candidates) {
    if (authSet.has(c) && !out.includes(c)) out.push(c);
  }
  return out;
}

export function parseScopeString(raw: string): ClaimScope | undefined {
  const trimmed = raw.trim();
  const idx = trimmed.search(/\s+/);
  if (idx <= 0) return undefined;
  const target = trimmed.slice(0, idx).trim();
  const unit = trimmed.slice(idx).trim();
  if (!target || !unit) return undefined;
  return { target, unit };
}

function pathIsPrefix(prefix: string, candidate: string): boolean {
  return candidate.startsWith(prefix) && candidate[prefix.length] === "/";
}

export function scopeCovers(outer: ClaimScope, inner: ClaimScope): boolean {
  return (
    outer.target === inner.target &&
    (outer.unit === "." ||
      outer.unit === inner.unit ||
      pathIsPrefix(outer.unit, inner.unit))
  );
}

export function scopeOverlaps(a: ClaimScope, b: ClaimScope): boolean {
  return (
    a.target === b.target &&
    (a.unit === "." ||
      b.unit === "." ||
      a.unit === b.unit ||
      pathIsPrefix(a.unit, b.unit) ||
      pathIsPrefix(b.unit, a.unit))
  );
}

export function parseKiln2Claims(raw: unknown): ActiveClaim[] {
  if (!raw || typeof raw !== "object") return [];
  const list = (raw as { claims?: unknown }).claims;
  if (!Array.isArray(list)) return [];
  const out: ActiveClaim[] = [];
  for (const item of list) {
    if (!item || typeof item !== "object") continue;
    const rec = item as Record<string, unknown>;
    const scopes: ClaimScope[] = [];
    if (Array.isArray(rec.scopes)) {
      for (const s of rec.scopes) {
        if (typeof s === "string") {
          const parsed = parseScopeString(s);
          if (parsed) scopes.push(parsed);
        }
      }
    }
    out.push({
      claimId: String(rec.claim_id ?? ""),
      sessionId: String(rec.session_id ?? ""),
      host: String(rec.host ?? ""),
      fence: Number(rec.fence ?? 0),
      scopes,
    });
  }
  return out;
}

export function evaluateKiln2Claims(
  claims: readonly ActiveClaim[],
  want: ClaimScope,
  ownHolder?: string,
): Kiln2Verdict {
  let covered: { claimId: string; fence: number } | undefined;
  for (const claim of claims) {
    const isOwn = Boolean(ownHolder && claim.sessionId === ownHolder);
    for (const cs of claim.scopes) {
      if (isOwn) {
        if (scopeCovers(cs, want)) {
          covered = { claimId: claim.claimId, fence: claim.fence };
        }
      } else if (scopeOverlaps(cs, want)) {
        return {
          kind: "conflict",
          want,
          holderSession: claim.sessionId,
          holderClaimId: claim.claimId,
          conflictingScope: cs,
        };
      }
    }
  }
  if (covered) {
    return {
      kind: "covered",
      claimId: covered.claimId,
      fence: covered.fence,
      want,
    };
  }
  return { kind: "unclaimed", want };
}

export function inferClaimScopeFromRemote(
  remoteUrl: string,
  relPath: string,
): ClaimScope | undefined {
  const trimmed = remoteUrl.trim().replace(/\.git$/, "");
  let ownerRepo: string | undefined;
  if (trimmed.startsWith("git@github.com:")) {
    ownerRepo = trimmed.slice("git@github.com:".length);
  } else {
    const idx = trimmed.indexOf("github.com/");
    if (idx >= 0) ownerRepo = trimmed.slice(idx + "github.com/".length);
  }
  if (!ownerRepo) return undefined;
  const [owner, repo] = ownerRepo.split("/");
  const cleanRel = relPath.replace(/^\.?\//, "");
  if (!owner || !repo || !cleanRel) return undefined;
  return { target: `${owner}/${repo}`, unit: cleanRel };
}

export function classifyVeinFindings(
  report: unknown,
  preWrite: boolean,
): GuardFinding[] {
  if (!report || typeof report !== "object") return [];
  const findings = (report as { findings?: unknown }).findings;
  if (!Array.isArray(findings)) return [];
  const out: GuardFinding[] = [];
  for (const item of findings) {
    if (!item || typeof item !== "object") continue;
    const f = item as Record<string, unknown>;
    const kind = String(f.kind ?? "");
    const witness =
      typeof f.full_input_witness === "string" ? f.full_input_witness : "";
    const jaccard = Number(f.jaccard ?? 0);
    const blocking = kind === "weaker-drift" && witness.length > 0;
    const include = preWrite
      ? blocking
      : kind === "weaker-drift" ||
        kind === "effect-leak" ||
        (kind === "duplicate-primitive" && jaccard >= 0.9);
    if (!include) continue;
    const rep =
      f.suggested_repair && typeof f.suggested_repair === "object"
        ? (f.suggested_repair as Record<string, unknown>).replacement
        : undefined;
    out.push({
      kind,
      symbol: String(f.symbol ?? "?"),
      line: String(f.line ?? "?"),
      detail: witness,
      canonicalImport:
        typeof f.canonical_import === "string" ? f.canonical_import : undefined,
      replacement: typeof rep === "string" ? rep : undefined,
      blocking,
    });
  }
  return out;
}

const OCTET_TIER0_RULES = new Set([
  "octet.guard.impure_core_io",
  "octet.guard.ambient_clock",
  "octet.guard.no_todo",
  "octet.guard.nssa_unbounded_loop",
  "octet.guard.nssa_forbidden_construct",
]);

const OCTET_POST_RULES = new Set([
  "octet.guard.raw_quantity_primitive",
  "octet.guard.nickel_bare_quantity",
  "octet.guard.nickel_syntax",
  "octet.guard.nssa_missing_precondition",
]);

export function classifyOctetFindings(
  report: unknown,
  preWrite: boolean,
): GuardFinding[] {
  if (!report || typeof report !== "object") return [];
  const findings = (report as { findings?: unknown }).findings;
  if (!Array.isArray(findings)) return [];
  const out: GuardFinding[] = [];
  for (const item of findings) {
    if (!item || typeof item !== "object") continue;
    const f = item as Record<string, unknown>;
    const rid = String(f.rule_id ?? "");
    const sev = String(f.severity ?? "");
    const isTier0 = OCTET_TIER0_RULES.has(rid);
    const isBlockingMneme =
      (rid.startsWith("mneme.") || rid.startsWith("legacy.")) &&
      sev.toLowerCase() === "error";
    const blocking = isTier0 || isBlockingMneme;
    const include = preWrite
      ? blocking
      : OCTET_POST_RULES.has(rid) ||
        rid.startsWith("legacy.") ||
        rid.startsWith("chaoscontrol.") ||
        rid.startsWith("mneme.");
    if (!include) continue;
    out.push({
      kind: rid,
      symbol: String(f.symbol ?? "octet-guard"),
      line: String(f.line ?? "?"),
      detail: String(f.message ?? ""),
      replacement:
        typeof f.replacement_hint === "string" ? f.replacement_hint : undefined,
      blocking,
    });
  }
  return out;
}

export function formatFindings(
  target: string,
  elapsedMs: number,
  findings: readonly GuardFinding[],
  preWrite: boolean,
): string {
  const prefix = preWrite
    ? "Blocked shift-left violation BEFORE write"
    : "Shift-left guard flagged high-signal issue(s)";
  const lines = [`${prefix} in \`${target}\` (${elapsedMs}ms):`];
  for (const f of findings.slice(0, 5)) {
    const parts = [`- [${f.kind}] \`${f.symbol}\` (L${f.line})`];
    if (f.canonicalImport) parts.push(`reuse \`${f.canonicalImport}\``);
    if (f.detail) parts.push(`detail=\`${f.detail.slice(0, 120)}\``);
    if (f.replacement) parts.push(`fix=\`${f.replacement.slice(0, 80)}\``);
    lines.push(parts.join(" — "));
  }
  return lines.join("\n").slice(0, MAX_BRIEF_CHARS);
}

export function rewriteCargoForMantle(
  command: string,
  mantleEnabledRepo: boolean,
  wrapperBin: string,
  casUrl: string,
  sessionTargetDir: string,
): string | undefined {
  if (!mantleEnabledRepo || !wrapperBin || !casUrl) return undefined;
  const trimmed = command.trim();
  if (
    !trimmed ||
    trimmed.includes("RUSTC_WRAPPER=") ||
    trimmed.includes("MANTLE_RUST_CACHE_CAS_URL=") ||
    trimmed.includes("mantle_shell.nu")
  ) {
    return undefined;
  }
  const hasCargo =
    trimmed.startsWith("cargo ") ||
    trimmed.includes("&& cargo ") ||
    trimmed.includes("; cargo ");
  if (!hasCargo) return undefined;
  const subcmds = [
    "cargo build",
    "cargo test",
    "cargo check",
    "cargo clippy",
    "cargo nextest",
  ];
  if (!subcmds.some((s) => trimmed.includes(s))) return undefined;
  const q = (v: string) =>
    /^[A-Za-z0-9/._:=+-]+$/.test(v) ? v : `'${v.replaceAll("'", "'\\''")}'`;
  let prefix = `RUSTC_WRAPPER=${q(wrapperBin)} MANTLE_RUST_CACHE_CAS_URL=${q(casUrl)}`;
  if (!trimmed.includes("CARGO_TARGET_DIR=") && sessionTargetDir) {
    prefix += ` CARGO_TARGET_DIR=${q(sessionTargetDir)} CARGO_INCREMENTAL=0`;
  }
  return `${prefix} ${trimmed}`;
}

export function buildProposedSource(
  toolName: string,
  input: Record<string, unknown>,
  existing?: string,
): string | undefined {
  if (toolName === "write") {
    return typeof input.content === "string" ? input.content : undefined;
  }
  if (toolName === "edit" && typeof existing === "string") {
    const oldStr =
      typeof input.oldText === "string"
        ? input.oldText
        : typeof input.old_string === "string"
          ? input.old_string
          : undefined;
    const newStr =
      typeof input.newText === "string"
        ? input.newText
        : typeof input.new_string === "string"
          ? input.new_string
          : undefined;
    if (!oldStr || newStr === undefined || !existing.includes(oldStr)) {
      return undefined;
    }
    return input.replace_all === true
      ? existing.replaceAll(oldStr, newStr)
      : existing.replace(oldStr, newStr);
  }
  return undefined;
}
