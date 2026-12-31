/**
 * Imperative Shell for `omp` `onix-stack` extension:
 * Direct `node:net` Unix-socket RPCs (`mnemed.sock`, `vein-guardd.sock`, `octet-guardd.sock`),
 * persistent `mnemed` `Subscribe` push stream, loopback `kiln2` HTTP client,
 * and immutable evidence blob archival.
 */

import crypto from "node:crypto";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import type { ActiveClaim, ClaimScope } from "./core.ts";
import { inferClaimScopeFromRemote, parseKiln2Claims } from "./core.ts";

export interface StackEndpoints {
  home: string;
  runtimeDir: string;
  veinSock: string;
  octetSock: string;
  mnemedSock: string;
  kiln2Url: string;
  mantleCasUrl: string;
  evidenceDir: string;
}

export function defaultEndpoints(): StackEndpoints {
  const home = os.homedir();
  const runtimeDir =
    process.env.XDG_RUNTIME_DIR || `/run/user/${process.getuid?.() ?? 1000}`;
  return {
    home,
    runtimeDir,
    veinSock:
      process.env.VEIN_DAEMON_SOCKET ||
      path.join(runtimeDir, "vein-guardd.sock"),
    octetSock:
      process.env.OCTET_DAEMON_SOCKET ||
      path.join(runtimeDir, "octet-guardd.sock"),
    mnemedSock:
      process.env.MNEME_DAEMON_SOCKET ||
      path.join(runtimeDir, "mneme", "mnemed.sock"),
    kiln2Url: (
      process.env.KILN2_ENDPOINT ||
      process.env.KILN2_URL ||
      "http://127.0.0.1:8096"
    ).replace(/\/+$/, ""),
    mantleCasUrl:
      process.env.MANTLE_RUST_CACHE_CAS_URL || "http://127.0.0.1:7780",
    evidenceDir: path.join(home, ".cache", "onix-stack", "evidence"),
  };
}

export interface SocketRpcResult {
  data: Record<string, unknown>;
  rttMs: number;
}

export function unixRpcJson(
  sockPath: string,
  payload: Record<string, unknown>,
  timeoutMs = 500,
): Promise<SocketRpcResult | undefined> {
  if (!sockPath || !fs.existsSync(sockPath)) {
    return Promise.resolve(undefined);
  }
  const t0 = performance.now();
  return new Promise((resolve) => {
    let settled = false;
    let buf = "";
    const finish = (val: SocketRpcResult | undefined) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      socket.destroy();
      resolve(val);
    };

    const socket = net.createConnection({ path: sockPath });
    const timer = setTimeout(() => finish(undefined), timeoutMs);

    socket.on("connect", () => {
      socket.end(`${JSON.stringify(payload)}\n`);
    });
    socket.on("data", (chunk) => {
      buf += chunk.toString("utf8");
      const nl = buf.indexOf("\n");
      if (nl >= 0) {
        const line = buf.slice(0, nl).trim();
        try {
          const parsed = JSON.parse(line);
          if (parsed && typeof parsed === "object") {
            finish({
              data: parsed as Record<string, unknown>,
              rttMs: Math.round(performance.now() - t0),
            });
            return;
          }
        } catch {
          // ignore malformed line
        }
        finish(undefined);
      }
    });
    socket.on("end", () => {
      const line = buf.trim();
      if (!line) return finish(undefined);
      try {
        const parsed = JSON.parse(line);
        if (parsed && typeof parsed === "object") {
          finish({
            data: parsed as Record<string, unknown>,
            rttMs: Math.round(performance.now() - t0),
          });
          return;
        }
      } catch {
        // ignore
      }
      finish(undefined);
    });
    socket.on("error", () => finish(undefined));
  });
}

