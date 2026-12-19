local _, ns = ...

-- Draws an icon (or hollow ring for saved spots) and label on the minimap for
-- every live dot or saved spot in range, clustering overlapping spots.

local RING_TEX = ns.RING_TEX
local COVER_DIST_SQ = ns.COVER_DIST_SQ
local RING_COLORS = ns.RING_COLORS

local pins, used = {}, 0

-- Module-level scratch tables for label collection (zero per-frame GC).
local labelNames, labelSeen = {}, {}
local ColorName = ns.ColorName

local function FormatLabel(primaryName, spot, extraNames)
  -- Fast-path: single-node spot with no clustered extras (no wipe, sort, or concat).
  if not extraNames or next(extraNames) == nil then
    if spot and spot.n then
      local onlyName = next(spot.n)
      if onlyName and next(spot.n, onlyName) == nil then
        local first = ns.IsDrawn(onlyName) and onlyName or primaryName
        if not first then return "" end
        local lbl = ColorName(first)
        if spot.cave then return lbl .. " |cffc8a070(cave)|r" end
        return lbl
      end
    elseif primaryName then
      local lbl = ColorName(primaryName)
      if spot and spot.cave then return lbl .. " |cffc8a070(cave)|r" end
      return lbl
    end
  end
  local names = ns.CollectSpotNames(spot, extraNames, labelNames, labelSeen)
  local count = #names
  local first = primaryName
  if count >= 1 then
    if primaryName then
      for i = 2, count do
        if names[i] == primaryName then
          names[i] = names[1]
          names[1] = primaryName
          break
        end
      end
    end
    first = names[1]
  end
  if not first then return "" end
  local label
  if count >= 3 then
    label = ColorName(first) .. " |cffcccccc+" .. (count - 1) .. "|r"
  elseif count == 2 then
    label = ColorName(first) .. " / " .. ColorName(names[2])
  else
    label = ColorName(first)
  end
  if spot and spot.cave then
    label = label .. " |cffc8a070(cave)|r"
  end
  return label
end

local function PinOnEnter(self)
  GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
  ns.PopulateSpotTooltip(GameTooltip, self.spot, self.extraNames, self.name, {
    level = self.level,
    showClickHint = true,
  })
end

local function PinOnMouseUp(self, button)
  if button == "LeftButton" and ns.SetTarget then
    ns.SetTarget(self.wx, self.wy, self.name, self.spot and self.spot.cave)
  end
end

local function PinOnLeave()
  GameTooltip:Hide()
end

