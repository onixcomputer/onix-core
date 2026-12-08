//! Foldable Dual-Pane OLED Rex Cockpit PWA HTML/CSS/JS renderer.
//!
//! Pure SSR renderer for `GET /` with full backward compatibility for existing
//! port-mesh links, classes, IDs, and PWA metadata, plus fold-aware dual-pane
//! triage (Terminal Peek, Quick-Reply, File Drop, Voice STT, Live Preview
//! iframe, Liquid Spawner drawer, and Kiln Decisions/Claims panel).

use std::fmt::Write as _;

use serde_json::Value;

use crate::port_mesh::{
    format_mesh_url, format_path_mesh_path, format_session_mesh_url, is_valid_ts_net_host,
    local_mesh_dashboard_url, parse_port_mesh_base_url, validate_mesh_host_header,
};
use crate::status::{HostProbeResult, SessionStatus};

/// Escapes HTML special characters for safe interpolation into text nodes and attributes.
pub fn escape_html(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            _ => out.push(ch),
        }
    }
    out
}

fn session_status_rank(status: &str) -> u8 {
    match status {
        "blocked" => 0,
        "error" => 1,
        "working" => 2,
        "done" => 3,
        _ => 4,
    }
}

fn render_kiln_panel_inner(kiln_snapshot: Option<&Value>) -> String {
    let Some(snap) = kiln_snapshot else {
        return "<div class=\"panel-head\"><h2>Kiln Control</h2><span id=\"kiln-claims-pill\" class=\"pill\">0 claims</span></div><div class=\"kiln-empty\">Kiln standby — waiting for snapshot.</div>".to_owned();
    };

    let reachable = snap
        .get("reachable")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let claims_count = snap
        .get("claims_count")
        .and_then(Value::as_u64)
        .unwrap_or_else(|| {
            snap.get("claims")
                .and_then(Value::as_array)
                .map_or(0, |arr| arr.len() as u64)
        });
    let decisions = snap
        .get("decisions")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[]);

    let mut out = String::new();
    let status_cls = if reachable { "pill ok" } else { "pill off" };
    let status_lbl = if reachable { "online" } else { "offline" };
    let _ = write!(
        out,
        "<div class=\"panel-head\"><h2>Kiln Control <small>({} open)</small></h2><div class=\"panel-pills\"><span class=\"{status_cls}\">{status_lbl}</span><span id=\"kiln-claims-pill\" class=\"pill\">{claims_count} claims</span></div></div>",
        decisions.len(),
    );

    if decisions.is_empty() {
        let msg = if reachable {
            "No open Kiln decisions."
        } else {
            "Kiln unreachable — decisions unavailable."
        };
        let _ = write!(out, "<div class=\"kiln-empty\">{msg}</div>");
        return out;
    }

    out.push_str("<div class=\"klist\">");
    for d in decisions {
        let id = d
            .get("id")
            .or_else(|| d.get("decision_id"))
            .and_then(Value::as_str)
            .unwrap_or("");
        let question = d
            .get("question")
            .or_else(|| d.get("prompt"))
            .or_else(|| d.get("title"))
            .or_else(|| d.get("summary"))
            .or_else(|| d.get("message"))
            .and_then(Value::as_str)
            .unwrap_or("Pending Kiln decision");
        let context = d
            .get("context")
            .or_else(|| d.get("detail"))
            .or_else(|| d.get("repo"))
            .or_else(|| d.get("agent"))
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty());

        let id_esc = escape_html(id);
        let q_esc = escape_html(question);
        let ctx_html = context
            .map(|c| format!("<div class=\"kctx\">{}</div>", escape_html(c)))
            .unwrap_or_default();

        let mut opts_html = String::new();
        if let Some(opts) = d
            .get("options")
            .or_else(|| d.get("choices"))
            .and_then(Value::as_array)
            && !opts.is_empty()
        {
            opts_html.push_str("<div class=\"kopts\">");
            for opt in opts {
                let (label, value) = if let Some(s) = opt.as_str() {
                    (s, s)
                } else {
                    let l = opt
                        .get("label")
                        .or_else(|| opt.get("text"))
                        .or_else(|| opt.get("value"))
                        .and_then(Value::as_str)
                        .unwrap_or("");
                    let v = opt
                        .get("value")
                        .or_else(|| opt.get("label"))
                        .or_else(|| opt.get("text"))
                        .and_then(Value::as_str)
                        .unwrap_or(l);
                    (l, v)
                };
                if label.is_empty() {
                    continue;
                }
                let _ = write!(
                    opts_html,
                    "<button type=\"button\" class=\"btn kiln-opt-btn\" data-decision-id=\"{id_esc}\" data-answer=\"{}\">{}</button>",
                    escape_html(value),
                    escape_html(label),
                );
            }
            opts_html.push_str("</div>");
        }

        let _ = write!(
            out,
            "<div class=\"kcard\" data-decision-id=\"{id_esc}\"><div class=\"kq\">{q_esc}</div>{ctx_html}{opts_html}<div class=\"kreply\"><input type=\"text\" class=\"input kiln-reply-input\" placeholder=\"Custom answer...\" aria-label=\"Custom Kiln answer\"><button type=\"button\" class=\"btn primary kiln-send-btn\" data-decision-id=\"{id_esc}\">Reply</button></div></div>"
        );
    }
    out.push_str("</div>");
    out
}

