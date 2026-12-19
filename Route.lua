local _, ns = ...

-- The arrow and the farming route.
--   Arrow: click an icon on the minimap and an arrow on screen points to it,
--   with its name and distance. It goes away when you get there.
--   Farming route: a loop through every saved spot in your zone (only the
--   nodes ticked in Settings), in a short order. The arrow leads you from
--   one stop to the next and the route is drawn on the minimap. On WoW
--   Forever, a stop whose node is gone (no dot when you get close) is
--   skipped.

local ARRIVE_SINGLE = 15 -- yards: close enough to clear a single clicked target
local SKIP_SCANS = 2   -- Forever: scans in a row with no dot at a near stop before skipping it
local TWO_OPT_PASSES = 20
local PASS_AWAY_DELTA = 8     -- yards farther from current stop past closest approach
local PASS_NEXT_PROGRESS = 15 -- yards closer to the next stop required for pass-by

local wait = 0 -- seconds until the next arrow/route update
local target -- { continent, x, y, name, cave, isRoute, mapID } the arrow points at
local route  -- { continent, mapID, stops = { { x, y, name } }, index, missing, closestDist, closestNextDist }

local function ArriveRadius()
  return tonumber(ns.db and ns.db.routeArriveRadius) or 25
end

---------------------------------------------------------------------------
-- Arrow on screen
---------------------------------------------------------------------------

local arrow = CreateFrame("Frame", "GatherLabelsArrow", UIParent)
arrow:SetSize(184, 134)
arrow:SetFrameStrata("HIGH")
arrow:SetMovable(true)
arrow:SetClampedToScreen(true)
arrow:EnableMouse(true)
arrow:RegisterForDrag("LeftButton")
arrow:Hide()

arrow.pointer = arrow:CreateTexture(nil, "ARTWORK")
arrow.pointer:SetTexture("Interface\\Minimap\\MinimapArrow")
arrow.pointer:SetSize(56, 56)
arrow.pointer:SetPoint("TOP", 0, 0)

arrow.name = arrow:CreateFontString(nil, "OVERLAY", "GameFontNormal")
arrow.name:SetWidth(156)
arrow.name:SetWordWrap(false)
arrow.name:SetJustifyH("CENTER")
arrow.name:SetPoint("TOP", arrow.pointer, "BOTTOM", 8, -2)

arrow.icon = arrow:CreateTexture(nil, "ARTWORK")
arrow.icon:SetSize(16, 16)
arrow.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
arrow.icon:SetPoint("RIGHT", arrow.name, "LEFT", -4, 0)

arrow.info = arrow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
arrow.info:SetWidth(176)
arrow.info:SetWordWrap(false)
arrow.info:SetJustifyH("CENTER")
arrow.info:SetPoint("TOP", arrow.pointer, "BOTTOM", 0, -18)

-- Subtle hover action bar (hidden until hovering the arrow or bar).
local controls = CreateFrame("Frame", nil, arrow)
controls:SetSize(172, 20)
controls:SetPoint("TOP", arrow.info, "BOTTOM", 0, -4)
controls:EnableMouse(true)
controls:Hide()
arrow.controls = controls

local function ArrowLeaveCheck()
  if not arrow:IsMouseOver() and not controls:IsMouseOver() then
    controls:Hide()
  end
  if GameTooltip then GameTooltip:Hide() end
end

local function MakeArrowBtn(label, width, onClick, tipTitle, tipText)
  local b = ns.Skin.Button(controls, label, width, tipTitle, tipText)
  b:SetHeight(18)
  b:SetScript("OnClick", onClick)
  b:HookScript("OnEnter", function() controls:Show() end)
  b:HookScript("OnLeave", ArrowLeaveCheck)
  return b
end

arrow.skipBtn = MakeArrowBtn("Skip", 38, function() ns.SkipRouteStop() end, "Skip stop", "Advance to the next stop on the route.")
arrow.revBtn = MakeArrowBtn("Rev", 36, function() ns.ReverseRoute() end, "Reverse loop", "Reverse the route direction.")
arrow.lockBtn = MakeArrowBtn("Lock", 44, function()
  if ns.db then ns.Set("arrowLocked", not ns.db.arrowLocked) end
end, "Lock arrow", "Prevent accidentally dragging the route arrow.")
arrow.stopBtn = MakeArrowBtn("Stop", 40, function()
  if route then ns.StopRoute() else ns.ClearTarget() end
end, "Stop / Hide", "Stop the active route or hide the arrow.")

