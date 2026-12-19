local _, ns = ...
local S = ns.Skin

-- Passive guild/party spot sharing + compact text Export/Import dialog.
-- Opt-in (db.shareSpots = false by default), rate-limited, and never uses
-- UISpecialFrames (taint-safe in Gamepad Mode).

local PREFIX = "GLABELS1"
local SEND_COOLDOWN = 3
local CAT_TO_CODE = { herb = "h", ore = "o", fish = "f", treasure = "t" }
local CODE_TO_CAT = { h = "herb", o = "ore", f = "fish", t = "treasure" }

local lastSendTime = 0
local recentSent, recentSentCount = {}, 0
ns.syncReceived = 0

function ns.SyncReceivedCount()
  return ns.syncReceived or 0
end

-- 1.15.4: limits on what other players can send us.
local PER_SENDER = 20        -- messages per sender ...
local PER_WINDOW = 60        -- ... per this many seconds
local SESSION_CAP = 1000     -- new shared spots accepted per session
local STORE_CAP = 20000      -- no shared spots once this many are saved
local senders = {}           -- sender -> { start, count }
local storedCount            -- spots saved (all of them, recounted every minute)
local storedAt = 0
local redrawPending = false

local function CountStored()
  if ns.CountSpots then
    local _, total = ns.CountSpots()
    return total
  end
  return 0
end

local function AllowSender(sender, now)
  local key = type(sender) == "string" and sender or "?"
  local entry = senders[key]
  if not entry or now - entry.start >= PER_WINDOW then
    -- forget old senders so this table never grows without end
    for k, e in pairs(senders) do
      if now - e.start >= PER_WINDOW then senders[k] = nil end
    end
    entry = { start = now, count = 0 }
    senders[key] = entry
  end
  entry.count = entry.count + 1
  return entry.count <= PER_SENDER
end

-- One redraw for a burst of shared spots, not one per message.
local function RedrawSoon()
  if redrawPending then return end
  redrawPending = true
  local function Go()
    redrawPending = false
    if ns.NotifySpotsChanged then ns.NotifySpotsChanged() end
  end
  if C_Timer and C_Timer.After then C_Timer.After(2, Go) else Go() end
end

local function SendAddon(prefix, msg, channel)
  if C_ChatInfo and C_ChatInfo.SendAddonMessage then
    pcall(C_ChatInfo.SendAddonMessage, prefix, msg, channel)
  elseif SendAddonMessage then
    pcall(SendAddonMessage, prefix, msg, channel)
  end
end

local function IsOwnSender(sender)
  if type(sender) ~= "string" then return false end
  local me = UnitName and UnitName("player")
  if type(me) ~= "string" or me == "" then return false end
  local short = sender:match("^([^%-]+)") or sender
  return short == me
end

-- Core.lua: called when a brand-new spot is learned locally (never when fromSync).
function ns.OnSyncNewSpot(continent, x, y, name, category, cave)
  if not (ns.db and ns.db.shareSpots) then return end
  if InCombatLockdown and InCombatLockdown() == true then return end
  local code = CAT_TO_CODE[category]
  if not code or type(continent) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then return end
  if type(name) ~= "string" or name == "" or #name > 80 or name:find("[|;\r\n]") then return end

  local now = GetTime and GetTime() or 0
  if now - lastSendTime < SEND_COOLDOWN then return end
  local dedupKey = string.format("%d:%.0f:%.0f:%s:%s", continent, x / 10, y / 10, code, name)
  if recentSent[dedupKey] and (now - recentSent[dedupKey]) < 300 then return end
  if not recentSent[dedupKey] then
    recentSentCount = recentSentCount + 1
    if recentSentCount > 32 then
      local remaining = 0
      for k, t in pairs(recentSent) do
        if now - t >= 300 then
          recentSent[k] = nil
        else
          remaining = remaining + 1
        end
      end
      recentSentCount = remaining
    end
  end
  recentSent[dedupKey] = now
  lastSendTime = now

  local msg = string.format("S|%d|%.1f|%.1f|%s|%d|%s", continent, x, y, code, cave and 1 or 0, name)
  if IsInGroup and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
    SendAddon(PREFIX, msg, "INSTANCE_CHAT")
  elseif IsInGroup and IsInGroup() then
    SendAddon(PREFIX, msg, IsInRaid and IsInRaid() and "RAID" or "PARTY")
  end
  if IsInGuild and IsInGuild() then
    SendAddon(PREFIX, msg, "GUILD")
  end
