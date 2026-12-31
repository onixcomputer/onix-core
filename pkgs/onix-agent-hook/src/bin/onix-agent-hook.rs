#![forbid(unsafe_code)]

//! `onix-agent-hook`: zero-dependency Rust lifecycle hook, scope synchronizer,
//! `mneme-compiled-guards.v1` compiler, COW branch helper, and read-only transcript curator
//! for `agy` (Antigravity CLI), `claude`, `codex`, and `omp`.

#[path = "../shell/adapters.rs"]
mod adapters;

use std::collections::BTreeSet;
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::time::Instant;

use adapters::{
    Endpoints, call_mnemed_status, call_mnemed_tool, call_octet_guard, call_vein_guard,
    detect_mantle_wrapper, fetch_kiln2_claims, find_git_root, kamacite_brief_for_repo,
    load_authorized_scopes, load_session_state, now_unix_secs, probe_mantle_cas, read_stdin_json,
    repo_name_from_cwd, resolve_claim_scope_for_file, run_cli_capture, save_session_state,
    scan_transcripts_readonly, sync_mneme_scopes, touch_kiln2_claim, write_atomic_0600,
};
use onix_agent_hook::blake3;
use onix_agent_hook::core::{
    ActiveClaim, ClaimScope, EnforcementMode, Finding, Harness, Kiln2Verdict, MAX_INMEM_FILE_BYTES,
    MAX_MSG_CHARS, build_consolidation_proposal, build_proposed_source, classify_octet_findings,
    classify_vein_findings, evaluate_kiln2_claims, extract_conv_id, extract_target_path,
    extract_tool_info, format_findings, inject_branch_hint, is_guarded_code_ext,
    is_lattice_workflow_path, pre_tool_response, resolve_target_scopes, rewrite_cargo_for_mantle,
    sanitize_id, stop_decision,
};
use onix_agent_hook::guard_compiler::compile_guard_pack;
use onix_agent_hook::json::Json;

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() {
        eprintln!(
            "usage: onix-agent-hook [--self-test | status | sync-scopes | compile-guards | backfill-transcripts | branch-create | branch-merge | (--antigravity|--claude|--codex) <Event>]"
        );
        return ExitCode::from(2);
    }

    match args[0].as_str() {
        "--self-test" => run_self_test(),
        "status" => run_status(),
        "sync-scopes" => run_sync_scopes(),
        "compile-guards" => run_compile_guards(&args[1..]),
        "backfill-transcripts" => run_backfill_transcripts(&args[1..]),
        "branch-create" => run_branch_create(&args[1..]),
        "branch-merge" => run_branch_merge(&args[1..]),
        flag => {
            let Some(harness) = Harness::parse_flag(flag) else {
                eprintln!("unknown command or harness flag: {flag}");
                return ExitCode::from(2);
            };
            let event = args.get(1).map(String::as_str).unwrap_or("");
            run_hook(harness, event)
        }
    }
}

fn emit_json(val: &Json) {
    println!("{}", val.to_compact_string());
}

fn run_self_test() -> ExitCode {
    // 1. Verify BLAKE3 empty vector
    let empty_hash = blake3::hash_hex(b"");
    if empty_hash != "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262" {
        eprintln!("self-test failed: blake3 empty vector mismatch: {empty_hash}");
        return ExitCode::FAILURE;
    }

    // 2. Verify kiln2 conflict detection
    let claims = vec![ActiveClaim {
        claim_id: "claim-self-test".to_owned(),
        session_id: "other-agent".to_owned(),
        host: "britton-desktop".to_owned(),
        fence: 9,
        scopes: vec![ClaimScope {
            target: "onixcomputer/onix-core".to_owned(),
            unit: "modules/llm-agents".to_owned(),
        }],
    }];
    let want = ClaimScope {
        target: "onixcomputer/onix-core".to_owned(),
        unit: "modules/llm-agents/default.nix".to_owned(),
    };
    if !matches!(
        evaluate_kiln2_claims(&claims, &want, Some("self")),
        Kiln2Verdict::Conflict { .. }
    ) {
        eprintln!("self-test failed: kiln2 conflict verdict");
        return ExitCode::FAILURE;
    }

    // 3. Verify Mantle CAS rewrite
    let rw = rewrite_cargo_for_mantle(
        "cargo test --lib",
        true,
        "/usr/bin/mantle-rustc-wrapper",
        "http://127.0.0.1:7780",
        "/tmp/t",
    );
    if rw.is_none() {
        eprintln!("self-test failed: mantle rewrite");
        return ExitCode::FAILURE;
    }

    // 4. Verify guard compiler produces deterministic digest
    let compiled = compile_guard_pack(None, None, &[]);
    if compiled.compiled_blake3.len() != 64 {
        eprintln!("self-test failed: guard compiler digest");
        return ExitCode::FAILURE;
    }

    emit_json(&Json::from_pairs([
        ("self_test", Json::Str("ok".to_owned())),
        ("blake3", Json::Str("verified".to_owned())),
        ("kiln2_core", Json::Str("verified".to_owned())),
        ("mantle_rewrite", Json::Str("verified".to_owned())),
        ("guard_compiler", Json::Str("verified".to_owned())),
    ]));
    ExitCode::SUCCESS
}

fn extract_mnemed_seq_rev(resp: &Json) -> (i64, String) {
    let state = resp
        .get("status")
        .and_then(|s| s.get("state"))
        .or_else(|| resp.get("status"))
        .or_else(|| resp.get("state"))
        .unwrap_or(resp);
    let seq = state.get_i64("sequence").unwrap_or(0);
    let rev = state.get_str("revision").unwrap_or("").to_owned();
    (seq, rev)
}

