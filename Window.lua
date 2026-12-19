local _, ns = ...
local S = ns.Skin

-- Settings window using the addon's original Blizzard bottom tabs, split Map & Route
-- tabs, contextual Glow tuning, true disabled states, slim brass scrollbars, and an
-- isolated Danger Zone. Every change saves the moment you click it.
local frame
local ROWS, ROW_HEIGHT = 18, 24
local COL_W, DIV_X, COL_RX, COL_RW = 294, 306, 320, 296
local LIST_W, LIST_RX = 298, 318
local PAGE_DIV_H = 532
local DANGER_EDGE = { 0.78, 0.25, 0.22 }

local function AddRowStripe(box, i, rowH)
  if i % 2 == 0 then
    local stripe = box:CreateTexture(nil, "BACKGROUND", nil, 1)
    stripe:SetPoint("TOPLEFT", 4, -4 - (i - 1) * rowH)
    stripe:SetPoint("BOTTOMRIGHT", box, "TOPRIGHT", -4, -4 - i * rowH)
    stripe:SetColorTexture(1, 1, 1, 0.03)
  end
end

local function SetCompactHeight(ctrl, h)
  ctrl.height = h
  return ctrl
end

-- Scratch lookup for "This Zone" filtering on node lists (zero per-row allocation).
local zoneLookup = {}
local zoneLookupMapID, zoneLookupSpotsVer = nil, -1
local zoneVisitMapID, zoneVisitCont
local function ZoneSpotVisitor(spot)
  if spot.n and ns.WorldToMap and ns.WorldToMap(zoneVisitCont, spot.x, spot.y, zoneVisitMapID) then
    for name in pairs(spot.n) do zoneLookup[name] = true end
  end
end
local function GetZoneLookup()
  local mapID = ns.ZoneMap and ns.ZoneMap()
  local sv = ns.spotsVersion or 0
  if mapID == zoneLookupMapID and sv == zoneLookupSpotsVer then return zoneLookup end
  wipe(zoneLookup)
  zoneLookupMapID, zoneLookupSpotsVer = mapID, sv
  local z = mapID and ns.ZONE_DATA and ns.ZONE_DATA[mapID]
  if z then
    if z.herbs then
      for i = 1, #z.herbs do zoneLookup[z.herbs[i]] = true end
    end
    if z.ores then
      for i = 1, #z.ores do zoneLookup[z.ores[i]] = true end
    end
    if z.pools then
      for i = 1, #z.pools do zoneLookup[z.pools[i]] = true end
    end
  end
  if mapID and ns.ForEachSpotInBounds and ns.PlayerWorldPos then
    local cont = ns.PlayerWorldPos()
    if cont then
      zoneVisitMapID, zoneVisitCont = mapID, cont
      local bounds = ns.ZoneWorldBounds and ns.ZoneWorldBounds(mapID)
      ns.ForEachSpotInBounds(cont, bounds, ZoneSpotVisitor)
    end
  end
  return zoneLookup
end

local function NodeRowOnEnter(self)
  if not GameTooltip or not self.name then return end
  local name = self.name
  local short = (ns.SHORT and ns.SHORT[name]) or (ns.ShortName and ns.ShortName(name))
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  if short and short ~= name then
    GameTooltip:AddDoubleLine(name, "[" .. short .. "]", 1, 0.82, 0, 0.72, 0.67, 0.56)
  else
    GameTooltip:SetText(name, 1, 0.82, 0)
  end
  if ns.SkillText and not ns.IS_RETAIL then
    local skillLine = ns.SkillText(name)
    if skillLine then GameTooltip:AddLine(skillLine, 1, 1, 1) end
  end
  if ns.NodePrice and ns.Money then
    local price, fromAuction = ns.NodePrice(name)
    if price and price > 0 then
      local label = fromAuction and "AH value" or "Vendor value"
      GameTooltip:AddDoubleLine(label, ns.Money(price, true), 0.72, 0.67, 0.56, 1, 1, 1)
    end
  end
  local counts = ns.CountSpots and ns.CountSpots()
  local n = counts and counts[name] or 0
  GameTooltip:AddDoubleLine("Saved spots", tostring(n), 0.72, 0.67, 0.56, 1, 1, 1)
  GameTooltip:Show()
end

local function NodeRowOnLeave()
  if GameTooltip then GameTooltip:Hide() end
end