end

local function HandleIncoming(msg, sender)
  if not (ns.db and ns.db.shareSpots) then return end
  if not (ns.Readable and ns.Readable(msg)) then return end
  if IsOwnSender(sender) then return end
  if type(msg) ~= "string" or #msg > 255 then return end
  local now = GetTime and GetTime() or 0
  if not AllowSender(sender, now) then return end
  if ns.syncReceived >= SESSION_CAP then return end
  local tag, cStr, xStr, yStr, code, caveStr, name = msg:match("^(%u)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|(.+)$")
  if tag ~= "S" then return end
  local continent, x, y = tonumber(cStr), tonumber(xStr), tonumber(yStr)
  local category = CODE_TO_CAT[code]
  if not continent or not x or not y or not category then return end
  if not ns.ValidSpot(continent, x, y) then return end
  if caveStr ~= "0" and caveStr ~= "1" then return end
  if #name == 0 or #name > 80 or name:find("[%c|;]") then return end
  local canon = ns.Canon and ns.Canon(name) or name
  if not ns.NODES[canon] and not ns.db.learned[canon] then
    -- Only accept known nodes or already learned names from peers.
    return
  end
  if not storedCount or now - storedAt > 60 then
    storedCount, storedAt = CountStored(), now
  end
  if storedCount >= STORE_CAP then return end
  local cave = (caveStr == "1") and true or nil
  ns.bulkImport = true -- no redraw per spot (see RedrawSoon)
  local ok, _, isNew = pcall(ns.AddSighting, continent, x, y, canon, category, false, cave, true)
  ns.bulkImport = nil
  if ok and isNew then
    ns.syncReceived = ns.syncReceived + 1
    storedCount = storedCount + 1
    RedrawSoon()
  end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("CHAT_MSG_ADDON")
events:SetScript("OnEvent", function(_, event, arg1, arg2, _, arg4)
  if event == "PLAYER_LOGIN" then
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
      pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX)
    elseif RegisterAddonMessagePrefix then
      pcall(RegisterAddonMessagePrefix, PREFIX)
    end
  elseif event == "CHAT_MSG_ADDON" and arg1 == PREFIX then
    pcall(HandleIncoming, arg2, arg4)
  end
end)

---------------------------------------------------------------------------
-- Compact Export / Import (GL1 format)
---------------------------------------------------------------------------

local function SpotInZone(continent, mapID, x, y)
  if not (C_Map and C_Map.GetMapPosFromWorldPos and CreateVector2D and mapID) then return true end
  return ns.WorldToMap(continent, x, y, mapID) ~= nil
end