fn run_status() -> ExitCode {
    let ep = Endpoints::from_env();
    let scopes = load_authorized_scopes(&ep);

    let mnemed = match call_mnemed_status(&ep, 450) {
        Some((resp, rtt)) => {
            let (seq, rev) = extract_mnemed_seq_rev(&resp);
            Json::from_pairs([
                ("ok", Json::Bool(resp.get_bool("ok").unwrap_or(true))),
                ("rtt_ms", Json::Int(rtt)),
                ("sequence", Json::Int(seq)),
                ("revision", Json::Str(rev)),
            ])
        }
        None => Json::from_pairs([("ok", Json::Bool(false))]),
    };

    let vein = match call_vein_guard(&ep, "/tmp/onix-probe.rs", Some("fn _p() {}\n"), 450) {
        Some((_, rtt)) => Json::from_pairs([("ok", Json::Bool(true)), ("rtt_ms", Json::Int(rtt))]),
        None => Json::from_pairs([("ok", Json::Bool(false))]),
    };

    let octet = match call_octet_guard(&ep, "/tmp/onix-probe.rs", "fn _p() {}\n", 450) {
        Some((_, rtt)) => Json::from_pairs([("ok", Json::Bool(true)), ("rtt_ms", Json::Int(rtt))]),
        None => Json::from_pairs([("ok", Json::Bool(false))]),
    };

    let kiln2 = match fetch_kiln2_claims(&ep, 450) {
        Some((claims, rtt)) => Json::from_pairs([
            ("ok", Json::Bool(true)),
            ("rtt_ms", Json::Int(rtt)),
            ("active_claims", Json::Int(claims.len() as i64)),
        ]),
        None => Json::from_pairs([("ok", Json::Bool(false))]),
    };

    let mantle_cas = match probe_mantle_cas(&ep, 300) {
        Some(rtt) => Json::from_pairs([("ok", Json::Bool(true)), ("rtt_ms", Json::Int(rtt))]),
        None => Json::from_pairs([("ok", Json::Bool(false))]),
    };

    let report = Json::from_pairs([
        ("mnemed", mnemed),
        ("vein_guardd", vein),
        ("octet_guardd", octet),
        ("kiln2", kiln2),
        ("mantle_cas", mantle_cas),
        ("authorized_scope_count", Json::Int(scopes.len() as i64)),
    ]);
    println!("{}", report.to_pretty_string());
    ExitCode::SUCCESS
}

fn run_sync_scopes() -> ExitCode {
    let ep = Endpoints::from_env();
    match sync_mneme_scopes(&ep) {
        Ok(summary) => {
            println!("{}", summary.to_pretty_string());
            ExitCode::SUCCESS
        }
        Err(err) => {
            eprintln!("sync-scopes error: {err}");
            ExitCode::FAILURE
        }
    }
}

fn run_compile_guards(args: &[String]) -> ExitCode {
    let ep = Endpoints::from_env();
    let mut dry_run = false;
    let mut out_path = ep.home.join(".cache/vein/mneme-compiled-guards.json");

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--dry-run" => dry_run = true,
            "--out" => {
                if let Some(p) = args.get(i + 1) {
                    out_path = PathBuf::from(p);
                    i += 1;
                }
            }
            _ => {}
        }
        i += 1;
    }

    let existing_path = ep.home.join(".cache/vein/mneme-compiled-guards.json");
    let existing_pack = fs::read_to_string(&existing_path)
        .ok()
        .and_then(|s| Json::parse(&s).ok());

    let store_path = ep.home.join(".cache/vein/mneme-playbook-store.json");
    let playbook_store = fs::read_to_string(&store_path)
        .ok()
        .and_then(|s| Json::parse(&s).ok());

    let mut live_playbooks = Vec::new();
    let authorized = load_authorized_scopes(&ep);
    for scope in [
        "project:onixresearch",
        "project:onix-core",
        "project:mneme",
        "project:vein",
        "project:octet",
        "project:kiln2",
    ] {
        if !authorized.iter().any(|s| s == scope) {
            continue;
        }
        let rpc_args = Json::from_pairs([
            ("contract_version", Json::Int(1)),
            ("request_id", Json::Str(format!("compile-guards-{scope}"))),
            ("scope", Json::Str(scope.to_owned())),
            ("limit", Json::Int(64)),
        ]);
        if let Some((res, _)) = call_mnemed_tool(&ep, scope, "mneme_playbook_list", rpc_args, 500) {
            if let Some(arr) = res
                .get_array("playbooks")
                .or_else(|| res.get_array("entries"))
                .or_else(|| res.get_array("items"))
            {
                live_playbooks.extend_from_slice(arr);
            }
        }
    }

    let compiled = compile_guard_pack(
        existing_pack.as_ref(),
        playbook_store.as_ref(),
        &live_playbooks,
    );

    if !dry_run {
        let mut pretty = compiled.pack_json.to_pretty_string();
        pretty.push('\n');
        if let Err(err) = write_atomic_0600(&out_path, &pretty) {
            eprintln!("failed writing {}: {err}", out_path.display());
            return ExitCode::FAILURE;
        }
    }

    let summary = Json::from_pairs([
        ("dry_run", Json::Bool(dry_run)),
        (
            "output_path",
            Json::Str(out_path.to_string_lossy().into_owned()),
        ),
        ("compiled_blake3", Json::Str(compiled.compiled_blake3)),
        (
            "preserved_count",
            Json::Int(compiled.preserved_count as i64),
        ),
        ("promoted_count", Json::Int(compiled.promoted_count as i64)),
        ("total_rules", Json::Int(compiled.total_rules as i64)),
        ("source_entries", Json::Int(compiled.source_entries as i64)),
        (
            "live_playbooks_queried",
            Json::Int(live_playbooks.len() as i64),
        ),
    ]);
    println!("{}", summary.to_pretty_string());
    ExitCode::SUCCESS
}

