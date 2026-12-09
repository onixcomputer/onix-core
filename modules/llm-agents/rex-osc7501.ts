// Rex OSC 7501 + OSC 9;4 telemetry and OSC 7577 Program Resume for interactive
// OMP sessions running inside Rex.
// Compatible with both OMP 18.3.x and 18.12+/18.22+ ExtensionAPI surfaces.
import { createHash } from "node:crypto";
import { closeSync, openSync, writeSync } from "node:fs";
import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";

type Osc7501State = "idle" | "working" | "done" | "blocked" | "error";
type Osc7501Kind = "permission" | "question" | "auth";

const MAX_TITLE_LEN = 48;
const MAX_MSG_LEN = 64;
const UUID_RE =
  /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;

function isRexSession(): boolean {
  return Boolean(process.env.REX_SESSION || process.env.REX_BLOCK);
}

function isMainAgent(ctx: ExtensionContext): boolean {
  const agent = (ctx as { agent?: { kind?: string } }).agent;
  return (agent?.kind ?? "main") === "main";
}

function sanitizeField(value: string, maxLen: number): string {
  return value
    .replace(/[\x00-\x1f\x7f\x80-\x9f]/g, " ")
    .replace(/;/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, maxLen);
}

function writeTty(sequence: string): void {
  let fd: number | undefined;
  try {
    fd = openSync("/dev/tty", "w");
    writeSync(fd, sequence);
  } catch {
    // Non-TTY / headless runs have no /dev/tty; never fail the session.
  } finally {
    if (fd !== undefined) {
      try {
        closeSync(fd);
      } catch {
        // Ignore close errors.
      }
    }
  }
}

function emitOsc94(state: 0 | 2 | 3 | 4): void {
  writeTty(`\x1b]9;4;${state}\x07`);
}

function emitOsc7501(
  state: Osc7501State,
  opts?: { kind?: Osc7501Kind; title?: string; msg?: string },
): void {
  const parts = [`state=${state}`, "app=omp"];
  if (opts?.kind) parts.push(`kind=${opts.kind}`);
  if (opts?.title) {
    const title = sanitizeField(opts.title, MAX_TITLE_LEN);
    if (title) parts.push(`title=${Buffer.from(title, "utf8").toString("base64")}`);
  }
  if (opts?.msg) {
    const msg = sanitizeField(opts.msg, MAX_MSG_LEN);
    if (msg) parts.push(`msg=${Buffer.from(msg, "utf8").toString("base64")}`);
  }
  writeTty(`\x1b]7501;${parts.join(":")}\x07`);
}

function emitOsc7577(ctx: ExtensionContext): void {
  const token = process.env.OSC7577_TOKEN;
  if (!token) return;

  const sessionManager = (
    ctx as {
      sessionManager?: {
        getSessionId?: () => unknown;
        getCwd?: () => unknown;
      };
    }
  ).sessionManager;
  const sessionId = sessionManager?.getSessionId?.();
  if (typeof sessionId !== "string" || !UUID_RE.test(sessionId)) return;

  const rawCwd =
    sessionManager?.getCwd?.() ??
    (ctx as { cwd?: unknown }).cwd ??
    process.cwd();
  const cwd = typeof rawCwd === "string" ? rawCwd : "";

  const now = Math.floor(Date.now() / 1000);
  const argv = ["omp", "--resume", sessionId]
    .map((arg) => Buffer.from(arg, "utf8").toString("base64"))
    .join(",");
  let body = `pid=${process.pid}:time=${now}:argv=${argv}`;
  if (cwd) {
    body += `:cwd=${Buffer.from(cwd, "utf8").toString("base64")}`;
  }
  const mac = createHash("sha256")
    .update(`${body}:${token}`, "utf8")
    .digest("hex");
  writeTty(`\x1b]7577;${body}:mac=${mac}\x1b\\`);
}

