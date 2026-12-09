--!strict
-- Rex fleet bar pill: polls `rex-niri status --json` (resilient to missing or
-- stale `daemon-status.json`), tints host Space pills/badges with the shared
-- per-host accent palette, fetches throttled non-blocking live pane previews
-- on hover via `rex-fleet-preview`, surfaces blocked/error agents as an
-- attention badge, keeps left-click picker / middle-click next-attention /
-- right-click refresh, and exposes one-click Liquid Compute quick actions.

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

local commandTimeoutMs = 4000
local actionTimeoutMs = 8000
local previewTimeoutMs = 1500
local previewHoverTtlMs = 2500
local previewBackgroundTtlMs = 12000
local maxConcurrentPreviews = 1
local maxTransientFailures = 3
local maxPortsPerSession = 3
local maxMeshPorts = 6
local maxBarPills = 4
local maxTooltipSessions = 14
local daemonCacheMaxAgeMs = 15000
local defaultPortMeshUrl = "http://127.0.0.1:18080/"
local tailnetPortMeshUrl = "https://aspen3-1.bison-tailor.ts.net:7444/"
local desktopPourTarget = "britton-desktop"

-- Deterministic OP-XY Canario Spaces per-host accent palette (matches niri.nix & Pixel rex-android).
local hostAccentPalette: { [string]: string } = {
  ["britton-desktop"] = "#FF4500", -- TE Vermilion Orange
  ["aspen3"] = "#7890A8", -- OP-1 Muted Steel Blue
  ["aspen1"] = "#2EBD6E", -- Muted Hardware Mint
  ["aspen2"] = "#E5A93C", -- OP-1 Warm Ochre
  ["britton-air"] = "#A8A8A4", -- Anodized Warm Silver
  ["instantfill-vm"] = "#8E8E93", -- Matte Neutral Slate
  ["instantfill"] = "#8E8E93", -- Matte Neutral Slate
  ["cproof-brittonr"] = "#8E8E93", -- Matte Neutral Slate
}
local defaultHostAccent = "#8E8E93"

type PreviewEntry = {
  text: string,
  fetchedAtMs: number,
  failed: boolean,
}

type HoveredPreviewTarget = {
  key: string,
  host: string,
  sessionId: string,
  blockId: string?,
}

local report: StatusReport? = nil
local errorText = ""
local consecutiveErrors = 0
local running = false
local actionRunning = false
local nextPoll = 0

local previewCache: { [string]: PreviewEntry } = {}
local previewInFlight: { [string]: boolean } = {}
local previewInFlightCount = 0
local hoveredTarget: HoveredPreviewTarget? = nil

local render: () -> ()

local function detectLocalHostname(): string
  local raw = noctalia.readFile("/etc/hostname")
  if type(raw) ~= "string" or raw == "" then
    raw = noctalia.readFile("/proc/sys/kernel/hostname")
  end
  if type(raw) ~= "string" or raw == "" then
    raw = noctalia.getenv("HOSTNAME")
  end
  if type(raw) == "string" and raw ~= "" then
    local trimmed = noctalia.string.trim(raw)
    local shortName = string.match(trimmed, "^([^%.]+)")
    if shortName and shortName ~= "" then
      return shortName
    end
  end
  return ""
end

local localHostname = detectLocalHostname()

local function rexNiriCommand(): string
  local v = noctalia.getConfig("rexNiriCommand")
  return if type(v) == "string" then v else ""
end

local function previewCommand(): string
  local v = noctalia.getConfig("previewCommand")
  if type(v) == "string" then
    local trimmed = noctalia.string.trim(v)
    if trimmed ~= "" then
      return trimmed
    end
  end
  return "rex-fleet-preview"
end

local function previewLines(): number
  local v = noctalia.getConfig("previewLines")
  if type(v) == "number" then
    return math.clamp(math.floor(v), 3, 12)
  end
  return 7
end

local function pollSeconds(): number
  local v = noctalia.getConfig("pollInterval")
  if type(v) == "number" and v >= 2 then
    return v
  end
  return 10
end

local function resolveHostSpaceName(hostName: string, isLocal: boolean?): string
  if (isLocal == true or hostName == "local") and localHostname ~= "" then
    return localHostname
  end
  return hostName
