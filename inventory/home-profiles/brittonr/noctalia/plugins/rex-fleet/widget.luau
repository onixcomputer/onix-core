--!strict
-- Rex fleet bar pill: polls `rex-niri status --json`, surfaces blocked/error
-- agents across hosts as an attention badge, shows open/total sessions when
-- healthy, and opens the fuzzel fleet picker on left click.

type BlockInfo = {
  id: string,
  title: string?,
  status: string?,
  open_in_niri: boolean?,
  niri_window_id: number?,
}

type PortInfo = {
  port: number,
  addr: string?,
  process: string?,
  mesh_url: string?,
}

type SessionInfo = {
  id: string,
  label: string?,
  status: string?,
  open_in_niri: boolean?,
  niri_window_id: number?,
  blocks: { BlockInfo }?,
  ports: { PortInfo }?,
}

type HostInfo = {
  name: string,
  ["local"]: boolean?,
  reachable: boolean?,
  sessions: { SessionInfo }?,
}

type BlockedInfo = {
  host: string,
  session: string,
  status: string?,
  message: string?,
}

type StatusReport = {
  hosts: { HostInfo },
  total_hosts: number?,
  reachable_hosts: number?,
  total_sessions: number?,
  open_windows: number?,
  attention_count: number?,
  blocked: { BlockedInfo }?,
}

local commandTimeoutMs = 4000
local maxTransientFailures = 3
local maxPortsPerSession = 3
local maxMeshPorts = 6
local defaultPortMeshUrl = "http://127.0.0.1:18080"

local report: StatusReport? = nil
local errorText = ""
local consecutiveErrors = 0
local running = false
local nextPoll = 0

local function cfgString(key: string): string
  local v = noctalia.getConfig(key)
  return if type(v) == "string" then v else ""
end

local function pollSeconds(): number
  local v = noctalia.getConfig("pollInterval")
  if type(v) == "number" and v >= 2 then
    return v
  end
  return 10
end

local function formatPort(p: PortInfo): string
  if p.process and p.process ~= "" then
    return `:{p.port} ({p.process})`
  end
  return `:{p.port}`
end

