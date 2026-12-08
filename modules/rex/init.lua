-- Declarative Rex server actions for Onix Liquid Compute.
--
-- Note: Rex 1.0.1 forbids dots in custom `rex.action` names (dotted names are
-- reserved for client and block actions), so these palette/CLI actions use
-- underscore names: `onix_beam`, `onix_pour_desktop`, `onix_pour`,
-- `onix_spawn`, `onix_kiln_decisions`, `onix_open_port`, `onix_desk_save`,
-- and `onix_desk_restore`.

local DEFAULT_KILN_URL = "http://100.110.43.11:8095"
local DEFAULT_PORT_MESH_BASE_URL = "https://britton-desktop.bison-tailor.ts.net:7444"
local DEFAULT_SPAWN_CWD = "~/git/onix-core"

local FLEET_HOSTS = {
  { id = "britton-desktop", title = "britton-desktop", subtitle = "Blackhole P150x2 workstation / Port Mesh", icon = "server" },
  { id = "aspen1", title = "aspen1", subtitle = "Strix Halo ROCm / Radicle forge", icon = "server" },
  { id = "aspen2", title = "aspen2", subtitle = "OnixOS compute node", icon = "server" },
  { id = "aspen3", title = "aspen3", subtitle = "Strix Halo laptop / Port Mesh backup", icon = "server" },
  { id = "britton-air", title = "britton-air", subtitle = "macOS Apple Silicon / MLX", icon = "server" },
}

local SPAWN_AGENTS = {
  { id = "agy", title = "agy", subtitle = "Antigravity CLI agent", icon = "code" },
  { id = "claude", title = "claude", subtitle = "Claude Code agent", icon = "code" },
  { id = "omp", title = "omp", subtitle = "Oh-My-Pi agent", icon = "code" },
  { id = "codex", title = "codex", subtitle = "OpenAI Codex agent", icon = "code" },
  { id = "shell", title = "shell", subtitle = "Interactive login shell", icon = "terminal" },
}

local ALLOWED_AGENTS = {
  agy = true,
  claude = true,
  omp = true,
  codex = true,
  shell = true,
}

local function trim(s)
  if type(s) ~= "string" then
    return ""
  end
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function run_cmd(argv, timeout_secs)
  local r, err = rex.exec(argv, { timeout = timeout_secs or 25 })
  if r == nil then
    error(err, 0)
  end
  if not r.ok then
    local detail = (r.stderr ~= "" and r.stderr) or (r.stdout ~= "" and r.stdout) or ("exit " .. tostring(r.code))
    error(detail, 0)
  end
  return r
end

local function run_rex_niri(argv)
  local r = run_cmd(argv, 25)
  if r.stdout ~= "" then
    local parsed = rex.json.decode(r.stdout)
    if parsed ~= nil then
      return parsed
    end
  end
  return { output = r.stdout }
end

local function reject_dash(value, field)
  if value ~= nil and value ~= "" and value:sub(1, 1) == "-" then
    error(field .. " must not start with '-'", 0)
  end
end

local function local_hostname()
  local env_host = trim(os.getenv("HOSTNAME"))
  if env_host ~= "" then
    return (env_host:gsub("%..*$", ""))
  end
  local ok, r = pcall(rex.exec, { "hostname", "-s" }, { timeout = 3 })
  if ok and r ~= nil and r.ok then
    local h = trim(r.stdout)
    if h ~= "" then
      return h
    end
  end
  local fh = io.open("/etc/hostname", "r")
  if fh ~= nil then
    local line = trim(fh:read("*l") or "")
    fh:close()
    if line ~= "" then
      return (line:gsub("%..*$", ""))
    end
  end
  return "local"
end

local function is_prompt_unavailable(reason)
  return reason == "unsupported"
    or reason == "no_client"
    or reason == "busy"
    or reason == "timeout"
end

