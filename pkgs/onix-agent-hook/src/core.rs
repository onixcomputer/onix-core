//! Pure Functional Core (zero filesystem, network, clock, or environment I/O).
//!
//! All decision logic for `agy` / `claude` / `codex` hook events, `kiln2` claim fence evaluation,
//! Mantle CAS command rewriting, COW Mneme branch prompt injection, and `Stop` warrant aggregation
//! lives here so it can be deterministically unit-tested and self-tested in `<1ms`.

use crate::json::Json;

pub const MAX_MSG_CHARS: usize = 3500;
pub const MAX_INMEM_FILE_BYTES: usize = 512 * 1024;
pub const MAX_STRICT_STOP_CONTINUATIONS: u32 = 2;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Harness {
    Antigravity,
    Claude,
    Codex,
}

impl Harness {
    pub fn parse_flag(arg: &str) -> Option<Self> {
        match arg {
            "--antigravity" => Some(Self::Antigravity),
            "--claude" => Some(Self::Claude),
            "--codex" => Some(Self::Codex),
            _ => None,
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Antigravity => "antigravity",
            Self::Claude => "claude",
            Self::Codex => "codex",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EnforcementMode {
    Advisory,
    Hybrid,
    Strict,
}

impl EnforcementMode {
    pub fn parse(raw: &str) -> Self {
        match raw.trim().to_ascii_lowercase().as_str() {
            "advisory" => Self::Advisory,
            "strict" => Self::Strict,
            _ => Self::Hybrid,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Finding {
    pub kind: String,
    pub symbol: String,
    pub line: String,
    pub detail: String,
    pub canonical_import: Option<String>,
    pub replacement: Option<String>,
    pub blocking: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ClaimScope {
    pub target: String,
    pub unit: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ActiveClaim {
    pub claim_id: String,
    pub session_id: String,
    pub host: String,
    pub fence: i64,
    pub scopes: Vec<ClaimScope>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Kiln2Verdict {
    Conflict {
        want: ClaimScope,
        holder_session: String,
        holder_claim_id: String,
        conflicting_scope: ClaimScope,
    },
    Covered {
        claim_id: String,
        fence: i64,
        want: ClaimScope,
    },
    Unclaimed {
        want: ClaimScope,
    },
}

pub fn sanitize_id(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len().min(64));
    for ch in raw.chars().take(64) {
        if ch.is_ascii_alphanumeric() || ch == '_' || ch == '-' {
            out.push(ch);
        } else {
            out.push('_');
        }
    }
    if out.is_empty() {
        "default".to_owned()
    } else {
        out
    }
}

pub fn extract_conv_id(payload: &Json) -> String {
    let raw = payload
        .get_str("conversationId")
        .or_else(|| payload.get_str("session_id"))
        .unwrap_or("default");
    sanitize_id(raw)
}

pub fn extract_tool_info(harness: Harness, payload: &Json) -> (String, Json) {
    match harness {
        Harness::Antigravity => {
            if let Some(tc) = payload.get("toolCall") {
                let name = tc.get_str("name").unwrap_or("").to_owned();
                let args = tc.get("args").cloned().unwrap_or_else(Json::obj);
                return (name, args);
            }
            (String::new(), Json::obj())
        }
        Harness::Claude | Harness::Codex => {
            let name = payload.get_str("tool_name").unwrap_or("").to_owned();
            let args = payload.get("tool_input").cloned().unwrap_or_else(Json::obj);
            (name, args)
        }
    }
}

pub fn extract_target_path(args: &Json) -> Option<String> {
    args.get_str("Path")
        .or_else(|| args.get_str("file_path"))
        .or_else(|| args.get_str("path"))
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned)
}

pub fn is_guarded_code_ext(path: &str) -> bool {
    let lower = path.to_ascii_lowercase();
    lower.ends_with(".rs")
        || lower.ends_with(".ncl")
        || lower.ends_with(".nssa")
        || lower.ends_with(".mneme")
        || lower.ends_with(".adoc")
}

pub fn is_lattice_workflow_path(path: &str) -> bool {
    let lower = path.to_ascii_lowercase();
    if !lower.ends_with(".ncl") {
        return false;
    }
    let file_name = path.rsplit('/').next().unwrap_or(path);
    if file_name.starts_with("shared") {
        return false;
    }
    path.split('/').any(|seg| seg == "workflows")
}

pub fn build_proposed_source(
    tool_name: &str,
    args: &Json,
    existing: Option<&str>,
) -> Option<String> {
    let lower = tool_name.to_ascii_lowercase();
    if lower == "write_file" || lower == "write" {
        return args
            .get_str("Content")
            .or_else(|| args.get_str("content"))
            .map(ToOwned::to_owned);
    }
    if lower == "edit_file" || lower == "edit" {
        let base = existing?;
        let old = args
            .get_str("Target")
            .or_else(|| args.get_str("old_string"))?;
        let new = args
            .get_str("Replacement")
            .or_else(|| args.get_str("new_string"))?;
        if old.is_empty() || !base.contains(old) {
            return None;
        }
        if lower == "edit" && !args.get_bool("replace_all").unwrap_or(false) {
            return Some(base.replacen(old, new, 1));
        }
        return Some(base.replace(old, new));
    }
    None
}

pub fn repo_extra_scopes(repo_lower: &str) -> &'static [&'static str] {
    match repo_lower {
        "workday-rs" => &["project:workday-dev", "project:ksi"],
        _ => &[],
    }
}

pub fn resolve_target_scopes(repo_lower: &str, authorized: &[String]) -> Vec<String> {
    let mut candidates = vec![format!("project:{repo_lower}")];
    for extra in repo_extra_scopes(repo_lower) {
        candidates.push((*extra).to_owned());
    }
    if authorized.iter().any(|s| s == "project:onixresearch") {
        candidates.push("project:onixresearch".to_owned());
    }
    let mut out = Vec::new();
    for cand in candidates {
        if authorized.iter().any(|a| a == &cand) && !out.contains(&cand) {
            out.push(cand);
        }
    }
    out
}

pub fn parse_scope_str(raw: &str) -> Option<ClaimScope> {
    let trimmed = raw.trim();
    let mut parts = trimmed.splitn(2, char::is_whitespace);
    let target = parts.next()?.trim();
    let unit = parts.next()?.trim();
    if target.is_empty() || unit.is_empty() {
        return None;
    }
    Some(ClaimScope {
        target: target.to_owned(),
        unit: unit.to_owned(),
    })
}

fn path_is_prefix(prefix: &str, candidate: &str) -> bool {
    if let Some(rest) = candidate.strip_prefix(prefix) {
        rest.starts_with('/')
    } else {
        false
    }
}

pub fn scope_covers(outer: &ClaimScope, inner: &ClaimScope) -> bool {
    outer.target == inner.target
        && (outer.unit == "."
            || outer.unit == inner.unit
            || path_is_prefix(&outer.unit, &inner.unit))
}

pub fn scope_overlaps(a: &ClaimScope, b: &ClaimScope) -> bool {
    a.target == b.target
        && (a.unit == "."
            || b.unit == "."
            || a.unit == b.unit
            || path_is_prefix(&a.unit, &b.unit)
            || path_is_prefix(&b.unit, &a.unit))
}

pub fn parse_kiln2_claims(view: &Json) -> Vec<ActiveClaim> {
    let Some(arr) = view.get_array("claims") else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for item in arr {
        let claim_id = item.get_str("claim_id").unwrap_or("").to_owned();
        let session_id = item.get_str("session_id").unwrap_or("").to_owned();
        let host = item.get_str("host").unwrap_or("").to_owned();
        let fence = item.get_i64("fence").unwrap_or(0);
        let mut scopes = Vec::new();
        if let Some(raw_scopes) = item.get_array("scopes") {
            for s in raw_scopes {
                if let Some(text) = s.as_str() {
                    if let Some(parsed) = parse_scope_str(text) {
                        scopes.push(parsed);
                    }
                }
            }
        }
        out.push(ActiveClaim {
            claim_id,
            session_id,
            host,
            fence,
            scopes,
        });
    }
    out
}

pub fn evaluate_kiln2_claims(
    claims: &[ActiveClaim],
    want: &ClaimScope,
    own_holder: Option<&str>,
) -> Kiln2Verdict {
    let mut covered: Option<(String, i64)> = None;
    for claim in claims {
        let is_own = own_holder.is_some_and(|h| !h.is_empty() && claim.session_id == h);
        for cs in &claim.scopes {
            if is_own {
                if scope_covers(cs, want) {
                    covered = Some((claim.claim_id.clone(), claim.fence));
                }
            } else if scope_overlaps(cs, want) {
                return Kiln2Verdict::Conflict {
                    want: want.clone(),
                    holder_session: claim.session_id.clone(),
                    holder_claim_id: claim.claim_id.clone(),
                    conflicting_scope: cs.clone(),
                };
            }
        }
    }
    if let Some((claim_id, fence)) = covered {
        Kiln2Verdict::Covered {
            claim_id,
            fence,
            want: want.clone(),
        }
    } else {
        Kiln2Verdict::Unclaimed { want: want.clone() }
    }
}

/// Infer `<owner>/<repo>` and repo-relative unit from a Git remote URL and relative path.
pub fn infer_claim_scope_from_remote(remote_url: &str, rel_path: &str) -> Option<ClaimScope> {
    let trimmed = remote_url.trim().trim_end_matches(".git");
    let owner_repo = if let Some(rest) = trimmed.strip_prefix("git@github.com:") {
        rest
    } else if let Some(idx) = trimmed.find("github.com/") {
        &trimmed[idx + "github.com/".len()..]
    } else {
        return None;
    };
    let mut segs = owner_repo.split('/');
    let owner = segs.next()?;
    let repo = segs.next()?;
    if owner.is_empty() || repo.is_empty() {
        return None;
    }
    let clean_rel = rel_path.trim_start_matches("./").trim_start_matches('/');
    if clean_rel.is_empty() {
        return None;
    }
    Some(ClaimScope {
        target: format!("{owner}/{repo}"),
        unit: clean_rel.to_owned(),
    })
}

pub fn classify_vein_findings(report: &Json, pre_write: bool) -> Vec<Finding> {
    let Some(items) = report.get_array("findings") else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for f in items {
        let kind = f.get_str("kind").unwrap_or("");
        let witness = f.get_str("full_input_witness").unwrap_or("");
        let jaccard = f.get("jaccard").and_then(Json::as_f64).unwrap_or(0.0);
        let blocking = kind == "weaker-drift" && !witness.is_empty();
        let include = if pre_write {
            blocking
        } else {
            matches!(kind, "weaker-drift" | "effect-leak")
                || (kind == "duplicate-primitive" && jaccard >= 0.90)
        };
        if !include {
            continue;
        }
        let line = f
            .get_i64("line")
            .map(|n| n.to_string())
            .unwrap_or_else(|| "?".to_owned());
        let replacement = f
            .get("suggested_repair")
            .and_then(|r| r.get_str("replacement"))
            .map(ToOwned::to_owned);
        out.push(Finding {
            kind: kind.to_owned(),
            symbol: f.get_str("symbol").unwrap_or("?").to_owned(),
            line,
            detail: witness.to_owned(),
            canonical_import: f.get_str("canonical_import").map(ToOwned::to_owned),
            replacement,
            blocking,
        });
    }
    out
}

pub fn classify_octet_findings(report: &Json, pre_write: bool) -> Vec<Finding> {
    let Some(items) = report.get_array("findings") else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for f in items {
        let rid = f.get_str("rule_id").unwrap_or("");
        let is_tier0 = matches!(
            rid,
            "octet.guard.impure_core_io"
                | "octet.guard.ambient_clock"
                | "octet.guard.no_todo"
                | "octet.guard.nssa_unbounded_loop"
                | "octet.guard.nssa_forbidden_construct"
        );
        let is_blocking_mneme = (rid.starts_with("mneme.") || rid.starts_with("legacy."))
            && f.get_str("severity")
                .is_some_and(|s| s.eq_ignore_ascii_case("error"));
        let blocking = is_tier0 || is_blocking_mneme;
        let include = if pre_write {
            blocking
        } else {
            matches!(
                rid,
                "octet.guard.raw_quantity_primitive"
                    | "octet.guard.nickel_bare_quantity"
                    | "octet.guard.nickel_syntax"
                    | "octet.guard.nssa_missing_precondition"
            ) || rid.starts_with("legacy.")
                || rid.starts_with("chaoscontrol.")
                || rid.starts_with("mneme.")
        };
        if !include {
            continue;
        }
        let line = f
            .get_i64("line")
            .map(|n| n.to_string())
            .unwrap_or_else(|| "?".to_owned());
        out.push(Finding {
            kind: rid.to_owned(),
            symbol: f.get_str("symbol").unwrap_or("octet-guard").to_owned(),
            line,
            detail: f.get_str("message").unwrap_or("").to_owned(),
            canonical_import: None,
            replacement: f.get_str("replacement_hint").map(ToOwned::to_owned),
            blocking,
        });
    }
    out
}

pub fn format_findings(
    target: &str,
    elapsed_ms: i64,
    findings: &[Finding],
    pre_write: bool,
) -> String {
    let prefix = if pre_write {
        "Blocked shift-left violation BEFORE write"
    } else {
        "Shift-left guard flagged high-signal issue(s)"
    };
    let mut lines = vec![format!("{prefix} in `{target}` ({elapsed_ms}ms):")];
    for f in findings.iter().take(5) {
        let mut parts = vec![format!("- [{}] `{}` (L{})", f.kind, f.symbol, f.line)];
        if let Some(imp) = &f.canonical_import {
            parts.push(format!("reuse `{imp}`"));
        }
        if !f.detail.is_empty() {
            let truncated: String = f.detail.chars().take(120).collect();
            parts.push(format!("detail=`{truncated}`"));
        }
        if let Some(rep) = &f.replacement {
            let truncated: String = rep.chars().take(80).collect();
            parts.push(format!("fix=`{truncated}`"));
        }
        lines.push(parts.join(" — "));
    }
    if !pre_write && (target.ends_with(".rs") || target.ends_with(".ncl")) {
        lines.push(format!(
            "Run `vein guard --fix {target}` or `cargo-octet guard --fix {target}` to auto-heal."
        ));
    }
    let joined = lines.join("\n");
    joined.chars().take(MAX_MSG_CHARS).collect()
}

/// Pure Mantle CAS Cargo command rewriter.
///
/// Rewrites top-level `cargo build|test|check|clippy|nextest` invocations inside Mantle-enabled
/// repos to inject `RUSTC_WRAPPER` and `MANTLE_RUST_CACHE_CAS_URL` when not already present.
pub fn rewrite_cargo_for_mantle(
    command: &str,
    mantle_enabled_repo: bool,
    wrapper_bin: &str,
    cas_url: &str,
    session_target_dir: &str,
) -> Option<String> {
    if !mantle_enabled_repo || wrapper_bin.is_empty() || cas_url.is_empty() {
        return None;
    }
    let trimmed = command.trim();
    if trimmed.is_empty()
        || trimmed.contains("RUSTC_WRAPPER=")
        || trimmed.contains("MANTLE_RUST_CACHE_CAS_URL=")
        || trimmed.contains("mantle_shell.nu")
    {
        return None;
    }
    let is_cargo_cmd = trimmed.starts_with("cargo ")
        || trimmed.contains("&& cargo ")
        || trimmed.contains("; cargo ");
    if !is_cargo_cmd {
        return None;
    }
    let subcmd_match = [
        "cargo build",
        "cargo test",
        "cargo check",
        "cargo clippy",
        "cargo nextest",
    ]
    .iter()
    .any(|pat| trimmed.contains(pat));
    if !subcmd_match {
        return None;
    }
    let mut env_prefix = format!(
        "RUSTC_WRAPPER={} MANTLE_RUST_CACHE_CAS_URL={}",
        shell_quote(wrapper_bin),
        shell_quote(cas_url)
    );
    if !trimmed.contains("CARGO_TARGET_DIR=") && !session_target_dir.is_empty() {
        env_prefix.push_str(&format!(
            " CARGO_TARGET_DIR={} CARGO_INCREMENTAL=0",
            shell_quote(session_target_dir)
        ));
    }
    Some(format!("{env_prefix} {trimmed}"))
}

fn shell_quote(s: &str) -> String {
    if s.bytes()
        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'/' | b'-' | b'_' | b'.' | b':' | b'='))
    {
        s.to_owned()
    } else {
        format!("'{}'", s.replace('\'', "'\\''"))
    }
}

/// Append COW Mneme epistemic branch guidance to `invoke_subagent` / `swarm` worker prompts.
pub fn inject_branch_hint(original: &str, scope: &str, branch_name: &str) -> String {
    if original.contains(branch_name) {
        return original.to_owned();
    }
    format!(
        "{original}\n\n[OnixStack COW Mneme Branch]\nScope: `{scope}` | Epistemic branch: `{branch_name}`.\nRecord speculative hypotheses and negative results in this isolated branch (`mneme_branch_*`); do not mutate parent scope beliefs directly."
    )
}

/// Build an Antigravity `PreToolUse` JSON response.
pub fn pre_tool_response(
    harness: Harness,
    decision: &str,
    reason: Option<&str>,
    overwrite: Option<Json>,
) -> Json {
    match harness {
        Harness::Antigravity => {
            let mut obj = Json::from_pairs([("decision", Json::Str(decision.to_owned()))]);
            if let Some(r) = reason {
                obj.insert("reason", Json::Str(r.to_owned()));
            }
            if let Some(ov) = overwrite {
                obj.insert("overwrite", ov);
            }
            obj
        }
        Harness::Claude | Harness::Codex => {
            if decision == "allow" {
                Json::obj()
            } else {
                Json::from_pairs([(
                    "hookSpecificOutput",
                    Json::from_pairs([
                        ("hookEventName", Json::Str("PreToolUse".to_owned())),
                        ("permissionDecision", Json::Str(decision.to_owned())),
                        (
                            "permissionDecisionReason",
                            Json::Str(reason.unwrap_or("").to_owned()),
                        ),
                    ]),
                )])
            }
        }
    }
}

/// Build an Antigravity `Stop` hook decision respecting `EnforcementMode` and continuation bounds.
pub fn stop_decision(mode: EnforcementMode, forced_count: u32, failures: &[String]) -> Json {
    if failures.is_empty() {
        return Json::obj();
    }
    let summary = format!(
        "OnixStack Stop epistemic/Cairn check ({}):\n{}",
        match mode {
            EnforcementMode::Strict => "strict gate",
            EnforcementMode::Hybrid => "hybrid advisory",
            EnforcementMode::Advisory => "advisory",
        },
        failures
            .iter()
            .take(5)
            .map(|f| format!("- {f}"))
            .collect::<Vec<_>>()
            .join("\n")
    );
    if mode == EnforcementMode::Strict && forced_count < MAX_STRICT_STOP_CONTINUATIONS {
        Json::from_pairs([
            ("decision", Json::Str("continue".to_owned())),
            ("reason", Json::Str(summary)),
        ])
    } else {
        // Hybrid / Advisory mode or continuation bound reached: do not trap the loop.
        Json::obj()
    }
}

/// Build a provisional `mneme_propose_consolidation` argument payload (never auto-promoted).
pub fn build_consolidation_proposal(
    request_id: &str,
    scope: &str,
    title: &str,
    summary: &str,
    evidence_refs: &[String],
    source_tag: &str,
) -> Json {
    let refs = Json::Array(evidence_refs.iter().map(|r| Json::Str(r.clone())).collect());
    let proposal = Json::from_pairs([
        ("kind", Json::Str("agent-session-discovery".to_owned())),
        ("title", Json::Str(title.chars().take(160).collect())),
        ("summary", Json::Str(summary.chars().take(1200).collect())),
        ("source", Json::Str(source_tag.to_owned())),
        ("evidence_refs", refs),
        ("provisional", Json::Bool(true)),
    ]);
    Json::from_pairs([
        ("contract_version", Json::Int(1)),
        ("request_id", Json::Str(request_id.to_owned())),
        ("scope", Json::Str(scope.to_owned())),
        ("proposal", proposal),
    ])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kiln2_detects_conflict_covered_and_unclaimed() {
        let claims = vec![
            ActiveClaim {
                claim_id: "claim-000010".to_owned(),
                session_id: "other-agent".to_owned(),
                host: "britton-desktop".to_owned(),
                fence: 5,
                scopes: vec![ClaimScope {
                    target: "onixcomputer/onix-core".to_owned(),
                    unit: "modules/llm-agents".to_owned(),
                }],
            },
            ActiveClaim {
                claim_id: "claim-000011".to_owned(),
                session_id: "self-agent".to_owned(),
                host: "britton-desktop".to_owned(),
                fence: 6,
                scopes: vec![ClaimScope {
                    target: "onixcomputer/onix-core".to_owned(),
                    unit: "pkgs/onix-agent-hook".to_owned(),
                }],
            },
        ];

        let conflict_want = ClaimScope {
            target: "onixcomputer/onix-core".to_owned(),
            unit: "modules/llm-agents/default.nix".to_owned(),
        };
        assert!(matches!(
            evaluate_kiln2_claims(&claims, &conflict_want, Some("self-agent")),
            Kiln2Verdict::Conflict { holder_session, .. } if holder_session == "other-agent"
        ));

        let covered_want = ClaimScope {
            target: "onixcomputer/onix-core".to_owned(),
            unit: "pkgs/onix-agent-hook/src/core.rs".to_owned(),
        };
        assert!(matches!(
            evaluate_kiln2_claims(&claims, &covered_want, Some("self-agent")),
            Kiln2Verdict::Covered { claim_id, fence: 6, .. } if claim_id == "claim-000011"
        ));

        let unclaimed_want = ClaimScope {
            target: "onixcomputer/onix-core".to_owned(),
            unit: "modules/rex/default.nix".to_owned(),
        };
        assert!(matches!(
            evaluate_kiln2_claims(&claims, &unclaimed_want, Some("self-agent")),
            Kiln2Verdict::Unclaimed { .. }
        ));
    }

    #[test]
    fn mantle_cargo_rewrite_positive_and_negative() {
        let rewritten = rewrite_cargo_for_mantle(
            "cargo test --workspace",
            true,
            "/usr/bin/mantle-rustc-wrapper",
            "http://127.0.0.1:7780",
            "/tmp/onix-target-abc",
        )
        .expect("should rewrite");
        assert!(rewritten.contains("RUSTC_WRAPPER=/usr/bin/mantle-rustc-wrapper"));
        assert!(rewritten.contains("MANTLE_RUST_CACHE_CAS_URL=http://127.0.0.1:7780"));
        assert!(rewritten.contains("CARGO_TARGET_DIR=/tmp/onix-target-abc"));

        // Negative: non-mantle repo untouched
        assert!(
            rewrite_cargo_for_mantle(
                "cargo test",
                false,
                "/usr/bin/mantle-rustc-wrapper",
                "http://127.0.0.1:7780",
                "/tmp/t"
            )
            .is_none()
        );

        // Negative: already wrapped untouched
        assert!(
            rewrite_cargo_for_mantle(
                "RUSTC_WRAPPER=sccache cargo test",
                true,
                "/usr/bin/mantle-rustc-wrapper",
                "http://127.0.0.1:7780",
                "/tmp/t"
            )
            .is_none()
        );

        // Negative: non-cargo command untouched
        assert!(
            rewrite_cargo_for_mantle(
                "git status",
                true,
                "/usr/bin/mantle-rustc-wrapper",
                "http://127.0.0.1:7780",
                "/tmp/t"
            )
            .is_none()
        );
    }

    #[test]
    fn stop_decision_respects_hybrid_and_strict_bounds() {
        let fails = vec!["mneme_audit_warrant: unverified claim".to_owned()];
        assert_eq!(
            stop_decision(EnforcementMode::Hybrid, 0, &fails),
            Json::obj()
        );
        let strict_go = stop_decision(EnforcementMode::Strict, 0, &fails);
        assert_eq!(strict_go.get_str("decision"), Some("continue"));
        // Bounded: does not force beyond MAX_STRICT_STOP_CONTINUATIONS
        assert_eq!(
            stop_decision(
                EnforcementMode::Strict,
                MAX_STRICT_STOP_CONTINUATIONS,
                &fails
            ),
            Json::obj()
        );
    }

    #[test]
    fn infer_claim_scope_handles_ssh_and_https() {
        let ssh = infer_claim_scope_from_remote(
            "git@github.com:onixcomputer/onix-core.git",
            "modules/llm-agents/default.nix",
        )
        .expect("ssh remote");
        assert_eq!(ssh.target, "onixcomputer/onix-core");
        assert_eq!(ssh.unit, "modules/llm-agents/default.nix");

        let https = infer_claim_scope_from_remote(
            "https://github.com/OnixResearch/mneme.git",
            "./crates/mneme-cli/src/main.rs",
        )
        .expect("https remote");
        assert_eq!(https.target, "OnixResearch/mneme");
        assert_eq!(https.unit, "crates/mneme-cli/src/main.rs");

        assert!(infer_claim_scope_from_remote("file:///tmp/local", "a.rs").is_none());
    }
}