fn run_backfill_transcripts(args: &[String]) -> ExitCode {
    let ep = Endpoints::from_env();
    let mut dry_run = false;
    let mut limit: usize = 25;
    let mut scope_override: Option<String> = None;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--dry-run" => dry_run = true,
            "--limit" => {
                if let Some(v) = args.get(i + 1).and_then(|s| s.parse::<usize>().ok()) {
                    limit = v.clamp(1, 500);
                    i += 1;
                }
            }
            "--scope" => {
                if let Some(v) = args.get(i + 1) {
                    scope_override = Some(v.clone());
                    i += 1;
                }
            }
            _ => {}
        }
        i += 1;
    }

    let cursor_path = ep.cache_dir.join("backfill-cursor.json");
    let mut seen_ids: BTreeSet<String> = fs::read_to_string(&cursor_path)
        .ok()
        .and_then(|s| Json::parse(&s).ok())
        .and_then(|doc| {
            doc.get_array("seen_ids").map(|arr| {
                arr.iter()
                    .filter_map(Json::as_str)
                    .map(ToOwned::to_owned)
                    .collect()
            })
        })
        .unwrap_or_default();

    let (candidates, stats) = match scan_transcripts_readonly(&ep, limit, scope_override.as_deref())
    {
        Ok(v) => v,
        Err(err) => {
            eprintln!("backfill-transcripts error: {err}");
            return ExitCode::FAILURE;
        }
    };

    let authorized = load_authorized_scopes(&ep);
    let mut new_candidates = 0usize;
    let mut proposed = 0usize;
    let mut sample_titles = Vec::new();

    for cand in &candidates {
        if seen_ids.contains(&cand.id) {
            continue;
        }
        new_candidates += 1;
        if sample_titles.len() < 5 {
            sample_titles.push(Json::Str(format!(
                "[{} -> {}] {}",
                cand.source_db, cand.scope, cand.title
            )));
        }
        if dry_run {
            continue;
        }
        let target_scope = if authorized.iter().any(|s| s == &cand.scope) {
            cand.scope.as_str()
        } else {
            "project:onixresearch"
        };
        let req_id = format!("backfill-{}", &blake3::hash_hex(cand.id.as_bytes())[..16]);
        let payload = build_consolidation_proposal(
            &req_id,
            target_scope,
            &cand.title,
            &cand.summary,
            std::slice::from_ref(&cand.id),
            "transcript-backfill-readonly",
        );
        if call_mnemed_tool(
            &ep,
            target_scope,
            "mneme_propose_consolidation",
            payload,
            600,
        )
        .is_some()
        {
            proposed += 1;
            seen_ids.insert(cand.id.clone());
        }
    }

    if !dry_run && proposed > 0 {
        let cursor_doc = Json::from_pairs([
            ("updated_at_unix", Json::Int(now_unix_secs() as i64)),
            (
                "seen_ids",
                Json::Array(seen_ids.into_iter().map(Json::Str).collect()),
            ),
        ]);
        let mut pretty = cursor_doc.to_pretty_string();
        pretty.push('\n');
        let _ = write_atomic_0600(&cursor_path, &pretty);
    }

    let mut stats_json = Json::obj();
    for (k, v) in stats {
        stats_json.insert(k, Json::Int(v as i64));
    }

    let report = Json::from_pairs([
        ("dry_run", Json::Bool(dry_run)),
        ("readonly_mode", Json::Bool(true)),
        ("candidates_found", Json::Int(candidates.len() as i64)),
        ("new_candidates", Json::Int(new_candidates as i64)),
        ("proposed_provisional", Json::Int(proposed as i64)),
        ("db_stats", stats_json),
        ("samples", Json::Array(sample_titles)),
    ]);
    println!("{}", report.to_pretty_string());
    ExitCode::SUCCESS
}

fn parse_flag_val<'a>(args: &'a [String], key: &str) -> Option<&'a str> {
    args.windows(2).find(|w| w[0] == key).map(|w| w[1].as_str())
}

fn run_branch_create(args: &[String]) -> ExitCode {
    let ep = Endpoints::from_env();
    let scope = parse_flag_val(args, "--scope").unwrap_or("project:onixresearch");
    let branch = parse_flag_val(args, "--branch").unwrap_or("ephemeral");
    let rpc_args = Json::from_pairs([
        ("contract_version", Json::Int(1)),
        (
            "request_id",
            Json::Str(format!(
                "branch-create-{}-{}",
                sanitize_id(branch),
                now_unix_secs()
            )),
        ),
        ("scope", Json::Str(scope.to_owned())),
        ("name", Json::Str(branch.to_owned())),
    ]);
    match call_mnemed_tool(&ep, scope, "mneme_branch_create", rpc_args, 700) {
        Some((res, rtt)) => {
            emit_json(&Json::from_pairs([
                ("ok", Json::Bool(true)),
                ("scope", Json::Str(scope.to_owned())),
                ("branch", Json::Str(branch.to_owned())),
                ("rtt_ms", Json::Int(rtt)),
                ("result", res),
            ]));
            ExitCode::SUCCESS
        }
        None => {
            emit_json(&Json::from_pairs([
                ("ok", Json::Bool(false)),
                ("scope", Json::Str(scope.to_owned())),
                ("branch", Json::Str(branch.to_owned())),
            ]));
            ExitCode::FAILURE
        }
    }
}