local function ui_pick(opts)
  if rex.ui == nil or type(rex.ui.pick) ~= "function" then
    return nil, "unsupported", "rex.ui.pick unavailable"
  end
  local choice, reason, detail = rex.ui.pick(opts)
  if choice == nil then
    return nil, reason or "cancelled", detail
  end
  if type(choice) == "table" then
    return trim(choice.text or ""), nil, nil
  end
  return trim(tostring(choice)), nil, nil
end

local function ui_input(opts)
  if rex.ui == nil or type(rex.ui.input) ~= "function" then
    return nil, "unsupported", "rex.ui.input unavailable"
  end
  local text, reason, detail = rex.ui.input(opts)
  if text == nil then
    return nil, reason or "cancelled", detail
  end
  return trim(tostring(text)), nil, nil
end

local function slugify(s, fallback)
  local cleaned = trim(s):lower():gsub("[^a-z0-9._-]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
  if cleaned == "" then
    return fallback
  end
  return cleaned
end

local function derive_spawn_label(cwd, agent)
  local trimmed = trim(cwd):gsub("/+$", "")
  local base = trimmed:match("([^/]+)$") or "work"
  if base == "~" or base == "" then
    base = "home"
  end
  local base_slug = slugify(base, "work")
  if agent == "shell" then
    return base_slug
  end
  return base_slug .. "-" .. agent
end

local function validate_http_url(url, field)
  local u = trim(url):gsub("/+$", "")
  reject_dash(u, field)
  if not (u:match("^https?://[%w%.%-:%[%]]+$") or u:match("^https?://[%w%.%-:%[%]]+/")) then
    error(field .. " must be an http:// or https:// URL", 0)
  end
  return u
end

local function validate_decision_id(id)
  local clean = trim(id)
  if #clean ~= 64 or not clean:match("^[0-9a-f]+$") then
    error("decision_id must be 64 lowercase hex characters", 0)
  end
  return clean
end

local function curl_json(method, url, body_tbl)
  local argv = {
    "curl",
    "-fsS",
    "--max-time",
    "8",
    "-X",
    method,
    "-H",
    "Accept: application/json",
  }
  if body_tbl ~= nil then
    table.insert(argv, "-H")
    table.insert(argv, "Content-Type: application/json")
    table.insert(argv, "--data-binary")
    table.insert(argv, rex.json.encode(body_tbl))
  end
  table.insert(argv, url)
  local r = run_cmd(argv, 10)
  if trim(r.stdout) == "" then
    return {}
  end
  local parsed = rex.json.decode(r.stdout)
  if parsed == nil then
    return { raw = r.stdout }
  end
  return parsed
end

local function port_mesh_base_url()
  local raw = trim(os.getenv("REX_NIRI_PORT_MESH_BASE_URL"))
  if raw == "" then
    raw = DEFAULT_PORT_MESH_BASE_URL
  end
  return (raw:gsub("/+$", ""))
end

local function build_port_mesh_url(base_url, host_name, port_num, existing_mesh_url)
  if type(existing_mesh_url) == "string" and existing_mesh_url:match("^https://") then
    return existing_mesh_url
  end
  return base_url .. "/p/" .. slugify(host_name, "local") .. "/" .. tostring(math.floor(port_num)) .. "/"
end

rex.action{
  name = "onix_beam",
  title = "Onix: Beam Session to Desktop",
  description = "Focus or teleport the current Rex session onto the desktop Niri/OmniWM monitor",
  category = "Onix",
  keywords = "beam focus desktop niri omniwm",
  args = {
    host = "string?",
    target = "string?",
  },
  run = function(ctx, args)
    reject_dash(args.host, "host")
    reject_dash(args.target, "target")
    local argv = { "rex-niri", "beam", "--json" }
    local host = (args.host ~= nil and args.host ~= "" and args.host) or ctx.server
    if host ~= nil and host ~= "" then
      table.insert(argv, "--host")
      table.insert(argv, host)
    end
    if args.target ~= nil and args.target ~= "" then
      table.insert(argv, "--target")
      table.insert(argv, args.target)
    end
    if ctx.session_id ~= nil and ctx.session_id ~= "" then
      table.insert(argv, ctx.session_id)
    end
    return run_rex_niri(argv)
  end,
}

rex.action{
  name = "onix_pour_desktop",
  title = "Onix: Pour Session to Desktop",
  description = "Clone/migrate the current Rex session to britton-desktop (or target host) while preserving CWD and splits",
  category = "Onix",
  keywords = "pour migrate clone desktop britton-desktop",
  args = {
    target = "string?",
    source_host = "string?",
    resume_programs = "boolean?",
  },
  run = function(ctx, args)
    reject_dash(args.target, "target")
    reject_dash(args.source_host, "source_host")
    local target = (args.target ~= nil and args.target ~= "" and args.target) or "britton-desktop"
    local source_host = (args.source_host ~= nil and args.source_host ~= "" and args.source_host) or ctx.server or "local"
    local argv = { "rex-niri", "pour", "--json", "--source-host", source_host }
    if ctx.session_id ~= nil and ctx.session_id ~= "" then
      table.insert(argv, "--session")
      table.insert(argv, ctx.session_id)
    end
    if args.resume_programs ~= false then
      table.insert(argv, "--resume-programs")
    end
    table.insert(argv, target)
    return run_rex_niri(argv)
  end,
}

rex.action{
  name = "onix_pour",
  title = "Onix: Pour Session to Fleet Host",
  description = "Pick any fleet host (britton-desktop, aspen1, aspen2, aspen3, britton-air) and pour the current session there",
  category = "Onix",
  keywords = "pour migrate clone fleet host desktop aspen macbook",
  args = {
    target = "string?",
    source_host = "string?",
    resume_programs = "boolean?",
  },
  run = function(ctx, args)
    local source_host = trim((args.source_host ~= nil and args.source_host ~= "" and args.source_host) or ctx.server or "local")
    reject_dash(source_host, "source_host")

    local effective_source = source_host == "local" and local_hostname() or source_host
    local target = trim(args.target or "")
    if target == "" then
      local items = {}
      for _, h in ipairs(FLEET_HOSTS) do
        if h.id ~= effective_source then
          table.insert(items, {
            id = h.id,
            title = h.title,
            subtitle = h.subtitle,
            icon = h.icon,
          })
        end
      end
      local picked, reason = ui_pick({
        title = "Pour session to host",
        confirm = "Pour",
        items = items,
        allow_other = true,
      })
      if picked == nil then
        if is_prompt_unavailable(reason) then
          target = "britton-desktop"
        else
          return { cancelled = true, reason = reason }
        end
      else
        target = picked
      end
    end

    if target == "" then
      error("target host must not be empty", 0)
    end
    reject_dash(target, "target")

    local argv = { "rex-niri", "pour", "--json", "--source-host", source_host }
    if ctx.session_id ~= nil and ctx.session_id ~= "" then
      table.insert(argv, "--session")
      table.insert(argv, ctx.session_id)
    end
    if args.resume_programs ~= false then
      table.insert(argv, "--resume-programs")
    end
    table.insert(argv, target)
    return run_rex_niri(argv)
  end,
}

rex.action{
  name = "onix_spawn",
  title = "Onix: Spawn Agent Session",
  description = "Place via rex-niri place (or pick a host) and spawn an agy/claude/omp/codex/shell session",
  category = "Onix",
  keywords = "spawn new session agent agy claude omp codex shell place fleet",
  args = {
    host = "string?",
    need = "string?",
    agent = "string?",
    cwd = "string?",
    label = "string?",
  },
  run = function(_ctx, args)
    local interactive = true
    local target_host = trim(args.host or "")
    local need = trim(args.need or "")
    local placement = nil

    if target_host == "" and need == "" then
      local items = {
        { id = "need:auto", title = "Auto (Smart Placement)", subtitle = "Choose best fleet host via rex-niri place", icon = "star", detail = "auto" },
        { id = "need:p150", title = "Need: P150", subtitle = "Tenstorrent Blackhole workstation", icon = "server", detail = "p150" },
        { id = "need:rocm", title = "Need: ROCm GPU", subtitle = "Strix Halo ROCm host", icon = "server", detail = "rocm" },
        { id = "need:macos", title = "Need: macOS / MLX", subtitle = "Apple Silicon MacBook Air", icon = "server", detail = "macos" },
        { id = "need:fast-build", title = "Need: Fast Build", subtitle = "Fastest available build host", icon = "server", detail = "fast-build" },
      }
      for _, h in ipairs(FLEET_HOSTS) do
        table.insert(items, {
          id = "host:" .. h.id,
          title = h.title,
          subtitle = "Direct host — " .. h.subtitle,
          icon = "terminal",
        })
      end
      local picked, reason = ui_pick({
        title = "Spawn where?",
        confirm = "Next",
        items = items,
        allow_other = true,
      })
      if picked == nil then
        if is_prompt_unavailable(reason) then
          interactive = false
          need = "auto"
        else
          return { cancelled = true, reason = reason }
        end
      elseif picked:sub(1, 5) == "need:" then
        need = picked:sub(6)
      elseif picked:sub(1, 5) == "host:" then
        target_host = picked:sub(6)
      else
        target_host = picked
      end
    end

    if target_host == "" then
      if need == "" then
        need = "auto"
      end
      reject_dash(need, "need")
      placement = run_rex_niri({ "rex-niri", "place", "--need", need, "--json" })
      target_host = trim((type(placement) == "table" and placement.recommended_host) or "")
      if target_host == "" then
        target_host = "local"
      end
    end
    reject_dash(target_host, "host")

    local agent = trim(args.agent or "")
    if agent == "" then
      if interactive then
        local picked, reason = ui_pick({
          title = "Spawn agent on " .. target_host,
          confirm = "Next",
          items = SPAWN_AGENTS,
        })
        if picked == nil then
          if is_prompt_unavailable(reason) then
            interactive = false
            agent = "shell"
          else
            return { cancelled = true, reason = reason }
          end
        else
          agent = picked
        end
      else
        agent = "shell"
      end
    end
    agent = agent:lower()
    if not ALLOWED_AGENTS[agent] then
      error("agent must be one of: agy, claude, omp, codex, shell", 0)
    end

    local cwd = trim(args.cwd or "")
    if cwd == "" then
      if interactive then
        local entered, reason = ui_input({
          title = "Working directory (" .. target_host .. " / " .. agent .. ")",
          placeholder = DEFAULT_SPAWN_CWD,
          value = DEFAULT_SPAWN_CWD,
          confirm = "Spawn",
        })
        if entered == nil then
          if is_prompt_unavailable(reason) then
            cwd = DEFAULT_SPAWN_CWD
          else
            return { cancelled = true, reason = reason }
          end
        elseif entered == "" then
          cwd = DEFAULT_SPAWN_CWD
        else
          cwd = entered
        end
      else
        cwd = DEFAULT_SPAWN_CWD
      end
    end
    reject_dash(cwd, "cwd")

    local label = trim(args.label or "")
    if label == "" then
      label = derive_spawn_label(cwd, agent)
    end
    reject_dash(label, "label")

    local self_host = local_hostname()
    local argv = { "rex", "--autostart=false" }
    if target_host ~= "local" and target_host ~= self_host then
      table.insert(argv, "-S")
      table.insert(argv, target_host)
    end
    table.insert(argv, "new")
    table.insert(argv, label)
    table.insert(argv, "--json")
    table.insert(argv, "--cwd")
    table.insert(argv, cwd)
    if agent ~= "shell" then
      table.insert(argv, "--")
      table.insert(argv, agent)
    end

    local r = run_cmd(argv, 20)
    local created = (r.stdout ~= "" and rex.json.decode(r.stdout)) or { output = r.stdout }
    return {
      ok = true,
      host = target_host == "local" and self_host or target_host,
      agent = agent,
      cwd = cwd,
      label = label,
      placement = placement,
      session = created,
    }
  end,
}

rex.action{
  name = "onix_kiln_decisions",
  title = "Onix: Kiln Decisions",
  description = "List pending Kiln decisions and answer them directly from the Rex palette",
  category = "Onix",
  keywords = "kiln decisions approve answer inbox review",
  args = {
    decision_id = "string?",
    answer = "string?",
    kiln_url = "string?",
  },
  run = function(_ctx, args)
    local raw_url = trim((args.kiln_url ~= nil and args.kiln_url ~= "" and args.kiln_url) or os.getenv("REX_NIRI_KILN_URL") or DEFAULT_KILN_URL)
    local kiln_url = validate_http_url(raw_url, "kiln_url")

    local explicit_id = trim(args.decision_id or "")
    local explicit_answer = trim(args.answer or "")
    if explicit_id ~= "" and explicit_answer ~= "" then
      local valid_id = validate_decision_id(explicit_id)
      local resp = curl_json("POST", kiln_url .. "/v1/decisions/" .. valid_id .. "/answer", { text = explicit_answer })
      return {
        ok = true,
        decision_id = valid_id,
        answer = explicit_answer,
        response = resp,
      }
    end

    local fetched = curl_json("GET", kiln_url .. "/v1/decisions", nil)
    local raw_list = {}
    if type(fetched) == "table" then
      if type(fetched.decisions) == "table" then
        raw_list = fetched.decisions
      elseif #fetched > 0 then
        raw_list = fetched
      end
    end

    local pending = {}
    local by_id = {}
    for _, item in ipairs(raw_list) do
      if type(item) == "table" then
        local status = trim(tostring(item.status or "")):lower()
        if status == "" or status == "pending" or status == "open" then
          local id = trim(tostring(item.decision_id or item.id or ""))
          if id ~= "" then
            table.insert(pending, item)
            by_id[id] = item
          end
        end
      end
    end

    if #pending == 0 and explicit_id == "" then
      return {
        ok = true,
        count = 0,
        decisions = {},
        message = "No pending Kiln decisions",
      }
    end

    local decision_id = explicit_id
    if decision_id == "" then
      local pick_items = {}
      for _, dec in ipairs(pending) do
        local id = trim(tostring(dec.decision_id or dec.id))
        local title = trim(tostring(dec.prompt or dec.question or dec.summary or dec.title or id))
        local sub_parts = {}
        if dec.repo ~= nil and trim(tostring(dec.repo)) ~= "" then
          table.insert(sub_parts, trim(tostring(dec.repo)))
        end
        if dec.work_id ~= nil and trim(tostring(dec.work_id)) ~= "" then
          table.insert(sub_parts, trim(tostring(dec.work_id)))
        end
        if dec.kind ~= nil and trim(tostring(dec.kind)) ~= "" then
          table.insert(sub_parts, trim(tostring(dec.kind)))
        end
        table.insert(pick_items, {
          id = id,
          title = title:sub(1, 140),
          subtitle = table.concat(sub_parts, " · "),
          detail = id:sub(1, 8),
          icon = "document",
        })
      end
      local picked, reason = ui_pick({
        title = "Pending Kiln Decisions (" .. tostring(#pending) .. ")",
        confirm = "Select",
        items = pick_items,
      })
      if picked == nil then
        if is_prompt_unavailable(reason) then
          return {
            ok = true,
            count = #pending,
            decisions = pending,
          }
        end
        return { cancelled = true, reason = reason }
      end
      decision_id = picked
    end

    local valid_id = validate_decision_id(decision_id)
    local chosen = by_id[valid_id]
    local answer = explicit_answer

    if answer == "" then
      local opt_items = {}
      if type(chosen) == "table" and type(chosen.options) == "table" then
        for _, opt in ipairs(chosen.options) do
          if type(opt) == "string" and trim(opt) ~= "" then
            local t = trim(opt)
            table.insert(opt_items, { id = t, title = t, icon = "tag" })
          elseif type(opt) == "table" then
            local oid = trim(tostring(opt.value or opt.id or opt.label or ""))
            local otitle = trim(tostring(opt.label or opt.title or oid))
            if oid ~= "" then
              table.insert(opt_items, {
                id = oid,
                title = otitle,
                subtitle = trim(tostring(opt.description or "")),
                icon = "tag",
              })
            end
          end
        end
      end

      local prompt_title = "Answer Kiln decision " .. valid_id:sub(1, 8)
      if type(chosen) == "table" then
        local summary = trim(tostring(chosen.prompt or chosen.question or chosen.summary or ""))
        if summary ~= "" then
          prompt_title = summary:sub(1, 80)
        end
      end

      local entered, reason
      if #opt_items > 0 then
        entered, reason = ui_pick({
          title = prompt_title,
          confirm = "Submit",
          items = opt_items,
          allow_other = true,
        })
      else
        entered, reason = ui_input({
          title = prompt_title,
          placeholder = "Type answer (e.g. approve / reject / guidance)",
          confirm = "Submit",
        })
      end

      if entered == nil then
        if is_prompt_unavailable(reason) then
          return {
            ok = true,
            decision_id = valid_id,
            decision = chosen,
            message = "Pass answer=... to submit",
          }
        end
        return { cancelled = true, reason = reason }
      end
      answer = entered
    end

    if answer == "" then
      error("answer must not be empty", 0)
    end

    local resp = curl_json("POST", kiln_url .. "/v1/decisions/" .. valid_id .. "/answer", { text = answer })
    return {
      ok = true,
      decision_id = valid_id,
      answer = answer,
      response = resp,
    }
  end,
}

rex.action{
  name = "onix_open_port",
  title = "Onix: Open Port Mesh URL",
  description = "List live listening ports across the fleet and open/return their Tailscale Port Mesh URL",
  category = "Onix",
  keywords = "port mesh preview web url localhost open browser",
  args = {
    host = "string?",
    port = "number?",
    open = "boolean?",
  },
  run = function(_ctx, args)
    local base_url = port_mesh_base_url()
    local self_host = local_hostname()
    local selected_url = nil
    local selected_entry = nil

    if args.host ~= nil and trim(args.host) ~= "" and args.port ~= nil then
      local host = trim(args.host)
      reject_dash(host, "host")
      local port_num = math.floor(args.port)
      if port_num < 1 or port_num > 65535 then
        error("port must be between 1 and 65535", 0)
      end
      local effective_host = host == "local" and self_host or host
      selected_url = build_port_mesh_url(base_url, effective_host, port_num, nil)
      selected_entry = { host = effective_host, port = port_num, url = selected_url }
    else
      local status = run_rex_niri({ "rex-niri", "status", "--json" })
      local entries = {}
      local seen = {}
      local filter_host = trim(args.host or "")

      if type(status) == "table" and type(status.hosts) == "table" then
        for _, host_info in ipairs(status.hosts) do
          if type(host_info) == "table" and type(host_info.sessions) == "table" then
            local raw_host = trim(tostring(host_info.name or ""))
            local effective_host = (host_info["local"] or raw_host == "" or raw_host == "local") and self_host or raw_host
            if filter_host == "" or filter_host == effective_host or filter_host == raw_host then
              for _, sess in ipairs(host_info.sessions) do
                if type(sess) == "table" and type(sess.ports) == "table" then
                  local sess_label = trim(tostring(sess.label or sess.id or ""))
                  for _, p in ipairs(sess.ports) do
                    if type(p) == "table" and type(p.port) == "number" then
                      local port_num = math.floor(p.port)
                      if args.port == nil or math.floor(args.port) == port_num then
                        local key = effective_host .. ":" .. tostring(port_num)
                        if not seen[key] then
                          seen[key] = true
                          local url = build_port_mesh_url(base_url, effective_host, port_num, p.mesh_url)
                          table.insert(entries, {
                            host = effective_host,
                            port = port_num,
                            process = trim(tostring(p.process or "")),
                            addr = trim(tostring(p.addr or "")),
                            session = sess_label,
                            url = url,
                          })
                        end
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end

      if #entries == 0 then
        return {
          ok = true,
          count = 0,
          ports = {},
          dashboard_url = base_url .. "/",
          message = "No listening ports found in Rex sessions",
        }
      end

      if #entries == 1 and args.port ~= nil then
        selected_entry = entries[1]
        selected_url = selected_entry.url
      else
        local pick_items = {}
        local by_url = {}
        for _, e in ipairs(entries) do
          local proc_tag = e.process ~= "" and (" (" .. e.process .. ")") or ""
          local sub = e.session ~= "" and (e.session .. " — " .. e.url) or e.url
          table.insert(pick_items, {
            id = e.url,
            title = e.host .. ":" .. tostring(e.port) .. proc_tag,
            subtitle = sub,
            detail = tostring(e.port),
            icon = "globe",
          })
          by_url[e.url] = e
        end
        local dash_url = base_url .. "/"
        table.insert(pick_items, {
          id = dash_url,
          title = "Port Mesh Cockpit Dashboard",
          subtitle = dash_url,
          detail = "ui",
          icon = "link",
        })

        local picked, reason = ui_pick({
          title = "Open Port Mesh URL (" .. tostring(#entries) .. " live)",
          confirm = "Open",
          items = pick_items,
        })
        if picked == nil then
          if is_prompt_unavailable(reason) then
            return {
              ok = true,
              count = #entries,
              dashboard_url = dash_url,
              ports = entries,
            }
          end
          return { cancelled = true, reason = reason }
        end
        selected_url = picked
        selected_entry = by_url[picked]
      end
    end

    local opened = false
    if args.open ~= false and selected_url ~= nil and selected_url ~= "" then
      local ok, r = pcall(rex.exec, { "rex", "--autostart=false", "open", selected_url }, { timeout = 5 })
      if ok and r ~= nil and r.ok then
        opened = true
      end
    end

    return {
      ok = true,
      url = selected_url,
      opened = opened,
      port = selected_entry,
    }
  end,
}

rex.action{
  name = "onix_desk_save",
  title = "Onix: Save Desk Layout",
  description = "Save open rex.* desktop tiles and active Port Mesh URLs via rex-niri",
  category = "Onix",
  keywords = "desk save snapshot layout",
  run = function(_ctx, _args)
    return run_rex_niri({ "rex-niri", "desk", "save", "--json" })
  end,
}

rex.action{
  name = "onix_desk_restore",
  title = "Onix: Restore Desk Layout",
  description = "Restore saved rex.* desktop tiles via rex-niri",
  category = "Onix",
  keywords = "desk restore layout",
  run = function(_ctx, _args)
    return run_rex_niri({ "rex-niri", "desk", "restore", "--json" })
  end,
}

-- Preserve user overrides in $XDG_CONFIG_HOME/rex/init.lua (or ~/.config/rex/init.lua).
local xdg_cfg = os.getenv("XDG_CONFIG_HOME")
local home = os.getenv("HOME")
local cfg_root = (xdg_cfg ~= nil and xdg_cfg ~= "" and xdg_cfg)
  or (home ~= nil and home ~= "" and (home .. "/.config"))
  or nil

if cfg_root ~= nil and not _G.__onix_rex_init_loading then
  local user_init = cfg_root .. "/rex/init.lua"
  local fh = io.open(user_init, "r")
  if fh ~= nil then
    fh:close()
    _G.__onix_rex_init_loading = true
    package.path = cfg_root .. "/rex/?.lua;" .. cfg_root .. "/rex/?/init.lua;" .. package.path
    local ok, err = pcall(dofile, user_init)
    _G.__onix_rex_init_loading = nil
    if not ok then
      error(err, 0)
    end
  end
end