local function LayoutArrowControls()
  local hasRoute = route ~= nil
  arrow.skipBtn:SetShown(hasRoute)
  arrow.revBtn:SetShown(hasRoute)
  arrow.stopBtn:SetText(hasRoute and "Stop" or "Hide")
  arrow.lockBtn:SetText((ns.db and ns.db.arrowLocked) and "Unlock" or "Lock")
  arrow.skipBtn:ClearAllPoints()
  arrow.revBtn:ClearAllPoints()
  arrow.lockBtn:ClearAllPoints()
  arrow.stopBtn:ClearAllPoints()
  if hasRoute then
    arrow.skipBtn:SetPoint("LEFT", controls, "LEFT", 4, 0)
    arrow.revBtn:SetPoint("LEFT", arrow.skipBtn, "RIGHT", 4, 0)
    arrow.lockBtn:SetPoint("LEFT", arrow.revBtn, "RIGHT", 4, 0)
    arrow.stopBtn:SetPoint("LEFT", arrow.lockBtn, "RIGHT", 4, 0)
  else
    arrow.lockBtn:SetPoint("RIGHT", controls, "CENTER", -2, 0)
    arrow.stopBtn:SetPoint("LEFT", controls, "CENTER", 2, 0)
  end
end

function ns.RefreshRouteArrow()
  LayoutArrowControls()
end

controls:SetScript("OnEnter", function() controls:Show() end)
controls:SetScript("OnLeave", ArrowLeaveCheck)

local function PlaceArrow()
  arrow:ClearAllPoints()
  local p = ns.db and ns.db.arrowPoint
  if p then
    arrow:SetPoint(p[1], UIParent, p[1], p[2], p[3])
  else
    arrow:SetPoint("TOP", UIParent, "TOP", 0, -120)
  end
end

arrow:SetScript("OnDragStart", function(self)
  if ns.db and ns.db.arrowLocked then return end
  self:StartMoving()
end)
arrow:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  local point, _, _, x, y = self:GetPoint(1)
  ns.db.arrowPoint = { point, x, y }
