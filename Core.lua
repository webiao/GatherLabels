local ADDON_NAME, ns = ...

local function IsSecretValue(v) return issecretvalue and issecretvalue(v) or false end
ns.IsSecret = IsSecretValue

-- Retail can hand back "secret" text addons may not read; treat it as nothing.
local function Readable(text)
  return type(text) == "string" and not IsSecretValue(text)
end
ns.Readable = Readable

local function ItemIDFromLink(link)
  if not Readable(link) then return nil end
  return tonumber(link:match("item:(%d+)"))
end
ns.ItemIDFromLink = ItemIDFromLink

local function Trim(text)
  if type(text) ~= "string" then return "" end
  return text:match("^%s*(.-)%s*$") or ""
end
ns.Trim = Trim

-- Drop color codes and inline icons, trim spaces (fast-path when no escape codes).
local function Clean(text)
  if not text:find("|", 1, true) then return Trim(text) end
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  text = text:gsub("|T.-|t", ""):gsub("|A.-|a", "")
  return Trim(text)
end
ns.Clean = Clean

local function SafeEquals(a, b)
  return a == b
end
ns.SafeEquals = SafeEquals

local function FormatToPattern(fmt, capture)
  if type(fmt) ~= "string" or fmt == "" then return nil end
  local pat = fmt:gsub("%%%d*%$?s", "\1S\1"):gsub("%%%d*%$?d", "\1D\1")
  pat = pat:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
  if capture then
    pat = pat:gsub("\1S\1", "(.+)"):gsub("\1D\1", "(%%d+)")
  else
    pat = pat:gsub("\1S\1", ".+"):gsub("\1D\1", "%%d+")
  end
  return "^" .. pat .. "$"
end
ns.FormatToPattern = FormatToPattern

-- Shared WoW API compatibility shims resolved once at load.
ns.GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
ns.GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
ns.GetItemIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
ns.GetItemName = (C_Item and C_Item.GetItemNameByID) or (ns.GetItemInfo and function(id) return (ns.GetItemInfo(id)) end)
ns.GetSpellName = (C_Spell and C_Spell.GetSpellName) or (GetSpellInfo and function(id) return (GetSpellInfo(id)) end)

ns.spotsVersion = 0
ns.filterVersion = 0
ns.namesVersion = 0
local loginTime = GetTime and GetTime() or 0

-- The game draws herbs and ore on the minimap as plain dots and doesn't tell
-- addons where those dots are. So Gather Labels remembers each spot where a
-- herb or ore node spawns, and draws that node's icon there (Pins.lua).
-- A spot is learned when you:
--   * hover a dot on the minimap once (the game's tooltip names it), or
--   * gather the node (exact position, and works for any node name).
-- Spots are saved for all your characters, so each one only has to be
-- learned once.

local DEFAULTS = {
  enabled = true,     -- draw icons on the minimap
  labels = true,      -- names next to the icons
  shortNames = false, -- short names on labels (PB = Peacebloom)
  learnHover = true,  -- learn spots from the minimap tooltip
  iconSize = 14,
  minimapAngle = 200,
  minimapHidden = false,
  scan = true,        -- WoW Forever: read the dots off the minimap
  disableScan = false, -- completely disable minimap and hover scanning
  scanDetail = 2,     -- 1 lightest .. 3 most exact
  showSaved = false,  -- WoW Forever: also show saved spots with no dot now
  ringMode = false,   -- draw hollow rings on saved spots so tracking dots stay visible inside
  savedSpots = true,  -- 1.15.0: save spots and show them (off: none saved, none shown; kept, not deleted)
  roundIcons = true,  -- 1.13.1: round node icons (minimap, world map, HUD)
  hidePicked = true,  -- 1.13.0: hide a saved spot after you gather it, until it can be back
  pickedMinutes = 10, -- 1.13.0: how long a picked spot stays hidden (2..60, /glabels picked N)
  hideAbove = false,  -- hide nodes your gathering skill is too low for
  hideGrey = false,   -- hide nodes that no longer give skill-ups (grey)
  tracker = true,     -- show the gathering session panel
  trackerCompact = false,
  trackerAutoPause = true,
  trackerResetOnLogout = true, -- start a fresh gathering session on login (keeps session across /reload)
  chatLootValue = false, -- print gathered loot value & session total in chat
  worldMark = true,   -- sparkle in the world on the node the arrow points to
  autoShine = false,  -- sparkle the nearest node in range by itself
  shineRange = 50,    -- yards: the sparkle shows only on nodes closer than this (1.8.0)
  shineAnim = true,   -- the sparkle twinkles and ripples
  -- 1.9.0 close-up glow (Glow.lua)
  glow = true,          -- light up the herb, vein, chest or bobber in front of you
  glowStyle = "halo",
  glowAnim = true,      -- the light moves
  glowFlash = true,     -- flash when it comes into reach
  glowSparkles = true,  -- 1.9.3: stars twinkling up the Beacon
  glowFire = true,      -- 1.9.4: Power aura burns as living flames
  glowPowerUp = true,   -- 1.9.5: Power aura powers up with a burst, then crackles
  glowName = true,      -- its name under the light
  glowSkill = true,     -- required profession skill under the glow/icon
  showValue = true,     -- show Auction House item value (Goldwright / AuctionMaster / Auctionator / TSM)
  glowHideIcon = true,  -- hide the game's small icon on it while it glows
  glowOnlyMine = true,  -- only herbs/ore if you have Herbalism/Mining
  glowCombat = true,    -- no glow in combat
  glowInstance = false, -- no glow in dungeons and raids
  glowSize = 100,       -- percent
  glowHeight = -20,     -- pixels up/down from the game's spot for it
  glowBright = 85,      -- percent
  glowRange = 15,       -- yards: how far away a node starts to glow (dim until in reach)
  -- World Map overlay (Map.lua) - all display toggles off by default
  mapEnabled = false,
  mapLabels = false,
  mapRings = false,
  mapRoute = false,
  mapRouteAlways = false,
  mapRouteNumbers = false,
  mapIconSize = 14,
  mapAlpha = 90,
  mapRouteWidth = 2,
  mapRouteAlpha = 75,
  -- Farming route options (Route.lua)
  routeEnabled = true,     -- master toggle for farming routes
  routePerZone = true,     -- keep farming routes strictly inside the current zone
  routeByValue = false,    -- prioritize higher AH-value nodes when ordering stops
  routeSkipCaves = false,  -- omit cave/indoor spots from farming routes
  routeAutoRecalc = true,  -- recalculate active route after new zone spots are discovered
  routeRecalcCount = 5,    -- new spots before auto-recalculating the active route
  routeAutoAdvance = true, -- auto-advance past skipped/passed stops or when gathering nearby
  routeArriveRadius = 25,  -- yards: how close counts as arriving at a farming route stop
  routeMapPin = true,      -- keep Blizzard's Map Pin on the active farming route stop
  arrowLocked = false,     -- lock route arrow position against accidental dragging
  -- Transparent center-screen Farm HUD (Hud.lua) - off by default
  hudEnabled = false,
  hudSize = 260,    -- diameter in px (160..420)
  hudRange = 160,   -- radius in yards (80..300)
  hudAlpha = 75,    -- opacity percent (20..100)
  hudLabels = true, -- node names under HUD pins
  hudRoute = true,  -- draw active farming route on HUD
  hudCompass = true,-- cardinal markers and range rings
  hudCombat = true, -- auto-hide HUD in combat
  hudLiveDots = false, -- opt-in: mount transparent Minimap under HUD for live Find tracking dots
  hudSeamless = false, -- hide rings, compass and centre arrow; nodes and route stay
  -- Guild / party spot sync (Sync.lua) - opt-in, off by default
  shareSpots = false,
}

local PREFIX = ns.Skin.Prefix("Gather Labels", "Interface\\Icons\\INV_Misc_Flower_02")
function ns.Print(text)
  DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. text)
end

-- Fresh install or missing keys from an older version.
local function InitDB()
  GatherLabelsDB = GatherLabelsDB or {}
  local db = GatherLabelsDB
  for key, value in pairs(DEFAULTS) do
    if db[key] == nil then db[key] = value end
  end
  db.spots = db.spots or {}     -- [continent][cell] = list of spots
  db.hidden = db.hidden or {}   -- [node name] = true when unchecked in Settings
  db.learned = db.learned or {} -- [node name] = "herb"/"ore" for names not in Nodes.lua
  db.icons = db.icons or {}     -- [node name] = icon of the loot, for learned names
  db.items = db.items or {}     -- [node name] = itemID of the loot, for learned names
  db.shine = db.shine or { herb = true, ore = true, fish = false, treasure = false } -- kinds that sparkle by themselves
  db.glowKinds = db.glowKinds or { herb = true, ore = true, skin = true, treasure = true, fish = true, bobber = true }
  if db.glowKinds.skin == nil then db.glowKinds.skin = true end
  local function Clamp(key, lo, hi)
    if type(db[key]) ~= "number" then db[key] = DEFAULTS[key] end
    db[key] = math.max(lo, math.min(hi, math.floor(db[key] + 0.5)))
  end
  Clamp("glowSize", 50, 200)
  Clamp("glowHeight", -80, 60)
  Clamp("glowBright", 20, 100)
  Clamp("glowRange", 5, 15)
  Clamp("routeRecalcCount", 1, 20)
  Clamp("routeArriveRadius", 10, 60)
  Clamp("hudSize", 160, 420)
  Clamp("hudRange", 80, 300)
  Clamp("hudAlpha", 20, 100)
  Clamp("pickedMinutes", 2, 60)
  -- 1.15.3: on WoW Forever the game no longer lets addons read the yellow
  -- dots (build 70862), so a filled icon can sit right on top of a dot and
  -- hide it. Switch saved spots to hollow rings once; the dot shows inside.
  -- The setting can still be turned off again.
  if not db.ringsSince1153 then
    db.ringsSince1153 = true
    if Minimap and Minimap.UpdateMouseoverAtPoint then db.ringMode = true end
  end
  if type(db.shineRange) ~= "number" then db.shineRange = DEFAULTS.shineRange end
  db.shineRange = math.max(20, math.min(150, math.floor(db.shineRange + 0.5)))
  ns.db = db
end

