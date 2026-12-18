local _, ns = ...

-- Every herb and ore node the addon knows by name. The item is what the node
-- gives you; its icon is the one drawn on the minimap. exp is the expansion
-- the node comes from (0 Classic, 1 Burning Crusade, 2 Wrath), so the
-- settings only list nodes that exist in the game version you're playing.
-- Newer expansions (Retail) are listed by the name of what they give: in the
-- world they come as "Rich ...", "Lush ...", "... Deposit" and so on, and all
-- of those count as the one name. Their icon is learned from your first loot.
-- Nodes not listed at all are learned the first time you gather them;
-- WoW Forever additions below are gated by ns.IS_FOREVER.

local function IsForeverClient()
  -- 1.15.4: the game's own project id first (WOW_PROJECT_CAMELOT exists only
  -- on Forever); the build number only if that constant is missing.
  if WOW_PROJECT_CAMELOT ~= nil then return WOW_PROJECT_ID == WOW_PROJECT_CAMELOT end
  if not GetBuildInfo then return false end
  local ok, version, _, _, toc = pcall(GetBuildInfo)
  if not ok then return false end
  if type(toc) == "number" and toc >= 16000 and toc < 17000 then return true end
  if type(version) == "string" then
    local major, minor = version:match("^(%d+)%.(%d+)")
    if tonumber(major) == 1 and (tonumber(minor) or 0) >= 60 then return true end
  end
  return false
end
ns.IS_FOREVER = IsForeverClient()

ns.CATEGORIES = {
  { key = "herb", label = "Herbs", fallbackIcon = "Interface\\Icons\\INV_Misc_Flower_02" },
  { key = "ore", label = "Ore", fallbackIcon = "Interface\\Icons\\INV_Ore_Copper_01" },
  { key = "fish", label = "Fishing", fallbackIcon = "Interface\\Icons\\INV_Misc_Fish_02" },
  { key = "treasure", label = "Treasure", fallbackIcon = "Interface\\Icons\\INV_Box_02" },
}

-- Shared media & distance constants used across minimap pins, world map, HUD, and glow.
ns.MEDIA = "Interface\\AddOns\\GatherLabels\\Media\\"
ns.RING_TEX = ns.MEDIA .. "Ring"
ns.GLOW_TEX = ns.MEDIA .. "Glow"
ns.COVER_DIST_SQ = 225 -- 15 yards

-- Shared category ring colours used across minimap pins, world map, and Farm HUD.
ns.RING_COLORS = {
  herb = { 0.35, 0.95, 0.35 },
  ore = { 1.0, 0.78, 0.25 },
  fish = { 0.35, 0.85, 1.0 },
  treasure = { 1.0, 0.85, 0.35 },
}

local HERBS = {
  { "Peacebloom", 2447 }, { "Silverleaf", 765 }, { "Earthroot", 2449 },
  { "Mageroyal", 785 }, { "Briarthorn", 2450 }, { "Stranglekelp", 3820 },
  { "Bruiseweed", 2453 }, { "Wild Steelbloom", 3355 }, { "Grave Moss", 3369 },
  { "Kingsblood", 3356 }, { "Liferoot", 3357 }, { "Fadeleaf", 3818 },
  { "Goldthorn", 3821 }, { "Khadgar's Whisker", 3358 }, { "Wintersbite", 3819 },
  { "Firebloom", 4625 }, { "Purple Lotus", 8831 }, { "Arthas' Tears", 8836 },
  { "Sungrass", 8838 }, { "Blindweed", 8839 }, { "Ghost Mushroom", 8845 },
  { "Gromsblood", 8846 }, { "Golden Sansam", 13464 }, { "Dreamfoil", 13463 },
  { "Mountain Silversage", 13465 }, { "Plaguebloom", 13466 }, { "Icecap", 13467 },
  { "Black Lotus", 13468 },
  { "Felweed", 22785, 1 }, { "Dreaming Glory", 22786, 1 }, { "Ragveil", 22787, 1 },
  { "Flame Cap", 22788, 1 }, { "Terocone", 22789, 1 }, { "Ancient Lichen", 22790, 1 },
  { "Netherbloom", 22791, 1 }, { "Nightmare Vine", 22792, 1 }, { "Mana Thistle", 22793, 1 },
  { "Fel Lotus", 22794, 1 },
  { "Goldclover", 36901, 2 }, { "Adder's Tongue", 36903, 2 }, { "Tiger Lily", 36904, 2 },
  { "Lichbloom", 36905, 2 }, { "Icethorn", 36906, 2 }, { "Talandra's Rose", 36907, 2 },
  { "Frost Lotus", 36908, 2 },
}

