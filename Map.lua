local _, ns = ...

-- World Map overlay: optional node pins and gathering route path.
-- Off by default (db.mapEnabled = false, db.mapRoute = false).
-- Nodes shown on the World Map follow the checkboxes in Herbs & Ore and
-- Fishing & Treasure, plus the red/grey skill filters in Settings (ns.IsDrawn).

local RING_TEX = ns.RING_TEX
local RING_COLORS = ns.RING_COLORS

local overlay, routeLayer
local hooked = false
local dirty = true
local cacheVersion = 0
local lastMapID, lastW, lastH, lastScale
local wait = 0

local pins, pinsUsed = {}, 0
local lines, linesUsed = {}, 0
local badges, badgesUsed = {}, 0

local FRAME_LEVEL_KEYS = { "PIN_FRAME_LEVEL_MAP_EXPLORATION", "PIN_FRAME_LEVEL_MAP_HIGHLIGHT", "PIN_FRAME_LEVEL_AREA_POI" }
local ColorName = ns.ColorName
local MapContinent = ns.MapContinent
local WorldToMap = ns.WorldToMap

local zoneSpots, zoneSpotsPool = {}, {}
local zoneSpotsCacheMap, zoneSpotsCacheCont, zoneSpotsCacheVer, zoneSpotsCacheFilterVer = nil, nil, -1, -1
local collectOut, collectMapID, collectCont, collectCount
local function CollectSpotVisitor(spot)
  local name = ns.ShownName(spot)
  if name then
    local mx, my = WorldToMap(collectCont, spot.x, spot.y, collectMapID)
    if mx then
      collectCount = collectCount + 1
      local entry = zoneSpotsPool[collectCount]
      if not entry then entry = {}; zoneSpotsPool[collectCount] = entry end
      entry.x, entry.y, entry.mx, entry.my, entry.name, entry.spot, entry.cave = spot.x, spot.y, mx, my, name, spot, spot.cave
      collectOut[collectCount] = entry
    end
  end
end
local statsMapID, statsCont, statsCount
local function StatsSpotVisitor(spot)
  if ns.ShownName(spot) and WorldToMap(statsCont, spot.x, spot.y, statsMapID) then
    statsCount = statsCount + 1
  end
end
local previewCache = { mapID = nil, version = -1, stops = nil }
local activeRouteCache = { mapID = nil, route = nil, stops = nil, version = -1, projected = nil }
local statsCache = { mapID = nil, cont = nil, spotsVer = -1, filterVer = -1, count = 0 }

local function MapFeatureEnabled()
  local db = ns.db
  return db ~= nil and (db.mapEnabled or (db.mapRoute and db.routeEnabled ~= false))
end

local function GetCanvas()
  if not WorldMapFrame then return nil end
  if WorldMapFrame.GetCanvas then
    local ok, c = pcall(WorldMapFrame.GetCanvas, WorldMapFrame)
    if ok and c then return c end
  end
  if WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child then
    return WorldMapFrame.ScrollContainer.Child
  end
  return WorldMapDetailFrame
end

local function GetCanvasScale()
  if WorldMapFrame then
    if WorldMapFrame.GetCanvasScale then
      local ok, s = pcall(WorldMapFrame.GetCanvasScale, WorldMapFrame)
      if ok and type(s) == "number" and s > 0 then return s end
    end
    if WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.GetCanvasScale then
      local ok, s = pcall(WorldMapFrame.ScrollContainer.GetCanvasScale, WorldMapFrame.ScrollContainer)
      if ok and type(s) == "number" and s > 0 then return s end
    end
  end
  return 1
end

local function IsZoneOrSubzone(mapID)
  if not mapID or not (C_Map and C_Map.GetMapInfo) then return false end
  local ok, info = pcall(C_Map.GetMapInfo, mapID)
  if not ok or not info or not info.mapType then return false end
  local zoneType = (Enum and Enum.UIMapType and Enum.UIMapType.Zone) or 3
  return info.mapType >= zoneType
end