fn run_branch_merge(args: &[String]) -> ExitCode {
    let ep = Endpoints::from_env();
    let scope = parse_flag_val(args, "--scope").unwrap_or("project:onixresearch");
    let branch = parse_flag_val(args, "--branch").unwrap_or("ephemeral");
    let parent = parse_flag_val(args, "--parent").unwrap_or("main");
    let ts = now_unix_secs();
    let diff_args = Json::from_pairs([
        ("contract_version", Json::Int(1)),
        (
            "request_id",
            Json::Str(format!("branch-diff-{}-{ts}", sanitize_id(branch))),
        ),
        ("scope", Json::Str(scope.to_owned())),
        ("branch", Json::Str(branch.to_owned())),
    ]);
    let diff = call_mnemed_tool(&ep, scope, "mneme_branch_diff", diff_args, 700).map(|(r, _)| r);
    let merge_args = Json::from_pairs([
        ("contract_version", Json::Int(1)),
        (
            "request_id",
            Json::Str(format!("branch-merge-{}-{ts}", sanitize_id(branch))),
        ),
        ("scope", Json::Str(scope.to_owned())),
        ("branch", Json::Str(branch.to_owned())),
    ]);
    match call_mnemed_tool(&ep, scope, "mneme_branch_merge", merge_args, 700) {
        Some((res, rtt)) => {
            emit_json(&Json::from_pairs([
                ("ok", Json::Bool(true)),
                ("scope", Json::Str(scope.to_owned())),
                ("branch", Json::Str(branch.to_owned())),
                ("parent", Json::Str(parent.to_owned())),
                ("rtt_ms", Json::Int(rtt)),
                ("aumann_diff", diff.unwrap_or(Json::Null)),
                ("result", res),
            ]));
            ExitCode::SUCCESS
        }
        None => {
            emit_json(&Json::from_pairs([
                ("ok", Json::Bool(false)),
                ("scope", Json::Str(scope.to_owned())),
                ("branch", Json::Str(branch.to_owned())),
                ("aumann_diff", diff.unwrap_or(Json::Null)),
            ]));
            ExitCode::FAILURE
        }
    }
}

fn additional_context_response(harness: Harness, event: &str, text: &str) -> Json {
    if text.trim().is_empty() {
        return Json::obj();
    }
    let truncated: String = text.chars().take(MAX_MSG_CHARS).collect();
    match harness {
        Harness::Antigravity => Json::from_pairs([("additionalContext", Json::Str(truncated))]),
        Harness::Claude | Harness::Codex => Json::from_pairs([(
            "hookSpecificOutput",
            Json::from_pairs([
                ("hookEventName", Json::Str(event.to_owned())),
                ("additionalContext", Json::Str(truncated)),
            ]),
        )]),
    }
}

fn run_hook(harness: Harness, event: &str) -> ExitCode {
    let ep = Endpoints::from_env();
    let payload = read_stdin_json();
    let mode = EnforcementMode::parse(
        &env::var("ONIX_STACK_ENFORCEMENT").unwrap_or_else(|_| "hybrid".to_owned()),
    );
    let auto_rewrite = env::var("ONIX_AUTO_REWRITE")
        .map(|v| matches!(v.as_str(), "1" | "true" | "yes"))
        .unwrap_or(false);

    let resp = match event {
        "SessionStart" => handle_session_start(harness, &ep, &payload),
        "PreInvocation" => handle_pre_invocation(harness, &ep, &payload),
        "PreToolUse" => handle_pre_tool_use(harness, &ep, &payload, mode, auto_rewrite),
        "PostToolUse" => handle_post_tool_use(harness, &ep, &payload),
        "Stop" => handle_stop(&ep, &payload, mode),
        _ => Json::obj(),
    };
    emit_json(&resp);
    ExitCode::SUCCESS
}

fn resolve_cwd(payload: &Json) -> PathBuf {
    if let Some(c) = payload.get_str("cwd").filter(|s| !s.is_empty()) {
        return PathBuf::from(c);
    }
    env::current_dir().unwrap_or_else(|_| PathBuf::from("."))
}

fn extract_compact_text(val: &Json, max_chars: usize) -> Option<String> {
    if val.get_str("format") == Some("mneme.context-packet") {
        let mut lines = Vec::new();
        let rev = val.get_str("revision").unwrap_or("");
        let short_rev: String = rev.chars().take(12).collect();
        let est_tokens = val
            .get("budget")
            .and_then(|b| b.get_i64("estimated_tokens"))
            .unwrap_or(0);
        let decisions = val.get_array("decisions").map(<[Json]>::len).unwrap_or(0);
        let direction = val.get_array("direction").map(<[Json]>::len).unwrap_or(0);
        let conflicts = val.get_array("conflicts").map(<[Json]>::len).unwrap_or(0);
        let evidence = val.get_array("evidence").map(<[Json]>::len).unwrap_or(0);
        lines.push(format!(
            "rev `{short_rev}` | decisions={decisions} direction={direction} conflicts={conflicts} evidence={evidence} (~{est_tokens} tok)"
        ));
        for (label, key) in [
            ("decision", "decisions"),
            ("direction", "direction"),
            ("conflict", "conflicts"),
            ("evidence", "evidence"),
        ] {
            if let Some(arr) = val.get_array(key) {
                for item in arr.iter().take(4) {
                    let snippet = item
                        .get_str("summary")
                        .or_else(|| item.get_str("title"))
                        .or_else(|| item.get_str("claim"))
                        .or_else(|| item.get_str("statement"))
                        .or_else(|| item.get_str("text"))
                        .unwrap_or("");
                    if !snippet.is_empty() {
                        lines.push(format!(
                            "- [{label}] {}",
                            snippet.chars().take(140).collect::<String>()
                        ));
                    }
                }
            }
        }
        return Some(lines.join("\n").chars().take(max_chars).collect());
    }
    for key in [
        "rendered", "context", "summary", "text", "brief", "markdown",
    ] {
        if let Some(s) = val.get_str(key).filter(|s| !s.trim().is_empty()) {
            return Some(s.trim().chars().take(max_chars).collect());
        }
    }
    if let Some(arr) = val
        .get_array("playbooks")
        .or_else(|| val.get_array("entries"))
        .or_else(|| val.get_array("items"))
        .or_else(|| val.get_array("beliefs"))
    {
        let mut lines = Vec::new();
        for item in arr.iter().take(6) {
            let title = item
                .get_str("title")
                .or_else(|| item.get_str("name"))
                .or_else(|| item.get_str("id"))
                .or_else(|| item.get_str("summary"))
                .unwrap_or("");
            if !title.is_empty() {
                lines.push(format!("- {}", title.chars().take(120).collect::<String>()));
            }
        }
        if !lines.is_empty() {
            return Some(lines.join("\n"));
        }
    }
    None
}

