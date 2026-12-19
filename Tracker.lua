local _, ns = ...

-- Session tracker: a small panel counting the nodes you gather and what they
-- gave you, how long you've been at it, nodes per hour and what the loot is
-- worth. Supports compact 1-line mode, manual/AFK auto-pause, and per-zone
-- stats on hover. Starts a fresh session on login by default (keeps across /reload).

local DEFAULT_MAX_ITEMS = 8
local ROW_HEIGHT = 17
local MIN_W, MAX_W = 228, 420
local MIN_H, MAX_H = 128, 520
local SAME_NODE = 8 * 8 -- yards squared: mining the same vein again isn't a new node
local IDLE_PAUSE_SEC = 300 -- 5 minutes without a gather/catch auto-pauses the clock

local session -- ns.db.session
local lastNode
local runningSince -- GetTime() when the clock last started; nil while paused or not started
local paused = false
local autoPaused = false
local lastActivity = 0
local lootVersion, valueVersion, valueTime, valueTotal, valueAuction = 0, -1, 0, 0, false
local sorted, sortedVersion = {}, -1
local scrollOffset = 0

local function Elapsed()
  return session.elapsed + (runningSince and (GetTime() - runningSince) or 0)
end

local function NewSession()
  return { elapsed = 0, nodes = 0, catches = 0, loot = {}, order = {}, zones = {} }
end

local function Started()
  return session.nodes > 0 or session.catches > 0
end

local function CurrentZoneName()
  local mapID = ns.ZoneMap and ns.ZoneMap()
  if mapID and C_Map and C_Map.GetMapInfo then
    local info = C_Map.GetMapInfo(mapID)
    if info and ns.Readable(info.name) and info.name ~= "" then return info.name end
  end
  if GetRealZoneText then
    local z = GetRealZoneText()
    if ns.Readable(z) and z ~= "" then return z end
  end
  return "Unknown"
end

local function EnsureZone(name)
  session.zones = session.zones or {}
  local z = session.zones[name]
  if not z then
    z = { nodes = 0, catches = 0, value = 0 }
    session.zones[name] = z
  end
  return z
end

local function Duration(seconds)
  seconds = math.floor(seconds)
  return string.format("%d:%02d:%02d", math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60)
end

-- Shared helpers from Core.lua (loaded before Tracker.lua in GatherLabels.toc).
local ItemPrice = ns.ItemPrice
local FormatMoney = ns.Money
local QUALITY = ns.QUALITY_HEX
local fishSpellName = "Fishing"

local function IsPlayerAFK()
  if not UnitIsAFK then return false end
  local ok, afk = pcall(UnitIsAFK, "player")
  if not ok or ns.IsSecret(afk) then return false end
  return afk == true
end

---------------------------------------------------------------------------
-- Panel
---------------------------------------------------------------------------

local panel = CreateFrame("Frame", "GatherLabelsTracker", UIParent, "BackdropTemplate")
panel:SetSize(248, 100)
panel:SetFrameStrata("MEDIUM")
panel:SetMovable(true)
panel:SetResizable(true)
if panel.SetResizeBounds then
  panel:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
elseif panel.SetMinResize and panel.SetMaxResize then
  panel:SetMinResize(MIN_W, MIN_H)
  panel:SetMaxResize(MAX_W, MAX_H)
end
panel:SetClampedToScreen(true)
panel:EnableMouse(true)
panel:EnableMouseWheel(true)
panel:RegisterForDrag("LeftButton")
panel:Hide()
ns.Skin.Plate(panel)

local ICON_TAG = "|TInterface\\Icons\\INV_Misc_Flower_02:14:14:0:0:64:64:5:59:5:59|t  "

panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
panel.title:SetPoint("TOPLEFT", 11, -10)
panel.title:SetJustifyH("LEFT")
panel.title:SetWordWrap(false)
panel.title:SetText(ICON_TAG .. "Gathering session")

panel.rule = panel:CreateTexture(nil, "ARTWORK")
panel.rule:SetHeight(1)
panel.rule:SetPoint("TOPLEFT", 10, -28)
panel.rule:SetPoint("TOPRIGHT", -10, -28)
panel.rule:SetColorTexture(1, 1, 1, 1)
if CreateColor and panel.rule.SetGradient then
  panel.rule:SetGradient("HORIZONTAL", CreateColor(1, 0.82, 0, 0.6), CreateColor(1, 0.82, 0, 0.05))
else
  panel.rule:SetVertexColor(1, 0.82, 0, 0.3)
end

