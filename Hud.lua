local _, ns = ...

-- Transparent center-screen Farm HUD in Gather Labels' warm brass & gold style.
-- Click-through, rotates with player facing (up = straight ahead), clusters
-- nearby labels. A pure overlay: it draws our own saved spots, the dots our
-- own scanner reads (WoW Forever) and the farming route. It never moves,
-- hides or resizes the game's minimap, never changes the minimap rotation
-- setting and never moves other addons' minimap buttons.

local RING_TEX = "Interface\\AddOns\\GatherLabels\\Media\\Ring"
local GLOW_TEX = "Interface\\AddOns\\GatherLabels\\Media\\Glow"
local COVER_DIST_SQ = 225 -- 15 yards
local CARDINALS = {
  { label = "N", angle = 0, gold = true },
  { label = "W", angle = math.pi * 0.5 },
  { label = "S", angle = math.pi },
  { label = "E", angle = math.pi * 1.5 },
}

local hud, ringOuter, ringInner, playerArrow, rangeLabel
local cardinals = {}
local hudPins, pinsUsed = {}, 0
local hudLines, linesUsed = {}, 0
local inCombat = false
local dirty = true
local driverRunning = false
local wait = 0
local lastContinent, lastX, lastY, lastFacing, lastRouteIdx, lastLiveScans, lastRange

local function HideHud()
  if hud and hud:IsShown() then hud:Hide() end
end

local function EnsureHud()
  if hud then return hud end
  hud = CreateFrame("Frame", "GatherLabelsHud", UIParent)
  hud:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  hud:SetFrameStrata("LOW")
  hud:EnableMouse(false)
  hud:Hide()

  -- Outer antique-brass compass ring.
  ringOuter = hud:CreateTexture(nil, "BACKGROUND")
  ringOuter:SetAllPoints()
  ringOuter:SetTexture(RING_TEX)
  ringOuter:SetVertexColor(0.82, 0.66, 0.34, 0.42)

  -- Subtle inner half-range ring.
  ringInner = hud:CreateTexture(nil, "BACKGROUND")
  ringInner:SetPoint("CENTER")
  ringInner:SetTexture(RING_TEX)
  ringInner:SetVertexColor(0.72, 0.58, 0.30, 0.20)

  -- Warm gold player chevron at center (pointing up = ahead).
  playerArrow = hud:CreateTexture(nil, "OVERLAY")
  playerArrow:SetTexture("Interface\\Minimap\\MinimapArrow")
  playerArrow:SetSize(20, 20)
  playerArrow:SetPoint("CENTER")
  playerArrow:SetVertexColor(1, 0.86, 0.38, 0.85)

  -- Yardage marker positioned well below the cardinal ring so N/E/S/W never overlap it.
  rangeLabel = hud:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  rangeLabel:SetPoint("TOP", hud, "BOTTOM", 0, -24)
  rangeLabel:SetTextColor(0.78, 0.70, 0.52, 0.8)

  for i, c in ipairs(CARDINALS) do
    local fs = hud:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    local font, size = fs:GetFont()
    if font then fs:SetFont(font, (size or 10) + (c.gold and 2 or 0), "OUTLINE") end
    fs:SetText(c.label)
    if c.gold then
      fs:SetTextColor(1, 0.82, 0, 0.95)
    else
      fs:SetTextColor(0.76, 0.70, 0.56, 0.75)
    end
    cardinals[i] = fs
  end

  return hud
end