fn handle_session_start(harness: Harness, ep: &Endpoints, payload: &Json) -> Json {
    let cwd = resolve_cwd(payload);
    let conv_id = extract_conv_id(payload);
    let authorized = load_authorized_scopes(ep);

    let repo_lower = repo_name_from_cwd(&cwd)
        .map(|(_, name)| name)
        .unwrap_or_else(|| "onixresearch".to_owned());
    let scopes = resolve_target_scopes(&repo_lower, &authorized);
    let primary_scope = scopes
        .first()
        .cloned()
        .unwrap_or_else(|| "project:onixresearch".to_owned());

    let mut sections: Vec<String> = Vec::new();
    let req_suffix = format!("{}-{}", sanitize_id(&conv_id), now_unix_secs());

    // 1. Live Mneme compiled context + playbooks via warm `mnemed.sock` (strict v1 schemas)
    let compile_args = Json::from_pairs([
        ("contract_version", Json::Int(1)),
        ("request_id", Json::Str(format!("ss-ctx-{req_suffix}"))),
        ("scope", Json::Str(primary_scope.clone())),
        (
            "task",
            Json::Str(format!(
                "active architecture invariants, pitfalls, and current goals for {repo_lower}"
            )),
        ),
        ("token_budget", Json::Int(900)),
    ]);
    if let Some((res, rtt)) = call_mnemed_tool(
        ep,
        &primary_scope,
        "mneme_compile_context",
        compile_args,
        550,
    ) {
        if let Some(txt) = extract_compact_text(&res, 1100) {
            sections.push(format!(
                "### Mneme Context (`{primary_scope}`, {rtt}ms)\n{txt}"
            ));
        }
    }

    let pb_args = Json::from_pairs([
        ("contract_version", Json::Int(1)),
        ("request_id", Json::Str(format!("ss-pb-{req_suffix}"))),
        ("scope", Json::Str(primary_scope.clone())),
        ("limit", Json::Int(6)),
    ]);
    if let Some((res, _)) =
        call_mnemed_tool(ep, &primary_scope, "mneme_playbook_list", pb_args, 350)
    {
        if let Some(txt) = extract_compact_text(&res, 500) {
            sections.push(format!("### Procedural Playbooks\n{txt}"));
        }
    }

    // 2. Active kiln2 claims summary
    if let Some((claims, rtt)) = fetch_kiln2_claims(ep, 350) {
        if !claims.is_empty() {
            let mut lines = vec![format!(
                "### Active kiln2 Claims ({} total, {rtt}ms)",
                claims.len()
            )];
            for c in claims.iter().take(6) {
                let first_scope = c
                    .scopes
                    .first()
                    .map(|s| format!("{} {}", s.target, s.unit))
                    .unwrap_or_else(|| "?".to_owned());
                lines.push(format!(
                    "- `{}` ({}@{}): `{}` (+{} more)",
                    c.claim_id,
                    c.session_id,
                    c.host,
                    first_scope,
                    c.scopes.len().saturating_sub(1)
                ));
            }
            sections.push(lines.join("\n"));
        }
    }

    // 3. Kamacite canonical domain types brief
    if let Some(brief) = kamacite_brief_for_repo(ep, &repo_lower) {
        sections.push(format!(
            "### Kamacite Domain Types (`{repo_lower}`)\n{brief}"
        ));
    }

    // Record baseline sequence + revision in session state for `PreInvocation` deltas
    let (seq, rev) = call_mnemed_status(ep, 250)
        .map(|(r, _)| extract_mnemed_seq_rev(&r))
        .unwrap_or_else(|| (0, String::new()));
    let mut state = load_session_state(ep, &conv_id);
    state.insert("primary_scope", Json::Str(primary_scope));
    state.insert("repo", Json::Str(repo_lower));
    state.insert("mneme_seq", Json::Int(seq));
    if !rev.is_empty() {
        state.insert("mneme_rev", Json::Str(rev));
    }
    state.insert("harness", Json::Str(harness.label().to_owned()));
    save_session_state(ep, &conv_id, &state);

    if sections.is_empty() {
        return Json::obj();
    }
    let body = format!(
        "## OnixStack Live Brief (mnemed + kiln2 + kamacite)\n{}",
        sections.join("\n\n")
    );
    additional_context_response(harness, "SessionStart", &body)
}

