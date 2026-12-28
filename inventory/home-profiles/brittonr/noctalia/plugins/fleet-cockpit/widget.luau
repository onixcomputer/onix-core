--!strict
-- Fleet & attention cockpit: a quiet glyph while nothing needs you, a bright
-- pill with the alert count when something does, and a calm shield while the
-- onix-flow shield is up and nothing is critical. All probing happens in the
-- fleet-cockpit-status helper, which bounds its own runtime; this script only
-- schedules it asynchronously and renders the report.

type Report = {
  level: string,
  alerts: { string },
  swap_used_mib: number?,
  root_used_pct: number?,
  zpools: { { name: string, capacity_pct: number } }?,
  ssh_clipboard: string?,
  failed_units: { system: { string }, user: { string } }?,
  kiln: { reachable: boolean, open_decisions: number?, claims: number? }?,
  critical: boolean?,
  flow_shield: { active: boolean, since: string? }?,
  deck_count: number?,
}

-- The helper finishes well inside a second; this only guards a wedged host.
local commandTimeoutMs = 5000

local report: Report? = nil
local errorText = ""
local running = false
local nextPoll = 0

local function cfgString(key: string): string
  local v = noctalia.getConfig(key)
  return if type(v) == "string" then v else ""
end

local function pollSeconds(): number
  local v = noctalia.getConfig("pollInterval")
  return if type(v) == "number" then v else 20
end

local function tooltipRows(r: Report): { TooltipRow }
  local rows: { TooltipRow } = {}
  for _, alert in r.alerts do
    table.insert(rows, { key = "!", value = alert })
  end
  if #r.alerts == 0 then
    table.insert(rows, { key = "Status", value = "nothing needs attention" })
  end
  local shield = r.flow_shield
  if shield and shield.active then
    local since = if shield.since then string.sub(shield.since, 12, 16) .. " UTC" else "?"
    table.insert(rows, { key = "Flow shield", value = `on since {since}` })
  end
  if r.deck_count ~= nil then
    table.insert(rows, { key = "Deck", value = `{r.deck_count} card(s) queued` })
  end
  if r.failed_units then
    table.insert(rows, {
      key = "Failed units",
      value = `{#r.failed_units.system} system, {#r.failed_units.user} user`,
    })
  end
  if r.swap_used_mib then
    table.insert(rows, { key = "Swap", value = `{r.swap_used_mib} MiB` })
  end
  if r.root_used_pct then
    table.insert(rows, { key = "/", value = `{r.root_used_pct}%` })
  end
  if r.zpools then
    for _, pool in r.zpools do
      table.insert(rows, { key = `ZFS {pool.name}`, value = `{pool.capacity_pct}%` })
    end
  end
  if r.ssh_clipboard then
    table.insert(rows, { key = "ssh-clipboard", value = r.ssh_clipboard })
  end
  local kiln = r.kiln
  if kiln and kiln.reachable then
    table.insert(rows, {
      key = "Kiln",
      value = `{kiln.open_decisions or 0} decisions, {kiln.claims or 0} claims`,
    })
  else
    table.insert(rows, { key = "Kiln", value = "unreachable" })
  end
  return rows
end

local function render()
  local r = report
  if r == nil then
    barWidget.setGlyph(if errorText ~= "" then "alert-octagon" else "radar")
    barWidget.setGlyphColor(if errorText ~= "" then "error" else "on_surface")
    barWidget.setText("")
    barWidget.setTooltip(if errorText ~= "" then errorText else "Fleet cockpit: waiting for first report")
    return
  end
  local count = #r.alerts
  local shield = r.flow_shield
  if shield and shield.active and not r.critical then
    -- Deep work: a calm shield, no badge; the tooltip still has the queue.
    barWidget.setGlyph("shield")
    barWidget.setGlyphColor("on_surface")
    barWidget.setColor("on_surface")
    barWidget.setText("")
  elseif count > 0 then
    barWidget.setGlyph("alert-triangle")
    barWidget.setGlyphColor("error")
    barWidget.setColor("error")
    barWidget.setText(tostring(count))
  else
    barWidget.setGlyph("radar")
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
  local command = cfgString("statusCommand")
  if command == "" then
    errorText = "statusCommand is not configured"
    render()
    return
  end
  running = true
  nextPoll = os.time() + pollSeconds()
  noctalia.runAsync({ command, "--json" }, function(res: CommandResult)
    running = false
    if res.timedOut then
      errorText = "fleet-cockpit-status timed out"
    elseif res.exitCode ~= 0 then
      errorText = noctalia.string.trim(res.stderr)
      if errorText == "" then
        errorText = "fleet-cockpit-status exited " .. tostring(res.exitCode)
      end
    else
      local decoded, err = noctalia.json.decode(res.stdout)
      if type(decoded) == "table" and type(decoded.alerts) == "table" then
        report = decoded :: Report
        errorText = ""
      else
        errorText = "unreadable report: " .. (err or res.stdout)
      end
    end
    if errorText ~= "" then
      report = nil
      noctalia.log("fleet-cockpit: " .. errorText)
    end
    render()
  end, commandTimeoutMs)
end

function update()
  if os.time() >= nextPoll then
    refresh()
  end
end

-- With cards waiting, the click opens the decision deck; otherwise the
-- jump palette.
function onClick()
  local r = report
  local deck = cfgString("deckCommand")
  if r and (r.deck_count or 0) > 0 and deck ~= "" then
    noctalia.runAsync({ deck, "--spawn" })
    return
  end
  local command = cfgString("clickCommand")
  if command ~= "" then
    noctalia.runAsync({ command })
  end
end

function onMiddleClick()
  local command = cfgString("menuCommand")
  if command ~= "" then
    noctalia.runAsync({ command })
  end
end

function onRightClick()
  refresh()
end

function onIpc(event: string, _payload: string?)
  if event == "refresh" then
    refresh()
  elseif event == "menu" then
    local command = cfgString("menuCommand")
    if command ~= "" then
      noctalia.runAsync({ command })
    end
  elseif event == "theme" then
    local command = cfgString("themeCommand")
    if command ~= "" then
      noctalia.runAsync({ command, "pick" })
    end
  elseif event == "keys" then
    local command = cfgString("keysCommand")
    if command ~= "" then
      noctalia.runAsync({ command })
    end
  end
end

noctalia.setUpdateInterval(1000)
render()
refresh()
