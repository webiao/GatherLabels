local ADDON_NAME, ns = ...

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
  hideAbove = false,  -- hide nodes your gathering skill is too low for
  hideGrey = false,   -- hide nodes that no longer give skill-ups (grey)
  tracker = true,     -- show the gathering session panel
  trackerCompact = false,
  trackerAutoPause = true,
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
  routeEnabled = true,    -- master toggle for farming routes
  routePerZone = true,    -- keep farming routes strictly inside the current zone
  routeByValue = false,   -- prioritize higher AH-value nodes when ordering stops
  routeSkipCaves = false, -- omit cave/indoor spots from farming routes
  routeAutoRecalc = true, -- recalculate active route after new zone spots are discovered
  routeRecalcCount = 5,   -- new spots before auto-recalculating the active route
  -- Transparent center-screen Farm HUD (Hud.lua) - off by default
  hudEnabled = false,
  hudSize = 260,    -- diameter in px (160..420)
  hudRange = 160,   -- radius in yards (80..300)
  hudAlpha = 75,    -- opacity percent (20..100)
  hudLabels = true, -- node names under HUD pins
  hudRoute = true,  -- draw active farming route on HUD
  hudCompass = true,-- cardinal markers and range rings
  hudCombat = true, -- auto-hide HUD in combat
  hudLiveDots = true, -- project Blizzard's transparent Minimap tracking dots onto HUD
  hudSeamless = false, -- hide rings/compass/arrow/blobs while keeping nodes & live Find icons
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
  Clamp("hudSize", 160, 420)
  Clamp("hudRange", 80, 300)
  Clamp("hudAlpha", 20, 100)
  if type(db.shineRange) ~= "number" then db.shineRange = DEFAULTS.shineRange end
  db.shineRange = math.max(20, math.min(150, math.floor(db.shineRange + 0.5)))
  ns.db = db
end

-- Shared polar coordinate projection (world delta -> screen x, y rotated by facing).
function ns.ProjectWorldDelta(north, east, facing, pixelsPerYard)
  local cos, sin = math.cos(facing), math.sin(facing)
  return (east * cos + north * sin) * pixelsPerYard,
         (north * cos - east * sin) * pixelsPerYard
end

---------------------------------------------------------------------------
-- Shared prices & currency formatting (used by Glow, Tracker, tooltips)
---------------------------------------------------------------------------

local priceCache = {}
local PRICE_TTL = 60

local function GoodPrice(price)
  return type(price) == "number" and not (issecretvalue and issecretvalue(price)) and price > 0
end

local function GoldwrightPrice(itemID)
  local gw = _G.Goldwright
  if type(gw) ~= "table" or type(gw.ItemData) ~= "function" then return nil end
  -- Never query GW.ItemData before Goldwright has loaded its data pack on PLAYER_LOGIN,
  -- otherwise Goldwright's internal cache permanently stores `false` for that itemID.
  local hasPack = gw.pack ~= nil
  if not hasPack then
    local okS, scans = pcall(function() return gw.HouseScans and gw.HouseScans() end)
    if not (okS and type(scans) == "table" and next(scans) ~= nil) then
      return nil
    end
  end
  local okH, house = pcall(function() return (gw.House and gw.House()) or gw.house end)
  local side = (okH and type(house) == "table" and house.side)
    or (UnitFactionGroup and (UnitFactionGroup("player") == "Horde" and "H" or "A"))
    or "A"
  local okD, data = pcall(gw.ItemData, itemID)
  if okD and type(data) == "table" then
    local d = data[side] or data.A or data.H or data.N
    if type(d) == "table" then
      for _, field in ipairs({ "mv", "min", "avg7", "avg30" }) do
        local p = d[field]
        if GoodPrice(p) then return p end
      end
    end
  end
  if type(gw.RecentPrice) == "function" then
    local okR, p = pcall(gw.RecentPrice, itemID, side)
    if okR and GoodPrice(p) then return p end
  end
end

