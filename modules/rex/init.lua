-- Declarative Rex server actions for Onix Liquid Compute.
--
-- Note: Rex 1.0.1 forbids dots in custom `rex.action` names (dotted names are
-- reserved for client and block actions), so these palette/CLI actions use
-- underscore names: `onix_beam`, `onix_pour_desktop`, `onix_desk_save`, and
-- `onix_desk_restore`.

local function run_rex_niri(argv)
  local r, err = rex.exec(argv, { timeout = 25 })
  if r == nil then
    error(err, 0)
  end
  if not r.ok then
    local detail = (r.stderr ~= "" and r.stderr) or (r.stdout ~= "" and r.stdout) or ("exit " .. tostring(r.code))
    error(detail, 0)
  end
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

-- Trust Antigravity CLI OSC 7577 Program Resume reports (`agy --conversation <uuid>`).
-- Print/one-shot flags (-p/--print/--prompt) are intentionally omitted so non-interactive
-- runs are never resumed, while interactive session flags are preserved or dropped safely.
rex.set("resume.trust.agy", {
  command = { "agy", "--conversation", rex.match.uuid },
  except = {
    "acp",
    "agent",
    "agents",
    "changelog",
    "help",
    "install",
    "mcp",
    "mic-serve",
    "models",
    "plugin",
    "plugins",
  },
  flags = {
    ["-c"] = "drop",
    ["--continue"] = "drop",
    ["--conversation"] = { "drop", values = 1 },
    ["-i"] = { "drop", values = 1 },
    ["--prompt-interactive"] = { "drop", values = 1 },
    ["--new-project"] = "drop",
    ["--add-dir"] = { "keep", values = 1 },
    ["--agent"] = { "keep", values = 1 },
    ["--dangerously-skip-permissions"] = "keep",
    ["--effort"] = { "keep", values = 1 },
    ["--log-file"] = { "keep", values = 1 },
    ["--mode"] = { "keep", values = 1 },
    ["--model"] = { "keep", values = 1 },
    ["--project"] = { "keep", values = 1 },
    ["--remote-agent"] = "keep",
    ["--remote-control"] = "keep",
    ["--sandbox"] = "keep",
    ["--settings"] = { "keep", values = 1 },
  },
  env = {
    AGY_PROFILE_HOME = "keep",
    ANTIGRAVITY_CLI_CONFIG_DIR = "keep",
    GEMINI_CONFIG_DIR = "keep",
  },
})

-- Trust OMP OSC 7577 Program Resume reports (`omp --resume <uuid>`).
-- Non-interactive/ephemeral flags (-p/--print/--mode/--no-session/--export/--alias/--no-ui/--wait-async)
-- are intentionally omitted so batch or ephemeral runs are never resumed.
rex.set("resume.trust.omp", {
  command = { "omp", "--resume", rex.match.uuid },
  except = {
    "acp",
    "agents",
    "anonymize",
    "auth",
    "auth-broker",
    "auth-gateway",
    "bash",
    "bench",
    "browser-relay",
    "cleanse",
    "clip",
    "collab",
    "commit",
    "completions",
    "compress",
    "config",
    "dry-balance",
    "find",
    "gallery",
    "gc",
    "git",
    "grep",
    "grievances",
    "if-bench",
    "images",
    "install",
    "join",
    "login",
    "models",
    "play",
    "plugin",
    "predict",
    "ps",
    "read",
    "render",
    "say",
    "search",
    "session",
    "setup",
    "sh",
    "share",
    "shell",
    "skill",
    "ssh",
    "stats",
    "stream",
    "tiny-models",
    "token",
    "toks",
    "ttsr",
    "update",
    "usage",
    "worktree",
    "zsh",
  },
  flags = {
    ["-c"] = "drop",
    ["--continue"] = "drop",
    ["-r"] = { "drop", values = "optional" },
    ["--resume"] = { "drop", values = "optional" },
    ["--restore"] = { "drop", values = "optional" },
    ["--goal"] = { "drop", values = 1 },
    ["--from-claude"] = "drop",
    ["--from-codex"] = "drop",
    ["--cwd"] = { "drop", values = 1 },
    ["--add-dir"] = { "keep", values = 1 },
    ["--advisor"] = "keep",
    ["--allow-home"] = "keep",
    ["--append-system-prompt"] = { "keep", values = 1 },
    ["--approval-mode"] = { "keep", values = 1 },
    ["--auto-approve"] = "keep",
    ["--config"] = { "keep", values = 1 },
    ["-e"] = { "keep", values = 1 },
    ["--extension"] = { "keep", values = 1 },
    ["--hide-thinking"] = "keep",
    ["--hook"] = { "keep", values = 1 },
    ["--model"] = { "keep", values = 1 },
    ["--models"] = { "keep", values = 1 },
    ["--no-context-files"] = "keep",
    ["--no-extensions"] = "keep",
    ["--no-lsp"] = "keep",
    ["--no-prewalk"] = "keep",
    ["--no-pty"] = "keep",
    ["--no-rules"] = "keep",
    ["--no-skills"] = "keep",
    ["--no-title"] = "keep",
    ["--no-tools"] = "keep",
    ["--plan"] = { "keep", values = 1 },
    ["--plan-yolo"] = "keep",
    ["--plan-yolo-into"] = { "keep", values = 1 },
    ["--plugin-dir"] = { "keep", values = 1 },
    ["--prewalk"] = "keep",
    ["--prewalk-into"] = { "keep", values = 1 },
    ["--profile"] = { "keep", values = 1 },
    ["--provider"] = { "keep", values = 1 },
    ["--service-tier"] = { "keep", values = 1 },
    ["--session-dir"] = { "keep", values = 1 },
    ["--skills"] = { "keep", values = 1 },
    ["--slow"] = { "keep", values = 1 },
    ["--smol"] = { "keep", values = 1 },
    ["--system-prompt"] = { "keep", values = 1 },
    ["--system-prompt-template"] = { "keep", values = 1 },
    ["--thinking"] = { "keep", values = 1 },
    ["--tools"] = { "keep", values = 1 },
  },
  env = {
    OMP_PROFILE = "keep",
    PI_CODING_AGENT_DIR = "keep",
    PI_PLAN_MODEL = "keep",
    PI_SLOW_MODEL = "keep",
    PI_SMOL_MODEL = "keep",
  },
})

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
