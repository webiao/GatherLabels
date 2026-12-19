local _, ns = ...

-- Transparent center-screen Farm HUD in Gather Labels' warm brass & gold style.
-- Click-through, rotates with player facing (up = straight ahead), clusters
-- nearby labels. Pure overlay by default (draws saved spots, scanner dots and
-- route without touching the minimap). Opt-in `hudLiveDots` (off by default)
-- mounts a transparent, click-through Minimap under the HUD so Blizzard's live
-- Find Herbs/Ore/Treasure tracking dots show through, parking addon minimap
-- buttons in a corner box and restoring everything when turned off or on logout.

local RING_TEX = ns.RING_TEX
local GLOW_TEX = ns.GLOW_TEX
local COVER_DIST_SQ = ns.COVER_DIST_SQ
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
local hudClusterCells, hudClusterKeys, hudClusterKeyCount = {}, {}, 0
local inCombat = false
local dirty = true
local driverRunning = false
local wait = 0
local lastContinent, lastX, lastY, lastFacing, lastRouteIdx, lastLiveScans, lastRange
local lastCompassShown, lastCompassFacing, lastCompassDiameter, lastHudAlpha
local lastShownPins, lastHiddenInRange = 0, 0
local lastHudReason = "off"
local savedMinimap, minimapDummy, iconBox, pendingRestore = nil, nil, nil, false
local ColorName = ns.ColorName
local ProjectDeltaCS = ns.ProjectWorldDeltaCS

local BLIZZ_MINIMAP_IGNORE = {
  MinimapBackdrop = true, MinimapBorder = true, MinimapBorderTop = true,
  MinimapNorthTag = true, MinimapZoomIn = true, MinimapZoomOut = true,
  MiniMapWorldMapButton = true, MiniMapTracking = true, MiniMapTrackingButton = true,
  MiniMapMailFrame = true, MiniMapLFGFrame = true, MiniMapBattlefieldFrame = true,
  GameTimeFrame = true, TimeManagerClockButton = true, MinimapZoneTextButton = true,
  MinimapToggleButton = true, MinimapCompassTexture = true, MinimapPing = true,
  FeedbackUIButton = true, HelpOpenWebTicketButton = true, QueueStatusMinimapButton = true,
}

local BOX_COLS, BOX_CELL, BOX_GAP, BOX_PAD = 4, 32, 4, 8

local BLOB_CONTROLS = {
  { "SetQuestBlobRingAlpha", 1 },
  { "SetQuestBlobInsideAlpha", 0.25 },
  { "SetQuestBlobOutsideAlpha", 0.25 },
  { "SetQuestBlobRingScalar", 1 },
  { "SetArchBlobRingAlpha", 1 },
  { "SetArchBlobInsideAlpha", 0.25 },
  { "SetArchBlobOutsideAlpha", 0.25 },
  { "SetArchBlobRingScalar", 1 },
  { "SetTaskBlobRingAlpha", 1 },
  { "SetTaskBlobInsideAlpha", 0.25 },
  { "SetTaskBlobOutsideAlpha", 0.25 },
  { "SetTaskBlobRingScalar", 1 },
}

function ns.HudMinimapMounted()
  return savedMinimap ~= nil
end

function ns.HudStats()
  return lastShownPins, lastHiddenInRange, lastHudReason, (hud and hud:IsShown()) and true or false, savedMinimap ~= nil
end

local function CanTouchMinimap()
  if not Minimap then return false end
  if InCombatLockdown and InCombatLockdown() and Minimap.IsProtected and Minimap:IsProtected() then
    return false
  end
  if EditModeManagerFrame and EditModeManagerFrame.IsEditModeActive then
    local ok, active = pcall(EditModeManagerFrame.IsEditModeActive, EditModeManagerFrame)
    if not ok or active then return false end
  end
  return true
end

local function IsSafeFrame(f)
  if type(f) ~= "table" then return false end
  if f.IsForbidden then
    local ok, forb = pcall(f.IsForbidden, f)
    if not ok or forb then return false end
  end
  if f.IsProtected then
    local ok, prot = pcall(f.IsProtected, f)
    if not ok or prot then return false end
  end
  return true
end

local function FrameName(f)
  if f and f.GetName then
    local ok, name = pcall(f.GetName, f)
    if ok and type(name) == "string" then return name end
  end
  return ""
end