local function CollectTrackedSpotsForMap(mapID, continent, out)
  local fv = ns.filterVersion or 0
  if out == zoneSpots and zoneSpotsCacheMap == mapID and zoneSpotsCacheCont == continent
      and zoneSpotsCacheVer == cacheVersion and zoneSpotsCacheFilterVer == fv then
    return zoneSpots
  end
  local db = ns.db
  if not db or not db.spots or not continent or not ns.ShownName or not db.spots[continent] then
    for i = 1, #out do out[i] = nil end
    return out
  end
  collectOut, collectMapID, collectCont, collectCount = out, mapID, continent, 0
  local bounds = ns.ZoneWorldBounds and ns.ZoneWorldBounds(mapID)
  ns.ForEachSpotInBounds(continent, bounds, CollectSpotVisitor)
  for i = collectCount + 1, #out do out[i] = nil end
  if out == zoneSpots then
    zoneSpotsCacheMap, zoneSpotsCacheCont, zoneSpotsCacheVer, zoneSpotsCacheFilterVer = mapID, continent, cacheVersion, fv
  end
  return out
end

---------------------------------------------------------------------------
-- Pooled pins, route lines and stop number badges
---------------------------------------------------------------------------

local function PinOnEnter(self)
  if not GameTooltip then return end
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  local playerContinent = ns.PlayerWorldPos and ns.PlayerWorldPos()
  ns.PopulateSpotTooltip(GameTooltip, self.spot, nil, self.name, {
    showClickHint = (playerContinent and playerContinent == self.continent) and true or false,
  })
end

local function PinOnLeave()
  if GameTooltip then GameTooltip:Hide() end
end

local function PinOnMouseUp(self, button)
  if button == "LeftButton" and ns.SetTarget then
    local playerContinent = ns.PlayerWorldPos and ns.PlayerWorldPos()
    if playerContinent and playerContinent == self.continent then
      ns.SetTarget(self.wx, self.wy, self.name, self.spot and self.spot.cave)
    end
  end
end

local function GetPin()
  pinsUsed = pinsUsed + 1
  local pin = pins[pinsUsed]
  if not pin then
    pin = CreateFrame("Frame", nil, overlay)
    pin:SetFrameLevel((overlay:GetFrameLevel() or 1) + 5)
    pin:EnableMouse(true)

    pin.bg = pin:CreateTexture(nil, "BACKGROUND")
    pin.bg:SetPoint("TOPLEFT", -1, 1)
    pin.bg:SetPoint("BOTTOMRIGHT", 1, -1)
    pin.bg:SetColorTexture(0, 0, 0, 0.65)

    pin.icon = pin:CreateTexture(nil, "ARTWORK")
    pin.icon:SetAllPoints()
    pin.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    pin.ring = pin:CreateTexture(nil, "ARTWORK")
    pin.ring:SetAllPoints()
    pin.ring:SetTexture(RING_TEX)
    pin.ring:Hide()

    pin.label = pin:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pin.label:SetPoint("LEFT", pin, "RIGHT", 3, 0)
    pin.label:SetShadowOffset(1, -1)
    pin.label:Hide()

    pin:SetScript("OnEnter", PinOnEnter)
    pin:SetScript("OnLeave", PinOnLeave)
    pin:SetScript("OnMouseUp", PinOnMouseUp)
    pins[pinsUsed] = pin
  end
  return pin
end

local function GetLine()
  linesUsed = linesUsed + 1
  local line = lines[linesUsed]
  if not line then
    line = routeLayer:CreateLine(nil, "ARTWORK")
    lines[linesUsed] = line
  end
  return line
end

local function GetBadge()
  badgesUsed = badgesUsed + 1
  local badge = badges[badgesUsed]
  if not badge then
    badge = CreateFrame("Frame", nil, overlay)
    badge:SetSize(18, 14)
    badge:SetFrameLevel((overlay:GetFrameLevel() or 1) + 8)
    badge:EnableMouse(false)

    badge.bg = badge:CreateTexture(nil, "BACKGROUND")
    badge.bg:SetAllPoints()
    badge.bg:SetColorTexture(0.05, 0.04, 0.03, 0.8)

    badge.text = badge:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    badge.text:SetPoint("CENTER", 0, 0)
    badge.text:SetShadowOffset(1, -1)
    badges[badgesUsed] = badge
  end
  return badge
