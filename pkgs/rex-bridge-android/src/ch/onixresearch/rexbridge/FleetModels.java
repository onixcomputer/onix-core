package ch.onixresearch.rexbridge;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

public final class FleetModels {
    private FleetModels() {}

    public static final class HostInfo {
        public final String name;
        public final String hostId;
        public final boolean local;
        public final boolean reachable;
        public final int sessionCount;
        public final int attentionCount;

        public HostInfo(String name, String hostId, boolean local, boolean reachable,
                        int sessionCount, int attentionCount) {
            this.name = name;
            this.hostId = hostId;
            this.local = local;
            this.reachable = reachable;
            this.sessionCount = sessionCount;
            this.attentionCount = attentionCount;
        }
    }

    public static final class SessionInfo {
        public final String host;
        public final String hostId;
        public final String id;
        public final String blockId;
        public final String label;
        public final String status;
        public final String attentionMessage;
        public final boolean local;
        public final boolean openInNiri;

        public SessionInfo(String host, String hostId, String id, String blockId,
                           String label, String status, String attentionMessage,
                           boolean local, boolean openInNiri) {
            this.host = host;
            this.hostId = hostId;
            this.id = id;
            this.blockId = blockId;
            this.label = label;
            this.status = status;
            this.attentionMessage = attentionMessage;
            this.local = local;
            this.openInNiri = openInNiri;
        }

        public String displayTitle() {
            if (label != null && !label.isEmpty()) return label;
            return id != null ? id : "session";
        }

        /**
         * Strips redundant leading "[host] " prefixes (e.g. "[britton-desktop] onix-core" -> "onix-core")
         * so the title stays crisp and uncluttered while the host renders in its own badge.
         */
        public String cleanTitle() {
            String raw = displayTitle().trim();
            if (raw.startsWith("[")) {
                int close = raw.indexOf(']');
                if (close > 1 && close < 36) {
                    String rest = raw.substring(close + 1).trim();
                    if (!rest.isEmpty()) return rest;
                }
            }
            return raw;
        }

        public String hostSlug(String activeBaseUrl) {
            String slug = canonicalHostSlug(host, local, activeBaseUrl);
            return slug != null ? slug : (host != null && !host.isEmpty() ? host : "host");
        }

        public String resolvedHostName(String activeBaseUrl) {
            String slug = hostSlug(activeBaseUrl);
            switch (slug) {
                case "bd": return "britton-desktop";
                case "a3": return "aspen3";
                case "a1": return "aspen1";
                case "a2": return "aspen2";
                case "air": return "britton-air";
                case "if": return "instantfill-vm";
                default: return host != null && !host.isEmpty() ? host : slug;
            }
        }

        public boolean needsAttention() {
            return "blocked".equalsIgnoreCase(status) || "error".equalsIgnoreCase(status);
        }

        public String uniqueKey() {
            return host + "/" + id;
        }
    }

    public static final class PortEntry {
        public final String host;
        public final int port;
        public final String process;
        public final String tailnetUrl;
        public final String pathUrl;

        public PortEntry(String host, int port, String process, String tailnetUrl, String pathUrl) {
            this.host = host;
            this.port = port;
            this.process = process;
            this.tailnetUrl = tailnetUrl;
            this.pathUrl = pathUrl;
        }
    }

    public static final class KilnOption {
        public final String label;
        public final String value;

        public KilnOption(String label, String value) {
            this.label = label;
            this.value = value;
        }
    }

    public static final class KilnDecision {
        public final String id;
        public final String question;
        public final String context;
        public final List<KilnOption> options;

        public KilnDecision(String id, String question, String context, List<KilnOption> options) {
            this.id = id;
            this.question = question;
            this.context = context;
            this.options = options;
        }
    }

    public static final class FleetSnapshot {
        public final String activeBaseUrl;
        public final String tailnetUrl;
        public final int attentionCount;
        public final List<HostInfo> hosts;
        public final List<SessionInfo> sessions;
        public final List<PortEntry> ports;
        public final boolean kilnReachable;
        public final List<KilnDecision> kilnDecisions;
        public final int kilnClaimsCount;
        public final String rawJson;

        public FleetSnapshot(String activeBaseUrl, String tailnetUrl, int attentionCount,
                             List<HostInfo> hosts, List<SessionInfo> sessions,
                             List<PortEntry> ports, boolean kilnReachable,
                             List<KilnDecision> kilnDecisions, int kilnClaimsCount,
                             String rawJson) {
            this.activeBaseUrl = activeBaseUrl;
            this.tailnetUrl = tailnetUrl;
            this.attentionCount = attentionCount;
            this.hosts = hosts;
            this.sessions = sessions;
            this.ports = ports;
            this.kilnReachable = kilnReachable;
            this.kilnDecisions = kilnDecisions;
            this.kilnClaimsCount = kilnClaimsCount;
            this.rawJson = rawJson;
        }