/// Renders the Foldable Dual-Pane OLED Rex Cockpit PWA HTML document for `GET /`.
pub fn render_cockpit_html(
    hosts: &[HostProbeResult],
    mesh_port: u16,
    local_hostname: &str,
    base_url: Option<&str>,
    request_host: Option<&str>,
    kiln_snapshot: Option<&Value>,
    speaches_configured: bool,
) -> String {
    let parsed_base = parse_port_mesh_base_url(base_url);
    let request_is_ts_net = request_host
        .and_then(|h| validate_mesh_host_header(Some(h)))
        .is_some_and(|h| is_valid_ts_net_host(&h));
    let prefer_path_links = parsed_base.is_some() || request_is_ts_net;

    let mut host_chips_html = String::new();
    let mut reachable_host_options = String::new();
    let mut sorted_sessions: Vec<(u8, &HostProbeResult, &SessionStatus)> = Vec::new();
    let mut attention_count = 0usize;
    let mut rows_html = String::new();
    let mut count = 0usize;

    for host in hosts {
        let host_esc = escape_html(&host.name);
        let chip_cls = if host.reachable {
            "chip ok"
        } else {
            "chip off"
        };
        let chip_meta = if host.reachable {
            format!("{}s", host.sessions.len())
        } else {
            "offline".to_owned()
        };
        let _ = write!(
            host_chips_html,
            "<span class=\"{chip_cls}\"><span class=\"dot\"></span>{host_esc} <small>{chip_meta}</small></span>"
        );

        if !host.reachable {
            continue;
        }
        let _ = write!(
            reachable_host_options,
            "<option value=\"{host_esc}\">{host_esc}</option>"
        );

        for sess in &host.sessions {
            if matches!(sess.status.as_str(), "blocked" | "error") {
                attention_count += 1;
            }
            sorted_sessions.push((session_status_rank(&sess.status), host, sess));

            for p in &sess.ports {
                count += 1;
                let mesh_url = format_mesh_url(&host.name, p.port, mesh_port);
                let path_url = format_path_mesh_path(&host.name, p.port);
                let sess_url = format_session_mesh_url(&host.name, &sess.label, mesh_port);
                let proc_display = if p.process.is_empty() {
                    "—".to_owned()
                } else {
                    escape_html(&p.process)
                };
                let addr_display = if p.addr.is_empty() {
                    "127.0.0.1".to_owned()
                } else {
                    escape_html(&p.addr)
                };
                let mesh_escaped = escape_html(&mesh_url);
                let path_escaped = escape_html(&path_url);
                let sess_escaped = escape_html(&sess_url);
                let (sess_href, primary_href, primary_label, secondary_href, secondary_label) =
                    if prefer_path_links {
                        (
                            &path_escaped,
                            &path_escaped,
                            &path_escaped,
                            &mesh_escaped,
                            &mesh_escaped,
                        )
                    } else {
                        (
                            &sess_escaped,
                            &mesh_escaped,
                            &mesh_escaped,
                            &path_escaped,
                            &path_escaped,
                        )
                    };
                let _ = writeln!(
                    rows_html,
                    "<tr><td>{host_esc}</td><td><a href=\"{sess_href}\">{}</a></td><td>:{}</td><td>{proc_display}</td><td>{addr_display}</td><td><a class=\"primary\" href=\"{primary_href}\">{primary_label}</a><div class=\"sub\"><a href=\"{secondary_href}\">{secondary_label}</a></div></td></tr>",
                    escape_html(&sess.label),
                    p.port,
                );
            }
        }
    }

    sorted_sessions.sort_by(|a, b| {
        a.0.cmp(&b.0)
            .then(a.1.name.cmp(&b.1.name))
            .then(a.2.label.cmp(&b.2.label))
    });

    let mut sessions_html = String::new();
    for (_, host, sess) in &sorted_sessions {
        let badge_cls = match sess.status.as_str() {
            "blocked" => "badge blocked",
            "error" => "badge error",
            "working" => "badge working",
            "done" => "badge done",
            _ => "badge idle",
        };
        let msg_html = sess
            .attention_message
            .as_deref()
            .filter(|m| !m.is_empty())
            .map(|m| format!("<div class=\"smsg\">{}</div>", escape_html(m)))
            .unwrap_or_default();
        let port_links: String = sess
            .ports
            .iter()
            .map(|p| {
                let path_url = escape_html(&format_path_mesh_path(&host.name, p.port));
                let href = if prefer_path_links {
                    path_url.clone()
                } else {
                    escape_html(&format_mesh_url(&host.name, p.port, mesh_port))
                };
                format!(
                    "<a class=\"port-pill\" href=\"{href}\" data-preview-url=\"{path_url}\">:{}</a>",
                    p.port
                )
            })
            .collect::<Vec<_>>()
            .join(" ");
        let ports_html = if port_links.is_empty() {
            String::new()
        } else {
            format!("<div class=\"sports\">{port_links}</div>")
        };
        let host_escaped = escape_html(&host.name);
        let sess_id_escaped = escape_html(&sess.id);
        let sess_label_escaped = escape_html(&sess.label);
        let actions_html = format!(
            "<div class=\"sactions\"><button type=\"button\" class=\"btn peek-btn\" data-host=\"{host_escaped}\" data-session=\"{sess_id_escaped}\" data-label=\"{sess_label_escaped}\">Peek</button><button type=\"button\" class=\"btn approve-btn\" data-host=\"{host_escaped}\" data-session=\"{sess_id_escaped}\">Approve (y)</button><button type=\"button\" class=\"btn beam-btn\" data-host=\"{host_escaped}\" data-session=\"{sess_id_escaped}\">Beam → Desk</button></div>"
        );
        let _ = writeln!(
            sessions_html,
            "<div class=\"scard\" data-host=\"{host_escaped}\" data-session=\"{sess_id_escaped}\" data-label=\"{sess_label_escaped}\"><div class=\"shead\"><span class=\"{badge_cls}\">{}</span><span class=\"shost\">{host_escaped}</span><span class=\"slabel\">{sess_label_escaped}</span></div>{msg_html}{ports_html}{actions_html}</div>",
            escape_html(&sess.status),
        );
    }

    let sessions_section = if sorted_sessions.is_empty() {
        "<div id=\"sessions-list\" class=\"sgrid\"></div>".to_owned()
    } else {
        format!(
            "<h2>Fleet Sessions <small>({} total · {} needs attention)</small></h2>\n<div id=\"sessions-list\" class=\"sgrid\">\n{sessions_html}</div>\n",
            sorted_sessions.len(),
            attention_count,
        )
    };

    let hosts_bar = if host_chips_html.is_empty() {
        String::new()
    } else {
        format!("<div class=\"chips\">{host_chips_html}</div>\n")
    };

    let kiln_inner = render_kiln_panel_inner(kiln_snapshot);

    let table_body = if count == 0 {
        "<tr><td colspan=\"6\" class=\"empty\">No listening dev-server ports discovered across reachable Rex hosts.</td></tr>".to_owned()
    } else {
        rows_html
    };

    let local_url = local_mesh_dashboard_url(mesh_port);
    let local_escaped = escape_html(&local_url);
    let tailnet_segment = match parsed_base {
        Some(ts_url) if ts_url != local_url => {
            let ts_escaped = escape_html(&ts_url);
            format!(" · Tailnet: <a href=\"{ts_escaped}\">{ts_escaped}</a>")
        }
        _ => String::new(),
    };

    let js_init = COCKPIT_JS
        .replace(
            "__PREFER_PATH__",
            if prefer_path_links { "true" } else { "false" },
        )
        .replace("__MESH_PORT__", &mesh_port.to_string())
        .replace(
            "__SPEACHES_CONFIGURED__",
            if speaches_configured { "true" } else { "false" },
        );

    let local_host_esc = escape_html(local_hostname);
    let mic_title = if speaches_configured {
        "Hold or tap to dictate via Speaches STT"
    } else {
        "Tap to dictate via browser SpeechRecognition"
    };

    format!(
        concat!(
            "<!doctype html>\n",
            "<html lang=\"en\">\n",
            "<head>\n",
            "<meta charset=\"utf-8\">\n",
            "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n",
            "<meta name=\"theme-color\" content=\"#0d1117\">\n",
            "<link rel=\"manifest\" href=\"/manifest.webmanifest\">\n",
            "<link rel=\"icon\" type=\"image/svg+xml\" href=\"/icon.svg\">\n",
            "<title>Rex Port Mesh ({local_host_esc})</title>\n",
            "<style>\n{css}\n</style>\n",
            "</head>\n",
            "<body>\n",
            "<header>",
            "<div class=\"htitle\"><h1>Rex Port Mesh</h1><span id=\"sse-pill\" class=\"sse-pill\" title=\"Live SSE stream\">○ Reconnecting</span></div>",
            "<div class=\"hactions\">",
            "<button type=\"button\" class=\"btn accent\" id=\"btn-new-agent\" aria-expanded=\"false\">+ New Agent</button>",
            "<button type=\"button\" class=\"btn\" id=\"btn-desk-save\">Desk Save</button>",
            "<button type=\"button\" class=\"btn\" id=\"btn-desk-restore\">Desk Restore</button>",
            "<button type=\"button\" class=\"btn\" id=\"btn-alerts\" aria-pressed=\"false\">Alerts: Off</button>",
            "<label class=\"refresh\"><input type=\"checkbox\" id=\"auto-refresh\"> Auto-refresh (5s)</label>",
            "</div>",
            "</header>\n",
            "<div id=\"toast\" class=\"toast\" role=\"status\" aria-live=\"polite\"></div>\n",
            "<section id=\"spawn-drawer\" class=\"drawer\" hidden>\n",
            "<div class=\"panel-head\"><h2>Liquid Spawner</h2><button type=\"button\" class=\"btn\" id=\"btn-spawn-close\">Close</button></div>\n",
            "<div class=\"spawn-grid\">\n",
            "<label class=\"field\"><span>Target Host</span><select id=\"spawn-host\" class=\"input\"><option value=\"auto\">Auto (Best Host)</option>{reachable_host_options}</select></label>\n",
            "<label class=\"field\"><span>Agent</span><select id=\"spawn-agent\" class=\"input\"><option value=\"claude\">claude</option><option value=\"codex\">codex</option><option value=\"omp\">omp</option><option value=\"gemini\">gemini</option><option value=\"shell\">shell</option></select></label>\n",
            "<label class=\"field\"><span>Directory / Repo</span><input type=\"text\" id=\"spawn-cwd\" class=\"input\" value=\"~/git/onix-core\" placeholder=\"~/git/onix-core\"></label>\n",
            "<label class=\"field\"><span>Label (optional)</span><input type=\"text\" id=\"spawn-label\" class=\"input\" placeholder=\"e.g. fix-auth\"></label>\n",
            "</div>\n",
            "<div class=\"spawn-prompt-row\">\n",
            "<input type=\"text\" id=\"spawn-prompt\" class=\"input\" placeholder=\"Optional initial prompt...\">\n",
            "<button type=\"button\" class=\"btn\" id=\"btn-spawn-mic\" title=\"{mic_title}\">Mic</button>\n",
            "<button type=\"button\" class=\"btn accent\" id=\"btn-spawn-launch\">Launch</button>\n",
            "</div>\n",
            "</section>\n",
            "<p class=\"meta\">Host: {local_host_esc} · <span id=\"live-port-count\">{count}</span> live port(s) · Local: <a href=\"{local_escaped}\">{local_escaped}</a>{tailnet_segment} · <a href=\"/api/ports\">/api/ports</a> · <a href=\"/api/status\">/api/status</a></p>\n",
            "<main class=\"cockpit-grid\">\n",
            "<div class=\"left-rail\">\n",
            "<div id=\"hosts-bar\">{hosts_bar}</div>\n",
            "<section id=\"kiln-panel\" class=\"panel kiln-panel\">{kiln_inner}</section>\n",
            "<div id=\"sessions-section\">{sessions_section}</div>\n",
            "<h2>Live Dev Ports</h2>\n",
            "<div class=\"table-wrap\">\n",
            "<table>\n",
            "<thead><tr><th>Host</th><th>Session</th><th>Port</th><th>Process</th><th>Bind</th><th>Mesh URL</th></tr></thead>\n",
            "<tbody id=\"ports-tbody\">\n{table_body}</tbody>\n",
            "</table>\n",
            "</div>\n",
            "</div>\n",
            "<section id=\"stage\" class=\"stage\">\n",
            "<div class=\"stage-tabs\" role=\"tablist\">",
            "<button type=\"button\" id=\"tab-term\" class=\"tab active\" role=\"tab\" aria-selected=\"true\">Terminal Triage</button>",
            "<button type=\"button\" id=\"tab-preview\" class=\"tab\" role=\"tab\" aria-selected=\"false\">Live Preview</button>",
            "</div>\n",
            "<div id=\"pane-term\" class=\"stage-pane\">\n",
            "<div class=\"term-head\">\n",
            "<div class=\"term-ident\"><strong id=\"peek-title\">Select a session</strong><span id=\"peek-pwd\" class=\"term-pwd\">Tap any session card to peek &amp; triage</span></div>\n",
            "<div class=\"term-tools\">",
            "<label class=\"refresh\"><input type=\"checkbox\" id=\"peek-live\" checked> Live (3s)</label>",
            "<button type=\"button\" class=\"btn\" id=\"btn-peek-refresh\">Refresh Peek</button>",
            "<select id=\"teleport-host\" class=\"input compact\" aria-label=\"Teleport target host\"><option value=\"\">Teleport to…</option>{reachable_host_options}</select>",
            "<button type=\"button\" class=\"btn\" id=\"btn-teleport\">Teleport</button>",
            "</div>\n",
            "</div>\n",
            "<pre id=\"peek-out\" class=\"peek-out\">No session selected. Tap a session on the left to stream its terminal scrollback.</pre>\n",
            "<div class=\"action-bar\">\n",
            "<button type=\"button\" class=\"btn ok-btn\" id=\"act-approve\">Approve (y)</button>\n",
            "<button type=\"button\" class=\"btn danger-btn\" id=\"act-deny\">Deny (n)</button>\n",
            "<button type=\"button\" class=\"btn danger-btn\" id=\"act-interrupt\">Ctrl+C</button>\n",
            "<button type=\"button\" class=\"btn\" id=\"act-enter\">Enter</button>\n",
            "<button type=\"button\" class=\"btn\" id=\"act-beam\">Beam → Desk</button>\n",
            "<label class=\"btn file-btn\">Drop Photo / File<input type=\"file\" id=\"file-drop-input\" hidden></label>\n",
            "<button type=\"button\" class=\"btn\" id=\"btn-mic\" title=\"{mic_title}\">Hold-to-Talk Mic</button>\n",
            "</div>\n",
            "<form id=\"reply-form\" class=\"reply-form\">\n",
            "<input type=\"text\" id=\"reply-input\" class=\"input\" placeholder=\"Quick reply to selected session...\" autocomplete=\"off\">\n",
            "<button type=\"submit\" class=\"btn accent\" id=\"btn-reply-send\">Send</button>\n",
            "</form>\n",
            "</div>\n",
            "<div id=\"pane-preview\" class=\"stage-pane\" hidden>\n",
            "<div class=\"preview-bar\">\n",
            "<input type=\"text\" id=\"preview-url\" class=\"input\" readonly value=\"\" placeholder=\"Tap a port pill to preview /p/<host>/<port>/\">\n",
            "<button type=\"button\" class=\"btn\" id=\"btn-preview-reload\">Reload</button>\n",
            "<a id=\"btn-preview-popout\" class=\"btn\" href=\"#\" target=\"_blank\" rel=\"noopener noreferrer\">Pop Out</a>\n",
            "<button type=\"button\" class=\"btn\" id=\"btn-preview-width\" aria-pressed=\"false\">Phone</button>\n",
            "</div>\n",
            "<div id=\"preview-wrap\" class=\"preview-wrap\">\n",
            "<iframe id=\"preview-frame\" title=\"Live Dev Port Preview\" sandbox=\"allow-scripts allow-same-origin allow-forms allow-popups allow-downloads\"></iframe>\n",
            "</div>\n",
            "</div>\n",
            "</section>\n",
            "</main>\n",
            "<script>\n{js_init}\n</script>\n",
            "</body>\n",
            "</html>\n",
        ),
        local_host_esc = local_host_esc,
        css = COCKPIT_CSS,
        reachable_host_options = reachable_host_options,
        mic_title = mic_title,
        count = count,
        local_escaped = local_escaped,
        tailnet_segment = tailnet_segment,
        hosts_bar = hosts_bar,
        kiln_inner = kiln_inner,
        sessions_section = sessions_section,
        table_body = table_body,
        js_init = js_init,
    )
}