end

local function hostAccentColor(hostName: string, isLocal: boolean?): string
  local canonical = resolveHostSpaceName(hostName, isLocal)
  return hostAccentPalette[canonical] or defaultHostAccent
end

local function hostSpaceBadge(hostName: string, isLocal: boolean?): string
  local canonical = resolveHostSpaceName(hostName, isLocal)
  if canonical == "britton-desktop" then
    return "desk"
  end
  if canonical == "aspen3" then
    return "a3"
  end
  if canonical == "aspen1" then
    return "a1"
  end
  if canonical == "aspen2" then
    return "a2"
  end
  if canonical == "britton-air" then
    return "air"
  end
  if canonical == "instantfill-vm" then
    return "vm"
  end
  if canonical == "instantfill" then
    return "if"
  end
  if canonical == "cproof-brittonr" then
    return "cp"
  end
  return canonical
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
  hostDisplayName: string,
  hostBadge: string,
  accentHex: string,
  sessionId: string,
  sessionLabel: string,
  activeBlockId: string?,
  previewKey: string,
  text: string,
  tooltip: string,
  isAttention: boolean,
  rank: number,
  previewPort: number?,
}

local function previewCacheKey(host: string, sessionId: string, blockId: string?): string
  return `{host}/{sessionId}/{blockId or "-"}`
end

local function pickActiveBlockId(s: SessionInfo): string?
  if not s.blocks or #s.blocks == 0 then
    return nil
  end
  for _, blk in s.blocks do
    if isSafeArg(blk.id) and isAttentionStatus(blk.status) then
      return blk.id
    end
  end
  for _, blk in s.blocks do
    if isSafeArg(blk.id) and blk.status == "working" then
      return blk.id
    end
  end
  for _, blk in s.blocks do
    if isSafeArg(blk.id) and blk.open_in_niri then
      return blk.id
    end
  end
  if isSafeArg(s.blocks[1].id) then
    return s.blocks[1].id
  end
  return nil
end

local function isCommandAvailable(cmd: string): boolean
  if cmd == "" then
    return false
  end
  if string.sub(cmd, 1, 1) == "/" then
    return noctalia.fileExists(cmd)
  end
  return noctalia.commandExists(cmd)
end

local function requestPreview(host: string, sessionId: string, blockId: string?, ttlMs: number)
  if not isSafeArg(host) or not isSafeArg(sessionId) then
    return
  end
  if blockId ~= nil and not isSafeArg(blockId) then
    return
  end
  local cmd = previewCommand()
  if not isCommandAvailable(cmd) then
    return
  end

  local key = previewCacheKey(host, sessionId, blockId)
  local now = noctalia.nowMs()
  local existing = previewCache[key]
  if existing ~= nil and (now - existing.fetchedAtMs) < ttlMs then
    return
  end
  if previewInFlight[key] or previewInFlightCount >= maxConcurrentPreviews then
    return
  end

  previewInFlight[key] = true
  previewInFlightCount += 1

  local accepted = noctalia.runAsync({
    cmd,
    host,
    sessionId,
    blockId or "-",
    tostring(previewLines()),
  }, function(res: CommandResult)
    previewInFlight[key] = nil
    previewInFlightCount = math.max(0, previewInFlightCount - 1)

    local fetchedAt = noctalia.nowMs()
    if not res.timedOut and res.exitCode == 0 then
      local trimmed = noctalia.string.trim(res.stdout)
      previewCache[key] = {
        text = trimmed,
        fetchedAtMs = fetchedAt,
        failed = false,
      }
    else
      local prev = previewCache[key]
      if prev ~= nil and prev.text ~= "" then
        previewCache[key] = {
          text = prev.text,
          fetchedAtMs = fetchedAt,
          failed = true,
        }
      else
        previewCache[key] = {
          text = "",
          fetchedAtMs = fetchedAt,
          failed = true,
        }
      end
    end
    render()
  end, previewTimeoutMs)

  if not accepted then
    previewInFlight[key] = nil
    previewInFlightCount = math.max(0, previewInFlightCount - 1)
  end
end