local function HasVisibleArt(f)
  if f.GetRegions then
    local okR, regions = pcall(function() return { f:GetRegions() } end)
    if okR and regions then
      for i = 1, #regions do
        local r = regions[i]
        if r and r.IsShown and r:IsShown() then
          local okA, a = pcall(r.GetAlpha, r)
          if not okA or (type(a) == "number" and a > 0.05) then
            if r.GetTexture then
              local okT, tex = pcall(r.GetTexture, r)
              if okT and tex ~= nil and tex ~= "" then return true end
            elseif r.GetText then
              local okT, txt = pcall(r.GetText, r)
              if okT and type(txt) == "string" and txt ~= "" then return true end
            else
              return true
            end
          end
        end
      end
    end
  end
  if f.GetChildren then
    local okC, kids = pcall(function() return { f:GetChildren() } end)
    if okC and kids then
      for i = 1, #kids do
        local c = kids[i]
        if IsSafeFrame(c) and c.IsShown and c:IsShown() and HasVisibleArt(c) then
          return true
        end
      end
    end
  end
  return false
end

local function IsAddonMinimapButton(f)
  if not f or f == Minimap or f == hud or f == minimapDummy or f == iconBox
      or f == MinimapCluster or f == MinimapBackdrop or f._glMinimapChild then
    return false
  end
  if not IsSafeFrame(f) then return false end
  local okShown, shown = pcall(f.IsShown, f)
  if not okShown or not shown then return false end
  if f.GetAlpha then
    local okA, a = pcall(f.GetAlpha, f)
    if okA and type(a) == "number" and a <= 0.05 then return false end
  end
  local name = FrameName(f)
  if name ~= "" and BLIZZ_MINIMAP_IGNORE[name] then return false end
  local okType, objType = pcall(f.GetObjectType, f)
  local isBtn = okType and objType == "Button"
  if not isBtn then
    local okMouse, mouse = pcall(f.IsMouseEnabled, f)
    if not (okMouse and mouse) then return false end
  end
  if f.GetSize then
    local okSz, w, h = pcall(f.GetSize, f)
    if okSz and type(w) == "number" and type(h) == "number" then
      if w < 14 or h < 14 or w > 68 or h > 68 then return false end
    end
  end
  return HasVisibleArt(f)
end

local function CapturePoints(f)
  if not (f.GetNumPoints and f.GetPoint) then return nil, false end
  local okN, n = pcall(f.GetNumPoints, f)
  n = (okN and type(n) == "number") and n or 0
  local pts, usesMinimap = {}, false
  for p = 1, n do
    local okP, a, b, c, d, e = pcall(f.GetPoint, f, p)
    if okP then
      pts[p] = { a, b, c, d, e }
      if b == Minimap then usesMinimap = true end
    end
  end
  if #pts ~= n then return nil, false end
  return pts, usesMinimap
end

local function EnsureIconBox(parent)
  if iconBox then return iconBox end
  local ok, box = pcall(CreateFrame, "Frame", "GatherLabelsMinimapBox", parent or UIParent, "BackdropTemplate")
  if not ok or not box then box = CreateFrame("Frame", "GatherLabelsMinimapBox", parent or UIParent) end
  box:SetFrameStrata("MEDIUM")
  box:EnableMouse(true)
  if ns.Skin and ns.Skin.Plate then
    ns.Skin.Plate(box)
  else
    local bg = box:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.06, 0.045, 0.03, 0.9)
  end
  box:Hide()
  iconBox = box
  return box
end