-- Shared polar coordinate projection (world delta -> screen x, y rotated by precomputed cos/sin).
function ns.ProjectWorldDeltaCS(north, east, cos, sin, pixelsPerYard)
  return (east * cos + north * sin) * pixelsPerYard,
         (north * cos - east * sin) * pixelsPerYard
end

---------------------------------------------------------------------------
-- Shared prices & currency formatting (used by Glow, Tracker, tooltips)
---------------------------------------------------------------------------

local priceCache = {}
local PRICE_TTL = 60
local GW_KINDS = { "market", "min", "normal" }
local GW_FIELDS = { "mv", "min", "avg7", "avg30" }

local function GoodPrice(price)
  return type(price) == "number" and not IsSecretValue(price) and price > 0
end

local function CallGWHouseScans()
  local gw = _G.Goldwright
  return gw and gw.HouseScans and gw.HouseScans()
end

local function CallGWHouse()
  local gw = _G.Goldwright
  return gw and ((gw.House and gw.House()) or gw.house)
end

local function ReadVendorSellPrice(itemID)
  local getInfo = ns.GetItemInfo
  if not getInfo then return nil end
  return (select(11, getInfo(itemID)))
end

local function GoldwrightPrice(itemID)
  local gwApi = _G.GoldwrightAPI
  if type(gwApi) == "table" and type(gwApi.GetPrice) == "function" then
    for i = 1, #GW_KINDS do
      local ok, p = pcall(gwApi.GetPrice, itemID, GW_KINDS[i])
      if ok and GoodPrice(p) then return p end
    end
  end
  local gw = _G.Goldwright
  if type(gw) ~= "table" or type(gw.ItemData) ~= "function" then return nil end
  -- Never query GW.ItemData before Goldwright has loaded its data pack on PLAYER_LOGIN,
  -- otherwise Goldwright's internal cache permanently stores `false` for that itemID.
  local hasPack = gw.pack ~= nil
  if not hasPack then
    local okS, scans = pcall(CallGWHouseScans)
    if not (okS and type(scans) == "table" and next(scans) ~= nil) then
      return nil
    end
  end
  local okH, house = pcall(CallGWHouse)
  local side = (okH and type(house) == "table" and house.side)
    or (UnitFactionGroup and (UnitFactionGroup("player") == "Horde" and "H" or "A"))
    or "A"
  local okD, data = pcall(gw.ItemData, itemID)
  if okD and type(data) == "table" then
    local d = data[side] or data.A or data.H or data.N
    if type(d) == "table" then
      for i = 1, #GW_FIELDS do
        local p = d[GW_FIELDS[i]]
        if GoodPrice(p) then return p end
      end
    end
  end
  if type(gw.RecentPrice) == "function" then
    local okR, p = pcall(gw.RecentPrice, itemID, side)
    if okR and GoodPrice(p) then return p end
  end
end

function ns.ClearPriceCache()
  wipe(priceCache)
  if ns.InvalidateTrackerValue then ns.InvalidateTrackerValue() end
end

-- Returns (copper, fromAuction, sourceName). Cached per itemID (60s for AH; 2s early after login, then 15s fallback).
-- Sources: Goldwright -> AuctionMaster -> Auctionator -> TSM -> GetAuctionBuyout -> vendor.
function ns.ItemPrice(itemID)
  if type(itemID) ~= "number" or itemID <= 0 then return 0, false, nil end
  local now = GetTime and GetTime() or 0
  local cached = priceCache[itemID]
  if cached then
    local fallbackTTL = (now - loginTime < 15) and 2 or 15
    local ttl = cached.a and PRICE_TTL or fallbackTTL
    if (now - cached.t) < ttl then
      return cached.p, cached.a, cached.s
    end
  end
  local price, fromAuction, source = 0, false, nil
  local gwPrice = GoldwrightPrice(itemID)
  if GoodPrice(gwPrice) then
    price, fromAuction, source = gwPrice, true, "Goldwright"
  end
  if not fromAuction and AuctionMaster and AuctionMaster.API then
    local api = AuctionMaster.API
    if api.GetMarketPrice then
      local ok, p = pcall(api.GetMarketPrice, itemID)
      if ok and GoodPrice(p) then price, fromAuction, source = p, true, "AuctionMaster" end
    end
    if not fromAuction and api.GetLowestPrice then
      local ok, p = pcall(api.GetLowestPrice, itemID)
      if ok and GoodPrice(p) then price, fromAuction, source = p, true, "AuctionMaster" end
    end
  end
  if not fromAuction and Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.GetAuctionPriceByItemID then
    local ok, p = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, "Gather Labels", itemID)
    if ok and GoodPrice(p) then price, fromAuction, source = p, true, "Auctionator" end
  end
  if not fromAuction and TSM_API and TSM_API.GetCustomPriceValue then
    local ok, p = pcall(TSM_API.GetCustomPriceValue, "DBMarket", "i:" .. itemID)
    if ok and GoodPrice(p) then price, fromAuction, source = p, true, "TSM" end
  end
  if not fromAuction and GetAuctionBuyout then
    local ok, p = pcall(GetAuctionBuyout, itemID)
    if ok and GoodPrice(p) then price, fromAuction, source = p, true, "AH" end
  end
  if price == 0 and ns.GetItemInfo then
    local ok, p = pcall(ReadVendorSellPrice, itemID)
    if ok and GoodPrice(p) then price, source = p, "vendor" end
  end
  if not cached then
    cached = {}
    priceCache[itemID] = cached
  end
  cached.p, cached.a, cached.s, cached.t = price, fromAuction, source, now
  return price, fromAuction, source
end

local itemIDByNameCache = {}
local function LookupItemIDByName(name)
  if type(name) ~= "string" or name == "" then return nil end
  local cached = itemIDByNameCache[name]
  if cached ~= nil then return cached or nil end
  local id
  local getInstant = ns.GetItemInfoInstant
  if getInstant then
    local ok, v = pcall(getInstant, name)
    if ok and type(v) == "number" and v > 0 then id = v end
  end
  if not id then
    local getInfo = ns.GetItemInfo
    if getInfo then
      local ok, _, link = pcall(getInfo, name)
      if ok then
        local parsed = ItemIDFromLink(link)
        if parsed and parsed > 0 then id = parsed end
      end
    end
  end
  itemIDByNameCache[name] = id or false
  return id
end

function ns.NodePrice(name)
  if type(name) ~= "string" or name == "" then return 0, false, nil end
  local canon = ns.Canon and ns.Canon(name) or name
  local node = ns.NODES[canon] or ns.NODES[name]
  local learnedItem = ns.db and ns.db.items and (ns.db.items[name] or ns.db.items[canon])
  local itemID = (node and node.item and node.item > 0 and node.item)
    or (type(learnedItem) == "number" and learnedItem > 0 and learnedItem)
    or LookupItemIDByName(canon)
    or (canon ~= name and LookupItemIDByName(name) or nil)
  if itemID then
    return ns.ItemPrice(itemID)
  end
  return 0, false, nil
end

function ns.SkinPrice(level, reqSkill)
  local itemID = ns.SkinningItemForLevel and ns.SkinningItemForLevel(level, reqSkill) or nil
  if itemID then
    return ns.ItemPrice(itemID)
  end
  return 0, false, nil
end

local GOLD_ICON = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t"
local SILVER_ICON = "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t"
local COPPER_ICON = "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t"

function ns.Money(copper, compact)
  copper = math.max(0, math.floor(copper or 0))
  local g = math.floor(copper / 10000)
  local s = math.floor(copper / 100) % 100
  local c = copper % 100
  if compact then
    if g > 0 then
      if s > 0 then
        return string.format("|cffffffff%d|r%s |cffffffff%d|r%s", g, GOLD_ICON, s, SILVER_ICON)
      end
      return string.format("|cffffffff%d|r%s", g, GOLD_ICON)
    elseif s > 0 then
      if c > 0 then
        return string.format("|cffffffff%d|r%s |cffffffff%d|r%s", s, SILVER_ICON, c, COPPER_ICON)
      end
      return string.format("|cffffffff%d|r%s", s, SILVER_ICON)
    end
    return string.format("|cffffffff%d|r%s", c, COPPER_ICON)
  end
  if g > 0 then
    return string.format("|cffffffff%d|r%s |cffffffff%d|r%s |cffffffff%d|r%s", g, GOLD_ICON, s, SILVER_ICON, c, COPPER_ICON)
  elseif s > 0 then
    return string.format("|cffffffff%d|r%s |cffffffff%d|r%s", s, SILVER_ICON, c, COPPER_ICON)
  end
  return string.format("|cffffffff%d|r%s", c, COPPER_ICON)
end