local ORES = {
  { "Copper Vein", 2770 }, { "Tin Vein", 2771 }, { "Silver Vein", 2775 },
  { "Iron Deposit", 2772 }, { "Gold Vein", 2776 }, { "Mithril Deposit", 3858 },
  { "Truesilver Deposit", 7911 }, { "Small Thorium Vein", 10620 },
  { "Rich Thorium Vein", 10620 }, { "Dark Iron Deposit", 11370 },
  { "Incendicite Mineral Vein", 3340 }, { "Lesser Bloodstone Deposit", 4278 },
  { "Indurium Mineral Vein", 5833 }, { "Hakkari Thorium Vein", 10620 },
  { "Ooze Covered Silver Vein", 2775 }, { "Ooze Covered Gold Vein", 2776 },
  { "Ooze Covered Mithril Deposit", 3858 }, { "Ooze Covered Truesilver Deposit", 7911 },
  { "Ooze Covered Thorium Vein", 10620 }, { "Ooze Covered Rich Thorium Vein", 10620 },
  { "Small Obsidian Chunk", 11370 }, { "Large Obsidian Chunk", 11370 },
  { "Fel Iron Deposit", 23424, 1 }, { "Adamantite Deposit", 23425, 1 },
  { "Rich Adamantite Deposit", 23425, 1 }, { "Khorium Vein", 23426, 1 },
  { "Nethercite Deposit", 32464, 1 },
  { "Cobalt Deposit", 36909, 2 }, { "Rich Cobalt Deposit", 36909, 2 },
  { "Saronite Deposit", 36912, 2 }, { "Rich Saronite Deposit", 36912, 2 },
  { "Pure Saronite Deposit", 36912, 2 }, { "Titanium Vein", 36910, 2 },
}