panel.close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
panel.close:SetSize(22, 22)
panel.close:SetPoint("TOPRIGHT", -3, -3)
panel.close:SetScript("OnClick", function() ns.Set("tracker", false) end)

panel.compactBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
panel.compactBtn:SetSize(20, 18)
panel.compactBtn:SetPoint("RIGHT", panel.close, "LEFT", -1, 0)
panel.compactBtn:SetText("-")
panel.compactBtn:SetScript("OnClick", function()
  ns.Set("trackerCompact", not ns.db.trackerCompact)
end)
ns.Skin.Tip(panel.compactBtn, "Compact mode", "Switch between a single-line summary bar and the full session panel.")

panel.pauseBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
panel.pauseBtn:SetSize(22, 18)
panel.pauseBtn:SetPoint("RIGHT", panel.compactBtn, "LEFT", -2, 0)
panel.pauseBtn:SetText("||")
panel.pauseBtn:SetScript("OnClick", function()
  if ns.ToggleSessionPause then ns.ToggleSessionPause() end
end)
ns.Skin.Tip(panel.pauseBtn, "Pause / Resume", "Pause the session clock so breaks don't lower your hourly rates. Gathering resumes automatically.")

local RecalcValue
local resetConfirm
panel.reset = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
panel.reset:SetSize(46, 18)
panel.reset:SetPoint("RIGHT", panel.pauseBtn, "LEFT", -2, 0)
panel.reset:SetText("Reset")
ns.Skin.Tip(panel.reset, "Reset session", "Clears session timer, node counts and loot list. Asks to confirm if you have gathered anything.")
panel.reset:SetScript("OnClick", function()
  if not session or not Started() then
    ns.ResetSession()
    return
  end
  if not resetConfirm then
    resetConfirm = ns.Skin.ConfirmDialog("GatherLabelsResetConfirm", "Reset Session?", "Reset", {
      danger = true, cancelText = "Keep", width = 350, height = 134,
    })
  end
  local totalVal = RecalcValue() or 0
  resetConfirm:Ask(string.format("Clear |cffffffff%d|r nodes, |cffffffff%d|r fish, and %s from this session?",
    session.nodes or 0, session.catches or 0, FormatMoney(totalVal, true)), ns.ResetSession)
end)

local function Line(anchor, offset)
  local fs = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fs:SetJustifyH("LEFT")
  fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, offset or -4)
  fs:SetTextColor(0.72, 0.67, 0.56) -- labels warm grey, numbers white
  return fs
end
panel.time = Line(panel.title, -12)
panel.nodes = Line(panel.time)
panel.value = Line(panel.nodes)

local function LootRowOnEnter(self)
  if not GameTooltip or not self._itemID then return end
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  local qHex = QUALITY[self._itemQuality or 1] or "ffffff"
  GameTooltip:SetText("|cff" .. qHex .. (self._itemName or "?") .. "|r", 1, 1, 1)
  local count = self._itemCount or 1
  GameTooltip:AddDoubleLine("Gathered", tostring(count), 0.72, 0.67, 0.56, 1, 1, 1)
  local unitPrice, fromAuction = ItemPrice(self._itemID)
  if unitPrice and unitPrice > 0 then
    local stackVal = unitPrice * count
    local srcLabel = fromAuction and " (AH)" or " (vendor)"
    GameTooltip:AddDoubleLine("Unit price" .. srcLabel, FormatMoney(unitPrice, true), 0.72, 0.67, 0.56, 1, 1, 1)
    GameTooltip:AddDoubleLine("Stack value", FormatMoney(stackVal, true), 0.72, 0.67, 0.56, 1, 1, 1)
    local totalVal = RecalcValue() or 0
    if totalVal > 0 then
      local pct = math.floor(stackVal / totalVal * 100 + 0.5)
      GameTooltip:AddDoubleLine("Share of session", pct .. "%", 0.72, 0.67, 0.56, 1, 1, 1)
    end
  end
  GameTooltip:Show()
end
local function LootRowOnLeave()
  if GameTooltip then GameTooltip:Hide() end
end

panel.rows = {}
local function GetLootRow(i)
  local row = panel.rows[i]
  if row then return row end
  row = CreateFrame("Frame", nil, panel)
  row:SetHeight(16)
  row:EnableMouse(true)
  row:SetScript("OnEnter", LootRowOnEnter)
  row:SetScript("OnLeave", LootRowOnLeave)
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(15, 15)
  row.icon:SetPoint("LEFT")
  row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.text:SetPoint("LEFT", row.icon, "RIGHT", 5, 0)
  row.text:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  panel.rows[i] = row
  return row