fn handle_pre_invocation(harness: Harness, ep: &Endpoints, payload: &Json) -> Json {
    let conv_id = extract_conv_id(payload);
    let mut state = load_session_state(ep, &conv_id);
    let primary_scope = state
        .get_str("primary_scope")
        .unwrap_or("project:onixresearch")
        .to_owned();
    let prev_seq = state.get_i64("mneme_seq").unwrap_or(0);
    let prev_rev = state.get_str("mneme_rev").unwrap_or("").to_owned();

    let Some((status_resp, _)) = call_mnemed_status(ep, 200) else {
        return Json::obj();
    };
    let (cur_seq, cur_rev) = extract_mnemed_seq_rev(&status_resp);
    if cur_seq <= prev_seq {
        return Json::obj();
    }

    state.insert("mneme_seq", Json::Int(cur_seq));
    if !cur_rev.is_empty() {
        state.insert("mneme_rev", Json::Str(cur_rev));
    }
    save_session_state(ep, &conv_id, &state);

    let mut watch_args = Json::from_pairs([
        ("contract_version", Json::Int(1)),
        (
            "request_id",
            Json::Str(format!("watch-{}-{}", sanitize_id(&conv_id), cur_seq)),
        ),
        ("scope", Json::Str(primary_scope.clone())),
        ("kind", Json::Str("conflict".to_owned())),
    ]);
    if prev_rev.len() == 32 && prev_rev.bytes().all(|b| b.is_ascii_hexdigit()) {
        watch_args.insert("since_revision", Json::Str(prev_rev));
    }
    let delta = call_mnemed_tool(ep, &primary_scope, "mneme_watch_poll", watch_args, 300)
        .and_then(|(res, _)| extract_compact_text(&res, 600));

    let msg = match delta {
        Some(txt) => format!(
            "[OnixStack Mneme Update] `{primary_scope}` advanced seq {prev_seq} -> {cur_seq}:\n{txt}"
        ),
        None => format!(
            "[OnixStack Mneme Update] `{primary_scope}` belief log advanced seq {prev_seq} -> {cur_seq}; re-check retracted or updated beliefs before finalizing edits."
        ),
    };
    additional_context_response(harness, "PreInvocation", &msg)
}

fn own_holder_id(harness: Harness, conv_id: &str) -> String {
    if let Ok(explicit) = env::var("KILN2_HOLDER") {
        if !explicit.trim().is_empty() {
            return explicit.trim().to_owned();
        }
    }
    let short: String = conv_id.chars().take(8).collect();
    format!("{}-{short}", harness.label())
}