-- Fishing pools show on the minimap with Find Fish; the item is the fish they
-- give (0 = no single fish, the category's icon is used).
local FISH = {
  -- Classic (0)
  { "Floating Wreckage", 0 }, { "Floating Debris", 0 }, { "Oil Spill", 0 },
  { "Schooner Wreckage", 0 }, { "Waterlogged Wreckage", 0 }, { "Bloodsail Wreckage", 0 },
  { "Muddy Churning Waters", 0 }, { "Muddy Churning Water", 0 },
  { "Patch of Elemental Water", 7070 }, { "School of Deviate Fish", 6522 },
  { "Oily Blackmouth School", 6358 }, { "Firefin Snapper School", 6359 },
  { "Sagefish School", 21071 }, { "Greater Sagefish School", 21153 },
  { "Stonescale Eel Swarm", 13422 }, { "School of Tastyfish", 19807 },
  -- Burning Crusade (1)
  { "Highland Mixed School", 0, 1 }, { "Brackish Mixed School", 0, 1 },
  { "Pure Water", 22578, 1 }, { "Steam Pump Flotsam", 0, 1 },
  { "Bluefish School", 27437, 1 }, { "Feltail School", 27425, 1 },
  { "Mudfish School", 27435, 1 }, { "School of Darter", 27438, 1 },
  { "Sporefish School", 27429, 1 },
  -- Wrath of the Lich King (2)
  { "Borean Man O' War School", 41805, 2 }, { "Deep Sea Monsterbelly School", 41800, 2 },
  { "Dragonfin Angelfish School", 41807, 2 }, { "Fangtooth Herring School", 41810, 2 },
  { "Glacial Salmon School", 41809, 2 }, { "Glassfin Minnow School", 41814, 2 },
  { "Imperial Manta Ray School", 41802, 2 }, { "Moonglow Cuttlefish School", 41801, 2 },
  { "Musselback Sculpin School", 41806, 2 }, { "Nettlefish School", 41813, 2 },
  { "Mixed Ocean School", 0, 2 }, { "Strange Pool", 0, 2 },
  -- Cataclysm (3)
  { "Albino Cavefish School", 53065, 3 }, { "Algaefin Rockfish School", 53071, 3 },
  { "Blackbelly Mudfish School", 53066, 3 }, { "Deepsea Sagefish School", 53072, 3 },
  { "Fathom Eel Swarm", 53070, 3 }, { "Highland Guppy School", 53064, 3 },
  { "Mountain Trout School", 53063, 3 }, { "Pool of Fire", 52325, 3 },
  { "Shipwreck Debris", 0, 3 },
  -- Mists of Pandaria (4)
  { "Emperor Salmon School", 74859, 4 }, { "Giant Mantis Shrimp Swarm", 74857, 4 },
  { "Golden Carp School", 74866, 4 }, { "Jade Lungfish School", 74856, 4 },
  { "Jewel Danio School", 74863, 4 }, { "Krasarang Paddlefish School", 74865, 4 },
  { "Redbelly Mandarin School", 74860, 4 }, { "Reef Octopus Swarm", 74864, 4 },
  { "Spinefish School", 83064, 4 }, { "Tiger Gourami School", 74861, 4 },
  { "Floating Shipwreck Debris", 0, 4 },
  -- Warlords of Draenor (5)
  { "Abyssal Gulper School", 111664, 5 }, { "Oily Abyssal Gulper School", 111664, 5 },
  { "Blackwater Whiptail School", 111663, 5 }, { "Blind Lake Sturgeon School", 111667, 5 },
  { "Fat Sleeper School", 111668, 5 }, { "Fire Ammonite School", 111666, 5 },
  { "Jawless Skulker School", 111669, 5 }, { "Sea Scorpion School", 111665, 5 },
  { "Oily Sea Scorpion School", 111665, 5 }, { "Savage Piranha Pool", 118565, 5 },
  { "Felmouth Frenzy School", 127991, 5 },
  -- Legion (6)
  { "Black Barracuda School", 124112, 6 }, { "Cursed Queenfish School", 124107, 6 },
  { "Runescale Koi School", 124111, 6 }, { "Fever of Stormrays", 124110, 6 },
  { "Highmountain Salmon School", 124109, 6 }, { "Mossgill Perch School", 124108, 6 },
  -- Battle for Azeroth (7)
  { "Frenzied Fangtooth School", 152545, 7 }, { "Great Sea Catfish School", 152547, 7 },
  { "Lane Snapper School", 152546, 7 }, { "Rasboralus School", 0, 7 },
  { "Redtail Loach School", 152549, 7 }, { "Sand Shifter School", 152543, 7 },
  { "Slimy Mackerel School", 152544, 7 }, { "Tiragarde Perch School", 152548, 7 },
  { "U'taka School", 0, 7 }, { "Mauve Stinger School", 168646, 7 },
  { "Viper Fish School", 168302, 7 }, { "Ionized Minnows", 167562, 7 },
  { "Sentry Fish School", 0, 7 },
  -- Shadowlands (8)
  { "Iridescent Amberjack School", 173033, 8 }, { "Pocked Bonefish School", 173035, 8 },
  { "Silvergill Pike School", 173034, 8 }, { "Elysian Thade School", 173037, 8 },
  { "Lost Sole School", 173032, 8 }, { "Spinefin Piranha School", 173036, 8 },
  { "Precursor Placoderm School", 187702, 8 },
  -- Dragonflight (9)
  { "Islefin Dorado Pool", 194970, 9 }, { "Shimmering Treasure Pool", 0, 9 },
  { "Temporal Dragonhead Pool", 194969, 9 }, { "Thousandbite Piranha Swarm", 194966, 9 },
  { "Aileron Seamoth School", 194967, 9 }, { "Cerulean Spinefish School", 194968, 9 },
  { "Rimefin Tuna Pool", 199345, 9 }, { "Magma Thresher Pool", 199344, 9 },
  { "Prismatic Leaper School", 200061, 9 },
  -- The War Within (10)
  { "Calm Surfacing Ripple", 0, 10 }, { "River Bass Pool", 0, 10 },
  { "Glimmerpool", 0, 10 }, { "Bloody Perch Swarm", 0, 10 },
  { "Swarm of Slum Sharks", 0, 10 }, { "Blood in the Water", 0, 10 },
  { "Festering Rotpool", 0, 10 }, { "Infused Ichor Spill", 0, 10 },
  { "Stargazer Swarm", 0, 10 }, { "Anglerseeker Torrent", 0, 10 },
  { "Royal Ripple", 0, 10 }, { "Shore Treasure", 0, 10 },
  { "Floating Deep Treasure", 0, 10 },
  -- Midnight (11)
  { "Bloom Swarm", 0, 11 }, { "Blossoming Torrent", 0, 11 },
  { "Bubbling Bloom", 0, 11 }, { "Hunter Surge", 0, 11 },
  { "Lashing Waves", 0, 11 }, { "Obscured School", 0, 11 },
  { "Salmon Pool", 0, 11 }, { "Song Swarm", 0, 11 },
  { "Sunbath School", 0, 11 }, { "Sunwell Swarm", 0, 11 },
  { "Surface Ripple", 0, 11 }, { "Careless Cargo", 0, 11 },
  { "Lost Treasures", 0, 11 }, { "Viscous Void", 0, 11 },
  { "Abyssal Swirl", 0, 11 }, { "Blighted Venom Pool", 0, 11 },
  { "Bubbling Beryl", 0, 11 }, { "Cursed Oddity", 0, 11 },
  { "Grisly Cod Pool", 0, 11 }, { "Torrential Gorgerswarm", 0, 11 },
  { "Vile Venom", 0, 11 }, { "Viscous Venom", 0, 11 },
  { "Willow Sea", 0, 11 },
}

-- Chests show on the minimap with Find Treasure (Dwarves) and can be learned
-- by opening them.
local TREASURE = {
  { "Battered Chest", 0 }, { "Tattered Chest", 0 }, { "Solid Chest", 0 },
  { "Large Battered Chest", 0 }, { "Large Solid Chest", 0 }, { "Large Iron Bound Chest", 0 },
  { "Large Mithril Bound Chest", 0 }, { "Mithril Bound Chest", 0 },
  { "Dented Chest", 0 }, { "Alliance Strongbox", 0 },
  { "Practice Lockbox", 0 }, { "Buccaneer's Strongbox", 0 },
  { "Battered Footlocker", 0 }, { "Waterlogged Footlocker", 0 },
  { "Dented Footlocker", 0 }, { "Mossy Footlocker", 0 },
  { "Scarlet Footlocker", 0 }, { "Un'Goro Dirt Pile", 0 }, { "Giant Clam", 0 },
}

-- WoW Forever custom nodes (registered only when running on a Forever client).
local FOREVER_HERBS = {
  { "Stunted Silverleaf", 765 }, { "Wilted Peacebloom", 2447 }, { "Nightmare Moss", 3369 },
  { "Dreamroot", 2449 }, { "Moonroot", 13463 }, { "Star Lotus", 13468 },
  { "Hyjal Silphium", 2447 }, { "Tomb Weed", 3369 }, { "Demonsage", 13465 },
}
local FOREVER_ORES = {
  { "Weak Copper Vein", 2770 }, { "Poor Copper Vein", 2770 },
  { "Chunk of Amber", 2770 }, { "Large Chunk of Amber", 2770 },
  { "Cold Iron Deposit", 2772 }, { "Fool's Gold Vein", 2776 },
  { "Starsilver Vein", 7911 }, { "Greater Moonstone Formation", 2775 },
  { "Heavy Thorium Vein", 10620 },
}

-- Herbalism or Mining skill needed to gather each node.
local SKILL = {
  ["Peacebloom"] = 1, ["Silverleaf"] = 1, ["Earthroot"] = 15, ["Mageroyal"] = 50,
  ["Stunted Silverleaf"] = 1, ["Wilted Peacebloom"] = 1, ["Nightmare Moss"] = 125,
  ["Dreamroot"] = 205, ["Moonroot"] = 250, ["Star Lotus"] = 250,
  ["Hyjal Silphium"] = 1, ["Tomb Weed"] = 1, ["Demonsage"] = 300,
  ["Briarthorn"] = 70, ["Stranglekelp"] = 85, ["Bruiseweed"] = 100, ["Wild Steelbloom"] = 115,
  ["Grave Moss"] = 120, ["Kingsblood"] = 125, ["Liferoot"] = 150, ["Fadeleaf"] = 160,
  ["Goldthorn"] = 170, ["Khadgar's Whisker"] = 185, ["Wintersbite"] = 195, ["Firebloom"] = 205,
  ["Purple Lotus"] = 210, ["Arthas' Tears"] = 220, ["Sungrass"] = 230, ["Blindweed"] = 235,
  ["Ghost Mushroom"] = 245, ["Gromsblood"] = 250, ["Golden Sansam"] = 260, ["Dreamfoil"] = 270,
  ["Mountain Silversage"] = 280, ["Plaguebloom"] = 285, ["Icecap"] = 290, ["Black Lotus"] = 300,
  ["Felweed"] = 300, ["Dreaming Glory"] = 315, ["Ragveil"] = 325, ["Terocone"] = 325,
  ["Flame Cap"] = 335, ["Ancient Lichen"] = 340, ["Netherbloom"] = 350, ["Nightmare Vine"] = 365,
  ["Mana Thistle"] = 375,
  ["Goldclover"] = 350, ["Tiger Lily"] = 375, ["Talandra's Rose"] = 385, ["Adder's Tongue"] = 400,
  ["Lichbloom"] = 425, ["Icethorn"] = 435, ["Frost Lotus"] = 450,

  ["Copper Vein"] = 1, ["Tin Vein"] = 65, ["Incendicite Mineral Vein"] = 65, ["Silver Vein"] = 75,
  ["Weak Copper Vein"] = 1, ["Poor Copper Vein"] = 1, ["Chunk of Amber"] = 1, ["Large Chunk of Amber"] = 1,
  ["Cold Iron Deposit"] = 125, ["Fool's Gold Vein"] = 175, ["Starsilver Vein"] = 245,
  ["Greater Moonstone Formation"] = 245, ["Heavy Thorium Vein"] = 300,
  ["Small Obsidian Chunk"] = 305, ["Large Obsidian Chunk"] = 305,
  ["Ooze Covered Silver Vein"] = 75, ["Lesser Bloodstone Deposit"] = 75, ["Iron Deposit"] = 125,
  ["Indurium Mineral Vein"] = 150, ["Gold Vein"] = 155, ["Ooze Covered Gold Vein"] = 155,
  ["Mithril Deposit"] = 175, ["Ooze Covered Mithril Deposit"] = 175, ["Truesilver Deposit"] = 230,
  ["Ooze Covered Truesilver Deposit"] = 230, ["Dark Iron Deposit"] = 230, ["Small Thorium Vein"] = 245,
  ["Ooze Covered Thorium Vein"] = 245, ["Hakkari Thorium Vein"] = 250, ["Rich Thorium Vein"] = 275,
  ["Ooze Covered Rich Thorium Vein"] = 275,
  ["Fel Iron Deposit"] = 300, ["Nethercite Deposit"] = 275, ["Adamantite Deposit"] = 325,
  ["Rich Adamantite Deposit"] = 350, ["Khorium Vein"] = 375,
  ["Cobalt Deposit"] = 350, ["Rich Cobalt Deposit"] = 375, ["Saronite Deposit"] = 400,
  ["Rich Saronite Deposit"] = 425, ["Titanium Vein"] = 450, ["Pure Saronite Deposit"] = 450,
}

-- Retail expansions: { name, expansion }. 3 Cataclysm ... 11 Midnight.
local MODERN_HERBS = {
  { "Cinderbloom", 3 }, { "Stormvine", 3 }, { "Azshara's Veil", 3 }, { "Heartblossom", 3 },
  { "Whiptail", 3 }, { "Twilight Jasmine", 3 },
  { "Green Tea Leaf", 4 }, { "Silkweed", 4 }, { "Rain Poppy", 4 }, { "Snow Lily", 4 },
  { "Fool's Cap", 4 }, { "Golden Lotus", 4 },
  { "Frostweed", 5 }, { "Fireweed", 5 }, { "Gorgrond Flytrap", 5 }, { "Starflower", 5 },
  { "Nagrand Arrowbloom", 5 }, { "Talador Orchid", 5 },
  { "Aethril", 6 }, { "Dreamleaf", 6 }, { "Foxflower", 6 }, { "Fjarnskaggl", 6 }, { "Starlight Rose", 6 },
  { "Riverbud", 7 }, { "Star Moss", 7 }, { "Akunda's Bite", 7 }, { "Winter's Kiss", 7 },
  { "Siren's Pollen", 7 }, { "Sea Stalk", 7 }, { "Anchor Weed", 7 }, { "Zin'anthid", 7 },
  { "Death Blossom", 8 }, { "Rising Glory", 8 }, { "Marrowroot", 8 }, { "Widowbloom", 8 },
  { "Vigil's Torch", 8 }, { "Nightshade", 8 },
  { "Hochenblume", 9 }, { "Saxifrage", 9 }, { "Bubble Poppy", 9 }, { "Writhebark", 9 },
  { "Mycobloom", 10 }, { "Luredrop", 10 }, { "Orbinid", 10 }, { "Blessing Blossom", 10 }, { "Arathor's Spear", 10 },
  { "Tranquility Bloom", 11 }, { "Sanguithorn", 11 }, { "Azeroot", 11 }, { "Argentleaf", 11 }, { "Mana Lily", 11 },
}
local MODERN_ORES = {
  { "Obsidium", 3 }, { "Elementium", 3 }, { "Pyrite", 3 },
  { "Ghost Iron", 4 }, { "Kyparite", 4 }, { "Trillium", 4 },
  { "True Iron", 5 }, { "Blackrock", 5 },
  { "Leystone", 6 }, { "Felslate", 6 },
  { "Monelite", 7 }, { "Storm Silver", 7 }, { "Platinum", 7 }, { "Osmenite", 7 },
  { "Laestrite", 8 }, { "Elethium", 8 }, { "Solenium", 8 }, { "Oxxein", 8 }, { "Phaedrum", 8 }, { "Sinvyr", 8 },
  { "Serevite", 9 }, { "Draconium", 9 }, { "Khaz'gorite", 9 },
  { "Bismuth", 10 }, { "Aqirite", 10 }, { "Ironclaw", 10 },
  { "Refulgent Copper", 11 }, { "Umbral Tin", 11 }, { "Brilliant Silver", 11 },
}

-- ns.NODES[name] = { category, item, exp, skill }; ns.NODE_LIST[category] = names in game order.
ns.NODES, ns.NODE_LIST = {}, { herb = {}, ore = {}, fish = {}, treasure = {} }
for category, list in pairs({ herb = HERBS, ore = ORES, fish = FISH, treasure = TREASURE }) do
  for _, entry in ipairs(list) do
    ns.NODES[entry[1]] = { category = category, item = entry[2], exp = entry[3] or 0, skill = SKILL[entry[1]] }
    table.insert(ns.NODE_LIST[category], entry[1])
  end
end

if ns.IS_FOREVER then
  for category, list in pairs({ herb = FOREVER_HERBS, ore = FOREVER_ORES }) do
    for _, entry in ipairs(list) do
      ns.NODES[entry[1]] = { category = category, item = entry[2], exp = 0, skill = SKILL[entry[1]], forever = true }
      table.insert(ns.NODE_LIST[category], entry[1])
    end
  end
end

-- Item 0: the icon comes from what the node gave you the first time.
ns.MODERN = {}
for category, list in pairs({ herb = MODERN_HERBS, ore = MODERN_ORES }) do
  for _, entry in ipairs(list) do
    ns.NODES[entry[1]] = { category = category, item = 0, exp = entry[2] }
    table.insert(ns.NODE_LIST[category], entry[1])
    ns.MODERN[#ns.MODERN + 1] = entry[1]
  end
end

-- Locale-independent GameObject ID -> canonical node name (used by Glow.lua on
-- soft-interact targets so non-English clients resolve ore veins & herbs directly).
local OBJECT_ID_GROUPS = {
  -- Classic & Forever herbs
  { "Peacebloom", { 1618, 3724 } },
  { "Wilted Peacebloom", { 656160 }, "Peacebloom" },
  { "Silverleaf", { 1617, 3725 } },
  { "Stunted Silverleaf", { 656161 }, "Silverleaf" },
  { "Earthroot", { 1619, 3726 } },
  { "Mageroyal", { 1620, 3727 } },
  { "Briarthorn", { 1621, 3729 } },
  { "Stranglekelp", { 2045 } },
  { "Bruiseweed", { 1622, 3730 } },
  { "Wild Steelbloom", { 1623 } },
  { "Grave Moss", { 1628 } },
  { "Kingsblood", { 1624 } },
  { "Liferoot", { 2041 } },
  { "Fadeleaf", { 2042 } },
  { "Goldthorn", { 2046 } },
  { "Khadgar's Whisker", { 2043 } },
  { "Wintersbite", { 2044 } },
  { "Firebloom", { 2866 } },
  { "Purple Lotus", { 142140, 180165 } },
  { "Arthas' Tears", { 142141, 176642 } },
  { "Sungrass", { 142142, 176636, 180164 } },
  { "Blindweed", { 142143, 183046 } },
  { "Ghost Mushroom", { 142144 } },
  { "Gromsblood", { 142145, 176637 } },
  { "Golden Sansam", { 176583, 176638, 180167 } },
  { "Dreamfoil", { 176584, 176639, 180168 } },
  { "Mountain Silversage", { 176586, 176640, 180166 } },
  { "Plaguebloom", { 176587, 176641 } },
  { "Icecap", { 176588 } },
  { "Black Lotus", { 176589 } },
  { "Nightmare Moss", { 439557 }, "Grave Moss" },
  { "Dreamroot", { 439627 }, "Earthroot" },
  { "Moonroot", { 439810 }, "Dreamfoil" },
  { "Star Lotus", { 439762 }, "Black Lotus" },
  { "Hyjal Silphium", { 654624 }, "Peacebloom" },
  { "Tomb Weed", { 694732 }, "Grave Moss" },
  { "Demonsage", { 566786 }, "Mountain Silversage" },
  -- TBC & Wrath herbs
  { "Felweed", { 181270 } },
  { "Dreaming Glory", { 181271 } },
  { "Ragveil", { 181275 } },
  { "Flame Cap", { 181276 } },
  { "Terocone", { 181277 } },
  { "Ancient Lichen", { 181278 } },
  { "Netherbloom", { 181279 } },
  { "Nightmare Vine", { 181280 } },
  { "Mana Thistle", { 181281 } },
  { "Goldclover", { 189973 } },
  { "Tiger Lily", { 190169 } },
  { "Talandra's Rose", { 190170 } },
  { "Adder's Tongue", { 191019 } },
  { "Lichbloom", { 190171 } },
  { "Icethorn", { 190172 } },
  { "Frost Lotus", { 190176 } },
  -- Classic & Forever ores
  { "Copper Vein", { 1731, 2055, 3763, 103713, 103714 } },
  { "Poor Copper Vein", { 562111 }, "Copper Vein" },
  { "Tin Vein", { 1732, 2054, 3764, 103709, 103711 } },
  { "Silver Vein", { 1733, 105569 } },
  { "Ooze Covered Silver Vein", { 73940 } },
  { "Iron Deposit", { 1735, 103710, 103712, 73939 } },
  { "Gold Vein", { 1734, 150080, 181109 } },
  { "Ooze Covered Gold Vein", { 73941 } },
  { "Mithril Deposit", { 2040, 150079, 176645 } },
  { "Ooze Covered Mithril Deposit", { 123310 } },
  { "Truesilver Deposit", { 2047, 150081, 181108 } },
  { "Ooze Covered Truesilver Deposit", { 123309 } },
  { "Dark Iron Deposit", { 165658 } },
  { "Small Thorium Vein", { 324, 150082, 176643 } },
  { "Ooze Covered Thorium Vein", { 123848 } },
  { "Rich Thorium Vein", { 175404, 176644 } },
  { "Ooze Covered Rich Thorium Vein", { 177388 } },
  { "Hakkari Thorium Vein", { 180215 } },
  { "Incendicite Mineral Vein", { 1610, 1667 } },
  { "Lesser Bloodstone Deposit", { 2653 } },
  { "Indurium Mineral Vein", { 19903 } },
  { "Small Obsidian Chunk", { 181068 } },
  { "Large Obsidian Chunk", { 181069 } },
  { "Cold Iron Deposit", { 439558 }, "Iron Deposit" },
  { "Fool's Gold Vein", { 439628 }, "Gold Vein" },
  { "Starsilver Vein", { 439778 }, "Truesilver Deposit" },
  { "Greater Moonstone Formation", { 439815 }, "Silver Vein" },
  { "Heavy Thorium Vein", { 566779 }, "Rich Thorium Vein" },
  { "Chunk of Amber", { 656332 }, "Copper Vein" },
  { "Large Chunk of Amber", { 656333 }, "Copper Vein" },
  -- TBC & Wrath ores
  { "Fel Iron Deposit", { 181555 } },
  { "Adamantite Deposit", { 181556 } },
  { "Rich Adamantite Deposit", { 181569, 181570 } },
  { "Khorium Vein", { 181557 } },
  { "Nethercite Deposit", { 185877 } },
  { "Cobalt Deposit", { 189978 } },
  { "Rich Cobalt Deposit", { 189979 } },
  { "Saronite Deposit", { 189980 } },
  { "Rich Saronite Deposit", { 189981 } },
  { "Titanium Vein", { 191133 } },
  -- Fishing pools
  { "Oily Blackmouth School", { 180750, 180900, 180682, 180664, 180582 } },
  { "Firefin Snapper School", { 180683, 180752, 180902, 180657 } },
  { "Stonescale Eel Swarm", { 180712 } },
  { "Sagefish School", { 180656, 180663 } },
  { "Greater Sagefish School", { 180684 } },
  { "School of Deviate Fish", { 180658 } },
  -- Treasure chests & footlockers
  { "Battered Chest", { 2843, 2849, 75293, 106318, 106319 } },
  { "Solid Chest", { 2850, 2852, 2855, 2857, 4149, 74448, 75298, 75299, 75300, 153451, 153453, 153454, 153461, 153462, 153463, 153464 } },
  { "Large Iron Bound Chest", { 74447, 75295, 75296, 75297, 153465 } },
  { "Large Mithril Bound Chest", { 131978, 153468, 153469 } },
  { "Dented Chest", { 626718, 626752 } },
  { "Practice Lockbox", { 178244, 178245, 178246 } },
  { "Buccaneer's Strongbox", { 123330, 123331, 123332, 123333 } },
  { "Alliance Strongbox", { 3714, 105570 } },
  { "Battered Footlocker", { 179486, 179488, 179490 } },
  { "Waterlogged Footlocker", { 179487, 179489, 179491 } },
  { "Dented Footlocker", { 179492, 179494, 179496 } },
  { "Mossy Footlocker", { 179493, 179497 } },
  { "Scarlet Footlocker", { 179498 } },
}

ns.OBJECT_ID_TO_NODE = {}
for _, group in ipairs(OBJECT_ID_GROUPS) do
  local canonName = ns.NODES[group[1]] and group[1] or group[3]
  if canonName and ns.NODES[canonName] then
    for _, id in ipairs(group[2]) do
      ns.OBJECT_ID_TO_NODE[id] = canonName
    end
  end
end

---------------------------------------------------------------------------
-- Short names for the minimap and world map labels (Settings: "Short
-- names"). The usual shorthand for the common nodes; anything else gets
-- its initials (Tiger Lily = TL) or the start of a long single word.
---------------------------------------------------------------------------
ns.SHORT = {
  -- Classic herbs
  ["Peacebloom"] = "PB", ["Silverleaf"] = "SL", ["Earthroot"] = "ER", ["Mageroyal"] = "MR",
  ["Briarthorn"] = "BT", ["Stranglekelp"] = "SK", ["Bruiseweed"] = "BW", ["Wild Steelbloom"] = "WS",
  ["Grave Moss"] = "GM", ["Kingsblood"] = "KB", ["Liferoot"] = "LR", ["Fadeleaf"] = "FL",
  ["Goldthorn"] = "GT", ["Khadgar's Whisker"] = "KW", ["Wintersbite"] = "WB", ["Firebloom"] = "FB",
  ["Purple Lotus"] = "PL", ["Arthas' Tears"] = "AT", ["Sungrass"] = "SG", ["Blindweed"] = "Blind",
  ["Ghost Mushroom"] = "Ghost", ["Gromsblood"] = "Grom", ["Golden Sansam"] = "GS", ["Dreamfoil"] = "DF",
  ["Mountain Silversage"] = "MS", ["Plaguebloom"] = "Plague", ["Icecap"] = "IC", ["Black Lotus"] = "BL",
  -- Burning Crusade herbs
  ["Felweed"] = "FW", ["Dreaming Glory"] = "DG", ["Ragveil"] = "RV", ["Flame Cap"] = "FC",
  ["Terocone"] = "TC", ["Ancient Lichen"] = "AL", ["Netherbloom"] = "NB", ["Nightmare Vine"] = "NV",
  ["Mana Thistle"] = "MT", ["Fel Lotus"] = "Fel Lotus",
  -- Wrath herbs
  ["Goldclover"] = "GC", ["Adder's Tongue"] = "AdT", ["Tiger Lily"] = "TL", ["Lichbloom"] = "LB",
  ["Icethorn"] = "IT", ["Talandra's Rose"] = "TR", ["Frost Lotus"] = "Frost Lotus",
  -- WoW Forever herbs
  ["Stunted Silverleaf"] = "SL", ["Wilted Peacebloom"] = "PB", ["Nightmare Moss"] = "NM",
  ["Dreamroot"] = "DR", ["Moonroot"] = "Moon", ["Star Lotus"] = "Star Lotus", ["Hyjal Silphium"] = "HS",
  ["Tomb Weed"] = "TW", ["Demonsage"] = "DS",
  -- Ore
  ["Copper Vein"] = "Cu", ["Tin Vein"] = "Tin", ["Silver Vein"] = "Ag", ["Iron Deposit"] = "Fe",
  ["Gold Vein"] = "Au", ["Mithril Deposit"] = "Mith", ["Truesilver Deposit"] = "TS",
  ["Small Thorium Vein"] = "Th", ["Rich Thorium Vein"] = "Rich Th", ["Dark Iron Deposit"] = "DI",
  ["Incendicite Mineral Vein"] = "Incen", ["Lesser Bloodstone Deposit"] = "Blood",
  ["Indurium Mineral Vein"] = "Indur", ["Hakkari Thorium Vein"] = "Th",
  ["Ooze Covered Silver Vein"] = "Ag", ["Ooze Covered Gold Vein"] = "Au",
  ["Ooze Covered Mithril Deposit"] = "Mith", ["Ooze Covered Truesilver Deposit"] = "TS",
  ["Ooze Covered Thorium Vein"] = "Th", ["Ooze Covered Rich Thorium Vein"] = "Rich Th",
  ["Small Obsidian Chunk"] = "Obs", ["Large Obsidian Chunk"] = "Big Obs",
  ["Fel Iron Deposit"] = "FI", ["Adamantite Deposit"] = "Adam", ["Rich Adamantite Deposit"] = "Rich Adam",
  ["Khorium Vein"] = "Khor", ["Nethercite Deposit"] = "Neth",
  ["Cobalt Deposit"] = "Co", ["Rich Cobalt Deposit"] = "Rich Co", ["Saronite Deposit"] = "Sar",
  ["Rich Saronite Deposit"] = "Rich Sar", ["Pure Saronite Deposit"] = "Pure Sar", ["Titanium Vein"] = "Ti",
  ["Weak Copper Vein"] = "Cu", ["Poor Copper Vein"] = "Cu", ["Cold Iron Deposit"] = "Cold Fe",
  ["Fool's Gold Vein"] = "Fool Au", ["Heavy Thorium Vein"] = "Heavy Th",
  ["Chunk of Amber"] = "Amber", ["Large Chunk of Amber"] = "Big Amber",
  ["Greater Moonstone Formation"] = "Moonstone", ["Starsilver Vein"] = "Starsilver",
}

local SKIP_WORD = { Vein = true, Deposit = true, Mineral = true, School = true, Pool = true,
  Swarm = true, of = true, the = true, Chunk = true, Formation = true }
local autoShort = {}
local shortWords, shortInitials = {}, {}

function ns.ShortName(name)
  if type(name) ~= "string" then return name end
  local own = ns.SHORT[name] or autoShort[name]
  if own then return own end
  wipe(shortWords)
  local nw = 0
  for w in name:gmatch("[^%s]+") do
    if not SKIP_WORD[w] then
      nw = nw + 1
      shortWords[nw] = w
    end
  end
  local short
  local cat = ns.Category and ns.Category(name)
  if (cat == "fish" or cat == "treasure") and nw > 0 then
    -- Pools and chests keep their words, just without "School", "Pool"...
    short = table.concat(shortWords, " ", 1, nw)
  elseif nw == 0 then
    short = name
  elseif nw == 1 then
    local w = shortWords[1]
    short = (#w <= 6) and w or w:sub(1, 4)
  else
    wipe(shortInitials)
    for i = 1, nw do shortInitials[i] = shortWords[i]:match("%a") or "" end
    short = table.concat(shortInitials, "", 1, nw):upper()
    if short == "" then short = name end
  end
  autoShort[name] = short
  return short
end

-- The name a label shows: short when the setting is on.
function ns.LabelName(name)
  if ns.db and ns.db.shortNames then return ns.ShortName(name) end
  return name
end