        public int blockedCount() {
            int n = 0;
            for (SessionInfo s : sessions) {
                if (s.needsAttention()) n++;
            }
            return n;
        }

        public int activeCount() {
            int n = 0;
            for (SessionInfo s : sessions) {
                if ("working".equalsIgnoreCase(s.status) || s.needsAttention()) n++;
            }
            return n;
        }

        public SessionInfo topAttentionSession() {
            for (SessionInfo s : sessions) {
                if (s.needsAttention()) return s;
            }
            return sessions.isEmpty() ? null : sessions.get(0);
        }

        public SessionInfo topBlockedOnly() {
            for (SessionInfo s : sessions) {
                if (s.needsAttention()) return s;
            }
            return null;
        }

        public String formatHostDots() {
            String[] canonicalOrder = new String[] { "bd", "a3", "a1", "a2", "air", "if" };
            Map<String, Boolean> statusBySlug = new HashMap<>();
            for (HostInfo h : hosts) {
                String slug = canonicalHostSlug(h.name, h.local, activeBaseUrl);
                if (slug != null) {
                    Boolean prev = statusBySlug.get(slug);
                    statusBySlug.put(slug, Boolean.TRUE.equals(prev) || h.reachable);
                }
            }
            StringBuilder sb = new StringBuilder();
            for (String slug : canonicalOrder) {
                if (sb.length() > 0) sb.append(' ');
                boolean up = Boolean.TRUE.equals(statusBySlug.get(slug));
                sb.append(up ? "●" : "○").append(slug);
            }
            return sb.toString();
        }
    }

    public static final class ActionResult {
        public final boolean ok;
        public final int httpCode;
        public final String message;
        public final JSONObject json;

        public ActionResult(boolean ok, int httpCode, String message, JSONObject json) {
            this.ok = ok;
            this.httpCode = httpCode;
            this.message = message;
            this.json = json;
        }
    }

    public static int statusRank(String status) {
        if (status == null) return 4;
        switch (status.toLowerCase(Locale.US)) {
            case "blocked": return 0;
            case "error": return 1;
            case "working": return 2;
            case "done": return 3;
            default: return 4;
        }
    }

    public static String statusGlyph(String status) {
        if (status == null) return "·";
        switch (status.toLowerCase(Locale.US)) {
            case "blocked": return "⚠";
            case "error": return "✖";
            case "working": return "●";
            case "done": return "✓";
            default: return "○";
        }
    }

    public static String canonicalHostSlug(String hostName, boolean isLocal, String activeBaseUrl) {
        String raw = hostName == null ? "" : hostName.trim().toLowerCase(Locale.US);
        if (raw.endsWith(".local")) {
            raw = raw.substring(0, raw.length() - ".local".length());
        }
        if ("local".equals(raw) || isLocal) {
            if (activeBaseUrl != null && activeBaseUrl.toLowerCase(Locale.US).contains("aspen3")) {
                return "a3";
            }
            return "bd";
        }
        if (raw.contains("britton-desktop") || raw.equals("bd")) return "bd";
        if (raw.startsWith("aspen3") || raw.equals("a3")) return "a3";
        if (raw.startsWith("aspen1") || raw.equals("a1")) return "a1";
        if (raw.startsWith("aspen2") || raw.equals("a2")) return "a2";
        if (raw.contains("britton-air") || raw.contains("macbook-air") || raw.equals("air")) return "air";
        if (raw.contains("instantfill") || raw.equals("if")) return "if";
        return raw.isEmpty() ? null : raw;
    }

    private static String optStr(JSONObject obj, String... keys) {
        if (obj == null) return "";
        for (String k : keys) {
            if (obj.has(k) && !obj.isNull(k)) {
                String v = obj.optString(k, "").trim();
                if (!v.isEmpty()) return v;
            }
        }
        return "";
    }