function ns.ExportSpots(zoneOnly)
  local db = ns.db
  if not db or not db.spots then return "GL1:", 0 end
  local filterCont, filterMap, bounds
  if zoneOnly then
    filterCont = ns.PlayerWorldPos and ns.PlayerWorldPos()
    filterMap = ns.ZoneMap and ns.ZoneMap()
    if not filterCont or not filterMap then return "GL1:", 0 end
    bounds = ns.ZoneWorldBounds and ns.ZoneWorldBounds(filterMap)
  end
  local out = { "GL1:" }
  local count = 0
  local curCont
  local function EmitSpot(spot)
    local code = CAT_TO_CODE[spot.c]
    if code and (not filterMap or SpotInZone(curCont, filterMap, spot.x, spot.y)) then
      local names = {}
      for name in pairs(spot.n or {}) do
        if type(name) == "string" and name ~= "" and not name:find("[|,;\r\n]") then
          names[#names + 1] = name
        end
      end
      if #names > 0 then
        table.sort(names)
        count = count + 1
        out[#out + 1] = string.format("%d,%.1f,%.1f,%s,%d,%s",
          curCont, spot.x, spot.y, code, spot.cave and 1 or 0, table.concat(names, "|"))
      end
    end
  end
  for continent in pairs(db.spots) do
    if not filterCont or continent == filterCont then
      curCont = continent
      ns.ForEachSpotInBounds(continent, bounds, EmitSpot)
    end
  end
  if count == 0 then return "GL1:", 0 end
  return "GL1:" .. table.concat(out, ";", 2), count
end

local function ParseImportEntry(entry)
  local cStr, xStr, yStr, code, caveStr, nameList = entry:match("^([^,]+),([^,]+),([^,]+),([^,]+),([^,]+),(.+)$")
  local continent, x, y = tonumber(cStr), tonumber(xStr), tonumber(yStr)
  local category = CODE_TO_CAT[code]
  if not (continent and x and y and category and nameList and ns.ValidSpot(continent, x, y)) then
    return nil
  end
  local names = {}
  for rawName in nameList:gmatch("[^|]+") do
    if #rawName > 0 and #rawName <= 80 and not rawName:find("[%c]") then
      names[#names + 1] = ns.Canon and ns.Canon(rawName) or rawName
    end
  end
  if #names == 0 then return nil end
  local cave = (caveStr == "1") and true or nil
  return continent, x, y, category, cave, names
end

-- Pure read-only dry-run preview (never mutates db.spots or db.learned).
function ns.PreviewImportSpots(raw)
  local res = { empty = false, badHeader = false, added = 0, existing = 0, invalid = 0, newNames = 0 }
  if type(raw) ~= "string" then
    res.empty = true
    return res
  end
  local body = ns.Trim(raw)
  if body == "" then
    res.empty = true
    return res
  end
  if body:sub(1, 4) ~= "GL1:" then
    res.badHeader = true
    res.invalid = 1
    return res
  end
  body = body:sub(5)
  if body == "" then
    res.empty = true
    return res
  end
  local seenNew, seenNames = {}, {}
  for entry in body:gmatch("[^;]+") do
    local continent, x, y, category, _, names = ParseImportEntry(entry)
    if continent then
      local spotAdded = false
      for i = 1, #names do
        local name = names[i]
        if not ns.NODES[name] and not (ns.db and ns.db.learned and ns.db.learned[name]) and not seenNames[name] then
          seenNames[name] = true
          res.newNames = res.newNames + 1
        end
        local key = continent .. ":" .. category .. ":" .. math.floor(x / (ns.CELL or 50)) .. ":" .. math.floor(y / (ns.CELL or 50)) .. ":" .. name
        local existsInDB = ns.HasSpotAt and ns.HasSpotAt(continent, x, y, category, name) or false
        if not existsInDB and not seenNew[key] then
          seenNew[key] = true
          spotAdded = true
        end
      end
      if spotAdded then res.added = res.added + 1 else res.existing = res.existing + 1 end
    else
      res.invalid = res.invalid + 1
    end
  end
  return res
end

function ns.ImportSpots(raw)
  if type(raw) ~= "string" then return 0, 0, 0 end
  local body = ns.Trim(raw)
  if body:sub(1, 4) ~= "GL1:" then return 0, 0, 1 end
  body = body:sub(5)
  if body == "" then return 0, 0, 0 end

  local added, existing, invalid = 0, 0, 0
  ns.bulkImport = true
  local ok, err = pcall(function()
    for entry in body:gmatch("[^;]+") do
      local continent, x, y, category, cave, names = ParseImportEntry(entry)
      if continent then
        local spotAdded = false
        for i = 1, #names do
          local name = names[i]
          if not ns.NODES[name] and not ns.db.learned[name] then
            ns.db.learned[name] = category
            ns.namesVersion = (ns.namesVersion or 0) + 1
          end
          local _, isNew = ns.AddSighting(continent, x, y, name, category, false, cave, true)
          if isNew then spotAdded = true end
        end
        if spotAdded then added = added + 1 else existing = existing + 1 end
      else
        invalid = invalid + 1
      end
    end
  end)
  ns.bulkImport = nil
  if not ok then ns.Print("Import stopped: " .. tostring(err)) end
  if ns.OnSpotsChanged then ns.OnSpotsChanged() end
  return added, existing, invalid
end

---------------------------------------------------------------------------
-- Wooden Export / Import Dialog (no UISpecialFrames)
---------------------------------------------------------------------------

local dialog

local function RefreshSyncBadge(f)
  if not f or not f.syncBadge then return end
  local on = ns.db and ns.db.shareSpots and true or false
  local rx = ns.SyncReceivedCount and ns.SyncReceivedCount() or 0
  if on then
    f.syncBadge:SetText(string.format("Guild/Party Sync: |cff40e040ON|r  (%d received)", rx))
  else
    f.syncBadge:SetText("Guild/Party Sync: |cffaaaaaaOFF|r")
  end
end

local function UpdateImportPreview(f, overrideText)
  if not f then return end
  if f._suppressPreview then return end
  local preview = ns.PreviewImportSpots(f.edit:GetText())
  if overrideText then
    f.status:SetText(overrideText)
  elseif preview.empty then
    f.status:SetText("Paste a GL1: string to preview before importing, or click Export zone / Export all.")
  elseif preview.badHeader then
    f.status:SetText("|cffff6060Invalid format: expected a string starting with GL1:|r")
  else
    local msg = string.format("Preview: |cff40e040+%d new|r, %d already saved", preview.added, preview.existing)
    if preview.invalid > 0 then
      msg = msg .. string.format(", |cffff6060%d invalid|r", preview.invalid)
    end
    if preview.newNames > 0 then
      msg = msg .. string.format(" (%d new node name%s)", preview.newNames, preview.newNames == 1 and "" or "s")
    end
    f.status:SetText(msg .. ".")
  end
  if S.SetControlEnabled then
    S.SetControlEnabled(f.impBtn, (not preview.empty) and (not preview.badHeader) and preview.added > 0)
  end
end

local function PopulateExport(f, zoneOnly)
  local str, n = ns.ExportSpots(zoneOnly)
  f._suppressPreview = true
  f.edit:SetText(str)
  f._suppressPreview = false
  f.edit:HighlightText()
  f.edit:SetFocus()
  local msg
  if zoneOnly then
    if n == 0 then
      msg = "Exported |cffffffff0|r spots from this zone (none saved here or inside an instance)."
    else
      msg = string.format("Exported |cffffffff%d|r spots from this zone. Press Ctrl+C to copy.", n)
    end
  else
    msg = string.format("Exported |cffffffff%d|r total spots. Press Ctrl+C to copy.", n)
    if n > 2000 then
      msg = msg .. " (Large string — wait a moment after Ctrl+C.)"
    end
  end
  f.status:SetText(msg)
  if S.SetControlEnabled then S.SetControlEnabled(f.impBtn, false) end
end

local function BuildDialog()
  local f = S.Dialog("GatherLabelsSyncDialog", 480, 360, "Import & Export Spots", {
    offsetY = 20, movable = true, closeButton = true,
  })

  local help = S.Help(f, "Copy a GL1 string to back up or share spots, or paste one below to preview before importing.", 448)
  help:SetPoint("TOPLEFT", 16, -38)

  f.syncBadge = S.Help(f, "", 448)
  f.syncBadge:SetPoint("TOPLEFT", 16, -54)

  local clearBtn = S.Button(f, "Clear", 58, "Clear", "Empty the text box.")
  clearBtn:SetPoint("TOPLEFT", 14, -74)
  clearBtn:SetScript("OnClick", function()
    f.edit:SetText("")
    f.edit:SetFocus()
    UpdateImportPreview(f)
  end)

  local selBtn = S.Button(f, "Select All", 78, "Select All", "Highlight the entire string for copying.")
  selBtn:SetPoint("LEFT", clearBtn, "RIGHT", 6, 0)
  selBtn:SetScript("OnClick", function()
    f.edit:HighlightText()
    f.edit:SetFocus()
  end)

  local box = S.Box(f)
  box:SetPoint("TOPLEFT", 14, -100)
  box:SetPoint("BOTTOMRIGHT", -14, 62)

  local scroll = CreateFrame("ScrollFrame", "GatherLabelsSyncScroll", box, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 8, -8)
  scroll:SetPoint("BOTTOMRIGHT", -28, 8)

  local edit = CreateFrame("EditBox", nil, scroll)
  edit:SetMultiLine(true)
  edit:SetAutoFocus(false)
  edit:SetFontObject("ChatFontNormal")
  edit:SetWidth(408)
  edit:SetMaxLetters(0)
  edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  edit:HookScript("OnTextChanged", function() UpdateImportPreview(f) end)
  scroll:SetScrollChild(edit)
  f.edit = edit

  box:EnableMouse(true)
  box:SetScript("OnMouseDown", function() edit:SetFocus() end)

  f.status = S.Help(f, "", 450)
  f.status:SetPoint("BOTTOMLEFT", 16, 40)

  local expZone = S.Button(f, "Export zone", 94, "Export zone", "Export saved spots in your current zone.")
  expZone:SetPoint("BOTTOMLEFT", 14, 10)
  expZone:SetScript("OnClick", function() PopulateExport(f, true) end)

  local expAll = S.Button(f, "Export all", 88, "Export all", "Export every saved spot on your account.")
  expAll:SetPoint("LEFT", expZone, "RIGHT", 6, 0)
  expAll:SetScript("OnClick", function() PopulateExport(f, false) end)

  local impBtn = S.Button(f, "Apply Import", 104, "Apply Import", "Merge previewed GL1 spots into your saved spots (duplicates and invalid lines are skipped).")
  impBtn:SetPoint("LEFT", expAll, "RIGHT", 6, 0)
  impBtn:SetScript("OnClick", function()
    local added, existing, invalid = ns.ImportSpots(edit:GetText())
    if invalid > 0 and added == 0 and existing == 0 then
      f.status:SetText("|cffff6060Invalid format. Expected a string starting with GL1:|r")
    else
      local msg = string.format("Imported |cff40e040%d|r new spots (%d already saved", added, existing)
      if invalid > 0 then
        msg = msg .. string.format(", |cffff6060%d invalid skipped|r", invalid)
      end
      msg = msg .. ")."
      f.status:SetText(msg)
      ns.Print(msg)
    end
    RefreshSyncBadge(f)
    if S.SetControlEnabled then S.SetControlEnabled(impBtn, false) end
  end)
  f.impBtn = impBtn

  local doneBtn = S.Button(f, CLOSE or "Close", 72)
  doneBtn:SetPoint("BOTTOMRIGHT", -14, 10)
  doneBtn:SetScript("OnClick", function() f:Hide() end)

  dialog = f
  return f
end

function ns.ShowSyncDialog(mode)
  local f = dialog or BuildDialog()
  RefreshSyncBadge(f)
  f:Show()
  if mode == "export" then
    PopulateExport(f, true)
  else
    f._suppressPreview = true
    f.edit:SetText("")
    f._suppressPreview = false
    f.edit:SetFocus()
    UpdateImportPreview(f)
  end
end
