//! Pure Functional Core compiler from Mneme playbooks and `kiln.mneme-playbook-entry.v1` stores
//! into deterministic `mneme-compiled-guards.v1` packs consumed by `vein-guardd` and `octet-guardd`.

use std::collections::BTreeSet;

use crate::blake3;
use crate::json::Json;

pub const MNEME_COMPILED_GUARDS_SCHEMA_V1: &str = "mneme-compiled-guards.v1";

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CompiledRule {
    pub rule_id: String,
    pub rule_blake3: String,
    pub kind: String,
    pub match_pattern: String,
    pub scope_glob: Option<String>,
    pub replacement_hint: Option<String>,
    pub severity: String,
    pub rationale: String,
    pub canonical_fn: Option<String>,
    pub required_guard_tokens: Vec<String>,
}

impl CompiledRule {
    pub fn dedup_key(&self) -> (String, String, String, String) {
        (
            self.kind.clone(),
            self.scope_glob.clone().unwrap_or_default(),
            self.match_pattern.clone(),
            self.canonical_fn.clone().unwrap_or_default(),
        )
    }

    pub fn compute_blake3(&self) -> String {
        let canonical = format!(
            "{}|{}|{}|{}|{}|{}",
            self.rule_id,
            self.kind,
            self.match_pattern,
            self.scope_glob.as_deref().unwrap_or(""),
            self.canonical_fn.as_deref().unwrap_or(""),
            self.severity
        );
        blake3::hash_hex(canonical.as_bytes())
    }

    pub fn to_json(&self) -> Json {
        let mut obj = Json::from_pairs([
            ("rule_id", Json::Str(self.rule_id.clone())),
            ("rule_blake3", Json::Str(self.rule_blake3.clone())),
            ("kind", Json::Str(self.kind.clone())),
            ("match_pattern", Json::Str(self.match_pattern.clone())),
            ("severity", Json::Str(self.severity.clone())),
            ("rationale", Json::Str(self.rationale.clone())),
        ]);
        if let Some(glob) = &self.scope_glob {
            obj.insert("scope_glob", Json::Str(glob.clone()));
        }
        if let Some(hint) = &self.replacement_hint {
            obj.insert("replacement_hint", Json::Str(hint.clone()));
        }
        if let Some(cfn) = &self.canonical_fn {
            obj.insert("canonical_fn", Json::Str(cfn.clone()));
        }
        if !self.required_guard_tokens.is_empty() {
            obj.insert(
                "required_guard_tokens",
                Json::Array(
                    self.required_guard_tokens
                        .iter()
                        .map(|t| Json::Str(t.clone()))
                        .collect(),
                ),
            );
        }
        obj
    }