local function NodeList(parent, category, width)
  local box = S.Box(parent)
  box:SetSize(width, ROWS * ROW_HEIGHT + 10)
  box.offset = 0
  box.rows = {}
  box.filtered = {}
  for i = 1, ROWS do
    local row = CreateFrame("CheckButton", nil, box, "UICheckButtonTemplate")
    row:SetSize(22, 22)
    row:SetPoint("TOPLEFT", 6, -5 - (i - 1) * ROW_HEIGHT)
    AddRowStripe(box, i, ROW_HEIGHT)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(18, 18)
    row.icon:SetPoint("LEFT", row, "RIGHT", 2, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.text = S.Label(row, "")
    row.text:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.text:SetPoint("RIGHT", box, "RIGHT", -60, 0)
    row.text:SetWordWrap(false)
    row.count = S.Help(row, "")
    row.count:SetPoint("RIGHT", box, "RIGHT", -16, 0)
    row.count:SetPoint("TOP", row, "TOP", 0, -6)
    row:SetHitRectInsets(0, -(width - 42), 0, 0)
    row:SetScript("OnClick", function(self)
      local on = self:GetChecked() and true or false
      S.Sound(on and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
      ns.SetNameShown(self.name, on)
    end)
    row:SetScript("OnEnter", NodeRowOnEnter)
    row:SetScript("OnLeave", NodeRowOnLeave)
    box.rows[i] = row
  end

  box.empty = S.Help(box, "No matching nodes.", width - 28)
  box.empty:SetPoint("CENTER", 0, 0)
  box.empty:SetJustifyH("CENTER")
  box.empty:Hide()

  box.scrollBar = S.ScrollBar(box, ROWS * ROW_HEIGHT, function(nextOff)
    box.offset = nextOff
    local counts = ns.CountSpots()
    box:Refresh(counts)
  end)
  box.scrollBar:SetPoint("TOPRIGHT", box, "TOPRIGHT", -4, -5)

  box.position = S.Help(box, "")
  box.position:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", -2, -3)

  function box:Refresh(counts)
    local allNames = ns.NamesFor(category)
    local page = self.page
    local q = page and page.searchQuery or ""
    q = ns.Trim(q:lower())
    local onlyZone = page and page.zoneOnly and true or false
    local names
    if q == "" and not onlyZone then
      names = allNames
    else
      local zset = onlyZone and GetZoneLookup() or nil
      names = self.filtered
      local nf = 0
      for i = 1, #allNames do
        local name = allNames[i]
        if not zset or zset[name] then
          if q == "" then
            nf = nf + 1
            names[nf] = name
          else
            local short = (ns.SHORT and ns.SHORT[name]) or (ns.ShortName and ns.ShortName(name))
            if name:lower():find(q, 1, true) or (short and short:lower():find(q, 1, true)) then
              nf = nf + 1
              names[nf] = name
            end
          end
        end
      end
      for i = nf + 1, #names do names[i] = nil end
    end
    local totalNames = #names
    local maxOffset = math.max(0, totalNames - ROWS)
    self.offset = math.min(math.max(self.offset, 0), maxOffset)
    for i = 1, ROWS do
      local row = self.rows[i]
      local name = names[self.offset + i]
      row.name = name
      if name then
        row:SetChecked(ns.IsShownName(name))
        local tex = ns.Icon(name)
        if row._tex ~= tex then
          row._tex = tex
          row.icon:SetTexture(tex)
        end
        local need, _, color = ns.SkillInfo(name)
        local txt = need and (name .. "  |cff" .. color .. need .. "|r") or name
        if row._txt ~= txt then
          row._txt = txt
          row.text:SetText(txt)
        end
        local alpha = (ns.TooLow(name) or ns.IsGrey(name)) and 0.5 or 1
        if row._alpha ~= alpha then
          row._alpha = alpha
          row:SetAlpha(alpha)
        end
        local n = counts[name] or 0
        local cTxt = n == 0 and "" or n == 1 and "1 spot" or (n .. " spots")
        if row._cTxt ~= cTxt then
          row._cTxt = cTxt
          row.count:SetText(cTxt)
        end
      end
      if row._shown ~= (name ~= nil) then
        row._shown = (name ~= nil)
        row:SetShown(row._shown)
      end
    end
    local showEmpty = totalNames == 0
    if self._emptyShown ~= showEmpty then
      self._emptyShown = showEmpty
      self.empty:SetShown(showEmpty)
    end
    if showEmpty then
      local msg = onlyZone and "No nodes for this zone match the filter." or "No matching nodes. Try a short code like PB or Cu."
      if self._emptyMsg ~= msg then
        self._emptyMsg = msg
        self.empty:SetText(msg)
      end
    end
    if self.scrollBar then
      self.scrollBar:Sync(self.offset, ROWS, totalNames)
    end
    local posTxt = ""
    if totalNames > ROWS then
      posTxt = string.format("%d-%d of %d", self.offset + 1,
        math.min(self.offset + ROWS, totalNames), totalNames)
    end
    if self._posTxt ~= posTxt then
      self._posTxt = posTxt
      self.position:SetText(posTxt)
    end
  end

  box:EnableMouseWheel(true)
  box:SetScript("OnMouseWheel", function(self, delta)
    self.offset = self.offset - delta * (IsShiftKeyDown and IsShiftKeyDown() and ROWS or 3)
    local counts = ns.CountSpots()
    self:Refresh(counts)
  end)
  return box
end

local forgetConfirm
local function ShowForgetConfirm()
  if not forgetConfirm then
    forgetConfirm = S.ConfirmDialog("GatherLabelsForgetConfirm", "Forget All Saved Spots?", "Forget All", {
      danger = true, cancelText = NO or "Cancel", width = 360, height = 136,
    })
  end
  local _, total = ns.CountSpots()
  forgetConfirm:Ask(string.format("Forget all |cffffffff%d|r saved spots across every character? Consider exporting a backup first.", total), ns.ForgetAll)
end

local TABS = {
  { label = "Settings", general = true },
  { label = "Herbs & Ore", "herb", "ore" },
  { label = "Fish & Chests", "fish", "treasure" },
  { label = "Zone", zone = true },
  { label = "Glow", glow = true },
  { label = "Map", map = true },
  { label = "Route", route = true },
  { label = "HUD", hud = true },
}

local function BuildSettingsPage(page)
  S.Header(page, "On the minimap", 0, 0, COL_W)
  page.enabledCheck = SetCompactHeight(S.Check(page, "Show herb and ore icons", nil,
    function(on) ns.Set("enabled", on) end, "Puts each node's own icon on the minimap instead of the yellow dot."), 22)
  page.labelsCheck = SetCompactHeight(S.Check(page, "Show names next to the icons", nil,
    function(on) ns.Set("labels", on) end), 22)
  page.shortCheck = SetCompactHeight(S.Check(page, "Short names (PB = Peacebloom)", nil,
    function(on) ns.Set("shortNames", on) end,
    "Labels show short names like PB (Peacebloom), SL (Silverleaf), Cu (Copper Vein) or Mith (Mithril Deposit)."), 22)
  page.hoverCheck = SetCompactHeight(S.Check(page, "Learn spot when I hover its dot", nil,
    function(on) ns.Set("learnHover", on) end, "Hovering a yellow dot on the minimap saves that spot for good."), 22)
  page.scanCheck = SetCompactHeight(S.Check(page, "Read dots automatically", nil,
    function(on) ns.Set("scan", on) end, "Names every dot straight off the minimap, no hovering needed. WoW Forever only."), 22)
  page.disableScanCheck = SetCompactHeight(S.Check(page, "Disable all scanning", nil,
    function(on) ns.Set("disableScan", on) end,
    "Completely turns off minimap dot scanning and hover tooltip scanning. Close-up glow, tracker and saved spots still work."), 22)
  page.savedCheck = SetCompactHeight(S.Check(page, "Show saved spots with no dot", nil,
    function(on) ns.Set("showSaved", on) end, "Spots you've found before show faded while nothing has spawned there."), 22)
  page.savedSpotsCheck = SetCompactHeight(S.Check(page, "Use saved spots", nil,
    function(on) ns.Set("savedSpots", on) end,
    "Off: no spots are saved and none are shown (minimap, world map, HUD, routes, sparkle). Existing spots are kept."), 22)
  page.ringModeCheck = SetCompactHeight(S.Check(page, "Hollow rings for saved spots", nil,
    function(on) ns.Set("ringMode", on) end, "Draws hollow rings instead of filled icons on saved spots, so the yellow dot shows inside."), 22)
  page.roundCheck = SetCompactHeight(S.Check(page, "Round icons", nil,
    function(on) ns.Set("roundIcons", on) end, "Node icons are round instead of square, on the minimap, world map and HUD."), 22)
  page.pickedCheck = SetCompactHeight(S.Check(page, "Hide nodes I just picked", nil,
    function(on) ns.Set("hidePicked", on) end,
    "After you gather a herb, vein or chest, its icon hides until the respawn timer expires or a dot reappears."), 22)
  page.pickedSlider = SetCompactHeight(S.Slider(page, "Respawn hide duration", COL_W - 24, 2, 60, 1,
    function(v) return v .. " min" end,
    function(v) if ns.db.pickedMinutes ~= v then ns.Set("pickedMinutes", v) end end), 46)
  S.Tip(page.pickedSlider, "Respawn hide duration", "How long gathered nodes stay hidden before reappearing automatically (2 to 60 minutes).")
  page.hideAboveCheck = SetCompactHeight(S.Check(page, "Hide red nodes (skill too low)", nil,
    function(on) ns.Set("hideAbove", on) end,
    "Hides herbs and ore that require a higher gathering skill than you have."), 22)
  page.hideGreyCheck = SetCompactHeight(S.Check(page, "Hide grey nodes (no skill-ups)", nil,
    function(on) ns.Set("hideGrey", on) end,
    "Hides herbs and ore that no longer give gathering skill points."), 22)
  page.minimapCheck = SetCompactHeight(S.Check(page, "Show minimap button", nil,
    function(on) ns.SetMinimapShown(on) end), 22)

  local scanner = ns.ScannerAvailable()
  page.scanCheck:SetShown(scanner)
  page.savedCheck:SetShown(scanner)
  page.hideAboveCheck:SetShown(ns.SkillApplies())
  page.hideGreyCheck:SetShown(ns.SkillApplies())
  local ly = S.Stack({ page.enabledCheck, page.labelsCheck, page.shortCheck, page.hoverCheck, page.scanCheck,
    page.disableScanCheck, page.savedCheck, page.savedSpotsCheck, page.ringModeCheck, page.roundCheck,
    page.pickedCheck }, 0, -20)
  page.pickedSlider:ClearAllPoints()
  page.pickedSlider:SetPoint("TOPLEFT", 18, ly - 16)
  ly = ly - 52
  ly = S.Stack({ page.hideAboveCheck, page.hideGreyCheck, page.minimapCheck }, 0, ly)

  ly = ly - 8
  S.Header(page, "While gathering", 0, ly, COL_W)
  page.trackerCheck = SetCompactHeight(S.Check(page, "Show the session tracker", nil,
    function(on) ns.Set("tracker", on) end, "A small panel with time, nodes, loot and what it's worth."), 22)
  page.markCheck = SetCompactHeight(S.Check(page, "Sparkle node the arrow points to", nil,
    function(on) ns.Set("worldMark", on) end, "Click an icon on the minimap for an arrow; the node sparkles in the world."), 22)
  page.shineCheck = SetCompactHeight(S.Check(page, "Sparkle nearest node by itself", nil,
    function(on) ns.Set("autoShine", on) end, "Also Shift-click the minimap button."), 22)
  ly = S.Stack({ page.trackerCheck, page.markCheck, page.shineCheck }, 0, ly - 20)
  page.shineKinds = {}
  for i, c in ipairs(ns.CATEGORIES) do
    local key = c.key
    local check = S.Check(page, c.label, nil, function(on)
      ns.db.shine[key] = on
      if ns.ShineChanged then ns.ShineChanged() end
    end)
    check:SetPoint("TOPLEFT", 20 + ((i - 1) % 2) * 124, ly - math.floor((i - 1) / 2) * 22)
    check.key = key
    page.shineKinds[i] = check
  end

  S.Divider(page, DIV_X, 0, PAGE_DIV_H)

  -- Right column: Look -> Session tracker -> Saved spots & Sync -> Danger Zone.
  S.Header(page, "Look", COL_RX, 0, COL_RW)
  page.slider = SetCompactHeight(S.Slider(page, "Icon size", COL_RW - 14, 10, 24, 1,
    function(v) return tostring(v) end,
    function(v) if ns.db.iconSize ~= v then ns.Set("iconSize", v) end end), 46)
  local DETAIL_NAMES = { "Lightest", "Normal", "Most exact" }
  page.detail = SetCompactHeight(S.Slider(page, "Scan detail", COL_RW - 14, 1, 3, 1,
    function(v) return DETAIL_NAMES[v] or "" end,
    function(v) if ns.db.scanDetail ~= v then ns.Set("scanDetail", v) end end), 46)
  S.Tip(page.detail, "Scan detail", "Lightest is easiest on the game. Most exact catches dots right at the minimap's edge.")
  page.detail:SetShown(scanner)
  page.range = SetCompactHeight(S.Slider(page, "Sparkle only closer than", COL_RW - 14, 20, 150, 5,
    function(v) return v .. " yd" end,
    function(v) if ns.db.shineRange ~= v then ns.Set("shineRange", v) end end), 46)
  S.Tip(page.range, "Sparkle only closer than", "The star over a node shows once you're this close. Farther away, the arrow still points the way.")
  page.animCheck = SetCompactHeight(S.Check(page, "Sparkle moves", nil,
    function(on) ns.Set("shineAnim", on) end, "The star twinkles and a faint ring ripples out. Off: a still star."), 22)
  local ry = S.Stack({ page.slider, page.detail, page.range }, COL_RX + 6, -38)
  page.animCheck:SetPoint("TOPLEFT", COL_RX, ry + 8)
  ry = ry - 24

  S.Header(page, "Session tracker", COL_RX, ry, COL_RW)
  page.compactCheck = SetCompactHeight(S.Check(page, "Compact 1-line bar", nil,
    function(on) ns.Set("trackerCompact", on) end,
    "Shrinks the session tracker to a single line showing hourly rate and gold/h."), 22)
  page.autoPauseCheck = SetCompactHeight(S.Check(page, "Auto-pause when AFK or idle", nil,
    function(on) ns.Set("trackerAutoPause", on) end,
    "Pauses the session clock automatically when AFK or after 5 minutes without gathering."), 22)
  page.resetLogoutCheck = SetCompactHeight(S.Check(page, "Reset session on logout", nil,
    function(on) ns.Set("trackerResetOnLogout", on) end,
    "Starts a fresh gathering session each time you log in (keeps your session across /reload)."), 22)
  page.chatLootCheck = SetCompactHeight(S.Check(page, "Print loot value in chat", nil,
    function(on) ns.Set("chatLootValue", on) end,
    "Prints the Auction House / vendor value of gathered loot and running session total in chat."), 22)
  ry = S.Stack({ page.compactCheck, page.autoPauseCheck, page.resetLogoutCheck, page.chatLootCheck }, COL_RX, ry - 20)

  ry = ry - 8
  S.Header(page, "Saved spots & Sync", COL_RX, ry, COL_RW)
  page.stats = S.Label(page, "", "GameFontHighlight")
  page.stats:SetPoint("TOPLEFT", COL_RX, ry - 20)
  page.stats:SetSpacing(3)
  page.syncBtn = S.Button(page, "Import / Export spots...", 180, "Import / Export",
    "Open the GL1 backup and dry-run import preview dialog.")
  page.syncBtn:SetPoint("TOPLEFT", COL_RX, ry - 54)
  page.syncBtn:SetScript("OnClick", function()
    if ns.ShowSyncDialog then ns.ShowSyncDialog("menu") end
  end)
  page.shareCheck = SetCompactHeight(S.Check(page, "Share new spots with guild & party", nil,
    function(on) ns.Set("shareSpots", on) end,
    "Quietly exchanges newly discovered spots with guildmates and party members using Gather Labels. Off by default."), 22)
  page.shareCheck:SetPoint("TOPLEFT", COL_RX, ry - 80)
  page.syncStats = S.Help(page, "", COL_RW - 20)
  page.syncStats:SetPoint("TOPLEFT", COL_RX + 24, ry - 102)

  -- Visually isolated Danger Zone separated from backup / sharing.
  local dangerBox = S.Box(page)
  dangerBox:SetSize(COL_RW, 76)
  dangerBox:SetPoint("TOPLEFT", COL_RX, ry - 134)
  S.Trim(dangerBox, 0.8, "OVERLAY", DANGER_EDGE)
  local dangerTitle = S.Label(dangerBox, "|cffff786eDanger Zone|r", "GameFontNormalSmall")
  dangerTitle:SetPoint("TOPLEFT", 10, -8)
  local dangerDesc = S.Help(dangerBox, "Wipes all saved spots for all characters.", COL_RW - 20)
  dangerDesc:SetPoint("TOPLEFT", 10, -24)
  local forget = S.DangerButton(dangerBox, "Forget all spots", 136, "Forget all spots",
    "Wipes every saved spot for all your characters. Asks for confirmation first.")
  forget:SetPoint("BOTTOMLEFT", dangerBox, "BOTTOMLEFT", 10, 10)
  forget:SetScript("OnClick", ShowForgetConfirm)
  page.forgetButton = forget
end

-- Contextual Close-up Glow page (clean vertical stack, no overlapping pairs).
local function BuildGlowPage(page)
  S.Header(page, "Close-up glow", 0, 0, COL_W)
  page.glowCheck = S.Check(page, "Light up node in front of me", "Herbs, ore, skinning, chests & bobber",
    function(on) ns.Set("glow", on) end,
    "Dim while it's out of reach, a flash when you can gather it, grey when you can't.", COL_W - 28)
  page.animCheck = SetCompactHeight(S.Check(page, "Glow moves", nil,
    function(on) ns.Set("glowAnim", on) end, "Off: a still light."), 22)
  page.flashCheck = SetCompactHeight(S.Check(page, "Flash when in reach", nil,
    function(on) ns.Set("glowFlash", on) end, "A quick burst of light the moment it comes into reach."), 22)
  page.nameCheck = SetCompactHeight(S.Check(page, "Show name under the glow", nil,
    function(on) ns.Set("glowName", on) end, "In the game's skill colour. Grey nodes also say the skill they need."), 22)
  page.skillCheck = SetCompactHeight(S.Check(page, "Show required skill", nil,
    function(on) ns.Set("glowSkill", on) end,
    "Shows the required gathering skill under the glow or icon, coloured by difficulty."), 22)
  page.valueCheck = SetCompactHeight(S.Check(page, "Show AH value", nil,
    function(on) ns.Set("showValue", on) end,
    "Shows Auction House value from Goldwright, AuctionMaster, Auctionator or TSM under the node and in tooltips."), 22)
  page.iconCheck = SetCompactHeight(S.Check(page, "Hide game's small icon on it", nil,
    function(on) ns.Set("glowHideIcon", on) end, "The game floats a little pickaxe or hand over the node. Off: it shows inside the glow."), 22)
  page.mineCheck = SetCompactHeight(S.Check(page, "Only professions I have", nil,
    function(on) ns.Set("glowOnlyMine", on) end, "Herbs need Herbalism, veins need Mining, and corpses need Skinning."), 22)
  page.combatCheck = SetCompactHeight(S.Check(page, "Hide in combat", nil,
    function(on) ns.Set("glowCombat", on) end), 22)
  page.instanceCheck = SetCompactHeight(S.Check(page, "Hide in dungeons and raids", nil,
    function(on) ns.Set("glowInstance", on) end), 22)
  local y = S.Stack({ page.glowCheck, page.animCheck, page.flashCheck, page.nameCheck, page.skillCheck,
    page.valueCheck, page.iconCheck, page.mineCheck, page.combatCheck, page.instanceCheck }, 0, -20)

  y = y - 10
  S.Header(page, "What glows", 0, y, COL_W)
  page.kinds = {}
  for i, k in ipairs(ns.GLOW_KINDS) do
    local key, c = k.key, k.color
    local hex = string.format("%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
    local check = S.Check(page, "|cff" .. hex .. k.label .. "|r", nil, function(on)
      ns.db.glowKinds[key] = on
      ns.Set("glowKinds", ns.db.glowKinds)
    end)
    check:SetPoint("TOPLEFT", 6 + ((i - 1) % 2) * 140, y - 22 - math.floor((i - 1) / 2) * 24)
    check.key = key
    page.kinds[i] = check
  end
  page.note = S.Help(page, "", COL_W)
  page.note:SetPoint("TOPLEFT", 0, y - 102)

  S.Divider(page, DIV_X, 0, PAGE_DIV_H)

  -- Right column: Style grid -> contextual style-specific tuning -> sliders -> preview.
  S.Header(page, "Style", COL_RX, 0, COL_RW)
  page.styles = {}
  for i, st in ipairs(ns.GLOW_STYLES) do
    local key = st.key
    local b = S.Button(page, st.label, 140, st.label, st.tip .. " Click to preview it.")
    b:SetPoint("TOPLEFT", COL_RX + ((i - 1) % 2) * 148, -24 - math.floor((i - 1) / 2) * 26)
    b:SetScript("OnClick", function()
      ns.Set("glowStyle", key)
      ns.GlowPreview(page.previewKind)
    end)
    b.key = key
    b.edge = S.Trim(b, 1, "OVERLAY", S.GOLD)
    b:HookScript("OnEnter", function(self) if self._skinEnabled ~= false then self:SetAlpha(1) end end)
    b:HookScript("OnLeave", function(self) if self._skinEnabled ~= false then self:SetAlpha(self.chosen and 1 or 0.7) end end)
    page.styles[i] = b
  end

  local styleRows = math.ceil(#ns.GLOW_STYLES / 2)
  local ty = -24 - styleRows * 26 - 4
  page.chosen = S.Help(page, "", COL_RW)
  page.chosen:SetPoint("TOPLEFT", COL_RX + 2, ty)
  ty = ty - 20

  S.Header(page, "Style tuning", COL_RX, ty, COL_RW)
  page.sparklesCheck = SetCompactHeight(S.Check(page, "Beacon sparkles", nil,
    function(on) ns.Set("glowSparkles", on) end, "Only applies to Beacon style: stars twinkling up the beam."), 22)
  page.fireCheck = SetCompactHeight(S.Check(page, "Living flames", nil,
    function(on) ns.Set("glowFire", on) end, "Only applies to Power aura style: animated rising flames."), 22)
  page.powerCheck = SetCompactHeight(S.Check(page, "Power-up burst", nil,
    function(on) ns.Set("glowPowerUp", on) end, "Only applies to Power aura style: shockwave and crackling arcs."), 22)
  local sy = S.Stack({ page.sparklesCheck, page.fireCheck, page.powerCheck }, COL_RX, ty - 20)

  sy = sy - 24
  page.size = S.Slider(page, "Size", COL_RW - 14, 50, 200, 10,
    function(v) return v .. "%" end,
    function(v) if ns.db.glowSize ~= v then ns.Set("glowSize", v) end end)
  page.size:SetPoint("TOPLEFT", COL_RX + 6, sy)
  page.height = S.Slider(page, "Height", COL_RW - 14, -80, 60, 5,
    function(v) return (v > 0 and "+" or "") .. v end,
    function(v) if ns.db.glowHeight ~= v then ns.Set("glowHeight", v) end end)
  page.height:SetPoint("TOPLEFT", COL_RX + 6, sy - 50)
  S.Tip(page.height, "Height", "Moves the light down onto the ground (minus) or up (plus).")
  page.bright = S.Slider(page, "Brightness", COL_RW - 14, 20, 100, 5,
    function(v) return v .. "%" end,
    function(v) if ns.db.glowBright ~= v then ns.Set("glowBright", v) end end)
  page.bright:SetPoint("TOPLEFT", COL_RX + 6, sy - 100)
  page.reach = S.Slider(page, "Starts to glow from", COL_RW - 14, 5, 15, 1,
    function(v) return v .. " yd" end,
    function(v) if ns.db.glowRange ~= v then ns.Set("glowRange", v) end end)
  page.reach:SetPoint("TOPLEFT", COL_RX + 6, sy - 150)
  S.Tip(page.reach, "Starts to glow from", "How far away a node lights up (dimly, until you're close enough). Max 15 yd.")

  local KINDS = { "herb", "ore", "skin", "treasure", "fish", "bobber" }
  page.previewKind = "herb"
  local preview = S.Button(page, "Preview glow", 130, "Preview",
    "Shows the glow in the middle of your screen. Each click cycles the node kind.")
  preview:SetPoint("TOPLEFT", COL_RX, sy - 196)
  preview:SetScript("OnClick", function()
    ns.GlowPreview(page.previewKind)
    for i, k in ipairs(KINDS) do
      if k == page.previewKind then
        page.previewKind = KINDS[i % #KINDS + 1]
        break
      end
    end
  end)
  page.previewButton = preview
end

local function BuildListPage(page, def)
  local totalW = LIST_W * 2 + 20
  local cats = { def[1], def[2] }
  page.searchQuery = ""
  page.zoneOnly = false

  local function RefreshPageLists()
    local counts = ns.CountSpots()
    for _, key in ipairs(cats) do
      local list = frame.lists[key]
      if list then
        list.offset = 0
        if list:IsVisible() then list:Refresh(counts) end
      end
    end
  end

  page.search = S.SearchInput(page, 200, "Filter nodes (or PB, Cu)...", function(text)
    page.searchQuery = text or ""
    RefreshPageLists()
  end)
  page.search:SetPoint("TOPLEFT", 6, -2)

  page.zoneOnlyCheck = S.Check(page, "This Zone", nil, function(on)
    page.zoneOnly = on
    RefreshPageLists()
  end, "Show only nodes recorded for your current zone.")
  page.zoneOnlyCheck:SetPoint("LEFT", page.search, "RIGHT", 6, 0)

  local valuable = S.Button(page, "Valuable", 76, "Valuable preset",
    "Ticks the highest-value nodes in this tab based on Auction House / vendor prices.")
  valuable:SetPoint("TOPLEFT", totalW - 76, 0)
  valuable:SetScript("OnClick", function() ns.ApplyPreset(cats, "valuable") end)

  if def[1] == "herb" and ns.SkillApplies() then
    local skillups = S.Button(page, "Skill-ups", 76, "Skill-ups preset",
      "Ticks only herbs and ore that currently give gathering skill points.")
    skillups:SetPoint("RIGHT", valuable, "LEFT", -4, 0)
    skillups:SetScript("OnClick", function() ns.ApplyPreset(cats, "skillups") end)

    local myProfs = S.Button(page, "My Profs", 76, "My Professions preset",
      "Ticks only the gathering profession(s) this character knows.")
    myProfs:SetPoint("RIGHT", skillups, "LEFT", -4, 0)
    myProfs:SetScript("OnClick", function() ns.ApplyPreset(cats, "profs") end)
  end

  for col = 1, 2 do
    local key = def[col]
    local label
    for _, c in ipairs(ns.CATEGORIES) do if c.key == key then label = c.label end end
    local x = (col - 1) * LIST_RX
    local head = S.Header(page, label, x + 6, -34, LIST_W - 6)
    local none = S.Button(page, "None", 54)
    none:SetHeight(16)
    none:SetPoint("RIGHT", head.rule, "RIGHT", -4, 0)
    none:SetScript("OnClick", function() ns.SetCategoryShown(key, false) end)
    local all = S.Button(page, "All", 48)
    all:SetHeight(16)
    all:SetPoint("RIGHT", none, "LEFT", -4, 0)
    all:SetScript("OnClick", function() ns.SetCategoryShown(key, true) end)
    local list = NodeList(page, key, LIST_W)
    list:SetPoint("TOPLEFT", x, -58)
    list.page = page
    frame.lists[key] = list
  end
end

-- World Map overlay settings only (Farming Route is split into its own tab).
local function BuildMapPage(page)
  S.Header(page, "World map pins", 0, 0, COL_W)
  page.enabledCheck = S.Check(page, "Show tracked nodes on world map", nil,
    function(on) ns.Set("mapEnabled", on) end,
    "Draws saved spots on the World Map using your ticked nodes and skill filters.")
  page.labelsCheck = S.Check(page, "Show names next to map icons", nil,
    function(on) ns.Set("mapLabels", on) end,
    "Puts the node's name next to each icon on the World Map.")
  page.ringsCheck = S.Check(page, "Hollow rings on world map", nil,
    function(on) ns.Set("mapRings", on) end,
    "Draws hollow coloured rings instead of filled icons on the World Map.")
  local y = S.Stack({ page.enabledCheck, page.labelsCheck, page.ringsCheck }, 0, -20)

  y = y - 10
  S.Header(page, "Gathering path on map", 0, y, COL_W)
  page.routeCheck = S.Check(page, "Show farming route on world map", nil,
    function(on) ns.Set("mapRoute", on) end,
    "Draws the active farming route loop on the World Map.")
  page.routeAlwaysCheck = S.Check(page, "Preview route when stopped", nil,
    function(on) ns.Set("mapRouteAlways", on) end,
    "Previews the shortest gathering loop for any zone even when no route is running.")
  page.routeNumbersCheck = S.Check(page, "Show stop numbers on the route", nil,
    function(on) ns.Set("mapRouteNumbers", on) end,
    "Shows numbered badges (1, 2, 3...) along the gathering path on the World Map.")
  y = S.Stack({ page.routeCheck, page.routeAlwaysCheck, page.routeNumbersCheck }, 0, y - 20)

  local openMap = S.Button(page, "Open World Map", 144, "World Map",
    "Opens or closes the World Map. In Gamepad Mode, use your controller's Map button to avoid UI taint.")
  openMap:SetPoint("TOPLEFT", 0, y - 16)
  openMap:SetScript("OnClick", function()
    if InCombatLockdown and InCombatLockdown() then
      ns.Print("Can't toggle the World Map from Settings during combat. Press your World Map keybind instead.")
      return
    end
    if C_GamePad and C_GamePad.IsEnabled and C_GamePad.IsEnabled() then
      ns.Print("In Gamepad Mode, open the World Map with your controller's Map button to avoid Blizzard UI taint.")
      return
    end
    if ToggleWorldMap then ToggleWorldMap() end
  end)

  local legend = S.Help(page,
    "Gold path: active farming route (brightest leg is next). Cyan path: route preview when stopped.", COL_W)
  legend:SetPoint("TOPLEFT", 0, y - 48)

  S.Divider(page, DIV_X, 0, PAGE_DIV_H)

  S.Header(page, "Map appearance", COL_RX, 0, COL_RW)
  page.iconSize = S.Slider(page, "Map icon size", COL_RW - 14, 10, 24, 1,
    function(v) return tostring(v) end,
    function(v) if ns.db.mapIconSize ~= v then ns.Set("mapIconSize", v) end end)
  page.iconSize:SetPoint("TOPLEFT", COL_RX + 6, -42)
  page.iconAlpha = S.Slider(page, "Map icon opacity", COL_RW - 14, 30, 100, 5,
    function(v) return v .. "%" end,
    function(v) if ns.db.mapAlpha ~= v then ns.Set("mapAlpha", v) end end)
  page.iconAlpha:SetPoint("TOPLEFT", COL_RX + 6, -98)
  page.routeWidth = S.Slider(page, "Route line thickness", COL_RW - 14, 1, 5, 1,
    function(v) return v .. " px" end,
    function(v) if ns.db.mapRouteWidth ~= v then ns.Set("mapRouteWidth", v) end end)
  page.routeWidth:SetPoint("TOPLEFT", COL_RX + 6, -154)
  page.routeAlpha = S.Slider(page, "Route line opacity", COL_RW - 14, 20, 100, 5,
    function(v) return v .. "%" end,
    function(v) if ns.db.mapRouteAlpha ~= v then ns.Set("mapRouteAlpha", v) end end)
  page.routeAlpha:SetPoint("TOPLEFT", COL_RX + 6, -210)

  S.Header(page, "Tracked nodes", COL_RX, -264, COL_RW)
  page.stats = S.Label(page, "", "GameFontHighlight")
  page.stats:SetPoint("TOPLEFT", COL_RX, -286)
  page.stats:SetSpacing(3)
  page.filterNote = S.Help(page,
    "Visible nodes follow Herbs & Ore, Fish & Chests, and your skill filters in Settings. Click a pin to point the arrow at it.", COL_RW)
  page.filterNote:SetPoint("TOPLEFT", COL_RX, -328)
end

-- Dedicated Farming Route tab (split out from World Map).
local function BuildRoutePage(page)
  S.Header(page, "Farming route", 0, 0, COL_W)
  page.routeEnabledCheck = S.Check(page, "Enable farming route", nil,
    function(on) ns.Set("routeEnabled", on) end,
    "Master switch for farming routes. When off, any active route stops.")
  page.routePerZoneCheck = S.Check(page, "Keep route inside current zone", nil,
    function(on) ns.Set("routePerZone", on) end,
    "Excludes spots from neighboring zones when building active and previewed loops.")
  page.routeByValueCheck = S.Check(page, "Prioritize by AH value", nil,
    function(on) ns.Set("routeByValue", on) end,
    "Weights routes toward higher-value herbs, ores and pools.")
  page.routeSkipCavesCheck = S.Check(page, "Skip cave spots in routes", nil,
    function(on) ns.Set("routeSkipCaves", on) end,
    "Omits spots flagged as inside caves or buildings when building a route.")
  page.routeAutoAdvanceCheck = S.Check(page, "Auto-advance past skipped stops", nil,
    function(on) ns.Set("routeAutoAdvance", on) end,
    "Automatically advances when you gather nearby, ride past, or jump ahead.")
  page.routeMapPinCheck = S.Check(page, "Map pin follows active route", nil,
    function(on) ns.Set("routeMapPin", on) end,
    "Keeps the game's map pin on the current stop across the zone.")
  page.routeAutoRecalcCheck = S.Check(page, "Auto-recalculate on new spots", nil,
    function(on) ns.Set("routeAutoRecalc", on) end,
    "Rebuilds an active route after you discover new spots in this zone.")
  page.arrowLockedCheck = S.Check(page, "Lock route arrow position", nil,
    function(on) ns.Set("arrowLocked", on) end,
    "Prevents accidentally dragging the arrow during combat. Also /glabels lock.")
  S.Stack({ page.routeEnabledCheck, page.routePerZoneCheck, page.routeByValueCheck,
    page.routeSkipCavesCheck, page.routeAutoAdvanceCheck, page.routeMapPinCheck,
    page.routeAutoRecalcCheck, page.arrowLockedCheck }, 0, -20)

  S.Divider(page, DIV_X, 0, PAGE_DIV_H)

  S.Header(page, "Route tuning", COL_RX, 0, COL_RW)
  page.routeArriveSlider = S.Slider(page, "Stop arrival radius", COL_RW - 14, 10, 60, 5,
    function(v) return v .. " yd" end,
    function(v) if ns.db.routeArriveRadius ~= v then ns.Set("routeArriveRadius", v) end end)
  page.routeArriveSlider:SetPoint("TOPLEFT", COL_RX + 6, -42)
  page.routeRecalcSlider = S.Slider(page, "New spots before recalc", COL_RW - 14, 1, 20, 1,
    function(v) return v == 1 and "1 spot" or (v .. " spots") end,
    function(v) if ns.db.routeRecalcCount ~= v then ns.Set("routeRecalcCount", v) end end)
  page.routeRecalcSlider:SetPoint("TOPLEFT", COL_RX + 6, -100)

  S.Header(page, "Route controls", COL_RX, -158, COL_RW)
  page.status = S.Label(page, "", "GameFontHighlight")
  page.status:SetPoint("TOPLEFT", COL_RX, -180)
  page.status:SetSpacing(3)

  page.startStopBtn = S.Button(page, "Start farming route", 156, "Start / Stop",
    "Builds a loop through visible saved spots in your current zone.")
  page.startStopBtn:SetPoint("TOPLEFT", COL_RX, -218)
  page.startStopBtn:SetScript("OnClick", function()
    if ns.RouteActive() then ns.StopRoute() else ns.StartRoute() end
  end)

  page.reverseBtn = S.Button(page, "Reverse loop", 136, "Reverse loop", "Flip the direction of the active farming route.")
  page.reverseBtn:SetPoint("TOPLEFT", COL_RX, -248)
  page.reverseBtn:SetScript("OnClick", function() if ns.ReverseRoute then ns.ReverseRoute() end end)

  page.skipBtn = S.Button(page, "Skip stop", 136, "Skip stop", "Advance to the next stop on the active route.")
  page.skipBtn:SetPoint("LEFT", page.reverseBtn, "RIGHT", 6, 0)
  page.skipBtn:SetScript("OnClick", function() if ns.SkipRouteStop then ns.SkipRouteStop() end end)

  local hint = S.Help(page,
    "Hover the on-screen arrow anytime for quick Skip, Rev, Lock, and Stop buttons, or bind keys under Key Bindings > AddOns.", COL_RW)
  hint:SetPoint("TOPLEFT", COL_RX, -284)
end

local selectedZoneMapID
local sortedZoneIDs
local zoneNameCache = {}

local function ZoneDisplayName(mapID)
  if not mapID then return "Unknown zone" end
  local cached = zoneNameCache[mapID]
  if cached then return cached end
  local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
  local name = (info and ns.Readable(info.name) and info.name ~= "" and info.name) or ("Zone " .. mapID)
  zoneNameCache[mapID] = name
  return name
end

local function GetSortedZoneIDs()
  if sortedZoneIDs then return sortedZoneIDs end
  sortedZoneIDs = {}
  local hasMapInfo = C_Map and C_Map.GetMapInfo
  for mapID in pairs(ns.ZONE_DATA or {}) do
    if not hasMapInfo or C_Map.GetMapInfo(mapID) ~= nil then
      sortedZoneIDs[#sortedZoneIDs + 1] = mapID
    end
  end
  table.sort(sortedZoneIDs, function(a, b)
    local na, nb = ZoneDisplayName(a), ZoneDisplayName(b)
    if na ~= nb then return na < nb end
    return a < b
  end)
  return sortedZoneIDs
end

local function FindMatchingZoneName(query)
  if not query or query == "" then return nil, nil end
  local ids = GetSortedZoneIDs()
  for i = 1, #ids do
    local id = ids[i]
    local name = ZoneDisplayName(id)
    if name:lower():find(query, 1, true) then
      return id, name
    end
  end
end

local function ZoneScrollList(parent, x, y, width, rows)
  local rowH = 24
  local box = S.Box(parent)
  box:SetSize(width, math.max(150, rows * rowH + 10))
  box:SetPoint("TOPLEFT", x, y)
  box.offset = 0
  box.items = {}
  box.pool = {}
  box.rows = {}
  for i = 1, rows do
    local row = CreateFrame("Frame", nil, box)
    row:SetSize(width - 22, 22)
    row:SetPoint("TOPLEFT", 6, -5 - (i - 1) * rowH)
    AddRowStripe(box, i, rowH)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(18, 18)
    row.icon:SetPoint("LEFT", 2, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.text = S.Label(row, "")
    row.text:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.text:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    box.rows[i] = row
  end
  box.empty = S.Help(box, "None recorded for this zone", width - 24)
  box.empty:SetPoint("CENTER")
  box.empty:SetJustifyH("CENTER")
  box.scrollBar = S.ScrollBar(box, math.max(140, rows * rowH), function(nextOff)
    box.offset = nextOff
    box:Render()
  end)
  box.scrollBar:SetPoint("TOPRIGHT", box, "TOPRIGHT", -4, -5)
  box.position = S.Help(box, "")
  box.position:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", -2, -3)

  function box:ClearItems()
    self.count = 0
  end

  function box:AddItem(icon, text, alpha)
    self.count = (self.count or 0) + 1
    local entry = self.pool[self.count]
    if not entry then
      entry = {}
      self.pool[self.count] = entry
    end
    entry.icon, entry.text, entry.alpha = icon, text, alpha or 1
    self.items[self.count] = entry
  end

  function box:Render()
    local total = self.count or 0
    local maxOffset = math.max(0, total - rows)
    self.offset = math.min(math.max(self.offset, 0), maxOffset)
    for i, row in ipairs(self.rows) do
      local entry = (self.offset + i <= total) and self.items[self.offset + i] or nil
      if entry then
        row.icon:SetTexture(entry.icon)
        row.text:SetText(entry.text)
        row:SetAlpha(entry.alpha or 1)
      end
      row:SetShown(entry ~= nil)
    end
    self.empty:SetShown(total == 0)
    if self.scrollBar then
      self.scrollBar:Sync(self.offset, rows, total)
    end
    if total > rows then
      self.position:SetText(string.format("%d-%d of %d", self.offset + 1,
        math.min(self.offset + rows, total), total))
    else
      self.position:SetText("")
    end
  end

  box:EnableMouseWheel(true)
  box:SetScript("OnMouseWheel", function(self, delta)
    self.offset = self.offset - delta * (IsShiftKeyDown and IsShiftKeyDown() and rows or 3)
    self:Render()
  end)
  return box
end

local function FillZoneNodes(box, names, query)
  box:ClearItems()
  if names then
    for i = 1, #names do
      local name = names[i]
      if not query or query == "" or name:lower():find(query, 1, true) then
        local need, _, color = ns.SkillInfo(name)
        local text = need and (name .. "  |cff" .. color .. need .. "|r") or name
        local dim = ((ns.TooLow and ns.TooLow(name)) or (ns.IsGrey and ns.IsGrey(name))) and 0.5 or 1
        box:AddItem(ns.Icon(name), text, dim)
      end
    end
  end
  box:Render()
end

local function BuildZonePage(page)
  page.zoneTitle = S.Label(page, "", "GameFontNormalLarge")
  page.zoneTitle:SetPoint("TOPLEFT", 0, 0)
  page.zoneTitle:SetSize(440, 18)
  page.zoneTitle:SetJustifyH("LEFT")

  local function StepZone(dir)
    local ids = GetSortedZoneIDs()
    if #ids == 0 then return end
    local curMap = ns.ZoneMap and ns.ZoneMap()
    local active = selectedZoneMapID or curMap
    local idx = 1
    for i, id in ipairs(ids) do
      if id == active then idx = i break end
    end
    idx = ((idx - 1 + dir) % #ids) + 1
    selectedZoneMapID = ids[idx]
    page.herbsBox.offset, page.oresBox.offset, page.fishBox.offset = 0, 0, 0
    ns.OnSettingsChanged()
  end
  page.StepZone = StepZone

  page.zoneQuery = ""
  page.search = S.SearchInput(page, 220, "Search zone or node...", function(text)
    page.zoneQuery = ns.Trim(text):lower()
    page.herbsBox.offset, page.oresBox.offset, page.fishBox.offset = 0, 0, 0
    page:Refresh()
  end, function(text)
    local q = ns.Trim(text):lower()
    local matchedID = FindMatchingZoneName(q)
    if matchedID then
      selectedZoneMapID = matchedID
      page.search:SetText("")
      page.zoneQuery = ""
      page.herbsBox.offset, page.oresBox.offset, page.fishBox.offset = 0, 0, 0
      ns.OnSettingsChanged()
    end
  end)
  page.search:SetPoint("TOPLEFT", 6, -24)

  page.zoneSub = S.Help(page, "Type to filter nodes, press Enter to jump to a zone.", 370)
  page.zoneSub:SetPoint("LEFT", page.search, "RIGHT", 10, 0)

  page.nextBtn = S.Button(page, ">", 28, "Next zone", "Browse next zone")
  page.nextBtn:SetPoint("TOPRIGHT", 0, 0)
  page.nextBtn:SetScript("OnClick", function() StepZone(1) end)

  page.hereBtn = S.Button(page, "Here", 56, "Current zone", "Show your current zone")
  page.hereBtn:SetPoint("RIGHT", page.nextBtn, "LEFT", -4, 0)
  page.hereBtn:SetScript("OnClick", function()
    selectedZoneMapID = nil
    page.herbsBox.offset, page.oresBox.offset, page.fishBox.offset = 0, 0, 0
    ns.OnSettingsChanged()
  end)

  page.prevBtn = S.Button(page, "<", 28, "Previous zone", "Browse previous zone")
  page.prevBtn:SetPoint("RIGHT", page.hereBtn, "LEFT", -4, 0)
  page.prevBtn:SetScript("OnClick", function() StepZone(-1) end)

  S.Header(page, "Herbs", 0, -52, LIST_W)
  page.herbsBox = ZoneScrollList(page, 0, -74, LIST_W, 8)

  S.Header(page, "Ore", 0, -300, LIST_W)
  page.oresBox = ZoneScrollList(page, 0, -322, LIST_W, 8)

  page.fishHeader = S.Header(page, "Fishing", LIST_RX, -52, LIST_W)
  page.fishBox = ZoneScrollList(page, LIST_RX, -74, LIST_W, 18)

  function page:Refresh()
    local curMap = ns.ZoneMap and ns.ZoneMap()
    local activeMapID = selectedZoneMapID or curMap
    local title = ZoneDisplayName(activeMapID)
    if activeMapID and activeMapID == curMap and not selectedZoneMapID then
      if ns.FishingSkillInfo then
        local need, have, color, skillName = ns.FishingSkillInfo()
        if need then
          title = title .. "  |cffaaaaaa(here · " .. (skillName or "Fishing") .. " |cff" .. color .. need .. "|r"
          if have then title = title .. " / " .. have end
          title = title .. "|cffaaaaaa)|r"
        else
          title = title .. "  |cffaaaaaa(here)|r"
        end
      else
        title = title .. "  |cffaaaaaa(here)|r"
      end
    end
    page.zoneTitle:SetText(title)
    S.SetControlEnabled(page.hereBtn, selectedZoneMapID ~= nil and selectedZoneMapID ~= curMap)

    local q = page.zoneQuery
    local _, matchedName = FindMatchingZoneName(q)
    if matchedName then
      page.zoneSub:SetText("Press Enter to jump to |cffffd100" .. matchedName .. "|r")
    else
      page.zoneSub:SetText("Type to filter nodes, press Enter to jump to a zone.")
    end

    local z = activeMapID and ns.ZONE_DATA and ns.ZONE_DATA[activeMapID]
    FillZoneNodes(page.herbsBox, z and z.herbs, q)
    FillZoneNodes(page.oresBox, z and z.ores, q)

    page.fishBox:ClearItems()
    if z and z.pools then
      for i = 1, #z.pools do
        local name = z.pools[i]
        if not q or q == "" or name:lower():find(q, 1, true) then
          page.fishBox:AddItem(ns.Icon(name), name .. "  |cff70c8e0(pool)|r", 1)
        end
      end
    end
    if z and z.fish then
      for i = 1, #z.fish do
        local f = z.fish[i]
        local icon = (ns.GetItemIcon and ns.GetItemIcon(f[2]))
          or "Interface\\Icons\\INV_Misc_Fish_02"
        local fname = (ns.GetItemName and ns.GetItemName(f[2]))
          or f[1]
        if not q or q == "" or fname:lower():find(q, 1, true) then
          page.fishBox:AddItem(icon, fname, 1)
        end
      end
    end
    page.fishBox:Render()
  end
end

local function BuildHudPage(page)
  S.Header(page, "Farm HUD", 0, 0, COL_W)
  page.hudCheck = S.Check(page, "Enable transparent Farm HUD", nil,
    function(on) ns.Set("hudEnabled", on) end,
    "Shows a click-through brass & gold compass radar in the middle of your screen.")
  page.hudLiveDotsCheck = S.Check(page, "Show live tracking dots (overlay Minimap)", nil,
    function(on) ns.Set("hudLiveDots", on) end,
    "Moves a transparent, click-through Minimap under the HUD so Blizzard's live Find Herbs/Ore/Treasure dots appear on screen. Minimap buttons are parked in a corner box and restored when off.")
  page.hudSeamlessCheck = S.Check(page, "Seamless mode (no rings/compass)", nil,
    function(on) ns.Set("hudSeamless", on) end,
    "Hides the brass rings, compass letters and centre arrow, leaving only nodes and the route.")
  page.hudLabelsCheck = S.Check(page, "Show node names on HUD", nil,
    function(on) ns.Set("hudLabels", on) end)
  page.hudRouteCheck = S.Check(page, "Show farming route on HUD", nil,
    function(on) ns.Set("hudRoute", on) end)
  page.hudCompassCheck = S.Check(page, "Show compass & range rings", nil,
    function(on) ns.Set("hudCompass", on) end)
  page.hudCombatCheck = S.Check(page, "Hide HUD in combat", nil,
    function(on) ns.Set("hudCombat", on) end)
  S.Stack({ page.hudCheck, page.hudLiveDotsCheck, page.hudSeamlessCheck, page.hudLabelsCheck,
    page.hudRouteCheck, page.hudCompassCheck, page.hudCombatCheck }, 0, -20)

  page.hudNote = S.Help(page, "", COL_W)
  page.hudNote:SetPoint("TOPLEFT", 0, -222)

  page.hudStatus = S.Help(page, "", COL_W)
  page.hudStatus:SetPoint("TOPLEFT", 0, -290)

  S.Divider(page, DIV_X, 0, PAGE_DIV_H)

  S.Header(page, "HUD appearance", COL_RX, 0, COL_RW)
  page.sizeSlider = S.Slider(page, "HUD diameter", COL_RW - 14, 160, 420, 10,
    function(v) return v .. " px" end,
    function(v) if ns.db.hudSize ~= v then ns.Set("hudSize", v) end end)
  page.sizeSlider:SetPoint("TOPLEFT", COL_RX + 6, -46)

  page.rangeSlider = S.Slider(page, "HUD range", COL_RW - 14, 80, 300, 10,
    function(v) return v .. " yd" end,
    function(v) if ns.db.hudRange ~= v then ns.Set("hudRange", v) end end)
  page.rangeSlider:SetPoint("TOPLEFT", COL_RX + 6, -104)

  page.alphaSlider = S.Slider(page, "HUD opacity", COL_RW - 14, 20, 100, 5,
    function(v) return v .. "%" end,
    function(v) if ns.db.hudAlpha ~= v then ns.Set("hudAlpha", v) end end)
  page.alphaSlider:SetPoint("TOPLEFT", COL_RX + 6, -162)

  local toggleHud = S.Button(page, "Toggle Farm HUD", 150, "Farm HUD",
    "Turns the center-screen Farm HUD on or off. Also /glabels hud or Ctrl-click the minimap button.")
  toggleHud:SetPoint("TOPLEFT", COL_RX, -210)
  toggleHud:SetScript("OnClick", function()
    if ns.ToggleHud then ns.ToggleHud() end
  end)
end

local function SelectTab(i)
  frame.tab = i
  for p, page in ipairs(frame.pages) do page:SetShown(p == i) end
  local def = TABS[i]
  if def.general or def.glow or def.map or def.route or def.hud then
    frame.topHelp:SetText("Every change is saved the moment you click it.")
  elseif def.zone then
    frame.topHelp:SetText("Herbs, ore and fish recorded for the zone (reference only).")
  else
    frame.topHelp:SetText("Untick a node to hide it. Hover any row for skill requirements and AH value.")
  end
  S.SelectTab(frame, i)
  ns.OnSettingsChanged()
end

local function Build()
  frame = S.Window({ name = "GatherLabelsFrame", title = "Gather Labels",
    icon = "Interface\\Icons\\INV_Misc_Flower_02", width = 660, height = 656 })

  if ns.db and type(ns.db.windowPoint) == "table" and type(ns.db.windowPoint[1]) == "string"
      and type(ns.db.windowPoint[2]) == "number" and type(ns.db.windowPoint[3]) == "number" then
    local p = ns.db.windowPoint
    frame:ClearAllPoints()
    frame:SetPoint(p[1], UIParent, p[1], p[2], p[3])
  end
  frame:HookScript("OnDragStop", function(self)
    if not ns.db then return end
    local point, _, _, x, y = self:GetPoint(1)
    if type(point) == "string" and type(x) == "number" and type(y) == "number" then
      ns.db.windowPoint = { point, x, y }
    end
  end)

  frame:SetScript("OnShow", function() SelectTab(frame.tab or 1) end)
  frame:HookScript("OnHide", function()
    if forgetConfirm then forgetConfirm:Hide() end
    if frame.focusRing then frame.focusRing:Hide() end
  end)
  frame.focusRing = S.FocusRing(frame)
  frame.topHelp = S.Help(frame.attic, "", 560)
  frame.topHelp:SetPoint("LEFT", 6, -2)

  frame.pages, frame.lists = {}, {}
  for i, def in ipairs(TABS) do
    local page = CreateFrame("Frame", nil, frame.Inset)
    page:SetPoint("TOPLEFT", 14, -12)
    page:SetPoint("BOTTOMRIGHT", -14, 8)
    page:Hide()
    frame.pages[i] = page
    if def.general then BuildSettingsPage(page)
    elseif def.zone then BuildZonePage(page)
    elseif def.glow then BuildGlowPage(page)
    elseif def.map then BuildMapPage(page)
    elseif def.route then BuildRoutePage(page)
    elseif def.hud then BuildHudPage(page)
    else BuildListPage(page, def) end
  end
  frame.page = frame.pages[1]
  for i, def in ipairs(TABS) do
    if def.glow then frame.glowPage = frame.pages[i]
    elseif def.zone then frame.zonePage = frame.pages[i]; frame.zoneTabIndex = i
    elseif def.map then frame.mapPage = frame.pages[i]; frame.mapTabIndex = i
    elseif def.route then frame.routePage = frame.pages[i]; frame.routeTabIndex = i
    elseif def.hud then frame.hudPage = frame.pages[i]; frame.hudTabIndex = i end
  end

  frame.routeButton = S.Button(frame, "Start farming route", 150, "Farming route",
    "A loop through the saved spots in this zone, drawn on the minimap. The arrow leads you round it.")
  frame.routeButton:SetPoint("BOTTOMRIGHT", -8, 4)
  frame.routeButton:SetScript("OnClick", function()
    if ns.RouteActive() then ns.StopRoute() else ns.StartRoute() end
  end)

  local labels = {}
  for i, def in ipairs(TABS) do labels[i] = def.label end
  S.Tabs(frame, labels, SelectTab)

  frame.padCol = 1
  S.AttachGamepad(frame, {
    onTabStep = function(dir)
      local nextIdx = (((frame.tab or 1) - 1 + dir) % #TABS) + 1
      SelectTab(nextIdx)
      if frame.skinTabs and frame.skinTabs[nextIdx] then
        frame.focusRing:Target(frame.skinTabs[nextIdx])
      end
    end,
    onBack = function()
      if forgetConfirm and forgetConfirm:IsShown() then
        forgetConfirm:Hide()
        return true
      end
    end,
    onVertical = function(dir)
      local def = TABS[frame.tab or 1]
      if def and def[1] and def[2] then
        local activeKey = def[frame.padCol or 1]
        local list = activeKey and frame.lists[activeKey]
        if list and list:IsVisible() then
          list.offset = list.offset + dir * 3
          list:Refresh(ns.CountSpots())
        end
        return
      end
      if frame.zonePage and frame.zonePage:IsVisible() then
        frame.zonePage.herbsBox.offset = frame.zonePage.herbsBox.offset + dir * 2
        frame.zonePage.oresBox.offset = frame.zonePage.oresBox.offset + dir * 2
        frame.zonePage.fishBox.offset = frame.zonePage.fishBox.offset + dir * 3
        frame.zonePage:Refresh()
      end
    end,
    onHorizontal = function(dir)
      local def = TABS[frame.tab or 1]
      if def and def[1] and def[2] then
        frame.padCol = (dir < 0) and 1 or 2
        local list = frame.lists[def[frame.padCol]]
        if list and frame.focusRing then frame.focusRing:Target(list) end
      elseif frame.zonePage and frame.zonePage:IsVisible() and frame.zonePage.StepZone then
        frame.zonePage.StepZone(dir)
      end
    end,
  })
end

local function RefreshSettingsPage(db, page)
  page.enabledCheck:SetChecked(db.enabled)
  page.labelsCheck:SetChecked(db.labels)
  page.shortCheck:SetChecked(db.shortNames)
  -- shortNames also controls World Map & Farm HUD labels, so keep it enabled even if minimap labels are off.
  page.hoverCheck:SetChecked(db.learnHover)
  page.minimapCheck:SetChecked(not db.minimapHidden)
  page.detail:SetShown(ns.ScannerAvailable())
  page.scanCheck:SetChecked(db.scan)
  page.disableScanCheck:SetChecked(db.disableScan)
  local scanOn = not db.disableScan
  S.SetControlEnabled(page.hoverCheck, scanOn)
  S.SetControlEnabled(page.scanCheck, scanOn)
  S.SetControlEnabled(page.detail, scanOn and (db.scan and true or false))
  page.savedCheck:SetChecked(db.showSaved)
  page.ringModeCheck:SetChecked(db.ringMode)
  page.pickedCheck:SetChecked(db.hidePicked)
  page.pickedSlider:Sync(db.pickedMinutes or 10)
  S.SetControlEnabled(page.pickedSlider, db.hidePicked and true or false)
  page.roundCheck:SetChecked(db.roundIcons)
  page.savedSpotsCheck:SetChecked(db.savedSpots ~= false)
  page.hideAboveCheck:SetChecked(db.hideAbove)
  page.hideGreyCheck:SetChecked(db.hideGrey)
  page.markCheck:SetChecked(db.worldMark)
  page.shineCheck:SetChecked(db.autoShine)
  local anySparkle = (db.worldMark or db.autoShine) and true or false
  for _, check in ipairs(page.shineKinds) do
    check:SetChecked(db.shine[check.key])
    S.SetControlEnabled(check, db.autoShine and true or false)
  end
  page.range:Sync(db.shineRange)
  page.animCheck:SetChecked(db.shineAnim)
  S.SetControlEnabled(page.range, anySparkle)
  S.SetControlEnabled(page.animCheck, anySparkle)
  page.slider:Sync(db.iconSize)
  page.detail:Sync(db.scanDetail)
  page.trackerCheck:SetChecked(db.tracker)
  local trkOn = db.tracker and true or false
  page.compactCheck:SetChecked(db.trackerCompact and true or false)
  page.autoPauseCheck:SetChecked(db.trackerAutoPause ~= false)
  page.resetLogoutCheck:SetChecked(db.trackerResetOnLogout ~= false)
  page.chatLootCheck:SetChecked(db.chatLootValue and true or false)
  S.SetControlEnabled(page.compactCheck, trkOn)
  S.SetControlEnabled(page.autoPauseCheck, trkOn)
  S.SetControlEnabled(page.resetLogoutCheck, trkOn)
  -- chatLootValue prints loot value to chat even when the floating tracker panel is hidden.
  local _, total, here = ns.CountSpots()
  page.stats:SetText(string.format("All spots: |cffffffff%d|r\nOn this continent: |cffffffff%d|r", total, here))
  page.shareCheck:SetChecked(db.shareSpots and true or false)
  local received = ns.SyncReceivedCount and ns.SyncReceivedCount() or 0
  page.syncStats:SetText(received > 0
    and string.format("Received %d shared spot%s this session.", received, received == 1 and "" or "s")
    or "Also available via /glabels export and /glabels import.")
end

local function RefreshGlowPage(db, g)
  local glowOn = db.glow and true or false
  local style = db.glowStyle or "halo"
  g.glowCheck:SetChecked(glowOn)
  g.animCheck:SetChecked(db.glowAnim)
  g.flashCheck:SetChecked(db.glowFlash)
  g.sparklesCheck:SetChecked(db.glowSparkles ~= false)
  g.fireCheck:SetChecked(db.glowFire ~= false)
  g.powerCheck:SetChecked(db.glowPowerUp ~= false)
  g.nameCheck:SetChecked(db.glowName)
  g.skillCheck:SetChecked(db.glowSkill ~= false)
  g.valueCheck:SetChecked(db.showValue ~= false)
  g.iconCheck:SetChecked(db.glowHideIcon)
  g.mineCheck:SetChecked(db.glowOnlyMine)
  g.combatCheck:SetChecked(db.glowCombat)
  g.instanceCheck:SetChecked(db.glowInstance)

  -- True contextual disabled states per active glow style.
  -- showValue also controls AH values in Minimap, World Map, Object & Skinning tooltips, so keep it enabled.
  S.SetControlEnabled(g.nameCheck, glowOn)
  S.SetControlEnabled(g.skillCheck, glowOn)
  S.SetControlEnabled(g.iconCheck, glowOn)
  S.SetControlEnabled(g.mineCheck, glowOn)
  S.SetControlEnabled(g.combatCheck, glowOn)
  S.SetControlEnabled(g.instanceCheck, glowOn)
  S.SetControlEnabled(g.animCheck, glowOn and style ~= "icon")
  S.SetControlEnabled(g.flashCheck, glowOn)
  S.SetControlEnabled(g.sparklesCheck, glowOn and style == "beacon")
  S.SetControlEnabled(g.fireCheck, glowOn and style == "aura")
  S.SetControlEnabled(g.powerCheck, glowOn and style == "aura")
  S.SetControlEnabled(g.size, glowOn)
  S.SetControlEnabled(g.height, glowOn)
  S.SetControlEnabled(g.bright, glowOn)
  S.SetControlEnabled(g.reach, glowOn)
  S.SetControlEnabled(g.previewButton, glowOn)

  for _, check in ipairs(g.kinds) do
    check:SetChecked(db.glowKinds[check.key] ~= false)
    S.SetControlEnabled(check, glowOn)
  end
  for _, b in ipairs(g.styles) do
    local on = b.key == style
    S.SetControlEnabled(b, glowOn)
    if on then b:LockHighlight() else b:UnlockHighlight() end
    b.chosen = on
    if glowOn then b:SetAlpha(on and 1 or 0.7) end
    for e = 1, 4 do b.edge[e]:SetShown(on and glowOn) end
    if on then g.chosen:SetText("Chosen: |cffffd100" .. (b:GetText() or "") .. "|r") end
    local text = b.GetFontString and b:GetFontString()
    if text then
      if on and glowOn then text:SetTextColor(1, 0.82, 0) else text:SetTextColor(0.85, 0.85, 0.85) end
    end
  end
  g.size:Sync(db.glowSize)
  g.height:Sync(db.glowHeight)
  g.bright:Sync(db.glowBright)
  g.reach:Sync(db.glowRange)
  local blocked = ns.GlowBlockedBy()
  if not ns.GlowAvailable() then
    g.note:SetText("This version of the game can't pick the object in front of you, so there's no close-up glow here.")
  elseif blocked then
    g.note:SetText("|cffff8040" .. blocked .. " is on, so Gather Labels leaves the glow to it.|r")
  else
    g.note:SetText("While the glow is on, soft-interact CVars are enabled and restored when off or on logout.")
  end
end

local function RefreshMapPage(db, m)
  local mapOn = db.mapEnabled and true or false
  local routeOn = db.routeEnabled ~= false
  local mapRouteOn = (routeOn and db.mapRoute) and true or false
  m.enabledCheck:SetChecked(mapOn)
  m.labelsCheck:SetChecked(db.mapLabels)
  m.ringsCheck:SetChecked(db.mapRings)
  m.routeCheck:SetChecked(db.mapRoute)
  m.routeAlwaysCheck:SetChecked(db.mapRouteAlways)
  m.routeNumbersCheck:SetChecked(db.mapRouteNumbers)
  S.SetControlEnabled(m.labelsCheck, mapOn)
  S.SetControlEnabled(m.ringsCheck, mapOn)
  S.SetControlEnabled(m.iconSize, mapOn)
  S.SetControlEnabled(m.iconAlpha, mapOn)
  S.SetControlEnabled(m.routeCheck, routeOn)
  S.SetControlEnabled(m.routeAlwaysCheck, mapRouteOn)
  S.SetControlEnabled(m.routeNumbersCheck, mapRouteOn)
  S.SetControlEnabled(m.routeWidth, mapRouteOn)
  S.SetControlEnabled(m.routeAlpha, mapRouteOn)
  m.iconSize:Sync(db.mapIconSize)
  m.iconAlpha:Sync(db.mapAlpha)
  m.routeWidth:Sync(db.mapRouteWidth)
  m.routeAlpha:Sync(db.mapRouteAlpha)
  local tracked, routeStops = 0, 0
  if ns.MapZoneStats then tracked, routeStops = ns.MapZoneStats() end
  m.stats:SetText(string.format("Tracked spots in this zone: |cffffffff%d|r\nActive route: |cffffffff%s|r",
    tracked, (not routeOn) and "disabled" or (routeStops > 0 and (routeStops .. " stops") or "off")))
end

local function RefreshRoutePage(db, r)
  local routeOn = db.routeEnabled ~= false
  local active = ns.RouteActive and ns.RouteActive() or false
  r.routeEnabledCheck:SetChecked(routeOn)
  r.routePerZoneCheck:SetChecked(db.routePerZone ~= false)
  r.routeByValueCheck:SetChecked(db.routeByValue and true or false)
  r.routeSkipCavesCheck:SetChecked(db.routeSkipCaves and true or false)
  r.routeAutoAdvanceCheck:SetChecked(db.routeAutoAdvance ~= false)
  r.routeMapPinCheck:SetChecked(db.routeMapPin ~= false)
  r.routeAutoRecalcCheck:SetChecked(db.routeAutoRecalc ~= false)
  r.arrowLockedCheck:SetChecked(db.arrowLocked and true or false)
  S.SetControlEnabled(r.routePerZoneCheck, routeOn)
  S.SetControlEnabled(r.routeByValueCheck, routeOn)
  S.SetControlEnabled(r.routeSkipCavesCheck, routeOn)
  S.SetControlEnabled(r.routeAutoAdvanceCheck, routeOn)
  S.SetControlEnabled(r.routeMapPinCheck, routeOn)
  S.SetControlEnabled(r.routeAutoRecalcCheck, routeOn)
  r.routeRecalcSlider:Sync(db.routeRecalcCount or 5)
  S.SetControlEnabled(r.routeRecalcSlider, routeOn and db.routeAutoRecalc ~= false)
  r.routeArriveSlider:Sync(db.routeArriveRadius or 25)
  S.SetControlEnabled(r.routeArriveSlider, routeOn)
  r.startStopBtn:SetText(active and "Stop farming route" or "Start farming route")
  S.SetControlEnabled(r.startStopBtn, routeOn)
  S.SetControlEnabled(r.reverseBtn, active)
  S.SetControlEnabled(r.skipBtn, active)
  local curRoute = ns.CurrentRoute and ns.CurrentRoute()
  if not routeOn then
    r.status:SetText("Status: |cffaaaaaaDisabled|r")
  elseif active and curRoute and curRoute.stops then
    r.status:SetText(string.format("Status: |cff40e040Active|r (stop %d of %d)", curRoute.index or 1, #curRoute.stops))
  else
    r.status:SetText("Status: |cffaaaaaaStopped|r")
  end
end

local function RefreshHudPage(db, h)
  local hudOn = db.hudEnabled and true or false
  local liveDots = db.hudLiveDots and true or false
  local seamless = db.hudSeamless and true or false
  h.hudCheck:SetChecked(hudOn)
  h.hudLiveDotsCheck:SetChecked(liveDots)
  h.hudSeamlessCheck:SetChecked(seamless)
  h.hudLabelsCheck:SetChecked(db.hudLabels ~= false)
  h.hudRouteCheck:SetChecked(db.hudRoute ~= false)
  h.hudCompassCheck:SetChecked(db.hudCompass ~= false)
  h.hudCombatCheck:SetChecked(db.hudCombat ~= false)
  S.SetControlEnabled(h.hudLiveDotsCheck, hudOn)
  S.SetControlEnabled(h.hudSeamlessCheck, hudOn)
  S.SetControlEnabled(h.hudLabelsCheck, hudOn)
  S.SetControlEnabled(h.hudRouteCheck, hudOn)
  S.SetControlEnabled(h.hudCompassCheck, hudOn and not seamless)
  S.SetControlEnabled(h.hudCombatCheck, hudOn)
  h.sizeSlider:Sync(db.hudSize or 260)
  h.rangeSlider:Sync(db.hudRange or 160)
  h.alphaSlider:Sync(db.hudAlpha or 75)
  S.SetControlEnabled(h.sizeSlider, hudOn)
  S.SetControlEnabled(h.rangeSlider, hudOn and not liveDots)
  S.SetControlEnabled(h.alphaSlider, hudOn)
  if h.hudNote then
    if liveDots and seamless then
      h.hudNote:SetText("Live tracking overlay + Seamless mode: shows Blizzard's live Find Herbs/Ore dots and your ticked nodes/route with no rings, compass, arrow or quest blobs. Range follows minimap zoom.")
    elseif liveDots then
      h.hudNote:SetText("Live tracking overlay: projects Blizzard's live Find Herbs/Ore dots under the HUD (quest blobs suppressed; minimap buttons parked in a corner box). Range follows minimap zoom.")
    elseif seamless then
      h.hudNote:SetText("Seamless mode: no rings, compass or centre arrow, only the node icons and your route floating over the world.")
    else
      h.hudNote:SetText("Shows your saved spots, live scanned dots (WoW Forever) and your farming route. Your minimap stays untouched.")
    end
  end
  if h.hudStatus then
    if not hudOn then
      h.hudStatus:SetText("Status: |cffaaaaaaOff|r")
    else
      local shown, hiddenNear, reason, _, mounted = 0, 0, "off", false, false
      if ns.HudStats then shown, hiddenNear, reason, _, mounted = ns.HudStats() end
      if reason == "combat" then
        h.hudStatus:SetText("|cffffb020Hidden in combat (Hide HUD in combat is on).|r")
      elseif reason == "no_pos" then
        h.hudStatus:SetText("|cffffb020Hidden here: game hides world position in dungeons/instances.|r")
      elseif mounted then
        local radius = math.floor(((ns.MinimapRadius and ns.MinimapRadius()) or (db.hudRange or 160)) + 0.5)
        local extra = ""
        if shown > 0 then
          extra = string.format(" + %d saved node%s", shown, shown == 1 and "" or "s")
        elseif hiddenNear > 0 then
          extra = string.format(" (%d saved spot%s unticked)", hiddenNear, hiddenNear == 1 and "" or "s")
        end
        local facingTag = (reason == "no_facing") and ", North-up" or ""
        h.hudStatus:SetText(string.format("|cff40e040Live tracking overlay active|r (Minimap mounted, %d yd%s)%s.",
          radius, facingTag, extra))
      elseif shown > 0 then
        if reason == "no_facing" then
          h.hudStatus:SetText(string.format("Visible (North-up, client hides facing): |cff40e040%d node%s in range|r.",
            shown, shown == 1 and "" or "s"))
        else
          h.hudStatus:SetText(string.format("Visible on HUD: |cff40e040%d node%s in range|r.",
            shown, shown == 1 and "" or "s"))
        end
      elseif hiddenNear > 0 then
        if seamless then
          h.hudStatus:SetText(string.format("|cffffb020HUD is blank: Seamless mode hides rings/compass, and %d spot%s in range %s unticked in Herbs & Ore / Fish & Chests.|r",
            hiddenNear, hiddenNear == 1 and "" or "s", hiddenNear == 1 and "is" or "are"))
        else
          h.hudStatus:SetText(string.format("|cffffb020Rings shown, 0 nodes: %d spot%s in range %s unticked in Herbs & Ore / Fish & Chests.|r",
            hiddenNear, hiddenNear == 1 and "" or "s", hiddenNear == 1 and "is" or "are"))
        end
      elseif seamless then
        h.hudStatus:SetText("|cffffb020HUD is blank: Seamless mode hides rings/compass and 0 spots are in range.|r")
      elseif reason == "no_facing" then
        h.hudStatus:SetText("Rings & compass shown (North-up: client hides facing); 0 ticked spots in range.")
      else
        h.hudStatus:SetText("Rings & compass shown; 0 ticked spots in range.")
      end
    end
  end
end

function ns.OnSettingsChanged()
  if not frame or not frame:IsShown() then return end
  local db = ns.db
  local tab = frame.tab or 1
  local def = TABS[tab]
  if def and def.general then
    RefreshSettingsPage(db, frame.page)
  elseif def and def.zone then
    if frame.zonePage then frame.zonePage:Refresh() end
  elseif def and def.glow then
    if frame.glowPage then RefreshGlowPage(db, frame.glowPage) end
  elseif def and def.map then
    if frame.mapPage then RefreshMapPage(db, frame.mapPage) end
  elseif def and def.route then
    if frame.routePage then RefreshRoutePage(db, frame.routePage) end
  elseif def and def.hud then
    if frame.hudPage then RefreshHudPage(db, frame.hudPage) end
  elseif def then
    local counts = ns.CountSpots()
    for col = 1, 2 do
      local list = frame.lists[def[col]]
      if list then list:Refresh(counts) end
    end
  end
  if frame.footer then
    if C_GamePad and C_GamePad.IsEnabled and C_GamePad.IsEnabled() then
      frame.footer:SetText("v" .. S.Version() .. "  \194\183  LB/RB Tabs  \194\183  B Close")
    else
      frame.footer:SetText("Version " .. S.Version() .. "  \194\183  by SlimyTaco")
    end
  end
  local routeEnabled = db.routeEnabled ~= false
  frame.routeButton:SetShown(routeEnabled)
  frame.routeButton:SetText(ns.RouteActive() and "Stop farming route" or "Start farming route")
end

function ns.ToggleSettings()
  if not frame then Build() end
  frame:SetShown(not frame:IsShown())
end

function ns.ShowZoneTab()
  if not frame then Build() end
  selectedZoneMapID = nil
  frame:Show()
  if frame.zoneTabIndex then SelectTab(frame.zoneTabIndex) end
end

function ns.ShowMapTab()
  if not frame then Build() end
  frame:Show()
  if frame.mapTabIndex then SelectTab(frame.mapTabIndex) end
end

function ns.ShowRouteTab()
  if not frame then Build() end
  frame:Show()
  if frame.routeTabIndex then SelectTab(frame.routeTabIndex) end
end

local zoneEvents = CreateFrame("Frame")
zoneEvents:RegisterEvent("ZONE_CHANGED_NEW_AREA")
zoneEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
zoneEvents:SetScript("OnEvent", function()
  selectedZoneMapID = nil
  zoneLookupMapID = nil
  if frame and frame:IsShown() then ns.OnSettingsChanged() end
end)
