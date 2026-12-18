local _, ns = ...

-- Gathering skill: what each node needs (Nodes.lua) against what you have.
--   * Hovering an icon on the minimap, or a node in the world, shows the
--     skill it needs and yours, coloured like the game does.
--   * "Hide nodes my skill is too low for" leaves those off the minimap and
--     out of the farming route.

local SKILL_LINE = { herb = 182, ore = 186, skin = 393, fish = 356, lockpicking = 633 }
local SKILL_SPELL = { herb = 2366, ore = 2575, skin = 8613, fish = 7620, lockpicking = 1804 }
local SKILL_NAME = { herb = "Herbalism", ore = "Mining", skin = "Skinning", fish = "Fishing", lockpicking = "Lockpicking" }


local localizedSkillCache, localizedSkillLower = {}, {}
local function LocalizedSkillName(category)
  local cached = localizedSkillCache[category]
  if cached then return cached end
  local resolved
  if C_SkillInfo and C_SkillInfo.GetSkillLineInfoByID then
    local ok, info = pcall(C_SkillInfo.GetSkillLineInfoByID, SKILL_LINE[category])
    if ok and type(info) == "table" and ns.Readable(info.name) and info.name ~= "" then
      resolved = info.name
    end
  end
  if not resolved then
    local id = SKILL_SPELL[category]
    if id and ns.GetSpellName then
      local n = ns.GetSpellName(id)
      if ns.Readable(n) and n ~= "" then resolved = n end
    end
  end
  resolved = resolved or SKILL_NAME[category]
  localizedSkillCache[category] = resolved
  if type(resolved) == "string" then
    localizedSkillLower[category] = resolved:lower()
  end
  return resolved
end

local function LocalizedSkillLower(category)
  if not localizedSkillLower[category] then
    local name = LocalizedSkillName(category)
    localizedSkillLower[category] = type(name) == "string" and name:lower() or ""
  end
  return localizedSkillLower[category]
end

local cache, cacheTime = {}, 0
local drawnCache, tooLowCache, greyCache = {}, {}, {}

function ns.InvalidateSkillCaches()
  wipe(drawnCache)
  wipe(tooLowCache)
  wipe(greyCache)
end

-- Retail split gathering into a skill per expansion and dropped most node
-- requirements, so the numbers only make sense on Classic and WoW Forever.
function ns.SkillApplies()
  return not ns.IS_RETAIL
end

-- Hoisted API readers (zero per-call closure or table allocations).
local function ReadSkillLinesAPI(id)
  local count = C_SkillInfo.GetNumSkillLines()
  for i = 1, count do
    local line = C_SkillInfo.GetSkillLineInfo(i)
    if line and line.skillID == id then
      return line.rank + (line.modifier or 0), true
    end
  end
  return count > 0 and 0 or nil, false
end

local function ReadProfessionsAPI(id)
  local p1, p2 = GetProfessions()
  if p1 and p1 > 0 then
    local _, _, level, _, _, _, line, modifier = GetProfessionInfo(p1)
    if line == id then return level + (modifier or 0) end
  end
  if p2 and p2 > 0 then
    local _, _, level, _, _, _, line, modifier = GetProfessionInfo(p2)
    if line == id then return level + (modifier or 0) end
  end
  return 0
end

-- Your skill (with bonuses from gear) in one gathering profession: a number,
-- 0 if you don't have it, nil if the game won't say.
local function ReadSkill(category)
  local id = SKILL_LINE[category]
  if not id then return end
  if C_SkillInfo and C_SkillInfo.GetNumSkillLines then
    local ok, info = pcall(C_SkillInfo.GetSkillLineInfoByID, id)
    if ok and type(info) == "table" and info.rank then return info.rank + (info.modifier or 0) end
    local okList, rank, found = pcall(ReadSkillLinesAPI, id)
    if okList and (found or rank ~= nil) then return rank end
  end
  if GetProfessions and GetProfessionInfo then
    local ok, rank = pcall(ReadProfessionsAPI, id)
    if ok then return rank end
  end
  if GetNumSkillLines and GetSkillLineInfo then
    local targetName = LocalizedSkillName(category)
    for i = 1, GetNumSkillLines() do
      local name, isHeader, _, rank, temp, modifier = GetSkillLineInfo(i)
      if not isHeader and (name == SKILL_NAME[category] or name == targetName) then
        return rank + (temp or 0) + (modifier or 0)
      end
    end
    return 0
  end