end)
arrow:SetScript("OnMouseUp", function(_, button)
  if button == "RightButton" then
    if route then ns.StopRoute() else ns.ClearTarget() end
  elseif button == "LeftButton" and route then
    if IsShiftKeyDown and IsShiftKeyDown() then
      ns.SkipRouteStop()
    elseif IsControlKeyDown and IsControlKeyDown() then
      ns.ReverseRoute()
    end
  end
end)
arrow:SetScript("OnEnter", function(self)
  LayoutArrowControls()
  controls:Show()
  local locked = ns.db and ns.db.arrowLocked
  local lines = {
    { "Right-click", route and "Stop the farming route" or "Hide the arrow" },
    { "Drag", locked and "Locked (unlock below or /glabels lock)" or "Move the arrow" },
  }
  if route then
    lines[#lines + 1] = { "Shift-click", "Skip to next stop" }
    lines[#lines + 1] = { "Ctrl-click", "Reverse loop direction" }
  end
  if GetBindingKey then
    local kRoute = GetBindingKey("GATHERLABELS_ROUTE")
    local kSkip = GetBindingKey("GATHERLABELS_SKIP")
    if kRoute then lines[#lines + 1] = { kRoute, "Toggle farming route" } end
    if kSkip then lines[#lines + 1] = { kSkip, "Skip to next stop" } end
  end
  ns.Skin.ClickTip(self, "Gather Labels", lines, "ANCHOR_BOTTOM")
end)
arrow:SetScript("OnLeave", ArrowLeaveCheck)

local function WantsRoutePin(t)
  return t and t.isRoute and (not ns.db or ns.db.routeMapPin ~= false) and true or false
end

local function SyncDriver() end -- forward declaration

function ns.SetTarget(x, y, name, cave, isRoute, mapID)
  local continent = ns.PlayerWorldPos()
  if not continent or not x then return end
  target = {
    continent = continent,
    x = x,
    y = y,
    name = name,
    cave = cave,
    isRoute = isRoute and true or false,
    mapID = mapID,
  }
  PlaceArrow()
  arrow.icon:SetTexture(ns.Icon(name))
  arrow.name:SetText(name)
  arrow.info:SetText("")
  arrow.lastText = nil
  arrow.textAt = nil
  arrow._alpha = nil
  arrow._rot = nil
  wait = 0
  LayoutArrowControls()
  arrow:Show()
  SyncDriver()
  if ns.MarkInWorld then
    ns.MarkInWorld(continent, x, y, true, WantsRoutePin(target), target.mapID)
  end
  if ns.ShineChanged then ns.ShineChanged() end
end

function ns.ClearTarget()
  target = nil
  arrow:Hide()
  SyncDriver()
  if ns.UnmarkInWorld then ns.UnmarkInWorld() end
  if ns.ShineChanged then ns.ShineChanged() end
end

function ns.TargetName()
  return target and target.name
end

function ns.RemarkTarget()
  if target and ns.MarkInWorld then
    ns.MarkInWorld(target.continent, target.x, target.y, true, WantsRoutePin(target), target.mapID)
  end
end

---------------------------------------------------------------------------
-- Farming route
---------------------------------------------------------------------------

local function Dist(a, b)
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- Zone helpers delegate to shared memoized Core.lua functions.
local ZoneMap = ns.ZoneMap
local ZoneForMap = ns.ZoneForMap

local spotZoneCache = setmetatable({}, { __mode = "k" })
local COAST_OFFSETS = { { 0.008, 0 }, { -0.008, 0 }, { 0, 0.008 }, { 0, -0.008 } }

-- Resolve which zone map actually owns (continent, x, y) using the parent continent map's
-- zone hitboxes so spots in neighboring zones don't leak into a zone's rectangular bounds.
local function ResolveSpotZone(continent, x, y, parentMapID, spot)
  if spot and spot.m then return spot.m end
  if spot then
    local cached = spotZoneCache[spot]
    if cached ~= nil then return cached ~= false and cached or nil end
  end
  local resolved = false
  if parentMapID and C_Map and C_Map.GetMapInfoAtPosition and ns.WorldToMap then
    local px, py = ns.WorldToMap(continent, x, y, parentMapID)
    if px and py then
      local okHit, hit = pcall(C_Map.GetMapInfoAtPosition, parentMapID, px, py)
      if okHit and hit and hit.mapID and hit.mapID ~= parentMapID then
        resolved = ZoneForMap(hit.mapID) or hit.mapID
      else
        -- Coastal water right off a shoreline can sit just outside the land polygon:
        -- probe tiny offsets on the continent map to find the owning coastline zone.
        for i = 1, #COAST_OFFSETS do
          local ox, oy = px + COAST_OFFSETS[i][1], py + COAST_OFFSETS[i][2]
          if ox >= 0 and ox <= 1 and oy >= 0 and oy <= 1 then
            local okO, h = pcall(C_Map.GetMapInfoAtPosition, parentMapID, ox, oy)
            if okO and h and h.mapID and h.mapID ~= parentMapID then
              resolved = ZoneForMap(h.mapID) or h.mapID
              break
            end
          end
        end
      end
    end
  end
  if spot then spotZoneCache[spot] = resolved end
  return resolved ~= false and resolved or nil
end

local function InZoneFast(continent, mapID, zoneID, parentMapID, x, y, spot, strict)
  if not (C_Map and C_Map.GetMapPosFromWorldPos and CreateVector2D and mapID) then return true end
  local mx = ns.WorldToMap(continent, x, y, mapID)
  if not mx then return false end
  if not strict then return true end
  local owner = ResolveSpotZone(continent, x, y, parentMapID, spot)
  if owner then
    return owner == zoneID or owner == mapID
  end
  return true
end

local function InZone(continent, mapID, x, y, spot, strict)
  if not (C_Map and C_Map.GetMapPosFromWorldPos and CreateVector2D and mapID) then return true end
  local mx = ns.WorldToMap(continent, x, y, mapID)
  if not mx then return false end
  if not strict then return true end
  local zoneID = ZoneForMap(mapID) or mapID
  local info = C_Map.GetMapInfo and C_Map.GetMapInfo(zoneID)
  local parentMapID = info and info.parentMapID
  if parentMapID == 0 then parentMapID = nil end
  local owner = ResolveSpotZone(continent, x, y, parentMapID, spot)
  if owner then
    return owner == zoneID or owner == mapID
  end
  return true
end
ns.SpotInZone = InZone

local function NodePrice(name)
  return (ns.NodePrice and ns.NodePrice(name)) or 0
end

-- Highest Auction House / vendor price among enabled node names at a stop.
local function StopValue(stop)
  local best = NodePrice(stop.name)
  if stop.spot and stop.spot.n then
    for name in pairs(stop.spot.n) do
      if ns.IsDrawn and ns.IsDrawn(name) then
        local p = NodePrice(name)
        if p > best then best = p end
      end
    end
  end
  return best
end

-- Nearest stop next from where you stand (optionally weighted by AH value),
-- then 2-opt: undo any two legs that cross, which shortens the loop.
local function Order(stops, start)
  local db = ns.db
  local skipCaves = db and db.routeSkipCaves
  local byValue = db and db.routeByValue

  local left = {}
  for _, s in ipairs(stops) do
    if not (skipCaves and s.cave) then
      left[#left + 1] = s
    end
  end
  if #left < 2 then
    -- Fall back to all stops if skipping caves left fewer than 2.
    wipe(left)
    for i, s in ipairs(stops) do left[i] = s end
  end

  local weights
  if byValue then
    local prices = {}
    weights = {}
    for _, s in ipairs(left) do
      local v = StopValue(s)
      weights[s] = v
      if v > 0 then prices[#prices + 1] = v end
    end
    if #prices > 0 then
      table.sort(prices)
      local median = prices[math.ceil(#prices / 2)]
      if median <= 0 then median = 1 end
      for _, s in ipairs(left) do
        local v = weights[s] or 0
        weights[s] = 1 + 0.85 * math.log(1 + v / median)
      end
    else
      weights = nil
    end
  end

  local ordered, leftCount, hx, hy = {}, #left, start.x, start.y
  local sqrt = math.sqrt
  while leftCount > 0 do
    local best, bestScore = 1, math.huge
    if weights then
      for i = 1, leftCount do
        local s = left[i]
        local dx, dy = hx - s.x, hy - s.y
        local score = sqrt(dx * dx + dy * dy) / (weights[s] or 1)
        if score < bestScore then best, bestScore = i, score end
      end
    else
      for i = 1, leftCount do
        local s = left[i]
        local dx, dy = hx - s.x, hy - s.y
        local d2 = dx * dx + dy * dy
        if d2 < bestScore then best, bestScore = i, d2 end
      end
    end
    local picked = left[best]
    left[best] = left[leftCount]
    left[leftCount] = nil
    leftCount = leftCount - 1
    hx, hy = picked.x, picked.y
    ordered[#ordered + 1] = picked
  end
  local n = #ordered
  if n < 4 then return ordered end
  local ox, oy = {}, {}
  for i = 1, n do
    local s = ordered[i]
    ox[i], oy[i] = s.x, s.y
  end
  local firstIdx = weights and 2 or 1
  local maxPasses = (n > 150) and 10 or TWO_OPT_PASSES
  for _ = 1, maxPasses do
    local improved = false
    for i = firstIdx, n - 2 do
      local ax, ay = ox[i], oy[i]
      local bx, by = ox[i + 1], oy[i + 1]
      local dxab, dyab = ax - bx, ay - by
      local dab = sqrt(dxab * dxab + dyab * dyab)
      for j = i + 2, n do
        local jn = (j < n) and (j + 1) or 1
        if jn ~= i then
          local cx, cy = ox[j], oy[j]
          local dx, dy = ox[jn], oy[jn]
          local dxcd, dycd = cx - dx, cy - dy
          local dcd = sqrt(dxcd * dxcd + dycd * dycd)
          local dxac, dyac = ax - cx, ay - cy
          local dxbd, dybd = bx - dx, by - dy
          if sqrt(dxac * dxac + dyac * dyac) + sqrt(dxbd * dxbd + dybd * dybd) < dab + dcd - 0.01 then
            local lo, hi = i + 1, j
            while lo < hi do
              ordered[lo], ordered[hi] = ordered[hi], ordered[lo]
              ox[lo], ox[hi] = ox[hi], ox[lo]
              oy[lo], oy[hi] = oy[hi], oy[lo]
              lo, hi = lo + 1, hi - 1
            end
            bx, by = ox[i + 1], oy[i + 1]
            dxab, dyab = ax - bx, ay - by
            dab = sqrt(dxab * dxab + dyab * dyab)
            improved = true
          end
        end
      end
    end
    if not improved then break end
  end
  return ordered
end

local function RouteLength(stops)
  local total = 0
  for i = 1, #stops do total = total + Dist(stops[i], stops[i % #stops + 1]) end
  return total
end

ns.OrderStops = Order
ns.RouteLength = RouteLength

local function ResetStopTracking()
  if not route then return end
  route.missing = 0
  route.closestDist = math.huge
  route.closestNextDist = math.huge
end

local function PointArrowAtStop()
  local stop = route.stops[route.index]
  ns.SetTarget(stop.x, stop.y, stop.name, stop.cave, true, route.mapID)
end

local function NotifyRouteChanged()
  if ns.RefreshMap then ns.RefreshMap() end
  if ns.RefreshHud then ns.RefreshHud() end
  if ns.OnSettingsChanged then ns.OnSettingsChanged() end
end

function ns.RouteActive()
  return route ~= nil
end

function ns.CurrentRoute()
  return route
end

function ns.StartRoute(recalcCount)
  if ns.db and ns.db.routeEnabled == false then
    if not recalcCount then
      ns.Print("Farming routes are disabled. Enable them in the Farming Route section to start a route.")
    end
    return
  end
  local continent, px, py = ns.PlayerWorldPos()
  if not continent then
    if not recalcCount then
      ns.Print("Can't make a route here (the game doesn't give your position).")
    end
    return
  end
  local mapID = ZoneMap()
  local stops = {}
  local skipCaves = ns.db and ns.db.routeSkipCaves
  local perZone = not ns.db or ns.db.routePerZone ~= false
  local skips = 0
  if ns.db.spots[continent] then
    local zoneID = mapID and (ZoneForMap(mapID) or mapID) or nil
    local zInfo = zoneID and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(zoneID)
    local parentMapID = zInfo and zInfo.parentMapID
    if parentMapID == 0 then parentMapID = nil end
    local bounds = perZone and mapID and ns.ZoneWorldBounds and ns.ZoneWorldBounds(mapID)
    ns.ForEachSpotInBounds(continent, bounds, function(spot)
      if skipCaves and spot.cave then
        if ns.ShownName(spot) then skips = skips + 1 end
      else
        local name = ns.ShownName(spot)
        if name and InZoneFast(continent, mapID, zoneID, parentMapID, spot.x, spot.y, spot, perZone) then
          stops[#stops + 1] = { x = spot.x, y = spot.y, name = name, cave = spot.cave, spot = spot }
        end
      end
    end)
  end
  if #stops < 2 then
    if not recalcCount then
      ns.Print("Not enough saved spots in this zone for a route yet (found " .. #stops
        .. "). Gather around for a while, then try again.")
    end
    return
  end
  stops = Order(stops, { x = px, y = py })
  route = {
    continent = continent,
    mapID = mapID,
    stops = stops,
    index = 1,
    missing = 0,
    newSpots = 0,
    closestDist = math.huge,
    closestNextDist = math.huge,
  }
  PointArrowAtStop()
  local caveNote = skips > 0 and string.format(" (%d cave spot%s skipped)", skips, skips == 1 and "" or "s") or ""
  if recalcCount then
    ns.Print(string.format("Route recalculated (+%d new spots found, now %d stops, ~%d yd)%s.",
      recalcCount, #stops, math.floor(RouteLength(stops) + 0.5), caveNote))
  else
    local mode = (ns.db and ns.db.routeByValue) and " (AH value priority)" or ""
    ns.Print(string.format("Farming route%s: %d stops, about %d yards a lap%s. Follow the arrow; hover for controls.",
      mode, #stops, math.floor(RouteLength(stops) + 0.5), caveNote))
  end
  NotifyRouteChanged()
end

function ns.StopRoute()
  route = nil
  ns.ClearTarget()
  NotifyRouteChanged()
end

local function SetRouteIndex(newIndex)
  if not route or #route.stops < 2 then return end
  local n = #route.stops
  route.index = ((newIndex - 1) % n) + 1
  ResetStopTracking()
  PointArrowAtStop()
  if ns.RefreshMap then ns.RefreshMap() end
  if ns.RefreshHud then ns.RefreshHud() end
end

local function NextStop()
  SetRouteIndex(route.index + 1)
end

function ns.SkipRouteStop()
  if not route or #route.stops < 2 then return end
  NextStop()
end

function ns.ReverseRoute()
  if not route or #route.stops < 2 then return end
  local stops = route.stops
  local n = #stops
  local cur = stops[route.index]
  local lo, hi = 1, n
  while lo < hi do
    stops[lo], stops[hi] = stops[hi], stops[lo]
    lo, hi = lo + 1, hi - 1
  end
  for i = 1, n do
    if stops[i] == cur then route.index = i; break end
  end
  route.rev = (route.rev or 0) + 1
  ResetStopTracking()
  PointArrowAtStop()
  ns.Print("Farming route reversed.")
  NotifyRouteChanged()
end

-- Core.lua: a node was just gathered; advance past the stop (or clear a single target).
function ns.OnRouteGathered(continent, x, y)
  if not continent or not x or not y then return end
  local gatherRadius = math.max(ArriveRadius() + 15, 40)
  local gatherSq = gatherRadius * gatherRadius
  if route and route.continent == continent then
    if ns.db and ns.db.routeAutoAdvance == false then return end
    local n = #route.stops
    if n < 2 then return end
    local cur = route.stops[route.index]
    if (cur.x - x) ^ 2 + (cur.y - y) ^ 2 <= gatherSq then
      NextStop()
      return
    end
    local lookahead = math.min(10, math.floor((n - 1) / 2))
    for k = 1, lookahead do
      local idx = ((route.index + k - 1) % n) + 1
      local s = route.stops[idx]
      if (s.x - x) ^ 2 + (s.y - y) ^ 2 <= gatherSq then
        SetRouteIndex(idx + 1)
        return
      end
    end
    return
  end
  if target and target.continent == continent and (target.x - x) ^ 2 + (target.y - y) ^ 2 <= gatherSq then
    ns.ClearTarget()
  end
end

-- Core.lua: a brand-new spot was saved; optionally auto-recalculate active route.
function ns.OnRouteNewSpot(continent, x, y, name, cave, spot)
  if not route or not (ns.db and ns.db.routeEnabled ~= false and ns.db.routeAutoRecalc) then return end
  if continent ~= route.continent then return end
  if ns.db.routeSkipCaves and cave then return end
  if not (ns.IsDrawn and ns.IsDrawn(name)) then return end
  if not InZone(continent, route.mapID, x, y, spot, ns.db.routePerZone ~= false) then return end
  route.newSpots = (route.newSpots or 0) + 1
  local threshold = (ns.db and ns.db.routeRecalcCount) or 5
  if route.newSpots >= threshold then
    local added = route.newSpots
    route.newSpots = 0
    ns.StartRoute(added)
  end
end

-- Forever: a near stop with no dot on the minimap has been picked already.
local lastScans
local function CheckSkip(stop, dist)
  local sweeps = ns.liveSweepCount or ns.liveScans
  if not (ns.ScannerRunning and ns.ScannerRunning()) or sweeps == lastScans then return end
  lastScans = sweeps
  if dist > ns.MinimapRadius() * 0.7 then route.missing = 0 return end
  local live = ns.liveDots
  if live then
    for i = 1, #live do
      local dot = live[i]
      if (dot.x - stop.x) ^ 2 + (dot.y - stop.y) ^ 2 < 225 then route.missing = 0 return end
    end
  end
  route.missing = route.missing + 1
  if route.missing >= SKIP_SCANS then NextStop() end
end

-- Auto-advance past stops the player rode by or skipped ahead of (hands-free / Gamepad friendly).
local function CheckAutoAdvance(px, py, dist)
  if not route or #route.stops < 2 or (ns.db and ns.db.routeAutoAdvance == false) then return false end
  local n = #route.stops
  local arrive = ArriveRadius()
  local passRadius = math.max(arrive * 2, 55)

  -- 1. Pass-by: approached close enough to see the spot is empty, then kept moving toward the next stop.
  local nextStop = route.stops[route.index % n + 1]
  local distNext = math.sqrt((nextStop.x - px) ^ 2 + (nextStop.y - py) ^ 2)
  if dist < (route.closestDist or math.huge) then
    route.closestDist = dist
    route.closestNextDist = distNext
  elseif route.closestDist <= passRadius
      and dist >= route.closestDist + PASS_AWAY_DELTA
      and distNext <= (route.closestNextDist or math.huge) - PASS_NEXT_PROGRESS then
    NextStop()
    return true
  end

  -- 2. Smart catch-up: player bypassed current stop and reached (or is right next to) an upcoming stop.
  local lookahead = math.min(10, math.floor((n - 1) / 2))
  local farBypass = dist > math.max(passRadius * 2, 120)
  local bestSyncIdx, bestSyncDist
  for k = 1, lookahead do
    local idx = ((route.index + k - 1) % n) + 1
    local s = route.stops[idx]
    local d = math.sqrt((s.x - px) ^ 2 + (s.y - py) ^ 2)
    if d <= arrive and d < dist then
      SetRouteIndex(idx + 1)
      return true
    end
    if farBypass and d <= passRadius and d < dist * 0.4 and (not bestSyncDist or d < bestSyncDist) then
      bestSyncIdx, bestSyncDist = idx, d
    end
  end
  if bestSyncIdx then
    SetRouteIndex(bestSyncIdx)
    return true
  end
  return false
end

---------------------------------------------------------------------------
-- Route on the minimap
---------------------------------------------------------------------------

local overlay = CreateFrame("Frame", nil, Minimap)
overlay._glMinimapChild = true
overlay:SetAllPoints()
overlay:SetFrameLevel(Minimap:GetFrameLevel() + 1)
local lines, linesUsed = {}, 0

local function GetLine()
  linesUsed = linesUsed + 1
  local line = lines[linesUsed]
  if not line then
    line = overlay:CreateLine(nil, "ARTWORK")
    line:SetThickness(2)
    lines[linesUsed] = line
  end
  return line
end

-- Cut a segment to the minimap's round (or square) edge. Nil when it is
-- all outside.
local function Clip(x1, y1, x2, y2, r, square)
  local dx, dy = x2 - x1, y2 - y1
  local t0, t1 = 0, 1
  if square then
    -- the four edges, one after the other (no tables made per segment)
    for k = 1, 4 do
      local p, q
      if k == 1 then p, q = -dx, x1 + r
      elseif k == 2 then p, q = dx, r - x1
      elseif k == 3 then p, q = -dy, y1 + r
      else p, q = dy, r - y1 end
      if p == 0 then
        if q < 0 then return end
      else
        local t = q / p
        if p < 0 then t0 = math.max(t0, t) else t1 = math.min(t1, t) end
      end
    end
  else
    local a = dx * dx + dy * dy
    if a == 0 then return end
    local b = 2 * (x1 * dx + y1 * dy)
    local c = x1 * x1 + y1 * y1 - r * r
    local disc = b * b - 4 * a * c
    if disc <= 0 then return end
    local s = math.sqrt(disc)
    t0, t1 = math.max(0, (-b - s) / (2 * a)), math.min(1, (-b + s) / (2 * a))
  end
  if t0 >= t1 then return end
  return x1 + dx * t0, y1 + dy * t0, x1 + dx * t1, y1 + dy * t1
end
ns.ClipSegment = Clip

-- What the route was last drawn for: nothing changed, nothing to redraw.
local drawn = {}
local ProjectDeltaCS = ns.ProjectWorldDeltaCS

local function DrawRoute(continent, px, py, facing)
  local radius = continent and ns.MinimapRadius()
  local half = Minimap:GetWidth() / 2
  local square = GetMinimapShape and GetMinimapShape() == "SQUARE"
  local enabled = ns.db and ns.db.enabled and not (ns.HudMinimapMounted and ns.HudMinimapMounted())
  local d = drawn
  local moved = (not px) or (not d.px) or ((px - d.px) ^ 2 + (py - d.py) ^ 2 >= 0.04)
  if d.route == route and d.index == (route and route.index) and d.n == (route and #route.stops)
      and d.rev == (route and route.rev)
      and d.continent == continent and not moved and d.facing == facing
      and d.radius == radius and d.half == half and d.square == square and d.enabled == enabled then
    return
  end
  d.route, d.index, d.n, d.rev = route, route and route.index, route and #route.stops, route and route.rev
  d.continent, d.px, d.py, d.facing = continent, px, py, facing
  d.radius, d.half, d.square, d.enabled = radius, half, square, enabled
  linesUsed = 0
  if route and route.continent == continent and enabled then
    local pixelsPerYard = half / radius
    local cos, sin = math.cos(facing), math.sin(facing)
    local stops = route.stops
    local n = #stops
    if n >= 2 then
      local first = stops[1]
      local x1, y1 = ProjectDeltaCS(first.x - px, py - first.y, cos, sin, pixelsPerYard)
      local fx, fy = x1, y1
      for i = 1, n do
        local nextIdx = (i < n) and (i + 1) or 1
        local x2, y2
        if nextIdx == 1 then
          x2, y2 = fx, fy
        else
          local b = stops[nextIdx]
          x2, y2 = ProjectDeltaCS(b.x - px, py - b.y, cos, sin, pixelsPerYard)
        end
        local cx1, cy1, cx2, cy2 = Clip(x1, y1, x2, y2, half - 2, square)
        if cx1 then
          local line = GetLine()
          -- The leg you're on now is brighter.
          local current = nextIdx == route.index
          if line._current ~= current then
            line._current = current
            line:SetColorTexture(1, 0.82, 0, current and 0.95 or 0.45)
          end
          line:SetStartPoint("CENTER", Minimap, cx1, cy1)
          line:SetEndPoint("CENTER", Minimap, cx2, cy2)
          if not line:IsShown() then line:Show() end
        end
        x1, y1 = x2, y2
      end
    end
  end
  for i = linesUsed + 1, #lines do
    local l = lines[i]
    if l:IsShown() then l:Hide() end
  end
end

---------------------------------------------------------------------------
-- Update loop (event-driven: sleeps when neither target nor route is active)
---------------------------------------------------------------------------

local driver = CreateFrame("Frame")
local driverRunning = false

local function DriverOnUpdate(_, elapsed)
  wait = wait - elapsed
  if wait > 0 then return end
  wait = 0.05
  if not ns.db then return end
  if not target and not route then
    if linesUsed > 0 then DrawRoute(nil) end
    SyncDriver()
    return
  end
  local continent, px, py = ns.PlayerWorldPos()
  local facing = GetPlayerFacing and GetPlayerFacing()
  local mapFacing = ns.MinimapFacing()
  if continent and mapFacing and Minimap:IsVisible() then
    DrawRoute(continent, px, py, mapFacing)
  else
    DrawRoute(nil)
  end

  if not target then return end
  if not continent or continent ~= target.continent or not facing then
    if arrow._alpha ~= 0.3 then
      arrow._alpha = 0.3
      arrow.pointer:SetAlpha(0.3)
    end
    if arrow.lastText ~= "No direction here" then
      arrow.lastText = "No direction here"
      arrow.textAt = nil
      arrow.info:SetText("No direction here")
    end
    return
  end
  local north, west = target.x - px, target.y - py
  local dist = math.sqrt(north * north + west * west)
  local arriveDist = route and ArriveRadius() or ARRIVE_SINGLE
  if dist <= arriveDist then
    if route then
      NextStop()
    else
      ns.ClearTarget()
    end
    return
  end
  if route then
    if CheckAutoAdvance(px, py, dist) then return end
    CheckSkip(route.stops[route.index], dist)
  end
  if arrow._alpha ~= 1 then
    arrow._alpha = 1
    arrow.pointer:SetAlpha(1)
  end
  -- Bearing like GetPlayerFacing: 0 is north, turning towards west.
  local rot = math.atan2(west, north) - facing
  if arrow._rot ~= rot then
    arrow._rot = rot
    arrow.pointer:SetRotation(rot)
  end
  -- 1.15.4: the words under the arrow only change about 4 times a second.
  local now = GetTime()
  if arrow.textAt and now - arrow.textAt < 0.25 then return end
  arrow.textAt = now
  local text = string.format("%d yd", math.floor(dist + 0.5))
  -- Forever: the minimap says whether the node is above or below you.
  local live = ns.liveContinent == continent and ns.liveDots
  if live then
    for i = 1, #live do
      local dot = live[i]
      if dot.level and (dot.x - target.x) ^ 2 + (dot.y - target.y) ^ 2 < 225 then
        text = text .. (dot.level == "above" and " (above)" or " (below)")
        break
      end
    end
  end
  if target.cave then text = text .. " (cave)" end
  if route then
    if route._remIdx ~= route.index or route._remRev ~= route.rev then
      local rem, stops, n = 0, route.stops, #route.stops
      for step = 0, n - 2 do
        local a = stops[(route.index + step - 1) % n + 1]
        local b = stops[(route.index + step) % n + 1]
        rem = rem + Dist(a, b)
      end
      route._remDist = math.floor(rem + 0.5)
      route._remIdx = route.index
      route._remRev = route.rev
    end
    text = text .. string.format("  \194\183  %d/%d (~%d yd)", route.index, #route.stops, route._remDist or 0)
  end
  if text ~= arrow.lastText then
    arrow.lastText = text
    arrow.info:SetText(text)
  end
end

SyncDriver = function()
  if target or route then
    if not driverRunning then
      driverRunning = true
      wait = 0
      driver:SetScript("OnUpdate", DriverOnUpdate)
    end
  else
    if driverRunning then
      driverRunning = false
      driver:SetScript("OnUpdate", nil)
    end
    if linesUsed > 0 then DrawRoute(nil) end
  end
end

function GatherLabels_ToggleRoute()
  if ns.RouteActive() then ns.StopRoute() else ns.StartRoute() end
end

function GatherLabels_SkipStop()
  ns.SkipRouteStop()
end

BINDING_NAME_GATHERLABELS_ROUTE = "Start / Stop farming route"
BINDING_NAME_GATHERLABELS_SKIP = "Skip to next route stop"