-- Returns (copper, fromAuction, sourceName). Cached per itemID (60s for AH, 2s fallback).
-- Sources: Goldwright -> AuctionMaster -> Auctionator -> TSM -> GetAuctionBuyout -> vendor.
function ns.ItemPrice(itemID)
  if type(itemID) ~= "number" or itemID <= 0 then return 0, false, nil end
  local now = GetTime and GetTime() or 0
  local cached = priceCache[itemID]
  if cached then
    local ttl = cached.a and PRICE_TTL or 2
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
  if price == 0 then
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if getInfo then
      local ok, p = pcall(function() return select(11, getInfo(itemID)) end)
      if ok and GoodPrice(p) then price, source = p, "vendor" end
    end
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
  local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if getInstant then
    local ok, v = pcall(getInstant, name)
    if ok and type(v) == "number" and v > 0 then id = v end
  end
  if not id then
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if getInfo then
      local ok, _, link = pcall(getInfo, name)
      if ok and type(link) == "string" and not (issecretvalue and issecretvalue(link)) then
        local parsed = tonumber(link:match("item:(%d+)"))
        if parsed and parsed > 0 then id = parsed end
      end
    end
  end
  itemIDByNameCache[name] = id or false
  return id
end

function ns.NodePrice(name)
  if type(name) ~= "string" or name == "" then return 0, false, nil end
  local node = ns.NODES[name]
  local itemID = node and node.item and node.item > 0 and node.item or LookupItemIDByName(name)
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

local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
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

local canon, canonCount = {}, 0
function ns.Canon(name)
  if ns.NODES[name] or ns.db.learned[name] then return name end
  local base = canon[name]
  if base == nil then
    base = CanonFishPool(name) or false
    if not base then
      for _, modern in ipairs(ns.MODERN) do
        if name:find(modern, 1, true) then
          base = modern
          break
        end
      end
    end
    if canonCount > 500 then
      wipe(canon)
      canonCount = 0
    end
    canon[name], canonCount = base, canonCount + 1
  end
  return base or name
end

-- Current Retail (not Classic and not WoW Forever, which report a low
-- interface number).
ns.IS_RETAIL = ((GetBuildInfo and select(4, GetBuildInfo())) or 0) >= 100000

function ns.Icon(name)
  if iconCache[name] then return iconCache[name] end
  local node, icon = ns.NODES[name], nil
  if node and node.item > 0 and GetItemIcon then icon = GetItemIcon(node.item) end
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

-- Expansion of the running game, so the settings list only nodes that exist.
function ns.GameExpansion()
  if ns.IS_FOREVER then return 0 end
  local toc = GetBuildInfo and select(4, GetBuildInfo())
  if type(toc) == "number" and toc >= 10000 then
    return math.floor(toc / 10000) - 1
  end
  if GetClientDisplayExpansionLevel then return GetClientDisplayExpansionLevel() end
  if GetExpansionLevel then return GetExpansionLevel() end
  return 0
end