export async function callMnemedTool(
  endpoints: StackEndpoints,
  scope: string,
  toolName: string,
  args: Record<string, unknown>,
  timeoutMs = 700,
): Promise<{ result: Record<string, unknown> | undefined; rttMs: number }> {
  const frame = {
    v: 1,
    op: "mcp",
    scope,
    body: {
      jsonrpc: "2.0",
      id: 1,
      method: "tools/call",
      params: { name: toolName, arguments: args },
    },
  };
  const resp = await unixRpcJson(endpoints.mnemedSock, frame, timeoutMs);
  if (!resp || resp.data.ok !== true) {
    return { result: undefined, rttMs: resp?.rttMs ?? 0 };
  }
  const body = resp.data.body as Record<string, unknown> | undefined;
  const result = body?.result as Record<string, unknown> | undefined;
  if (!result) return { result: undefined, rttMs: resp.rttMs };
  if (
    result.structuredContent &&
    typeof result.structuredContent === "object"
  ) {
    return {
      result: result.structuredContent as Record<string, unknown>,
      rttMs: resp.rttMs,
    };
  }
  if (Array.isArray(result.content)) {
    for (const item of result.content) {
      if (
        item &&
        typeof item === "object" &&
        typeof (item as { text?: unknown }).text === "string"
      ) {
        const txt = (item as { text: string }).text;
        try {
          const parsed = JSON.parse(txt);
          if (parsed && typeof parsed === "object") {
            return {
              result: parsed as Record<string, unknown>,
              rttMs: resp.rttMs,
            };
          }
        } catch {
          return { result: { text: txt }, rttMs: resp.rttMs };
        }
      }
    }
  }
  return { result, rttMs: resp.rttMs };
}

export interface MnemedSubscription {
  close: () => void;
}

/**
 * Open a persistent streaming `Subscribe` connection to `mnemed.sock` (`op: "subscribe"`).
 * Delivers real-time invalidation/retraction events in-process with zero polling.
 */
export function subscribeMnemed(
  sockPath: string,
  scope: string,
  onEvent: (event: Record<string, unknown>) => void,
): MnemedSubscription | undefined {
  if (!sockPath || !fs.existsSync(sockPath)) return undefined;
  let closed = false;
  let buf = "";
  const socket = net.createConnection({ path: sockPath });

  socket.on("connect", () => {
    socket.write(`${JSON.stringify({ v: 1, op: "subscribe", scope })}\n`);
  });

  socket.on("data", (chunk) => {
    if (closed) return;
    buf += chunk.toString("utf8");
    let nl = buf.indexOf("\n");
    while (nl >= 0) {
      const line = buf.slice(0, nl).trim();
      buf = buf.slice(nl + 1);
      if (line) {
        try {
          const parsed = JSON.parse(line);
          if (parsed && typeof parsed === "object") {
            onEvent(parsed as Record<string, unknown>);
          }
        } catch {
          // ignore malformed frame
        }
      }
      nl = buf.indexOf("\n");
    }
  });

  socket.on("error", () => {
    closed = true;
    socket.destroy();
  });

  return {
    close: () => {
      closed = true;
      socket.destroy();
    },
  };
}

export async function callVeinGuard(
  endpoints: StackEndpoints,
  filePath: string,
  source?: string,
): Promise<SocketRpcResult | undefined> {
  const req: Record<string, unknown> = { op: "guard", path: filePath };
  if (source !== undefined) req.source = source;
  const resp = await unixRpcJson(endpoints.veinSock, req, 450);
  if (!resp) return undefined;
  const report =
    resp.data.report && typeof resp.data.report === "object"
      ? (resp.data.report as Record<string, unknown>)
      : resp.data;
  return { data: report, rttMs: resp.rttMs };
}

export async function callOctetGuard(
  endpoints: StackEndpoints,
  filePath: string,
  source: string,
): Promise<SocketRpcResult | undefined> {
  const resp = await unixRpcJson(
    endpoints.octetSock,
    { op: "guard", path: filePath, source },
    450,
  );
  if (!resp) return undefined;
  const report =
    resp.data.report && typeof resp.data.report === "object"
      ? (resp.data.report as Record<string, unknown>)
      : resp.data;
  return { data: report, rttMs: resp.rttMs };
}

