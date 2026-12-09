--!strict
-- Rex fleet bar pill: polls `rex-niri status --json` (resilient to missing or
-- stale `daemon-status.json`), surfaces blocked/error agents as an attention
-- badge, renders rich tooltip session rows, keeps left-click picker /
-- middle-click next-attention / right-click refresh, and exposes one-click
-- Liquid Compute quick actions (Desk Save, Desk Restore, Port Mesh, Pour/Open).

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
  attention_message: string?,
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

type QuickTarget = {
  kind: string, -- "pour" | "open"
  host: string,
  sessionId: string,
  sessionLabel: string,
  previewPort: number?,
}

type ContinuityDevice = {
  device_id: string?,
  device_name: string?,
  platform: string?,
  active: boolean?,
  kind: string?,
  title: string?,
  subtitle: string?,
  url: string?,
  host: string?,
  session_id: string?,
  package_name: string?,
  updated_ms: number?,
}

type ContinuityClipboardItem = {
  id: string?,
  source: string?,
  mime: string?,
  text: string?,
  preview: string?,
  is_otp: boolean?,
  ts_ms: number?,
}

type ContinuityNotification = {
  key: string?,
  device_id: string?,
  package_name: string?,
  app_label: string?,
  title: string?,
  text: string?,
  otp_code: string?,
  can_reply: boolean?,
  ts_ms: number?,
}

type ContinuityState = {
  updated_ms: number?,
  devices: { ContinuityDevice }?,
  clipboard_history: { ContinuityClipboardItem }?,
  notifications: { ContinuityNotification }?,
}

local commandTimeoutMs = 4000
local continuityTimeoutMs = 1500
local actionTimeoutMs = 8000
local maxTransientFailures = 3
local maxPortsPerSession = 3
local maxMeshPorts = 6
local maxBarPills = 4
local maxTooltipSessions = 14
local daemonCacheMaxAgeMs = 15000
local defaultPortMeshUrl = "http://127.0.0.1:18080/"
local tailnetPortMeshUrl = "https://aspen3-1.bison-tailor.ts.net:7444/"
local desktopPourTarget = "britton-desktop"

local report: StatusReport? = nil
local continuityState: ContinuityState? = nil
local errorText = ""
local consecutiveErrors = 0
local continuityConsecutiveErrors = 0
local running = false
local continuityRunning = false
local actionRunning = false
local nextPoll = 0

local function rexNiriCommand(): string
  local v = noctalia.getConfig("rexNiriCommand")
  return if type(v) == "string" then v else ""
end

local function pollSeconds(): number
  local v = noctalia.getConfig("pollInterval")
  if type(v) == "number" and v >= 2 then
    return v
  end
  return 10
end

local function isSafeArg(value: string?): boolean
  if type(value) ~= "string" or value == "" then
    return false
  end
  if string.sub(value, 1, 1) == "-" then
    return false
  end
  if string.find(value, "[%c]") ~= nil then
    return false
  end
  return true
end

local function isSafeHttpUrl(url: string?): boolean
  if type(url) ~= "string" or url == "" then
    return false
  end
  if string.find(url, "[%c%s]") ~= nil then
    return false
  end
  return string.match(url, "^https?://[A-Za-z0-9%.%-:%[%]]+/?$") ~= nil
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

local function truncateText(s: string, maxLen: number): string
  if #s <= maxLen then
    return s
  end
  if maxLen <= 1 then
    return string.sub(s, 1, maxLen)
  end
  return string.sub(s, 1, maxLen - 1) .. "…"
end

local function shortHostPrefix(host: HostInfo): string
  if host["local"] == true or host.name == "local" or host.name == "aspen3" then
    return ""
  end
  if host.name == "britton-desktop" then
    return "desk:"
  end
  if host.name == "britton-air" then
    return "air:"
  end
  return `{host.name}:`
end

local function formatBlockTitles(blocks: { BlockInfo }?): string?
  if not blocks or #blocks == 0 then
    return nil
  end
  local titles: { string } = {}
  local seen: { [string]: boolean } = {}
  for _, blk in blocks do
    if type(blk.title) == "string" and blk.title ~= "" then
      local clean = noctalia.string.trim(blk.title)
      if clean ~= "" and not seen[clean] then
        seen[clean] = true
        table.insert(titles, truncateText(clean, 24))
        if #titles >= 2 then
          break
        end
      end
    end
  end
  if #titles == 0 then
    return nil
  end
  return table.concat(titles, " | ")
end

local function formatSession(s: SessionInfo): string
  local name = if s.label and s.label ~= "" then s.label else s.id
  local parts: { string } = { name }
  if s.blocks and #s.blocks > 1 then
    table.insert(parts, `({#s.blocks}p)`)
  end
  if s.status and s.status ~= "" and s.status ~= "idle" then
    table.insert(parts, `[{s.status}]`)
  end
  if s.open_in_niri then
    if type(s.niri_window_id) == "number" then
      table.insert(parts, `[Niri #{s.niri_window_id}]`)
    else
      table.insert(parts, "[Niri]")
    end
  end
  local titles = formatBlockTitles(s.blocks)
  if titles and titles ~= name then
    table.insert(parts, `"{titles}"`)
  end
  if type(s.attention_message) == "string" and s.attention_message ~= "" then
    table.insert(parts, `— {truncateText(s.attention_message, 36)}`)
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
  local origin = string.match(url, "^(https?://[^/]+)")
  if origin and isSafeHttpUrl(origin .. "/") then
    return origin .. "/"
  end
  return nil