end
panel.more = Line(panel.value)
local Refresh -- forward declaration for scrollbar callback
panel.scrollBar = ns.Skin.ScrollBar(panel, 80, function(nextOff)
  scrollOffset = nextOff
  Refresh()
end)
panel.scrollBar:SetPoint("TOPRIGHT", panel.value, "BOTTOMRIGHT", 0, -6)
panel.scrollBar:SetPoint("RIGHT", panel, "RIGHT", -6, 0)

-- Subtle brass corner resize handle (hidden in compact 1-line mode).
panel.resizeBtn = CreateFrame("Button", nil, panel)
panel.resizeBtn:SetSize(14, 14)
panel.resizeBtn:SetPoint("BOTTOMRIGHT", -4, 4)
panel.resizeBtn:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
panel.resizeBtn:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
panel.resizeBtn:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
ns.Skin.Tip(panel.resizeBtn, "Resize panel", "Drag to resize the session panel. Right-click to reset to auto-fit size.")
panel.resizeBtn:RegisterForClicks("RightButtonUp")

panel:SetScript("OnDragStart", panel.StartMoving)
panel:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  local point, _, _, x, y = self:GetPoint(1)
  ns.db.trackerPoint = { point, x, y }
end)

local zonesScratch = {}
local function CompareZones(a, b)
  if a.value ~= b.value then return a.value > b.value end
  return (a.nodes + a.catches) > (b.nodes + b.catches)
end

panel:SetScript("OnEnter", function(self)
  if not GameTooltip or not session then return end
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:AddDoubleLine("Gathering Session", Duration(Elapsed()), 1, 0.82, 0, 1, 1, 1)
  local nz = 0
  for zname, z in pairs(session.zones or {}) do
    if (z.nodes or 0) > 0 or (z.catches or 0) > 0 then
      nz = nz + 1
      local entry = zonesScratch[nz]
      if not entry then entry = {}; zonesScratch[nz] = entry end
      entry.name, entry.nodes, entry.catches, entry.value = zname, z.nodes or 0, z.catches or 0, z.value or 0
    end
  end
  for i = nz + 1, #zonesScratch do zonesScratch[i] = nil end
  if nz > 0 then
    if nz > 1 then table.sort(zonesScratch, CompareZones) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("By zone:", 1, 0.82, 0)
    for i = 1, math.min(nz, 8) do
      local z = zonesScratch[i]
      local left = z.name
      local countPart = z.nodes > 0 and (z.nodes .. "n") or ""
      if z.catches > 0 then
        countPart = countPart .. (countPart ~= "" and " " or "") .. z.catches .. "f"
      end
      local right = countPart
      if z.value > 0 then right = right .. "  " .. FormatMoney(z.value, true) end
      GameTooltip:AddDoubleLine(left, right, 0.88, 0.85, 0.78, 1, 1, 1)
    end
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddDoubleLine("Drag", "Move panel", 0.72, 0.67, 0.56, 1, 1, 1)
  GameTooltip:AddDoubleLine("Scroll", "Scroll loot list", 0.72, 0.67, 0.56, 1, 1, 1)
  GameTooltip:AddDoubleLine("Corner", "Resize (right-click resets)", 0.72, 0.67, 0.56, 1, 1, 1)
  GameTooltip:AddDoubleLine("- / +", "Compact / Full", 0.72, 0.67, 0.56, 1, 1, 1)
  GameTooltip:AddDoubleLine("|| / >", "Pause / Resume", 0.72, 0.67, 0.56, 1, 1, 1)
  GameTooltip:Show()
end)
panel:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

RecalcValue = function()
  if valueVersion ~= lootVersion or GetTime() - valueTime > 60 then
    valueTotal, valueAuction = 0, false
    for id, item in pairs(session.loot) do
      local price, fromAuction = ItemPrice(id)
      valueTotal = valueTotal + price * item.count
      valueAuction = valueAuction or fromAuction
    end
    valueVersion, valueTime = lootVersion, GetTime()
  end
  return valueTotal, valueAuction
end

function ns.InvalidateTrackerValue()
  valueVersion = -1
end

local sizing = false

local function SetIfChanged(fs, key, text)
  if fs[key] ~= text then
    fs[key] = text
    fs:SetText(text)
  end
end