ns.QUALITY_HEX = { [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000" }

---------------------------------------------------------------------------
-- Node names and icons
---------------------------------------------------------------------------

local iconCache = {}

function ns.Category(name)
  local node = ns.NODES[name]
  if node then return node.category end
  return ns.db.learned[name]
end

-- Retail nodes come in many forms ("Lush Mycobloom", "Rich Bismuth Deposit"),
-- and fishing pools can carry density prefixes ("Sparse Oily Blackmouth School")
-- or "Pool" suffixes ("Waterlogged Wreckage Pool"). Looked up once per name.
local FISH_PREFIXES = { "Lesser ", "Sparse ", "Abundant ", "Teeming " }
local FISH_ALIASES = {
  ["Thousandbite Pirahna Swarm"] = "Thousandbite Piranha Swarm",
}

local function CanonFishPool(name)
  local candidate = FISH_ALIASES[name] or name
  if ns.NODES[candidate] and ns.NODES[candidate].category == "fish" then return candidate end
  for _, prefix in ipairs(FISH_PREFIXES) do
    if candidate:sub(1, #prefix) == prefix then
      candidate = candidate:sub(#prefix + 1)
      break
    end
  end
  candidate = FISH_ALIASES[candidate] or candidate
  if ns.NODES[candidate] and ns.NODES[candidate].category == "fish" then return candidate end
  if candidate:sub(-5) == " Pool" then
    candidate = candidate:sub(1, -6)
    candidate = FISH_ALIASES[candidate] or candidate
    if ns.NODES[candidate] and ns.NODES[candidate].category == "fish" then return candidate end
  end
end

-- Non-English clients: lazily map localized item names from the game client back
-- to canonical node names so skill levels, short names, icons and AH prices work.
local localeMap, localeFullList, localeOreStems = nil, nil, nil
local localeComplete, localeAttempts, localeLastBuild = false, 0, 0
local localeEntryCount = 0
local IS_NON_ENGLISH = GetLocale and (GetLocale() ~= "enUS" and GetLocale() ~= "enGB")

-- Ore node nouns across locales, used to guard ore-stem substring matching so
-- towns/NPCs (e.g. "Goldhain", "Eisenschmiede") are never mistaken for veins.
local ORE_NODE_WORDS = {
  "vorkommen", "ablagerung", "ader", "brocken", "fl\195\182z", "formation", -- deDE
  "vein", "deposit", "seam", "chunk",                                       -- enUS/enGB
  "filon", "gisement",                                                      -- frFR
  "fil\195\179n", "dep\195\179sito", "yacimiento",                          -- esES/esMX
  "jazida", "veio",                                                         -- ptBR
  "giacimento", "vena",                                                     -- itIT
  "\208\182\208\184\208\187\208\176", "\208\183\208\176\208\187\208\181\208\182\208\184", -- ruRU (жила, залежи)
  "\234\180\145\235\167\165",                                               -- koKR (광맥)
  "\231\159\191", "\231\164\166",                                           -- zhCN (矿) / zhTW (礦)
}

local RICH_NODE_WORDS = {
  "reich", "rich", "riche", "rico",
  "\208\177\208\190\208\179\208\176\209\130", -- ruRU (богат)
  "\237\146\141\235\182\128",                 -- koKR (풍부)
  "\229\175\140",                             -- zhCN/zhTW (富)
}

local function IsOreNodeName(low, rawName)
  if ns.db and ns.db.learned and rawName and ns.db.learned[rawName] == "ore" then
    return true
  end
  for i = 1, #ORE_NODE_WORDS do
    if low:find(ORE_NODE_WORDS[i], 1, true) then return true end
  end
  return false
end

local function IsRichNodeName(low)
  for i = 1, #RICH_NODE_WORDS do
    if low:find(RICH_NODE_WORDS[i], 1, true) then return true end
  end
  return false
end

local function ExtractOreStem(low, locCode)
  local stem
  if locCode == "deDE" then
    -- e.g. "kupfererz" -> "kupfer", "echtsilbererz" -> "echtsilber", "geringes blutsteinerz" -> "blutstein"
    stem = low:match("^(.+)erz$")
    if stem then
      local lastWord = stem:match("([^%s%-]+)$")
      if lastWord and #lastWord >= 4 and lastWord ~= stem then
        stem = lastWord
      end
    end
  elseif locCode == "frFR" then
    stem = low:match("^minerai de (.+)$") or low:match("^minerai d'(.+)$")
  elseif locCode == "esES" or locCode == "esMX" then
    stem = low:match("^mena de (.+)$")
  elseif locCode == "ptBR" then
    stem = low:match("^min\195\169rio de (.+)$")
  elseif locCode == "itIT" then
    stem = low:match("^minerale di (.+)$")
  elseif locCode == "ruRU" then
    stem = low:match("^(.+) \209\128\209\131\208\180\208\176$")
  elseif locCode == "koKR" then
    stem = low:match("^(.+) \234\180\145\236\132\157$")
  elseif locCode == "zhCN" then
    stem = low:match("^(.+)\231\159\191\231\159\179$")
  elseif locCode == "zhTW" then
    stem = low:match("^(.+)\231\164\166\231\159\179$")
  end
  if not stem then
    stem = low:match("^(.+) ore$")
  end
  local minLen = (locCode == "zhCN" or locCode == "zhTW" or locCode == "koKR") and 2 or 3
  if stem and #stem >= minLen then return stem end
  return nil
end

local function RichVariantFor(canonName)
  if canonName == "Small Thorium Vein" and ns.NODES["Rich Thorium Vein"] then
    return "Rich Thorium Vein"
  end
  local rich = "Rich " .. canonName
  if ns.NODES[rich] then return rich end
  return canonName
end

local canon, canonCount = {}, 0

local function ResolveLocalized(name)
  if not IS_NON_ENGLISH or type(name) ~= "string" or name == "" then return nil end
  local now = GetTime and GetTime() or 0
  if not localeComplete and localeAttempts < 3 and (not localeMap or (now - localeLastBuild) >= 30) then
    localeAttempts = localeAttempts + 1
    localeLastBuild = now
    localeMap = localeMap or {}
    local locCode = GetLocale and GetLocale() or ""
    local getName = ns.GetItemName
    local maxExp = ns.GameExpansion and ns.GameExpansion() or 99
    local missing, added = 0, 0
    local stemSeen = {}
    localeFullList = {}
    localeOreStems = {}
    if getName then
      for _, c in ipairs(ns.CATEGORIES) do
        for _, canonName in ipairs(ns.NODE_LIST[c.key] or {}) do
          local node = ns.NODES[canonName]
          if node and node.exp <= maxExp and node.item and node.item > 0 then
            local ok, loc = pcall(getName, node.item)
            if ok and type(loc) == "string" and loc ~= "" then
              local low = loc:lower()
              if not localeMap[low] then
                localeMap[low] = canonName
                added = added + 1
              end
              if node.category == "ore" then
                local stem = ExtractOreStem(low, locCode)
                if stem and not stemSeen[stem] then
                  stemSeen[stem] = canonName
                  localeOreStems[#localeOreStems + 1] = { pat = stem, canon = canonName }
                end
              end
            else
              missing = missing + 1
            end
          end
        end
      end
    end
    for low, canonName in pairs(localeMap) do
      if #low >= 4 then
        localeFullList[#localeFullList + 1] = { pat = low, canon = canonName }
      end
    end
    table.sort(localeFullList, function(a, b) return #a.pat > #b.pat end)
    table.sort(localeOreStems, function(a, b) return #a.pat > #b.pat end)
    localeComplete = (missing == 0)
    if added > 0 then
      localeEntryCount = localeEntryCount + added
      wipe(canon)
      canonCount = 0
    end
  end
  if not localeMap then return nil end
  local low = name:lower()
  if localeMap[low] then return localeMap[low] end
  -- Longest-first full localized item name substring match (e.g. "Verkümmertes Silberblatt").
  if localeFullList then
    for i = 1, #localeFullList do
      local e = localeFullList[i]
      if low:find(e.pat, 1, true) then
        return e.canon
      end
    end
  end
  -- Longest-first localized ore stem match for ore veins/deposits (e.g. "Kupfervorkommen",
  -- "Mageres Kupfervorkommen", "Echtsilberablagerung", "Reiches Thoriumvorkommen").
  if localeOreStems and #localeOreStems > 0 and IsOreNodeName(low, name) then
    for i = 1, #localeOreStems do
      local e = localeOreStems[i]
      if low:find(e.pat, 1, true) then
        if IsRichNodeName(low) then
          return RichVariantFor(e.canon)
        end
        return e.canon
      end
    end
  end
end

function ns.Canon(name)
  if ns.NODES[name] then return name end
  local base = canon[name]
  if base == nil then
    base = CanonFishPool(name) or ResolveLocalized(name) or false
    if not base then
      for _, modern in ipairs(ns.MODERN) do
        if name:find(modern, 1, true) then
          base = modern
          break
        end
      end
    end
    if base or not IS_NON_ENGLISH or localeComplete or localeAttempts >= 3 then
      if canonCount > 500 then
        wipe(canon)
        canonCount = 0
      end
      canon[name], canonCount = base, canonCount + 1
    end
  end
  return base or name
end

-- Current Retail (not Classic and not WoW Forever, which report a low
-- interface number).
ns.IS_RETAIL = ((GetBuildInfo and select(4, GetBuildInfo())) or 0) >= 100000

function ns.Icon(name)
  if iconCache[name] then return iconCache[name] end
  local node, icon = ns.NODES[name], nil
  local getIcon = ns.GetItemIcon
  if node and node.item > 0 and getIcon then icon = getIcon(node.item) end
  icon = icon or ns.db.icons[name]
  if not icon then
    local category = ns.Category(name)
    for _, c in ipairs(ns.CATEGORIES) do
      if c.key == category then icon = c.fallbackIcon end
    end
  end
  iconCache[name] = icon
  return icon
end

function ns.IsShownName(name)
  return not ns.db.hidden[name]
end

-- Expansion of the running game (cached once at load).
local GAME_EXPANSION
do
  if ns.IS_FOREVER then
    GAME_EXPANSION = 0
  else
    local toc = GetBuildInfo and select(4, GetBuildInfo())
    if type(toc) == "number" and toc >= 10000 then
      GAME_EXPANSION = math.floor(toc / 10000) - 1
    elseif GetClientDisplayExpansionLevel then
      GAME_EXPANSION = GetClientDisplayExpansionLevel()
    elseif GetExpansionLevel then
      GAME_EXPANSION = GetExpansionLevel()
    else
      GAME_EXPANSION = 0
    end
  end
end

function ns.GameExpansion()
  return GAME_EXPANSION
end

-- Names to list in Settings for one category: known nodes for this game
-- version, then any learned ones. Cached per category by ns.namesVersion.
local namesForCache = {}
local namesForVersion = {}
function ns.NamesFor(category)
  if namesForVersion[category] == ns.namesVersion and namesForCache[category] then
    return namesForCache[category]
  end
  local list = namesForCache[category]
  if not list then
    list = {}
    namesForCache[category] = list
  else
    wipe(list)
  end
  local maxExp = GAME_EXPANSION
  for _, name in ipairs(ns.NODE_LIST[category]) do
    local node = ns.NODES[name]
    if node.exp <= maxExp then list[#list + 1] = name end
  end
  local extraStart = #list + 1
  for name, c in pairs(ns.db.learned) do
    if c == category and not ns.NODES[name] then list[#list + 1] = name end
  end
  if #list > extraStart then
    local extra = {}
    for i = extraStart, #list do extra[#extra + 1] = list[i] end
    table.sort(extra)
    for i = 1, #extra do list[extraStart + i - 1] = extra[i] end
  end
  namesForVersion[category] = ns.namesVersion
  return list
end

---------------------------------------------------------------------------
-- Shared spot name collection, colored labels, and spot tooltip builder
---------------------------------------------------------------------------

local activeCollectSeen
local function CompareCollectedNames(a, b)
  local ta, tb = activeCollectSeen[a] or 0, activeCollectSeen[b] or 0
  if ta ~= tb then return ta > tb end
  return a < b
end

function ns.CollectSpotNames(spot, extraNames, out, seen)
  wipe(out)
  wipe(seen)
  if spot and spot.n then
    for name, t in pairs(spot.n) do
      if ns.IsDrawn(name) then
        out[#out + 1] = name
        seen[name] = t or 1
      end
    end
  end
  if extraNames then
    for name, t in pairs(extraNames) do
      if ns.IsDrawn(name) then
        local prev = seen[name]
        if not prev then
          out[#out + 1] = name
          seen[name] = t or 1
        elseif (t or 1) > prev then
          seen[name] = t or 1
        end
      end
    end
  end
  if #out > 1 then
    activeCollectSeen = seen
    table.sort(out, CompareCollectedNames)
  end
  return out
end

local colorNameCache = {}
function ns.ColorName(name)
  local cached = colorNameCache[name]
  if cached ~= nil then return cached end
  local _, have, color = ns.SkillInfo and ns.SkillInfo(name)
  local shown = ns.LabelName and ns.LabelName(name) or name
  cached = have and ("|cff" .. color .. shown .. "|r") or shown
  colorNameCache[name] = cached
  return cached
end

local tipNames, tipSeen = {}, {}
function ns.PopulateSpotTooltip(tooltip, spot, extraNames, fallbackName, opts)
  if not tooltip then return end
  opts = opts or {}
  local names = ns.CollectSpotNames(spot, extraNames, tipNames, tipSeen)
  if #names == 0 and fallbackName then
    names[1] = fallbackName
  end
  for i = 1, #names do
    local name = names[i]
    local icon = ns.Icon(name)
    local text = icon and ("|T" .. icon .. ":0|t " .. name) or name
    if i == 1 then tooltip:SetText(text) else tooltip:AddLine(text, 1, 1, 1) end
    local skill = ns.SkillText and ns.SkillText(name)
    if skill then tooltip:AddLine("   " .. skill) end
    if ns.db and ns.db.showValue and ns.NodePrice then
      local price, isAH = ns.NodePrice(name)
      if isAH and price and price > 0 then
        tooltip:AddLine("   AH: " .. ns.Money(price, true), 0.72, 0.67, 0.56)
      end
    end
  end
  if opts.level then tooltip:AddLine(opts.level == "above" and "Above you" or "Below you", 1, 0.82, 0) end
  if spot and spot.cave then tooltip:AddLine("In a cave or building", 0.8, 0.6, 0.4) end
  if ns.AppendSpotHistory then ns.AppendSpotHistory(tooltip, spot) end
  if opts.showClickHint then tooltip:AddLine("Click: show an arrow to it", 0.5, 0.8, 1) end
  if #names > 1 then
    tooltip:AddLine("Different nodes can spawn here.", 0.6, 0.6, 0.6, true)
  end
  tooltip:Show()
end

---------------------------------------------------------------------------
-- Positions
---------------------------------------------------------------------------

-- Player position in world yards: x grows to the north, y to the west.
-- Returns nothing inside dungeons and other places the game hides it.
-- Asked by the pins, the arrow, the sparkle and the scanner, often in the
-- same frame; worked out once per frame (GetTime() is the frame's time).
local posTime, posContinent, posX, posY
-- 1.13.1: round icons. A circle mask on the icon (and the map's dark
-- backing); the brown cave frame becomes a brown ring. Cheap to call on
-- every redraw: does nothing unless the setting changed for this pin.
local ROUND_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local CAVE_RING = "Interface\\AddOns\\GatherLabels\\Media\\Ring"
function ns.SetRound(pin, on, caveAlpha)
  on = on and true or false
  if pin._round == on then return end
  if not (pin.CreateMaskTexture and pin.icon and pin.icon.AddMaskTexture) then return end
  pin._round = on
  local mask = pin.roundMask
  if not mask then
    mask = pin:CreateMaskTexture()
    mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    if pin.bg then
      mask:SetPoint("TOPLEFT", pin, "TOPLEFT", -1, 1)
      mask:SetPoint("BOTTOMRIGHT", pin, "BOTTOMRIGHT", 1, -1)
    else
      mask:SetAllPoints(pin)
    end
    pin.roundMask = mask
  end
  if on then
    pin.icon:AddMaskTexture(mask)
    if pin.bg then pin.bg:AddMaskTexture(mask) end
  else
    pin.icon:RemoveMaskTexture(mask)
    if pin.bg then pin.bg:RemoveMaskTexture(mask) end
  end
  local border = pin.caveBorder
  if border then
    border:ClearAllPoints()
    if on then
      border:SetTexture(CAVE_RING)
      border:SetVertexColor(0.85, 0.55, 0.25, caveAlpha or 1)
      border:SetPoint("TOPLEFT", -4, 4)
      border:SetPoint("BOTTOMRIGHT", 4, -4)
    else
      border:SetColorTexture(0.55, 0.35, 0.15, caveAlpha or 1)
      border:SetVertexColor(1, 1, 1, 1)
      border:SetPoint("TOPLEFT", -2, 2)
      border:SetPoint("BOTTOMRIGHT", 2, -2)
    end
  end
end

function ns.PlayerWorldPos()
  local now = GetTime()
  if now == posTime then return posContinent, posX, posY end
  posTime, posContinent, posX, posY = now, nil, nil, nil
  -- 1.16.0: every step can hand back a secret value on a restricted client;
  -- a secret anywhere reads as no position, and no call is left unprotected.
  local okMap, mapID = pcall(C_Map.GetBestMapForUnit, "player")
  if not okMap or IsSecretValue(mapID) or not mapID then return end
  local okPos, pos = pcall(C_Map.GetPlayerMapPosition, mapID, "player")
  if not okPos or IsSecretValue(pos) or not pos then return end
  local okWorld, continent, world = pcall(C_Map.GetWorldPosFromMapPos, mapID, pos)
  if not okWorld or IsSecretValue(continent) or IsSecretValue(world) or not continent or not world then return end
  -- 1.15.4: a secret position (restricted client) reads as no position.
  local okXY, x, y = pcall(world.GetXY, world)
  if not okXY or IsSecretValue(continent) or IsSecretValue(x) or IsSecretValue(y) then return end
  if not ns.ValidSpot(continent, x, y) then return end
  posContinent, posX, posY = continent, x, y
  return continent, x, y
end

-- Width in yards of the minimap at each zoom level.
local OUTDOOR = { [0] = 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 3, 200, 133 + 1 / 3 }
local INDOOR = { [0] = 300, 240, 180, 120, 80, 50 }

function ns.MinimapRadius()
  if C_Minimap and C_Minimap.GetViewRadius then
    local radius = C_Minimap.GetViewRadius()
    if radius and radius > 0 then return radius end
  end
  local sizes = (IsIndoors and IsIndoors()) and INDOOR or OUTDOOR
  return (sizes[Minimap:GetZoom()] or OUTDOOR[0]) / 2
end

-- How far the minimap is turned. Zero unless "Rotate Minimap" is on; nil if
-- it is on but the game won't say which way you face.
function ns.MinimapFacing()
  if GetCVar("rotateMinimap") ~= "1" then return 0 end
  return GetPlayerFacing and GetPlayerFacing()
end

-- World position under the mouse on the minimap.
local function CursorWorldPos()
  local continent, px, py = ns.PlayerWorldPos()
  if not continent then return end
  local facing = ns.MinimapFacing()
  if not facing then return end
  local scale = Minimap:GetEffectiveScale()
  local cx, cy = GetCursorPosition()
  local mx, my = Minimap:GetCenter()
  local yardsPerPixel = ns.MinimapRadius() / (Minimap:GetWidth() / 2)
  local sx, sy = (cx / scale - mx) * yardsPerPixel, (cy / scale - my) * yardsPerPixel
  local cos, sin = math.cos(facing), math.sin(facing)
  local east, north = sx * cos - sy * sin, sx * sin + sy * cos
  return continent, px + north, py - east
end

---------------------------------------------------------------------------
-- Shared map / zone projection helpers (memoized, zero-alloc Vector2D)
---------------------------------------------------------------------------

local zoneForMapCache = {}
local mapContinentCache = {}
local zoneBoundsCache = {}
local centerVec, scratchVec, cornerVec

function ns.ZoneForMap(mapID)
  if not mapID then return nil end
  local cached = zoneForMapCache[mapID]
  if cached ~= nil then return cached ~= false and cached or nil end
  local cur = mapID
  local zoneType = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
  while cur and C_Map and C_Map.GetMapInfo do
    local info = C_Map.GetMapInfo(cur)
    if not info or info.mapType <= zoneType or not info.parentMapID or info.parentMapID == 0 then break end
    cur = info.parentMapID
  end
  zoneForMapCache[mapID] = cur or false
  return cur
end

function ns.ZoneMap()
  local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  if not mapID or IsSecretValue(mapID) then return nil end
  return ns.ZoneForMap(mapID)
end

function ns.MapContinent(mapID)
  if not mapID or not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
  local cached = mapContinentCache[mapID]
  if cached ~= nil then return cached ~= false and cached or nil end
  if not centerVec then centerVec = CreateVector2D(0.5, 0.5) end
  local ok, continent = pcall(C_Map.GetWorldPosFromMapPos, mapID, centerVec)
  if ok and continent and not IsSecretValue(continent) then
    mapContinentCache[mapID] = continent
    return continent
  end
  mapContinentCache[mapID] = false
  return nil
end

function ns.WorldToMap(continent, x, y, mapID)
  if not (C_Map and C_Map.GetMapPosFromWorldPos and CreateVector2D) then return nil end
  local vec
  if not scratchVec then scratchVec = CreateVector2D(x, y) end
  if scratchVec.SetXY then
    scratchVec:SetXY(x, y)
    vec = scratchVec
  else
    vec = CreateVector2D(x, y)
  end
  local ok, _, pos = pcall(C_Map.GetMapPosFromWorldPos, continent, vec, mapID)
  if not ok or not pos or IsSecretValue(pos) or not pos.GetXY then return nil end
  local mx, my = pos:GetXY()
  if mx and my and not IsSecretValue(mx) and not IsSecretValue(my) and mx >= 0 and mx <= 1 and my >= 0 and my <= 1 then
    return mx, my
  end
end

local CORNER_COORDS = { { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } }
local BOUNDS_PAD = 150
function ns.ZoneWorldBounds(mapID)
  if not mapID or not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
  local cached = zoneBoundsCache[mapID]
  if cached ~= nil then return cached ~= false and cached or nil end
  local cont, minX, maxX, minY, maxY
  for i = 1, 4 do
    local cc = CORNER_COORDS[i]
    local vec
    if not cornerVec then cornerVec = CreateVector2D(cc[1], cc[2]) end
    if cornerVec.SetXY then
      cornerVec:SetXY(cc[1], cc[2])
      vec = cornerVec
    else
      vec = CreateVector2D(cc[1], cc[2])
    end
    local ok, c, pos = pcall(C_Map.GetWorldPosFromMapPos, mapID, vec)
    if ok and c and pos and not IsSecretValue(c) and not IsSecretValue(pos) and pos.GetXY then
      local wx, wy = pos:GetXY()
      if type(wx) == "number" and type(wy) == "number" and not IsSecretValue(wx) and not IsSecretValue(wy) then
        if not cont then cont = c end
        if c == cont then
          if not minX or wx < minX then minX = wx end
          if not maxX or wx > maxX then maxX = wx end
          if not minY or wy < minY then minY = wy end
          if not maxY or wy > maxY then maxY = wy end
        end
      end
    end
  end
  if cont and minX and maxX and minY and maxY then
    local b = {
      continent = cont,
      minX = minX - BOUNDS_PAD,
      maxX = maxX + BOUNDS_PAD,
      minY = minY - BOUNDS_PAD,
      maxY = maxY + BOUNDS_PAD,
    }
    zoneBoundsCache[mapID] = b
    return b
  end
  zoneBoundsCache[mapID] = false
  return nil
end

---------------------------------------------------------------------------
-- Spot store
---------------------------------------------------------------------------

-- Spots are bucketed in squares of CELL yards so drawing only looks at the
-- few squares around you.
ns.CELL = 500

-- 1.15.4: world positions must be real, finite numbers in a sane range
-- (game coordinates are a few tens of thousands of yards at most), and the
-- continent a whole number. Anything else (shared spots, imports) is dropped.
local MAX_COORD = 1000000
function ns.ValidSpot(continent, x, y)
  if type(continent) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then return false end
  if IsSecretValue(continent) or IsSecretValue(x) or IsSecretValue(y) then return false end
  if continent ~= continent or continent < 0 or continent > 100000 or continent % 1 ~= 0 then return false end
  if x ~= x or y ~= y then return false end -- NaN
  if x > MAX_COORD or x < -MAX_COORD or y > MAX_COORD or y < -MAX_COORD then return false end -- also inf
  return true
end
local MERGE = 15 -- sightings this close (same category) are the same spot

local cellKeyCache = {}
function ns.CellKeyXY(cx, cy)
  local col = cellKeyCache[cx]
  if not col then
    col = {}
    cellKeyCache[cx] = col
  end
  local k = col[cy]
  if not k then
    k = cx .. ":" .. cy
    col[cy] = k
  end
  return k
end

function ns.CellKey(x, y)
  return ns.CellKeyXY(math.floor(x / ns.CELL), math.floor(y / ns.CELL))
end

-- Iterates spots on `continent` within optional `bounds` ({ continent, minX, maxX, minY, maxY }).
function ns.ForEachSpotInBounds(continent, bounds, fn)
  local cells = ns.db and ns.db.spots and ns.db.spots[continent]
  if not cells then return end
  if bounds and bounds.continent == continent then
    local cell = ns.CELL
    local minX, maxX, minY, maxY = bounds.minX, bounds.maxX, bounds.minY, bounds.maxY
    for cx = math.floor(minX / cell), math.floor(maxX / cell) do
      for cy = math.floor(minY / cell), math.floor(maxY / cell) do
        local list = cells[ns.CellKeyXY(cx, cy)]
        if list then
          for i = 1, #list do
            local spot = list[i]
            if spot.x >= minX and spot.x <= maxX and spot.y >= minY and spot.y <= maxY then
              fn(spot)
            end
          end
        end
      end
    end
  else
    for _, list in pairs(cells) do
      for i = 1, #list do
        fn(list[i])
      end
    end
  end
end

local function FindSpot(cells, x, y, category)
  local cx, cy = math.floor(x / ns.CELL), math.floor(y / ns.CELL)
  local best, bestDist, bestKey, bestIndex
  for i = cx - 1, cx + 1 do
    for j = cy - 1, cy + 1 do
      local key = ns.CellKeyXY(i, j)
      local list = cells[key]
      if list then
        for index, spot in ipairs(list) do
          if spot.c == category then
            local d = (spot.x - x) ^ 2 + (spot.y - y) ^ 2
            if d < MERGE * MERGE and (not bestDist or d < bestDist) then
              best, bestDist, bestKey, bestIndex = spot, d, key, index
            end
          end
        end
      end
    end
  end
  return best, bestKey, bestIndex
end

-- Read-only existence check sharing FindSpot & MERGE radius (used by Sync dry-run preview).
function ns.HasSpotAt(continent, x, y, category, name)
  local cells = ns.db and ns.db.spots and ns.db.spots[continent]
  if not cells then return false end
  local spot = FindSpot(cells, x, y, category)
  if not spot then return false end
  if name then return spot.n and spot.n[name] ~= nil or false end
  return true
end

local function Insert(cells, spot)
  local key = ns.CellKey(spot.x, spot.y)
  cells[key] = cells[key] or {}
  table.insert(cells[key], spot)
end

-- Record that node `name` was seen at x, y. exact = gathered there.
-- cave: true/false when known (indoors: a cave or building), nil if not.
local function AddSighting(continent, x, y, name, category, exact, cave, fromSync)
  local db = ns.db
  -- 1.15.0: saved spots switched off: learn nothing new.
  if db.savedSpots == false then return nil, false end
  if not ns.ValidSpot(continent, x, y) or type(name) ~= "string" then return nil, false end
  db.spots[continent] = db.spots[continent] or {}
  local cells = db.spots[continent]
  local spot, key, index = FindSpot(cells, x, y, category)
  local now = time()
  if spot then
    local isNew = not spot.n[name]
    local changed = isNew
    -- 1.13.0: the minimap shows a node here again, so it is back (or still
    -- has ore left): stop hiding it. Not in the first minute after the pick,
    -- while the game may still be taking the old dot away.
    if spot.pk and not exact and not fromSync and now - spot.pk >= 60 then
      spot.pk = nil
      isNew = true
      changed = true
    end
    spot.n[name] = now
    if spot.last ~= name then
      spot.last = name
      changed = true
    end
    if cave ~= nil then
      local newCave = cave or nil
      if spot.cave ~= newCave then
        spot.cave = newCave
        changed = true
      end
    end
    -- A gathered position beats one guessed from the minimap.
    if exact and not spot.e then
      table.remove(cells[key], index)
      spot.x, spot.y, spot.e = x, y, true
      Insert(cells, spot)
      changed = true
    end
    if exact and ns.ZoneMap then
      local zm = ns.ZoneMap()
      if zm then spot.m = zm end
    end
    if changed then
      if ns.bulkImport then
        ns.spotsVersion = ns.spotsVersion + 1
      elseif ns.OnSpotsChanged then
        ns.OnSpotsChanged()
      end
    end
    return spot, false
  end
  local spotMap = exact and ns.ZoneMap and ns.ZoneMap() or nil
  local created = { x = x, y = y, c = category, n = { [name] = now }, last = name, e = exact or nil, cave = cave or nil, m = spotMap }
  Insert(cells, created)
  -- Imports and shared spots don't rebuild the route or redraw per spot.
  if ns.bulkImport then
    ns.spotsVersion = ns.spotsVersion + 1
    return created, true
  end
  if ns.OnSpotsChanged then ns.OnSpotsChanged() end
  if not fromSync and ns.OnRouteNewSpot then ns.OnRouteNewSpot(continent, x, y, name, cave, created) end
  if not fromSync and ns.OnSyncNewSpot then ns.OnSyncNewSpot(continent, x, y, name, category, cave) end
  return created, true
end
ns.AddSighting = AddSighting

local MAX_SPOT_DROPS = 6

-- Single scheduled timer manager for picked-spot expiries (replaces per-gather C_Timer.After).
local pickedExpiries = {}
local pickedTimerAt = nil
local pickedTimerGen = 0

local function OnPickedExpiryTimer(gen)
  if gen ~= pickedTimerGen then return end
  pickedTimerAt = nil
  local now = time()
  local write, earliest = 0, nil
  for i = 1, #pickedExpiries do
    local t = pickedExpiries[i]
    if t > now then
      write = write + 1
      pickedExpiries[write] = t
      if not earliest or t < earliest then earliest = t end
    end
  end
  for i = write + 1, #pickedExpiries do pickedExpiries[i] = nil end
  if ns.OnSpotsChanged then ns.OnSpotsChanged() end
  if earliest and C_Timer and C_Timer.After then
    pickedTimerAt = earliest
    pickedTimerGen = pickedTimerGen + 1
    local nextGen = pickedTimerGen
    C_Timer.After(math.max(1, earliest - now), function() OnPickedExpiryTimer(nextGen) end)
  end
end

local function SchedulePickedExpiry(expiresAt)
  if not (C_Timer and C_Timer.After) then return end
  pickedExpiries[#pickedExpiries + 1] = expiresAt
  if not pickedTimerAt or expiresAt < pickedTimerAt then
    pickedTimerAt = expiresAt
    pickedTimerGen = pickedTimerGen + 1
    local gen = pickedTimerGen
    C_Timer.After(math.max(1, expiresAt - time()), function() OnPickedExpiryTimer(gen) end)
  end
end

function ns.RecordSpotGather(continent, x, y, category)
  local cells = ns.db and ns.db.spots and ns.db.spots[continent]
  if not cells then return end
  local spot = FindSpot(cells, x, y, category)
  if not spot then return end
  spot.g = (spot.g or 0) + 1
  spot.lt = time()
  -- 1.13.0: picked; its saved icon hides for a while (ns.IsPicked).
  spot.pk = spot.lt
  if ns.OnSpotsChanged then ns.OnSpotsChanged() end
  if ns.db.hidePicked then
    SchedulePickedExpiry(spot.lt + (ns.db.pickedMinutes or 10) * 60 + 1)
  end
end

-- 1.13.0: true while a spot you gathered is hidden (it's been picked and
-- can't be back yet). Clears itself once the time is up.
function ns.IsPicked(spot)
  local pk = spot.pk
  if not pk then return false end
  local db = ns.db
  if not db.hidePicked then return false end
  if time() - pk < (db.pickedMinutes or 10) * 60 then return true end
  spot.pk = nil
  return false
end

function ns.RecordSpotLoot(continent, x, y, category)
  local cells = ns.db and ns.db.spots and ns.db.spots[continent]
  if not cells or not GetNumLootItems then return end
  local spot = FindSpot(cells, x, y, category)
  if not spot then return end
  local count = GetNumLootItems() or 0
  if count <= 0 then return end
  spot.d = spot.d or {}
  local keys = 0
  for _ in pairs(spot.d) do keys = keys + 1 end
  for slot = 1, count do
    local link = GetLootSlotLink and GetLootSlotLink(slot)
    local id = ItemIDFromLink(link)
    if id then
      local _, _, quantity = GetLootSlotInfo(slot)
      local qty = tonumber(quantity) or 1
      if spot.d[id] then
        spot.d[id] = spot.d[id] + qty
      elseif keys < MAX_SPOT_DROPS then
        spot.d[id] = qty
        keys = keys + 1
      end
    end
  end
end

local function FormatAgo(seconds)
  if seconds < 60 then return "just now" end
  if seconds < 3600 then return math.floor(seconds / 60) .. "m ago" end
  if seconds < 86400 then return math.floor(seconds / 3600) .. "h ago" end
  return math.floor(seconds / 86400) .. "d ago"
end

-- Shared spot history lines for minimap & world map tooltips (DRY).
local dropScratch, dropPool, dropParts = {}, {}, {}
local function CompareDrops(a, b)
  if a.q ~= b.q then return a.q > b.q end
  return a.qty > b.qty
end

function ns.AppendSpotHistory(tooltip, spot)
  if not spot then return end
  if spot.g and spot.g > 0 then
    local line = string.format("Gathered %dx", spot.g)
    if spot.lt then
      line = line .. " (" .. FormatAgo(math.max(0, time() - spot.lt)) .. ")"
    end
    tooltip:AddLine(line, 0.72, 0.67, 0.56)
  end
  if spot.d then
    local nDrops = 0
    local getInfo = ns.GetItemInfo
    for id, qty in pairs(spot.d) do
      local iname, quality = nil, 1
      if getInfo then
        local ok, n, _, q = pcall(getInfo, id)
        if ok and type(n) == "string" and n ~= "" then iname, quality = n, tonumber(q) or 1 end
      end
      if iname then
        nDrops = nDrops + 1
        local entry = dropPool[nDrops]
        if not entry then entry = {}; dropPool[nDrops] = entry end
        entry.name, entry.qty, entry.q = iname, qty, quality
        dropScratch[nDrops] = entry
      end
    end
    for i = nDrops + 1, #dropScratch do dropScratch[i] = nil end
    if nDrops > 0 then
      if nDrops > 1 then table.sort(dropScratch, CompareDrops) end
      local shown = math.min(nDrops, 4)
      for i = 1, shown do
        local d = dropScratch[i]
        local hex = ns.QUALITY_HEX[d.q] or "ffffff"
        dropParts[i] = "|cff" .. hex .. d.name .. "|r x" .. d.qty
      end
      tooltip:AddLine("Drops: " .. table.concat(dropParts, ", ", 1, shown), 0.72, 0.67, 0.56, true)
    end
  end
end

-- How many spots are saved per node name, and in total (cached by continent & spotsVersion).
local countsPerName = {}
local countsVersion, countsContinent, countsTotal, countsHere = -1, nil, 0, 0
function ns.CountSpots()
  local continent = ns.PlayerWorldPos()
  if countsVersion == ns.spotsVersion and countsContinent == continent then
    return countsPerName, countsTotal, countsHere
  end
  wipe(countsPerName)
  local total, here = 0, 0
  for c, cells in pairs(ns.db.spots) do
    for _, list in pairs(cells) do
      for i = 1, #list do
        local spot = list[i]
        total = total + 1
        if c == continent then here = here + 1 end
        for name in pairs(spot.n) do countsPerName[name] = (countsPerName[name] or 0) + 1 end
      end
    end
  end
  countsVersion, countsContinent, countsTotal, countsHere = ns.spotsVersion, continent, total, here
  return countsPerName, total, here
end

function ns.ForgetAll()
  wipe(ns.db.spots)
  if ns.OnSpotsChanged then ns.OnSpotsChanged() end
  ns.Print("All saved spots forgotten.")
end

---------------------------------------------------------------------------
-- Learning from the minimap tooltip
---------------------------------------------------------------------------

local tooltipNames = {}
local function TooltipNames()
  wipe(tooltipNames)
  for i = 1, GameTooltip:NumLines() do
    local line = _G["GameTooltipTextLeft" .. i]
    local text = line and line:GetText()
    if Readable(text) then
      for part in (text .. "\n"):gmatch("(.-)\n") do
        local name = ns.Canon(Clean(part))
        if ns.Category(name) then tooltipNames[#tooltipNames + 1] = name end
      end
    end
  end
  return tooltipNames
end

local function ReadLeft1Text()
  return GameTooltipTextLeft1 and GameTooltipTextLeft1:GetText()
end

-- Fishing pools are often seen in the world rather than on the minimap.
-- Hovering one shows its name; you fish from about 15 yards away, so the
-- pool is taken to be that far ahead of you.
local lastWorldText
local function LearnWorldHover()
  if GameTooltip:GetOwner() == Minimap then return end
  local okU, _, u = pcall(GameTooltip.GetUnit, GameTooltip)
  if not okU or IsSecretValue(u) or u then return end
  local ok, text = pcall(ReadLeft1Text)
  if not ok or not Readable(text) or text == lastWorldText then return end
  lastWorldText = text
  local name = ns.Canon(Clean(text))
  if ns.Category(name) ~= "fish" then return end
  local continent, x, y = ns.PlayerWorldPos()
  local facing = GetPlayerFacing and GetPlayerFacing()
  if not continent or not facing then return end
  -- facing: 0 is north, turning towards west; x grows north, y grows west.
  AddSighting(continent, x + 15 * math.cos(facing), y + 15 * math.sin(facing), name, "fish", false)
end

local lastText, lastX, lastY, elapsedTotal = nil, nil, nil, 0
local watcher = CreateFrame("Frame")

local function WatcherOnUpdate(_, elapsed)
  elapsedTotal = elapsedTotal + elapsed
  if elapsedTotal < 0.1 then return end
  elapsedTotal = 0
  if ns.db and ns.db.learnHover and not ns.db.disableScan and GameTooltip:IsShown() then
    pcall(LearnWorldHover)
  else
    lastWorldText = nil
  end
  -- While the scanner (Scan.lua) is actively sweeping, the tooltip can show the points it
  -- asks about rather than what is under the mouse, so wait until the sweep finishes.
  if not ns.db or ns.db.disableScan or not ns.db.learnHover or (ns.ScannerSweeping and ns.ScannerSweeping())
      or not GameTooltip:IsShown()
      or GameTooltip:GetOwner() ~= Minimap then
    lastText, lastX, lastY = nil, nil, nil
    return
  end
  local ok, text = pcall(ReadLeft1Text)
  if not ok or not Readable(text) then return end
  -- Same text: only a new spot if the mouse moved on to another dot.
  local cx, cy = GetCursorPosition()
  local moved = lastX and ((cx - lastX) ^ 2 + (cy - lastY) ^ 2) > 100 * Minimap:GetEffectiveScale() ^ 2
  if text == lastText and not moved then return end
  lastText, lastX, lastY = text, cx, cy
  local okNames, names = pcall(TooltipNames)
  if not okNames or #names == 0 then return end
  local continent, x, y = CursorWorldPos()
  if not continent then return end
  for _, name in ipairs(names) do AddSighting(continent, x, y, name, ns.Category(name), false) end
end

local tooltipHooked = false
local function SyncWatcher()
  if not GameTooltip then return end
  if not tooltipHooked and GameTooltip.HookScript then
    tooltipHooked = true
    GameTooltip:HookScript("OnShow", function()
      if ns.db and ns.db.learnHover and not ns.db.disableScan then
        elapsedTotal = 0.1
        watcher:SetScript("OnUpdate", WatcherOnUpdate)
      end
    end)
    GameTooltip:HookScript("OnHide", function()
      watcher:SetScript("OnUpdate", nil)
      lastText, lastX, lastY, lastWorldText, elapsedTotal = nil, nil, nil, nil, 0
    end)
  end
  if ns.db and ns.db.learnHover and not ns.db.disableScan and GameTooltip:IsShown() then
    watcher:SetScript("OnUpdate", WatcherOnUpdate)
  else
    watcher:SetScript("OnUpdate", nil)
    lastText, lastX, lastY, lastWorldText, elapsedTotal = nil, nil, nil, nil, 0
  end
end

---------------------------------------------------------------------------
-- Learning from gathering
---------------------------------------------------------------------------

local function SpellName(id)
  if ns.GetSpellName then return ns.GetSpellName(id) end
end

-- Spell -> category. "Opening" opens chests but also many other things, so
-- it only counts for chests Gather Labels knows (Nodes.lua).
local GATHER_SPELLS = { ["Herb Gathering"] = "herb", ["Mining"] = "ore", ["Opening"] = "treasure" }

local REQUIREMENT_PATTERNS = {}
local function BuildRequirementPatterns()
  wipe(REQUIREMENT_PATTERNS)
  local seen = {}
  local function AddPattern(pat)
    if pat and not seen[pat] then
      seen[pat] = true
      REQUIREMENT_PATTERNS[#REQUIREMENT_PATTERNS + 1] = pat
    end
  end
  local globals = {
    "ERR_USE_LOCKED_WITH_SPELL_KNOWN_SI",
    "ERR_USE_LOCKED_WITH_SPELL_SI",
    "ERR_USE_LOCKED_WITH_ITEM_S",
    "SPELL_FAILED_MIN_SKILL",
    "ERR_USE_LOCKED",
  }
  for _, key in ipairs(globals) do
    AddPattern(FormatToPattern(_G[key], false))
  end
  AddPattern("^Requires .+$")
end

local function IsGatherRequirementError(message)
  if not Readable(message) or message == "" then return false end
  for _, pat in ipairs(REQUIREMENT_PATTERNS) do
    if message:find(pat) then return true end
  end
  return false
end

local function GatherCategory(name)
  local category = name and ns.Category(name)
  if category == "herb" or category == "ore" or category == "treasure" then
    return category
  end
end

local function FindInteractedNode()
  -- 1.15.4: GetUnit can hand back a secret value; only a plain nil means
  -- "no unit" (anything else, or an error, counts as a unit).
  local noUnit = false
  if GameTooltip and GameTooltip.GetUnit then
    local okUnit, unitName, unitToken = pcall(GameTooltip.GetUnit, GameTooltip)
    noUnit = okUnit and not IsSecretValue(unitName) and not IsSecretValue(unitToken)
      and unitName == nil and unitToken == nil
  end
  if noUnit and GameTooltip:IsShown() and GameTooltip:GetOwner() ~= Minimap then
    local ok, text = pcall(ReadLeft1Text)
    if ok and Readable(text) then
      local name = ns.Canon(Clean(text))
      local category = GatherCategory(name)
      if category then return name, category end
    end
  end
  if UnitName then
    if UnitGUID then
      local okGuid, guid = pcall(UnitGUID, "softinteract")
      if okGuid and Readable(guid) and not guid:find("^GameObject") then
        return nil
      end
    end
    if UnitIsInInteractRange then
      local okRange, inRange = pcall(UnitIsInInteractRange, "softinteract")
      if okRange and inRange == false then return nil end
    end
    local okName, raw = pcall(UnitName, "softinteract")
    if okName and Readable(raw) and raw ~= "" then
      local name = ns.Canon(Clean(raw))
      local category = GatherCategory(name)
      if category then return name, category end
    end
  end
end

local function RecordNodeAtPlayer(name, category)
  category = ns.NODES[name] and ns.NODES[name].category or category
  if not ns.NODES[name] and not ns.db.learned[name] then
    ns.db.learned[name] = category
    ns.namesVersion = ns.namesVersion + 1
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
  end
  local continent, x, y = ns.PlayerWorldPos()
  if continent then
    AddSighting(continent, x, y, name, category, true, (IsIndoors and IsIndoors()) and true or false)
  end
  return continent, x, y
end

local pending, pendingSkin, lastGather

local SKINNING_SPELLS = {
  [8613] = true, [8617] = true, [8618] = true, [10768] = true,
  [32678] = true, [50305] = true, [74522] = true, [102216] = true,
}

local function IsSkinningSpell(spellID, spellName)
  if spellID and SKINNING_SPELLS[spellID] then return true end
  if not Readable(spellName) or spellName == "" then return false end
  local localSkin = SpellName(8613)
  return spellName == "Skinning" or (localSkin and spellName == localSkin)
end

local priceHooksDone = false
local function HookPriceProviders()
  if priceHooksDone then return end
  local hookedAny = false
  local function OnPriceDataChanged()
    ns.ClearPriceCache()
    if ns.GlowChanged then ns.GlowChanged("showValue") end
  end
  if type(_G.GoldwrightAPI) == "table" and type(_G.GoldwrightAPI.RegisterCallback) == "function" then
    pcall(_G.GoldwrightAPI.RegisterCallback, "READY", OnPriceDataChanged)
    pcall(_G.GoldwrightAPI.RegisterCallback, "PRICES_CHANGED", OnPriceDataChanged)
    hookedAny = true
  end
  if type(_G.AuctionMaster) == "table" and type(_G.AuctionMaster.API) == "table"
      and type(_G.AuctionMaster.API.AddDataChangeListener) == "function" then
    pcall(_G.AuctionMaster.API.AddDataChangeListener, OnPriceDataChanged)
    hookedAny = true
  end
  if hookedAny then priceHooksDone = true end
end

local function HandleSpellcastSent(target, castGUID, spellID)
  local spellName = SpellName(spellID) or ""
  if IsSkinningSpell(spellID, spellName) then
    pendingSkin = { guid = castGUID, time = GetTime() }
    if ns.OnGatherStarted then ns.OnGatherStarted("skin") else ns.lastGatherCastTime = GetTime() end
    return
  end
  if not Readable(target) then return end
  target = ns.Canon(target)
  local category = GATHER_SPELLS[spellName]
  if category == "treasure" and ns.Category(target) ~= "treasure" then category = nil end
  if category and type(target) == "string" and target ~= "" then
    pending = { guid = castGUID, name = target, category = category, time = GetTime() }
    if ns.OnGatherStarted then ns.OnGatherStarted(category) else ns.lastGatherCastTime = GetTime() end
  end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("UNIT_SPELLCAST_SENT")
-- Only your own casts matter here, so don't wake up for everyone else's.
if not pcall(events.RegisterUnitEvent, events, "UNIT_SPELLCAST_SUCCEEDED", "player") then
  events:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
end
events:RegisterEvent("LOOT_READY")
events:RegisterEvent("LOOT_OPENED")
if not pcall(events.RegisterUnitEvent, events, "UNIT_SPELLCAST_FAILED", "player") then
  events:RegisterEvent("UNIT_SPELLCAST_FAILED")
end
if not pcall(events.RegisterUnitEvent, events, "UNIT_SPELLCAST_INTERRUPTED", "player") then
  events:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
end
events:RegisterEvent("UI_ERROR_MESSAGE")
events:SetScript("OnEvent", function(_, event, ...)
  if event == "ADDON_LOADED" then
    if ... == ADDON_NAME then
      InitDB()
      SyncWatcher()
      if ns.SyncScanner then ns.SyncScanner() end
      -- The game's own names for the gathering spells, for non-English clients.
      local herb, mining, opening = SpellName(2366), SpellName(2575), SpellName(3365)
      if herb then GATHER_SPELLS[herb] = "herb" end
      if mining then GATHER_SPELLS[mining] = "ore" end
      if opening then GATHER_SPELLS[opening] = "treasure" end
      BuildRequirementPatterns()
      HookPriceProviders()
    end
  elseif event == "PLAYER_LOGIN" then
    HookPriceProviders()
  elseif event == "UNIT_SPELLCAST_SENT" then
    local unit, target, castGUID, spellID = ...
    if IsSecretValue(unit) or unit ~= "player" or not ns.db then return end
    pcall(HandleSpellcastSent, target, castGUID, spellID)
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    local unit, castGUID = ...
    if unit ~= "player" then return end
    if pending then
      local ok, same = pcall(SafeEquals, castGUID, pending.guid)
      if ok and same then
        local name, category, alreadyLooted = pending.name, pending.category, pending.looted
        pending = nil
        local continent, x, y = RecordNodeAtPlayer(name, category)
        if continent then ns.RecordSpotGather(continent, x, y, category) end
        ns.lastGatherCastTime = GetTime()
        lastGather = { name = name, category = category, continent = continent, x = x, y = y, time = GetTime(), looted = alreadyLooted }
        if ns.OnGathered then ns.OnGathered(name, continent, x, y) end
        if ns.OnRouteGathered then ns.OnRouteGathered(continent, x, y) end
        return
      end
    end
    if pendingSkin then
      local ok, same = pcall(SafeEquals, castGUID, pendingSkin.guid)
      if ok and same then
        local alreadyLooted = pendingSkin.looted
        pendingSkin = nil
        ns.lastGatherCastTime = GetTime()
        lastGather = { time = GetTime(), looted = alreadyLooted }
      end
    end
  elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
    -- For nodes we didn't know, use the icon of what they gave.
    local hasItems = not GetNumLootItems or GetNumLootItems() > 0
    if lastGather and not lastGather.looted and GetTime() - lastGather.time < 5 and hasItems then
      local g = lastGather
      local name = g.name
      g.looted = true
      lastGather = nil
      if g.continent then ns.RecordSpotLoot(g.continent, g.x, g.y, g.category) end
      if ns.OnGatherLoot then ns.OnGatherLoot(name) end
      if name then
        local known = ns.NODES[name] and ns.NODES[name].item > 0
        if not known then
          if not ns.db.icons[name] and GetLootSlotInfo then
            local icon = GetLootSlotInfo(1)
            if icon then
              ns.db.icons[name] = icon
              iconCache[name] = nil
            end
          end
          if ns.db.items and not ns.db.items[name] and GetLootSlotLink then
            local link = GetLootSlotLink(1)
            local itemID = ItemIDFromLink(link)
            if itemID and itemID > 0 then
              ns.db.items[name] = itemID
            end
          end
        end
      end
    elseif hasItems and ((pending and not pending.looted) or (pendingSkin and not pendingSkin.looted)) then
      local active = (pending and not pending.looted) and pending or pendingSkin
      if GetTime() - (active.time or 0) < 6 then
        active.looted = true
        if ns.OnGatherLoot then ns.OnGatherLoot(active.name) end
      end
    end
  elseif event == "UNIT_SPELLCAST_INTERRUPTED" then
    local unit, castGUID = ...
    if unit ~= "player" then return end
    if pending then
      local ok, same = pcall(SafeEquals, castGUID, pending.guid)
      if ok and same then pending = nil; ns.lastGatherCastTime = nil end
    end
    if pendingSkin then
      local ok, same = pcall(SafeEquals, castGUID, pendingSkin.guid)
      if ok and same then pendingSkin = nil; ns.lastGatherCastTime = nil end
    end
  elseif event == "UNIT_SPELLCAST_FAILED" then
    local unit, castGUID = ...
    if unit ~= "player" then return end
    if pending then
      local ok, same = pcall(SafeEquals, castGUID, pending.guid)
      if ok and same then
        local name, category = pending.name, pending.category
        pending = nil
        ns.lastGatherCastTime = nil
        RecordNodeAtPlayer(name, category)
        return
      end
    end
    if pendingSkin then
      local ok, same = pcall(SafeEquals, castGUID, pendingSkin.guid)
      if ok and same then pendingSkin = nil; ns.lastGatherCastTime = nil end
    end
  elseif event == "UI_ERROR_MESSAGE" then
    if not ns.db then return end
    local errorType, message = ...
    if type(errorType) == "string" and message == nil then message = errorType end
    if not IsGatherRequirementError(message) then return end
    local name, category = FindInteractedNode()
    if name and category then
      RecordNodeAtPlayer(name, category)
    end
  end
end)

---------------------------------------------------------------------------
-- Unified notification dispatchers & settings changes
---------------------------------------------------------------------------

function ns.InvalidateFilterCache()
  ns.filterVersion = ns.filterVersion + 1
  wipe(colorNameCache)
  if ns.InvalidateSkillCaches then ns.InvalidateSkillCaches() end
end

function ns.NotifyFilterChanged(notifyGlow)
  ns.InvalidateFilterCache()
  if ns.RefreshPins then ns.RefreshPins() end
  if ns.RefreshMap then ns.RefreshMap() end
  if ns.RefreshHud then ns.RefreshHud() end
  if ns.ShineChanged then ns.ShineChanged() end
  if ns.OnSettingsChanged then ns.OnSettingsChanged() end
  if notifyGlow and ns.GlowChanged then ns.GlowChanged("glowKinds") end
end

function ns.NotifySpotsChanged()
  ns.spotsVersion = ns.spotsVersion + 1
  if ns.RefreshPins then ns.RefreshPins() end
  if ns.RefreshMap then ns.RefreshMap() end
  if ns.RefreshHud then ns.RefreshHud() end
  if ns.ShineChanged then ns.ShineChanged() end
  if ns.OnSettingsChanged then ns.OnSettingsChanged() end
end
ns.OnSpotsChanged = ns.NotifySpotsChanged

function ns.Set(key, value)
  ns.db[key] = value
  if key == "shortNames" or key == "hideAbove" or key == "hideGrey" then
    ns.InvalidateFilterCache()
  end
  if (key == "scan" or key == "disableScan") and ns.db.scan and not ns.db.disableScan and ns.ResetScanner then ns.ResetScanner() end
  if (key == "scan" or key == "disableScan" or key == "enabled") and ns.SyncScanner then ns.SyncScanner() end
  if key == "learnHover" or key == "disableScan" then SyncWatcher() end
  if key == "savedSpots" and not value then
    -- Nothing saved is shown: no route, no arrow, no map pin on a saved spot.
    if ns.RouteActive and ns.RouteActive() and ns.StopRoute then ns.StopRoute() end
    if ns.ClearTarget then ns.ClearTarget() end
    if ns.UnmarkInWorld then ns.UnmarkInWorld() end
  end
  if key == "routeEnabled" and not value and ns.StopRoute then ns.StopRoute() end
  if key == "savedSpots" or key == "hidePicked" or key == "pickedMinutes" then
    ns.NotifySpotsChanged()
  else
    if ns.RefreshPins then ns.RefreshPins() end
    if (key == "roundIcons" or key:find("^map") or key:find("^route") or key == "shortNames" or key == "hideAbove" or key == "hideGrey") and ns.RefreshMap then
      ns.RefreshMap()
    end
    if (key == "roundIcons" or key:find("^hud") or key == "enabled" or key == "ringMode" or key == "shortNames" or key == "hideAbove" or key == "hideGrey" or key == "showSaved" or key == "iconSize") and ns.RefreshHud then
      ns.RefreshHud()
    end
    if (key == "autoShine" or key == "worldMark" or key == "shineRange" or key == "hideAbove" or key == "hideGrey") and ns.ShineChanged then
      ns.ShineChanged()
    end
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
  end
  if (key == "tracker" or key == "trackerCompact" or key == "trackerAutoPause") and ns.TrackerSettingsChanged then ns.TrackerSettingsChanged() end
  if (key == "worldMark" or key == "routeMapPin") and ns.WorldMarkChanged then ns.WorldMarkChanged() end
  if (key == "shineRange" or key == "shineAnim") and ns.SparkleChanged then ns.SparkleChanged() end
  if (key:find("^glow") or key == "showValue") and ns.GlowChanged then ns.GlowChanged(key) end
  if (key == "enabled" or key == "hudEnabled" or key == "autoShine") and ns.RefreshMinimapButton then ns.RefreshMinimapButton() end
  if key == "arrowLocked" and ns.RefreshRouteArrow then ns.RefreshRouteArrow() end
end

function ns.SetNameShown(name, on)
  ns.db.hidden[name] = (not on) or nil
  ns.NotifyFilterChanged(true)
end

function ns.SetCategoryShown(category, on)
  for _, name in ipairs(ns.NamesFor(category)) do ns.db.hidden[name] = (not on) or nil end
  ns.NotifyFilterChanged(true)
end

-- Quick 1-click filter presets ("profs", "skillups", "valuable").
function ns.ApplyPreset(categories, mode)
  if not ns.db or not categories then return end
  if mode == "profs" then
    for _, cat in ipairs(categories) do
      local have = (cat == "herb" or cat == "ore") and ((ns.SkillRank and ns.SkillRank(cat)) or 0) > 0
      local on = (cat ~= "herb" and cat ~= "ore") or have
      for _, name in ipairs(ns.NamesFor(cat)) do
        ns.db.hidden[name] = (not on) or nil
      end
    end
  elseif mode == "skillups" then
    for _, cat in ipairs(categories) do
      for _, name in ipairs(ns.NamesFor(cat)) do
        local _, have, color = ns.SkillInfo and ns.SkillInfo(name)
        local keep = true
        if have ~= nil then
          keep = (color == "ff8040" or color == "ffff00" or color == "40c040")
        end
        ns.db.hidden[name] = (not keep) or nil
      end
    end
  elseif mode == "valuable" then
    for _, cat in ipairs(categories) do
      local names = ns.NamesFor(cat)
      local priced, priceMap = {}, {}
      for _, name in ipairs(names) do
        local p = (ns.NodePrice and ns.NodePrice(name)) or 0
        priceMap[name] = p
        if p > 0 then priced[#priced + 1] = p end
      end
      if #priced > 0 then
        table.sort(priced, function(a, b) return a > b end)
        local cutoff = priced[math.max(1, math.min(#priced, math.ceil(#priced * 0.4)))]
        for _, name in ipairs(names) do
          ns.db.hidden[name] = (priceMap[name] < cutoff) or nil
        end
      end
    end
  end
  ns.NotifyFilterChanged(true)
end

SLASH_GATHERLABELS1 = "/glabels"
SLASH_GATHERLABELS2 = "/gatherlabels"
SlashCmdList.GATHERLABELS = function(msg)
  msg = Trim((msg or ""):lower())
  if msg == "minimap" then
    ns.SetMinimapShown(ns.db.minimapHidden)
  elseif msg == "on" or msg == "off" then
    ns.Set("enabled", msg == "on")
    ns.Print("Minimap icons " .. (msg == "on" and "on." or "off."))
  elseif msg == "route" then
    ns.StartRoute()
  elseif msg == "stop" then
    ns.StopRoute()
  elseif msg == "skip" then
    if ns.SkipRouteStop then ns.SkipRouteStop() end
  elseif msg == "reverse" then
    if ns.ReverseRoute then ns.ReverseRoute() end
  elseif msg == "lock" then
    ns.Set("arrowLocked", not ns.db.arrowLocked)
    ns.Print(ns.db.arrowLocked and "Route arrow locked." or "Route arrow unlocked.")
  elseif msg == "zone" then
    if ns.ShowZoneTab then ns.ShowZoneTab() end
  elseif msg == "map" then
    if ns.ShowMapTab then ns.ShowMapTab() end
  elseif msg == "hud debug" or msg == "huddebug" then
    if ns.HudDebug then ns.HudDebug() end
  elseif msg == "hud" then
    if ns.ToggleHud then ns.ToggleHud() end
  elseif msg == "shine" then
    ns.ToggleShine()
  elseif msg == "glow" then
    ns.Set("glow", not ns.db.glow)
    ns.Print("Close-up glow " .. (ns.db.glow and "on." or "off."))
  elseif msg == "glow debug" or msg == "glowdebug" then
    ns.GlowDebug()
  elseif msg == "glow test" or msg == "glow preview" then
    ns.GlowPreview()
  elseif msg == "session" then
    ns.Set("tracker", not ns.db.tracker)
  elseif msg == "compact" then
    ns.Set("trackerCompact", not ns.db.trackerCompact)
  elseif msg == "lootchat" or msg == "chatloot" then
    ns.Set("chatLootValue", not ns.db.chatLootValue)
    ns.Print("Chat loot value " .. (ns.db.chatLootValue and "on." or "off."))
  elseif msg == "pause" then
    if ns.ToggleSessionPause then ns.ToggleSessionPause() end
  elseif msg == "reset" then
    ns.ResetSession()
  elseif msg == "export" or msg == "import" then
    if ns.ShowSyncDialog then ns.ShowSyncDialog(msg) end
  elseif msg == "scantest" then
    ns.ScanTest()
  elseif msg == "scanmode direct" or msg == "scanmode move" then
    ns.Set("scanMode", msg:match("(%a+)$"))
    ns.Print("Scan mode: " .. ns.db.scanMode .. ".")
  elseif msg:match("^picked") then
    local n = tonumber(msg:match("^picked%s+(%d+)"))
    if n then
      n = math.max(2, math.min(60, math.floor(n)))
      ns.Set("pickedMinutes", n)
      ns.Set("hidePicked", true)
      ns.Print("Picked nodes hide for " .. n .. " minutes.")
    else
      ns.Set("hidePicked", not ns.db.hidePicked)
      ns.Print("Hide picked nodes " .. (ns.db.hidePicked and ("on (" .. ns.db.pickedMinutes .. " minutes)") or "off") .. ".")
    end
  elseif msg == "spots" then
    ns.Set("savedSpots", ns.db.savedSpots == false)
    ns.Print("Saved spots " .. (ns.db.savedSpots ~= false and "on." or "off (kept, not deleted)."))
  elseif msg == "help" then
    ns.Print("/glabels opens Settings. /glabels on|off shows or hides the icons. "
      .. "/glabels minimap shows or hides the minimap button. "
      .. "/glabels zone shows herbs, ore and fish in this zone. "
      .. "/glabels route starts a farming route in this zone, /glabels stop ends it, /glabels skip or reverse adjusts it, /glabels lock locks the arrow. "
      .. "/glabels hud toggles the transparent center-screen Farm HUD (/glabels hud debug shows status). "
      .. "/glabels session shows or hides the session tracker, /glabels reset starts a new session. "
      .. "/glabels export or /glabels import opens spot backup and sharing. "
      .. "/glabels picked turns hiding picked nodes on or off, /glabels picked 15 sets how many minutes they hide. "
      .. "/glabels shine turns the sparkle on the nearest node on or off. "
      .. "/glabels glow turns the close-up glow on or off, /glabels glow test shows it, /glabels glow debug says what it sees.")
  else
    ns.ToggleSettings()
  end
end
