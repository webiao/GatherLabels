local _, ns = ...

-- WoW Forever only: the game can name the minimap dots at any point of the
-- minimap (Minimap:UpdateMouseoverAtPoint + C_TooltipInfo.GetMinimapMouseover),
-- so Gather Labels asks about points all over the minimap, a few frames at a
-- time, and puts an icon on every herb and ore dot it finds. No hovering,
-- no learning needed. Other game versions don't have this and use the saved
-- spots only (Core.lua).
--
-- Two ways of asking, picked with /glabels scanmode:
--   direct (default): ask the minimap where it is.
--   move: the game may only answer while the mouse is over the minimap. In
--         this mode the minimap is made invisible and slid under the mouse
--         for one frame per scan, then put back.

local STEPS = { 7, 5, 3 } -- pixels between asked points, by scan detail
local FRAME_BUDGET = 1    -- milliseconds of asking per frame (a sweep takes a few more frames, each one stays smooth)
local REST = 0.5          -- seconds between scans while you move
local REST_STILL = 2      -- seconds between scans while you stand still (nodes don't move)
local MAX_EMPTY_REST = 5  -- cap backoff when no dots are in range

local available = Minimap and Minimap.UpdateMouseoverAtPoint ~= nil
  and C_TooltipInfo ~= nil and C_TooltipInfo.GetMinimapMouseover ~= nil

local secretBlocked = false
local emptySweeps = 0
local sweep, rest = nil, 0

ns.liveDots = nil -- last scan's dots: { name, x, y, spot }, nil when not scanning

function ns.ScannerAvailable()
  return available
end

function ns.ScannerRunning()
  return available and not secretBlocked and ns.db and not ns.db.disableScan and ns.db.scan and ns.db.enabled
end

function ns.ScannerSweeping()
  return sweep ~= nil
end

function ns.HasLiveDots()
  return ns.liveDots ~= nil and #ns.liveDots > 0
end

function ns.ResetScanner()
  secretBlocked = false
  emptySweeps = 0
  rest = 0
  if ns.SyncScanner then ns.SyncScanner() end
end

---------------------------------------------------------------------------
-- Reading what the game names at a point
---------------------------------------------------------------------------

local IsSecret = ns.IsSecret

-- What a name in the minimap tooltip says besides the name (measured on
-- WoW Forever):
--   * a small arrow texture (Minimap-PositionArrows) before the name: the
--     node is above you (top half of the texture) or below you (bottom half);
--   * a grey name: the node is on the other side of indoors/outdoors from
--     you, so in a cave or building when you're outside.
local arrowFields = {}
local function ArrowLevel(part)
  local spec = part:match("|T([^|]*)|t")
  if not spec or not spec:find("PositionArrows", 1, true) then return end
  local nf = 0
  for field in (spec .. ":"):gmatch("([^:]*):") do
    nf = nf + 1
    arrowFields[nf] = field
  end
  if nf < 11 then return end
  local height, top, bottom = tonumber(arrowFields[7]), tonumber(arrowFields[10]), tonumber(arrowFields[11])
  if not height or height <= 0 or not top or not bottom then return end
  if bottom / height <= 0.55 then return "above" end
  if top / height >= 0.45 then return "below" end
end

local function IsGrey(hex)
  if not hex then return false end
  local r, g, b = tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16)
  return r == g and g == b and r < 0xe0
end