-- Lightweight 1Hz clock/rate update (never re-lays out loot rows or resizes panel).
local function RefreshClock()
  if not panel:IsShown() or not session then return end
  local compact = ns.db and ns.db.trackerCompact and true or false
  local elapsed = Elapsed()
  local hours = elapsed / 3600
  local total, auction = RecalcValue()

  if compact then
    local summary
    if paused then
      summary = "|cffffb020Paused|r  \194\183  " .. Duration(elapsed) .. "  \194\183  " .. (session.nodes + session.catches)
    elseif elapsed >= 60 and Started() then
      local rate = math.floor((session.nodes + session.catches) / hours + 0.5)
      summary = string.format("|cffffffff%d/h|r", rate)
      if total > 0 then
        summary = summary .. "  \194\183  " .. FormatMoney(total / hours, true) .. "|cffaaaaaa/h|r"
      end
    elseif Started() then
      summary = "|cffffffff" .. Duration(elapsed) .. "|r  \194\183  " .. (session.nodes + session.catches)
    else
      summary = "|cffaaaaaaGathering session|r"
    end
    SetIfChanged(panel.title, "_txt", ICON_TAG .. summary)
    return
  end

  local statusSuffix = ""
  if paused then
    statusSuffix = autoPaused and "  |cffffb020(auto-paused)|r" or "  |cffffb020(paused)|r"
  elseif not Started() then
    statusSuffix = "  |cff888888(starts at your first node)|r"
  end
  SetIfChanged(panel.time, "_txt", "Time: |cffffffff" .. Duration(elapsed) .. "|r" .. statusSuffix)

  local function FormatRate(count, hrs)
    return string.format("  |cffaaaaaa(%d an hour)|r", math.floor(count / hrs + 0.5))
  end

  local nodes
  if session.nodes == 0 and session.catches > 0 then
    nodes = "Fish caught: |cffffffff" .. session.catches .. "|r"
    if elapsed >= 60 then
      nodes = nodes .. FormatRate(session.catches, hours)
    end
  else
    nodes = "Nodes: |cffffffff" .. session.nodes .. "|r"
    if elapsed >= 60 and session.nodes > 0 then
      nodes = nodes .. FormatRate(session.nodes, hours)
    end
    if session.catches > 0 then
      nodes = nodes .. "\nFish caught: |cffffffff" .. session.catches .. "|r"
      if elapsed >= 60 then
        nodes = nodes .. FormatRate(session.catches, hours)
      end
    end
  end
  SetIfChanged(panel.nodes, "_txt", nodes)

  local value
  if not Started() and total == 0 then
    value = "Value: |cffaaaaaa\226\128\148|r"
  else
    value = "Value: " .. FormatMoney(total) .. (auction and " |cffaaaaaa(auction)|r" or " |cffaaaaaa(vendor)|r")
    if elapsed >= 60 and total > 0 then value = value .. "\n" .. FormatMoney(total / hours) .. " |cffaaaaaaan hour|r" end
  end
  SetIfChanged(panel.value, "_txt", value)
end