end

local function HideAll()
  for i = 1, #pins do pins[i]:Hide() end
  for i = 1, #lines do lines[i]:Hide() end
  for i = 1, #badges do badges[i]:Hide() end
  pinsUsed, linesUsed, badgesUsed = 0, 0, 0
end

---------------------------------------------------------------------------
-- Drawing pins and route on the World Map
---------------------------------------------------------------------------

local function ResolveRouteStops(mapID, continent, spots)
  local db = ns.db
  if not db or not db.mapRoute or db.routeEnabled == false then return nil, false, nil end
  local perZone = db.routePerZone ~= false

  -- 1. Active farming route if it belongs to the continent/zone being viewed.
  local active = ns.CurrentRoute and ns.CurrentRoute()
  if active and active.continent == continent and active.stops and #active.stops >= 2
      and (not perZone or not active.mapID or active.mapID == mapID) then
    local ac = activeRouteCache
    local projected
    if ac.mapID == mapID and ac.route == active and ac.stops == active.stops and ac.version == cacheVersion and ac.projected then
      projected = ac.projected
    else
      projected = {}
      for i = 1, #active.stops do
        local s = active.stops[i]
        local mx, my = WorldToMap(continent, s.x, s.y, mapID)
        if mx and (not perZone or not ns.SpotInZone or ns.SpotInZone(continent, mapID, s.x, s.y, s.spot, true)) then
          projected[#projected + 1] = { x = s.x, y = s.y, mx = mx, my = my, name = s.name, origIndex = i }
        end
      end
      ac.mapID, ac.route, ac.stops, ac.version, ac.projected = mapID, active, active.stops, cacheVersion, projected
    end
    if #projected >= 2 then
      local activeIdx = nil
      for i = 1, #projected do
        if projected[i].origIndex == active.index then
          activeIdx = i
          break
        end
      end
      return projected, true, activeIdx
    end
  end

  -- 2. Optional preview route for any viewed zone even when stopped.
  if not db.mapRouteAlways or #spots < 2 or not ns.OrderStops then
    return nil, false, nil
  end
  if previewCache.mapID == mapID and previewCache.version == cacheVersion then
    return previewCache.stops, false, nil
  end
  local source = spots
  if perZone and ns.SpotInZone then
    source = {}
    for i = 1, #spots do
      local s = spots[i]
      if ns.SpotInZone(continent, mapID, s.x, s.y, s.spot, true) then
        source[#source + 1] = s
      end
    end
    if #source < 2 then
      previewCache.mapID = mapID
      previewCache.version = cacheVersion
      previewCache.stops = nil
      return nil, false, nil
    end
  end
  local start = source[1]
  local pc, px, py = ns.PlayerWorldPos and ns.PlayerWorldPos()
  if pc and pc == continent and px and py then
    start = { x = px, y = py }
  end
  local ordered = ns.OrderStops(source, start)
  previewCache.mapID = mapID
  previewCache.version = cacheVersion
  previewCache.stops = ordered
  return ordered, false, nil
end

local function Redraw()
  if not overlay or not overlay:IsShown() then return end
  local db = ns.db
  if not db or not MapFeatureEnabled() then
    HideAll()
    overlay:Hide()
    return
  end

  local mapID = WorldMapFrame and WorldMapFrame.GetMapID and WorldMapFrame:GetMapID()
  local w, h = overlay:GetWidth() or 0, overlay:GetHeight() or 0
  local scale = GetCanvasScale()
  if not dirty and mapID == lastMapID and w == lastW and h == lastH and scale == lastScale then
    return
  end
  dirty = false
  lastMapID, lastW, lastH, lastScale = mapID, w, h, scale

  pinsUsed, linesUsed, badgesUsed = 0, 0, 0
  if not mapID or w <= 0 or h <= 0 or not IsZoneOrSubzone(mapID) then
    HideAll()
    return
  end

  local continent = MapContinent(mapID)
  if not continent then
    HideAll()
    return
  end

  local spots = CollectTrackedSpotsForMap(mapID, continent, zoneSpots)
  local invScale = 1 / scale

  -- Draw node pins when enabled (dirty-checked per widget to minimize zoom/pan churn).
  if db.mapEnabled then
    local size = tonumber(db.mapIconSize) or 14
    local alpha = (tonumber(db.mapAlpha) or 90) / 100
    local useRings = db.mapRings and true or false
    local wantSize = useRings and math.max(size + 2, 14) or size
    local showLabels = db.mapLabels and true or false
    local roundIcons = db.roundIcons and true or false

    for i = 1, #spots do
      local s = spots[i]
      local pin = GetPin()
      pin.spot = s.spot
      pin.name = s.name
      pin.wx, pin.wy = s.x, s.y
      pin.continent = continent
      if pin._scale ~= invScale then
        pin._scale = invScale
        pin:SetScale(invScale)
      end
      if pin._size ~= wantSize then
        pin._size = wantSize
        pin:SetSize(wantSize, wantSize)
      end
      if pin._alpha ~= alpha then
        pin._alpha = alpha
        pin:SetAlpha(alpha)
      end
      local px, py = (s.mx * w) / invScale, -(s.my * h) / invScale
      if pin._px ~= px or pin._py ~= py then
        pin._px, pin._py = px, py
        pin:ClearAllPoints()
        pin:SetPoint("CENTER", overlay, "TOPLEFT", px, py)
      end

      if pin._useRings ~= useRings then
        pin._useRings = useRings
        pin.ring:SetShown(useRings)
        pin.bg:SetShown(not useRings)
        pin.icon:SetShown(not useRings)
      end
      if useRings then
        local cat = ns.Category(s.name) or (s.spot and s.spot.c) or "herb"
        if pin._ringCat ~= cat then
          pin._ringCat = cat
          local c = RING_COLORS[cat] or RING_COLORS.herb
          pin.ring:SetVertexColor(c[1], c[2], c[3], 1)
        end
      else
        ns.SetRound(pin, roundIcons)
        local tex = ns.Icon(s.name)
        if pin._tex ~= tex then
          pin._tex = tex
          pin.icon:SetTexture(tex)
        end
      end

      if showLabels then
        local lbl = ColorName(s.name)
        if s.cave then lbl = lbl .. " |cffc8a070(cave)|r" end
        if pin._text ~= lbl then
          pin._text = lbl
          pin.label:SetText(lbl)
        end
        if not pin._labelShown then
          pin._labelShown = true
          pin.label:Show()
        end
      elseif pin._labelShown ~= false then
        pin._labelShown = false
        pin.label:Hide()
      end
      if not pin:IsShown() then pin:Show() end
    end
  end

  -- Draw gathering route path when enabled.
  if db.mapRoute and db.routeEnabled ~= false then
    local routeStops, isActive, activeIdx = ResolveRouteStops(mapID, continent, spots)
    if routeStops and #routeStops >= 2 then
      local baseWidth = tonumber(db.mapRouteWidth) or 2
      local routeAlpha = (tonumber(db.mapRouteAlpha) or 75) / 100
      local n = #routeStops
      for i = 1, n do
        local a = routeStops[i]
        local nextIdx = (i < n) and (i + 1) or 1
        local b = routeStops[nextIdx]
        local line = GetLine()
        local isCurrentLeg = isActive and activeIdx and (nextIdx == activeIdx)
        local thick = (isCurrentLeg and (baseWidth * 1.4) or baseWidth) / scale
        if line._thick ~= thick then
          line._thick = thick
          line:SetThickness(thick)
        end
        local colKey = isActive and (isCurrentLeg and 2 or 1) or 0
        if line._colKey ~= colKey or line._rAlpha ~= routeAlpha then
          line._colKey, line._rAlpha = colKey, routeAlpha
          if isActive then
            line:SetColorTexture(1, isCurrentLeg and 0.9 or 0.78, isCurrentLeg and 0.15 or 0.1,
              isCurrentLeg and math.min(1, routeAlpha + 0.2) or (routeAlpha * 0.7))
          else
            line:SetColorTexture(0.35, 0.88, 0.95, routeAlpha * 0.85)
          end
        end
        local x1, y1, x2, y2 = a.mx * w, -a.my * h, b.mx * w, -b.my * h
        if line._x1 ~= x1 or line._y1 ~= y1 or line._x2 ~= x2 or line._y2 ~= y2 then
          line._x1, line._y1, line._x2, line._y2 = x1, y1, x2, y2
          line:SetStartPoint("TOPLEFT", routeLayer, x1, y1)
          line:SetEndPoint("TOPLEFT", routeLayer, x2, y2)
        end
        if not line:IsShown() then line:Show() end
      end

      if db.mapRouteNumbers then
        for i = 1, n do
          local s = routeStops[i]
          local badge = GetBadge()
          if badge._scale ~= invScale then
            badge._scale = invScale
            badge:SetScale(invScale)
          end
          local bx, by = (s.mx * w) / invScale + 4, -(s.my * h) / invScale + 4
          if badge._bx ~= bx or badge._by ~= by then
            badge._bx, badge._by = bx, by
            badge:ClearAllPoints()
            badge:SetPoint("BOTTOMLEFT", overlay, "TOPLEFT", bx, by)
          end
          local isNext = isActive and activeIdx == i
          local bText = isNext and ("|cffffd100" .. i .. "|r") or ("|cffffffff" .. i .. "|r")
          if badge._text ~= bText then
            badge._text = bText
            badge.text:SetText(bText)
            badge:SetWidth(math.max(16, (badge.text:GetStringWidth() or 8) + 8))
          end
          if not badge:IsShown() then badge:Show() end
        end
      end
    end
  end

  for i = pinsUsed + 1, #pins do
    local p = pins[i]
    if p:IsShown() then p:Hide() end
  end
  for i = linesUsed + 1, #lines do
    local l = lines[i]
    if l:IsShown() then l:Hide() end
  end
  for i = badgesUsed + 1, #badges do
    local b = badges[i]
    if b:IsShown() then b:Hide() end
  end
end

local function TargetFrameLevel(canvas)
  local base = (canvas:GetFrameLevel() or 1) + 10
  local mgr = WorldMapFrame and WorldMapFrame.pinFrameLevelsManager
  if mgr and mgr.GetValidFrameLevel then
    local best = base
    for i = 1, #FRAME_LEVEL_KEYS do
      local ok, lvl = pcall(mgr.GetValidFrameLevel, mgr, FRAME_LEVEL_KEYS[i])
      if ok and type(lvl) == "number" and lvl > best then best = lvl end
    end
    if best > base then
      local want = best + 25
      local okP, playerLvl = pcall(mgr.GetValidFrameLevel, mgr, "PIN_FRAME_LEVEL_PLAYER")
      if okP and type(playerLvl) == "number" and playerLvl > best + 10 then
        want = math.min(want, playerLvl - 10)
      end
      return want
    end
  end
  return math.max(base, 2200)
end

local function SyncFrameLevels()
  if not overlay then return end
  local canvas = GetCanvas()
  if not canvas then return end
  local lvl = TargetFrameLevel(canvas)
  overlay:SetFrameLevel(lvl)
  if routeLayer then routeLayer:SetFrameLevel(lvl + 2) end
  for i = 1, #pins do pins[i]:SetFrameLevel(lvl + 5) end
  for i = 1, #badges do badges[i]:SetFrameLevel(lvl + 8) end
end

local function EnsureOverlay()
  if overlay then return true end
  local canvas = GetCanvas()
  if not canvas then return false end
  overlay = CreateFrame("Frame", "GatherLabelsMapOverlay", canvas)
  overlay:SetAllPoints(canvas)
  overlay:EnableMouse(false)
  overlay:Hide()

  routeLayer = CreateFrame("Frame", nil, overlay)
  routeLayer:SetAllPoints(overlay)
  routeLayer:EnableMouse(false)
  SyncFrameLevels()

  overlay:SetScript("OnUpdate", function(_, elapsed)
    wait = wait + elapsed
    if wait < 0.08 then return end
    wait = 0
    Redraw()
  end)
  return true
end

local function SyncVisibility()
  if not WorldMapFrame then return end
  if not MapFeatureEnabled() then
    if overlay then
      HideAll()
      overlay:Hide()
    end
    return
  end
  if not EnsureOverlay() then return end
  SyncFrameLevels()
  if WorldMapFrame:IsShown() then
    overlay:Show()
    dirty = true
    Redraw()
  else
    overlay:Hide()
  end
end

local function EnsureHooks()
  if hooked or not WorldMapFrame then return end
  hooked = true
  WorldMapFrame:HookScript("OnShow", function()
    SyncVisibility()
  end)
  WorldMapFrame:HookScript("OnHide", function()
    if overlay then overlay:Hide() end
  end)
  if WorldMapFrame.OnMapChanged then
    hooksecurefunc(WorldMapFrame, "OnMapChanged", function()
      dirty = true
      if overlay and overlay:IsShown() then Redraw() end
    end)
  end
  if WorldMapFrame.SetMapID then
    hooksecurefunc(WorldMapFrame, "SetMapID", function()
      dirty = true
      if overlay and overlay:IsShown() then Redraw() end
    end)
  end
end

function ns.RefreshMap()
  cacheVersion = cacheVersion + 1
  dirty = true
  EnsureHooks()
  SyncVisibility()
end

-- Live summary for the Map settings tab (cached by mapID, continent, spotsVersion, filterVersion).
function ns.MapZoneStats()
  local mapID = ns.ZoneMap and ns.ZoneMap()
  local continent = ns.PlayerWorldPos and ns.PlayerWorldPos()
  if not continent and mapID then continent = MapContinent(mapID) end
  local tracked = 0
  if mapID and continent then
    local sv, fv = ns.spotsVersion or 0, ns.filterVersion or 0
    if statsCache.mapID == mapID and statsCache.cont == continent
        and statsCache.spotsVer == sv and statsCache.filterVer == fv then
      tracked = statsCache.count
    elseif zoneSpotsCacheMap == mapID and zoneSpotsCacheCont == continent
        and zoneSpotsCacheVer == cacheVersion and zoneSpotsCacheFilterVer == fv then
      tracked = #zoneSpots
      statsCache.mapID, statsCache.cont, statsCache.spotsVer, statsCache.filterVer, statsCache.count = mapID, continent, sv, fv, tracked
    else
      local db = ns.db
      if db and db.spots and db.spots[continent] and ns.ShownName then
        statsMapID, statsCont, statsCount = mapID, continent, 0
        local bounds = ns.ZoneWorldBounds and ns.ZoneWorldBounds(mapID)
        ns.ForEachSpotInBounds(continent, bounds, StatsSpotVisitor)
        tracked = statsCount
      end
      statsCache.mapID, statsCache.cont, statsCache.spotsVer, statsCache.filterVer, statsCache.count = mapID, continent, sv, fv, tracked
    end
  end
  local active = ns.CurrentRoute and ns.CurrentRoute()
  local routeStops = active and active.stops and #active.stops or 0
  return tracked, routeStops
end

local init = CreateFrame("Frame")
init:RegisterEvent("PLAYER_LOGIN")
init:RegisterEvent("ADDON_LOADED")
init:SetScript("OnEvent", function(_, event, arg1)
  if event == "PLAYER_LOGIN" or arg1 == "Blizzard_WorldMap" then
    EnsureHooks()
    SyncVisibility()
  end
end)