end

function ns.SkillRank(category)
  local now = GetTime()
  if now - cacheTime > 5 then
    local changed = false
    for k, old in pairs(cache) do
      local fresh = ReadSkill(k) or false
      if fresh ~= old then
        cache[k] = fresh
        changed = true
      end
    end
    cacheTime = now
    if changed then
      if ns.NotifyFilterChanged then
        ns.NotifyFilterChanged(false)
      elseif ns.InvalidateFilterCache then
        ns.InvalidateFilterCache()
      end
    end
  end
  if cache[category] == nil then cache[category] = ReadSkill(category) or false end
  return cache[category] or nil
end

-- Shared WoW difficulty color scale: red < need, orange +25, yellow +50, green +100, grey beyond.
local function DifficultyColor(need, have)
  if not have then return "ffffff" end
  local base = need == 1 and 0 or need
  if have < need then return "ff2020"
  elseif have < base + 25 then return "ff8040"
  elseif have < base + 50 then return "ffff00"
  elseif have < base + 100 then return "40c040"
  else return "808080" end
end

-- Skill a node needs, your skill, and the game's colour for it:
-- red too low, orange/yellow/green still gives skill points, grey no longer does.
function ns.SkillInfo(name)
  local node = ns.NODES[name]
  if not node and ns.Canon and type(name) == "string" then
    node = ns.NODES[ns.Canon(name)]
  end
  if not node or not node.skill or ns.IS_RETAIL then return end
  local need, have = node.skill, ns.SkillRank(node.category)
  return need, have, DifficultyColor(need, have), SKILL_NAME[node.category]
end

-- Classic / Forever / TBC / Wrath Skinning skill requirement by creature level.
function ns.SkinningSkillForLevel(level)
  if type(level) ~= "number" or level < 1 or level > 80 then return nil end
  if level <= 10 then return 1 end
  if level <= 20 then return (level - 10) * 10 end
  return level * 5
end

-- Expected primary leather itemID from skinning a creature of the given level
-- (or required skinning skill when creature level is unknown / boss -1).
function ns.SkinningItemForLevel(level, reqSkill)
  if type(level) == "number" and level >= 1 then
    if level <= 6  then return 2934 end   -- Ruined Leather Scraps
    if level <= 18 then return 2318 end   -- Light Leather
    if level <= 28 then return 2319 end   -- Medium Leather
    if level <= 38 then return 4234 end   -- Heavy Leather
    if level <= 48 then return 4304 end   -- Thick Leather
    if level <= 60 then return 8170 end   -- Rugged Leather
    if level <= 70 then return 21887 end  -- Knothide Leather
    if level <= 80 then return 33568 end  -- Borean Leather
    if level <= 85 then return 52976 end  -- Savage Leather
    if level <= 90 then return 72120 end  -- Exotic Leather
    return nil
  end
  if type(reqSkill) == "number" and reqSkill >= 1 then
    if reqSkill >= 475 then return 72120 end  -- Exotic Leather
    if reqSkill >= 425 then return 52976 end  -- Savage Leather
    if reqSkill >= 355 then return 33568 end  -- Borean Leather
    if reqSkill >= 305 then return 21887 end  -- Knothide Leather
    if reqSkill >= 245 then return 8170 end   -- Rugged Leather
    if reqSkill >= 195 then return 4304 end   -- Thick Leather
    if reqSkill >= 145 then return 4234 end   -- Heavy Leather
    if reqSkill >= 90  then return 2319 end   -- Medium Leather
    return 2318                               -- Light Leather
  end
  return nil
end