fn handle_pre_tool_use(
    harness: Harness,
    ep: &Endpoints,
    payload: &Json,
    mode: EnforcementMode,
    auto_rewrite: bool,
) -> Json {
    let t0 = Instant::now();
    let (tool_name, args) = extract_tool_info(harness, payload);
    let lower = tool_name.to_ascii_lowercase();
    let conv_id = extract_conv_id(payload);

    // A. `run_command` / `bash`: optional Mantle CAS Cargo injection
    if lower == "run_command" || lower == "bash" {
        if auto_rewrite {
            let cmd_key = if args.get_str("CommandLine").is_some() {
                "CommandLine"
            } else {
                "command"
            };
            if let Some(cmd) = args.get_str(cmd_key) {
                let cwd = resolve_cwd(payload);
                if let Some(repo_root) = find_git_root(&cwd) {
                    if let Some(wrapper) = detect_mantle_wrapper(ep, &repo_root) {
                        if probe_mantle_cas(ep, 120).is_some() {
                            let target_dir = ep
                                .cache_dir
                                .join("cargo-target")
                                .join(sanitize_id(&conv_id));
                            if let Some(rewritten) = rewrite_cargo_for_mantle(
                                cmd,
                                true,
                                &wrapper,
                                &ep.mantle_cas_url,
                                &target_dir.to_string_lossy(),
                            ) {
                                let overwrite = Json::from_pairs([(
                                    if cmd_key == "CommandLine" {
                                        "CommandLine"
                                    } else {
                                        "command"
                                    },
                                    Json::Str(rewritten),
                                )]);
                                return pre_tool_response(
                                    harness,
                                    "allow",
                                    Some("Injected Mantle CAS RUSTC_WRAPPER"),
                                    Some(overwrite),
                                );
                            }
                        }
                    }
                }
            }
        }
        return pre_tool_response(harness, "allow", None, None);
    }

    // B. `invoke_subagent` / `swarm`: COW Mneme branch creation + prompt injection
    if lower == "invoke_subagent" || lower == "swarm" {
        let prompt_key = if lower == "swarm" {
            if args.get_str("action") != Some("add") {
                return pre_tool_response(harness, "allow", None, None);
            }
            "brief"
        } else {
            "Prompt"
        };
        if let Some(orig) = args.get_str(prompt_key) {
            let state = load_session_state(ep, &conv_id);
            let scope = state
                .get_str("primary_scope")
                .unwrap_or("project:onixresearch");
            let role_slug = sanitize_id(
                args.get_str("Role")
                    .or_else(|| args.get_str("name"))
                    .unwrap_or("worker"),
            );
            let branch = format!(
                "sub-{}-{}",
                &sanitize_id(&conv_id)[..conv_id.len().min(8)],
                role_slug
            );
            let create_args = Json::from_pairs([
                ("contract_version", Json::Int(1)),
                (
                    "request_id",
                    Json::Str(format!(
                        "sub-branch-{}-{}",
                        sanitize_id(&branch),
                        now_unix_secs()
                    )),
                ),
                ("scope", Json::Str(scope.to_owned())),
                ("name", Json::Str(branch.clone())),
                ("purpose", Json::Str(format!("Subagent {role_slug}"))),
            ]);
            let _ = call_mnemed_tool(ep, scope, "mneme_branch_create", create_args, 250);
            let updated = inject_branch_hint(orig, scope, &branch);
            if updated != orig {
                let mut overwrite = Json::obj();
                overwrite.insert(prompt_key, Json::Str(updated));
                return pre_tool_response(
                    harness,
                    "allow",
                    Some("Attached isolated COW Mneme branch to subagent"),
                    Some(overwrite),
                );
            }
        }
        return pre_tool_response(harness, "allow", None, None);
    }

    // C. File edit / write guards (`kiln2` fence + `vein-guardd` + `octet-guardd`)
    if !matches!(
        lower.as_str(),
        "edit_file" | "write_file" | "edit" | "write"
    ) {
        return pre_tool_response(harness, "allow", None, None);
    }

    let Some(target) = extract_target_path(&args) else {
        return pre_tool_response(harness, "allow", None, None);
    };
    let target_path = Path::new(&target);

    // C1. Hybrid `kiln2` fence check: hard-deny ONLY on conflict with another holder.
    if let Some(want) = resolve_claim_scope_for_file(target_path) {
        if let Some((claims, _)) = fetch_kiln2_claims(ep, 250) {
            let holder = own_holder_id(harness, &conv_id);
            match evaluate_kiln2_claims(&claims, &want, Some(&holder)) {
                Kiln2Verdict::Conflict {
                    holder_session,
                    holder_claim_id,
                    conflicting_scope,
                    ..
                } => {
                    if mode != EnforcementMode::Advisory {
                        let reason = format!(
                            "Blocked by kiln2 claim fence: `{}` `{}` conflicts with active claim `{}` held by `{}` (`{} {}`). Coordinate or pick non-overlapping units.",
                            want.target,
                            want.unit,
                            holder_claim_id,
                            holder_session,
                            conflicting_scope.target,
                            conflicting_scope.unit
                        );
                        return pre_tool_response(harness, "deny", Some(&reason), None);
                    }
                }
                Kiln2Verdict::Covered {
                    claim_id, fence, ..
                } => {
                    let mut state = load_session_state(ep, &conv_id);
                    state.insert("last_claim_id", Json::Str(claim_id));
                    state.insert("last_claim_fence", Json::Int(fence));
                    state.insert("last_claim_target", Json::Str(want.target));
                    state.insert("last_claim_unit", Json::Str(want.unit));
                    save_session_state(ep, &conv_id, &state);
                }
                Kiln2Verdict::Unclaimed { .. } => {
                    // Hybrid mode: warn-only on unclaimed own edit (do not block).
                }
            }
        }
    }

    if !is_guarded_code_ext(&target) {
        return pre_tool_response(harness, "allow", None, None);
    }

    let existing = fs::metadata(target_path)
        .ok()
        .filter(|m| m.len() <= MAX_INMEM_FILE_BYTES as u64)
        .and_then(|_| fs::read_to_string(target_path).ok());

    let Some(proposed) = build_proposed_source(&tool_name, &args, existing.as_deref()) else {
        return pre_tool_response(harness, "allow", None, None);
    };
    if proposed.len() > MAX_INMEM_FILE_BYTES {
        return pre_tool_response(harness, "allow", None, None);
    }

    let mut blocking_findings: Vec<Finding> = Vec::new();
    let lower_path = target.to_ascii_lowercase();
    let want_vein = lower_path.ends_with(".rs");
    let want_octet = lower_path.ends_with(".rs")
        || lower_path.ends_with(".ncl")
        || lower_path.ends_with(".nssa");

    let (vein_res, octet_res) = std::thread::scope(|s| {
        let vh = want_vein.then(|| s.spawn(|| call_vein_guard(ep, &target, Some(&proposed), 600)));
        let oh = want_octet.then(|| s.spawn(|| call_octet_guard(ep, &target, &proposed, 350)));
        (
            vh.and_then(|h| h.join().ok()).flatten(),
            oh.and_then(|h| h.join().ok()).flatten(),
        )
    });
    if let Some((report, _)) = vein_res {
        blocking_findings.extend(classify_vein_findings(&report, true));
    }
    if let Some((report, _)) = octet_res {
        blocking_findings.extend(classify_octet_findings(&report, true));
    }

    if !blocking_findings.is_empty() && mode != EnforcementMode::Advisory {
        let elapsed = t0.elapsed().as_millis() as i64;
        let msg = format_findings(&target, elapsed, &blocking_findings, true);
        return pre_tool_response(harness, "deny", Some(&msg), None);
    }

    pre_tool_response(harness, "allow", None, None)
}