    pub fn from_json(val: &Json) -> Option<Self> {
        let rule_id = val.get_str("rule_id")?.to_owned();
        let kind = val.get_str("kind")?.to_owned();
        let mut rule = Self {
            rule_id,
            rule_blake3: val.get_str("rule_blake3").unwrap_or("").to_owned(),
            kind,
            match_pattern: val.get_str("match_pattern").unwrap_or("").to_owned(),
            scope_glob: val.get_str("scope_glob").map(ToOwned::to_owned),
            replacement_hint: val.get_str("replacement_hint").map(ToOwned::to_owned),
            severity: val.get_str("severity").unwrap_or("warning").to_owned(),
            rationale: val.get_str("rationale").unwrap_or("").to_owned(),
            canonical_fn: val.get_str("canonical_fn").map(ToOwned::to_owned),
            required_guard_tokens: val
                .get_array("required_guard_tokens")
                .map(|arr| {
                    arr.iter()
                        .filter_map(Json::as_str)
                        .map(ToOwned::to_owned)
                        .collect()
                })
                .unwrap_or_default(),
        };
        if rule.rule_blake3.is_empty() {
            rule.rule_blake3 = rule.compute_blake3();
        }
        Some(rule)
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct CompileResult {
    pub pack_json: Json,
    pub compiled_blake3: String,
    pub preserved_count: usize,
    pub promoted_count: usize,
    pub total_rules: usize,
    pub source_entries: usize,
}

fn slugify(raw: &str) -> String {
    let mut out = String::new();
    let mut prev_us = false;
    for ch in raw.chars() {
        if ch.is_ascii_alphanumeric() {
            out.push(ch.to_ascii_lowercase());
            prev_us = false;
        } else if !prev_us && !out.is_empty() {
            out.push('_');
            prev_us = true;
        }
        if out.len() >= 48 {
            break;
        }
    }
    out.trim_matches('_').to_owned()
}

fn extract_quoted_symbol(title: &str) -> Option<String> {
    let start = title.find('\'')? + 1;
    let rest = &title[start..];
    let end = rest.find('\'')?;
    let sym = rest[..end].trim();
    if sym.is_empty() || sym == "<anonymous>" {
        None
    } else {
        Some(sym.to_owned())
    }
}

/// Compile existing guard pack + `mneme-playbook-store.json` + optional live Mneme playbooks
/// into a deterministic, deduplicated `mneme-compiled-guards.v1` pack.
pub fn compile_guard_pack(
    existing_pack: Option<&Json>,
    playbook_store: Option<&Json>,
    live_playbooks: &[Json],
) -> CompileResult {
    let mut rules: Vec<CompiledRule> = Vec::new();
    let mut seen: BTreeSet<(String, String, String, String)> = BTreeSet::new();
    let mut seen_ids: BTreeSet<String> = BTreeSet::new();

    // 1. Preserve all valid existing rules verbatim.
    if let Some(pack) = existing_pack {
        if let Some(existing_rules) = pack.get_array("rules") {
            for r in existing_rules {
                if let Some(parsed) = CompiledRule::from_json(r) {
                    seen.insert(parsed.dedup_key());
                    seen_ids.insert(parsed.rule_id.clone());
                    rules.push(parsed);
                }
            }
        }
    }
    let preserved_count = rules.len();

    // 2. Promote eligible entries from `kiln.mneme-playbook-entry.v1` store.
    let mut source_entries = 0usize;
    if let Some(store) = playbook_store {
        let entries = store
            .get_array("entries")
            .or_else(|| store.as_array())
            .unwrap_or(&[]);
        source_entries += entries.len();
        for entry in entries {
            if let Some(mut rule) = promote_store_entry(entry) {
                let key = rule.dedup_key();
                if seen.contains(&key) || seen_ids.contains(&rule.rule_id) {
                    continue;
                }
                rule.rule_blake3 = rule.compute_blake3();
                seen.insert(key);
                seen_ids.insert(rule.rule_id.clone());
                rules.push(rule);
            }
        }
    }

    // 3. Promote live Mneme procedural playbooks that carry explicit guard metadata.
    source_entries += live_playbooks.len();
    for pb in live_playbooks {
        if let Some(mut rule) = promote_live_playbook(pb) {
            let key = rule.dedup_key();
            if seen.contains(&key) || seen_ids.contains(&rule.rule_id) {
                continue;
            }
            rule.rule_blake3 = rule.compute_blake3();
            seen.insert(key);
            seen_ids.insert(rule.rule_id.clone());
            rules.push(rule);
        }
    }

    rules.sort_by(|a, b| a.rule_id.cmp(&b.rule_id));
    let promoted_count = rules.len().saturating_sub(preserved_count);

    let mut digest_input = String::new();
    for r in &rules {
        digest_input.push_str(&r.rule_id);
        digest_input.push(':');
        digest_input.push_str(&r.rule_blake3);
        digest_input.push('\n');
    }
    let compiled_blake3 = blake3::hash_hex(digest_input.as_bytes());

    let pack_json = Json::from_pairs([
        (
            "schema",
            Json::Str(MNEME_COMPILED_GUARDS_SCHEMA_V1.to_owned()),
        ),
        ("compiled_blake3", Json::Str(compiled_blake3.clone())),
        ("source_playbook_entries", Json::Int(source_entries as i64)),
        (
            "rules",
            Json::Array(rules.iter().map(CompiledRule::to_json).collect()),
        ),
    ]);

    CompileResult {
        pack_json,
        compiled_blake3,
        preserved_count,
        promoted_count,
        total_rules: rules.len(),
        source_entries,
    }
}

fn promote_store_entry(entry: &Json) -> Option<CompiledRule> {
    let rule_kind = entry.get_str("rule")?;
    let title = entry.get_str("title").unwrap_or("");
    let remediation = entry.get_str("remediation").unwrap_or("");
    let affected = entry
        .get_array("affected_files")?
        .first()
        .and_then(Json::as_str)?
        .trim();
    if affected.is_empty() {
        return None;
    }
    // Only promote concrete-file semantic drift rules with a named symbol or explicit witness
    // so we never create noisy wildcard false positives.
    match rule_kind {
        "vein.weaker_semantic_drift" | "vein.concrete_witness_divergence" => {
            let symbol = extract_quoted_symbol(title)?;
            let digest_prefix: String = entry
                .get_str("entry_digest")
                .unwrap_or("")
                .chars()
                .take(8)
                .collect();
            let file_slug = slugify(affected);
            let sym_slug = slugify(&symbol);
            let rule_id = if digest_prefix.is_empty() {
                format!("mneme.semantic_drift.{sym_slug}_{file_slug}")
            } else {
                format!("mneme.semantic_drift.{sym_slug}_{digest_prefix}")
            };
            let witness = entry.get_str("failing_input_witness").unwrap_or("");
            let rationale = if witness.is_empty() {
                format!("Compiled from Mneme playbook ({rule_kind}): {title}")
            } else {
                let short_w: String = witness.chars().take(48).collect();
                format!("Compiled from Mneme playbook ({rule_kind}, witness=`{short_w}`): {title}")
            };
            Some(CompiledRule {
                rule_id,
                rule_blake3: String::new(),
                kind: "vein_weaker_drift_rule".to_owned(),
                match_pattern: String::new(),
                scope_glob: Some(affected.to_owned()),
                replacement_hint: if remediation.is_empty() {
                    None
                } else {
                    Some(remediation.chars().take(160).collect())
                },
                // Promoted rules start as advisory warnings until human-ratified into errors.
                severity: "warning".to_owned(),
                rationale,
                canonical_fn: Some(symbol),
                required_guard_tokens: Vec::new(),
            })
        }
        _ => None,
    }
}

fn promote_live_playbook(pb: &Json) -> Option<CompiledRule> {
    // Only promote eligible playbooks that declare an explicit `forbidden_pattern` step/field.
    if pb.get_bool("eligible") == Some(false) {
        return None;
    }
    let id = pb.get_str("playbook_id").or_else(|| pb.get_str("id"))?;
    let pattern = pb.get_str("forbidden_pattern")?;
    if pattern.len() < 4 {
        return None;
    }
    let title = pb.get_str("title").unwrap_or(id);
    Some(CompiledRule {
        rule_id: format!("mneme.playbook.{}", slugify(id)),
        rule_blake3: String::new(),
        kind: "forbidden_call_pattern".to_owned(),
        match_pattern: pattern.to_owned(),
        scope_glob: pb.get_str("scope_glob").map(ToOwned::to_owned),
        replacement_hint: pb.get_str("replacement_hint").map(ToOwned::to_owned),
        severity: pb.get_str("severity").unwrap_or("warning").to_owned(),
        rationale: format!("Compiled from live Mneme playbook `{id}`: {title}"),
        canonical_fn: None,
        required_guard_tokens: Vec::new(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::json;

    #[test]
    fn compiles_and_deduplicates_playbook_entries() {
        let existing = json::parse(
            r#"{
                "schema": "mneme-compiled-guards.v1",
                "rules": [{
                    "rule_id": "legacy.a",
                    "kind": "forbidden_call_pattern",
                    "match_pattern": "blake3_hex: String",
                    "scope_glob": "a.rs",
                    "severity": "warning",
                    "rationale": "existing"
                }]
            }"#,
        )
        .unwrap();

        let store = json::parse(
            r#"{
                "entries": [
                    {
                        "entry_digest": "f363b12451d68b31",
                        "rule": "vein.concrete_witness_divergence",
                        "title": "Concrete semantic divergence (incomparable) in 'Identity'",
                        "remediation": "Align Identity contract",
                        "affected_files": ["contracts/consumer-bootstrap.ncl"],
                        "failing_input_witness": "0000"
                    },
                    {
                        "entry_digest": "66a3a93b715ecb05",
                        "rule": "vein.weaker_semantic_drift",
                        "title": "Strictly-weaker semantic drift in '<anonymous>'",
                        "affected_files": ["crates/cairn-core/src/a.rs"]
                    },
                    {
                        "entry_digest": "9999999999999999",
                        "rule": "vein.drift_scan_command_failed",
                        "title": "Command failed",
                        "affected_files": []
                    }
                ]
            }"#,
        )
        .unwrap();

        let res = compile_guard_pack(Some(&existing), Some(&store), &[]);
        assert_eq!(res.preserved_count, 1);
        // Only the named 'Identity' entry is promoted; '<anonymous>' and empty-file entries are skipped.
        assert_eq!(res.promoted_count, 1);
        assert_eq!(res.total_rules, 2);
        assert_eq!(res.compiled_blake3.len(), 64);

        // Idempotency: compiling again with the generated pack promotes 0 new rules.
        let res2 = compile_guard_pack(Some(&res.pack_json), Some(&store), &[]);
        assert_eq!(res2.promoted_count, 0);
        assert_eq!(res2.compiled_blake3, res.compiled_blake3);
    }
}