-- Shared skinnable tooltip line parser (used by ReadTooltipSkinInfo and Unit tooltip post-call).
local function ParseSkinLine(txt, skinWord, skinSkillLower)
  local isSkinnable, reqSkill, hasAH = false, nil, false
  if txt:find("^AH:") then hasAH = true end
  local low = txt:lower()
  if low == skinWord or low:find(skinWord, 1, true) then
    isSkinnable = true
  end
  if low:find(skinSkillLower, 1, true) or low:find("skinning", 1, true) then
    local num = tonumber(txt:match("(%d+)"))
    if num and num > 0 then reqSkill = num end
    isSkinnable = true
  end
  return isSkinnable, reqSkill, hasAH
end

-- Shared C_TooltipInfo.GetUnit line fetcher for Skinning & Lockpicking checks.
local function GetUnitTooltipLines(unit)
  unit = unit or "softinteract"
  if type(C_TooltipInfo) ~= "table" or type(C_TooltipInfo.GetUnit) ~= "function" then
    return nil
  end
  local ok, data = pcall(C_TooltipInfo.GetUnit, unit)
  if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then
    return nil
  end
  return data.lines
end

-- Reads Skinning status and optional explicit skill requirement from a unit's tooltip.
function ns.ReadTooltipSkinInfo(unit)
  local lines = GetUnitTooltipLines(unit)
  if not lines then return false, nil end
  local skinWord = type(UNIT_SKINNABLE_LEATHER) == "string" and UNIT_SKINNABLE_LEATHER:lower() or "skinnable"
  local skinSkillLower = LocalizedSkillLower("skin")
  local isSkinnable, reqSkill = false, nil
  for i = 2, #lines do
    local line = lines[i]
    local txt = type(line) == "table" and line.leftText or nil
    if ns.Readable(txt) then
      local sk, req = ParseSkinLine(txt, skinWord, skinSkillLower)
      if sk then isSkinnable = true end
      if req then reqSkill = req end
    end
  end
  return isSkinnable, reqSkill
end

-- Skinning requirement & difficulty color for a dead skinnable creature.
function ns.SkinSkillInfo(unit, level, skipTooltip)
  if ns.IS_RETAIL then return end
  local tipReq
  if not skipTooltip and unit then
    local _, req = ns.ReadTooltipSkinInfo(unit)
    tipReq = req
  end
  local need = tipReq or ns.SkinningSkillForLevel(level)
  if not need then return end
  local have = ns.SkillRank("skin")
  local color = DifficultyColor(need, have)
  local tooLow = (have ~= nil and have < need)
  return need, have, color, LocalizedSkillName("skin"), tooLow
end

-- Zone-based Fishing skill requirements (Classic / Forever / TBC / Wrath): { minSkill, noMiss }.
local FISHING_BY_MAP = {
  [1429]={1,75},[1426]={1,75},[1438]={1,75},[1411]={1,75},[1412]={1,75},[1420]={1,75},
  [1453]={1,75},[1454]={1,75},[1455]={1,75},[1456]={1,75},[1457]={1,75},[1458]={1,75},
  [1436]={55,150},[1432]={55,150},[1439]={55,150},[1413]={55,150},[1421]={55,150},
  [1433]={55,150},[1431]={55,150},[1437]={55,150},[1440]={55,150},[1424]={55,150},[1442]={55,150},
  [1434]={130,225},[1417]={130,225},[1443]={130,225},[1445]={130,225},[1435]={130,225},
  [1441]={130,225},[1416]={130,225},[1418]={130,225},
  [1446]={205,300},[1444]={205,300},[1425]={205,300},[1447]={205,300},[1448]={205,300},
  [1449]={205,300},[1422]={205,300},[1419]={205,300},[1428]={205,300},[1427]={205,300},[1450]={205,300},
  [1423]={330,425},[1430]={330,425},[1451]={330,425},[1452]={330,425},
  [1944]={280,375},[1946]={305,400},[1948]={280,375},[1949]={355,450},[1951]={380,475},
  [1952]={355,450},[1953]={380,475},[1955]={280,375},[1957]={355,450},
}
local FISHING_BY_SUBZONE = {
  ["bay of storms"] = { 330, 425 },
  ["jaguero isle"] = { 205, 300 },
  ["lake jademir"] = { 330, 425 },
}