-- Adds every herb, ore, fishing pool or chest in the minimap's current
-- mouseover to `out`, as pooled { name, level, other } entries.
-- Returns (true, 0) if the client returned a secret value (blocked client).
local namesPool = {}
local function ReadNames(out)
  local ok, data = pcall(C_TooltipInfo.GetMinimapMouseover)
  if not ok then return false, 0 end
  if IsSecret(data) then
    secretBlocked = true
    return true, 0
  end
  if type(data) ~= "table" or type(data.lines) ~= "table" then return false, 0 end
  local count = 0
  local lines = data.lines
  for li = 1, #lines do
    local line = lines[li]
    -- 1.15.4: test for a secret value before anything else touches it
    -- (comparing a secret value is an error).
    local text = line.leftText
    if IsSecret(text) then
      secretBlocked = true
      return true, 0
    end
    if type(text) ~= "string" and type(line.args) == "table" then
      local args = line.args
      for ai = 1, #args do
        local arg = args[ai]
        local field = arg.field
        if IsSecret(field) or IsSecret(arg.stringVal) then
          secretBlocked = true
          return true, 0
        end
        if field == "leftText" then text = arg.stringVal end
      end
    end
    if type(text) == "string" then
      local carried -- a colour code runs on into the next part until its |r
      for part in (text .. "\n"):gmatch("(.-)\n") do
        local colour = part:match("^%s*|T[^|]*|t%s*|c%x%x(%x%x%x%x%x%x)")
          or part:match("^%s*|c%x%x(%x%x%x%x%x%x)") or carried
        if part:find("|", 1, true) then
          for kind, hex in part:gmatch("|([cr])(%x*)") do
            carried = kind == "c" and hex:sub(3, 8) or nil
          end
        end
        local name = ns.Canon(ns.Clean(part))
        if ns.Category(name) then
          count = count + 1
          local entry = namesPool[count]
          if not entry then entry = {}; namesPool[count] = entry end
          entry.name, entry.level, entry.other = name, ArrowLevel(part), IsGrey(colour)
          out[count] = entry
        end
      end
    end
  end
  return false, count
end

-- The minimap as it lies this frame: where it is on screen and how its
-- pixels map to the world.
-- (one table, filled again each frame while a sweep runs)
local ctx = {}
local function Context()
  local continent, px, py = ns.PlayerWorldPos()
  local facing = ns.MinimapFacing()
  local cx, cy = Minimap:GetCenter()
  if not continent or not facing or not cx then return end
  ctx.continent, ctx.px, ctx.py, ctx.cx, ctx.cy = continent, px, py, cx, cy
  ctx.scale = Minimap:GetEffectiveScale()
  ctx.yardsPerPixel = ns.MinimapRadius() / (Minimap:GetWidth() / 2)
  ctx.cos, ctx.sin = math.cos(facing), math.sin(facing)
  return ctx
end