local function formatPorts(ports: { PortInfo }?): string?
  if not ports or #ports == 0 then
    return nil
  end
  local items: { string } = {}
  local limit = math.min(#ports, maxPortsPerSession)
  for i = 1, limit do
    table.insert(items, formatPort(ports[i]))
  end
  if #ports > maxPortsPerSession then
    table.insert(items, `+{#ports - maxPortsPerSession}`)
  end
  return table.concat(items, " ")
end

local function formatSession(s: SessionInfo): string
  local name = if s.label and s.label ~= "" then s.label else s.id
  local parts: { string } = { name }
  if s.blocks and #s.blocks > 1 then
    table.insert(parts, `({#s.blocks} panes)`)
  end
  if s.status and s.status ~= "" then
    table.insert(parts, `[{s.status}]`)
  end
  if s.open_in_niri then
    table.insert(parts, "[Niri]")
  end
  local portsText = formatPorts(s.ports)
  if portsText then
    table.insert(parts, portsText)
  end
  return table.concat(parts, " ")
end

local function portMeshOrigin(url: string?): string?
  if not url or url == "" then
    return nil
  end
  return string.match(url, "^(https?://[^/]+)") or url
end

local function portMeshSummary(r: StatusReport): string?
  local seen: { [number]: boolean } = {}
  local ports: { string } = {}
  local totalCount = 0
  local meshOrigin: string? = nil

  for _, host in r.hosts do
    if host.reachable and host.sessions then
      for _, sess in host.sessions do
        if sess.ports then
          for _, p in sess.ports do
            if not meshOrigin then
              meshOrigin = portMeshOrigin(p.mesh_url)
            end
            if not seen[p.port] then
              seen[p.port] = true
              totalCount += 1
              if totalCount <= maxMeshPorts then
                table.insert(ports, `:{p.port}`)
              end
            end
          end
        end
      end
    end
  end

  if totalCount == 0 then
    return nil
  end
  if totalCount > maxMeshPorts then
    table.insert(ports, `+{totalCount - maxMeshPorts}`)
  end

  local baseUrl = meshOrigin or defaultPortMeshUrl
  return `{baseUrl} ({table.concat(ports, ", ")})`
end

local function tooltipRows(r: StatusReport): { TooltipRow }
  local rows: { TooltipRow } = {}

  if errorText ~= "" then
    table.insert(rows, {
      key = "Stale",
      value = errorText,
    })
  end

  if r.blocked then
    for _, item in r.blocked do
      local status = if item.status and item.status ~= "" then item.status else "blocked"
      local detail = if item.message and item.message ~= "" then `: {item.message}` else ""
      table.insert(rows, {
        key = `! {item.host}/{item.session}`,
        value = `[{status}]{detail}`,
      })
    end
  end

  local reachableHosts = r.reachable_hosts or 0
  local totalHosts = r.total_hosts or #r.hosts
  local openWindows = r.open_windows or 0
  local totalSessions = r.total_sessions or 0
  table.insert(rows, {
    key = "Fleet",
    value = `{reachableHosts}/{totalHosts} hosts, {openWindows}/{totalSessions} open`,
  })

  local meshSummary = portMeshSummary(r)
  if meshSummary then
    table.insert(rows, {
      key = "Port Mesh",
      value = meshSummary,
    })
  end

  for _, host in r.hosts do
    local hostKey = if host["local"] then `{host.name} (local)` else host.name
    if not host.reachable then
      table.insert(rows, { key = hostKey, value = "offline" })
    else
      local sessions = host.sessions or {}
      if #sessions == 0 then
        table.insert(rows, { key = hostKey, value = "reachable (0 sessions)" })
      else
        local formatted: { string } = {}
        for _, sess in sessions do
          table.insert(formatted, formatSession(sess))
        end
        table.insert(rows, { key = hostKey, value = table.concat(formatted, ", ") })
      end
    end
  end

  return rows
end

local function render()
  local r = report
  if r == nil then
    barWidget.setGlyph(if errorText ~= "" then "alert-octagon" else "terminal")
    barWidget.setGlyphColor(if errorText ~= "" then "error" else "on_surface")
    barWidget.setColor(if errorText ~= "" then "error" else "on_surface")
    barWidget.setText("")
    barWidget.setTooltip(if errorText ~= "" then errorText else "Rex fleet: waiting for status")
    return
  end

  local attention = r.attention_count or 0
  local totalSessions = r.total_sessions or 0
  local openWindows = r.open_windows or 0

  if attention > 0 then
    barWidget.setGlyph("alert-triangle")
    barWidget.setGlyphColor("error")
    barWidget.setColor("error")
    barWidget.setText(tostring(attention))
  elseif totalSessions > 0 then
    barWidget.setGlyph("terminal")
    barWidget.setGlyphColor("on_surface")
    barWidget.setColor("on_surface")
    barWidget.setText(if openWindows > 0 then `{openWindows}/{totalSessions}` else tostring(totalSessions))
  else
    barWidget.setGlyph("terminal")
    barWidget.setGlyphColor("on_surface")
    barWidget.setColor("on_surface")
    barWidget.setText("")
  end

  barWidget.setTooltip(tooltipRows(r))
end

local function refresh()
  if running then
    return
  end
  local command = cfgString("rexNiriCommand")
  if command == "" then
    errorText = "rexNiriCommand is not configured"
    render()
    return
  end

  running = true
  nextPoll = os.time() + pollSeconds()
  noctalia.runAsync({ command, "status", "--json" }, function(res: CommandResult)
    running = false
    if res.timedOut then
      errorText = "rex-niri status timed out"
    elseif res.exitCode ~= 0 then
      errorText = noctalia.string.trim(res.stderr)
      if errorText == "" then
        errorText = "rex-niri status exited " .. tostring(res.exitCode)
      end
    else
      local decoded, err = noctalia.json.decode(res.stdout)
      if type(decoded) == "table" and type(decoded.hosts) == "table" then
        report = decoded :: StatusReport
        errorText = ""
      else
        errorText = "unreadable rex-niri status: " .. (err or res.stdout)
      end
    end

    if errorText ~= "" then
      consecutiveErrors += 1
      if consecutiveErrors >= maxTransientFailures then
        report = nil
      end
      noctalia.log("rex-fleet: " .. errorText)
    else
      consecutiveErrors = 0
    end
    render()
  end, commandTimeoutMs)
end

function update()
  if os.time() >= nextPoll then
    refresh()
  end
end

function onClick()
  local command = cfgString("rexNiriCommand")
  if command ~= "" then
    noctalia.runAsync({ command, "picker" })
  end
end

function onMiddleClick()
  local command = cfgString("rexNiriCommand")
  if command ~= "" then
    noctalia.runAsync({ command, "open", "--new", "local" })
  end
end

function onRightClick()
  refresh()
end

function onIpc(event: string, _payload: string?)
  if event == "refresh" then
    refresh()
  end
end

noctalia.setUpdateInterval(1000)
render()
refresh()