-- Names to list in Settings for one category: known nodes for this game
-- version, then any learned ones.
function ns.NamesFor(category)
  local list, maxExp = {}, ns.GameExpansion()
  for _, name in ipairs(ns.NODE_LIST[category]) do
    local node = ns.NODES[name]
    if node.exp <= maxExp then list[#list + 1] = name end
  end
  local extra = {}
  for name, c in pairs(ns.db.learned) do
    if c == category and not ns.NODES[name] then extra[#extra + 1] = name end
  end
  table.sort(extra)
  for _, name in ipairs(extra) do list[#list + 1] = name end
  return list
end

---------------------------------------------------------------------------
-- Positions
---------------------------------------------------------------------------

-- Player position in world yards: x grows to the north, y to the west.
-- Returns nothing inside dungeons and other places the game hides it.
-- Asked by the pins, the arrow, the sparkle and the scanner, often in the
-- same frame; worked out once per frame (GetTime() is the frame's time).
local posTime, posContinent, posX, posY
function ns.PlayerWorldPos()
  local now = GetTime()
  if now == posTime then return posContinent, posX, posY end
  posTime, posContinent, posX, posY = now, nil, nil, nil
  local mapID = C_Map.GetBestMapForUnit("player")
  if not mapID then return end
  local pos = C_Map.GetPlayerMapPosition(mapID, "player")
  if not pos then return end
  local continent, world = C_Map.GetWorldPosFromMapPos(mapID, pos)
  if not continent or not world then return end
  local x, y = world:GetXY()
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
-- Spot store
---------------------------------------------------------------------------

-- Spots are bucketed in squares of CELL yards so drawing only looks at the
-- few squares around you.
ns.CELL = 500
local MERGE = 15 -- sightings this close (same category) are the same spot

function ns.CellKey(x, y)
  return math.floor(x / ns.CELL) .. ":" .. math.floor(y / ns.CELL)
end

local function FindSpot(cells, x, y, category)
  local cx, cy = math.floor(x / ns.CELL), math.floor(y / ns.CELL)
  local best, bestDist, bestKey, bestIndex
  for i = cx - 1, cx + 1 do
    for j = cy - 1, cy + 1 do
      local key = i .. ":" .. j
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

local function Insert(cells, spot)
  local key = ns.CellKey(spot.x, spot.y)
  cells[key] = cells[key] or {}
  table.insert(cells[key], spot)
end

-- Record that node `name` was seen at x, y. exact = gathered there.
-- cave: true/false when known (indoors: a cave or building), nil if not.
local function AddSighting(continent, x, y, name, category, exact, cave)
  local db = ns.db
  db.spots[continent] = db.spots[continent] or {}
  local cells = db.spots[continent]
  local spot, key, index = FindSpot(cells, x, y, category)
  local now = time()
  if spot then
    local isNew = not spot.n[name]
    spot.n[name] = now
    spot.last = name
    if cave ~= nil then spot.cave = cave or nil end
    -- A gathered position beats one guessed from the minimap.
    if exact and not spot.e then
      table.remove(cells[key], index)
      spot.x, spot.y, spot.e = x, y, true
      Insert(cells, spot)
    end
    if exact and ns.ZoneMap then
      local zm = ns.ZoneMap()
      if zm then spot.m = zm end
    end
    if isNew and ns.OnSpotsChanged then ns.OnSpotsChanged() end
    return
  end
  local spotMap = exact and ns.ZoneMap and ns.ZoneMap() or nil
  local created = { x = x, y = y, c = category, n = { [name] = now }, last = name, e = exact or nil, cave = cave or nil, m = spotMap }
  Insert(cells, created)
  if ns.OnSpotsChanged then ns.OnSpotsChanged() end
  if ns.OnRouteNewSpot then ns.OnRouteNewSpot(continent, x, y, name, cave, created) end
end
ns.AddSighting = AddSighting

-- How many spots are saved per node name, and in total.
function ns.CountSpots()
  local perName, total, here = {}, 0, 0
  local continent = ns.PlayerWorldPos()
  for c, cells in pairs(ns.db.spots) do
    for _, list in pairs(cells) do
      for _, spot in ipairs(list) do
        total = total + 1
        if c == continent then here = here + 1 end
        for name in pairs(spot.n) do perName[name] = (perName[name] or 0) + 1 end
      end
    end
  end
  return perName, total, here
end

function ns.ForgetAll()
  wipe(ns.db.spots)
  if ns.OnSpotsChanged then ns.OnSpotsChanged() end
  ns.Print("All saved spots forgotten.")
end

---------------------------------------------------------------------------
-- Learning from the minimap tooltip
---------------------------------------------------------------------------

-- Drop color codes and inline icons, trim spaces.
local function Clean(text)
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  text = text:gsub("|T.-|t", ""):gsub("|A.-|a", "")
  return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end
ns.Clean = Clean

-- Retail can hand back "secret" text addons may not read; treat it as nothing.
local function Readable(text)
  return type(text) == "string" and not (issecretvalue and issecretvalue(text))
end
ns.Readable = Readable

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
  if GameTooltip:GetOwner() == Minimap or GameTooltip:GetUnit() then return end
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

local function SyncWatcher()
  if ns.db and ns.db.learnHover and not ns.db.disableScan then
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
  if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
  if GetSpellInfo then return (GetSpellInfo(id)) end
end

-- Spell -> category. "Opening" opens chests but also many other things, so
-- it only counts for chests Gather Labels knows (Nodes.lua).
local GATHER_SPELLS = { ["Herb Gathering"] = "herb", ["Mining"] = "ore", ["Opening"] = "treasure" }

local function FormatToPattern(fmt)
  if type(fmt) ~= "string" or fmt == "" then return nil end
  local pat = fmt:gsub("%%%d*%$?s", "S"):gsub("%%%d*%$?d", "D")
  pat = pat:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
  pat = pat:gsub("S", ".+"):gsub("D", "%%d+")
  return "^" .. pat .. "$"
end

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
    AddPattern(FormatToPattern(_G[key]))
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
  if GameTooltip and GameTooltip:IsShown() and GameTooltip:GetOwner() ~= Minimap and not GameTooltip:GetUnit() then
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
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
  end
  local continent, x, y = ns.PlayerWorldPos()
  if continent then
    AddSighting(continent, x, y, name, category, true, (IsIndoors and IsIndoors()) and true or false)
  end
  return continent, x, y
end

local pending, pendingSkin, lastGather

local function IsSkinningSpell(spellID, spellName)
  if spellID == 8613 then return true end
  if type(spellName) ~= "string" or spellName == "" then return false end
  local localSkin = SpellName(8613)
  return spellName == "Skinning" or (localSkin and spellName == localSkin)
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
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
    end
  elseif event == "UNIT_SPELLCAST_SENT" then
    local unit, target, castGUID, spellID = ...
    if unit ~= "player" or not ns.db then return end
    pcall(function()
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
    end)
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    local unit, castGUID = ...
    if unit ~= "player" then return end
    if pending then
      local ok, same = pcall(function() return castGUID == pending.guid end)
      if ok and same then
        local name, category, alreadyLooted = pending.name, pending.category, pending.looted
        pending = nil
        local continent, x, y = RecordNodeAtPlayer(name, category)
        ns.lastGatherCastTime = GetTime()
        lastGather = { name = name, time = GetTime(), looted = alreadyLooted }
        if ns.OnGathered then ns.OnGathered(name, continent, x, y) end
        return
      end
    end
    if pendingSkin then
      local ok, same = pcall(function() return castGUID == pendingSkin.guid end)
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
      local name = lastGather.name
      lastGather.looted = true
      lastGather = nil
      if ns.OnGatherLoot then ns.OnGatherLoot(name) end
      if name then
        local known = ns.NODES[name] and ns.NODES[name].item > 0
        if not known and not ns.db.icons[name] and GetLootSlotInfo then
          local icon = GetLootSlotInfo(1)
          if icon then
            ns.db.icons[name] = icon
            iconCache[name] = nil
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
      local ok, same = pcall(function() return castGUID == pending.guid end)
      if ok and same then pending = nil; ns.lastGatherCastTime = nil end
    end
    if pendingSkin then
      local ok, same = pcall(function() return castGUID == pendingSkin.guid end)
      if ok and same then pendingSkin = nil; ns.lastGatherCastTime = nil end
    end
  elseif event == "UNIT_SPELLCAST_FAILED" then
    local unit, castGUID = ...
    if unit ~= "player" then return end
    if pending then
      local ok, same = pcall(function() return castGUID == pending.guid end)
      if ok and same then
        local name, category = pending.name, pending.category
        pending = nil
        ns.lastGatherCastTime = nil
        RecordNodeAtPlayer(name, category)
        return
      end
    end
    if pendingSkin then
      local ok, same = pcall(function() return castGUID == pendingSkin.guid end)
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
-- Settings changes and slash command
---------------------------------------------------------------------------

function ns.Set(key, value)
  ns.db[key] = value
  if (key == "scan" or key == "disableScan") and ns.db.scan and not ns.db.disableScan and ns.ResetScanner then ns.ResetScanner() end
  if (key == "scan" or key == "disableScan" or key == "enabled") and ns.SyncScanner then ns.SyncScanner() end
  if key == "learnHover" or key == "disableScan" then SyncWatcher() end
  if ns.OnSettingsChanged then ns.OnSettingsChanged() end
  if ns.RefreshPins then ns.RefreshPins() end
  if (key == "tracker" or key == "trackerCompact" or key == "trackerAutoPause") and ns.TrackerSettingsChanged then ns.TrackerSettingsChanged() end
  if key == "worldMark" and ns.WorldMarkChanged then ns.WorldMarkChanged() end
  if (key == "autoShine" or key == "worldMark" or key == "shineRange" or key == "hideAbove" or key == "hideGrey") and ns.ShineChanged then ns.ShineChanged() end
  if (key == "shineRange" or key == "shineAnim") and ns.SparkleChanged then ns.SparkleChanged() end
  if (key:find("^glow") or key == "showValue") and ns.GlowChanged then ns.GlowChanged(key) end
  if (key:find("^map") or key:find("^route") or key == "shortNames" or key == "hideAbove" or key == "hideGrey") and ns.RefreshMap then ns.RefreshMap() end
  if key == "routeEnabled" and not value and ns.StopRoute then ns.StopRoute() end
  if (key:find("^hud") or key == "enabled" or key == "ringMode" or key == "shortNames" or key == "hideAbove" or key == "hideGrey") and ns.RefreshHud then ns.RefreshHud() end
end

function ns.SetNameShown(name, on)
  ns.db.hidden[name] = (not on) or nil
  if ns.OnSettingsChanged then ns.OnSettingsChanged() end
  if ns.RefreshPins then ns.RefreshPins() end
  if ns.RefreshMap then ns.RefreshMap() end
  if ns.ShineChanged then ns.ShineChanged() end
end

function ns.SetCategoryShown(category, on)
  for _, name in ipairs(ns.NamesFor(category)) do ns.db.hidden[name] = (not on) or nil end
  if ns.OnSettingsChanged then ns.OnSettingsChanged() end
  if ns.RefreshPins then ns.RefreshPins() end
  if ns.RefreshMap then ns.RefreshMap() end
  if ns.ShineChanged then ns.ShineChanged() end
end

SLASH_GATHERLABELS1 = "/glabels"
SLASH_GATHERLABELS2 = "/gatherlabels"
SlashCmdList.GATHERLABELS = function(msg)
  msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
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
  elseif msg == "zone" then
    if ns.ShowZoneTab then ns.ShowZoneTab() end
  elseif msg == "map" then
    if ns.ShowMapTab then ns.ShowMapTab() end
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
  elseif msg == "scantest" then
    ns.ScanTest()
  elseif msg == "scanmode direct" or msg == "scanmode move" then
    ns.Set("scanMode", msg:match("(%a+)$"))
    ns.Print("Scan mode: " .. ns.db.scanMode .. ".")
  elseif msg == "help" then
    ns.Print("/glabels opens Settings. /glabels on|off shows or hides the icons. "
      .. "/glabels minimap shows or hides the minimap button. "
      .. "/glabels zone shows herbs, ore and fish in this zone. "
      .. "/glabels route starts a farming route in this zone, /glabels stop ends it, /glabels skip or reverse adjusts it. "
      .. "/glabels hud toggles the transparent center-screen Farm HUD. "
      .. "/glabels session shows or hides the session tracker, /glabels reset starts a new session. "
      .. "/glabels shine turns the sparkle on the nearest node on or off. "
      .. "/glabels glow turns the close-up glow on or off, /glabels glow test shows it, /glabels glow debug says what it sees.")
  else
    ns.ToggleSettings()
  end
end