local function ParkMinimapButtons(dummy, movedList, hiddenList)
  local seen = {}
  local buttons = {}
  local others = {}

  local function Inspect(f, isDirectChild)
    if not f or seen[f] or f == Minimap or f == hud or f == dummy or f == iconBox
        or f == MinimapCluster or f == MinimapBackdrop or f._glMinimapChild then
      return
    end
    seen[f] = true
    if not IsSafeFrame(f) then return end
    local pts, usesMinimap = CapturePoints(f)
    if not isDirectChild and not usesMinimap then return end
    if IsAddonMinimapButton(f) then
      buttons[#buttons + 1] = { frame = f, points = pts, direct = isDirectChild, name = FrameName(f) }
    else
      others[#others + 1] = { frame = f, points = pts, direct = isDirectChild, usesMinimap = usesMinimap }
    end
  end

  local directParents = { Minimap, MinimapBackdrop }
  for pIdx = 1, #directParents do
    local pFrame = directParents[pIdx]
    if pFrame and pFrame.GetChildren then
      local okKids, kids = pcall(function() return { pFrame:GetChildren() } end)
      if okKids and kids then
        for i = 1, #kids do Inspect(kids[i], true) end
      end
    end
  end
  local containers = { MinimapCluster, UIParent }
  for cIdx = 1, #containers do
    local container = containers[cIdx]
    if container and container.GetChildren then
      local okKids, kids = pcall(function() return { container:GetChildren() } end)
      if okKids and kids then
        for i = 1, #kids do Inspect(kids[i], false) end
      end
    end
  end

  if MinimapBackdrop and IsSafeFrame(MinimapBackdrop) then
    local okS, shown = pcall(MinimapBackdrop.IsShown, MinimapBackdrop)
    if okS and shown and pcall(MinimapBackdrop.Hide, MinimapBackdrop) then
      hiddenList[#hiddenList + 1] = MinimapBackdrop
    end
  end

  if #buttons > 0 then
    table.sort(buttons, function(a, b)
      if a.name == "GatherLabelsMinimapButton" then return true end
      if b.name == "GatherLabelsMinimapButton" then return false end
      return a.name < b.name
    end)
    local box = EnsureIconBox(UIParent)
    local cols = math.min(#buttons, BOX_COLS)
    local rows = math.ceil(#buttons / BOX_COLS)
    box:SetSize(
      BOX_PAD * 2 + cols * BOX_CELL + math.max(0, cols - 1) * BOX_GAP,
      BOX_PAD * 2 + rows * BOX_CELL + math.max(0, rows - 1) * BOX_GAP
    )
    box:ClearAllPoints()
    box:SetPoint("TOPRIGHT", dummy, "TOPRIGHT", 6, 4)
    box:Show()
    local btnLevel = (box.GetFrameLevel and box:GetFrameLevel() or 10) + 5
    for idx = 1, #buttons do
      local b = buttons[idx]
      local f = b.frame
      local origParent = f.GetParent and f:GetParent() or nil
      local origLevel = f.GetFrameLevel and f:GetFrameLevel() or nil
      local origScale = f.GetScale and f:GetScale() or nil
      local fitScale = origScale
      if f.GetSize then
        local okSz, bw, bh = pcall(f.GetSize, f)
        if okSz and type(bw) == "number" and type(bh) == "number" then
          local big = math.max(bw, bh)
          if big > 34 then fitScale = BOX_CELL / big end
        end
      end
      local col = (idx - 1) % BOX_COLS
      local row = math.floor((idx - 1) / BOX_COLS)
      local cx = BOX_PAD + col * (BOX_CELL + BOX_GAP) + BOX_CELL * 0.5
      local cy = -(BOX_PAD + row * (BOX_CELL + BOX_GAP) + BOX_CELL * 0.5)
      local sMul = fitScale or 1
      local ok = pcall(function()
        if f.SetParent then f:SetParent(box) end
        if f.SetFrameLevel then f:SetFrameLevel(btnLevel) end
        if fitScale and fitScale ~= origScale and f.SetScale then f:SetScale(fitScale) end
        f:ClearAllPoints()
        f:SetPoint("CENTER", box, "TOPLEFT", cx / sMul, cy / sMul)
      end)
      if ok then
        movedList[#movedList + 1] = {
          frame = f,
          parent = origParent,
          level = origLevel,
          scale = (fitScale ~= origScale) and origScale or nil,
          points = b.points,
        }
      end
    end
  elseif iconBox then
    iconBox:Hide()
  end

  for i = 1, #others do
    local o = others[i]
    local f = o.frame
    local origParent = o.direct and (f.GetParent and f:GetParent()) or nil
    local ok = pcall(function()
      if o.direct and f.SetParent then f:SetParent(dummy) end
      if o.usesMinimap and o.points then
        f:ClearAllPoints()
        for p = 1, #o.points do
          local pt = o.points[p]
          f:SetPoint(pt[1], pt[2] == Minimap and dummy or pt[2], pt[3], pt[4], pt[5])
        end
      end
    end)
    if ok then
      movedList[#movedList + 1] = {
        frame = f,
        parent = origParent,
        points = o.usesMinimap and o.points or nil,
      }
    end
  end
end

local function ApplyMinimapBlobs(suppress)
  if not Minimap then return end
  if savedMinimap and savedMinimap.blobsSuppressed == suppress then return end
  for i = 1, #BLOB_CONTROLS do
    local fn, defVal = BLOB_CONTROLS[i][1], BLOB_CONTROLS[i][2]
    if Minimap[fn] then pcall(Minimap[fn], Minimap, suppress and 0 or defVal) end
  end
  if savedMinimap then savedMinimap.blobsSuppressed = suppress end
end

local function ApplyMinimapArrow(seamless)
  if not Minimap then return end
  if savedMinimap and savedMinimap.arrowHidden == seamless then return end
  if Minimap.SetPlayerTexture then
    pcall(Minimap.SetPlayerTexture, Minimap, seamless and "" or "Interface\\Minimap\\MinimapArrow")
  end
  if savedMinimap then savedMinimap.arrowHidden = seamless end
end

local function MountMinimap(diameter)
  if not CanTouchMinimap() or not hud then return false end
  if not savedMinimap then
    local pts = {}
    if Minimap.GetNumPoints and Minimap.GetPoint then
      for i = 1, Minimap:GetNumPoints() do
        local a, b, c, d, e = Minimap:GetPoint(i)
        pts[i] = { a, b, c, d, e }
      end
    end
    local w, h = 140, 140
    if Minimap.GetSize then
      local mw, mh = Minimap:GetSize()
      if type(mw) == "number" and mw > 0 then w = mw end
      if type(mh) == "number" and mh > 0 then h = mh end
    end
    local origScale = (Minimap.GetScale and Minimap:GetScale()) or 1

    if not minimapDummy then
      minimapDummy = CreateFrame("Frame", "GatherLabelsMinimapDummy", Minimap:GetParent() or UIParent)
      minimapDummy:EnableMouse(false)
    end
    minimapDummy:SetParent(Minimap:GetParent() or UIParent)
    if Minimap.GetFrameStrata and minimapDummy.SetFrameStrata then
      pcall(minimapDummy.SetFrameStrata, minimapDummy, Minimap:GetFrameStrata())
    end
    if Minimap.GetFrameLevel and minimapDummy.SetFrameLevel then
      pcall(minimapDummy.SetFrameLevel, minimapDummy, Minimap:GetFrameLevel())
    end
    minimapDummy:SetSize(w, h)
    minimapDummy:SetScale(origScale)
    minimapDummy:ClearAllPoints()
    for i = 1, #pts do
      local pt = pts[i]
      pcall(minimapDummy.SetPoint, minimapDummy, pt[1], pt[2], pt[3], pt[4], pt[5])
    end
    minimapDummy:Show()

    local moved, hidden = {}, {}
    ParkMinimapButtons(minimapDummy, moved, hidden)

    savedMinimap = {
      points = pts,
      width = w,
      height = h,
      scale = origScale,
      alpha = (Minimap.GetAlpha and Minimap:GetAlpha()) or 1,
      mouse = Minimap.IsMouseEnabled and Minimap:IsMouseEnabled(),
      wheel = Minimap.IsMouseWheelEnabled and Minimap:IsMouseWheelEnabled(),
      rotate = GetCVar and GetCVar("rotateMinimap"),
      moved = moved,
      hidden = hidden,
    }
    if Minimap.SetAlpha then pcall(Minimap.SetAlpha, Minimap, 0) end
    if Minimap.EnableMouse then pcall(Minimap.EnableMouse, Minimap, false) end
    if Minimap.EnableMouseWheel then pcall(Minimap.EnableMouseWheel, Minimap, false) end
    if savedMinimap.rotate ~= "1" and SetCVar then
      pcall(SetCVar, "rotateMinimap", "1")
      if Minimap_UpdateRotationSetting then pcall(Minimap_UpdateRotationSetting) end
    end
    ApplyMinimapBlobs(true)
    if ns.RefreshPins then ns.RefreshPins() end
  end
  if Minimap.GetAlpha and Minimap:GetAlpha() ~= 0 and Minimap.SetAlpha then
    pcall(Minimap.SetAlpha, Minimap, 0)
  end
  if savedMinimap.appliedSize ~= diameter then
    savedMinimap.appliedSize = diameter
    if Minimap.Hide then pcall(Minimap.Hide, Minimap) end
    if Minimap.SetScale then pcall(Minimap.SetScale, Minimap, 1) end
    if Minimap.SetSize then pcall(Minimap.SetSize, Minimap, diameter, diameter) end
    if Minimap.ClearAllPoints and Minimap.SetPoint then
      pcall(Minimap.ClearAllPoints, Minimap)
      pcall(Minimap.SetPoint, Minimap, "CENTER", hud, "CENTER", 0, 0)
    end
    if Minimap.SetAlpha then pcall(Minimap.SetAlpha, Minimap, 0) end
    if Minimap.Show then pcall(Minimap.Show, Minimap) end
  end
  if playerArrow and playerArrow:IsShown() then playerArrow:Hide() end
  return true
end

local function RestoreMinimap()
  if not savedMinimap then return end
  if not CanTouchMinimap() then
    pendingRestore = true
    return
  end
  local s = savedMinimap
  ApplyMinimapBlobs(false)
  ApplyMinimapArrow(false)
  savedMinimap = nil
  pendingRestore = false
  if Minimap.Hide then pcall(Minimap.Hide, Minimap) end
  if Minimap.SetScale then pcall(Minimap.SetScale, Minimap, s.scale or 1) end
  if Minimap.SetSize then pcall(Minimap.SetSize, Minimap, s.width or 140, s.height or 140) end
  if Minimap.ClearAllPoints and Minimap.SetPoint and s.points and #s.points > 0 then
    pcall(Minimap.ClearAllPoints, Minimap)
    for i = 1, #s.points do
      local pt = s.points[i]
      pcall(Minimap.SetPoint, Minimap, pt[1], pt[2], pt[3], pt[4], pt[5])
    end
  end
  if Minimap.SetAlpha then pcall(Minimap.SetAlpha, Minimap, s.alpha or 1) end
  if Minimap.Show then pcall(Minimap.Show, Minimap) end
  if Minimap.EnableMouse then pcall(Minimap.EnableMouse, Minimap, s.mouse ~= false) end
  if Minimap.EnableMouseWheel then pcall(Minimap.EnableMouseWheel, Minimap, s.wheel and true or false) end
  if s.rotate ~= nil and SetCVar and GetCVar and GetCVar("rotateMinimap") ~= s.rotate then
    pcall(SetCVar, "rotateMinimap", s.rotate)
    if Minimap_UpdateRotationSetting then pcall(Minimap_UpdateRotationSetting) end
  end
  if s.moved then
    for i = 1, #s.moved do
      local m = s.moved[i]
      pcall(function()
        if m.parent and m.frame.SetParent then m.frame:SetParent(m.parent) end
        if m.scale and m.frame.SetScale then m.frame:SetScale(m.scale) end
        if m.level and m.frame.SetFrameLevel then m.frame:SetFrameLevel(m.level) end
        if m.points then
          m.frame:ClearAllPoints()
          for p = 1, #m.points do
            local pt = m.points[p]
            m.frame:SetPoint(pt[1], pt[2], pt[3], pt[4], pt[5])
          end
        end
      end)
    end
  end
  if s.hidden then
    for i = 1, #s.hidden do
      pcall(s.hidden[i].Show, s.hidden[i])
    end
  end
  if iconBox then iconBox:Hide() end
  if minimapDummy then minimapDummy:Hide() end
  if hud then hud._seamless = nil end
  if playerArrow then playerArrow:SetShown(not (ns.db and ns.db.hudSeamless)) end
  if ns.RefreshPins then ns.RefreshPins() end
  if ns.RefreshMinimapButton then ns.RefreshMinimapButton() end
end

local function HideHud(reason)
  RestoreMinimap()
  lastShownPins, lastHiddenInRange = 0, 0
  lastHudReason = reason or "off"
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
  local text = ColorName(name)
  if extraCount and extraCount >= 2 then
    text = text .. " |cffcccccc+" .. extraCount .. "|r"
  elseif extraName and extraName ~= name then
    text = text .. " / " .. ColorName(extraName)
  end
  if cave then text = text .. " |cffc8a070(c)|r" end
  return text
end

local livePositions = {}

local function PlacePin(sx, sy, name, spot, alpha, isLive, db, spacing, clusterSq)
  local gx, gy = math.floor(sx / spacing), math.floor(sy / spacing)
  local hitPin
  for dx = -1, 1 do
    for dy = -1, 1 do
      local key = (gx + dx + 2048) * 4096 + (gy + dy + 2048)
      local bucket = hudClusterCells[key]
      if bucket then
        for m = 1, #bucket do
          local p = bucket[m]
          local dsx, dsy = sx - p._sx, sy - p._sy
          if dsx * dsx + dsy * dsy < clusterSq then
            hitPin = p
            break
          end
        end
      end
      if hitPin then break end
    end
    if hitPin then break end
  end
  if hitPin then
    if hitPin._name ~= name and hitPin._extraName ~= name then
      if not hitPin._extraName then
        hitPin._extraName = name
        hitPin.extraCount = hitPin.extraCount + 1
        hitPin._labelDirty = true
      else
        local set = hitPin._extraSet
        if not set then
          set = {}
          hitPin._extraSet = set
        end
        if not set[name] then
          set[name] = true
          hitPin.extraCount = hitPin.extraCount + 1
          hitPin._labelDirty = true
        end
      end
    end
    if isLive and not hitPin._isLive then
      hitPin._isLive = true
      hitPin.liveGlow:Show()
      hitPin.liveDot:Show()
      if hitPin._alpha ~= 1 then
        hitPin._alpha = 1
        hitPin:SetAlpha(1)
      end
    end
    return
  end

  pinsUsed = pinsUsed + 1
  local pin = GetHudPin(pinsUsed)
  pin._sx, pin._sy = sx, sy
  pin._name, pin._extraName, pin.extraCount = name, nil, 0
  if pin._extraSet then wipe(pin._extraSet) end
  pin._isCave = spot and spot.cave and true or false
  pin._labelDirty = true

  local key = (gx + 2048) * 4096 + (gy + 2048)
  local bucket = hudClusterCells[key]
  if not bucket then
    bucket = {}
    hudClusterCells[key] = bucket
  end
  if #bucket == 0 then
    hudClusterKeyCount = hudClusterKeyCount + 1
    hudClusterKeys[hudClusterKeyCount] = key
  end
  bucket[#bucket + 1] = pin

  local iconBase = db.iconSize or 14
  local ringMode = db.ringMode and true or false
  local sz = ringMode and math.max(iconBase + 4, 16) or iconBase
  if pin._size ~= sz then
    pin._size = sz
    pin:SetSize(sz, sz)
    pin.liveGlow:SetSize(sz * 0.95, sz * 0.95)
    pin.liveDot:SetSize(math.max(6, sz * 0.48), math.max(6, sz * 0.48))
  end
  if pin._posX ~= sx or pin._posY ~= sy then
    pin._posX, pin._posY = sx, sy
    pin:ClearAllPoints()
    pin:SetPoint("CENTER", hud, "CENTER", sx, sy)
  end
  if pin._alpha ~= alpha then
    pin._alpha = alpha
    pin:SetAlpha(alpha)
  end

  -- On the Farm HUD (no Blizzard Minimap underneath):
  --  * Live nodes show their icon + bright golden-yellow tracking dot (and ring if ringMode).
  --  * Saved spots in ringMode show the colored ring with a soft node icon inside so it's readable.
  if pin._showRing ~= ringMode then
    pin._showRing = ringMode
    pin.ring:SetShown(ringMode)
  end
  if ringMode then
    local cat = (spot and spot.c) or (ns.Category and ns.Category(name)) or "herb"
    if pin._ringCat ~= cat then
      pin._ringCat = cat
      local col = (ns.RING_COLORS and ns.RING_COLORS[cat]) or { 0.35, 0.95, 0.35 }
      pin.ring:SetVertexColor(col[1], col[2], col[3], 1)
    end
  end

  local tex = ns.Icon and ns.Icon(name)
  if pin._tex ~= tex then
    pin._tex = tex
    pin.icon:SetTexture(tex)
  end
  local wantInset = ringMode and math.max(3, math.floor(sz * 0.22)) or 0
  if pin._iconInset ~= wantInset then
    pin._iconInset = wantInset
    pin.icon:ClearAllPoints()
    if wantInset > 0 then
      pin.icon:SetPoint("TOPLEFT", pin, "TOPLEFT", wantInset, -wantInset)
      pin.icon:SetPoint("BOTTOMRIGHT", pin, "BOTTOMRIGHT", -wantInset, wantInset)
    else
      pin.icon:SetAllPoints()
    end
  end
  local wantIconAlpha = ringMode and (isLive and 0.95 or 0.7) or 1
  if pin._iconAlpha ~= wantIconAlpha then
    pin._iconAlpha = wantIconAlpha
    pin.icon:SetAlpha(wantIconAlpha)
  end
  if not pin.icon:IsShown() then pin.icon:Show() end

  local liveBool = isLive and true or false
  if pin._isLive ~= liveBool then
    pin._isLive = liveBool
    pin.liveGlow:SetShown(liveBool)
    pin.liveDot:SetShown(liveBool)
  end
  ns.SetRound(pin, db.roundIcons, 0.9)
  local showCave = (not ringMode) and pin._isCave
  if pin._showCave ~= showCave then
    pin._showCave = showCave
    pin.caveBorder:SetShown(showCave)
  end
  local showLabel = db.hudLabels and true or false
  if pin._labelShown ~= showLabel then
    pin._labelShown = showLabel
    pin.label:SetShown(showLabel)
  end
  if not pin:IsShown() then pin:Show() end
end

local function DrawHud(continent, px, py, facing)
  local db = ns.db
  if not db or not hud then return end
  local diameter = db.hudSize or 260
  local half = diameter * 0.5
  local seamless = db.hudSeamless and true or false
  local wantMount = db.hudLiveDots and true or false
  local mounted = false
  if wantMount then
    mounted = MountMinimap(diameter)
  else
    RestoreMinimap()
  end
  if mounted then
    ApplyMinimapBlobs(true)
    ApplyMinimapArrow(seamless)
    if playerArrow and playerArrow:IsShown() then playerArrow:Hide() end
  elseif playerArrow and hud._seamless ~= seamless then
    hud._seamless = seamless
    playerArrow:SetShown(not seamless)
  end
  local range = (mounted and ns.MinimapRadius and ns.MinimapRadius()) or (db.hudRange or 160)
  local pixelsPerYard = half / range
  local edge = half - 6
  local edgeSq = edge * edge
  local cos, sin = math.cos(facing), math.sin(facing)

  if hud._diameter ~= diameter then
    hud._diameter = diameter
    hud:SetSize(diameter, diameter)
    ringInner:SetSize(diameter * 0.5, diameter * 0.5)
  end
  local wantHudAlpha = (db.hudAlpha or 75) / 100
  if lastHudAlpha ~= wantHudAlpha then
    lastHudAlpha = wantHudAlpha
    hud:SetAlpha(wantHudAlpha)
  end

  local showCompass = (not seamless) and (db.hudCompass ~= false)
  if lastCompassShown ~= showCompass then
    lastCompassShown = showCompass
    ringOuter:SetShown(showCompass)
    ringInner:SetShown(showCompass)
    rangeLabel:SetShown(showCompass)
    if not showCompass then
      for i = 1, #cardinals do cardinals[i]:Hide() end
    end
  end
  if showCompass then
    local rangeText = math.floor(range + 0.5) .. " yd"
    if hud._rangeText ~= rangeText then
      hud._rangeText = rangeText
      rangeLabel:SetText(rangeText)
    end
    if lastCompassFacing ~= facing or lastCompassDiameter ~= diameter or hud._compassDirty then
      hud._compassDirty = false
      lastCompassFacing, lastCompassDiameter = facing, diameter
      local cr = half + 9
      for i = 1, #CARDINALS do
        local c = CARDINALS[i]
        local fs = cardinals[i]
        local rel = c.angle - facing
        fs:ClearAllPoints()
        fs:SetPoint("CENTER", hud, "CENTER", -math.sin(rel) * cr, math.cos(rel) * cr)
        if not fs:IsShown() then fs:Show() end
      end
    end
  end

  -- Route legs clipped to the HUD circle (carry forward endpoints across legs).
  linesUsed = 0
  local route = db.hudRoute and ns.CurrentRoute and ns.CurrentRoute()
  if route and route.continent == continent and route.stops and #route.stops >= 2 and ns.ClipSegment then
    local stops = route.stops
    local n = #stops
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
      local cx1, cy1, cx2, cy2 = ns.ClipSegment(x1, y1, x2, y2, half - 3, false)
      if cx1 then
        local line = GetHudLine()
        local current = nextIdx == route.index
        if line._current ~= current then
          line._current = current
          if current then
            line:SetColorTexture(1, 0.82, 0, 0.9)
          else
            line:SetColorTexture(0.86, 0.68, 0.30, 0.38)
          end
        end
        line:SetStartPoint("CENTER", hud, cx1, cy1)
        line:SetEndPoint("CENTER", hud, cx2, cy2)
        if not line:IsShown() then line:Show() end
      end
      x1, y1 = x2, y2
    end
  end
  for i = linesUsed + 1, #hudLines do
    local l = hudLines[i]
    if l:IsShown() then l:Hide() end
  end

  -- Reset O(N) spatial cluster grid.
  for i = 1, hudClusterKeyCount do
    wipe(hudClusterCells[hudClusterKeys[i]])
  end
  hudClusterKeyCount = 0
  local spacing = math.max(db.iconSize or 14, 16) + 4
  local clusterSq = spacing * spacing

  -- Pins: live dots first (with bright yellow tracking dot), then saved spots.
  pinsUsed = 0
  local liveCount, hiddenInRange = 0, 0
  local live = ns.liveContinent == continent and ns.liveDots or nil
  local hasLive = live ~= nil and #live > 0
  if hasLive then
    for i = 1, #live do
      local dot = live[i]
      local sx, sy = ProjectDeltaCS(dot.x - px, py - dot.y, cos, sin, pixelsPerYard)
      if sx * sx + sy * sy <= edgeSq then
        if ns.IsDrawn and ns.IsDrawn(dot.name) then
          liveCount = liveCount + 1
          local lp = livePositions[liveCount]
          if not lp then lp = {}; livePositions[liveCount] = lp end
          lp.x, lp.y = dot.x, dot.y
          PlacePin(sx, sy, dot.name, dot.spot, 1, true, db, spacing, clusterSq)
        else
          hiddenInRange = hiddenInRange + 1
        end
      end
    end
  end

  local cells = db.spots and db.spots[continent]
  if cells and (not hasLive or db.showSaved) then
    local alpha = hasLive and 0.55 or 0.95
    local cell = ns.CELL
    local rangeSq = range * range
    local minCX, maxCX = math.floor((px - range) / cell), math.floor((px + range) / cell)
    local minCY, maxCY = math.floor((py - range) / cell), math.floor((py + range) / cell)
    for cx = minCX, maxCX do
      for cy = minCY, maxCY do
        local list = cells[ns.CellKeyXY(cx, cy)]
        if list then
          for k = 1, #list do
            local spot = list[k]
            local dx, dy = spot.x - px, py - spot.y
            if dx * dx + dy * dy <= rangeSq then
              local name = ns.ShownName and ns.ShownName(spot)
              if name then
                local covered = false
                for m = 1, liveCount do
                  local ldx, ldy = livePositions[m].x - spot.x, livePositions[m].y - spot.y
                  if ldx * ldx + ldy * ldy < COVER_DIST_SQ then covered = true; break end
                end
                if not covered then
                  local sx, sy = ProjectDeltaCS(dx, dy, cos, sin, pixelsPerYard)
                  if sx * sx + sy * sy <= edgeSq then
                    PlacePin(sx, sy, name, spot, alpha, false, db, spacing, clusterSq)
                  end
                end
              else
                hiddenInRange = hiddenInRange + 1
              end
            end
          end
        end
      end
    end
  end
  lastShownPins, lastHiddenInRange = pinsUsed, hiddenInRange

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
  for i = pinsUsed + 1, #hudPins do
    local p = hudPins[i]
    if p:IsShown() then p:Hide() end
  end
end

local driver = CreateFrame("Frame")

local function ReadSafeFacing()
  local okFacing, rawFacing = false, nil
  if GetPlayerFacing then
    okFacing, rawFacing = pcall(GetPlayerFacing)
  end
  if okFacing and type(rawFacing) == "number" and not (ns.IsSecret and ns.IsSecret(rawFacing)) then
    return rawFacing, true, rawFacing
  end
  return 0, false, (okFacing and (ns.IsSecret and ns.IsSecret(rawFacing)) and "secret") or (not okFacing and "error") or "nil"
end

local function UpdateNow()
  local db = ns.db
  if not db or not db.hudEnabled then
    HideHud("off")
    return
  end
  if db.hudCombat and inCombat then
    HideHud("combat")
    return
  end
  if not ns.PlayerWorldPos then
    HideHud("no_pos")
    return
  end
  local continent, px, py = ns.PlayerWorldPos()
  if not continent then
    HideHud("no_pos")
    return
  end
  local facing, hasFacing = ReadSafeFacing()
  lastHudReason = hasFacing and "ok" or "no_facing"
  EnsureHud()
  if not hud:IsShown() then hud:Show(); dirty = true end
  local activeRoute = ns.CurrentRoute and ns.CurrentRoute()
  local rIdx = activeRoute and activeRoute.index or 0
  local scans = ns.liveScans or 0
  local curRange = (db.hudLiveDots and ns.MinimapRadius and ns.MinimapRadius()) or (db.hudRange or 160)
  if not dirty and continent == lastContinent and facing == lastFacing and rIdx == lastRouteIdx
      and scans == lastLiveScans and curRange == lastRange
      and lastX and ((px - lastX) ^ 2 + (py - lastY) ^ 2 < 0.09) then
    return
  end
  dirty = false
  lastContinent, lastX, lastY, lastFacing, lastRouteIdx, lastLiveScans, lastRange = continent, px, py, facing, rIdx, scans, curRange
  DrawHud(continent, px, py, facing)
end

local function OnUpdate(_, elapsed)
  wait = wait - elapsed
  if wait > 0 then return end
  wait = 0.05
  UpdateNow()
end

local function SyncDriver()
  local db = ns.db
  if db and db.hudEnabled and not (db.hudCombat and inCombat) then
    EnsureHud()
    dirty = true
    hud._compassDirty = true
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
    HideHud((db and db.hudEnabled and db.hudCombat and inCombat) and "combat" or "off")
  end
end

function ns.RefreshHud()
  dirty = true
  wait = 0
  SyncDriver()
  local db = ns.db
  if db and db.hudEnabled and not (db.hudCombat and inCombat) then
    wait = 0.05
    UpdateNow()
  end
end

function ns.HudDebug()
  local db = ns.db
  if not db then
    ns.Print("Farm HUD debug: database not loaded.")
    return
  end
  ns.Print(string.format(
    "HUD cfg: enabled=%s liveDots=%s seamless=%s compass=%s size=%s range=%s alpha=%s hideCombat=%s inCombat=%s",
    tostring(db.hudEnabled), tostring(db.hudLiveDots), tostring(db.hudSeamless), tostring(db.hudCompass),
    tostring(db.hudSize), tostring(db.hudRange), tostring(db.hudAlpha),
    tostring(db.hudCombat), tostring(inCombat)))
  local cont, px, py
  if ns.PlayerWorldPos then cont, px, py = ns.PlayerWorldPos() end
  local posStr = cont and string.format("c=%d %.1f,%.1f", cont, px or 0, py or 0) or "nil"
  local _, hasFacing, rawFacing = ReadSafeFacing()
  local facingStr = hasFacing and string.format("%.2f", rawFacing) or tostring(rawFacing)
  local shown = (hud and hud:IsShown()) and true or false
  local alphaStr = hud and string.format("%.2f", hud:GetAlpha() or 0) or "nil"
  local ringShown = (ringOuter and ringOuter:IsShown()) and true or false
  local arrowShown = (playerArrow and playerArrow:IsShown()) and true or false
  ns.Print(string.format(
    "HUD state: shown=%s mounted=%s alpha=%s reason=%s pos=(%s) facing=%s pins=%d hidden=%d ring=%s arrow=%s",
    tostring(shown), tostring(savedMinimap ~= nil), alphaStr, tostring(lastHudReason), posStr, facingStr,
    lastShownPins, lastHiddenInRange, tostring(ringShown), tostring(arrowShown)))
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
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_REGEN_DISABLED" then
    inCombat = true
    if ns.db and ns.db.hudCombat then SyncDriver() end
  elseif event == "PLAYER_REGEN_ENABLED" then
    inCombat = false
    if pendingRestore then RestoreMinimap() end
    SyncDriver()
  elseif event == "PLAYER_LOGOUT" then
    RestoreMinimap()
  elseif event == "PLAYER_LOGIN" then
    inCombat = InCombatLockdown and InCombatLockdown() == true or false
    SyncDriver()
  end
end)