function ns.FishingSkillInfo()
  if ns.IS_RETAIL then return end
  local entry
  if GetSubZoneText then
    local ok, sub = pcall(GetSubZoneText)
    if ok and ns.Readable(sub) and sub ~= "" then
      entry = FISHING_BY_SUBZONE[sub:lower()]
    end
  end
  if not entry then
    local mapID = ns.ZoneMap and ns.ZoneMap()
    entry = mapID and FISHING_BY_MAP[mapID] or nil
  end
  if not entry then return end
  local need, noMiss = entry[1], entry[2]
  local have = ns.SkillRank("fish")
  local color
  if have == nil then color = "ffd100"
  elseif have < need then color = "ff2020"
  elseif have >= noMiss then color = "40c040"
  elseif have >= need + math.floor((noMiss - need) * 0.5) then color = "ffff00"
  else color = "ff8040" end
  local tooLow = (have ~= nil and have < need)
  return need, have, color, LocalizedSkillName("fish"), tooLow
end

-- Reads Lockpicking requirement from softinteract tooltip for locked chests.
function ns.LockSkillInfo(unit)
  if ns.IS_RETAIL then return end
  local lines = GetUnitTooltipLines(unit)
  if not lines then return end
  local lockedWord = type(LOCKED) == "string" and LOCKED:lower() or "locked"
  local lockLower = LocalizedSkillName("lockpicking"):lower()
  local isLocked, reqSkill = false, nil
  for i = 1, #lines do
    local line = lines[i]
    local txt = type(line) == "table" and line.leftText or nil
    if ns.Readable(txt) then
      local low = txt:lower()
      if low == lockedWord or low:find(lockedWord, 1, true) then isLocked = true end
      if low:find(lockLower, 1, true) or low:find("lockpicking", 1, true) then
        local num = tonumber(txt:match("(%d+)"))
        if num and num > 0 then reqSkill = num; isLocked = true end
      end
    end
  end
  if not isLocked then return end
  local have = ns.SkillRank("lockpicking")
  local color = reqSkill and DifficultyColor(reqSkill, have) or ((have and have > 0) and "ffd100" or "ff2020")
  local tooLow = (reqSkill and (not have or have < reqSkill)) or (not reqSkill and (not have or have <= 0))
  return reqSkill, have, color, LocalizedSkillName("lockpicking"), tooLow, true
end

-- One tooltip line: "Requires Herbalism 125 (you have 110)".
function ns.SkillText(name)
  local need, have, color, skillName = ns.SkillInfo(name)
  if not need then return end
  local text = "|cff" .. color .. (have and have < need and "Requires " or "") .. skillName .. " " .. need .. "|r"
  if have then text = text .. " |cffaaaaaa(you have " .. have .. ")|r" end
  return text
end

function ns.TooLow(name)
  if not (ns.db and ns.db.hideAbove) then return false end
  local cached = tooLowCache[name]
  if cached ~= nil then return cached end
  local need, have = ns.SkillInfo(name)
  local res = need ~= nil and have ~= nil and have < need
  tooLowCache[name] = res
  return res
end

function ns.IsGrey(name)
  if not (ns.db and ns.db.hideGrey) then return false end
  local cached = greyCache[name]
  if cached ~= nil then return cached end
  local need, have, color = ns.SkillInfo(name)
  local res = need ~= nil and have ~= nil and color == "808080"
  greyCache[name] = res
  return res
end

-- Ticked in Settings and not hidden for your skill (O(1) memoized lookup).
function ns.IsDrawn(name)
  local cached = drawnCache[name]
  if cached ~= nil then return cached end
  local res = ns.IsShownName(name) and not ns.TooLow(name) and not ns.IsGrey(name)
  drawnCache[name] = res
  return res
end