export async function fetchKiln2Claims(
  endpoints: StackEndpoints,
  timeoutMs = 450,
): Promise<{ claims: ActiveClaim[]; rttMs: number } | undefined> {
  const t0 = performance.now();
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), timeoutMs);
  try {
    const res = await fetch(`${endpoints.kiln2Url}/v1/claims`, {
      signal: ctrl.signal,
      headers: { Accept: "application/json" },
    });
    if (!res.ok) return undefined;
    const json = await res.json();
    return {
      claims: parseKiln2Claims(json),
      rttMs: Math.round(performance.now() - t0),
    };
  } catch {
    return undefined;
  } finally {
    clearTimeout(timer);
  }
}

export function touchKiln2ClaimAsync(
  endpoints: StackEndpoints,
  claimId: string,
  fence: number,
  target: string,
  relPath: string,
): void {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), 500);
  void fetch(`${endpoints.kiln2Url}/v1/claims/touch`, {
    method: "POST",
    signal: ctrl.signal,
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      claim_id: claimId,
      fence,
      target,
      paths: [relPath],
    }),
  })
    .catch(() => {})
    .finally(() => clearTimeout(timer));
}

export function findGitRoot(targetPath: string): string | undefined {
  let cur = fs.existsSync(targetPath)
    ? fs.statSync(targetPath).isDirectory()
      ? targetPath
      : path.dirname(targetPath)
    : path.dirname(targetPath);
  cur = path.resolve(cur);
  while (true) {
    if (fs.existsSync(path.join(cur, ".git"))) return cur;
    const parent = path.dirname(cur);
    if (parent === cur) return undefined;
    cur = parent;
  }
}

export function resolveClaimScopeForFile(
  filePath: string,
): ClaimScope | undefined {
  const root = findGitRoot(filePath);
  if (!root) return undefined;
  const rel = path.relative(root, path.resolve(filePath));
  if (!rel || rel.startsWith("..")) return undefined;
  const gitConfig = path.join(root, ".git", "config");
  if (!fs.existsSync(gitConfig)) return undefined;
  try {
    const raw = fs.readFileSync(gitConfig, "utf8");
    let inOrigin = false;
    for (const line of raw.split("\n")) {
      const trimmed = line.trim();
      if (trimmed.startsWith("[")) {
        inOrigin = trimmed === '[remote "origin"]';
        continue;
      }
      if (inOrigin && /^url\s*=/.test(trimmed)) {
        const url = trimmed.replace(/^url\s*=\s*/, "").trim();
        return inferClaimScopeFromRemote(url, rel);
      }
    }
  } catch {
    return undefined;
  }
  return undefined;
}

export function loadAuthorizedScopes(endpoints: StackEndpoints): string[] {
  for (const rel of [
    "omp-session.json",
    "mnemed-session.json",
    "antigravity-session.json",
  ]) {
    const p = path.join(endpoints.home, ".config", "mneme", rel);
    try {
      if (!fs.existsSync(p)) continue;
      const doc = JSON.parse(fs.readFileSync(p, "utf8"));
      if (Array.isArray(doc?.scopes)) {
        return doc.scopes.filter(
          (s: unknown): s is string => typeof s === "string",
        );
      }
    } catch {
      // try next
    }
  }
  return [];
}

export function detectMantleWrapper(
  endpoints: StackEndpoints,
  repoRoot: string,
): string | undefined {
  const isMantle =
    fs.existsSync(path.join(repoRoot, "mantle.ncl")) ||
    fs.existsSync(path.join(repoRoot, "mantle-project.ncl")) ||
    fs.existsSync(path.join(repoRoot, ".mantle"));
  if (!isMantle) return undefined;
  for (const cand of [
    path.join(endpoints.home, ".local", "bin", "mantle-rustc-wrapper"),
    "/run/current-system/sw/bin/mantle-rustc-wrapper",
  ]) {
    if (fs.existsSync(cand)) return cand;
  }
  return undefined;
}

export function digestText(text: string): string {
  return crypto.createHash("sha256").update(text).digest("hex");
}

export function persistEvidenceBlob(filePath: string, text: string): void {
  try {
    fs.mkdirSync(path.dirname(filePath), { recursive: true });
    if (!fs.existsSync(filePath)) {
      fs.writeFileSync(filePath, text, { mode: 0o600 });
    }
  } catch {
    // fail-open archival
  }
}