function lastAssistantOutcome(
  messages: unknown[],
): { stopReason?: string; errorMessage?: string } {
  for (let i = messages.length - 1; i >= 0; i--) {
    const msg = messages[i];
    if (
      msg !== null &&
      typeof msg === "object" &&
      (msg as { role?: unknown }).role === "assistant"
    ) {
      const assistant = msg as { stopReason?: unknown; errorMessage?: unknown };
      return {
        stopReason:
          typeof assistant.stopReason === "string"
            ? assistant.stopReason
            : undefined,
        errorMessage:
          typeof assistant.errorMessage === "string"
            ? assistant.errorMessage
            : undefined,
      };
    }
  }
  return {};
}

export default function rexOsc7501(pi: ExtensionAPI) {
  if (!isRexSession()) return;

  let currentTitle = "omp";

  pi.on("session_start", (_event, ctx) => {
    if (!isMainAgent(ctx)) return;
    emitOsc7577(ctx);
  });

  pi.on("session_switch", (_event, ctx) => {
    if (!isMainAgent(ctx)) return;
    emitOsc7577(ctx);
  });

  pi.on("before_agent_start", (event, ctx) => {
    if (!isMainAgent(ctx)) return;
    currentTitle = sanitizeField(event.prompt, MAX_TITLE_LEN) || "omp";
  });

  pi.on("agent_start", (_event, ctx) => {
    if (!isMainAgent(ctx)) return;
    emitOsc7577(ctx);
    emitOsc94(3);
    emitOsc7501("working", { title: currentTitle });
  });

  pi.on("tool_execution_start", (event, ctx) => {
    if (!isMainAgent(ctx)) return;
    if (event.toolName === "ask") {
      emitOsc94(4);
      emitOsc7501("blocked", {
        kind: "question",
        title: currentTitle,
        msg: "waiting for answer",
      });
      return;
    }
    emitOsc94(3);
    emitOsc7501("working", {
      title: currentTitle,
      msg: event.toolName,
    });
  });

  pi.on("tool_execution_end", (event, ctx) => {
    if (!isMainAgent(ctx)) return;
    if (event.toolName === "ask") {
      emitOsc94(3);
      emitOsc7501("working", { title: currentTitle });
    }
  });

  pi.on("tool_approval_requested", (event, ctx) => {
    if (!isMainAgent(ctx)) return;
    emitOsc94(4);
    emitOsc7501("blocked", {
      kind: "permission",
      title: currentTitle,
      msg: event.reason || event.toolName,
    });
  });

  pi.on("tool_approval_resolved", (_event, ctx) => {
    if (!isMainAgent(ctx)) return;
    emitOsc94(3);
    emitOsc7501("working", { title: currentTitle });
  });

  pi.on("plan_review_requested", (event, ctx) => {
    if (!isMainAgent(ctx)) return;
    emitOsc94(4);
    emitOsc7501("blocked", {
      kind: "question",
      title: event.title || currentTitle,
      msg: "plan review",
    });
  });

  pi.on("plan_review_resolved", (_event, ctx) => {
    if (!isMainAgent(ctx)) return;
    emitOsc94(3);
    emitOsc7501("working", { title: currentTitle });
  });

  pi.on("agent_end", (event, ctx) => {
    if (!isMainAgent(ctx) || event.willContinue) return;
    emitOsc7577(ctx);
    emitOsc94(0);
    const { stopReason, errorMessage } = lastAssistantOutcome(event.messages);
    if (stopReason === "error") {
      emitOsc7501("error", {
        title: currentTitle,
        msg: errorMessage || "agent error",
      });
    } else if (stopReason === "aborted") {
      emitOsc7501("idle", { title: currentTitle });
    } else {
      emitOsc7501("done", { title: currentTitle });
    }
  });

  pi.on("session_shutdown", (_event, ctx) => {
    if (!isMainAgent(ctx)) return;
    emitOsc94(0);
    emitOsc7501("idle");
  });
}
