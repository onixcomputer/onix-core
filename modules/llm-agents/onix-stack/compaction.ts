/**
 * Pure Functional Core retraction-aware Shelley + Proof-Evidence compactor.
 *
 * Grounded in `OnixResearch/memory-lab` suites #7 (proof-evidence compaction),
 * #15 (compaction regimes), and #21 (Shelley auto-compaction):
 * - Collapses verbose historical tool outputs into structured BLAKE3/SHA-256
 *   evidence stubs pointing to immutable archive files instead of lossy prose.
 * - Preserves pinned invariants and recent turns intact.
 * - Propagates Mneme retraction tombstones so invalidated claims never
 *   resurface as zombie facts after compaction.
 */

export interface ContextMessage {
  role: string;
  content: unknown;
  toolName?: string;
  customType?: string;
  timestamp?: number;
  [key: string]: unknown;
}

export interface RetractionTombstone {
  id: string;
  revision: number;
  reason?: string;
}

export interface CompactionOptions {
  thresholdBytes: number;
  preserveRecentCount: number;
  minToolOutputBytes: number;
  tombstones: readonly RetractionTombstone[];
  pinnedInvariants: readonly string[];
  digestFn: (text: string) => string;
  archivePathForDigest: (digest: string) => string;
}

export interface ArchivedEvidence {
  digest: string;
  path: string;
  text: string;
}

export interface CompactionResult {
  compacted: boolean;
  messages: ContextMessage[];
  originalBytes: number;
  compactedBytes: number;
  collapsedCount: number;
  tombstonesApplied: number;
  archives: ArchivedEvidence[];
}

function messageText(content: unknown): string {
  if (typeof content === "string") return content;
  if (Array.isArray(content)) {
    return content
      .map((part) => {
        if (typeof part === "string") return part;
        if (
          part &&
          typeof part === "object" &&
          typeof (part as { text?: unknown }).text === "string"
        ) {
          return (part as { text: string }).text;
        }
        return JSON.stringify(part);
      })
      .join("\n");
  }
  if (content === null || content === undefined) return "";
  return JSON.stringify(content);
}

export function estimateContextBytes(
  messages: readonly ContextMessage[],
): number {
  let total = 0;
  for (const m of messages) {
    total += messageText(m.content).length + 32;
  }
  return total;
}

function applyTombstones(
  text: string,
  tombstones: readonly RetractionTombstone[],
): { text: string; hits: number } {
  if (tombstones.length === 0 || !text) return { text, hits: 0 };
  let hits = 0;
  const matched: string[] = [];
  for (const t of tombstones) {
    if (!t.id || !text.includes(t.id)) continue;
    const marker = `[RETRACTED in Mneme rev ${t.revision}: ${t.id}]`;
    if (text.includes(marker)) continue;
    hits += 1;
    matched.push(t.reason ? `${marker} (${t.reason})` : marker);
  }
  if (matched.length === 0) return { text, hits: 0 };
  return {
    text: `${matched.join("\n")}\n${text}`,
    hits,
  };
}

export function compactContextMessages(
  messages: readonly ContextMessage[],
  opts: CompactionOptions,
): CompactionResult {
  const originalBytes = estimateContextBytes(messages);
  const archives: ArchivedEvidence[] = [];
  let collapsedCount = 0;
  let tombstonesApplied = 0;

  const needsSizeCompaction = originalBytes > opts.thresholdBytes;
  const cutoffIndex = Math.max(0, messages.length - opts.preserveRecentCount);

  if (!needsSizeCompaction && opts.tombstones.length === 0) {
    return {
      compacted: false,
      messages: [...messages],
      originalBytes,
      compactedBytes: originalBytes,
      collapsedCount: 0,
      tombstonesApplied: 0,
      archives: [],
    };
  }

  const out: ContextMessage[] = [];
  for (let i = 0; i < messages.length; i++) {
    const msg = messages[i];
    const raw = messageText(msg.content);

    // 1. Always propagate Mneme retraction tombstones regardless of age/size.
    const { text: tombstoned, hits } = applyTombstones(raw, opts.tombstones);
    tombstonesApplied += hits;

    // 2. Collapse verbose older tool outputs into structured proof-evidence handles.
    const isOldToolResult =
      needsSizeCompaction &&
      i < cutoffIndex &&
      (msg.role === "toolResult" || msg.role === "tool") &&
      raw.length >= opts.minToolOutputBytes &&
      !raw.startsWith("[onix-evidence:");

    if (isOldToolResult) {
      const digest = opts.digestFn(raw);
      const archivePath = opts.archivePathForDigest(digest);
      archives.push({ digest, path: archivePath, text: raw });
      collapsedCount += 1;
      const firstLine =
        raw
          .split("\n")
          .find((l) => l.trim().length > 0)
          ?.slice(0, 140) ?? "";
      const stub =
        `[onix-evidence:${digest.slice(0, 16)} tool=${msg.toolName ?? "tool"} bytes=${raw.length} archive=${archivePath}]\n` +
        `summary: ${firstLine}` +
        (hits > 0
          ? `\n${tombstoned.split("\n").slice(0, hits).join("\n")}`
          : "");
      out.push({
        ...msg,
        content: [{ type: "text", text: stub }],
      });
      continue;
    }

    if (hits > 0) {
      out.push({
        ...msg,
        content:
          typeof msg.content === "string"
            ? tombstoned
            : [{ type: "text", text: tombstoned }],
      });
    } else {
      out.push(msg);
    }
  }

  // 3. If size compaction ran and we have pinned invariants, ensure they stay anchored.
  if (collapsedCount > 0 && opts.pinnedInvariants.length > 0) {
    const pinBlock = [
      "[OnixStack Pinned Invariants — Retraction-Clean Compaction]",
      ...opts.pinnedInvariants.map((inv) => `- ${inv}`),
    ].join("\n");
    const alreadyPinned = out.some(
      (m) =>
        m.customType === "onix-compaction-pins" &&
        messageText(m.content) === pinBlock,
    );
    if (!alreadyPinned) {
      out.push({
        role: "custom",
        customType: "onix-compaction-pins",
        content: pinBlock,
        display: false,
        timestamp: 0,
      });
    }
  }

  const compactedBytes = estimateContextBytes(out);
  return {
    compacted: collapsedCount > 0 || tombstonesApplied > 0,
    messages: out,
    originalBytes,
    compactedBytes,
    collapsedCount,
    tombstonesApplied,
    archives,
  };
}