local function formatLivePreviewBlock(key: string): string?
  local entry = previewCache[key]
  if entry ~= nil and entry.text ~= "" then
    return entry.text
  end
  if previewInFlight[key] then
    return "(loading live preview…)"
  end
  if entry ~= nil and entry.failed then
    return "(live preview unavailable)"
  end
  return nil
end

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
      local canonicalHost = resolveHostSpaceName(host.name, host["local"])
      local accentHex = hostAccentColor(host.name, host["local"])
      local badge = hostSpaceBadge(host.name, host["local"])
      for _, sess in host.sessions do
        if isSafeArg(sess.id) then
          local label = sessionDisplayName(sess)
          local rank = sessionBarRank(sess)
          local port = firstPortNumber(sess)
          local blockId = pickActiveBlockId(sess)
          local key = previewCacheKey(host.name, sess.id, blockId)
          local paneSuffix = if sess.blocks and #sess.blocks > 1 then `·{#sess.blocks}` else ""
          local portSuffix = if port ~= nil then `:{port}` else ""
          local stateTag = ""
          local attention = isAttentionStatus(sess.status)
          if attention then
            stateTag = "! "
          elseif sess.status == "working" then
            stateTag = "~ "
          end

          local pillText = `{stateTag}{truncateText(label, 14)}{paneSuffix}{portSuffix}`
          local tipParts: { string } = { `{canonicalHost}/{label}` }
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
          local headerLine = table.concat(tipParts, " · ")
          local previewText = formatLivePreviewBlock(key)
          local fullTooltip = if previewText ~= nil
            then `{headerLine}\n────────────────────────\n{previewText}\n{hint}`
            else `{headerLine}\n{hint}`

          table.insert(allPills, {
            host = host.name,
            hostDisplayName = canonicalHost,
            hostBadge = badge,
            accentHex = accentHex,
            sessionId = sess.id,
            sessionLabel = label,
            activeBlockId = blockId,
            previewKey = key,
            text = pillText,
            tooltip = fullTooltip,
            isAttention = attention,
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

local function prewarmTopPreview(r: StatusReport?)
  local pills, _ = collectBarWindowPills(r)
  if #pills == 0 then
    return
  end
  local now = noctalia.nowMs()
  for _, pill in pills do
    local entry = previewCache[pill.previewKey]
    if entry == nil or (now - entry.fetchedAtMs) >= previewBackgroundTtlMs then
      requestPreview(pill.host, pill.sessionId, pill.activeBlockId, previewBackgroundTtlMs)
      return
    end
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

  local shownSessions = 0
  local omittedSessions = 0
  local topPreviewTitle: string? = nil
  local topPreviewText: string? = nil
  for _, host in r.hosts do
    local canonicalHost = resolveHostSpaceName(host.name, host["local"])
    local hostKey = if host["local"] then `{canonicalHost} (local)` else canonicalHost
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
            local rowKey = `{canonicalHost}/{name}`
            table.insert(rows, { key = rowKey, value = formatSession(sess) })
            local blockId = pickActiveBlockId(sess)
            local pKey = previewCacheKey(host.name, sess.id, blockId)
            local entry = previewCache[pKey]
            if entry ~= nil and entry.text ~= "" then
              local isHovered = hoveredTarget ~= nil and hoveredTarget.key == pKey
              if isHovered or topPreviewText == nil then
                topPreviewTitle = rowKey
                topPreviewText = entry.text
              end
            end
          else
            omittedSessions += 1
          end
        end
      end
    end
  end

  if topPreviewTitle ~= nil and topPreviewText ~= nil then
    table.insert(rows, {
      key = `Preview {topPreviewTitle}`,
      value = topPreviewText,
    })
  end

  if omittedSessions > 0 then
    table.insert(rows, {
      key = "More",
      value = `+{omittedSessions} additional session(s) (click bar for picker)`,
    })
  end

  table.insert(rows, {
    key = "Actions",
    value = "L: picker | M: next-attention | R: refresh | Hover pill: live pane tail",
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

render = function()
  local r = report
  local hasCommand = rexNiriCommand() ~= ""
  local glyphName = "terminal"
  local statusColor: string? = nil
  local countText = ""

  if r == nil then
    if errorText ~= "" then
      glyphName = "alert-octagon"
      statusColor = "error"
      barWidget.setTooltip(errorText)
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

  -- Compact per-host Space color dots on the status chip for active hosts.
  if r ~= nil and type(r.hosts) == "table" then
    for _, host in r.hosts do
      if host.reachable and host.sessions and #host.sessions > 0 then
        local canonical = resolveHostSpaceName(host.name, host["local"])
        local accentHex = hostAccentColor(host.name, host["local"])
        table.insert(
          statusChildren,
          ui.box({
            key = `space-dot-{host.name}`,
            width = 6,
            height = 6,
            radius = 3,
            fill = accentHex,
            tooltip = `{canonical}: {#host.sessions} session(s)`,
          })
        )
      end
    end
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

  local isVertical = barWidget.isVertical()
  local container = if isVertical then ui.column else ui.row
  local rootChildren: { UiNode } = {
    ui.row({ key = "status-chip", gap = 4, align = "center" }, statusChildren),
  }

  if not isVertical and hasCommand then
    local command = rexNiriCommand()
    local pills, hiddenCount = collectBarWindowPills(r)
    for idx, pill in pills do
      local targetHost = pill.host
      local targetSessionId = pill.sessionId
      local targetLabel = pill.sessionLabel
      local targetPort = pill.previewPort
      local targetBlockId = pill.activeBlockId
      local targetPreviewKey = pill.previewKey

      local function onPillHover(hovered: string)
        if hovered == "true" then
          hoveredTarget = {
            key = targetPreviewKey,
            host = targetHost,
            sessionId = targetSessionId,
            blockId = targetBlockId,
          }
          requestPreview(targetHost, targetSessionId, targetBlockId, previewHoverTtlMs)
        elseif hoveredTarget ~= nil and hoveredTarget.key == targetPreviewKey then
          hoveredTarget = nil
        end
      end

      local pillChildren: { UiNode } = {
        ui.box({
          key = `win-dot-{idx}-{targetHost}-{targetSessionId}`,
          width = 7,
          height = 7,
          radius = 4,
          fill = pill.accentHex,
        }),
      }
      if pill.hostBadge ~= "" then
        table.insert(
          pillChildren,
          ui.label({
            key = `win-host-{idx}-{targetHost}-{targetSessionId}`,
            text = pill.hostBadge,
            fontSize = 11,
            fontWeight = "bold",
            color = pill.accentHex,
          })
        )
      end
      table.insert(
        pillChildren,
        ui.button({
          key = `win-btn-{idx}-{targetHost}-{targetSessionId}`,
          text = pill.text,
          variant = "ghost",
          controlSize = "sm",
          tooltip = pill.tooltip,
          onHover = onPillHover,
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

      table.insert(
        rootChildren,
        ui.row({
          key = `win-pill-{idx}-{targetHost}-{targetSessionId}`,
          gap = 4,
          paddingH = 5,
          paddingV = 1,
          radius = 8,
          align = "center",
          fill = if pill.isAttention then "error/0.20" else (pill.accentHex .. "22"),
          border = if pill.isAttention then "error" else (pill.accentHex .. "aa"),
          borderWidth = 1,
          tooltip = pill.tooltip,
          onHover = onPillHover,
        }, pillChildren)
      )
    end
    if hiddenCount > 0 then
      table.insert(
        rootChildren,
        ui.button({
          key = "win-pill-more",
          text = `+{hiddenCount}`,
          variant = "ghost",
          controlSize = "sm",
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

  barWidget.render(container({ key = "rex-fleet-root", gap = 4, align = "center" }, rootChildren))
end

local function refresh()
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
      prewarmTopPreview(report)
    end
    render()
  end, commandTimeoutMs)
end

function update()
  if os.time() >= nextPoll then
    refresh()
  end
  if hoveredTarget ~= nil then
    requestPreview(hoveredTarget.host, hoveredTarget.sessionId, hoveredTarget.blockId, previewHoverTtlMs)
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
  end
end

report = readSeedReportFromDaemonCache()
noctalia.setUpdateInterval(1000)
render()
refresh()