    public static FleetSnapshot parseStatusJson(String rawJson, String activeBaseUrl) {
        if (rawJson == null || rawJson.trim().isEmpty()) {
            return null;
        }
        try {
            JSONObject root = new JSONObject(rawJson);
            String tailnetUrl = optStr(root, "tailnet_url", "base_url");
            int attentionCount = root.optInt("attention_count", 0);

            List<HostInfo> hosts = new ArrayList<>();
            Map<String, String> hostIdByName = new HashMap<>();
            JSONArray hostArr = root.optJSONArray("hosts");
            if (hostArr != null) {
                for (int i = 0; i < hostArr.length(); i++) {
                    JSONObject h = hostArr.optJSONObject(i);
                    if (h == null) continue;
                    String name = optStr(h, "name");
                    String hostId = optStr(h, "host_id");
                    boolean local = h.optBoolean("local", false);
                    boolean reachable = h.optBoolean("reachable", false);
                    int sCount = h.optInt("session_count", 0);
                    int aCount = h.optInt("attention_count", 0);
                    hosts.add(new HostInfo(name, hostId, local, reachable, sCount, aCount));
                    if (!name.isEmpty() && !hostId.isEmpty()) {
                        hostIdByName.put(name, hostId);
                    }
                }
            }

            List<SessionInfo> sessions = new ArrayList<>();
            JSONArray sessArr = root.optJSONArray("sessions");
            if (sessArr != null) {
                for (int i = 0; i < sessArr.length(); i++) {
                    JSONObject s = sessArr.optJSONObject(i);
                    if (s == null) continue;
                    String host = optStr(s, "host");
                    String hostId = optStr(s, "host_id");
                    if (hostId.isEmpty() && hostIdByName.containsKey(host)) {
                        hostId = hostIdByName.get(host);
                    }
                    String id = optStr(s, "id", "session_id");
                    String blockId = optStr(s, "block_id");
                    if (blockId.isEmpty()) {
                        JSONArray blocks = s.optJSONArray("blocks");
                        if (blocks != null && blocks.length() > 0) {
                            JSONObject b0 = blocks.optJSONObject(0);
                            blockId = optStr(b0, "id");
                        }
                    }
                    String label = optStr(s, "label");
                    String status = optStr(s, "status");
                    if (status.isEmpty()) status = "idle";
                    String msg = optStr(s, "attention_message");
                    boolean local = s.optBoolean("local", false);
                    boolean openInNiri = s.optBoolean("open_in_niri", false);
                    sessions.add(new SessionInfo(host, hostId, id, blockId, label, status, msg, local, openInNiri));
                }
            }

            Collections.sort(sessions, new Comparator<SessionInfo>() {
                @Override
                public int compare(SessionInfo a, SessionInfo b) {
                    int r = Integer.compare(statusRank(a.status), statusRank(b.status));
                    if (r != 0) return r;
                    int h = a.host.compareToIgnoreCase(b.host);
                    if (h != 0) return h;
                    return a.displayTitle().compareToIgnoreCase(b.displayTitle());
                }
            });

            List<PortEntry> ports = new ArrayList<>();
            JSONArray portArr = root.optJSONArray("ports");
            if (portArr != null) {
                for (int i = 0; i < portArr.length(); i++) {
                    JSONObject p = portArr.optJSONObject(i);
                    if (p == null) continue;
                    String host = optStr(p, "host");
                    int port = p.optInt("port", 0);
                    if (port <= 0) continue;
                    String proc = optStr(p, "process");
                    String tUrl = optStr(p, "tailnet_url");
                    String pUrl = optStr(p, "path_url");
                    ports.add(new PortEntry(host, port, proc, tUrl, pUrl));
                }
            }

            boolean kilnReachable = false;
            int kilnClaims = 0;
            List<KilnDecision> decisions = new ArrayList<>();
            JSONObject kilnObj = root.optJSONObject("kiln");
            if (kilnObj != null) {
                kilnReachable = kilnObj.optBoolean("reachable", false);
                kilnClaims = kilnObj.optInt("claims_count", 0);
                decisions = parseKilnDecisions(kilnObj);
            }

            return new FleetSnapshot(
                    activeBaseUrl, tailnetUrl, attentionCount,
                    hosts, sessions, ports,
                    kilnReachable, decisions, kilnClaims, rawJson);
        } catch (Exception e) {
            return null;
        }
    }

    public static List<KilnDecision> parseKilnDecisions(JSONObject kilnObj) {
        List<KilnDecision> list = new ArrayList<>();
        if (kilnObj == null) return list;
        JSONArray arr = kilnObj.optJSONArray("decisions");
        if (arr == null) return list;
        for (int i = 0; i < arr.length(); i++) {
            JSONObject d = arr.optJSONObject(i);
            if (d == null) continue;
            String id = optStr(d, "id", "decision_id");
            if (id.isEmpty()) continue;
            String q = optStr(d, "question", "prompt", "title", "summary", "message");
            if (q.isEmpty()) q = "Pending Kiln decision";
            String ctx = optStr(d, "context", "detail", "repo", "agent");

            List<KilnOption> options = new ArrayList<>();
            JSONArray opts = d.optJSONArray("options");
            if (opts == null) opts = d.optJSONArray("choices");
            if (opts != null) {
                for (int j = 0; j < opts.length(); j++) {
                    Object item = opts.opt(j);
                    if (item instanceof String) {
                        String s = ((String) item).trim();
                        if (!s.isEmpty()) options.add(new KilnOption(s, s));
                    } else if (item instanceof JSONObject) {
                        JSONObject o = (JSONObject) item;
                        String lbl = optStr(o, "label", "text", "value");
                        String val = optStr(o, "value", "label", "text");
                        if (!lbl.isEmpty()) {
                            options.add(new KilnOption(lbl, val.isEmpty() ? lbl : val));
                        }
                    }
                }
            }
            list.add(new KilnDecision(id, q, ctx, options));
        }
        return list;
    }
}