end

local function resolvePortMeshUrls(r: StatusReport?): (string, string)
  if r ~= nil then
    for _, host in r.hosts do
      if host.reachable and host.sessions then
        for _, sess in host.sessions do
          if sess.ports then
            for _, p in sess.ports do
              local origin = portMeshOrigin(p.mesh_url)
              if origin then
                local alt = if origin == defaultPortMeshUrl then tailnetPortMeshUrl else defaultPortMeshUrl
                return origin, alt
              end
            end
          end
        end
      end
    end
  end
  return defaultPortMeshUrl, tailnetPortMeshUrl
end

local function portMeshSummary(r: StatusReport): string?
  local seen: { [number]: boolean } = {}
  local ports: { string } = {}
  local totalCount = 0
  local meshOrigin, _ = resolvePortMeshUrls(r)

  for _, host in r.hosts do
    if host.reachable and host.sessions then
      for _, sess in host.sessions do
        if sess.ports then
          for _, p in sess.ports do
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

  return `{meshOrigin} ({table.concat(ports, ", ")})`
end

local function firstPortNumber(sess: SessionInfo): number?
  if sess.ports and #sess.ports > 0 then
    local p = sess.ports[1].port
    if type(p) == "number" and p >= 1 and p <= 65535 then
      return p
    end
  end
  return nil
end

local function sessionDisplayName(s: SessionInfo): string
  if s.label and s.label ~= "" then
    return s.label
  end
  return s.id
end

local function isAttentionStatus(status: string?): boolean
  return status == "blocked" or status == "error" or status == "needs_input" or status == "waiting"
end

local function findQuickTarget(r: StatusReport?): QuickTarget?
  if r == nil or type(r.hosts) ~= "table" then
    return nil
  end

  local bestPour: QuickTarget? = nil
  local bestOpen: QuickTarget? = nil

  for _, host in r.hosts do
    if host.reachable and isSafeArg(host.name) and type(host.sessions) == "table" then
      local canPourToDesktop = (host["local"] == true or host.name == "local" or host.name == "aspen3")
        and host.name ~= desktopPourTarget
      for _, sess in host.sessions do
        if isSafeArg(sess.id) then
          local label = sessionDisplayName(sess)
          local port = firstPortNumber(sess)
          local isBlocked = isAttentionStatus(sess.status)

          if canPourToDesktop then
            if isBlocked then
              return {
                kind = "pour",
                host = host.name,
                sessionId = sess.id,
                sessionLabel = label,
                previewPort = port,
              }
            elseif bestPour == nil then
              bestPour = {
                kind = "pour",
                host = host.name,
                sessionId = sess.id,
                sessionLabel = label,
                previewPort = port,
              }
            end
          elseif bestOpen == nil or isBlocked then
            bestOpen = {
              kind = "open",
              host = host.name,
              sessionId = sess.id,
              sessionLabel = label,
              previewPort = port,
            }
            if isBlocked then
              break
            end
          end
        end
      end
    end
  end

  return bestPour or bestOpen
end

local function readSeedReportFromDaemonCache(): StatusReport?
  local runtimeDir = noctalia.getenv("XDG_RUNTIME_DIR")
  if type(runtimeDir) ~= "string" or runtimeDir == "" then
    return nil
  end
  local cachePath = `{runtimeDir}/rex-fleet/daemon-status.json`
  if not noctalia.fileExists(cachePath) then
    return nil
  end
  local raw = noctalia.readFile(cachePath)
  if type(raw) ~= "string" or raw == "" then
    return nil
  end
  local decoded, _ = noctalia.json.decode(raw)
  if type(decoded) ~= "table" or type(decoded.hosts) ~= "table" then
    return nil
  end
  local updatedAtMs = decoded.updated_at_ms
  if type(updatedAtMs) ~= "number" or (noctalia.nowMs() - updatedAtMs) > daemonCacheMaxAgeMs then
    return nil
  end

  local reachableHosts = 0
  local totalSessions = 0
  local attentionCount = 0
  local blocked: { BlockedInfo } = {}

  for _, host in decoded.hosts do
    if type(host) == "table" then
      if host.reachable then
        reachableHosts += 1
      end
      if type(host.sessions) == "table" then
        totalSessions += #host.sessions
        for _, sess in host.sessions do
          if type(sess) == "table" and isAttentionStatus(sess.status) then
            attentionCount += 1
            table.insert(blocked, {
              host = if type(host.name) == "string" then host.name else "local",
              session = sessionDisplayName(sess :: SessionInfo),
              status = sess.status,
              message = sess.attention_message,
            })
          end
        end
      end
    end
  end

  return {
    hosts = decoded.hosts :: { HostInfo },
    total_hosts = #decoded.hosts,
    reachable_hosts = reachableHosts,
    total_sessions = totalSessions,
    open_windows = 0,
    attention_count = attentionCount,
    blocked = blocked,
  }
