local _, ns = ...
local S = ns.Skin

-- Settings window: a Settings tab and one tab per pair of node lists.
-- Every change is saved the moment you click it.
local frame

-- Scrollable list of node names, each with a tick, its icon and how many
-- spots are saved for it.
local ROWS, ROW_HEIGHT = 18, 24

-- Shared alternating row stripe helper (used by NodeList and ZoneScrollList).
local function AddRowStripe(box, i, rowH)
  if i % 2 == 0 then
    local stripe = box:CreateTexture(nil, "BACKGROUND", nil, 1)
    stripe:SetPoint("TOPLEFT", 4, -4 - (i - 1) * rowH)
    stripe:SetPoint("BOTTOMRIGHT", box, "TOPRIGHT", -4, -4 - i * rowH)
    stripe:SetColorTexture(1, 1, 1, 0.03)
  end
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
    row.count = S.Help(row, "")
    row.count:SetPoint("RIGHT", box, "RIGHT", -10, 0)
    row.count:SetPoint("TOP", row, "TOP", 0, -6)
    row:SetHitRectInsets(0, -(width - 40), 0, 0) -- the whole line is clickable
    row:SetScript("OnClick", function(self)
      local on = self:GetChecked() and true or false
      S.Sound(on and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
      ns.SetNameShown(self.name, on)
    end)
    box.rows[i] = row
  end
  box.position = S.Help(box, "")
  box.position:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", -2, -3)

  function box:Refresh(counts)
    local allNames = ns.NamesFor(category)
    local q = self.page and self.page.searchQuery or ""
    q = ns.Trim(q:lower())
    local names
    if q == "" then
      names = allNames
    else
      names = self.filtered
      local nf = 0
      for i = 1, #allNames do
        local name = allNames[i]
        local short = (ns.SHORT and ns.SHORT[name]) or (ns.ShortName and ns.ShortName(name))
        if name:lower():find(q, 1, true) or (short and short:lower():find(q, 1, true)) then
          nf = nf + 1
          names[nf] = name
        end
      end
      for i = nf + 1, #names do names[i] = nil end
    end
    local maxOffset = math.max(0, #names - ROWS)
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
        -- Skill it needs, coloured against yours.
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
    local posTxt = ""
    if #names > ROWS then
      posTxt = string.format("%d-%d of %d, scroll for more", self.offset + 1,
        math.min(self.offset + ROWS, #names), #names)
    end
    if self._posTxt ~= posTxt then
      self._posTxt = posTxt
      self.position:SetText(posTxt)
    end
  end

  box:EnableMouseWheel(true)
  box:SetScript("OnMouseWheel", function(self, delta)
    self.offset = self.offset - delta * (IsShiftKeyDown() and ROWS or 3)
    local counts = ns.CountSpots()
    self:Refresh(counts)
  end)
  return box
end

local forgetConfirm
local function ShowForgetConfirm()
  if not forgetConfirm then
    local box = S.Dialog("GatherLabelsForgetConfirm", 340, 118, nil, { offsetY = 40 })
    local msg = S.Label(box, "Forget every saved herb and ore spot, for all your characters?", "GameFontHighlight")
    msg:SetPoint("TOPLEFT", 16, -16)
    msg:SetPoint("TOPRIGHT", -16, -16)
    msg:SetJustifyH("CENTER")
    msg:SetWordWrap(true)
    local yes = S.Button(box, YES or "Yes", 90)
    yes:SetPoint("BOTTOMRIGHT", box, "BOTTOM", -6, 14)
    yes:SetScript("OnClick", function()
      box:Hide()
      ns.ForgetAll()
    end)
    local no = S.Button(box, NO or "No", 90)
    no:SetPoint("BOTTOMLEFT", box, "BOTTOM", 6, 14)
    no:SetScript("OnClick", function() box:Hide() end)
    forgetConfirm = box
  end
  forgetConfirm:Show()
end

local TABS = {
  { label = "Settings" },
  { label = "Herbs & Ore", "herb", "ore" },
  { label = "Fish & Chests", "fish", "treasure" },
  { label = "Zone", zone = true },
  { label = "Glow", glow = true },
  { label = "Map", map = true },
  { label = "HUD", hud = true },
}

local function BuildSettingsPage(page)
  local W = 280
  S.Header(page, "On the minimap", 0, 0, W)
  page.enabledCheck = S.Check(page, "Show herb and ore icons", nil,
    function(on) ns.Set("enabled", on) end, "Puts each node's own icon on the minimap instead of the yellow dot.")
  page.labelsCheck = S.Check(page, "Show names next to the icons", nil,
    function(on) ns.Set("labels", on) end)
  page.shortCheck = S.Check(page, "Short names (PB = Peacebloom)", nil,
    function(on) ns.Set("shortNames", on) end,
    "Labels show short names like PB (Peacebloom), SL (Silverleaf), Cu (Copper Vein) or Mith (Mithril Deposit). Hovering an icon still shows the full name.")
  page.hoverCheck = S.Check(page, "Learn a spot when I hover its dot", nil,
    function(on) ns.Set("learnHover", on) end, "Hovering a yellow dot on the minimap saves that spot for good.")
  -- WoW Forever only (Scan.lua).
  page.scanCheck = S.Check(page, "Read the dots by themselves", nil,
    function(on) ns.Set("scan", on) end, "Names every dot straight off the minimap, no hovering needed. WoW Forever only.")
  page.disableScanCheck = S.Check(page, "Disable all scanning", nil,
    function(on) ns.Set("disableScan", on) end,
    "Completely turns off minimap dot scanning and hover tooltip scanning (zero background scanning). Close-up glow, session tracker and already saved spots still work.")
  page.savedCheck = S.Check(page, "Also show saved spots with no dot", nil,
    function(on) ns.Set("showSaved", on) end, "Spots you've found before show faded while nothing has spawned there.")
  page.ringModeCheck = S.Check(page, "Hollow rings for saved spots", nil,
    function(on) ns.Set("ringMode", on) end, "Draws hollow rings instead of filled icons on saved spots, so the game's yellow dot shows inside the ring when the node is really there. On by default on WoW Forever.")
  page.savedSpotsCheck = S.Check(page, "Use saved spots", nil,
    function(on) ns.Set("savedSpots", on) end,
    "Off: no spots are saved and none are shown (minimap, world map, HUD, routes, sparkle). "
    .. "Spots you already saved are kept, not deleted; tick it again to bring them back. Forget all spots deletes them.")
  page.roundCheck = S.Check(page, "Round icons", nil,
    function(on) ns.Set("roundIcons", on) end, "Node icons are round instead of square, on the minimap, world map and HUD.")
  page.pickedCheck = S.Check(page, "Hide nodes I just picked", nil,
    function(on) ns.Set("hidePicked", on) end,
    "After you gather a herb, vein or chest, its icon hides (minimap, map, HUD, route) for a while, "
    .. "or until the minimap shows a node there again. /glabels picked 15 sets the minutes (2 to 60).")
  page.hideAboveCheck = S.Check(page, "Hide red nodes (skill too low)", nil,
    function(on) ns.Set("hideAbove", on) end,
    "Hides herbs and ore on the minimap that require a higher gathering skill than you have.")
  page.hideGreyCheck = S.Check(page, "Hide grey nodes (no skill-ups)", nil,
    function(on) ns.Set("hideGrey", on) end,
    "Hides herbs and ore on the minimap that no longer give gathering skill points.")
  page.minimapCheck = S.Check(page, "Show minimap button", nil,
    function(on) ns.SetMinimapShown(on) end)
  -- Stack the ticks this game uses, with no gaps for the ones it hides:
  -- reading the minimap is WoW Forever only, skill levels aren't on Retail.
  local scanner = ns.ScannerAvailable()
  page.scanCheck:SetShown(scanner)
  page.savedCheck:SetShown(scanner)
  page.hideAboveCheck:SetShown(ns.SkillApplies())
  page.hideGreyCheck:SetShown(ns.SkillApplies())
  local y = S.Stack({ page.enabledCheck, page.labelsCheck, page.shortCheck, page.hoverCheck, page.scanCheck,
    page.disableScanCheck, page.savedCheck, page.savedSpotsCheck, page.ringModeCheck, page.roundCheck, page.pickedCheck, page.hideAboveCheck, page.hideGreyCheck, page.minimapCheck }, 0, -20)

  y = y - 6
  S.Header(page, "While gathering", 0, y, W)
  page.trackerCheck = S.Check(page, "Show the session tracker", nil,
    function(on) ns.Set("tracker", on) end, "A small panel with time, nodes, loot and what it's worth.")
  page.markCheck = S.Check(page, "Sparkle the node the arrow points to", nil,
    function(on) ns.Set("worldMark", on) end, "Click an icon on the minimap for an arrow; the node sparkles in the world.")
  page.shineCheck = S.Check(page, "Sparkle the nearest node by itself", "Also Shift-click the minimap button",
    function(on) ns.Set("autoShine", on) end)
  y = S.Stack({ page.trackerCheck, page.markCheck, page.shineCheck }, 0, y - 20)
  -- Which kinds sparkle by themselves.
  page.shineKinds = {}
  for i, c in ipairs(ns.CATEGORIES) do
    local key = c.key
    local check = S.Check(page, c.label, nil, function(on)
      ns.db.shine[key] = on
      if ns.ShineChanged then ns.ShineChanged() end
    end)
    check:SetPoint("TOPLEFT", 26 + ((i - 1) % 2) * 120, y - math.floor((i - 1) / 2) * 24)
    check.key = key
    page.shineKinds[i] = check
  end

  S.Divider(page, W + 18, 0, 490)

  -- Right column: look, saved spots (stacked so hidden Scan detail leaves no gap on Retail).
  local x, RW = W + 36, 250
  S.Header(page, "Look", x, 0, RW)
  page.slider = S.Slider(page, "Icon size", RW - 12, 10, 24, 1,
    function(v) return tostring(v) end,
    function(v) if ns.db.iconSize ~= v then ns.Set("iconSize", v) end end)
  local DETAIL_NAMES = { "Lightest", "Normal", "Most exact" }
  page.detail = S.Slider(page, "Scan detail", RW - 12, 1, 3, 1,
    function(v) return DETAIL_NAMES[v] or "" end,
    function(v) if ns.db.scanDetail ~= v then ns.Set("scanDetail", v) end end)
  S.Tip(page.detail, "Scan detail", "Lightest is easiest on the game. Most exact catches dots right at the minimap's edge.")
  page.detail:SetShown(ns.ScannerAvailable())

  -- 1.8.0: the sparkle only shows near the node (same as Quest Glint).
  page.range = S.Slider(page, "Sparkle only closer than", RW - 12, 20, 150, 5,
    function(v) return v .. " yd" end,
    function(v) if ns.db.shineRange ~= v then ns.Set("shineRange", v) end end)
  S.Tip(page.range, "Sparkle only closer than", "The star over a node shows once you're this close. Farther away, the arrow still points the way.")
  page.animCheck = S.Check(page, "Sparkle moves", nil,
    function(on) ns.Set("shineAnim", on) end, "The star twinkles and a faint ring ripples out. Off: a still star.")
  page.slider.height = 54
  page.detail.height = 54
  page.range.height = 48
  local ry = S.Stack({ page.slider, page.detail, page.range, page.animCheck }, x + 6, -42)
  page.animCheck:ClearAllPoints()
  page.animCheck:SetPoint("TOPLEFT", x, ry + 26)
  ry = ry - 6

  page.spotsHeader = S.Header(page, "Saved spots", x, ry, RW)
  page.stats = S.Label(page, "", "GameFontHighlight")
  page.stats:SetPoint("TOPLEFT", x, ry - 20)
  page.stats:SetSpacing(3)
  local hint = S.Help(page, ns.ScannerAvailable()
    and "Turn on Find Herbs, Find Minerals, Find Fish or Find Treasure. Click an icon on the minimap for an arrow to it."
    or "Hover each dot on the minimap once, or gather the node, and its icon "
    .. "stays there for good. Click an icon for an arrow to it.", RW)
  hint:SetPoint("TOPLEFT", x, ry - 50)
  local forget = S.Button(page, "Forget all spots", 124, "Forget all spots",
    "Wipes every saved spot, for all your characters. Asks first.")
  forget:SetPoint("TOPLEFT", x, ry - 92)
  forget:SetScript("OnClick", ShowForgetConfirm)
  page.forgetButton = forget
  local syncBtn = S.Button(page, "Import / Export", 120, "Import / Export",
    "Copy or paste a compact GL1 string to back up or share saved spots. Also /glabels export and /glabels import.")
  syncBtn:SetPoint("LEFT", forget, "RIGHT", 6, 0)
  syncBtn:SetScript("OnClick", function()
    if ns.ShowSyncDialog then ns.ShowSyncDialog("export") end
  end)
  page.shareCheck = S.Check(page, "Share new spots with guild & party", nil,
    function(on) ns.Set("shareSpots", on) end,
    "Quietly exchanges newly discovered spot locations with guildmates and party members who also use Gather Labels. Off by default.")
  page.shareCheck:SetPoint("TOPLEFT", x, ry - 118)
  page.syncStats = S.Help(page, "", RW)
  page.syncStats:SetPoint("TOPLEFT", x + 26, ry - 140)

  local ty = ry - 160
  S.Header(page, "Session tracker", x, ty, RW)
  page.compactCheck = S.Check(page, "Compact 1-line bar", nil,
    function(on) ns.Set("trackerCompact", on) end,
    "Shrinks the session tracker to a single line showing hourly rate and gold/h. Hover for per-zone stats.")
  page.autoPauseCheck = S.Check(page, "Auto-pause when AFK or idle", nil,
    function(on) ns.Set("trackerAutoPause", on) end,
    "Pauses the session clock automatically when AFK or after 5 minutes without gathering, resuming on your next node.")
  page.resetLogoutCheck = S.Check(page, "Reset session on logout", nil,
    function(on) ns.Set("trackerResetOnLogout", on) end,
    "Starts a fresh gathering session each time you log in (keeps your current session across /reload).")
  page.chatLootCheck = S.Check(page, "Print loot value in chat", nil,
    function(on) ns.Set("chatLootValue", on) end,
    "Prints the total Auction House / vendor value of gathered loot and your running session total in chat after each node.")
  S.Stack({ page.compactCheck, page.autoPauseCheck, page.resetLogoutCheck, page.chatLootCheck }, x, ty - 20)
end

-- 1.9.0: the close-up glow (Glow.lua).
local function BuildGlowPage(page)
  local W = 280
  S.Header(page, "Close-up glow", 0, 0, W)
  page.glowCheck = S.Check(page, "Light up the node in front of me", "Herbs, ore, skinning, chests & bobber",
    function(on) ns.Set("glow", on) end,
    "Dim while it's out of reach, a flash when you can gather it, grey when you can't.")
  page.animCheck = S.Check(page, "Glow moves", nil,
    function(on) ns.Set("glowAnim", on) end, "Off: a still light.")
  page.flashCheck = S.Check(page, "Flash when I can gather it", nil,
    function(on) ns.Set("glowFlash", on) end, "A quick burst of light the moment it comes into reach.")
  page.sparklesCheck = S.Check(page, "Beacon sparkles", nil,
    function(on) ns.Set("glowSparkles", on) end, "Little stars twinkle all the way up the Beacon's column of light.")
  page.fireCheck = S.Check(page, "Living flames", nil,
    function(on) ns.Set("glowFire", on) end, "The Power aura burns like real fire, with embers. Off: the older flickering aura.")
  -- Same row as Living flames (both are Power aura settings).
  page.powerCheck = S.Check(page, "Power-up burst", nil,
    function(on) ns.Set("glowPowerUp", on) end, "The Power aura bursts up with a shockwave and a flash when a node comes into view, then keeps surging with crackling energy.")
  page.powerCheck:SetPoint("TOPLEFT", page.fireCheck, "TOPLEFT", 140, 0)
  page.nameCheck = S.Check(page, "Show its name under the glow", nil,
    function(on) ns.Set("glowName", on) end, "In the game's skill colour. Grey nodes also say the skill they need.")
  page.skillCheck = S.Check(page, "Show skill", nil,
    function(on) ns.Set("glowSkill", on) end,
    "Shows the required gathering skill (Herbalism, Mining, Skinning, Fishing or Lockpicking) under the glow or icon, coloured by difficulty.")
  page.valueCheck = S.Check(page, "Show AH value", nil,
    function(on) ns.Set("showValue", on) end,
    "Shows Auction House value from Goldwright, AuctionMaster, Auctionator or TSM under the node and in minimap / world map tooltips.")
  page.iconCheck = S.Check(page, "Hide the game's small icon on it", nil,
    function(on) ns.Set("glowHideIcon", on) end, "The game floats a little pickaxe or hand over the node. Off: it shows inside the glow.")
  page.mineCheck = S.Check(page, "Only professions I have", nil,
    function(on) ns.Set("glowOnlyMine", on) end, "Herbs need Herbalism, veins need Mining, and corpses need Skinning, or they don't glow at all.")
  page.combatCheck = S.Check(page, "Hide in combat", nil,
    function(on) ns.Set("glowCombat", on) end)
  page.instanceCheck = S.Check(page, "Hide in dungeons and raids", nil,
    function(on) ns.Set("glowInstance", on) end)
  local y = S.Stack({ page.glowCheck, page.animCheck, page.flashCheck, page.sparklesCheck, page.fireCheck, page.nameCheck, page.skillCheck, page.iconCheck,
    page.mineCheck, page.combatCheck, page.instanceCheck }, 0, -20)
  page.valueCheck:SetPoint("TOPLEFT", page.skillCheck, "TOPLEFT", 140, 0)

  y = y - 10
  S.Header(page, "What glows", 0, y, W)
  page.kinds = {}
  for i, k in ipairs(ns.GLOW_KINDS) do
    local key, c = k.key, k.color
    local hex = string.format("%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255)
    local check = S.Check(page, "|cff" .. hex .. k.label .. "|r", nil, function(on)
      ns.db.glowKinds[key] = on
      ns.Set("glowKinds", ns.db.glowKinds)
    end)
    check:SetPoint("TOPLEFT", 6 + ((i - 1) % 2) * 135, y - 20 - math.floor((i - 1) / 2) * 24)
    check.key = key
    page.kinds[i] = check
  end
  page.note = S.Help(page, "", W)
  page.note:SetPoint("TOPLEFT", 0, y - 106)

  S.Divider(page, W + 18, 0, 490)

  local x, RW = W + 36, 250
  S.Header(page, "Style", x, 0, RW)
  page.styles = {}
  for i, st in ipairs(ns.GLOW_STYLES) do
    local key = st.key
    local b = S.Button(page, st.label, 120, st.label, st.tip .. " Click to see it.")
    b:SetPoint("TOPLEFT", x + ((i - 1) % 2) * 126, -24 - math.floor((i - 1) / 2) * 26)
    b:SetScript("OnClick", function()
      ns.Set("glowStyle", key)
      ns.GlowPreview(page.previewKind)
    end)
    b.key = key
    -- 1px gold edge, shown on the chosen style (reuses S.Trim).
    b.edge = S.Trim(b, 1, "OVERLAY", S.GOLD)
    b:HookScript("OnEnter", function(self) self:SetAlpha(1) end)
    b:HookScript("OnLeave", function(self) self:SetAlpha(self.chosen and 1 or 0.7) end)
    page.styles[i] = b
  end

  local styleRows = math.ceil(#ns.GLOW_STYLES / 2)
  page.chosen = S.Help(page, "", RW)
  page.chosen:SetPoint("TOPLEFT", x + 2, -24 - styleRows * 26 - 2)
  local sy = -24 - styleRows * 26 - 48

  page.size = S.Slider(page, "Size", RW - 12, 50, 200, 10,
    function(v) return v .. "%" end,
    function(v) if ns.db.glowSize ~= v then ns.Set("glowSize", v) end end)
  page.size:SetPoint("TOPLEFT", x + 6, sy)
  page.height = S.Slider(page, "Height", RW - 12, -80, 60, 5,
    function(v) return (v > 0 and "+" or "") .. v end,
    function(v) if ns.db.glowHeight ~= v then ns.Set("glowHeight", v) end end)
  page.height:SetPoint("TOPLEFT", x + 6, sy - 56)
  S.Tip(page.height, "Height", "Moves the light down onto the ground (minus) or up (plus) from where the game marks the node.")
  page.bright = S.Slider(page, "Brightness", RW - 12, 20, 100, 5,
    function(v) return v .. "%" end,
    function(v) if ns.db.glowBright ~= v then ns.Set("glowBright", v) end end)
  page.bright:SetPoint("TOPLEFT", x + 6, sy - 112)
  page.reach = S.Slider(page, "Starts to glow from", RW - 12, 5, 15, 1,
    function(v) return v .. " yd" end,
    function(v) if ns.db.glowRange ~= v then ns.Set("glowRange", v) end end)
  page.reach:SetPoint("TOPLEFT", x + 6, sy - 168)
  S.Tip(page.reach, "Starts to glow from", "How far away a node lights up (dimly, until you're close enough to gather it). The game allows up to 15 yards.")

  local KINDS = { "herb", "ore", "skin", "treasure", "fish", "bobber" }
  page.previewKind = "herb"
  local preview = S.Button(page, "Preview", 120, "Preview",
    "Shows the glow in the middle of your screen: out of reach, in reach, then grey. Each click shows the next colour.")
  preview:SetPoint("TOPLEFT", x, sy - 216)
  preview:SetScript("OnClick", function()
    ns.GlowPreview(page.previewKind)
    for i, k in ipairs(KINDS) do
      if k == page.previewKind then
        page.previewKind = KINDS[i % #KINDS + 1]
        break
      end
    end
  end)
end

local function BuildListPage(page, def)
  local width = 284
  local totalW = width * 2 + 18
  local cats = { def[1], def[2] }
  page.searchQuery = ""
  page.search = S.SearchInput(page, 210, "Filter nodes...", function(text)
    page.searchQuery = text or ""
    local counts = ns.CountSpots()
    for _, key in ipairs(cats) do
      local list = frame.lists[key]
      if list then
        list.offset = 0
        if list:IsVisible() then list:Refresh(counts) end
      end
    end
  end)
  page.search:SetPoint("TOPLEFT", 6, -2)

  local valuable = S.Button(page, "Valuable", 78, "Valuable preset",
    "Ticks the highest-value nodes in this tab based on Auction House / vendor prices.")
  valuable:SetPoint("TOPLEFT", totalW - 78, 0)
  valuable:SetScript("OnClick", function() ns.ApplyPreset(cats, "valuable") end)

  if def[1] == "herb" and ns.SkillApplies() then
    local skillups = S.Button(page, "Skill-ups", 78, "Skill-ups preset",
      "Ticks only herbs and ore that currently give gathering skill points (orange, yellow, green).")
    skillups:SetPoint("RIGHT", valuable, "LEFT", -4, 0)
    skillups:SetScript("OnClick", function() ns.ApplyPreset(cats, "skillups") end)

    local myProfs = S.Button(page, "My Profs", 78, "My Professions preset",
      "Ticks only the gathering profession(s) this character knows (Herbalism / Mining).")
    myProfs:SetPoint("RIGHT", skillups, "LEFT", -4, 0)
    myProfs:SetScript("OnClick", function() ns.ApplyPreset(cats, "profs") end)
  end

  for col = 1, 2 do
    local key = def[col]
    local label
    for _, c in ipairs(ns.CATEGORIES) do if c.key == key then label = c.label end end
    local x = (col - 1) * (width + 18)
    -- full-width band; None / All sit inside it at the right end
    local head = S.Header(page, label, x + 6, -36, width - 6)
    local none = S.Button(page, "None", 56)
    none:SetHeight(16)
    none:SetPoint("RIGHT", head.rule, "RIGHT", -4, 0)
    none:SetScript("OnClick", function() ns.SetCategoryShown(key, false) end)
    local all = S.Button(page, "All", 56)
    all:SetHeight(16)
    all:SetPoint("RIGHT", none, "LEFT", -4, 0)
    all:SetScript("OnClick", function() ns.SetCategoryShown(key, true) end)
    local list = NodeList(page, key, width)
    list:SetPoint("TOPLEFT", x, -60)
    list.page = page
    frame.lists[key] = list
  end
end

-- World Map overlay settings (Map.lua). All map display toggles default to off.
local function BuildMapPage(page)
  local W = 280
  S.Header(page, "World map", 0, 0, W)
  page.enabledCheck = S.Check(page, "Show tracked nodes on the world map", nil,
    function(on) ns.Set("mapEnabled", on) end,
    "Draws saved spots on the World Map using the nodes ticked in Herbs and Ore, Fishing and Treasure, and your skill filters in Settings.")
  page.labelsCheck = S.Check(page, "Show names next to map icons", nil,
    function(on) ns.Set("mapLabels", on) end,
    "Puts the node's name next to each icon on the World Map. Hovering an icon always shows its full tooltip.")
  page.ringsCheck = S.Check(page, "Hollow rings on the world map", nil,
    function(on) ns.Set("mapRings", on) end,
    "Draws hollow coloured rings instead of filled icons on the World Map.")
  local y = S.Stack({ page.enabledCheck, page.labelsCheck, page.ringsCheck }, 0, -20)

  y = y - 8
  S.Header(page, "Gathering path on map", 0, y, W)
  page.routeCheck = S.Check(page, "Show gathering route on the world map", nil,
    function(on) ns.Set("mapRoute", on) end,
    "Draws the active farming route loop on the World Map, highlighting the leg you are currently following.")
  page.routeAlwaysCheck = S.Check(page, "Preview route when stopped", nil,
    function(on) ns.Set("mapRouteAlways", on) end,
    "Computes and previews the shortest gathering loop for any zone you open on the World Map, even when no farming route is running.")
  page.routeNumbersCheck = S.Check(page, "Show stop numbers on the route", nil,
    function(on) ns.Set("mapRouteNumbers", on) end,
    "Shows numbered badges (1, 2, 3...) along the gathering path on the World Map.")
  y = S.Stack({ page.routeCheck, page.routeAlwaysCheck, page.routeNumbersCheck }, 0, y - 20)

  y = y - 8
  S.Header(page, "Farming route", 0, y, W)
  page.routeEnabledCheck = S.Check(page, "Enable farming route", nil,
    function(on) ns.Set("routeEnabled", on) end,
    "Enables or disables the farming route feature. When off, any active route stops and the bottom-bar Start farming route button is hidden.")
  page.routePerZoneCheck = S.Check(page, "Show farming route per zone", nil,
    function(on) ns.Set("routePerZone", on) end,
    "Keeps active and previewed farming routes strictly inside the current zone so spots from neighboring zones are excluded.")
  page.routeByValueCheck = S.Check(page, "Prioritize by Auction House value", nil,
    function(on) ns.Set("routeByValue", on) end,
    "Weights farming routes toward higher-value herbs, ores and pools using Goldwright / AuctionMaster / Auctionator / TSM / vendor prices.")
  page.routeSkipCavesCheck = S.Check(page, "Skip cave spots in routes", nil,
    function(on) ns.Set("routeSkipCaves", on) end,
    "Omits spots flagged as inside caves or buildings when building a farming route.")
  page.routeAutoAdvanceCheck = S.Check(page, "Auto-advance past skipped stops", nil,
    function(on) ns.Set("routeAutoAdvance", on) end,
    "Automatically moves to the next stop when you gather nearby, ride past an empty spot, or jump ahead to a later stop on the route (no Shift-click needed).")
  page.routeMapPinCheck = S.Check(page, "Map pin follows active route", nil,
    function(on) ns.Set("routeMapPin", on) end,
    "Keeps Blizzard's Map Pin on the current route stop at any distance in the zone, automatically advancing to the next stop and unmarking when the route stops.")
  page.routeAutoRecalcCheck = S.Check(page, "Auto-recalculate on new spots", nil,
    function(on) ns.Set("routeAutoRecalc", on) end,
    "Automatically rebuilds an active farming route after you discover new spots in the current zone.")
  y = S.Stack({ page.routeEnabledCheck, page.routePerZoneCheck, page.routeByValueCheck,
    page.routeSkipCavesCheck, page.routeAutoAdvanceCheck, page.routeMapPinCheck,
    page.routeAutoRecalcCheck }, 0, y - 20)
  page.routeRecalcSlider = S.Slider(page, "New spots before recalc", W - 16, 1, 20, 1,
    function(v) return v == 1 and "1 spot" or (v .. " spots") end,
    function(v) if ns.db.routeRecalcCount ~= v then ns.Set("routeRecalcCount", v) end end)
  page.routeRecalcSlider:SetPoint("TOPLEFT", 6, y - 22)
  S.Tip(page.routeRecalcSlider, "New spots before recalc",
    "How many newly discovered spots in the current zone trigger an automatic route recalculation.")

  S.Divider(page, W + 18, 0, 490)

  local x, RW = W + 36, 250
  S.Header(page, "Map appearance", x, 0, RW)
  page.iconSize = S.Slider(page, "Map icon size", RW - 12, 10, 24, 1,
    function(v) return tostring(v) end,
    function(v) if ns.db.mapIconSize ~= v then ns.Set("mapIconSize", v) end end)
  page.iconSize:SetPoint("TOPLEFT", x + 6, -42)

  page.iconAlpha = S.Slider(page, "Map icon opacity", RW - 12, 30, 100, 5,
    function(v) return v .. "%" end,
    function(v) if ns.db.mapAlpha ~= v then ns.Set("mapAlpha", v) end end)
  page.iconAlpha:SetPoint("TOPLEFT", x + 6, -96)

  page.routeWidth = S.Slider(page, "Route line thickness", RW - 12, 1, 5, 1,
    function(v) return v .. " px" end,
    function(v) if ns.db.mapRouteWidth ~= v then ns.Set("mapRouteWidth", v) end end)
  page.routeWidth:SetPoint("TOPLEFT", x + 6, -150)

  page.routeAlpha = S.Slider(page, "Route line opacity", RW - 12, 20, 100, 5,
    function(v) return v .. "%" end,
    function(v) if ns.db.mapRouteAlpha ~= v then ns.Set("mapRouteAlpha", v) end end)
  page.routeAlpha:SetPoint("TOPLEFT", x + 6, -204)

  page.routeArriveSlider = S.Slider(page, "Stop arrival radius", RW - 12, 10, 60, 5,
    function(v) return v .. " yd" end,
    function(v) if ns.db.routeArriveRadius ~= v then ns.Set("routeArriveRadius", v) end end)
  page.routeArriveSlider:SetPoint("TOPLEFT", x + 6, -258)
  S.Tip(page.routeArriveSlider, "Stop arrival radius",
    "How close you need to get to a farming route stop before it automatically advances to the next stop.")

  local openMap = S.Button(page, "Open World Map", 140, "World Map",
    "Opens or closes the World Map so you can check how your pins and route look. In Gamepad Mode, use your controller's Map button to avoid UI taint.")
  openMap:SetPoint("TOPLEFT", x, -304)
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
    "Gold path: active farming route (brightest leg is next). Cyan path: route preview when no route is running.", RW)
  legend:SetPoint("TOPLEFT", x, -334)

  S.Header(page, "Tracked nodes", x, -374, RW)
  page.stats = S.Label(page, "", "GameFontHighlight")
  page.stats:SetPoint("TOPLEFT", x, -396)
  page.stats:SetSpacing(3)
  page.filterNote = S.Help(page,
    "Which nodes appear on the World Map comes straight from your checkboxes in Herbs and Ore, Fishing and Treasure, and the red/grey skill filters in Settings. Click a pin on the map to point the arrow at it.", RW)
  page.filterNote:SetPoint("TOPLEFT", x, -432)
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
    row:SetSize(width - 12, 22)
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
  box.empty = S.Help(box, "None recorded for this zone", width - 20)
  box.empty:SetPoint("CENTER")
  box.empty:SetJustifyH("CENTER")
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
    if total > rows then
      self.position:SetText(string.format("%d-%d of %d, scroll", self.offset + 1,
        math.min(self.offset + rows, total), total))
    else
      self.position:SetText("")
    end
  end

  box:EnableMouseWheel(true)
  box:SetScript("OnMouseWheel", function(self, delta)
    self.offset = self.offset - delta * (IsShiftKeyDown() and rows or 3)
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
  local W = 284
  page.zoneTitle = S.Label(page, "", "GameFontNormalLarge")
  page.zoneTitle:SetPoint("TOPLEFT", 0, 0)
  page.zoneTitle:SetSize(360, 18)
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
  page.search = S.SearchInput(page, 210, "Search zone or node...", function(text)
    page.zoneQuery = ns.Trim(text):lower()
    page.herbsBox.offset, page.oresBox.offset, page.fishBox.offset = 0, 0, 0
    page:Refresh()
  end, function(text)
    local q = ns.Trim(text):lower()
    if q == "" then return end
    for _, id in ipairs(GetSortedZoneIDs()) do
      if ZoneDisplayName(id):lower():find(q, 1, true) then
        selectedZoneMapID = id
        page.search:SetText("")
        page.zoneQuery = ""
        page.herbsBox.offset, page.oresBox.offset, page.fishBox.offset = 0, 0, 0
        ns.OnSettingsChanged()
        return
      end
    end
  end)
  page.search:SetPoint("TOPLEFT", 6, -24)

  page.zoneSub = S.Help(page, "Type to filter nodes, press Enter to jump to a zone.", 350)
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

  S.Header(page, "Herbs", 0, -52, W)
  page.herbsBox = ZoneScrollList(page, 0, -74, W, 8)

  -- 8 rows each: both lists reach down to the footer with room to spare
  S.Header(page, "Ore", 0, -300, W)
  page.oresBox = ZoneScrollList(page, 0, -322, W, 8)

  local RX = W + 18
  S.Header(page, "Fishing", RX, -52, W)
  page.fishBox = ZoneScrollList(page, RX, -74, W, 19)

  function page:Refresh()
    local curMap = ns.ZoneMap and ns.ZoneMap()
    local activeMapID = selectedZoneMapID or curMap
    local title = ZoneDisplayName(activeMapID)
    if activeMapID and activeMapID == curMap and not selectedZoneMapID then
      page.zoneTitle:SetText(title .. "  |cffaaaaaa(here)|r")
    else
      page.zoneTitle:SetText(title)
    end
    page.hereBtn:SetAlpha((selectedZoneMapID and selectedZoneMapID ~= curMap) and 1 or 0.5)

    local q = page.zoneQuery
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

-- Transparent center-screen Farm HUD settings (Hud.lua).
local function BuildHudPage(page)
  local W = 280
  S.Header(page, "Farm HUD", 0, 0, W)
  page.hudCheck = S.Check(page, "Enable transparent Farm HUD", nil,
    function(on) ns.Set("hudEnabled", on) end,
    "Shows a click-through brass & gold compass radar in the middle of your screen, rotating with your facing.")
  page.hudSeamlessCheck = S.Check(page, "Seamless mode (no rings or compass)", nil,
    function(on) ns.Set("hudSeamless", on) end,
    "Hides the brass rings, compass letters and centre arrow, leaving only the node icons and the route floating over the world.")
  page.hudLabelsCheck = S.Check(page, "Show node names on HUD", nil,
    function(on) ns.Set("hudLabels", on) end)
  page.hudRouteCheck = S.Check(page, "Show farming route on HUD", nil,
    function(on) ns.Set("hudRoute", on) end)
  page.hudCompassCheck = S.Check(page, "Show compass & range rings", nil,
    function(on) ns.Set("hudCompass", on) end)
  page.hudCombatCheck = S.Check(page, "Hide HUD in combat", nil,
    function(on) ns.Set("hudCombat", on) end)
  S.Stack({ page.hudCheck, page.hudSeamlessCheck, page.hudLabelsCheck, page.hudRouteCheck, page.hudCompassCheck, page.hudCombatCheck }, 0, -20)

  page.hudNote = S.Help(page, "", W)
  page.hudNote:SetPoint("TOPLEFT", 0, -224)

  S.Divider(page, W + 18, 0, 490)

  local x, RW = W + 36, 250
  S.Header(page, "HUD appearance", x, 0, RW)
  page.sizeSlider = S.Slider(page, "HUD diameter", RW - 12, 160, 420, 10,
    function(v) return v .. " px" end,
    function(v) if ns.db.hudSize ~= v then ns.Set("hudSize", v) end end)
  page.sizeSlider:SetPoint("TOPLEFT", x + 6, -46)

  page.rangeSlider = S.Slider(page, "HUD range", RW - 12, 80, 300, 10,
    function(v) return v .. " yd" end,
    function(v) if ns.db.hudRange ~= v then ns.Set("hudRange", v) end end)
  page.rangeSlider:SetPoint("TOPLEFT", x + 6, -104)

  page.alphaSlider = S.Slider(page, "HUD opacity", RW - 12, 20, 100, 5,
    function(v) return v .. "%" end,
    function(v) if ns.db.hudAlpha ~= v then ns.Set("hudAlpha", v) end end)
  page.alphaSlider:SetPoint("TOPLEFT", x + 6, -162)

  local toggleHud = S.Button(page, "Toggle Farm HUD", 150, "Farm HUD",
    "Turns the center-screen Farm HUD on or off. Also /glabels hud, Key Bindings, or Ctrl-click the minimap button.")
  toggleHud:SetPoint("TOPLEFT", x, -210)
  toggleHud:SetScript("OnClick", function()
    if ns.ToggleHud then ns.ToggleHud() end
  end)
end

local function SelectTab(i)
  frame.tab = i
  for p, page in ipairs(frame.pages) do page:SetShown(p == i) end
  if i == 1 or TABS[i].glow or TABS[i].map or TABS[i].hud then
    frame.topHelp:SetText("Every change is saved the moment you click it.")
  elseif TABS[i].zone then
    frame.topHelp:SetText("Herbs, ore and fish recorded for the zone (reference only).")
  else
    frame.topHelp:SetText("Untick a node to keep it off the minimap (and from glowing). The number is how many spots you've found.")
  end
  S.SelectTab(frame, i)
  ns.OnSettingsChanged()
end

local function Build()
  frame = S.Window({ name = "GatherLabelsFrame", title = "Gather Labels",
    icon = "Interface\\Icons\\INV_Misc_Flower_02", width = 640, height = 688 })
  frame:SetScript("OnShow", function() SelectTab(frame.tab or 1) end)
  frame:HookScript("OnHide", function()
    if forgetConfirm then forgetConfirm:Hide() end
    if frame.focusRing then frame.focusRing:Hide() end
  end)
  frame.focusRing = S.FocusRing(frame)
  frame.topHelp = S.Help(frame.attic, "", 540)
  frame.topHelp:SetPoint("LEFT", 6, -2)

  frame.pages, frame.lists = {}, {}
  for i, def in ipairs(TABS) do
    local page = CreateFrame("Frame", nil, frame.Inset)
    page:SetPoint("TOPLEFT", 14, -12)
    page:SetPoint("BOTTOMRIGHT", -14, 8)
    page:Hide()
    frame.pages[i] = page
    if i == 1 then BuildSettingsPage(page)
    elseif def.zone then BuildZonePage(page)
    elseif def.glow then BuildGlowPage(page)
    elseif def.map then BuildMapPage(page)
    elseif def.hud then BuildHudPage(page)
    else BuildListPage(page, def) end
  end
  frame.page = frame.pages[1]
  for i, def in ipairs(TABS) do
    if def.glow then frame.glowPage = frame.pages[i]
    elseif def.zone then frame.zonePage = frame.pages[i]; frame.zoneTabIndex = i
    elseif def.map then frame.mapPage = frame.pages[i]; frame.mapTabIndex = i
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

  -- Taint-safe gamepad navigation: LB/RB tabs, B close, D-Pad list/zone browsing.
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
      for _, list in pairs(frame.lists) do
        if list:IsVisible() then
          list.offset = list.offset + dir * 3
          ns.OnSettingsChanged()
        end
      end
      if frame.zonePage and frame.zonePage:IsVisible() then
        frame.zonePage.herbsBox.offset = frame.zonePage.herbsBox.offset + dir * 2
        frame.zonePage.oresBox.offset = frame.zonePage.oresBox.offset + dir * 2
        frame.zonePage.fishBox.offset = frame.zonePage.fishBox.offset + dir * 3
        frame.zonePage:Refresh()
      end
    end,
    onHorizontal = function(dir)
      if frame.zonePage and frame.zonePage:IsVisible() and frame.zonePage.StepZone then
        frame.zonePage.StepZone(dir)
      end
    end,
  })
end

local function RefreshSettingsPage(db, page)
  page.enabledCheck:SetChecked(db.enabled)
  page.labelsCheck:SetChecked(db.labels)
  page.shortCheck:SetChecked(db.shortNames)
  page.shortCheck:SetAlpha(db.labels and 1 or 0.45)
  page.hoverCheck:SetChecked(db.learnHover)
  page.minimapCheck:SetChecked(not db.minimapHidden)
  page.detail:SetShown(ns.ScannerAvailable())
  page.scanCheck:SetChecked(db.scan)
  page.disableScanCheck:SetChecked(db.disableScan)
  local scanAlpha = db.disableScan and 0.45 or 1
  page.hoverCheck:SetAlpha(scanAlpha)
  page.scanCheck:SetAlpha(scanAlpha)
  page.detail:SetAlpha(scanAlpha)
  page.savedCheck:SetChecked(db.showSaved)
  page.ringModeCheck:SetChecked(db.ringMode)
  page.pickedCheck:SetChecked(db.hidePicked)
  page.roundCheck:SetChecked(db.roundIcons)
  page.savedSpotsCheck:SetChecked(db.savedSpots ~= false)
  page.hideAboveCheck:SetChecked(db.hideAbove)
  page.hideGreyCheck:SetChecked(db.hideGrey)
  page.markCheck:SetChecked(db.worldMark)
  page.trackerCheck:SetChecked(db.tracker)
  if page.compactCheck then
    page.compactCheck:SetChecked(db.trackerCompact and true or false)
    page.autoPauseCheck:SetChecked(db.trackerAutoPause ~= false)
    page.resetLogoutCheck:SetChecked(db.trackerResetOnLogout ~= false)
    page.chatLootCheck:SetChecked(db.chatLootValue and true or false)
  end
  page.shineCheck:SetChecked(db.autoShine)
  for _, check in ipairs(page.shineKinds) do
    check:SetChecked(db.shine[check.key])
    check:SetAlpha(db.autoShine and 1 or 0.5)
  end
  page.slider:Sync(db.iconSize)
  page.detail:Sync(db.scanDetail)
  page.range:Sync(db.shineRange)
  page.animCheck:SetChecked(db.shineAnim)
  local _, total, here = ns.CountSpots()
  page.stats:SetText(string.format("All spots: |cffffffff%d|r\nOn this continent: |cffffffff%d|r", total, here))
  if page.shareCheck then
    page.shareCheck:SetChecked(db.shareSpots and true or false)
    local received = ns.SyncReceivedCount and ns.SyncReceivedCount() or 0
    if page.syncStats then
      page.syncStats:SetText(received > 0
        and string.format("Received %d shared spot%s this session.", received, received == 1 and "" or "s")
        or "Use /glabels export or /glabels import anytime.")
    end
  end
end

local function RefreshGlowPage(db, g)
  g.glowCheck:SetChecked(db.glow)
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
  for _, check in ipairs(g.kinds) do
    check:SetChecked(db.glowKinds[check.key] ~= false)
    check:SetAlpha(db.glow and 1 or 0.5)
  end
  for _, b in ipairs(g.styles) do
    local on = b.key == db.glowStyle
    if on then b:LockHighlight() else b:UnlockHighlight() end
    b.chosen = on
    b:SetAlpha(on and 1 or 0.7)
    for e = 1, 4 do b.edge[e]:SetShown(on) end
    if on then g.chosen:SetText("Chosen: |cffffd100" .. (b:GetText() or "") .. "|r") end
    local text = b.GetFontString and b:GetFontString()
    if text then
      if on then text:SetTextColor(1, 0.82, 0) else text:SetTextColor(0.85, 0.85, 0.85) end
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
    g.note:SetText("While the glow is on, the game's own settings for clicking objects near you are switched on. They're put back when it's off, and when you log out.")
  end
end

local function RefreshMapPage(db, m)
  m.enabledCheck:SetChecked(db.mapEnabled)
  m.labelsCheck:SetChecked(db.mapLabels)
  m.ringsCheck:SetChecked(db.mapRings)
  m.routeCheck:SetChecked(db.mapRoute)
  m.routeAlwaysCheck:SetChecked(db.mapRouteAlways)
  m.routeNumbersCheck:SetChecked(db.mapRouteNumbers)
  local pinAlpha = db.mapEnabled and 1 or 0.45
  m.labelsCheck:SetAlpha(pinAlpha)
  m.ringsCheck:SetAlpha(pinAlpha)
  m.iconSize:SetAlpha(pinAlpha)
  m.iconAlpha:SetAlpha(pinAlpha)
  local routeOn = db.routeEnabled ~= false
  local routeAlpha = (routeOn and db.mapRoute) and 1 or 0.45
  m.routeCheck:SetAlpha(routeOn and 1 or 0.45)
  m.routeAlwaysCheck:SetAlpha(routeAlpha)
  m.routeNumbersCheck:SetAlpha(routeAlpha)
  m.routeWidth:SetAlpha(routeAlpha)
  m.routeAlpha:SetAlpha(routeAlpha)
  m.routeEnabledCheck:SetChecked(routeOn)
  m.routePerZoneCheck:SetChecked(db.routePerZone ~= false)
  m.routeByValueCheck:SetChecked(db.routeByValue and true or false)
  m.routeSkipCavesCheck:SetChecked(db.routeSkipCaves and true or false)
  m.routeAutoAdvanceCheck:SetChecked(db.routeAutoAdvance ~= false)
  m.routeMapPinCheck:SetChecked(db.routeMapPin ~= false)
  m.routeAutoRecalcCheck:SetChecked(db.routeAutoRecalc ~= false)
  local routeOptAlpha = routeOn and 1 or 0.45
  m.routePerZoneCheck:SetAlpha(routeOptAlpha)
  m.routeByValueCheck:SetAlpha(routeOptAlpha)
  m.routeSkipCavesCheck:SetAlpha(routeOptAlpha)
  m.routeAutoAdvanceCheck:SetAlpha(routeOptAlpha)
  m.routeMapPinCheck:SetAlpha(routeOptAlpha)
  m.routeAutoRecalcCheck:SetAlpha(routeOptAlpha)
  m.routeRecalcSlider:Sync(db.routeRecalcCount or 5)
  m.routeRecalcSlider:SetAlpha((routeOn and db.routeAutoRecalc ~= false) and 1 or 0.45)
  m.routeArriveSlider:Sync(db.routeArriveRadius or 25)
  m.routeArriveSlider:SetAlpha(routeOptAlpha)
  m.iconSize:Sync(db.mapIconSize)
  m.iconAlpha:Sync(db.mapAlpha)
  m.routeWidth:Sync(db.mapRouteWidth)
  m.routeAlpha:Sync(db.mapRouteAlpha)
  local tracked, routeStops = 0, 0
  if ns.MapZoneStats then tracked, routeStops = ns.MapZoneStats() end
  m.stats:SetText(string.format("Tracked spots in this zone: |cffffffff%d|r\nActive route: |cffffffff%s|r",
    tracked, (not routeOn) and "disabled" or (routeStops > 0 and (routeStops .. " stops") or "off")))
end

local function RefreshHudPage(db, h)
  local seamless = db.hudSeamless and true or false
  h.hudCheck:SetChecked(db.hudEnabled and true or false)
  h.hudSeamlessCheck:SetChecked(seamless)
  h.hudLabelsCheck:SetChecked(db.hudLabels ~= false)
  h.hudRouteCheck:SetChecked(db.hudRoute ~= false)
  h.hudCompassCheck:SetChecked(db.hudCompass ~= false)
  h.hudCombatCheck:SetChecked(db.hudCombat ~= false)
  local hudAlpha = db.hudEnabled and 1 or 0.45
  local nonSeamlessAlpha = (db.hudEnabled and not seamless) and 1 or 0.45
  h.hudSeamlessCheck:SetAlpha(hudAlpha)
  h.hudLabelsCheck:SetAlpha(hudAlpha)
  h.hudRouteCheck:SetAlpha(hudAlpha)
  h.hudCompassCheck:SetAlpha(nonSeamlessAlpha)
  h.hudCombatCheck:SetAlpha(hudAlpha)
  h.sizeSlider:Sync(db.hudSize or 260)
  h.rangeSlider:Sync(db.hudRange or 160)
  h.alphaSlider:Sync(db.hudAlpha or 75)
  h.sizeSlider:SetAlpha(hudAlpha)
  h.rangeSlider:SetAlpha(hudAlpha)
  h.alphaSlider:SetAlpha(hudAlpha)
  if h.hudNote then
    if seamless then
      h.hudNote:SetText("Seamless mode: no rings, compass or centre arrow, only the node icons and your route floating over the world.")
    else
      h.hudNote:SetText("Shows your saved spots, the dots Gather Labels reads off the minimap (WoW Forever, yellow) and your farming route. Your minimap stays exactly where it is.")
    end
  end
end

-- Per-tab lazy refresh: updates ONLY the active tab plus shared footer and routeButton.
function ns.OnSettingsChanged()
  if not frame or not frame:IsShown() then return end
  local db = ns.db
  local tab = frame.tab or 1
  local def = TABS[tab]
  if tab == 1 then
    RefreshSettingsPage(db, frame.page)
  elseif def and def.zone then
    if frame.zonePage then frame.zonePage:Refresh() end
  elseif def and def.glow then
    if frame.glowPage then RefreshGlowPage(db, frame.glowPage) end
  elseif def and def.map then
    if frame.mapPage then RefreshMapPage(db, frame.mapPage) end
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

local zoneEvents = CreateFrame("Frame")
zoneEvents:RegisterEvent("ZONE_CHANGED_NEW_AREA")
zoneEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
zoneEvents:SetScript("OnEvent", function()
  selectedZoneMapID = nil
  if frame and frame:IsShown() then ns.OnSettingsChanged() end
end)