local function GetPin(i)
  local pin = pins[i]
  if pin then return pin end
  pin = CreateFrame("Frame", nil, Minimap)
  pin._glMinimapChild = true
  pin:SetFrameLevel(Minimap:GetFrameLevel() + 2)
  pin.icon = pin:CreateTexture(nil, "ARTWORK")
  pin.icon:SetAllPoints()
  pin.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  pin.ring = pin:CreateTexture(nil, "ARTWORK")
  pin.ring:SetAllPoints()
  pin.ring:SetTexture(RING_TEX)
  pin.ring:Hide()
  pin._useRing = false
  -- Brown frame: in a cave or building.
  pin.caveBorder = pin:CreateTexture(nil, "BACKGROUND")
  pin.caveBorder:SetPoint("TOPLEFT", -2, 2)
  pin.caveBorder:SetPoint("BOTTOMRIGHT", 2, -2)
  pin.caveBorder:SetColorTexture(0.55, 0.35, 0.15, 1)
  pin.caveBorder:Hide()
  pin._cave = false
  -- Small arrow in the corner: above or below you (the game's own arrows).
  pin.levelArrow = pin:CreateTexture(nil, "OVERLAY")
  pin.levelArrow:SetTexture("Interface\\Minimap\\Minimap-PositionArrows")
  pin.levelArrow:SetSize(12, 12)
  pin.levelArrow:SetPoint("CENTER", pin, "TOPRIGHT", 0, 0)
  pin.levelArrow:Hide()
  pin._level = false
  pin.label = pin:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  pin.label:SetPoint("LEFT", pin, "RIGHT", 2, 0)
  local font, size = pin.label:GetFont()
  pin.label:SetFont(font, (size or 10) - 1, "OUTLINE")
  pin.label:SetTextColor(1, 1, 1)
  pin.extraNames = {}
  pin:EnableMouse(true)
  pin:SetScript("OnEnter", PinOnEnter)
  pin:SetScript("OnMouseUp", PinOnMouseUp)
  pin:SetScript("OnLeave", PinOnLeave)
  pins[i] = pin
  return pin
end

-- Name to show for a spot: the node seen there last, unless it's switched
-- off, then the most recent one that is switched on.
local function ShownName(spot)
  -- 1.15.0: saved spots switched off: none shown anywhere.
  if ns.db and ns.db.savedSpots == false then return nil end
  -- 1.13.0: you gathered it and it can't be back yet (Core ns.IsPicked).
  if spot.pk and ns.IsPicked(spot) then return nil end
  if spot.last and spot.n[spot.last] and ns.IsDrawn(spot.last) then return spot.last end
  local best, bestTime
  for name, seen in pairs(spot.n) do
    if ns.IsDrawn(name) and (not bestTime or seen > bestTime) then best, bestTime = name, seen end
  end
  return best
end

ns.ShownName = ShownName

-- What Update() is drawing around right now; pooled tables prevent per-frame garbage.
local cur = {}
local candidates, candidatePool, numCandidates = {}, {}, 0
local clusterCells, clusterKeys, clusterKeyCount = {}, {}, 0

local ProjectDeltaCS = ns.ProjectWorldDeltaCS
local function ToScreenInBounds(x, y)
  local c = cur
  local sx, sy = ProjectDeltaCS(x - c.px, c.py - y, c.cos, c.sin, c.pixelsPerYard)
  local edge = c.edge
  if c.square then
    if math.abs(sx) <= edge and math.abs(sy) <= edge then return sx, sy end
  else
    if sx * sx + sy * sy <= edge * edge then return sx, sy end
  end
end

local function AddCandidate(x, y, name, spot, alpha, level, isLive)
  local sx, sy = ToScreenInBounds(x, y)
  if not sx then return end
  numCandidates = numCandidates + 1
  local entry = candidatePool[numCandidates]
  if not entry then
    entry = {}
    candidatePool[numCandidates] = entry
  end
  entry.x, entry.y, entry.sx, entry.sy = x, y, sx, sy
  entry.name, entry.spot, entry.alpha, entry.level, entry.isLive = name, spot, alpha, level, isLive
  candidates[numCandidates] = entry
end

local function IsCoveredBy(x, y, maxIndex)
  for i = 1, maxIndex do
    local c = candidates[i]
    local dx, dy = c.x - x, c.y - y
    if dx * dx + dy * dy < COVER_DIST_SQ then return true end
  end
  return false
end

local function MergeExtraNames(dst, c)
  if c.spot and c.spot.n then
    for n, seen in pairs(c.spot.n) do
      if ns.IsDrawn(n) then
        local prev = dst[n]
        if not prev or (seen or 1) > prev then dst[n] = seen or 1 end
      end
    end
  elseif c.name and ns.IsDrawn(c.name) then
    dst[c.name] = dst[c.name] or 1
  end
end

local function Update(continent, px, py, facing, radius)
  local db = ns.db
  if not db then return end
  used = 0
  numCandidates = 0
  if not (db.enabled and facing) then continent = nil end
  if continent then
    local half = Minimap:GetWidth() / 2
    cur.px, cur.py = px, py
    cur.pixelsPerYard = half / radius
    cur.square = GetMinimapShape and GetMinimapShape() == "SQUARE"
    cur.cos, cur.sin = math.cos(facing), math.sin(facing)
    cur.edge = half - db.iconSize / 2

    -- WoW Forever: the dots the scanner just read (Scan.lua).
    local live = ns.liveContinent == continent and ns.liveDots or nil
    local hasLive = live ~= nil and #live > 0
    if hasLive then
      for i = 1, #live do
        local dot = live[i]
        if ns.IsDrawn(dot.name) then
          AddCandidate(dot.x, dot.y, dot.name, dot.spot, 1, dot.level, true)
        end
      end
    end
    local liveEnd = numCandidates

    -- Saved spots: all of them when the scanner can't tell; on Forever, where
    -- the scanner just read the minimap (1.13.1: also when it found no dot at
    -- all), only if asked for, faded, and not where a dot was just read.
    local cells = db.spots[continent]
    local trust = ns.ScanTrust and ns.ScanTrust(continent)
    if cells and (trust or not hasLive or db.showSaved) then
      local cell = ns.CELL
      local maxR2 = cur.square and (radius * radius * 2) or (radius * radius)
      local minCX, maxCX = math.floor((px - radius) / cell), math.floor((px + radius) / cell)
      local minCY, maxCY = math.floor((py - radius) / cell), math.floor((py + radius) / cell)
      for i = minCX, maxCX do
        for j = minCY, maxCY do
          local list = cells[ns.CellKeyXY(i, j)]
          if list then
            for k = 1, #list do
              local spot = list[k]
              local dx, dy = spot.x - px, spot.y - py
              if dx * dx + dy * dy <= maxR2 then
                local name = ShownName(spot)
                -- Checked = the minimap shows this kind and had no dot here.
                local checked
                if trust then checked = trust[spot.c] or false else checked = hasLive end
                if name and (db.showSaved or not checked) and not IsCoveredBy(spot.x, spot.y, liveEnd) then
                  AddCandidate(spot.x, spot.y, name, spot, checked and 0.5 or 1, nil, false)
                end
              end
            end
          end
        end
      end
    end

    -- Cluster candidates in minimap pixel space to keep overlapping spawns readable.
    for i = 1, clusterKeyCount do
      wipe(clusterCells[clusterKeys[i]])
    end
    clusterKeyCount = 0

    local spacing = math.max(db.iconSize, 16) + 2
    local spacingSq = spacing * spacing
    local ringMode = db.ringMode and true or false
    local labelShown = db.labels and true or false
    local ringWantSize = math.max(db.iconSize + 4, 16)

    for k = 1, numCandidates do
      local c = candidates[k]
      local gx, gy = math.floor(c.sx / spacing), math.floor(c.sy / spacing)
      local hitPin
      for dx = -1, 1 do
        for dy = -1, 1 do
          local key = (gx + dx + 2048) * 4096 + (gy + dy + 2048)
          local bucket = clusterCells[key]
          if bucket then
            for m = 1, #bucket do
              local p = bucket[m]
              local dsx, dsy = c.sx - p._sx, c.sy - p._sy
              if dsx * dsx + dsy * dsy < spacingSq then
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
        MergeExtraNames(hitPin.extraNames, c)
        hitPin._labelDirty = true
      else
        used = used + 1
        local pin = GetPin(used)
        wipe(pin.extraNames)
        pin._sx, pin._sy = c.sx, c.sy
        pin._labelDirty = true
        pin.spot, pin.wx, pin.wy, pin.name, pin.level = c.spot, c.x, c.y, c.name, c.level

        local key = (gx + 2048) * 4096 + (gy + 2048)
        local bucket = clusterCells[key]
        if not bucket then
          bucket = {}
          clusterCells[key] = bucket
        end
        if #bucket == 0 then
          clusterKeyCount = clusterKeyCount + 1
          clusterKeys[clusterKeyCount] = key
        end
        bucket[#bucket + 1] = pin

        local useRing = (not c.isLive) and ringMode
        local wantSize = useRing and ringWantSize or db.iconSize
        if pin._size ~= wantSize then
          pin._size = wantSize
          pin:SetSize(wantSize, wantSize)
        end
        if pin._posX ~= c.sx or pin._posY ~= c.sy then
          pin._posX, pin._posY = c.sx, c.sy
          pin:ClearAllPoints()
          pin:SetPoint("CENTER", Minimap, "CENTER", c.sx, c.sy)
        end
        if pin._alpha ~= c.alpha then
          pin._alpha = c.alpha
          pin:SetAlpha(c.alpha)
        end
        if pin._useRing ~= useRing then
          pin._useRing = useRing
          pin.ring:SetShown(useRing)
          pin.icon:SetShown(not useRing)
        end
        if useRing then
          local cat = (c.spot and c.spot.c) or ns.Category(c.name) or "herb"
          if pin._ringCat ~= cat then
            pin._ringCat = cat
            local col = RING_COLORS[cat] or RING_COLORS.herb
            pin.ring:SetVertexColor(col[1], col[2], col[3], 1)
          end
        else
          local tex = ns.Icon(c.name)
          if pin._tex ~= tex then
            pin._tex = tex
            pin.icon:SetTexture(tex)
          end
        end
        ns.SetRound(pin, db.roundIcons)
        local isCave = (not useRing) and c.spot and c.spot.cave and true or false
        if pin._cave ~= isCave then
          pin._cave = isCave
          pin.caveBorder:SetShown(isCave)
        end
        local level = c.level or false
        if pin._level ~= level then
          pin._level = level
          if c.level then
            pin.levelArrow:SetTexCoord(0, 1, c.level == "above" and 0 or 0.5, c.level == "above" and 0.5 or 1)
          end
          pin.levelArrow:SetShown(c.level ~= nil)
        end
        if pin._labelShown ~= labelShown then
          pin._labelShown = labelShown
          pin.label:SetShown(labelShown)
        end
        if not pin:IsShown() then pin:Show() end
      end
    end

    if labelShown then
      for i = 1, used do
        local pin = pins[i]
        if pin._labelDirty then
          pin._labelDirty = false
          local text = FormatLabel(pin.name, pin.spot, pin.extraNames)
          if pin._text ~= text then
            pin._text = text
            pin.label:SetText(text)
          end
        end
      end
    end
  end
  for i = used + 1, #pins do
    local p = pins[i]
    if p:IsShown() then p:Hide() end
  end
end

-- Redraw only when something changed: you moved or turned, the minimap
-- zoomed, a scan finished, or a setting or saved spot changed.
local driver = CreateFrame("Frame")
local wait, dirty, driverRunning = 0, true, false
local lastContinent, lastX, lastY, lastFacing, lastRadius

local function DriverOnUpdate(_, elapsed)
  wait = wait - elapsed
  if wait > 0 then return end
  wait = 0.1
  if not Minimap:IsVisible() then return end
  if ns.HudMinimapMounted and ns.HudMinimapMounted() then
    if used > 0 then
      for i = 1, #pins do
        local p = pins[i]
        if p:IsShown() then p:Hide() end
      end
      used = 0
    end
    return
  end
  -- Read once per check and handed to Update(), not asked for again.
  local continent, x, y = ns.PlayerWorldPos()
  local facing, radius = ns.MinimapFacing(), ns.MinimapRadius()
  if not dirty and continent == lastContinent and facing == lastFacing and radius == lastRadius
      and (not x or (lastX and (x - lastX) ^ 2 + (y - lastY) ^ 2 < 0.25)) then
    return
  end
  dirty = false
  lastContinent, lastX, lastY, lastFacing, lastRadius = continent, x, y, facing, radius
  Update(continent, x, y, facing, radius)
end

local function SyncDriver()
  if not ns.db or ns.db.enabled then
    if not driverRunning then
      driverRunning = true
      driver:SetScript("OnUpdate", DriverOnUpdate)
    end
  else
    if driverRunning then
      driverRunning = false
      driver:SetScript("OnUpdate", nil)
    end
    for i = 1, #pins do
      local p = pins[i]
      if p:IsShown() then p:Hide() end
    end
    used = 0
  end
end
SyncDriver()

function ns.RefreshPins()
  wait, dirty = 0, true
  SyncDriver()
end
