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
arrow:SetSize(140, 110)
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

arrow.icon = arrow:CreateTexture(nil, "ARTWORK")
arrow.icon:SetSize(16, 16)
arrow.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
arrow.name = arrow:CreateFontString(nil, "OVERLAY", "GameFontNormal")
arrow.name:SetPoint("TOP", arrow.pointer, "BOTTOM", 9, -2)
arrow.icon:SetPoint("RIGHT", arrow.name, "LEFT", -4, 0)
arrow.info = arrow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
arrow.info:SetPoint("TOP", arrow.name, "BOTTOM", -9, -2)

local function PlaceArrow()
  arrow:ClearAllPoints()
  local p = ns.db and ns.db.arrowPoint
  if p then
    arrow:SetPoint(p[1], UIParent, p[1], p[2], p[3])
  else
    arrow:SetPoint("TOP", UIParent, "TOP", 0, -120)
  end
end

arrow:SetScript("OnDragStart", arrow.StartMoving)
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
  local lines = {
    { "Right-click", route and "Stop the farming route" or "Hide the arrow" },
    { "Drag", "Move the arrow" },
  }
  if route then
    lines[#lines + 1] = { "Shift-click", "Skip to next stop" }
    lines[#lines + 1] = { "Ctrl-click", "Reverse loop direction" }
  end
  ns.Skin.ClickTip(self, "Gather Labels", lines, "ANCHOR_BOTTOM")
end)
arrow:SetScript("OnLeave", function() GameTooltip:Hide() end)

local function WantsRoutePin(t)
  return t and t.isRoute and (not ns.db or ns.db.routeMapPin ~= false) and true or false
end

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
  wait = 0
  arrow:Show()
  if ns.MarkInWorld then
    ns.MarkInWorld(continent, x, y, true, WantsRoutePin(target), target.mapID)
  end
end

function ns.ClearTarget()
  target = nil
  arrow:Hide()
  if ns.UnmarkInWorld then ns.UnmarkInWorld() end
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

-- The zone you're in (not a cave or building inside it).
local function ZoneMap()
  local mapID = C_Map.GetBestMapForUnit("player")
  local zoneType = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
  while mapID and C_Map.GetMapInfo do
    local info = C_Map.GetMapInfo(mapID)
    if not info or info.mapType <= zoneType or not info.parentMapID or info.parentMapID == 0 then break end
    mapID = info.parentMapID
  end
  return mapID
end
ns.ZoneMap = ZoneMap

local spotZoneCache = setmetatable({}, { __mode = "k" })
local COAST_OFFSETS = { { 0.008, 0 }, { -0.008, 0 }, { 0, 0.008 }, { 0, -0.008 } }

local function ZoneForMap(mapID)
  local zoneType = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
  while mapID and C_Map and C_Map.GetMapInfo do
    local info = C_Map.GetMapInfo(mapID)
    if not info or info.mapType <= zoneType or not info.parentMapID or info.parentMapID == 0 then break end
    mapID = info.parentMapID
  end
  return mapID
end

-- Resolve which zone map actually owns (continent, x, y) using the parent continent map's
-- zone hitboxes so spots in neighboring zones don't leak into a zone's rectangular bounds.
local function ResolveSpotZone(continent, x, y, parentMapID, spot)
  if spot and spot.m then return spot.m end
  if spot then
    local cached = spotZoneCache[spot]
    if cached ~= nil then return cached ~= false and cached or nil end
  end
  local resolved = false
  if parentMapID and C_Map and C_Map.GetMapPosFromWorldPos and C_Map.GetMapInfoAtPosition and CreateVector2D then
    local ok, _, pos = pcall(C_Map.GetMapPosFromWorldPos, continent, CreateVector2D(x, y), parentMapID)
    if ok and pos and pos.GetXY then
      local px, py = pos:GetXY()
      if px and py and px >= 0 and px <= 1 and py >= 0 and py <= 1 then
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
  end
  if spot then spotZoneCache[spot] = resolved end
  return resolved ~= false and resolved or nil
end

local function InZone(continent, mapID, x, y, spot, strict)
  if not (C_Map and C_Map.GetMapPosFromWorldPos and CreateVector2D and mapID) then return true end
  local ok, _, pos = pcall(C_Map.GetMapPosFromWorldPos, continent, CreateVector2D(x, y), mapID)
  if not ok or not pos then return false end
  local mx, my = pos:GetXY()
  if not (mx and my and mx >= 0 and mx <= 1 and my >= 0 and my <= 1) then return false end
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

-- Lightweight price lookup fallback when shared ns.NodePrice isn't loaded yet.
local function FallbackNodePrice(name)
  local node = ns.NODES and ns.NODES[name]
  local id = node and node.item
  if not id or id <= 0 then return 0 end
  local gw = _G.Goldwright
  if gw and gw.ItemData and gw.pack ~= nil then
    local ok, data = pcall(gw.ItemData, id)
    if ok and type(data) == "table" then
      local p = data.market or data.min
      if type(p) == "number" and p > 0 then return p end
    end
  end
  if Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.GetAuctionPriceByItemID then
    local ok, p = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, "GatherLabels", id)
    if ok and type(p) == "number" and p > 0 then return p end
  end
  if TSM_API and TSM_API.GetCustomPriceValue then
    local ok, p = pcall(TSM_API.GetCustomPriceValue, "DBMarket", "i:" .. id)
    if ok and type(p) == "number" and p > 0 then return p end
  end
  if GetAuctionBuyout then
    local ok, p = pcall(GetAuctionBuyout, id)
    if ok and type(p) == "number" and p > 0 then return p end
  end
  local sell = C_Item and C_Item.GetItemInfo and select(11, C_Item.GetItemInfo(id))
    or (GetItemInfo and select(11, GetItemInfo(id)))
  return (type(sell) == "number" and sell > 0) and sell or 0