local events = CreateFrame("Frame")
events:RegisterEvent("SKILL_LINES_CHANGED")
events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
events:SetScript("OnEvent", function()
  local changed = false
  for k, old in pairs(cache) do
    local fresh = ReadSkill(k) or false
    if fresh ~= old then
      cache[k] = fresh
      changed = true
    end
  end
  cacheTime = GetTime and GetTime() or 0
  if changed and ns.NotifyFilterChanged then
    ns.NotifyFilterChanged(false)
  elseif next(cache) == nil and ns.NotifyFilterChanged then
    ns.NotifyFilterChanged(false)
  end
end)

-- Hovering a node in the world: add the skill line and AH value under its name.
local function ProcessObjectTooltip(tooltip)
  local first = GameTooltipTextLeft1 and GameTooltipTextLeft1:GetText()
  if not ns.Readable(first) then return end
  local name = ns.Canon and ns.Canon(ns.Clean(first)) or ns.Clean(first)
  local changed = false
  local numLines = tooltip:NumLines()

  local text = not ns.IS_RETAIL and ns.SkillText(name) or nil
  local needStr = (text and ns.NODES[name] and ns.NODES[name].skill) and tostring(ns.NODES[name].skill) or nil
  local checkAH = ns.db.showValue and ns.NodePrice and ns.Money
  local hasSkillLine, hasAH = (needStr == nil), (not checkAH)
  if not hasSkillLine or not hasAH then
    for i = 2, numLines do
      local fs = _G["GameTooltipTextLeft" .. i]
      local line = fs and fs:GetText()
      if ns.Readable(line) then
        if not hasSkillLine and line:find(needStr, 1, true) then hasSkillLine = true end
        if not hasAH and line:find("^AH:") then hasAH = true end
        if hasSkillLine and hasAH then break end
      end
    end
  end
  if needStr and not hasSkillLine then
    tooltip:AddLine(text)
    changed = true
  end
  if checkAH and not hasAH then
    local price, isAH = ns.NodePrice(name)
    if isAH and price and price > 0 then
      tooltip:AddLine("AH: " .. ns.Money(price, true), 0.72, 0.67, 0.56)
      changed = true
    end
  end
  if changed then tooltip:Show() end
end

local function ProcessUnitTooltip(tooltip)
  local _, unit = tooltip:GetUnit()
  if not unit or ns.IsSecret(unit) then return end
  if not (UnitExists and UnitExists(unit) and UnitIsDead and UnitIsDead(unit)) then return end
  if UnitIsPlayer and UnitIsPlayer(unit) then return end

  local skinWord = type(UNIT_SKINNABLE_LEATHER) == "string" and UNIT_SKINNABLE_LEATHER:lower() or "skinnable"
  local skinSkillLower = LocalizedSkillLower("skin")
  local isSkinnable, reqSkill, hasAH = false, nil, false
  for i = 2, tooltip:NumLines() do
    local fs = _G["GameTooltipTextLeft" .. i]
    local txt = fs and fs:GetText()
    if ns.Readable(txt) then
      local sk, req, ah = ParseSkinLine(txt, skinWord, skinSkillLower)
      if sk then isSkinnable = true end
      if req then reqSkill = req end
      if ah then hasAH = true end
    end
  end
  if not isSkinnable or hasAH then return end

  local level = UnitLevel and UnitLevel(unit) or nil
  if ns.IsSecret(level) then level = nil end
  local price, isAH = ns.SkinPrice(level, reqSkill)
  if isAH and price and price > 0 then
    tooltip:AddLine("AH: " .. ns.Money(price, true), 0.72, 0.67, 0.56)
    tooltip:Show()
  end
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
  if Enum.TooltipDataType.Object then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Object, function(tooltip)
      if tooltip ~= GameTooltip or not ns.db then return end
      pcall(ProcessObjectTooltip, tooltip)
    end)
  end

  if Enum.TooltipDataType.Unit then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip)
      if tooltip ~= GameTooltip or not ns.db or not ns.db.showValue or not ns.SkinPrice or not ns.Money then return end
      pcall(ProcessUnitTooltip, tooltip)
    end)
  end
end
