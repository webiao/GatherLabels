local _, ns = ...

-- Round button on the edge of the minimap. Left-click opens Settings,
-- right-click turns the icons on or off, Shift-click turns the sparkle on
-- the nearest node on or off, drag to move it around the map.

local ICON = "Interface\\Icons\\INV_Misc_Flower_02"
local button

local function UpdatePosition()
  if not button or (ns.HudMinimapMounted and ns.HudMinimapMounted()) then return end
  local angle = math.rad(GatherLabelsDB.minimapAngle or 200)
  local radius = (Minimap:GetWidth() / 2) + 5
  local dx, dy = math.cos(angle) * radius, math.sin(angle) * radius
  if GetMinimapShape and GetMinimapShape() == "SQUARE" then
    local m = math.max(math.abs(dx), math.abs(dy))
    if m > 0 then
      dx, dy = dx / m * radius, dy / m * radius
    end
  end
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", dx, dy)
end

function ns.RefreshMinimapButton()
  if not button or not button.icon then return end
  local on = not ns.db or ns.db.enabled ~= false
  if button.icon.SetDesaturated then button.icon:SetDesaturated(not on) end
  button.icon:SetAlpha(on and 1 or 0.6)
end

local function OnClick(_, mouseButton)
  if IsControlKeyDown and IsControlKeyDown() then
    if ns.ToggleHud then ns.ToggleHud() end
  elseif IsShiftKeyDown() then
    ns.ToggleShine()
  elseif mouseButton == "RightButton" then
    ns.Set("enabled", not ns.db.enabled)
    ns.Print("Minimap icons " .. (ns.db.enabled and "on." or "off."))
  else
    ns.ToggleSettings()
  end
end

local tooltipParts = {}
local function AppendResourceList(prefix, names)
  if not names or #names == 0 then return end
  local n = #names
  for i = 1, n do
    local name = names[i]
    local need, have, color = ns.SkillInfo and ns.SkillInfo(name)
    if need then
      local colored = have and ("|cff" .. color .. name .. "|r") or name
      tooltipParts[i] = colored .. " |cffaaaaaa(" .. need .. ")|r"
    else
      tooltipParts[i] = name
    end
  end
  GameTooltip:AddLine(prefix .. table.concat(tooltipParts, ", ", 1, n), 0.82, 0.82, 0.82, true)
end

local function DragOnUpdate()
  local mx, my = Minimap:GetCenter()
  local px, py = GetCursorPosition()
  local scale = Minimap:GetEffectiveScale()
  GatherLabelsDB.minimapAngle = math.deg(math.atan2(py / scale - my, px / scale - mx))
  UpdatePosition()
  ns.RefreshMinimapButton()
end

local fishParts = {}

local function Build()
  button = CreateFrame("Button", "GatherLabelsMinimapButton", Minimap)
  button:SetSize(31, 31)
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel(8)
  button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  button:RegisterForDrag("LeftButton")
  button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  local background = button:CreateTexture(nil, "BACKGROUND")
  background:SetSize(20, 20)
  background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  background:SetPoint("TOPLEFT", 7, -5)

  local icon = button:CreateTexture(nil, "ARTWORK")
  icon:SetSize(17, 17)
  icon:SetTexture(ICON)
  icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
  icon:SetPoint("TOPLEFT", 7, -6)
  button.icon = icon

  local border = button:CreateTexture(nil, "OVERLAY")
  border:SetSize(53, 53)
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetPoint("TOPLEFT")

  button:SetScript("OnClick", OnClick)
  button:SetScript("OnEnter", function(self)
    ns.Skin.ClickTip(self, "Gather Labels", {
      { "Left-click", "Settings" },
      { "Right-click", "Icons on or off" },
      { "Shift-click", "Sparkle the nearest node" },
      { "Ctrl-click", "Farm HUD on or off" },
      { "Drag", "Move this button" },
    })
    local iconsTxt = (ns.db and ns.db.enabled) and "|cff40e040ON|r" or "|cffff6060OFF|r"
    local hudTxt = (ns.db and ns.db.hudEnabled) and "|cff40e040ON|r" or "|cffaaaaaaOFF|r"
    local routeTxt = (ns.RouteActive and ns.RouteActive()) and "|cffffd100ON|r" or "|cffaaaaaaOFF|r"
    GameTooltip:AddLine("Icons: " .. iconsTxt .. "  \194\183  HUD: " .. hudTxt .. "  \194\183  Route: " .. routeTxt, 0.85, 0.85, 0.85)
    local mapID = ns.ZoneMap and ns.ZoneMap()
    local z = mapID and ns.ZONE_DATA and ns.ZONE_DATA[mapID]
    if z then
      local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
      local zoneName = info and info.name
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine(zoneName and ("In this zone (" .. zoneName .. "):") or "In this zone:", 1, 0.82, 0)
      AppendResourceList("|cffffd100Herbs:|r ", z.herbs)
      AppendResourceList("|cffffd100Ore:|r ", z.ores)
      local nf = 0
      if z.pools then
        for i = 1, #z.pools do
          nf = nf + 1
          fishParts[nf] = "|cff70c8e0" .. z.pools[i] .. "|r"
        end
      end
      if z.fish then
        local maxFish = 6
        local shown = math.min(#z.fish, maxFish)
        for i = 1, shown do
          local f = z.fish[i]
          local fname = (ns.GetItemName and ns.GetItemName(f[2])) or f[1]
          nf = nf + 1
          fishParts[nf] = fname
        end
        if #z.fish > maxFish then
          nf = nf + 1
          fishParts[nf] = "|cffaaaaaa+" .. (#z.fish - maxFish) .. " more (see Zone Guide)|r"
        end
      end
      if nf > 0 then
        GameTooltip:AddLine("|cffffd100Fish:|r " .. table.concat(fishParts, ", ", 1, nf), 0.82, 0.82, 0.82, true)
      end
      if ns.FishingSkillInfo then
        local need, have, color, skillName = ns.FishingSkillInfo()
        if need then
          local fishLine = "|cffffd100" .. (skillName or "Fishing") .. ":|r |cff" .. color .. need .. "|r"
          if have then fishLine = fishLine .. " |cffaaaaaa(you have " .. have .. ")|r" end
          GameTooltip:AddLine(fishLine, 0.82, 0.82, 0.82)
        end
      end
      GameTooltip:Show()
    end
  end)
  button:SetScript("OnLeave", function() GameTooltip:Hide() end)

  button:SetScript("OnDragStart", function(self)
    if ns.HudMinimapMounted and ns.HudMinimapMounted() then return end
    GameTooltip:Hide()
    self:SetScript("OnUpdate", DragOnUpdate)
  end)
  button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)

  UpdatePosition()
  ns.RefreshMinimapButton()
  if Minimap and Minimap.HookScript then
    pcall(Minimap.HookScript, Minimap, "OnSizeChanged", UpdatePosition)
  end
end

function ns.SetMinimapShown(on)
  GatherLabelsDB.minimapHidden = not on
  if button then button:SetShown(on) end
  if ns.OnSettingsChanged then ns.OnSettingsChanged() end
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function()
  Build()
  button:SetShown(not GatherLabelsDB.minimapHidden)
end)

-- Retail also lists addons in the minimap's addon menu; this is what runs
-- when Gather Labels is picked there (set in GatherLabels.toc).
function GatherLabels_OnAddonCompartmentClick(_, mouseButton)
  OnClick(nil, mouseButton)
end