end

local function NodePrice(name)
  if ns.NodePrice then return ns.NodePrice(name) or 0 end
  return FallbackNodePrice(name)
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

  local ordered, here = {}, start
  while #left > 0 do
    local best, bestScore = 1, math.huge
    for i, s in ipairs(left) do
      local d = Dist(here, s)
      local score = weights and (d / (weights[s] or 1)) or d
      if score < bestScore then best, bestScore = i, score end
    end
    here = table.remove(left, best)
    ordered[#ordered + 1] = here
  end
  local n = #ordered
  if n < 4 then return ordered end
  local firstIdx = weights and 2 or 1
  for _ = 1, TWO_OPT_PASSES do
    local improved = false
    for i = firstIdx, n - 2 do
      for j = i + 2, n do
        local a, b = ordered[i], ordered[i + 1]
        local c, d = ordered[j], ordered[j % n + 1]
        if d ~= a and Dist(a, c) + Dist(b, d) < Dist(a, b) + Dist(c, d) - 0.01 then
          local lo, hi = i + 1, j
          while lo < hi do
            ordered[lo], ordered[hi] = ordered[hi], ordered[lo]
            lo, hi = lo + 1, hi - 1
          end
          improved = true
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
      ns.Print("Farming routes are disabled. Enable them in the Map tab to start a route.")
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
  for _, list in pairs(ns.db.spots[continent] or {}) do
    for _, spot in ipairs(list) do
      local name = ns.ShownName(spot)
      if name and not (skipCaves and spot.cave) and InZone(continent, mapID, spot.x, spot.y, spot, perZone) then
        stops[#stops + 1] = { x = spot.x, y = spot.y, name = name, cave = spot.cave, spot = spot }
      end
    end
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
  if recalcCount then
    ns.Print(string.format("Route recalculated (+%d new spots found, now %d stops, ~%d yd).",
      recalcCount, #stops, RouteLength(stops)))
  else
    local mode = (ns.db and ns.db.routeByValue) and " (AH value priority)" or ""
    ns.Print(string.format("Farming route%s: %d stops, about %d yards a lap. Follow the arrow; right-click to stop, Shift-click to skip.",
      mode, #stops, RouteLength(stops)))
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
  for _, dot in ipairs(ns.liveDots or {}) do
    if (dot.x - stop.x) ^ 2 + (dot.y - stop.y) ^ 2 < 225 then route.missing = 0 return end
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

local function DrawRoute(continent, px, py, facing)
  local radius = continent and ns.MinimapRadius()
  local half = Minimap:GetWidth() / 2
  local square = GetMinimapShape and GetMinimapShape() == "SQUARE"
  local enabled = ns.db and ns.db.enabled
  local d = drawn
  if d.route == route and d.index == (route and route.index) and d.n == (route and #route.stops)
      and d.continent == continent and d.px == px and d.py == py and d.facing == facing
      and d.radius == radius and d.half == half and d.square == square and d.enabled == enabled then
    return
  end
  d.route, d.index, d.n = route, route and route.index, route and #route.stops
  d.continent, d.px, d.py, d.facing = continent, px, py, facing
  d.radius, d.half, d.square, d.enabled = radius, half, square, enabled
  linesUsed = 0
  if route and route.continent == continent and enabled then
    local pixelsPerYard = half / radius
    local cos, sin = math.cos(facing), math.sin(facing)
    local n = #route.stops
    for i = 1, n do
      local a, b = route.stops[i], route.stops[i % n + 1]
      local na, ea = a.x - px, py - a.y
      local nb, eb = b.x - px, py - b.y
      local x1, y1 = (ea * cos + na * sin) * pixelsPerYard, (na * cos - ea * sin) * pixelsPerYard
      local x2, y2 = (eb * cos + nb * sin) * pixelsPerYard, (nb * cos - eb * sin) * pixelsPerYard
      local cx1, cy1, cx2, cy2 = Clip(x1, y1, x2, y2, half - 2, square)
      if cx1 then
        local line = GetLine()
        -- The leg you're on now is brighter.
        local current = (i % n + 1) == route.index
        line:SetColorTexture(1, 0.82, 0, current and 0.95 or 0.45)
        line:SetStartPoint("CENTER", Minimap, cx1, cy1)
        line:SetEndPoint("CENTER", Minimap, cx2, cy2)
        line:Show()
      end
    end
  end
  for i = linesUsed + 1, #lines do lines[i]:Hide() end
end

---------------------------------------------------------------------------
-- Update loop
---------------------------------------------------------------------------

local driver = CreateFrame("Frame")
driver:SetScript("OnUpdate", function(_, elapsed)
  wait = wait - elapsed
  if wait > 0 then return end
  wait = 0.05
  if not ns.db then return end
  -- Nothing to point at and no route: rest.
  if not target and not route then
    if linesUsed > 0 then DrawRoute(nil) end
    wait = 0.5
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
    arrow.pointer:SetAlpha(0.3)
    arrow.lastText = nil
    arrow.info:SetText("No direction here")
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
  arrow.pointer:SetAlpha(1)
  -- Bearing like GetPlayerFacing: 0 is north, turning towards west.
  arrow.pointer:SetRotation(math.atan2(west, north) - facing)
  local text = string.format("%d yards", dist)
  -- Forever: the minimap says whether the node is above or below you.
  local live = ns.liveContinent == continent and ns.liveDots
  if live then
    for _, dot in ipairs(live) do
      if dot.level and (dot.x - target.x) ^ 2 + (dot.y - target.y) ^ 2 < 225 then
        text = text .. (dot.level == "above" and ", above you" or ", below you")
        break
      end
    end
  end
  if target.cave then text = text .. ", in a cave" end
  if route then text = text .. string.format("   stop %d of %d", route.index, #route.stops) end
  if text ~= arrow.lastText then
    arrow.lastText = text
    arrow.info:SetText(text)
  end
end)

function GatherLabels_ToggleRoute()
  if ns.RouteActive() then ns.StopRoute() else ns.StartRoute() end
end

function GatherLabels_SkipStop()
  ns.SkipRouteStop()
end

BINDING_NAME_GATHERLABELS_ROUTE = "Start / Stop farming route"
BINDING_NAME_GATHERLABELS_SKIP = "Skip to next route stop"