Refresh = function()
  if not panel:IsShown() or not session then return end
  local compact = ns.db and ns.db.trackerCompact and true or false

  SetIfChanged(panel.compactBtn, "_txt", compact and "+" or "-")
  SetIfChanged(panel.pauseBtn, "_txt", paused and ">" or "||")
  panel.reset:SetShown(not compact)
  panel.resizeBtn:SetShown(not compact)

  local customSize = ns.db and ns.db.trackerSize
  local curW = (not compact and customSize and customSize[1]) or (sizing and panel:GetWidth()) or 248
  curW = math.max(MIN_W, math.min(MAX_W, math.floor(curW + 0.5)))
  if not sizing and math.abs((panel:GetWidth() or 248) - curW) > 1 then
    panel:SetWidth(curW)
  end

  if compact then
    panel.rule:Hide()
    panel.time:Hide()
    panel.nodes:Hide()
    panel.value:Hide()
    panel.more:Hide()
    for _, row in ipairs(panel.rows) do
      if row:IsShown() then row:Hide() end
    end
    if panel.scrollBar then panel.scrollBar:Hide() end
    panel.title:SetWidth(math.max(90, curW - 84))
    RefreshClock()
    panel:SetHeight(32)
    return
  end

  panel.title:SetWidth(math.max(96, curW - 122))
  SetIfChanged(panel.title, "_txt", ICON_TAG .. "Session")
  panel.rule:Show()
  panel.time:Show()
  panel.nodes:Show()
  panel.value:Show()
  panel.more:Show()
  RefreshClock()

  if sortedVersion ~= lootVersion then
    wipe(sorted)
    for id, item in pairs(session.loot) do sorted[#sorted + 1] = { id = id, item = item } end
    table.sort(sorted, function(a, b) return a.item.count > b.item.count end)
    sortedVersion = lootVersion
  end
  local items = sorted
  local nodesExtra = math.max(0, (panel.nodes:GetStringHeight() or 12) - 12)
  local headerH = 96 + nodesExtra + (panel.value:GetStringHeight() or 12)

  local maxVisible
  if sizing or customSize then
    local targetH = sizing and (panel:GetHeight() or MIN_H) or customSize[2]
    targetH = math.max(MIN_H, math.min(MAX_H, math.floor(targetH + 0.5)))
    if not sizing and math.abs((panel:GetHeight() or targetH) - targetH) > 1 then
      panel:SetHeight(targetH)
    end
    local avail = math.max(0, targetH - headerH - 18)
    maxVisible = math.max(1, math.floor(avail / ROW_HEIGHT))
  else
    maxVisible = DEFAULT_MAX_ITEMS
  end

  local maxOffset = math.max(0, #items - maxVisible)
  scrollOffset = math.min(math.max(scrollOffset, 0), maxOffset)

  local rowW = curW - (#items > maxVisible and 34 or 26)
  local shown = math.min(#items - scrollOffset, maxVisible)
  if shown < 0 then shown = 0 end

  for i = 1, shown do
    local entry = items[scrollOffset + i]
    local row = GetLootRow(i)
    row._itemID = entry.id
    row._itemCount = entry.item.count
    row._itemName = entry.item.name
    row._itemQuality = entry.item.quality
    if row._w ~= rowW then
      row._w = rowW
      row:SetWidth(rowW)
    end
    local yOff = -6 - (i - 1) * ROW_HEIGHT
    if row._yOff ~= yOff then
      row._yOff = yOff
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", panel.value, "BOTTOMLEFT", 0, yOff)
    end
    if row._icon ~= entry.item.icon then
      row._icon = entry.item.icon
      row.icon:SetTexture(entry.item.icon)
    end
    local text = "|cff" .. (QUALITY[entry.item.quality or 1] or "ffffff") .. (entry.item.name or "?")
      .. "|r x" .. entry.item.count
    SetIfChanged(row.text, "_txt", text)
    if not row:IsShown() then row:Show() end
  end
  for i = shown + 1, #panel.rows do
    local r = panel.rows[i]
    if r:IsShown() then r:Hide() end
  end

  local moreY = -6 - shown * ROW_HEIGHT
  if panel.more._yOff ~= moreY then
    panel.more._yOff = moreY
    panel.more:ClearAllPoints()
    panel.more:SetPoint("TOPLEFT", panel.value, "BOTTOMLEFT", 0, moreY)
  end
  local moreText = (#items > maxVisible)
    and string.format("%d-%d of %d (scroll)", scrollOffset + 1, scrollOffset + shown, #items)
    or ""
  SetIfChanged(panel.more, "_txt", moreText)
  if panel.scrollBar then
    panel.scrollBar:SetTrackHeight(math.max(24, shown * ROW_HEIGHT))
    panel.scrollBar:Sync(scrollOffset, maxVisible, #items)
  end

  if not sizing and not customSize then
    local wantH = headerH + shown * ROW_HEIGHT + (#items > maxVisible and 14 or 0)
    if math.abs((panel:GetHeight() or 0) - wantH) > 0.5 then
      panel:SetHeight(wantH)
    end
  end
end

panel:SetScript("OnMouseWheel", function(_, delta)
  if ns.db and ns.db.trackerCompact then return end
  scrollOffset = scrollOffset - delta * (IsShiftKeyDown and IsShiftKeyDown() and 6 or 2)
  Refresh()
end)

panel.resizeBtn:SetScript("OnMouseDown", function(_, button)
  if button == "LeftButton" and not (ns.db and ns.db.trackerCompact) then
    sizing = true
    panel:StartSizing("BOTTOMRIGHT")
  end
end)
panel.resizeBtn:SetScript("OnMouseUp", function(_, button)
  if button == "LeftButton" and sizing then
    sizing = false
    panel:StopMovingOrSizing()
    local w = math.max(MIN_W, math.min(MAX_W, math.floor((panel:GetWidth() or 248) + 0.5)))
    local h = math.max(MIN_H, math.min(MAX_H, math.floor((panel:GetHeight() or MIN_H) + 0.5)))
    ns.db.trackerSize = { w, h }
    Refresh()
  end
end)
panel.resizeBtn:SetScript("OnClick", function(_, button)
  if button == "RightButton" then
    ns.db.trackerSize = nil
    scrollOffset = 0
    Refresh()
  end
end)
panel:SetScript("OnSizeChanged", function()
  if sizing then Refresh() end
end)
panel:HookScript("OnHide", function()
  if sizing then
    sizing = false
    panel:StopMovingOrSizing()
  end
  if resetConfirm and resetConfirm:IsShown() then
    resetConfirm:Hide()
  end
end)

local function PauseClock(isAuto)
  if not session then return end
  if runningSince then
    session.elapsed = Elapsed()
    runningSince = nil
  end
  paused = true
  autoPaused = isAuto and true or false
  Refresh()
end

local function ResumeClock()
  if not session then return end
  paused = false
  autoPaused = false
  lastActivity = GetTime()
  if Started() and not runningSince then
    runningSince = GetTime()
  end
  Refresh()
end

function ns.ToggleSessionPause()
  if not session then return end
  if paused then
    ResumeClock()
  else
    PauseClock(false)
  end
end

local function PlacePanel()
  panel:ClearAllPoints()
  local p = ns.db.trackerPoint
  if type(p) == "table" and type(p[1]) == "string" and type(p[2]) == "number" and type(p[3]) == "number" then
    panel:SetPoint(p[1], UIParent, p[1], p[2], p[3])
  else
    panel:SetPoint("RIGHT", UIParent, "RIGHT", -40, 120)
  end
end

local function UpdateShown()
  local show = ns.db and ns.db.tracker
  if show and not panel:IsShown() then
    PlacePanel()
    panel:Show()
  elseif not show then
    panel:Hide()
  end
  Refresh()
end

---------------------------------------------------------------------------
-- Counting
---------------------------------------------------------------------------

function ns.OnGathered(name, continent, x, y)
  if not session then return end
  local now = GetTime()
  lastActivity = now
  if paused then ResumeClock() end
  if lastNode and lastNode.name == name and lastNode.continent == continent and x
      and (lastNode.x - x) ^ 2 + (lastNode.y - y) ^ 2 < SAME_NODE and now - lastNode.time < 120 then
    lastNode.time = now
    return
  end
  lastNode = { name = name, continent = continent, x = x or 0, y = y or 0, time = now }
  session.nodes = session.nodes + 1
  local z = EnsureZone(CurrentZoneName())
  z.nodes = z.nodes + 1
  runningSince = runningSince or now
  Refresh()
end

local lootCountedForCast = false
local lootPrintedForCast = false
local pendingChatLoot, chatLootScheduled = {}, false

function ns.OnGatherStarted()
  ns.lastGatherCastTime = GetTime()
  lootCountedForCast = false
  lootPrintedForCast = false
end

local function PrintChatLootSummary(parts, nodeTotal)
  if not (ns.db and ns.db.chatLootValue and ns.Print) or not parts or #parts == 0 then return end
  local sessionVal = RecalcValue() or 0
  if sessionVal < nodeTotal then sessionVal = nodeTotal end
  local itemsText = table.concat(parts, ", ")
  if nodeTotal > 0 then
    ns.Print(string.format("Loot: %s \226\128\148 %s  |cffaaaaaa(Session: %s)|r",
      itemsText, FormatMoney(nodeTotal, true), FormatMoney(sessionVal, true)))
  elseif sessionVal > 0 then
    ns.Print(string.format("Loot: %s  |cffaaaaaa(Session: %s)|r",
      itemsText, FormatMoney(sessionVal, true)))
  else
    ns.Print("Loot: " .. itemsText)
  end
  lootPrintedForCast = true
end

local function CountLootInner()
  local count = (GetNumLootItems and GetNumLootItems()) or 0
  local zoneValue = 0
  local foundAny = false
  local chatParts = (ns.db and ns.db.chatLootValue) and {} or nil
  for slot = 1, count do
    local link = GetLootSlotLink(slot)
    local id = ns.ItemIDFromLink(link)
    if id then
      foundAny = true
      local icon, name, quantity, _, quality = GetLootSlotInfo(slot)
      local qty = tonumber(quantity) or 1
      local item = session.loot[id]
      if not item then
        item = { count = 0 }
        session.loot[id] = item
      end
      item.count = item.count + qty
      item.icon, item.name = icon or item.icon, name or item.name
      item.quality = tonumber(quality) or item.quality
      local p = ItemPrice(id) or 0
      zoneValue = zoneValue + p * qty
      if chatParts then
        chatParts[#chatParts + 1] = qty > 1 and (link .. "x" .. qty) or link
      end
    end
  end
  if foundAny then
    lootCountedForCast = true
    local now = GetTime()
    lastActivity = now
    if paused then ResumeClock() end
    runningSince = runningSince or now
  end
  if zoneValue > 0 then
    local z = EnsureZone(CurrentZoneName())
    z.value = (z.value or 0) + zoneValue
  end
  if chatParts and #chatParts > 0 then
    PrintChatLootSummary(chatParts, zoneValue)
  end
end

-- Locale-safe self-loot patterns for CHAT_MSG_LOOT fallback (fast Auto-Loot addons,
-- Skinning, Fishing, or clients where LOOT_READY fires before UNIT_SPELLCAST_SUCCEEDED).
local SELF_LOOT_PATTERNS = {}
local function BuildSelfLootPatterns()
  wipe(SELF_LOOT_PATTERNS)
  local globals = {
    "LOOT_ITEM_SELF_MULTIPLE",
    "LOOT_ITEM_SELF",
    "LOOT_ITEM_PUSHED_SELF_MULTIPLE",
    "LOOT_ITEM_PUSHED_SELF",
  }
  for i = 1, #globals do
    local pat = ns.FormatToPattern(_G[globals[i]], true)
    if pat then SELF_LOOT_PATTERNS[#SELF_LOOT_PATTERNS + 1] = pat end
  end
  if #SELF_LOOT_PATTERNS == 0 then
    SELF_LOOT_PATTERNS[1] = "^You receive loot: (.+)%.?$"
  end
end

local function IsSelfLootMessage(msg)
  if not ns.Readable(msg) then return false end
  if #SELF_LOOT_PATTERNS == 0 then BuildSelfLootPatterns() end
  for i = 1, #SELF_LOOT_PATTERNS do
    if msg:find(SELF_LOOT_PATTERNS[i]) then return true end
  end
  return false
end

local function FlushChatLoot()
  chatLootScheduled = false
  if #pendingChatLoot == 0 then return end
  if lootPrintedForCast or not (ns.db and ns.db.chatLootValue and ns.Print) then
    wipe(pendingChatLoot)
    return
  end
  local parts, nodeTotal = {}, 0
  local recordToSession = session and not lootCountedForCast
  for i = 1, #pendingChatLoot do
    local e = pendingChatLoot[i]
    parts[i] = e.qty > 1 and (e.link .. "x" .. e.qty) or e.link
    nodeTotal = nodeTotal + e.value
    if recordToSession then
      local item = session.loot[e.id]
      if not item then
        item = { count = 0 }
        session.loot[e.id] = item
      end
      item.count = item.count + e.qty
      if not item.name then
        local getInfo = ns.GetItemInfo
        if getInfo then
          local ok, n, _, q, _, _, _, _, _, _, ic = pcall(getInfo, e.id)
          if ok and n then
            item.name = n
            item.quality = tonumber(q) or item.quality
            item.icon = ic or item.icon
          end
        end
        item.name = item.name or e.link:match("%[(.-)%]")
      end
    end
  end
  wipe(pendingChatLoot)
  if recordToSession then
    lootCountedForCast = true
    local now = GetTime()
    lastActivity = now
    if paused then ResumeClock() end
    runningSince = runningSince or now
    if nodeTotal > 0 then
      local z = EnsureZone(CurrentZoneName())
      z.value = (z.value or 0) + nodeTotal
    end
    lootVersion = lootVersion + 1
    Refresh()
  end
  PrintChatLootSummary(parts, nodeTotal)
  ns.lastGatherCastTime = nil
end

local function OnChatLoot(msg)
  if not (ns.db and ns.db.chatLootValue) then return end
  if lootPrintedForCast then return end
  local recent = ns.lastGatherCastTime and (GetTime() - ns.lastGatherCastTime) <= 10
  if not recent then return end
  if not IsSelfLootMessage(msg) then return end
  local link = msg:match("(|c%x+|Hitem:%d+:.-|h%[.-%]|h|r)") or msg:match("(|Hitem:%d+:.-|h%[.-%]|h)")
  if not link then return end
  local id = ns.ItemIDFromLink(link)
  if not id then return end
  local qty = tonumber(msg:match("|h|r%s*[xX\195\151](%d+)") or msg:match("|h%s*[xX\195\151](%d+)")) or 1
  local unitPrice = ItemPrice(id) or 0
  pendingChatLoot[#pendingChatLoot + 1] = { link = link, id = id, qty = qty, value = unitPrice * qty }
  if not chatLootScheduled then
    chatLootScheduled = true
    if C_Timer and C_Timer.After then
      C_Timer.After(0.25, FlushChatLoot)
    else
      FlushChatLoot()
    end
  end
end

local function CountLoot()
  pcall(CountLootInner)
  lootVersion = lootVersion + 1
  Refresh()
end

function ns.OnGatherLoot()
  if session then CountLoot() end
end

local function ResetSessionState(silent)
  ns.db.session = NewSession()
  session = ns.db.session
  lastNode, runningSince, paused, autoPaused, lastActivity, scrollOffset = nil, nil, false, false, 0, 0
  lootVersion = lootVersion + 1
  Refresh()
  if not silent then
    ns.Print("New gathering session started.")
  end
end

function ns.ResetSession()
  ResetSessionState(false)
end

local function ReadIsFishingLoot()
  return IsFishingLoot and IsFishingLoot()
end

local fishingLootDone = false
local handledInitialLogin = false

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("LOOT_READY")
events:RegisterEvent("LOOT_OPENED")
events:RegisterEvent("LOOT_CLOSED")
events:RegisterEvent("CHAT_MSG_LOOT")
if not pcall(events.RegisterUnitEvent, events, "UNIT_SPELLCAST_CHANNEL_START", "player") then
  events:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
end
events:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
  if event == "PLAYER_LOGIN" then
    BuildSelfLootPatterns()
    fishSpellName = (ns.GetSpellName and ns.GetSpellName(7620)) or "Fishing"
    ns.db.session = ns.db.session or NewSession()
    session = ns.db.session
    session.elapsed = session.elapsed or 0
    session.nodes = session.nodes or 0
    session.catches = session.catches or 0
    session.loot = session.loot or {}
    session.order = session.order or {}
    session.zones = session.zones or {}
    lastActivity = GetTime()
    if Started() then runningSince = lastActivity end
    UpdateShown()
  elseif event == "PLAYER_ENTERING_WORLD" then
    if not handledInitialLogin then
      handledInitialLogin = true
      if ns.db and ns.db.trackerResetOnLogout ~= false then
        local isInitialLogin, isReloadingUi = arg1, arg2
        local shouldReset = isInitialLogin == true
          or (isInitialLogin == nil and isReloadingUi == nil
            and (not session or not session.logoutTime or (time() - session.logoutTime) > 15))
        if shouldReset then
          ResetSessionState(true)
        end
      end
    end
  elseif event == "PLAYER_LOGOUT" and session then
    session.elapsed = Elapsed()
    session.logoutTime = time()
    runningSince = nil
  elseif event == "LOOT_CLOSED" then
    fishingLootDone = false
    if lootPrintedForCast then ns.lastGatherCastTime = nil end
  elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
    if arg1 == "player" then
      fishingLootDone = false
      local castName = arg3 and ns.GetSpellName and ns.GetSpellName(arg3)
      if not arg3 or castName == fishSpellName then
        ns.OnGatherStarted("fish")
      end
    end
  elseif event == "CHAT_MSG_LOOT" then
    pcall(OnChatLoot, arg1)
  elseif (event == "LOOT_READY" or event == "LOOT_OPENED") and session and not fishingLootDone then
    local ok, fishing = pcall(ReadIsFishingLoot)
    if ok and fishing then
      local numItems = (GetNumLootItems and GetNumLootItems()) or 0
      if numItems > 0 then
        fishingLootDone = true
        lastActivity = GetTime()
        if paused then ResumeClock() end
        session.catches = session.catches + 1
        local z = EnsureZone(CurrentZoneName())
        z.catches = z.catches + 1
        runningSince = runningSince or lastActivity
        ns.OnGatherStarted("fish")
        CountLoot()
      else
        ns.OnGatherStarted("fish")
      end
    end
  end
end)

-- Only while the panel shows: update the time once a second & check AFK auto-pause.
local tick = 0
local function TrackerOnUpdate(_, elapsed)
  tick = tick + elapsed
  if tick < 1 then return end
  tick = 0
  if runningSince then
    if ns.db and ns.db.trackerAutoPause and (IsPlayerAFK() or (lastActivity > 0 and (GetTime() - lastActivity) >= IDLE_PAUSE_SEC)) then
      PauseClock(true)
      return
    end
    RefreshClock()
  end
end
panel:HookScript("OnShow", function(self)
  tick = 0
  self:SetScript("OnUpdate", TrackerOnUpdate)
end)
panel:HookScript("OnHide", function(self)
  self:SetScript("OnUpdate", nil)
end)

ns.TrackerSettingsChanged = UpdateShown
