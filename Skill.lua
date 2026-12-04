local _, ns = ...

-- Gathering skill: what each node needs (Nodes.lua) against what you have.
--   * Hovering an icon on the minimap, or a node in the world, shows the
--     skill it needs and yours, coloured like the game does.
--   * "Hide nodes my skill is too low for" leaves those off the minimap and
--     out of the farming route.

local SKILL_LINE = { herb = 182, ore = 186, skin = 393, fish = 356, lockpicking = 633 }
local SKILL_SPELL = { herb = 2366, ore = 2575, skin = 8613, fish = 7620, lockpicking = 1804 }
local SKILL_NAME = { herb = "Herbalism", ore = "Mining", skin = "Skinning", fish = "Fishing", lockpicking = "Lockpicking" }


local function LocalizedSkillName(category)
  if C_SkillInfo and C_SkillInfo.GetSkillLineInfoByID then
    local ok, info = pcall(C_SkillInfo.GetSkillLineInfoByID, SKILL_LINE[category])
    if ok and type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
      return info.name
    end
  end
  local id = SKILL_SPELL[category]
  if id then
    local n = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id))
      or (GetSpellInfo and select(1, GetSpellInfo(id)))
    if type(n) == "string" and n ~= "" then return n end
  end
  return SKILL_NAME[category]
end

local cache, cacheTime = {}, 0

-- Retail split gathering into a skill per expansion and dropped most node
-- requirements, so the numbers only make sense on Classic and WoW Forever.
function ns.SkillApplies()
  return not ns.IS_RETAIL
end

-- Your skill (with bonuses from gear) in one gathering profession: a number,
-- 0 if you don't have it, nil if the game won't say.
local function ReadSkill(category)
  local id = SKILL_LINE[category]
  if not id then return end
  if C_SkillInfo and C_SkillInfo.GetNumSkillLines then
    local ok, info = pcall(C_SkillInfo.GetSkillLineInfoByID, id)
    if ok and type(info) == "table" and info.rank then return info.rank + (info.modifier or 0) end
    local found = false
    ok = pcall(function()
      for i = 1, C_SkillInfo.GetNumSkillLines() do
        local line = C_SkillInfo.GetSkillLineInfo(i)
        if line and line.skillID == id then
          info, found = line, true
          return
        end
      end
    end)
    if ok and found then return info.rank + (info.modifier or 0) end
    if ok and C_SkillInfo.GetNumSkillLines() > 0 then return 0 end
  end
  if GetProfessions and GetProfessionInfo then
    local ok, rank = pcall(function()
      local p1, p2 = GetProfessions()
      for _, index in ipairs({ p1 or 0, p2 or 0 }) do
        if index > 0 then
          local _, _, level, _, _, _, line, modifier = GetProfessionInfo(index)
          if line == id then return level + (modifier or 0) end
        end
      end
      return 0
    end)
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
    wipe(cache)
    cacheTime = now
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

-- Reads Skinning status and optional explicit skill requirement from a unit's tooltip.
function ns.ReadTooltipSkinInfo(unit)
  unit = unit or "softinteract"
  if type(C_TooltipInfo) ~= "table" or type(C_TooltipInfo.GetUnit) ~= "function" then
    return false, nil
  end
  local ok, data = pcall(C_TooltipInfo.GetUnit, unit)
  if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then
    return false, nil
  end
  local skinWord = type(UNIT_SKINNABLE_LEATHER) == "string" and UNIT_SKINNABLE_LEATHER:lower() or "skinnable"
  local skinSkillLower = LocalizedSkillName("skin"):lower()
  local isSkinnable, reqSkill = false, nil
  for i = 2, #data.lines do
    local line = data.lines[i]
    local txt = type(line) == "table" and line.leftText or nil
    if type(txt) == "string" and not (issecretvalue and issecretvalue(txt)) then
      local low = txt:lower()
      if low == skinWord or low:find(skinWord, 1, true) then
        isSkinnable = true
      end
      if low:find(skinSkillLower, 1, true) or low:find("skinning", 1, true) then
        local num = tonumber(txt:match("(%d+)"))
        if num and num > 0 then
          reqSkill = num
          isSkinnable = true
        end
      end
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
    if ok and type(sub) == "string" and sub ~= "" then
      entry = FISHING_BY_SUBZONE[sub:lower()]
    end
  end
  if not entry then
    local mapID = (ns.ZoneMap and ns.ZoneMap()) or (C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player"))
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
  unit = unit or "softinteract"
  if type(C_TooltipInfo) ~= "table" or type(C_TooltipInfo.GetUnit) ~= "function" then return end
  local ok, data = pcall(C_TooltipInfo.GetUnit, unit)
  if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return end
  local lockedWord = type(LOCKED) == "string" and LOCKED:lower() or "locked"
  local lockLower = LocalizedSkillName("lockpicking"):lower()
  local isLocked, reqSkill = false, nil
  for _, line in ipairs(data.lines) do
    local txt = type(line) == "table" and line.leftText or nil
    if type(txt) == "string" and not (issecretvalue and issecretvalue(txt)) then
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
  local need, have = ns.SkillInfo(name)
  return need ~= nil and have ~= nil and have < need
end

function ns.IsGrey(name)
  if not (ns.db and ns.db.hideGrey) then return false end
  local need, have, color = ns.SkillInfo(name)
  return need ~= nil and have ~= nil and color == "808080"
end

-- Ticked in Settings and not hidden for your skill.
function ns.IsDrawn(name)
  return ns.IsShownName(name) and not ns.TooLow(name) and not ns.IsGrey(name)
end

local events = CreateFrame("Frame")
events:RegisterEvent("SKILL_LINES_CHANGED")
events:SetScript("OnEvent", function()
  cacheTime = 0
  if ns.RefreshPins then ns.RefreshPins() end
  if ns.RefreshMap then ns.RefreshMap() end
  if ns.RefreshHud then ns.RefreshHud() end
  if ns.ShineChanged then ns.ShineChanged() end
  if ns.OnSettingsChanged then ns.OnSettingsChanged() end
end)

-- Hovering a node in the world: add the skill line under its name.
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType
    and Enum.TooltipDataType.Object then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Object, function(tooltip)
    if tooltip ~= GameTooltip or not ns.db or ns.IS_RETAIL then return end
    pcall(function()
      local first = GameTooltipTextLeft1:GetText()
      if issecretvalue and issecretvalue(first) then return end
      if type(first) ~= "string" then return end
      local name = ns.Canon and ns.Canon(ns.Clean(first)) or ns.Clean(first)
      local text = ns.SkillText(name)
      if not text then return end
      local need = tostring(ns.NODES[name].skill)
      -- Leave it alone if the game already shows the requirement.
      for i = 2, tooltip:NumLines() do
        local line = _G["GameTooltipTextLeft" .. i]:GetText()
        if type(line) == "string" and not (issecretvalue and issecretvalue(line)) and line:find(need, 1, true) then return end
      end
      tooltip:AddLine(text)
      tooltip:Show()
    end)
  end)
end