end

type BarWindowPill = {
  host: string,
  sessionId: string,
  sessionLabel: string,
  text: string,
  tooltip: string,
  color: string?,
  rank: number,
  previewPort: number?,
}

local function sessionBarRank(s: SessionInfo): number
  if isAttentionStatus(s.status) then
    return 0
  end
  if s.status == "working" then
    return 1
  end
  if s.open_in_niri then
    return 2
  end
  if s.ports and #s.ports > 0 then
    return 3
  end
  return 4
end

local function collectBarWindowPills(r: StatusReport?): ({ BarWindowPill }, number)
  if r == nil or type(r.hosts) ~= "table" then
    return {}, 0
  end

  local allPills: { BarWindowPill } = {}
  for _, host in r.hosts do
    if host.reachable and isSafeArg(host.name) and type(host.sessions) == "table" then
      local prefix = shortHostPrefix(host)
      for _, sess in host.sessions do
        if isSafeArg(sess.id) then
          local label = sessionDisplayName(sess)
          local rank = sessionBarRank(sess)
          local port = firstPortNumber(sess)
          local paneSuffix = if sess.blocks and #sess.blocks > 1 then `·{#sess.blocks}` else ""
          local portSuffix = if port ~= nil then `:{port}` else ""
          local stateTag = ""
          local color: string? = nil
          if isAttentionStatus(sess.status) then
            stateTag = "! "
            color = "error"
          elseif sess.status == "working" then
            stateTag = "~ "
            color = "primary"
          elseif sess.open_in_niri then
            color = "primary"
          end

          local pillText = `{stateTag}{prefix}{truncateText(label, 14)}{paneSuffix}{portSuffix}`
          local tipParts: { string } = { `{host.name}/{label}` }
          if sess.open_in_niri then
            if type(sess.niri_window_id) == "number" then
              table.insert(tipParts, `Niri #{sess.niri_window_id}`)
            else
              table.insert(tipParts, "open in Niri")
            end
          end
          if sess.blocks and #sess.blocks > 0 then
            table.insert(tipParts, `{#sess.blocks} pane(s)`)
          end
          if sess.status and sess.status ~= "" then
            table.insert(tipParts, `[{sess.status}]`)
          end
          local titles = formatBlockTitles(sess.blocks)
          if titles and titles ~= label then
            table.insert(tipParts, titles)
          end
          if type(sess.attention_message) == "string" and sess.attention_message ~= "" then
            table.insert(tipParts, sess.attention_message)
          end
          local portsText = formatPorts(sess.ports)
          if portsText then
            table.insert(tipParts, portsText)
          end
          local hint = if port ~= nil
            then `(L: focus/open | R: preview :{port})`
            else `(L: focus/open | R: pour -> {desktopPourTarget})`
          table.insert(tipParts, hint)

          table.insert(allPills, {
            host = host.name,
            sessionId = sess.id,
            sessionLabel = label,
            text = pillText,
            tooltip = table.concat(tipParts, " · "),
            color = color,
            rank = rank,
            previewPort = port,
          })
        end
      end
    end
  end

  table.sort(allPills, function(a: BarWindowPill, b: BarWindowPill): boolean
    if a.rank ~= b.rank then
      return a.rank < b.rank
    end
    if a.host ~= b.host then
      return a.host < b.host
    end
    return a.sessionLabel < b.sessionLabel
  end)

  local shown: { BarWindowPill } = {}
  local limit = math.min(#allPills, maxBarPills)
  for i = 1, limit do
    table.insert(shown, allPills[i])
  end
  local hiddenCount = math.max(0, #allPills - limit)
  return shown, hiddenCount
end

local function nonEmptyString(v: string?): string?
  if type(v) == "string" then
    local trimmed = noctalia.string.trim(v)
    if trimmed ~= "" then
      return trimmed
    end
  end
  return nil
end

local function continuityStateUrl(baseUrl: string): string
  local trimmed = string.gsub(baseUrl, "/+$", "")
  return `{trimmed}/api/continuity/state`
end

local function parsePortNumber(v: unknown): number?
  local n: number? = nil
  if type(v) == "number" then
    n = v
  elseif type(v) == "string" then
    local trimmed = noctalia.string.trim(v)
    if string.match(trimmed, "^%d+$") ~= nil then
      n = tonumber(trimmed)
    end
  end
  if n ~= nil and n >= 1 and n <= 65535 and math.floor(n) == n then
    return n
  end
  return nil
end

local function readDaemonMeshPort(): number?
  local runtimeDir = noctalia.getenv("XDG_RUNTIME_DIR")
  if type(runtimeDir) ~= "string" or runtimeDir == "" then
    return nil
  end
  local cachePath = `{runtimeDir}/rex-fleet/daemon-status.json`
  if not noctalia.fileExists(cachePath) then
    return nil
  end
  local raw = noctalia.readFile(cachePath)
  if type(raw) ~= "string" or raw == "" then
    return nil
  end
  local decoded, _ = noctalia.json.decode(raw)
  if type(decoded) ~= "table" then
    return nil
  end
  return parsePortNumber(decoded.mesh_port)
end

local function resolveContinuityUrls(): { string }
  local urls: { string } = {}
  local seen: { [string]: boolean } = {}
  local function addUrl(url: string)
    if not seen[url] then
      seen[url] = true
      table.insert(urls, url)
    end
  end

  local envPort = parsePortNumber(noctalia.getenv("REX_NIRI_PORT_MESH_PORT"))
  if envPort ~= nil then
    addUrl(`http://127.0.0.1:{envPort}/api/continuity/state`)
  end

  local daemonPort = readDaemonMeshPort()
  if daemonPort ~= nil then
    addUrl(`http://127.0.0.1:{daemonPort}/api/continuity/state`)
  end

  addUrl("http://127.0.0.1:18080/api/continuity/state")

  local envBase = nonEmptyString(noctalia.getenv("REX_NIRI_PORT_MESH_BASE_URL"))
  if envBase ~= nil and isSafeHttpUrl(envBase) then
    addUrl(continuityStateUrl(envBase))
  end

  addUrl(continuityStateUrl(tailnetPortMeshUrl))
  return urls
end

local function isCometDevice(dev: ContinuityDevice): boolean
  local id = nonEmptyString(dev.device_id)
  if id == "comet" or id == "pixel" then
    return true
  end
  local platform = nonEmptyString(dev.platform)
  return platform == "android"
end

local function hasHandoffPayload(dev: ContinuityDevice): boolean
  return nonEmptyString(dev.title) ~= nil
    or nonEmptyString(dev.url) ~= nil
    or nonEmptyString(dev.session_id) ~= nil
    or nonEmptyString(dev.package_name) ~= nil
end

local function findCometHandoff(c: ContinuityState?): ContinuityDevice?
  if c == nil or type(c.devices) ~= "table" then
    return nil
  end
  local best: ContinuityDevice? = nil
  local bestTs = -1
  for _, dev in c.devices do
    if type(dev) == "table" and dev.active ~= false and isCometDevice(dev) and hasHandoffPayload(dev) then
      local ts = if type(dev.updated_ms) == "number" then dev.updated_ms else 0
      if best == nil or ts >= bestTs then
        best = dev
        bestTs = ts
      end
    end
  end
  return best
end

local function findAnyRemoteHandoff(c: ContinuityState?): ContinuityDevice?
  local comet = findCometHandoff(c)
  if comet ~= nil then
    return comet
  end
  if c == nil or type(c.devices) ~= "table" then
    return nil
  end
  local best: ContinuityDevice? = nil
  local bestTs = -1
  for _, dev in c.devices do
    if type(dev) == "table" and dev.active ~= false and hasHandoffPayload(dev) then
      local ts = if type(dev.updated_ms) == "number" then dev.updated_ms else 0
      if best == nil or ts >= bestTs then
        best = dev
        bestTs = ts
      end
    end
  end
  return best
end

local function handoffSummary(dev: ContinuityDevice): string
  local title = nonEmptyString(dev.title)
    or nonEmptyString(dev.package_name)
    or nonEmptyString(dev.url)
    or nonEmptyString(dev.session_id)
    or "Active item"
  local kind = nonEmptyString(dev.kind)
  local devName = nonEmptyString(dev.device_name) or nonEmptyString(dev.device_id)
  local label = truncateText(title, 34)
  if kind ~= nil and devName ~= nil then
    return `{label} [{kind} · {devName}]`
  elseif kind ~= nil then
    return `{label} [{kind}]`
  elseif devName ~= nil then
    return `{label} ({devName})`
  end
  return label
end

local function collectCometNotifications(c: ContinuityState?): ({ ContinuityNotification }, number, string?)
  local notifs: { ContinuityNotification } = {}
  local replyable = 0
  local latestOtp: string? = nil
  if c == nil or type(c.notifications) ~= "table" then
    return notifs, replyable, latestOtp
  end
  for _, n in c.notifications do
    if type(n) == "table" then
      local devId = nonEmptyString(n.device_id)
      if devId == nil or devId == "comet" or devId == "pixel" then
        table.insert(notifs, n)
        if n.can_reply == true then
          replyable += 1
        end
        local otp = nonEmptyString(n.otp_code)
        if otp ~= nil and latestOtp == nil then
          latestOtp = otp
        end
      end
    end
  end
  return notifs, replyable, latestOtp
end

local function appendContinuityTooltipRows(rows: { TooltipRow }, c: ContinuityState?)
  if c == nil then
    return
  end
  local cometHandoff = findCometHandoff(c)
  if cometHandoff ~= nil then
    table.insert(rows, {
      key = "📱 Pixel Handoff",
      value = handoffSummary(cometHandoff),
    })
  else
    local remoteHandoff = findAnyRemoteHandoff(c)
    if remoteHandoff ~= nil then
      table.insert(rows, {
        key = "📱 Handoff",
        value = handoffSummary(remoteHandoff),
      })
    end
  end

  local cometNotifs, replyableCount, latestOtp = collectCometNotifications(c)
  if #cometNotifs > 0 then
    local first = cometNotifs[1]
    local appLabel = nonEmptyString(first.app_label) or nonEmptyString(first.package_name) or "Pixel"
    local title = nonEmptyString(first.title) or nonEmptyString(first.text) or "notification"
    local otpTag = if latestOtp ~= nil then " · 🔑 OTP ready" else ""
    table.insert(rows, {
      key = "📱 Pixel Notifs",
      value = `{#cometNotifs} unread ({replyableCount} replyable) — {appLabel}: {truncateText(title, 28)}{otpTag}`,
    })
  end

  if type(c.clipboard_history) == "table" and #c.clipboard_history > 0 then
    local latest = c.clipboard_history[1]
    local src = if type(latest) == "table" then (nonEmptyString(latest.source) or "device") else "device"
    local otpSuffix = if type(latest) == "table" and latest.is_otp == true then " · 2FA" else ""
    table.insert(rows, {
      key = "📋 Clip Ring",
      value = `{#c.clipboard_history} item(s) · latest from {src}{otpSuffix}`,
    })
  end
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
  local workingCount = 0
  for _, host in r.hosts do
    if host.reachable and host.sessions then
      for _, sess in host.sessions do
        if sess.status == "working" then
          workingCount += 1
        end
      end
    end
  end
  local workingSuffix = if workingCount > 0 then `, {workingCount} working` else ""
  table.insert(rows, {
    key = "Fleet",
    value = `{reachableHosts}/{totalHosts} hosts · {openWindows}/{totalSessions} Niri win{workingSuffix}`,
  })

  local meshSummary = portMeshSummary(r)
  if meshSummary then
    table.insert(rows, {
      key = "Port Mesh",
      value = meshSummary,
    })
  end

  appendContinuityTooltipRows(rows, continuityState)

  local shownSessions = 0
  local omittedSessions = 0
  for _, host in r.hosts do
    local hostKey = if host["local"] then `{host.name} (local)` else host.name
    if not host.reachable then
      table.insert(rows, { key = hostKey, value = "offline" })
    else
      local sessions = host.sessions or {}
      if #sessions == 0 then
        table.insert(rows, { key = hostKey, value = "reachable (0 sessions)" })
      else
        for _, sess in sessions do
          if shownSessions < maxTooltipSessions then
            shownSessions += 1
            local name = sessionDisplayName(sess)
            local rowKey = `{host.name}/{name}`
            table.insert(rows, { key = rowKey, value = formatSession(sess) })
          else
            omittedSessions += 1
          end
        end
      end
    end
  end

  if omittedSessions > 0 then
    table.insert(rows, {
      key = "More",
      value = `+{omittedSessions} additional session(s) (click bar for picker)`,
    })
  end

  table.insert(rows, {
    key = "Actions",
    value = "L: picker | M: next-attention | R: refresh | Pill: focus window",
  })

  return rows
end

local function runRexAction(label: string, argv: { string }, refreshAfter: boolean)
  if actionRunning then
    noctalia.notify("Rex fleet", `{label}: another action is already running`)
    return
  end
  actionRunning = true
  local accepted = noctalia.runAsync(argv, function(res: CommandResult)
    actionRunning = false
    if res.timedOut then
      noctalia.notifyError(`Rex {label}`, "Command timed out")
    elseif res.exitCode ~= 0 then
      local msg = noctalia.string.trim(res.stderr)
      if msg == "" then
        msg = noctalia.string.trim(res.stdout)
      end
      if msg == "" then
        msg = `Exited with code {res.exitCode}`
      end
      noctalia.notifyError(`Rex {label} failed`, msg)
    else
      local out = noctalia.string.trim(res.stdout)
      noctalia.notify(`Rex {label}`, if out ~= "" then out else "Done")
      if refreshAfter then
        nextPoll = 0
      end
    end
  end, actionTimeoutMs)
  if not accepted then
    actionRunning = false
    noctalia.notifyError(`Rex {label}`, "Failed to launch command")
  end
end

local function onDeskSave()
  local command = rexNiriCommand()
  if command == "" then
    return
  end
  runRexAction("Desk Save", { command, "desk", "save" }, false)
end

local function onDeskRestore()
  local command = rexNiriCommand()
  if command == "" then
    return
  end
  runRexAction("Desk Restore", { command, "desk", "restore" }, true)
end

local function openUrl(url: string)
  if not isSafeHttpUrl(url) then
    noctalia.notifyError("Port Mesh", "Invalid Port Mesh URL")
    return
  end
  if not noctalia.commandExists("xdg-open") then
    noctalia.notifyError("Port Mesh", "xdg-open is not available on PATH")
    return
  end
  noctalia.runAsync({ "xdg-open", url })
end

local function onOpenPortMeshPrimary()
  local primary, _ = resolvePortMeshUrls(report)
  openUrl(primary)
end

local function onOpenPortMeshSecondary()
  local _, secondary = resolvePortMeshUrls(report)
  openUrl(secondary)
end

local function onOpenCockpit()
  openUrl(tailnetPortMeshUrl)
end

local function onQuickPourOrOpen()
  local command = rexNiriCommand()
  if command == "" then
    return
  end
  local target = findQuickTarget(report)
  if target == nil then
    runRexAction(`Pour -> {desktopPourTarget}`, { command, "pour", desktopPourTarget }, true)
    return
  end
  if target.kind == "pour" then
    runRexAction(
      `Pour {target.host}/{target.sessionLabel} -> {desktopPourTarget}`,
      { command, "pour", "--source-host", target.host, "--session", target.sessionId, desktopPourTarget },
      true
    )
  else
    noctalia.runAsync({ command, "open", target.host, target.sessionId })
  end
end

local function onQuickPourPickerOrPreview()
  local command = rexNiriCommand()
  if command == "" then
    return
  end
  local target = findQuickTarget(report)
  if target ~= nil and target.kind == "open" and target.previewPort ~= nil then
    noctalia.runAsync({ command, "preview", target.host, tostring(target.previewPort) })
    return
  end
  noctalia.runAsync({ command, "pour", "--picker" })
end

local function onHandoff()
  local command = rexNiriCommand()
  if command == "" then
    return
  end
  noctalia.runAsync({ command, "handoff" })
end

local function onMirrorPixelApp()
  if not noctalia.commandExists("rex-pixel-app") then
    noctalia.notifyError("Pixel Mirror", "rex-pixel-app is not available on PATH")
    return
  end
  noctalia.runAsync({ "rex-pixel-app", "--pick" })
end

local function onMirrorPixelScreen()
  if not noctalia.commandExists("rex-pixel-app") then
    noctalia.notifyError("Pixel Mirror", "rex-pixel-app is not available on PATH")
    return
  end
  noctalia.runAsync({ "rex-pixel-app" })
end

local function onPixelCamera()
  if not noctalia.commandExists("rex-pixel-camera") then
    noctalia.notifyError("Pixel Camera", "rex-pixel-camera is not available on PATH")
    return
  end
  noctalia.runAsync({ "rex-pixel-camera" })
end

local function onReplyNotif()
  local command = rexNiriCommand()
  if command == "" then
    return
  end
  noctalia.runAsync({ command, "reply-notif" })
end

local function onClipHistory()
  local command = rexNiriCommand()
  if command == "" then
    return
  end
  noctalia.runAsync({ command, "clip-history" })
end

local function render()
  local r = report
  local c = continuityState
  local hasCommand = rexNiriCommand() ~= ""
  local glyphName = "terminal"
  local statusColor: string? = nil
  local countText = ""

  if r == nil then
    if errorText ~= "" then
      glyphName = "alert-octagon"
      statusColor = "error"
      if c ~= nil then
        local fallbackRows: { TooltipRow } = {
          { key = "Status", value = errorText },
        }
        appendContinuityTooltipRows(fallbackRows, c)
        barWidget.setTooltip(fallbackRows)
      else
        barWidget.setTooltip(errorText)
      end
    elseif c ~= nil then
      local fallbackRows: { TooltipRow } = {
        { key = "Fleet", value = "waiting for status" },
      }
      appendContinuityTooltipRows(fallbackRows, c)
      barWidget.setTooltip(fallbackRows)
    else
      barWidget.setTooltip("Rex fleet: waiting for status")
    end
  else
    local attention = r.attention_count or 0
    local totalSessions = r.total_sessions or 0
    local openWindows = r.open_windows or 0

    if attention > 0 then
      glyphName = "alert-triangle"
      statusColor = "error"
      countText = tostring(attention)
    elseif totalSessions > 0 then
      countText = if openWindows > 0 then `{openWindows}/{totalSessions}` else tostring(totalSessions)
    end
    barWidget.setTooltip(tooltipRows(r))
  end

  local statusChildren: { UiNode } = {
    ui.glyph({
      key = "status-glyph",
      name = glyphName,
      size = 14,
      color = statusColor,
    }),
  }
  if countText ~= "" then
    table.insert(statusChildren, ui.label({
      key = "status-text",
      text = countText,
      color = statusColor,
    }))
  end

  local primaryMeshUrl, secondaryMeshUrl = resolvePortMeshUrls(r)
  local quickTarget = findQuickTarget(r)
  local pourTooltip = `Pour focused session -> {desktopPourTarget} (right-click: picker)`
  if quickTarget ~= nil then
    if quickTarget.kind == "pour" then
      pourTooltip = `Pour {quickTarget.host}/{quickTarget.sessionLabel} -> {desktopPourTarget} (right-click: picker)`
    elseif quickTarget.previewPort ~= nil then
      pourTooltip = `Open {quickTarget.host}/{quickTarget.sessionLabel} (right-click: preview :{quickTarget.previewPort})`
    else
      pourTooltip = `Open {quickTarget.host}/{quickTarget.sessionLabel} (right-click: pour picker)`
    end
  end

  local cometHandoff = findCometHandoff(c)
  local anyHandoff = findAnyRemoteHandoff(c)
  local cometNotifs, replyableCount, latestOtp = collectCometNotifications(c)
  local clipCount = if c ~= nil and type(c.clipboard_history) == "table" then #c.clipboard_history else 0

  local isVertical = barWidget.isVertical()
  local container = if isVertical then ui.column else ui.row
  local rootChildren: { UiNode } = {
    ui.row({ key = "status-chip", gap = 4, align = "center" }, statusChildren),
  }

  if cometHandoff ~= nil or #cometNotifs > 0 then
    local badgeLabel = "📱"
    local badgeColor: string? = "primary"
    local badgeTipParts: { string } = {}
    if latestOtp ~= nil then
      badgeLabel = if #cometNotifs > 0 then `📱 {#cometNotifs} 🔑` else "📱 🔑"
      badgeColor = "tertiary"
      table.insert(badgeTipParts, "2FA OTP ready")
    elseif #cometNotifs > 0 and cometHandoff ~= nil then
      local shortTitle = truncateText(nonEmptyString(cometHandoff.title) or nonEmptyString(cometHandoff.package_name) or "Pixel", 12)
      badgeLabel = `📱 {#cometNotifs} · {shortTitle}`
      if replyableCount > 0 then
        badgeColor = "tertiary"
      end
    elseif #cometNotifs > 0 then
      badgeLabel = `📱 {#cometNotifs}`
      if replyableCount > 0 then
        badgeColor = "tertiary"
      end
    elseif cometHandoff ~= nil then
      local shortTitle = truncateText(nonEmptyString(cometHandoff.title) or nonEmptyString(cometHandoff.package_name) or "Handoff", 14)
      badgeLabel = `📱 {shortTitle}`
    end
    if cometHandoff ~= nil then
      table.insert(badgeTipParts, `Handoff: {handoffSummary(cometHandoff)}`)
    end
    if #cometNotifs > 0 then
      table.insert(badgeTipParts, `{#cometNotifs} Pixel notif(s) ({replyableCount} replyable)`)
    end
    local preferReply = cometHandoff == nil and replyableCount > 0
    table.insert(badgeTipParts, if preferReply then "(L: reply | R: mirror app)" else "(L: pull handoff | R: mirror app)")
    table.insert(
      rootChildren,
      ui.button({
        key = "continuity-pixel-badge",
        label = badgeLabel,
        color = badgeColor,
        variant = "ghost",
        tooltip = table.concat(badgeTipParts, " · "),
        onClick = if preferReply then onReplyNotif else onHandoff,
        onRightClick = onMirrorPixelApp,
      })
    )
  end

  if not isVertical and hasCommand then
    local command = rexNiriCommand()
    local pills, hiddenCount = collectBarWindowPills(r)
    for idx, pill in pills do
      local targetHost = pill.host
      local targetSessionId = pill.sessionId
      local targetLabel = pill.sessionLabel
      local targetPort = pill.previewPort
      table.insert(
        rootChildren,
        ui.button({
          key = `win-pill-{idx}-{targetHost}-{targetSessionId}`,
          label = pill.text,
          color = pill.color,
          variant = "ghost",
          tooltip = pill.tooltip,
          onClick = function()
            noctalia.runAsync({ command, "open", targetHost, targetSessionId })
          end,
          onRightClick = function()
            if targetPort ~= nil then
              noctalia.runAsync({ command, "preview", targetHost, tostring(targetPort) })
            elseif targetHost ~= desktopPourTarget then
              runRexAction(
                `Pour {targetHost}/{targetLabel} -> {desktopPourTarget}`,
                { command, "pour", "--source-host", targetHost, "--session", targetSessionId, desktopPourTarget },
                true
              )
            else
              noctalia.runAsync({ command, "picker" })
            end
          end,
        })
      )
    end
    if hiddenCount > 0 then
      table.insert(
        rootChildren,
        ui.button({
          key = "win-pill-more",
          label = `+{hiddenCount}`,
          variant = "ghost",
          tooltip = `{hiddenCount} more Rex session(s) — click to open picker`,
          onClick = onClick,
        })
      )
    end
  end

  table.insert(
    rootChildren,
    ui.button({
      key = "act-desk-save",
      glyph = "device-floppy",
      glyphSize = 13,
      variant = "ghost",
      enabled = hasCommand,
      tooltip = "Desk Save (rex-niri desk save)",
      onClick = onDeskSave,
    })
  )
  table.insert(
    rootChildren,
    ui.button({
      key = "act-desk-restore",
      glyph = "download",
      glyphSize = 13,
      variant = "ghost",
      enabled = hasCommand,
      tooltip = "Desk Restore (rex-niri desk restore)",
      onClick = onDeskRestore,
    })
  )
  table.insert(
    rootChildren,
    ui.button({
      key = "act-port-mesh",
      glyph = "world",
      glyphSize = 13,
      variant = "ghost",
      tooltip = `Rex Cockpit PWA (left: {primaryMeshUrl} / right: {secondaryMeshUrl})`,
      onClick = onOpenPortMeshPrimary,
      onRightClick = onOpenPortMeshSecondary,
    })
  )
  table.insert(
    rootChildren,
    ui.button({
      key = "act-pour-desktop",
      glyph = "device-desktop",
      glyphSize = 13,
      variant = "ghost",
      enabled = hasCommand,
      tooltip = pourTooltip,
      onClick = onQuickPourOrOpen,
      onRightClick = onQuickPourPickerOrPreview,
    })
  )
  table.insert(
    rootChildren,
    ui.button({
      key = "act-continuity-handoff",
      glyph = "arrows-exchange",
      glyphSize = 13,
      color = if anyHandoff ~= nil then "primary" else nil,
      variant = "ghost",
      enabled = hasCommand,
      tooltip = if anyHandoff ~= nil
        then `Pull Handoff: {handoffSummary(anyHandoff)} (rex-niri handoff)`
        else "Pull Handoff (rex-niri handoff)",
      onClick = onHandoff,
    })
  )
  table.insert(
    rootChildren,
    ui.button({
      key = "act-pixel-app",
      glyph = "device-mobile",
      glyphSize = 13,
      variant = "ghost",
      tooltip = "Mirror Pixel App (left: rex-pixel-app --pick | right: full screen)",
      onClick = onMirrorPixelApp,
      onRightClick = onMirrorPixelScreen,
    })
  )
  table.insert(
    rootChildren,
    ui.button({
      key = "act-pixel-camera",
      glyph = "camera",
      glyphSize = 13,
      variant = "ghost",
      tooltip = "Pixel Camera (rex-pixel-camera)",
      onClick = onPixelCamera,
    })
  )
  table.insert(
    rootChildren,
    ui.button({
      key = "act-pixel-reply",
      glyph = "bell",
      glyphSize = 13,
      color = if replyableCount > 0 then "primary" else nil,
      variant = "ghost",
      enabled = hasCommand,
      tooltip = if replyableCount > 0
        then `Reply to Pixel Notification ({replyableCount} replyable · rex-niri reply-notif)`
        else "Reply to Pixel Notification (rex-niri reply-notif)",
      onClick = onReplyNotif,
    })
  )
  table.insert(
    rootChildren,
    ui.button({
      key = "act-clip-ring",
      glyph = "clipboard",
      glyphSize = 13,
      variant = "ghost",
      enabled = hasCommand,
      tooltip = if clipCount > 0
        then `Clipboard Ring ({clipCount} item(s) · rex-niri clip-history)`
        else "Clipboard Ring (rex-niri clip-history)",
      onClick = onClipHistory,
    })
  )

  barWidget.render(container({ key = "rex-fleet-root", gap = 4, align = "center" }, rootChildren))
end

local function isValidContinuityPayload(decoded: unknown): boolean
  if type(decoded) ~= "table" then
    return false
  end
  local tbl = decoded :: { [string]: unknown }
  return type(tbl.devices) == "table"
    or type(tbl.notifications) == "table"
    or type(tbl.clipboard_history) == "table"
    or type(tbl.updated_ms) == "number"
end

local function fetchContinuityFromUrls(urls: { string }, idx: number)
  if idx > #urls then
    continuityRunning = false
    continuityConsecutiveErrors += 1
    if continuityConsecutiveErrors >= maxTransientFailures then
      if continuityState ~= nil then
        continuityState = nil
        render()
      end
    end
    return
  end

  local url = urls[idx]
  local accepted = noctalia.runAsync({ "curl", "-sf", "--max-time", "1", url }, function(res: CommandResult)
    if not res.timedOut and res.exitCode == 0 and res.stdout ~= "" then
      local decoded, _ = noctalia.json.decode(res.stdout)
      if isValidContinuityPayload(decoded) then
        continuityRunning = false
        continuityConsecutiveErrors = 0
        continuityState = decoded :: ContinuityState
        render()
        return
      end
    end

    fetchContinuityFromUrls(urls, idx + 1)
  end, continuityTimeoutMs)

  if not accepted then
    fetchContinuityFromUrls(urls, idx + 1)
  end
end

local function refreshContinuity()
  if continuityRunning then
    return
  end
  if not noctalia.commandExists("curl") then
    return
  end
  local urls = resolveContinuityUrls()
  if #urls == 0 then
    return
  end
  continuityRunning = true
  fetchContinuityFromUrls(urls, 1)
end

local function refresh()
  refreshContinuity()
  if running then
    return
  end
  local command = rexNiriCommand()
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
  local command = rexNiriCommand()
  if command ~= "" then
    noctalia.runAsync({ command, "picker" })
  end
end

function onMiddleClick()
  local command = rexNiriCommand()
  if command ~= "" then
    noctalia.runAsync({ command, "next-attention" })
  end
end

function onRightClick()
  refresh()
end

function onIpc(event: string, _payload: string?)
  if event == "refresh" then
    refresh()
  elseif event == "desk-save" then
    onDeskSave()
  elseif event == "desk-restore" then
    onDeskRestore()
  elseif event == "port-mesh" then
    onOpenPortMeshPrimary()
  elseif event == "cockpit" then
    onOpenCockpit()
  elseif event == "pour-desktop" then
    onQuickPourOrOpen()
  elseif event == "handoff" then
    onHandoff()
  elseif event == "pixel-app" then
    onMirrorPixelApp()
  elseif event == "pixel-camera" then
    onPixelCamera()
  elseif event == "reply-notif" then
    onReplyNotif()
  elseif event == "clip-history" then
    onClipHistory()
  end
end

report = readSeedReportFromDaemonCache()
noctalia.setUpdateInterval(1000)
render()
refresh()