local function GetHudPin(i)
  local pin = hudPins[i]
  if pin then return pin end
  pin = CreateFrame("Frame", nil, hud)
  pin:EnableMouse(false)
  pin:SetFrameLevel(hud:GetFrameLevel() + 3)

  pin.icon = pin:CreateTexture(nil, "ARTWORK")
  pin.icon:SetAllPoints()
  pin.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

  pin.ring = pin:CreateTexture(nil, "ARTWORK", nil, 2)
  pin.ring:SetAllPoints()
  pin.ring:SetTexture(RING_TEX)
  pin.ring:Hide()

  -- Bright golden-yellow tracking dot for live spawned nodes (mirrors WoW's minimap dot).
  pin.liveGlow = pin:CreateTexture(nil, "OVERLAY", nil, 1)
  pin.liveGlow:SetTexture(GLOW_TEX)
  pin.liveGlow:SetBlendMode("ADD")
  pin.liveGlow:SetPoint("CENTER")
  pin.liveGlow:SetVertexColor(1, 0.92, 0.25, 0.9)
  pin.liveGlow:Hide()

  pin.liveDot = pin:CreateTexture(nil, "OVERLAY", nil, 2)
  pin.liveDot:SetTexture(GLOW_TEX)
  pin.liveDot:SetPoint("CENTER")
  pin.liveDot:SetVertexColor(1, 0.95, 0.20, 1)
  pin.liveDot:Hide()

  pin.caveBorder = pin:CreateTexture(nil, "BACKGROUND")
  pin.caveBorder:SetPoint("TOPLEFT", -2, 2)
  pin.caveBorder:SetPoint("BOTTOMRIGHT", 2, -2)
  pin.caveBorder:SetColorTexture(0.55, 0.35, 0.15, 0.9)
  pin.caveBorder:Hide()

  pin.label = pin:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  pin.label:SetPoint("TOP", pin, "BOTTOM", 0, -1)
  local font, size = pin.label:GetFont()
  if font then pin.label:SetFont(font, math.max(9, (size or 10) - 1), "OUTLINE") end

  pin.extraCount = 0
  hudPins[i] = pin
  return pin
end

local function GetHudLine()
  linesUsed = linesUsed + 1
  local line = hudLines[linesUsed]
  if not line then
    line = hud:CreateLine(nil, "ARTWORK")
    line:SetThickness(2)
    hudLines[linesUsed] = line
  end
  return line
end

local function ColorLabel(name, cave, extraName, extraCount)
  local function fmt(n)
    local _, have, color = ns.SkillInfo and ns.SkillInfo(n)
    local shown = ns.LabelName and ns.LabelName(n) or n
    return have and ("|cff" .. color .. shown .. "|r") or shown
  end
  local text = fmt(name)
  if extraCount and extraCount >= 2 then
    text = text .. " |cffcccccc+" .. extraCount .. "|r"
  elseif extraName and extraName ~= name then
    text = text .. " / " .. fmt(extraName)
  end
  if cave then text = text .. " |cffc8a070(c)|r" end
  return text
end

local livePositions = {}

local function PlacePin(sx, sy, name, spot, alpha, isLive, db)
  local iconBase = db.iconSize or 14
  local clusterSq = (math.max(iconBase, 16) + 4) ^ 2
  -- Cluster overlapping HUD pins so labels never pile on top of each other.
  for i = 1, pinsUsed do
    local p = hudPins[i]
    local dx, dy = sx - p._sx, sy - p._sy
    if dx * dx + dy * dy < clusterSq then
      if p._name ~= name and p._extraName ~= name then
        p.extraCount = p.extraCount + 1
        if not p._extraName then p._extraName = name end
        p._labelDirty = true
      end
      if isLive and not p._isLive then
        p._isLive = true
        p.liveGlow:Show()
        p.liveDot:Show()
        p:SetAlpha(1)
      end
      return
    end
  end

  pinsUsed = pinsUsed + 1
  local pin = GetHudPin(pinsUsed)
  pin._sx, pin._sy = sx, sy
  pin._name, pin._extraName, pin.extraCount = name, nil, 0
  pin._isLive = isLive and true or false
  pin._isCave = spot and spot.cave and true or false
  pin._labelDirty = true

  local ringMode = db.ringMode and true or false
  local sz = ringMode and math.max(iconBase + 4, 16) or iconBase
  if pin._size ~= sz then
    pin._size = sz
    pin:SetSize(sz, sz)
    pin.liveGlow:SetSize(sz * 0.95, sz * 0.95)
    pin.liveDot:SetSize(math.max(6, sz * 0.48), math.max(6, sz * 0.48))
  end
  pin:ClearAllPoints()
  pin:SetPoint("CENTER", hud, "CENTER", sx, sy)
  pin:SetAlpha(alpha)

  -- On the Farm HUD (no Blizzard Minimap underneath):
  --  * Live nodes show their icon + bright golden-yellow tracking dot (and ring if ringMode).
  --  * Saved spots in ringMode show the colored ring with a soft node icon inside so it's readable.
  local showRing = ringMode
  pin.ring:SetShown(showRing)
  if showRing then
    local cat = (spot and spot.c) or (ns.Category and ns.Category(name)) or "herb"
    local col = (ns.RING_COLORS and ns.RING_COLORS[cat]) or { 0.35, 0.95, 0.35 }
    pin.ring:SetVertexColor(col[1], col[2], col[3], 1)
  end

  local tex = ns.Icon and ns.Icon(name)
  if pin._tex ~= tex then
    pin._tex = tex
    pin.icon:SetTexture(tex)
  end
  pin.icon:ClearAllPoints()
  if showRing then
    local inset = math.max(3, math.floor(sz * 0.22))
    pin.icon:SetPoint("TOPLEFT", pin, "TOPLEFT", inset, -inset)
    pin.icon:SetPoint("BOTTOMRIGHT", pin, "BOTTOMRIGHT", -inset, inset)
    pin.icon:SetAlpha(isLive and 0.95 or 0.7)
  else
    pin.icon:SetAllPoints()
    pin.icon:SetAlpha(1)
  end
  pin.icon:Show()

  pin.liveGlow:SetShown(isLive and true or false)
  pin.liveDot:SetShown(isLive and true or false)
  ns.SetRound(pin, db.roundIcons, 0.9)
  pin.caveBorder:SetShown((not showRing) and pin._isCave)
  pin.label:SetShown(db.hudLabels and true or false)
  pin:Show()
end

local function DrawHud(continent, px, py, facing)
  local db = ns.db
  if not db or not hud then return end
  local diameter = db.hudSize or 260
  local half = diameter * 0.5
  local seamless = db.hudSeamless and true or false
  if playerArrow then playerArrow:SetShown(not seamless) end
  local range = db.hudRange or 160
  local pixelsPerYard = half / range
  local edge = half - 6
  local edgeSq = edge * edge

  if hud._diameter ~= diameter then
    hud._diameter = diameter
    hud:SetSize(diameter, diameter)
    ringInner:SetSize(diameter * 0.5, diameter * 0.5)
  end
  hud:SetAlpha((db.hudAlpha or 75) / 100)

  local showCompass = (not seamless) and (db.hudCompass ~= false)
  ringOuter:SetShown(showCompass)
  ringInner:SetShown(showCompass)
  rangeLabel:SetShown(showCompass)
  if showCompass then
    rangeLabel:SetText(math.floor(range + 0.5) .. " yd")
    local cr = half + 9
    for i, c in ipairs(CARDINALS) do
      local fs = cardinals[i]
      local rel = c.angle - facing
      local cx = -math.sin(rel) * cr
      local cy = math.cos(rel) * cr
      fs:ClearAllPoints()
      fs:SetPoint("CENTER", hud, "CENTER", cx, cy)
      fs:Show()
    end
  else
    for i = 1, #cardinals do cardinals[i]:Hide() end
  end

  -- Route legs clipped to the HUD circle.
  linesUsed = 0
  local route = db.hudRoute and ns.CurrentRoute and ns.CurrentRoute()
  if route and route.continent == continent and route.stops and #route.stops >= 2 and ns.ClipSegment then
    local n = #route.stops
    for i = 1, n do
      local a, b = route.stops[i], route.stops[i % n + 1]
      local x1, y1 = ns.ProjectWorldDelta(a.x - px, py - a.y, facing, pixelsPerYard)
      local x2, y2 = ns.ProjectWorldDelta(b.x - px, py - b.y, facing, pixelsPerYard)
      local cx1, cy1, cx2, cy2 = ns.ClipSegment(x1, y1, x2, y2, half - 3, false)
      if cx1 then
        local line = GetHudLine()
        local current = (i % n + 1) == route.index
        if current then
          line:SetColorTexture(1, 0.82, 0, 0.9)
        else
          line:SetColorTexture(0.86, 0.68, 0.30, 0.38)
        end
        line:SetStartPoint("CENTER", hud, cx1, cy1)
        line:SetEndPoint("CENTER", hud, cx2, cy2)
        line:Show()
      end
    end
  end
  for i = linesUsed + 1, #hudLines do hudLines[i]:Hide() end

  -- Pins: live dots first (with bright yellow tracking dot), then saved spots.
  pinsUsed = 0
  local liveCount = 0
  local live = ns.liveContinent == continent and ns.liveDots or nil
  local hasLive = live ~= nil and #live > 0
  if hasLive then
    for i = 1, #live do
      local dot = live[i]
      if ns.IsDrawn and ns.IsDrawn(dot.name) then
        local sx, sy = ns.ProjectWorldDelta(dot.x - px, py - dot.y, facing, pixelsPerYard)
        if sx * sx + sy * sy <= edgeSq then
          liveCount = liveCount + 1
          local lp = livePositions[liveCount]
          if not lp then lp = {}; livePositions[liveCount] = lp end
          lp.x, lp.y = dot.x, dot.y
          PlacePin(sx, sy, dot.name, dot.spot, 1, true, db)
        end
      end
    end
  end

  local cells = db.spots and db.spots[continent]
  if cells and (not hasLive or db.showSaved) then
    local alpha = hasLive and 0.55 or 0.95
    local cell = ns.CELL
    local minCX, maxCX = math.floor((px - range) / cell), math.floor((px + range) / cell)
    local minCY, maxCY = math.floor((py - range) / cell), math.floor((py + range) / cell)
    for cx = minCX, maxCX do
      for cy = minCY, maxCY do
        local list = cells[cx .. ":" .. cy]
        if list then
          for k = 1, #list do
            local spot = list[k]
            local name = ns.ShownName and ns.ShownName(spot)
            if name then
              local covered = false
              for m = 1, liveCount do
                local dx, dy = livePositions[m].x - spot.x, livePositions[m].y - spot.y
                if dx * dx + dy * dy < COVER_DIST_SQ then covered = true; break end
              end
              if not covered then
                local sx, sy = ns.ProjectWorldDelta(spot.x - px, py - spot.y, facing, pixelsPerYard)
                if sx * sx + sy * sy <= edgeSq then
                  PlacePin(sx, sy, name, spot, alpha, false, db)
                end
              end
            end
          end
        end
      end
    end
  end

  if db.hudLabels then
    for i = 1, pinsUsed do
      local pin = hudPins[i]
      if pin._labelDirty then
        pin._labelDirty = false
        local text = ColorLabel(pin._name, pin._isCave, pin._extraName, pin.extraCount)
        if pin._text ~= text then
          pin._text = text
          pin.label:SetText(text)
        end
      end
    end
  end
  for i = pinsUsed + 1, #hudPins do hudPins[i]:Hide() end
end

local driver = CreateFrame("Frame")

local function OnUpdate(_, elapsed)
  wait = wait - elapsed
  if wait > 0 then return end
  wait = 0.05
  local db = ns.db
  if not db or not db.hudEnabled or (db.hudCombat and inCombat) then
    HideHud()
    return
  end
  local continent, px, py = ns.PlayerWorldPos()
  local facing = GetPlayerFacing and GetPlayerFacing()
  if not continent or not facing then
    HideHud()
    return
  end
  EnsureHud()
  if not hud:IsShown() then hud:Show(); dirty = true end
  local activeRoute = ns.CurrentRoute and ns.CurrentRoute()
  local rIdx = activeRoute and activeRoute.index or 0
  local scans = ns.liveScans or 0
  local curRange = db.hudRange or 160
  if not dirty and continent == lastContinent and facing == lastFacing and rIdx == lastRouteIdx
      and scans == lastLiveScans and curRange == lastRange
      and lastX and ((px - lastX) ^ 2 + (py - lastY) ^ 2 < 0.09) then
    return
  end
  dirty = false
  lastContinent, lastX, lastY, lastFacing, lastRouteIdx, lastLiveScans, lastRange = continent, px, py, facing, rIdx, scans, curRange
  DrawHud(continent, px, py, facing)
end

local function SyncDriver()
  local db = ns.db
  if db and db.hudEnabled then
    EnsureHud()
    dirty = true
    wait = 0
    if not driverRunning then
      driverRunning = true
      driver:SetScript("OnUpdate", OnUpdate)
    end
  else
    if driverRunning then
      driverRunning = false
      driver:SetScript("OnUpdate", nil)
    end
    HideHud()
  end
end

function ns.RefreshHud()
  dirty = true
  wait = 0
  SyncDriver()
end

function ns.ToggleHud()
  if not ns.db then return end
  ns.Set("hudEnabled", not ns.db.hudEnabled)
  ns.Print("Farm HUD " .. (ns.db.hudEnabled and "on." or "off."))
end

function GatherLabels_ToggleHud()
  ns.ToggleHud()
end

BINDING_NAME_GATHERLABELS_HUD = "Toggle Farm HUD"

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_REGEN_DISABLED" then
    inCombat = true
    if ns.db and ns.db.hudCombat then HideHud() end
  elseif event == "PLAYER_REGEN_ENABLED" then
    inCombat = false
    dirty = true
    wait = 0
  elseif event == "PLAYER_LOGIN" then
    inCombat = InCombatLockdown and InCombatLockdown() == true or false
    SyncDriver()
  end
end)