fn handle_post_tool_use(harness: Harness, ep: &Endpoints, payload: &Json) -> Json {
    let t0 = Instant::now();
    let (tool_name, args) = extract_tool_info(harness, payload);
    let lower = tool_name.to_ascii_lowercase();
    let conv_id = extract_conv_id(payload);

    if !matches!(
        lower.as_str(),
        "edit_file" | "write_file" | "edit" | "write"
    ) {
        return Json::obj();
    }
    let Some(target) = extract_target_path(&args) else {
        return Json::obj();
    };
    let target_path = Path::new(&target);

    // 1. Track edited file + auto-touch covered `kiln2` claim
    let mut state = load_session_state(ep, &conv_id);
    let mut edited: Vec<String> = state
        .get_array("edited_files")
        .map(|a| {
            a.iter()
                .filter_map(Json::as_str)
                .map(ToOwned::to_owned)
                .collect()
        })
        .unwrap_or_default();
    if !edited.iter().any(|p| p == &target) {
        edited.push(target.clone());
        if edited.len() > 64 {
            edited.remove(0);
        }
        state.insert(
            "edited_files",
            Json::Array(edited.into_iter().map(Json::Str).collect()),
        );
    }

    if let (Some(cid), Some(fence), Some(ctarget), Some(cunit)) = (
        state.get_str("last_claim_id"),
        state.get_i64("last_claim_fence"),
        state.get_str("last_claim_target"),
        state.get_str("last_claim_unit"),
    ) {
        let _ = touch_kiln2_claim(ep, cid, fence, ctarget, cunit, 250);
    }
    save_session_state(ep, &conv_id, &state);

    if !is_guarded_code_ext(&target) || !target_path.is_file() {
        return Json::obj();
    }
    let Ok(source) = fs::read_to_string(target_path) else {
        return Json::obj();
    };
    if source.len() > MAX_INMEM_FILE_BYTES {
        return Json::obj();
    }

    // 2. Non-blocking Tier-1 advisory check via warm sockets + optional Lattice workflow lint
    let mut advisory: Vec<Finding> = Vec::new();
    let lower_path = target.to_ascii_lowercase();
    let want_vein = lower_path.ends_with(".rs");
    let want_octet = lower_path.ends_with(".rs")
        || lower_path.ends_with(".ncl")
        || lower_path.ends_with(".nssa");
    let (vein_res, octet_res) = std::thread::scope(|s| {
        let vh = want_vein.then(|| s.spawn(|| call_vein_guard(ep, &target, Some(&source), 600)));
        let oh = want_octet.then(|| s.spawn(|| call_octet_guard(ep, &target, &source, 350)));
        (
            vh.and_then(|h| h.join().ok()).flatten(),
            oh.and_then(|h| h.join().ok()).flatten(),
        )
    });
    if let Some((report, _)) = vein_res {
        advisory.extend(classify_vein_findings(&report, false));
    }
    if let Some((report, _)) = octet_res {
        advisory.extend(classify_octet_findings(&report, false));
    }

    let mut notes = Vec::new();
    if !advisory.is_empty() {
        let elapsed = t0.elapsed().as_millis() as i64;
        notes.push(format_findings(&target, elapsed, &advisory, false));
    }

    if is_lattice_workflow_path(&target) {
        let lattice_bin = ep.home.join(".local/bin/lattice");
        if let Some((code, out)) = run_cli_capture(&lattice_bin, &["lint", "--strict", &target]) {
            if code != 0 {
                let snippet: String = out.trim().chars().take(400).collect();
                notes.push(format!(
                    "Lattice strict workflow lint flagged `{target}`:\n{snippet}"
                ));
            }
        }
    }

    if notes.is_empty() {
        Json::obj()
    } else {
        additional_context_response(harness, "PostToolUse", &notes.join("\n\n"))
    }
}

fn handle_stop(ep: &Endpoints, payload: &Json, mode: EnforcementMode) -> Json {
    let conv_id = extract_conv_id(payload);
    let mut state = load_session_state(ep, &conv_id);
    let edited: Vec<String> = state
        .get_array("edited_files")
        .map(|a| {
            a.iter()
                .filter_map(Json::as_str)
                .map(ToOwned::to_owned)
                .collect()
        })
        .unwrap_or_default();

    if edited.is_empty() {
        return Json::obj();
    }

    let scope = state
        .get_str("primary_scope")
        .unwrap_or("project:onixresearch")
        .to_owned();
    let forced_count = state.get_i64("stop_forced_count").unwrap_or(0).max(0) as u32;

    let mut failures: Vec<String> = Vec::new();

    // 1. Live Mneme warrant audit over session edits
    let audit_args = Json::from_pairs([
        ("contract_version", Json::Int(1)),
        ("scope", Json::Str(scope.clone())),
        (
            "artifacts",
            Json::Array(edited.iter().take(16).cloned().map(Json::Str).collect()),
        ),
    ]);
    if let Some((res, _)) = call_mnemed_tool(ep, &scope, "mneme_audit_warrant", audit_args, 500) {
        if res.get_bool("passed") == Some(false) || res.get_bool("ok") == Some(false) {
            let reason = res
                .get_str("reason")
                .or_else(|| res.get_str("summary"))
                .unwrap_or("unverified epistemic warrant");
            failures.push(format!("mneme_audit_warrant ({scope}): {reason}"));
        }
    }

    // 2. Provisional Flag-and-Curator consolidation proposal (never auto-promoted)
    if edited.len() >= 2 && state.get_bool("proposal_emitted") != Some(true) {
        let req_id = format!("stop-{}-{}", sanitize_id(&conv_id), now_unix_secs());
        let summary = format!(
            "Session `{conv_id}` modified {} file(s) in `{scope}`: {}",
            edited.len(),
            edited
                .iter()
                .take(8)
                .cloned()
                .collect::<Vec<_>>()
                .join(", ")
        );
        let proposal = build_consolidation_proposal(
            &req_id,
            &scope,
            &format!("Session edits in {scope} ({} files)", edited.len()),
            &summary,
            &edited[..edited.len().min(8)],
            "onix-agent-hook-stop",
        );
        if call_mnemed_tool(ep, &scope, "mneme_propose_consolidation", proposal, 400).is_some() {
            state.insert("proposal_emitted", Json::Bool(true));
        }
    }

    let decision = stop_decision(mode, forced_count, &failures);
    if decision.get_str("decision") == Some("continue") {
        state.insert("stop_forced_count", Json::Int((forced_count + 1) as i64));
    }
    save_session_state(ep, &conv_id, &state);
    decision
}