local names = {} -- reused for every point, so asking makes no garbage
local hitListPool, hitPool, hitCount = {}, {}, 0
local function ResetHits(hits)
  for k, list in pairs(hits) do
    for i = 1, #list do list[i] = nil end
    hits[k] = nil
    hitListPool[#hitListPool + 1] = list
  end
  hitCount = 0
end

local function AskAt(ctx, ox, oy, hits)
  local blocked, nFound = false, 0
  if pcall(Minimap.UpdateMouseoverAtPoint, Minimap, (ctx.cx + ox) * ctx.scale, (ctx.cy + oy) * ctx.scale) then
    blocked, nFound = ReadNames(names)
    if blocked then return -1 end
  end
  if nFound == 0 then return 0 end
  local sx, sy = ox * ctx.yardsPerPixel, oy * ctx.yardsPerPixel
  local east, north = sx * ctx.cos - sy * ctx.sin, sx * ctx.sin + sy * ctx.cos
  local x, y = ctx.px + north, ctx.py - east
  for i = 1, nFound do
    local found = names[i]
    local name = found.name
    local list = hits[name]
    if not list then
      list = hitListPool[#hitListPool]
      if list then hitListPool[#hitListPool] = nil else list = {} end
      hits[name] = list
    end
    hitCount = hitCount + 1
    local pt = hitPool[hitCount]
    if not pt then pt = {}; hitPool[hitCount] = pt end
    pt.x, pt.y, pt.r, pt.level, pt.other = x, y, ctx.yardsPerPixel, found.level, found.other
    list[#list + 1] = pt
  end
  return nFound
end

-- Points to ask, as pixel offsets from the minimap's centre.
local gridCache = {}
local lastGridHalf, lastGridStep, lastGridSquare, lastGridPoints
local function Grid(step)
  local half = math.floor(Minimap:GetWidth() / 2)
  local square = GetMinimapShape and GetMinimapShape() == "SQUARE"
  if half == lastGridHalf and step == lastGridStep and square == lastGridSquare and lastGridPoints then
    return lastGridPoints
  end
  local key = half .. ":" .. step .. ":" .. (square and "1" or "0")
  local points = gridCache[key]
  if not points then
    points = {}
    for ox = -half + step / 2, half, step do
      for oy = -half + step / 2, half, step do
        if square or ox * ox + oy * oy <= (half - 1) ^ 2 then
          points[#points + 1] = { ox, oy }
        end
      end
    end
    gridCache[key] = points
  end
  lastGridHalf, lastGridStep, lastGridSquare, lastGridPoints = half, step, square, points
  return points
end

-- Hits of one name next to each other are one dot; its place is their middle.
-- Double-buffered dot/spot/group pools prevent per-sweep table allocations.
local dotsBuf = { {}, {} }
local dotsPool = { {}, {} }
local dotsSlot = 1
local groupScratch, groupPool = {}, {}

local function Dots(hits, step, indoors)
  local slot = dotsSlot
  dotsSlot = (slot == 1) and 2 or 1
  local dots = dotsBuf[slot]
  local dpool = dotsPool[slot]
  local nd = 0
  local reachBase = step * 2.5
  for name, list in pairs(hits) do
    local ng = 0
    for hi = 1, #list do
      local hit = list[hi]
      local reach = hit.r * reachBase
      local reachSq = reach * reach
      local found
      for gi = 1, ng do
        local g = groupScratch[gi]
        local dx, dy = g.x - hit.x, g.y - hit.y
        if dx * dx + dy * dy <= reachSq then found = g break end
      end
      if not found then
        ng = ng + 1
        found = groupPool[ng]
        if not found then found = {}; groupPool[ng] = found end
        found.x, found.y, found.n, found.above, found.below, found.other = hit.x, hit.y, 0, 0, 0, 0
        groupScratch[ng] = found
      end
      found.n = found.n + 1
      found.x = found.x + (hit.x - found.x) / found.n
      found.y = found.y + (hit.y - found.y) / found.n
      if hit.level then found[hit.level] = found[hit.level] + 1 end
      if hit.other then found.other = found.other + 1 end
    end
    for gi = 1, ng do
      local g = groupScratch[gi]
      local level = (g.above * 2 > g.n and "above") or (g.below * 2 > g.n and "below") or nil
      -- Grey means the other side of indoors/outdoors from where you are.
      local cave = (g.other * 2 > g.n) ~= (indoors and true or false)
      nd = nd + 1
      local d = dpool[nd]
      if not d then
        d = { spot = { n = {} } }
        dpool[nd] = d
      end
      d.name, d.x, d.y, d.level, d.cave = name, g.x, g.y, level, cave
      local sp = d.spot
      wipe(sp.n)
      sp.n[name] = 1
      sp.last = name
      sp.cave = cave or nil
      dots[nd] = d
    end
  end
  for i = nd + 1, #dots do dots[i] = nil end
  return dots
end

---------------------------------------------------------------------------
-- Moving the minimap under the mouse (scan mode "move")
---------------------------------------------------------------------------

local saved

-- 1.15.4: the game's minimap is only ever moved out of combat, never while
-- Edit Mode is open, and every move is undone even if something fails.
local function CanMoveMinimap()
  if ns.HudMinimapMounted and ns.HudMinimapMounted() then return false end
  if InCombatLockdown and InCombatLockdown() then return false end
  if EditModeManagerFrame and EditModeManagerFrame.IsEditModeActive then
    local ok, active = pcall(EditModeManagerFrame.IsEditModeActive, EditModeManagerFrame)
    if not ok or active then return false end
  end
  if Minimap.IsProtected then
    local ok, protected = pcall(Minimap.IsProtected, Minimap)
    if not ok or protected then return false end
  end
  return true
end

local function PutBack()
  if not saved then return end
  local back = saved
  saved = nil
  pcall(function()
    Minimap:ClearAllPoints()
    for _, p in ipairs(back.points) do Minimap:SetPoint(unpack(p)) end
  end)
  pcall(Minimap.SetAlpha, Minimap, back.alpha or 1)
end

-- Returns true when the minimap was slid under the mouse.
local function SlideUnderMouse()
  if saved then PutBack() end
  if not CanMoveMinimap() then return false end
  local okRead, points, alpha = pcall(function()
    local list = {}
    for i = 1, Minimap:GetNumPoints() do list[i] = { Minimap:GetPoint(i) } end
    return list, Minimap:GetAlpha()
  end)
  if not okRead or #points == 0 then return false end
  saved = { alpha = alpha, points = points }
  local ok = pcall(function()
    local x, y = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    Minimap:SetAlpha(0)
    Minimap:ClearAllPoints()
    Minimap:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / scale, y / scale)
  end)
  if not ok then
    PutBack()
    return false
  end
  return true
end

---------------------------------------------------------------------------
-- The scan loop
---------------------------------------------------------------------------

local driver = CreateFrame("Frame")
local lastSpot -- where the last scan was made, to scan less often when nothing moved
local sweepState = { points = nil, index = 1, hits = {}, step = 2, move = false, needSlide = false }

-- No herb, ore, fish or treasure tracking on: no dots to read, so no scans.
local FIND_SPELLS = { [2383] = "herb", [2580] = "ore", [43308] = "fish", [2481] = "treasure" }
local findSpellNames
local tracking = true
-- 1.13.1: which kinds the game is tracking right now ({ ore = true, ... }),
-- nil when unknown. Only those kinds can be checked against the minimap.
local trackedKinds = nil
local kindsScratch = {}
local seenAny = false   -- the scanner has read at least one dot (it works here)
local lastSweepAt = nil -- GetTime() of the last finished sweep

-- 1.13.1: the kinds whose saved spots the minimap can vouch for right now:
-- the scanner runs, works (has read a dot this session), scanned here in
-- the last 15 seconds, and the game tracks that kind. nil = can't tell.
function ns.ScanTrust(continent)
  if not (seenAny and trackedKinds and tracking and lastSweepAt) then return nil end
  if ns.liveContinent ~= continent or not ns.ScannerRunning() then return nil end
  if GetTime() - lastSweepAt > 15 then return nil end
  return trackedKinds
end


local function CheckTrackingInner()
  local found, active = false, false
  wipe(kindsScratch)
  for i = 1, C_Minimap.GetNumTrackingTypes() do
    local info = C_Minimap.GetTrackingInfo(i)
    local kind = info and ((info.spellID and FIND_SPELLS[info.spellID]) or findSpellNames[info.name])
    if kind then
      found = true
      active = active or info.active
      if info.active then kindsScratch[kind] = true end
    end
  end
  return found, active
end

local function UpdateTracking()
  tracking = true
  trackedKinds = nil
  if not (C_Minimap and C_Minimap.GetNumTrackingTypes and C_Minimap.GetTrackingInfo) then return end
  if not findSpellNames then
    findSpellNames = {}
    for id, kind in pairs(FIND_SPELLS) do
      local name = ns.GetSpellName and ns.GetSpellName(id)
      if name then findSpellNames[name] = kind end
    end
  end
  local ok, found, active = pcall(CheckTrackingInner)
  -- Only stop when the game clearly says none of them is on.
  if ok and found and not active then tracking = false end
  if ok and found and active then
    trackedKinds = {}
    for k in pairs(kindsScratch) do trackedKinds[k] = true end
  end
  if ns.RefreshPins then ns.RefreshPins() end
end
local Abort
driver:RegisterEvent("MINIMAP_UPDATE_TRACKING")
driver:RegisterEvent("PLAYER_ENTERING_WORLD")
driver:RegisterEvent("PLAYER_LOGIN")
driver:RegisterEvent("PLAYER_REGEN_DISABLED")
driver:RegisterEvent("PLAYER_REGEN_ENABLED")
driver:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_REGEN_DISABLED" then
    if sweep then Abort() end
    driver:SetScript("OnUpdate", nil)
    return
  elseif event == "PLAYER_REGEN_ENABLED" then
    if ns.SyncScanner then ns.SyncScanner() end
    return
  end
  UpdateTracking()
  if ns.SyncScanner then ns.SyncScanner() end
end)

local sweep_x, sweep_y
local function Finish(continent)
  local prevCount = ns.liveDots and #ns.liveDots or 0
  local dots = Dots(sweep.hits, sweep.step, IsIndoors and IsIndoors())
  sweep = nil
  lastSweepAt = GetTime()
  local firstSeen = false
  if #dots > 0 and not seenAny then seenAny, firstSeen = true, true end
  ns.liveSweepCount = (ns.liveSweepCount or 0) + 1
  if #dots > 0 then
    ns.liveDots = dots
    ns.liveContinent = continent
    ns.liveScans = (ns.liveScans or 0) + 1
    emptySweeps = 0
    for _, dot in ipairs(dots) do
      ns.AddSighting(continent, dot.x, dot.y, dot.name, ns.Category(dot.name), false, dot.cave)
    end
  else
    ns.liveDots = nil
    ns.liveContinent = continent
    if prevCount > 0 then
      ns.liveScans = (ns.liveScans or 0) + 1
    end
    emptySweeps = emptySweeps + 1
  end
  local here = lastSpot
  local radius = ns.MinimapRadius()
  local facing = ns.MinimapFacing()
  local moved = not here or here.continent ~= continent or (here.x - sweep_x) ^ 2 + (here.y - sweep_y) ^ 2 > 4
    or here.radius ~= radius or here.facing ~= facing
  if not lastSpot then lastSpot = {} end
  lastSpot.continent, lastSpot.x, lastSpot.y, lastSpot.radius, lastSpot.facing = continent, sweep_x, sweep_y, radius, facing
  local baseRest = moved and REST or REST_STILL
  if #dots == 0 and not seenAny and emptySweeps >= 30 then
    -- 1.13.2: since game build 70862 the minimap only names the dot under
    -- the real mouse cursor, so sweeps read nothing. Never read a dot this
    -- session: try only once a minute, to stay light.
    rest = 60
  elseif #dots == 0 then
    rest = math.min(MAX_EMPTY_REST, baseRest * math.min(4, emptySweeps))
  else
    rest = baseRest
  end
  -- An empty sweep still redraws: saved spots with no dot now hide (1.13.1).
  if prevCount > 0 or #dots > 0 or emptySweeps <= 1 or firstSeen then
    if ns.RefreshPins then ns.RefreshPins() end
    if ns.RefreshHud then ns.RefreshHud() end
  end
end

Abort = function()
  PutBack()
  sweep = nil
  rest = REST
end

-- Asking the minimap about a point moves the game's idea of what the mouse
-- is over, and that closes whatever tooltip you're reading (bag items, loot
-- rolls...). So no asking while the mouse is on a window; scans carry on as
-- soon as it's back over the world or the minimap.
local function MouseOnWindow()
  local f
  if GetMouseFoci then
    local foci = GetMouseFoci()
    f = foci and foci[1]
  elseif GetMouseFocus then
    f = GetMouseFocus()
  end
  if f == nil or f == WorldFrame or IsSecret(f) then return false end
  local p = f
  for _ = 1, 6 do
    if p == Minimap then return false end
    -- Enemy name plates are locked away from addons: asking them anything is
    -- an error. The mouse is over the world then, not over a window.
    if type(p) ~= "table" or (p.IsForbidden and p:IsForbidden()) then return false end
    local ok, parent = pcall(p.GetParent, p)
    if not ok then return false end
    p = parent
    if not p then break end
  end
  return true
end

local function Step(elapsed)
  if ns.ScannerRunning() and sweep == nil and rest <= elapsed and MouseOnWindow() then
    rest = 0.25
    return
  end
  if sweep and not sweep.move and MouseOnWindow() then
    Abort()
    rest = 0.25
    return
  end
  if not ns.ScannerRunning() then
    if sweep then Abort() end
    if ns.liveDots then ns.liveDots = nil; if ns.RefreshPins then ns.RefreshPins() end end
    return
  end
  if InCombatLockdown() or not Minimap:IsVisible() or not tracking then
    if sweep then Abort() end
    if not tracking and ns.liveDots then
      ns.liveDots = nil
      if ns.RefreshPins then ns.RefreshPins() end
    end
    return
  end
  if not sweep then
    rest = rest - elapsed
    if rest > 0 then return end
    local step = STEPS[ns.db.scanDetail] or STEPS[2]
    ResetHits(sweepState.hits)
    sweepState.points = Grid(step)
    sweepState.index = 1
    sweepState.step = step
    sweepState.move = ns.db.scanMode == "move"
    sweepState.needSlide = false
    sweep = sweepState
    if sweep.move then
      if IsMouselooking and IsMouselooking() then sweep = nil; rest = REST; return end
      if not SlideUnderMouse() then sweep = nil; rest = REST; return end
      return -- the game notices the minimap under the mouse next frame
    end
  end
  if sweep.needSlide then
    sweep.needSlide = false
    if not SlideUnderMouse() then Abort() end
    return
  end
  local ctx = Context()
  if not ctx then Abort(); return end
  sweep_x, sweep_y = ctx.px, ctx.py
  local points, started = sweep.points, debugprofilestop()
  -- In move mode the minimap is away while this runs, so ask as much as
  -- fits in a short moment, put it back, and carry on after the next slide.
  local budget = sweep.move and 25 or FRAME_BUDGET
  while sweep.index <= #points do
    local p = points[sweep.index]
    if AskAt(ctx, p[1], p[2], sweep.hits) < 0 then
      PutBack()
      sweep = nil
      ns.liveDots = nil
      if ns.RefreshPins then ns.RefreshPins() end
      if ns.SyncScanner then ns.SyncScanner() end
      return
    end
    sweep.index = sweep.index + 1
    if debugprofilestop() - started > budget then break end
  end
  if sweep.move then PutBack() end
  if sweep.index > #points then
    Finish(ctx.continent)
  elseif sweep.move then
    sweep.needSlide = true
  end
end

-- 1.15.4: an error in a scan never leaves the minimap moved or see-through.
local function OnUpdate(_, elapsed)
  if not sweep then
    rest = rest - elapsed
    if rest > 0 then return end
    elapsed = 0
  end
  local ok = pcall(Step, elapsed)
  if not ok then Abort() end
end

function ns.SyncScanner()
  if not available then return end
  if ns.ScannerRunning() and tracking and not (InCombatLockdown and InCombatLockdown()) then
    driver:SetScript("OnUpdate", OnUpdate)
  else
    driver:SetScript("OnUpdate", nil)
    if sweep then Abort() end
    if ns.liveDots and (not ns.ScannerRunning() or not tracking) then
      ns.liveDots = nil
      if ns.RefreshPins then ns.RefreshPins() end
      if ns.RefreshHud then ns.RefreshHud() end
    end
  end
end

---------------------------------------------------------------------------
-- /glabels scantest: one scan each way, with what it found, for checking
-- which mode this game version needs.
---------------------------------------------------------------------------

function ns.ScanTest()
  if not available then
    ns.Print("This game version can't read the minimap dots, so Gather Labels uses saved spots here.")
    return
  end
  if ns.db and ns.db.disableScan then
    ns.Print('Scanning is disabled in Settings (untick "Disable all scanning" first).')
    return
  end
  ns.ResetScanner()
  -- 1.13.2: say what could stop the scanner, and show the raw text of a
  -- dot the scanner doesn't recognise, so a screenshot of chat tells all.
  local db = ns.db
  UpdateTracking()
  local kinds = {}
  if trackedKinds then for k in pairs(trackedKinds) do kinds[#kinds + 1] = k end end
  ns.Print(string.format("Scanner: read dots %s, icons %s, tracking %s (%s), combat %s, mouse on a window %s, last dots %d.",
    db.scan and "on" or "OFF", db.enabled and "on" or "OFF", tracking and "on" or "OFF",
    #kinds > 0 and table.concat(kinds, ", ") or "no Find spell seen", InCombatLockdown() and "YES" or "no",
    MouseOnWindow() and "YES" or "no", ns.liveDots and #ns.liveDots or 0))
  local function Run(label)
    local ctx = Context()
    if not ctx then
      ns.Print(label .. ": can't scan here (no position, or rotating minimap with no facing).")
      return
    end
    local hits, asked, named, blocked = {}, 0, 0, false
    local step = STEPS[2]
    local raw, rawCount = nil, 0
    for _, p in ipairs(Grid(step)) do
      asked = asked + 1
      if pcall(Minimap.UpdateMouseoverAtPoint, Minimap, (ctx.cx + p[1]) * ctx.scale, (ctx.cy + p[2]) * ctx.scale) then
        local ok, data = pcall(C_TooltipInfo.GetMinimapMouseover)
        if ok and type(data) == "table" and not IsSecret(data) and type(data.lines) == "table" and data.lines[1] then
          local t = data.lines[1].leftText
          if type(t) == "string" and not IsSecret(t) and t ~= "" then
            rawCount = rawCount + 1
            raw = raw or t:match("^[^\n]*")
          end
        end
      end
      local n = AskAt(ctx, p[1], p[2], hits)
      if n < 0 then
        blocked = true
        break
      end
      named = named + n
    end
    if blocked then
      ns.Print(label .. ": client returned secret tooltip values (minimap dot reading is restricted on this client build).")
      return
    end
    local dots = Dots(hits, step, IsIndoors and IsIndoors())
    local dotNames, counts = {}, {}
    for _, dot in ipairs(dots) do
      local key = dot.name .. (dot.level and (" (" .. dot.level .. ")") or "") .. (dot.cave and " (cave)" or "")
      if not counts[key] then dotNames[#dotNames + 1] = key end
      counts[key] = (counts[key] or 0) + 1
    end
    for i, key in ipairs(dotNames) do
      if counts[key] > 1 then dotNames[i] = key .. " x" .. counts[key] end
    end
    ns.Print(string.format("%s: asked %d points, %d answers, %d dots: %s", label, asked, named,
      #dots, #dotNames > 0 and table.concat(dotNames, ", ") or "none"))
    ns.Print(string.format("%s: the minimap named something at %d points%s", label, rawCount,
      raw and (', first: "' .. raw:gsub("|", "||") .. '"') or " (none: the game gave no names)."))
  end
  if InCombatLockdown() then
    ns.Print("Scan test waits until you're out of combat.")
    return
  end
  local okDirect, errDirect = pcall(Run, "direct")
  if not okDirect then ns.Print("direct: stopped (" .. tostring(errDirect) .. ").") end
  if not SlideUnderMouse() then
    ns.Print("move: skipped (the minimap can't be moved right now: combat or Edit Mode).")
    return
  end
  C_Timer.After(0, function()
    local okMove, errMove = pcall(Run, "move")
    PutBack()
    if not okMove then ns.Print("move: stopped (" .. tostring(errMove) .. ").") end
    ns.Print("Current mode: " .. (ns.db.scanMode == "move" and "move" or "direct")
      .. ". Change it with /glabels scanmode direct or /glabels scanmode move.")
  end)
end