const COCKPIT_CSS: &str = r##":root { color-scheme: dark; }
* { box-sizing: border-box; }
body { margin: 0; padding: 0.9rem 1rem 1.4rem; background: #0d1117; color: #e6edf3; font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace; }
header { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 0.6rem; margin-bottom: 0.45rem; }
.htitle { display: inline-flex; align-items: center; gap: 0.5rem; }
.hactions { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; }
h1 { font-size: 1.15rem; margin: 0; letter-spacing: -0.01em; }
h2 { font-size: 0.9rem; margin: 0.9rem 0 0.5rem; color: #c9d1d9; }
h2 small { color: #8b949e; font-weight: 400; }
p.meta { color: #8b949e; margin: 0 0 0.75rem; font-size: 0.78rem; word-break: break-word; }
.sse-pill { font-size: 0.7rem; font-weight: 700; padding: 0.14rem 0.5rem; border-radius: 999px; background: #21262d; color: #8b949e; border: 1px solid #30363d; }
.sse-pill.on { background: #23863633; color: #56d364; border-color: #23863688; }
.btn { display: inline-flex; align-items: center; justify-content: center; gap: 0.3rem; background: #161b22; color: #e6edf3; border: 1px solid #30363d; border-radius: 6px; padding: 0.34rem 0.62rem; font: inherit; font-size: 0.76rem; cursor: pointer; text-decoration: none; min-height: 30px; }
.btn:hover { background: #1f242c; border-color: #58a6ff; text-decoration: none; }
.btn.active { background: #1f6feb33; border-color: #58a6ff; color: #79c0ff; }
.btn.accent { background: #1f6feb; border-color: #388bfd; color: #ffffff; font-weight: 600; }
.btn.accent:hover { background: #388bfd; }
.btn.ok-btn { background: #23863633; border-color: #2ea04388; color: #56d364; }
.btn.ok-btn:hover { background: #23863666; }
.btn.danger-btn { background: #f8514926; border-color: #f8514988; color: #ff7b72; }
.btn.danger-btn:hover { background: #f851494d; }
.btn.recording { background: #da3633; border-color: #f85149; color: #ffffff; }
.btn:disabled { opacity: 0.55; cursor: default; }
.input { background: #0d1117; color: #e6edf3; border: 1px solid #30363d; border-radius: 6px; padding: 0.36rem 0.55rem; font: inherit; font-size: 0.78rem; min-height: 32px; }
.input:focus { outline: none; border-color: #58a6ff; }
.input.compact { max-width: 150px; }
.toast { min-height: 1.1rem; margin-bottom: 0.4rem; font-size: 0.78rem; color: #79c0ff; }
.toast.err { color: #ff7b72; }
.refresh { display: inline-flex; align-items: center; gap: 0.35rem; font-size: 0.76rem; color: #8b949e; cursor: pointer; user-select: none; }
.drawer { background: #161b22; border: 1px solid #388bfd66; border-radius: 10px; padding: 0.75rem; margin-bottom: 0.75rem; }
.spawn-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(155px, 1fr)); gap: 0.55rem; margin-top: 0.5rem; }
.field { display: flex; flex-direction: column; gap: 0.22rem; font-size: 0.72rem; color: #8b949e; }
.spawn-prompt-row { display: flex; gap: 0.45rem; margin-top: 0.6rem; flex-wrap: wrap; }
.spawn-prompt-row .input { flex: 1 1 220px; }
.cockpit-grid { display: grid; grid-template-columns: 1fr; gap: 0.9rem; align-items: start; }
@media (min-width: 720px) {
  .cockpit-grid { grid-template-columns: minmax(320px, 420px) 1fr; gap: 1rem; }
  .stage { position: sticky; top: 0.75rem; }
}
.left-rail { min-width: 0; }
.chips { display: flex; flex-wrap: wrap; gap: 0.4rem; margin-bottom: 0.75rem; }
.chip { display: inline-flex; align-items: center; gap: 0.35rem; padding: 0.22rem 0.52rem; border-radius: 999px; background: #161b22; border: 1px solid #30363d; font-size: 0.75rem; }
.chip small { color: #8b949e; }
.chip .dot { width: 7px; height: 7px; border-radius: 50%; background: #3fb950; }
.chip.off { opacity: 0.55; }
.chip.off .dot { background: #6e7681; }
.panel { background: #161b22; border: 1px solid #30363d; border-radius: 10px; padding: 0.65rem 0.75rem; margin-bottom: 0.8rem; }
.panel-head { display: flex; align-items: center; justify-content: space-between; gap: 0.5rem; flex-wrap: wrap; }
.panel-head h2 { margin: 0; }
.panel-pills { display: inline-flex; gap: 0.35rem; align-items: center; }
.pill { font-size: 0.7rem; padding: 0.1rem 0.45rem; border-radius: 999px; background: #21262d; border: 1px solid #30363d; color: #c9d1d9; }
.pill.ok { background: #23863633; border-color: #23863688; color: #56d364; }
.pill.off { color: #8b949e; }
.kiln-empty { margin-top: 0.45rem; font-size: 0.76rem; color: #8b949e; }
.klist { display: flex; flex-direction: column; gap: 0.55rem; margin-top: 0.55rem; }
.kcard { background: #0d1117; border: 1px solid #30363d; border-radius: 8px; padding: 0.55rem 0.65rem; }
.kq { font-size: 0.8rem; font-weight: 600; color: #f0f6fc; word-break: break-word; }
.kctx { font-size: 0.72rem; color: #8b949e; margin-top: 0.2rem; word-break: break-word; }
.kopts { display: flex; flex-wrap: wrap; gap: 0.35rem; margin-top: 0.45rem; }
.kreply { display: flex; gap: 0.35rem; margin-top: 0.45rem; }
.kreply .input { flex: 1 1 auto; min-width: 0; }
.sgrid { display: flex; flex-direction: column; gap: 0.55rem; margin-bottom: 0.9rem; }
.scard { background: #161b22; border: 1px solid #30363d; border-radius: 8px; padding: 0.65rem 0.75rem; cursor: pointer; transition: border-color 0.12s; }
.scard:hover { border-color: #58a6ff88; }
.scard.selected { border-color: #58a6ff; box-shadow: 0 0 0 1px #58a6ff66; }
.shead { display: flex; align-items: center; gap: 0.4rem; flex-wrap: wrap; }
.badge { font-size: 0.68rem; font-weight: 700; text-transform: uppercase; padding: 0.1rem 0.4rem; border-radius: 4px; }
.badge.blocked { background: #d2992233; color: #f0b429; border: 1px solid #d2992288; }
.badge.error { background: #f8514933; color: #ff7b72; border: 1px solid #f8514988; }
.badge.working { background: #1f6feb33; color: #79c0ff; border: 1px solid #1f6feb88; }
.badge.done { background: #23863633; color: #56d364; border: 1px solid #23863688; }
.badge.idle { background: #30363d88; color: #8b949e; }
.shost { color: #8b949e; font-size: 0.74rem; }
.slabel { font-weight: 600; font-size: 0.82rem; word-break: break-word; }
.smsg { margin-top: 0.32rem; font-size: 0.76rem; color: #c9d1d9; word-break: break-word; }
.sports { margin-top: 0.4rem; display: flex; flex-wrap: wrap; gap: 0.3rem; }
.sactions { margin-top: 0.45rem; display: flex; flex-wrap: wrap; gap: 0.35rem; }
.beam-btn, .peek-btn, .approve-btn { font-size: 0.72rem; padding: 0.2rem 0.48rem; min-height: 26px; }
.port-pill { display: inline-block; padding: 0.14rem 0.44rem; border-radius: 4px; background: #1f6feb26; border: 1px solid #388bfd66; color: #58a6ff; font-size: 0.75rem; font-weight: 600; }
.table-wrap { overflow-x: auto; }
table { width: 100%; border-collapse: collapse; background: #161b22; border: 1px solid #30363d; border-radius: 8px; overflow: hidden; }
th, td { text-align: left; padding: 0.5rem 0.6rem; border-bottom: 1px solid #21262d; font-size: 0.76rem; vertical-align: top; }
th { background: #1f242c; color: #8b949e; font-weight: 600; }
a { color: #58a6ff; text-decoration: none; }
a:hover { text-decoration: underline; }
a.primary { font-weight: 600; }
div.sub { margin-top: 0.18rem; font-size: 0.7rem; color: #8b949e; }
div.sub a { color: #8b949e; }
td.empty { color: #8b949e; text-align: center; padding: 1.2rem; }
.stage { background: #161b22; border: 1px solid #30363d; border-radius: 10px; overflow: hidden; min-width: 0; }
.stage-tabs { display: flex; border-bottom: 1px solid #30363d; background: #0d1117; }
.tab { flex: 1 1 0; background: transparent; color: #8b949e; border: 0; border-bottom: 2px solid transparent; padding: 0.6rem 0.8rem; font: inherit; font-size: 0.8rem; font-weight: 600; cursor: pointer; }
.tab.active { color: #e6edf3; border-bottom-color: #58a6ff; background: #161b22; }
.stage-pane { padding: 0.75rem; }
.term-head { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 0.5rem; margin-bottom: 0.55rem; }
.term-ident { display: flex; flex-direction: column; gap: 0.15rem; min-width: 0; }
.term-pwd { font-size: 0.72rem; color: #8b949e; word-break: break-all; }
.term-tools { display: flex; flex-wrap: wrap; align-items: center; gap: 0.35rem; }
.peek-out { margin: 0 0 0.6rem; padding: 0.75rem; background: #010409; border: 1px solid #21262d; border-radius: 8px; color: #d2dae2; font-size: 0.75rem; line-height: 1.38; min-height: 260px; max-height: 54vh; overflow: auto; white-space: pre-wrap; word-break: break-word; }
.action-bar { display: flex; flex-wrap: wrap; gap: 0.35rem; margin-bottom: 0.55rem; }
.reply-form { display: flex; gap: 0.4rem; }
.reply-form .input { flex: 1 1 auto; min-width: 0; }
.preview-bar { display: flex; flex-wrap: wrap; gap: 0.35rem; margin-bottom: 0.6rem; align-items: center; }
.preview-bar .input { flex: 1 1 200px; min-width: 0; }
.preview-wrap { background: #010409; border: 1px solid #21262d; border-radius: 8px; overflow: hidden; display: flex; justify-content: center; }
.preview-wrap iframe { width: 100%; height: 68vh; border: 0; background: #ffffff; }
.preview-wrap.phone iframe { width: 390px; max-width: 100%; border-left: 1px solid #30363d; border-right: 1px solid #30363d; }"##;

const COCKPIT_JS: &str = r##"(function(){
  var preferPath = __PREFER_PATH__;
  var meshPort = __MESH_PORT__;
  var speachesConfigured = __SPEACHES_CONFIGURED__;
  var swReg = null;
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.register('/sw.js').then(function(r){ swReg = r; }).catch(function(){});
  }

  var toastEl = document.getElementById('toast');
  var toastTimer = null;
  function showToast(msg, isErr) {
    if (!toastEl) return;
    toastEl.textContent = String(msg || '');
    toastEl.className = isErr ? 'toast err' : 'toast';
    if (toastTimer) clearTimeout(toastTimer);
    toastTimer = setTimeout(function(){ toastEl.textContent = ''; }, 3800);
  }

  function escHtml(s) {
    return String(s == null ? '' : s)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function slug(s, fallback) {
    var out = String(s || '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '');
    return out || fallback;
  }

  function postAction(path, body, btn, okLabel) {
    if (btn) btn.disabled = true;
    return fetch(path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-Rex-Cockpit': '1' },
      body: JSON.stringify(body || {})
    }).then(function(resp){
      return resp.text().then(function(txt){
        if (!resp.ok) throw new Error(txt || ('HTTP ' + resp.status));
        var parsed = null;
        try { parsed = txt ? JSON.parse(txt) : null; } catch(e) {}
        showToast(okLabel || ('OK: ' + path.replace('/api/action/', '')), false);
        return parsed;
      });
    }).catch(function(err){
      showToast('Failed: ' + (err && err.message ? err.message : err), true);
      throw err;
    }).finally(function(){
      if (btn) btn.disabled = false;
    });
  }

  // Tabs
  var tabTerm = document.getElementById('tab-term');
  var tabPreview = document.getElementById('tab-preview');
  var paneTerm = document.getElementById('pane-term');
  var panePreview = document.getElementById('pane-preview');
  function setActiveTab(which) {
    var isTerm = which !== 'preview';
    if (tabTerm) { tabTerm.className = isTerm ? 'tab active' : 'tab'; tabTerm.setAttribute('aria-selected', isTerm ? 'true' : 'false'); }
    if (tabPreview) { tabPreview.className = isTerm ? 'tab' : 'tab active'; tabPreview.setAttribute('aria-selected', isTerm ? 'false' : 'true'); }
    if (paneTerm) paneTerm.hidden = !isTerm;
    if (panePreview) panePreview.hidden = isTerm;
  }
  if (tabTerm) tabTerm.addEventListener('click', function(){ setActiveTab('term'); });
  if (tabPreview) tabPreview.addEventListener('click', function(){ setActiveTab('preview'); });

  // Preview stage
  var previewUrlInput = document.getElementById('preview-url');
  var previewFrame = document.getElementById('preview-frame');
  var previewPopout = document.getElementById('btn-preview-popout');
  var previewReload = document.getElementById('btn-preview-reload');
  var previewWidthBtn = document.getElementById('btn-preview-width');
  var previewWrap = document.getElementById('preview-wrap');
  var currentPreviewUrl = '';
  function openPreview(url) {
    if (!url || String(url).indexOf('/p/') !== 0) return;
    currentPreviewUrl = String(url);
    if (previewUrlInput) previewUrlInput.value = currentPreviewUrl;
    if (previewFrame) previewFrame.src = currentPreviewUrl;
    if (previewPopout) previewPopout.href = currentPreviewUrl;
    setActiveTab('preview');
  }
  if (previewReload) {
    previewReload.addEventListener('click', function(){
      if (previewFrame && currentPreviewUrl) previewFrame.src = currentPreviewUrl;
    });
  }
  if (previewWidthBtn && previewWrap) {
    previewWidthBtn.addEventListener('click', function(){
      var phone = previewWrap.classList.toggle('phone');
      previewWidthBtn.textContent = phone ? 'Wide' : 'Phone';
      previewWidthBtn.setAttribute('aria-pressed', phone ? 'true' : 'false');
    });
  }

  // Terminal Triage state & Peek polling
  var selectedHost = '';
  var selectedSession = '';
  var selectedLabel = '';
  var peekTitleEl = document.getElementById('peek-title');
  var peekPwdEl = document.getElementById('peek-pwd');
  var peekOutEl = document.getElementById('peek-out');
  var peekLiveCb = document.getElementById('peek-live');
  var peekTimer = null;

  function highlightSelectedCard() {
    var cards = document.querySelectorAll('.scard');
    for (var i = 0; i < cards.length; i++) {
      var c = cards[i];
      var match = c.getAttribute('data-host') === selectedHost && c.getAttribute('data-session') === selectedSession;
      c.className = match ? 'scard selected' : 'scard';
    }
  }

  function fetchPeek(quiet) {
    if (!selectedHost || !selectedSession) return;
    var q = '/api/peek?host=' + encodeURIComponent(selectedHost) + '&session=' + encodeURIComponent(selectedSession) + '&lines=35';
    fetch(q, { headers: { 'X-Rex-Cockpit': '1' } })
      .then(function(resp){
        if (!resp.ok) throw new Error('HTTP ' + resp.status);
        return resp.json();
      })
      .then(function(data){
        if (peekPwdEl) peekPwdEl.textContent = (data && data.pwd) ? data.pwd : (selectedHost + ' · ' + selectedSession);
        if (peekOutEl) {
          var txt = (data && typeof data.text === 'string') ? data.text : (Array.isArray(data && data.lines) ? data.lines.join('\n') : '');
          peekOutEl.textContent = txt || '(empty scrollback)';
          peekOutEl.scrollTop = peekOutEl.scrollHeight;
        }
      })
      .catch(function(err){
        if (!quiet) showToast('Peek failed: ' + (err && err.message ? err.message : err), true);
      });
  }

  function armPeekPoll() {
    if (peekTimer) { clearInterval(peekTimer); peekTimer = null; }
    if (selectedHost && selectedSession && peekLiveCb && peekLiveCb.checked) {
      peekTimer = setInterval(function(){ fetchPeek(true); }, 3000);
    }
  }
  if (peekLiveCb) peekLiveCb.addEventListener('change', armPeekPoll);

  function selectSession(host, session, label) {
    selectedHost = host;
    selectedSession = session;
    selectedLabel = label || session;
    if (peekTitleEl) peekTitleEl.textContent = selectedHost + ' / ' + selectedLabel;
    if (peekPwdEl) peekPwdEl.textContent = 'Loading scrollback...';
    highlightSelectedCard();
    setActiveTab('term');
    fetchPeek(false);
    armPeekPoll();
  }

  var btnPeekRefresh = document.getElementById('btn-peek-refresh');
  if (btnPeekRefresh) btnPeekRefresh.addEventListener('click', function(){ fetchPeek(false); });

  function requireSelected() {
    if (!selectedHost || !selectedSession) {
      showToast('Select a session first', true);
      return false;
    }
    return true;
  }

  function sendQuickInput(action, btn) {
    if (!requireSelected()) return;
    postAction('/api/action/input', { host: selectedHost, session: selectedSession, action: action }, btn, 'Sent ' + action)
      .then(function(){ setTimeout(function(){ fetchPeek(true); }, 350); })
      .catch(function(){});
  }

  var actApprove = document.getElementById('act-approve');
  if (actApprove) actApprove.addEventListener('click', function(){ sendQuickInput('approve', actApprove); });
  var actDeny = document.getElementById('act-deny');
  if (actDeny) actDeny.addEventListener('click', function(){ sendQuickInput('deny', actDeny); });
  var actInterrupt = document.getElementById('act-interrupt');
  if (actInterrupt) actInterrupt.addEventListener('click', function(){ sendQuickInput('interrupt', actInterrupt); });
  var actEnter = document.getElementById('act-enter');
  if (actEnter) actEnter.addEventListener('click', function(){ sendQuickInput('enter', actEnter); });
  var actBeam = document.getElementById('act-beam');
  if (actBeam) actBeam.addEventListener('click', function(){
    if (!requireSelected()) return;
    postAction('/api/action/beam', { host: selectedHost, session: selectedSession }, actBeam, 'Beamed to Desk').catch(function(){});
  });

  // Teleport
  var teleportSelect = document.getElementById('teleport-host');
  var btnTeleport = document.getElementById('btn-teleport');
  if (btnTeleport) {
    btnTeleport.addEventListener('click', function(){
      if (!requireSelected()) return;
      var target = teleportSelect ? teleportSelect.value : '';
      if (!target) { showToast('Choose a target host to teleport', true); return; }
      postAction('/api/action/teleport', { source_host: selectedHost, session: selectedSession, target_host: target }, btnTeleport, 'Teleported to ' + target).catch(function(){});
    });
  }

  // Quick-Reply form
  var replyForm = document.getElementById('reply-form');
  var replyInput = document.getElementById('reply-input');
  var btnReplySend = document.getElementById('btn-reply-send');
  if (replyForm && replyInput) {
    replyForm.addEventListener('submit', function(ev){
      ev.preventDefault();
      if (!requireSelected()) return;
      var text = replyInput.value;
      if (!text) return;
      postAction('/api/action/input', { host: selectedHost, session: selectedSession, action: 'text', text: text, enter: true }, btnReplySend, 'Reply sent')
        .then(function(){ replyInput.value = ''; setTimeout(function(){ fetchPeek(true); }, 350); })
        .catch(function(){});
    });
  }

  // File / Photo Drop
  var fileInput = document.getElementById('file-drop-input');
  if (fileInput) {
    fileInput.addEventListener('change', function(){
      if (!fileInput.files || !fileInput.files.length) return;
      if (!requireSelected()) { fileInput.value = ''; return; }
      var file = fileInput.files[0];
      if (file.size > 10 * 1024 * 1024) {
        showToast('File exceeds 10 MiB limit', true);
        fileInput.value = '';
        return;
      }
      var reader = new FileReader();
      reader.onload = function(){
        var res = String(reader.result || '');
        var idx = res.indexOf(',');
        var b64 = idx >= 0 ? res.slice(idx + 1) : res;
        postAction('/api/action/upload', {
          host: selectedHost,
          session: selectedSession,
          filename: file.name || 'upload.bin',
          data_base64: b64,
          paste_path: true
        }, null, 'Uploaded ' + (file.name || 'file'))
          .then(function(){ setTimeout(function(){ fetchPeek(true); }, 400); })
          .catch(function(){});
        fileInput.value = '';
      };
      reader.onerror = function(){ showToast('Failed to read file', true); fileInput.value = ''; };
      reader.readAsDataURL(file);
    });
  }

  // Voice Dictation (Speaches MediaRecorder or Web SpeechRecognition fallback)
  function bindDictation(btn, targetInput) {
    if (!btn || !targetInput) return;
    var recorder = null;
    var chunks = [];
    var streamRef = null;
    var recog = null;

    function appendTranscript(txt) {
      if (!txt) return;
      var cur = targetInput.value || '';
      targetInput.value = cur ? (cur + ' ' + txt) : txt;
      targetInput.focus();
    }

    function stopMedia() {
      if (recorder && recorder.state !== 'inactive') {
        try { recorder.stop(); } catch(e) {}
      }
      if (streamRef) {
        var tracks = streamRef.getTracks ? streamRef.getTracks() : [];
        for (var i = 0; i < tracks.length; i++) tracks[i].stop();
        streamRef = null;
      }
      btn.classList.remove('recording');
    }

    btn.addEventListener('click', function(){
      if (speachesConfigured && navigator.mediaDevices && navigator.mediaDevices.getUserMedia && window.MediaRecorder) {
        if (recorder && recorder.state === 'recording') {
          stopMedia();
          return;
        }
        navigator.mediaDevices.getUserMedia({ audio: true }).then(function(stream){
          streamRef = stream;
          chunks = [];
          recorder = new MediaRecorder(stream);
          recorder.ondataavailable = function(ev){ if (ev.data && ev.data.size > 0) chunks.push(ev.data); };
          recorder.onstop = function(){
            var mime = (recorder && recorder.mimeType) ? recorder.mimeType : 'audio/webm';
            var blob = new Blob(chunks, { type: mime });
            var rdr = new FileReader();
            rdr.onload = function(){
              var res = String(rdr.result || '');
              var idx = res.indexOf(',');
              var b64 = idx >= 0 ? res.slice(idx + 1) : res;
              postAction('/api/action/transcribe', {
                filename: 'voice.webm',
                content_type: mime,
                audio_base64: b64
              }, btn, 'Transcribed')
                .then(function(d){ if (d && d.text) appendTranscript(d.text); })
                .catch(function(){});
            };
            rdr.readAsDataURL(blob);
          };
          recorder.start();
          btn.classList.add('recording');
          showToast('Recording... tap Mic again to transcribe', false);
        }).catch(function(err){
          showToast('Mic error: ' + (err && err.message ? err.message : err), true);
        });
        return;
      }

      var SR = window.SpeechRecognition || window.webkitSpeechRecognition;
      if (!SR) {
        showToast('Speech recognition unavailable in this browser', true);
        return;
      }
      if (recog) {
        try { recog.stop(); } catch(e) {}
        recog = null;
        btn.classList.remove('recording');
        return;
      }
      recog = new SR();
      recog.lang = 'en-US';
      recog.interimResults = false;
      recog.maxAlternatives = 1;
      recog.onresult = function(ev){
        if (ev.results && ev.results[0] && ev.results[0][0]) {
          appendTranscript(ev.results[0][0].transcript);
        }
      };
      recog.onerror = function(ev){ showToast('Dictation error: ' + (ev && ev.error ? ev.error : 'unknown'), true); };
      recog.onend = function(){ recog = null; btn.classList.remove('recording'); };
      btn.classList.add('recording');
      recog.start();
      showToast('Listening...', false);
    });
  }

  bindDictation(document.getElementById('btn-mic'), replyInput);
  bindDictation(document.getElementById('btn-spawn-mic'), document.getElementById('spawn-prompt'));

  // Liquid Spawner drawer
  var btnNewAgent = document.getElementById('btn-new-agent');
  var spawnDrawer = document.getElementById('spawn-drawer');
  var btnSpawnClose = document.getElementById('btn-spawn-close');
  var btnSpawnLaunch = document.getElementById('btn-spawn-launch');
  function toggleDrawer(show) {
    if (!spawnDrawer) return;
    var next = typeof show === 'boolean' ? show : spawnDrawer.hidden;
    spawnDrawer.hidden = !next;
    if (btnNewAgent) btnNewAgent.setAttribute('aria-expanded', next ? 'true' : 'false');
  }
  if (btnNewAgent) btnNewAgent.addEventListener('click', function(){ toggleDrawer(); });
  if (btnSpawnClose) btnSpawnClose.addEventListener('click', function(){ toggleDrawer(false); });
  if (btnSpawnLaunch) {
    btnSpawnLaunch.addEventListener('click', function(){
      var host = (document.getElementById('spawn-host') || {}).value || 'auto';
      var agent = (document.getElementById('spawn-agent') || {}).value || 'claude';
      var cwd = ((document.getElementById('spawn-cwd') || {}).value || '').trim();
      var label = ((document.getElementById('spawn-label') || {}).value || '').trim();
      var prompt = ((document.getElementById('spawn-prompt') || {}).value || '').trim();
      var payload = { host: host, agent: agent };
      if (cwd) payload.cwd = cwd;
      if (label) payload.label = label;
      if (prompt) payload.prompt = prompt;
      postAction('/api/action/spawn', payload, btnSpawnLaunch, 'Spawned ' + agent)
        .then(function(){
          var sp = document.getElementById('spawn-prompt');
          if (sp) sp.value = '';
          toggleDrawer(false);
        })
        .catch(function(){});
    });
  }

  // Desk Save / Restore
  var btnSave = document.getElementById('btn-desk-save');
  if (btnSave) btnSave.addEventListener('click', function(){ postAction('/api/action/desk-save', null, btnSave, 'Desk saved').catch(function(){}); });
  var btnRestore = document.getElementById('btn-desk-restore');
  if (btnRestore) btnRestore.addEventListener('click', function(){ postAction('/api/action/desk-restore', null, btnRestore, 'Desk restored').catch(function(){}); });

  // Kiln Panel event delegation
  var kilnPanel = document.getElementById('kiln-panel');
  if (kilnPanel) {
    kilnPanel.addEventListener('click', function(ev){
      var optBtn = ev.target && ev.target.closest ? ev.target.closest('.kiln-opt-btn') : null;
      if (optBtn) {
        var did = optBtn.getAttribute('data-decision-id');
        var ans = optBtn.getAttribute('data-answer');
        if (did && ans) postAction('/api/action/kiln-answer', { decision_id: did, text: ans }, optBtn, 'Kiln decision answered').catch(function(){});
        return;
      }
      var sendBtn = ev.target && ev.target.closest ? ev.target.closest('.kiln-send-btn') : null;
      if (sendBtn) {
        var did2 = sendBtn.getAttribute('data-decision-id');
        var card = sendBtn.closest('.kcard');
        var inp = card ? card.querySelector('.kiln-reply-input') : null;
        var text = inp ? inp.value.trim() : '';
        if (did2 && text) {
          postAction('/api/action/kiln-answer', { decision_id: did2, text: text }, sendBtn, 'Kiln decision answered')
            .then(function(){ if (inp) inp.value = ''; })
            .catch(function(){});
        }
      }
    });
  }

  // Sessions Board event delegation
  var sessionsEl = document.getElementById('sessions-section');
  if (sessionsEl) {
    sessionsEl.addEventListener('click', function(ev){
      var pill = ev.target && ev.target.closest ? ev.target.closest('.port-pill') : null;
      if (pill && !ev.ctrlKey && !ev.metaKey && !ev.shiftKey) {
        var purl = pill.getAttribute('data-preview-url');
        if (purl) {
          ev.preventDefault();
          openPreview(purl);
          return;
        }
      }
      var beamBtn = ev.target && ev.target.closest ? ev.target.closest('.beam-btn') : null;
      if (beamBtn) {
        var bh = beamBtn.getAttribute('data-host');
        var bs = beamBtn.getAttribute('data-session');
        if (bh && bs) postAction('/api/action/beam', { host: bh, session: bs }, beamBtn, 'Beamed to Desk').catch(function(){});
        return;
      }
      var approveBtn = ev.target && ev.target.closest ? ev.target.closest('.approve-btn') : null;
      if (approveBtn) {
        var ah = approveBtn.getAttribute('data-host');
        var as = approveBtn.getAttribute('data-session');
        if (ah && as) postAction('/api/action/input', { host: ah, session: as, action: 'approve' }, approveBtn, 'Approved (y)').catch(function(){});
        return;
      }
      var peekBtn = ev.target && ev.target.closest ? ev.target.closest('.peek-btn') : null;
      if (peekBtn) {
        selectSession(peekBtn.getAttribute('data-host') || '', peekBtn.getAttribute('data-session') || '', peekBtn.getAttribute('data-label') || '');
        return;
      }
      var card = ev.target && ev.target.closest ? ev.target.closest('.scard') : null;
      if (card) {
        selectSession(card.getAttribute('data-host') || '', card.getAttribute('data-session') || '', card.getAttribute('data-label') || '');
      }
    });
  }

  // Alerts toggle
  var alertsEnabled = false;
  var btnAlerts = document.getElementById('btn-alerts');
  function syncAlertsBtn() {
    if (!btnAlerts) return;
    btnAlerts.textContent = alertsEnabled ? 'Alerts: On' : 'Alerts: Off';
    btnAlerts.setAttribute('aria-pressed', alertsEnabled ? 'true' : 'false');
    btnAlerts.className = alertsEnabled ? 'btn active' : 'btn';
  }
  try { alertsEnabled = localStorage.getItem('rex_mesh_alerts') === '1' && ('Notification' in window) && Notification.permission === 'granted'; } catch(e) {}
  syncAlertsBtn();
  if (btnAlerts) {
    btnAlerts.addEventListener('click', function(){
      if (!('Notification' in window)) { showToast('Browser notifications unsupported', true); return; }
      if (alertsEnabled) {
        alertsEnabled = false;
        try { localStorage.setItem('rex_mesh_alerts', '0'); } catch(e) {}
        syncAlertsBtn();
        return;
      }
      Notification.requestPermission().then(function(perm){
        alertsEnabled = perm === 'granted';
        try { localStorage.setItem('rex_mesh_alerts', alertsEnabled ? '1' : '0'); } catch(e) {}
        syncAlertsBtn();
        showToast(alertsEnabled ? 'Alerts enabled' : 'Notification permission denied', !alertsEnabled);
      });
    });
  }

  var prevStatuses = null;
  function notifyIfUrgent(sessions) {
    var nextMap = Object.create(null);
    for (var i = 0; i < sessions.length; i++) {
      var s = sessions[i];
      var key = s.host + '\0' + s.id;
      nextMap[key] = s.status;
      if (prevStatuses !== null && alertsEnabled && ('Notification' in window) && Notification.permission === 'granted') {
        var prev = prevStatuses[key];
        if ((s.status === 'blocked' || s.status === 'error') && prev !== 'blocked' && prev !== 'error') {
          var title = 'Rex: ' + String(s.status).toUpperCase() + ' — ' + s.label;
          var body = s.host + (s.attention_message ? ': ' + s.attention_message : '');
          if (swReg && swReg.showNotification) {
            swReg.showNotification(title, { body: body, icon: '/icon.svg', tag: key });
          } else {
            try { new Notification(title, { body: body, icon: '/icon.svg', tag: key }); } catch(e) {}
          }
        }
      }
    }
    prevStatuses = nextMap;
  }

  function renderKiln(kiln) {
    if (!kilnPanel || !kiln || typeof kiln !== 'object') return;
    var reachable = !!kiln.reachable;
    var decisions = Array.isArray(kiln.decisions) ? kiln.decisions : [];
    var claimsCount = typeof kiln.claims_count === 'number' ? kiln.claims_count : (Array.isArray(kiln.claims) ? kiln.claims.length : 0);
    var statusCls = reachable ? 'pill ok' : 'pill off';
    var statusLbl = reachable ? 'online' : 'offline';
    var html = '<div class="panel-head"><h2>Kiln Control <small>(' + decisions.length + ' open)</small></h2><div class="panel-pills"><span class="' + statusCls + '">' + statusLbl + '</span><span id="kiln-claims-pill" class="pill">' + escHtml(claimsCount) + ' claims</span></div></div>';
    if (decisions.length === 0) {
      html += '<div class="kiln-empty">' + (reachable ? 'No open Kiln decisions.' : 'Kiln unreachable — decisions unavailable.') + '</div>';
      kilnPanel.innerHTML = html;
      return;
    }
    html += '<div class="klist">';
    for (var i = 0; i < decisions.length; i++) {
      var d = decisions[i] || {};
      var did = escHtml(d.id || d.decision_id || '');
      var q = escHtml(d.question || d.prompt || d.title || d.summary || d.message || 'Pending Kiln decision');
      var ctx = d.context || d.detail || d.repo || d.agent || '';
      var ctxHtml = ctx ? ('<div class="kctx">' + escHtml(ctx) + '</div>') : '';
      var opts = Array.isArray(d.options) ? d.options : (Array.isArray(d.choices) ? d.choices : []);
      var optsHtml = '';
      if (opts.length > 0) {
        optsHtml = '<div class="kopts">';
        for (var j = 0; j < opts.length; j++) {
          var o = opts[j];
          var ol = typeof o === 'string' ? o : (o && (o.label || o.text || o.value) || '');
          var ov = typeof o === 'string' ? o : (o && (o.value || o.label || o.text) || ol);
          if (!ol) continue;
          optsHtml += '<button type="button" class="btn kiln-opt-btn" data-decision-id="' + did + '" data-answer="' + escHtml(ov) + '">' + escHtml(ol) + '</button>';
        }
        optsHtml += '</div>';
      }
      html += '<div class="kcard" data-decision-id="' + did + '"><div class="kq">' + q + '</div>' + ctxHtml + optsHtml + '<div class="kreply"><input type="text" class="input kiln-reply-input" placeholder="Custom answer..." aria-label="Custom Kiln answer"><button type="button" class="btn primary kiln-send-btn" data-decision-id="' + did + '">Reply</button></div></div>';
    }
    html += '</div>';
    kilnPanel.innerHTML = html;
  }

  function syncHostSelects(hosts) {
    var spawnHost = document.getElementById('spawn-host');
    var selects = [
      { el: spawnHost, firstVal: 'auto', firstLabel: 'Auto (Best Host)' },
      { el: teleportSelect, firstVal: '', firstLabel: 'Teleport to…' }
    ];
    for (var s = 0; s < selects.length; s++) {
      var sel = selects[s].el;
      if (!sel) continue;
      var cur = sel.value;
      var opts = '<option value="' + escHtml(selects[s].firstVal) + '">' + escHtml(selects[s].firstLabel) + '</option>';
      for (var i = 0; i < hosts.length; i++) {
        if (!hosts[i].reachable) continue;
        var hn = escHtml(hosts[i].name);
        opts += '<option value="' + hn + '">' + hn + '</option>';
      }
      sel.innerHTML = opts;
      sel.value = cur || selects[s].firstVal;
    }
  }

  function renderSnapshot(data) {
    if (!data || typeof data !== 'object') return;
    var hosts = Array.isArray(data.hosts) ? data.hosts : [];
    var sessions = Array.isArray(data.sessions) ? data.sessions : [];
    var ports = Array.isArray(data.ports) ? data.ports : [];

    var hostsBar = document.getElementById('hosts-bar');
    if (hostsBar) {
      if (hosts.length === 0) {
        hostsBar.innerHTML = '';
      } else {
        var ch = '<div class="chips">';
        for (var i = 0; i < hosts.length; i++) {
          var h = hosts[i];
          var cls = h.reachable ? 'chip ok' : 'chip off';
          var meta = h.reachable ? (String(h.session_count || 0) + 's') : 'offline';
          ch += '<span class="' + cls + '"><span class="dot"></span>' + escHtml(h.name) + ' <small>' + escHtml(meta) + '</small></span>';
        }
        ch += '</div>';
        hostsBar.innerHTML = ch;
      }
    }
    syncHostSelects(hosts);

    if (data.kiln) renderKiln(data.kiln);

    if (sessionsEl) {
      if (sessions.length === 0) {
        sessionsEl.innerHTML = '<div id="sessions-list" class="sgrid"></div>';
      } else {
        var sh = '<h2>Fleet Sessions <small>(' + sessions.length + ' total · ' + (data.attention_count || 0) + ' needs attention)</small></h2><div id="sessions-list" class="sgrid">';
        for (var j = 0; j < sessions.length; j++) {
          var s = sessions[j];
          var bcls = (s.status === 'blocked' || s.status === 'error' || s.status === 'working' || s.status === 'done') ? ('badge ' + s.status) : 'badge idle';
          var msg = s.attention_message ? ('<div class="smsg">' + escHtml(s.attention_message) + '</div>') : '';
          var phtml = '';
          if (Array.isArray(s.ports) && s.ports.length > 0) {
            var links = [];
            var hslug = slug(s.host, 'local');
            for (var k = 0; k < s.ports.length; k++) {
              var pn = s.ports[k];
              var pathHref = '/p/' + hslug + '/' + pn + '/';
              var href = preferPath ? pathHref : ('http://' + pn + '.' + hslug + '.localhost:' + meshPort);
              links.push('<a class="port-pill" href="' + escHtml(href) + '" data-preview-url="' + escHtml(pathHref) + '">:' + escHtml(pn) + '</a>');
            }
            phtml = '<div class="sports">' + links.join(' ') + '</div>';
          }
          var he = escHtml(s.host);
          var ide = escHtml(s.id);
          var le = escHtml(s.label);
          var selCls = (s.host === selectedHost && s.id === selectedSession) ? 'scard selected' : 'scard';
          var act = '<div class="sactions"><button type="button" class="btn peek-btn" data-host="' + he + '" data-session="' + ide + '" data-label="' + le + '">Peek</button><button type="button" class="btn approve-btn" data-host="' + he + '" data-session="' + ide + '">Approve (y)</button><button type="button" class="btn beam-btn" data-host="' + he + '" data-session="' + ide + '">Beam → Desk</button></div>';
          sh += '<div class="' + selCls + '" data-host="' + he + '" data-session="' + ide + '" data-label="' + le + '"><div class="shead"><span class="' + bcls + '">' + escHtml(s.status) + '</span><span class="shost">' + he + '</span><span class="slabel">' + le + '</span></div>' + msg + phtml + act + '</div>';
        }
        sh += '</div>';
        sessionsEl.innerHTML = sh;
      }
    }

    var countEl = document.getElementById('live-port-count');
    if (countEl) countEl.textContent = String(ports.length);
    var tbody = document.getElementById('ports-tbody');
    if (tbody) {
      if (ports.length === 0) {
        tbody.innerHTML = '<tr><td colspan="6" class="empty">No listening dev-server ports discovered across reachable Rex hosts.</td></tr>';
      } else {
        var rh = '';
        for (var m = 0; m < ports.length; m++) {
          var p = ports[m];
          var proc = p.process ? escHtml(p.process) : '—';
          var addr = p.addr ? escHtml(p.addr) : '127.0.0.1';
          var murl = escHtml(p.mesh_url || '');
          var purl = escHtml(p.path_url || '');
          var surl = escHtml(p.session_mesh_url || '');
          var sessHref = preferPath ? purl : surl;
          var primHref = preferPath ? purl : murl;
          var secHref = preferPath ? murl : purl;
          rh += '<tr><td>' + escHtml(p.host) + '</td><td><a href="' + sessHref + '">' + escHtml(p.session_label) + '</a></td><td>:' + escHtml(p.port) + '</td><td>' + proc + '</td><td>' + addr + '</td><td><a class="primary" href="' + primHref + '">' + primHref + '</a><div class="sub"><a href="' + secHref + '">' + secHref + '</a></div></td></tr>';
        }
        tbody.innerHTML = rh;
      }
    }

    notifyIfUrgent(sessions);
  }

  // SSE stream
  var ssePill = document.getElementById('sse-pill');
  function setSseState(live) {
    if (!ssePill) return;
    ssePill.className = live ? 'sse-pill on' : 'sse-pill';
    ssePill.textContent = live ? '● Live' : '○ Reconnecting';
  }
  if ('EventSource' in window) {
    try {
      var es = new EventSource('/api/events');
      es.addEventListener('open', function(){ setSseState(true); });
      es.addEventListener('error', function(){ setSseState(false); });
      es.addEventListener('status', function(ev){
        setSseState(true);
        try { renderSnapshot(JSON.parse(ev.data)); } catch(e) {}
      });
    } catch(e) {}
  }

  // Auto-refresh
  var cb = document.getElementById('auto-refresh');
  if (!cb) return;
  var t = null;
  function arm(){
    if (t) clearInterval(t);
    t = cb.checked ? setInterval(function(){ location.reload(); }, 5000) : null;
  }
  try { cb.checked = sessionStorage.getItem('rex_mesh_ar') === '1'; } catch(e) {}
  arm();
  cb.addEventListener('change', function(){
    try { sessionStorage.setItem('rex_mesh_ar', cb.checked ? '1' : '0'); } catch(e) {}
    arm();
  });
})();"##;

#[cfg(test)]
mod tests {
    use super::*;
    use crate::status::PortInfo;
    use serde_json::json;

    fn sample_hosts() -> Vec<HostProbeResult> {
        vec![
            HostProbeResult {
                name: "local".to_owned(),
                host_id: Some("host:local".to_owned()),
                local: true,
                reachable: true,
                sessions: vec![
                    SessionStatus {
                        id: "s-idle".to_owned(),
                        label: "web-app".to_owned(),
                        status: "idle".to_owned(),
                        open_in_niri: true,
                        niri_window_id: Some(1),
                        blocks: Vec::new(),
                        attention_message: None,
                        ports: vec![PortInfo {
                            port: 3000,
                            addr: "127.0.0.1".to_owned(),
                            process: "vite".to_owned(),
                            mesh_url: None,
                        }],
                    },
                    SessionStatus {
                        id: "s-blocked".to_owned(),
                        label: "claude-fix".to_owned(),
                        status: "blocked".to_owned(),
                        open_in_niri: false,
                        niri_window_id: None,
                        blocks: Vec::new(),
                        attention_message: Some("Approve <script>alert(1)</script>?".to_owned()),
                        ports: Vec::new(),
                    },
                ],
                configured_remote_hosts: Vec::new(),
            },
            HostProbeResult {
                name: "aspen1".to_owned(),
                host_id: Some("host:aspen1".to_owned()),
                local: false,
                reachable: true,
                sessions: vec![SessionStatus {
                    id: "s-api".to_owned(),
                    label: "api".to_owned(),
                    status: "working".to_owned(),
                    open_in_niri: false,
                    niri_window_id: None,
                    blocks: Vec::new(),
                    attention_message: None,
                    ports: vec![PortInfo {
                        port: 8080,
                        addr: "0.0.0.0".to_owned(),
                        process: "cargo".to_owned(),
                        mesh_url: None,
                    }],
                }],
                configured_remote_hosts: Vec::new(),
            },
            HostProbeResult {
                name: "britton-air".to_owned(),
                host_id: None,
                local: false,
                reachable: false,
                sessions: Vec::new(),
                configured_remote_hosts: Vec::new(),
            },
        ]
    }

    #[test]
    fn escape_html_escapes_all_special_characters() {
        assert_eq!(
            escape_html(r#"<script>alert("x" & 'y')</script>"#),
            "&lt;script&gt;alert(&quot;x&quot; &amp; &#39;y&#39;)&lt;/script&gt;"
        );
    }

    #[test]
    fn cockpit_html_preserves_all_backward_compatible_markers_and_links() {
        let hosts = sample_hosts();
        let html = render_cockpit_html(
            &hosts,
            18080,
            "aspen3",
            Some("https://aspen3-1.bison-tailor.ts.net:7444"),
            Some("aspen3-1.bison-tailor.ts.net:7444"),
            None,
            false,
        );

        for needle in [
            "<link rel=\"manifest\" href=\"/manifest.webmanifest\">",
            "<link rel=\"icon\" type=\"image/svg+xml\" href=\"/icon.svg\">",
            "<meta name=\"theme-color\" content=\"#0d1117\">",
            "<title>Rex Port Mesh (aspen3)</title>",
            "<h1>Rex Port Mesh</h1>",
            "http://127.0.0.1:18080",
            "https://aspen3-1.bison-tailor.ts.net:7444",
            "/api/ports",
            "/api/status",
            "/api/events",
            "/sw.js",
            "id=\"auto-refresh\"",
            "Fleet Sessions",
            "Live Dev Ports",
            "href=\"/p/local/3000/\"",
            "href=\"/p/aspen1/8080/\"",
            "http://3000.local.localhost:18080",
            "http://8080.aspen1.localhost:18080",
            "id=\"ports-tbody\"",
            "britton-air",
            "offline",
        ] {
            assert!(html.contains(needle), "missing expected marker: {needle}");
        }

        // Blocked session sorted ahead of working/idle sessions
        let blocked_pos = html.find("claude-fix").unwrap();
        let working_pos = html.find("data-label=\"api\"").unwrap();
        let idle_pos = html.find("data-label=\"web-app\"").unwrap();
        assert!(blocked_pos < working_pos && working_pos < idle_pos);
    }

    #[test]
    fn cockpit_html_escapes_xss_in_sessions_hosts_and_kiln_decisions() {
        let mut hosts = sample_hosts();
        hosts[0].name = "host\"><img src=x onerror=alert(1)>".to_owned();
        let kiln = json!({
            "reachable": true,
            "claims_count": 4,
            "decisions": [
                {
                    "id": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                    "question": "Deploy <script>evil()</script> to prod?",
                    "context": "repo <b>onix-core</b>",
                    "options": ["Yes <img src=x>", {"label": "No & wait", "value": "no"}]
                }
            ]
        });

        let html = render_cockpit_html(&hosts, 18080, "aspen3", None, None, Some(&kiln), true);

        assert!(!html.contains("<script>alert(1)</script>"));
        assert!(!html.contains("<script>evil()</script>"));
        assert!(!html.contains("<img src=x onerror=alert(1)>"));
        assert!(html.contains("Approve &lt;script&gt;alert(1)&lt;/script&gt;?"));
        assert!(html.contains("Deploy &lt;script&gt;evil()&lt;/script&gt; to prod?"));
        assert!(html.contains("repo &lt;b&gt;onix-core&lt;/b&gt;"));
        assert!(html.contains("Yes &lt;img src=x&gt;"));
        assert!(html.contains("No &amp; wait"));
        assert!(html.contains("4 claims"));
    }

    #[test]
    fn cockpit_html_includes_fold_dual_pane_css_stage_spawner_and_speaches_flag() {
        let hosts = sample_hosts();
        let html_speaches_on = render_cockpit_html(&hosts, 18080, "aspen3", None, None, None, true);
        let html_speaches_off =
            render_cockpit_html(&hosts, 18080, "aspen3", None, None, None, false);

        for needle in [
            "@media (min-width: 720px)",
            "minmax(320px, 420px) 1fr",
            "id=\"kiln-panel\"",
            "id=\"sessions-list\"",
            "id=\"stage\"",
            "id=\"tab-term\"",
            "id=\"tab-preview\"",
            "id=\"peek-out\"",
            "id=\"preview-frame\"",
            "sandbox=\"allow-scripts allow-same-origin allow-forms allow-popups allow-downloads\"",
            "id=\"spawn-drawer\"",
            "id=\"file-drop-input\"",
            "id=\"btn-mic\"",
            "/api/peek?host=",
            "/api/action/input",
            "/api/action/teleport",
            "/api/action/upload",
            "/api/action/transcribe",
            "/api/action/spawn",
            "/api/action/kiln-answer",
            "'X-Rex-Cockpit': '1'",
        ] {
            assert!(
                html_speaches_on.contains(needle),
                "missing expected cockpit feature: {needle}"
            );
        }

        assert!(html_speaches_on.contains("var speachesConfigured = true;"));
        assert!(html_speaches_off.contains("var speachesConfigured = false;"));
    }

    #[test]
    fn cockpit_html_handles_empty_fleet_cleanly() {
        let html = render_cockpit_html(&[], 18080, "aspen3", None, None, None, false);
        assert!(
            html.contains("No listening dev-server ports discovered across reachable Rex hosts.")
        );
        assert!(html.contains("0 claims"));
    }

    #[test]
    fn cockpit_html_prefers_path_links_on_ts_net_request_without_base_url() {
        let hosts = sample_hosts();
        let html = render_cockpit_html(
            &hosts,
            18080,
            "aspen3",
            None,
            Some("aspen3-1.bison-tailor.ts.net:7444"),
            None,
            false,
        );
        assert!(html.contains("var preferPath = true;"));
        assert!(html.contains("href=\"/p/local/3000/\""));
        assert!(html.contains("http://3000.local.localhost:18080"));
    }
}
