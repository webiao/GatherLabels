local _, ns = ...

-- Marks the node the arrow points to (the one you clicked, or the next stop
-- of the farming route) right in the 3D world: a small twinkling star over
-- the spot, shown only once you are near it (Settings: "Sparkle only closer
-- than", 50 yards by default). It is see-through
-- enough that the plant or vein still shows.
-- Addons can't make the plant or vein itself glow; this uses the game's own
-- map waypoint (the same marker as a map pin you place yourself), which the
-- game keeps at the right place on your screen as you move, and draws the
-- sparkle on it.

local mine -- { mapID, x, y } of the waypoint Gather Labels placed
local autoBuf = { continent = nil, x = nil, y = nil, name = nil }
local auto = nil -- points to autoBuf when active
local wantBuf = { continent = nil, x = nil, y = nil, user = false, alwaysPin = false, mapID = nil }
local want = nil -- points to wantBuf when active
local poke = false -- a new marker: check the sparkle on the next frame
local placing = false -- true while we are updating/clearing the waypoint ourselves
local inSparkleRange = false -- true while player is within shineRange of `want`
local dismissed -- 1.15.2: { continent, x, y } of a node whose pin you took down yourself
local SyncWatchDriver, SyncAutoDriver

-- 1.8.0: like Quest Glint, the sparkle (and the game's marker under it) only
-- shows when you are near the node, so it isn't in your face from across
-- the zone. The arrow still points the way from any distance.
local LEAVE = 10 -- yards past the range before the sparkle goes away again
local function Range()
  return tonumber(ns.db and ns.db.shineRange) or 50
end

local function SamePoint(point)
  if not mine or not point or point.uiMapID ~= mine.mapID then return false end
  local x, y = point.position:GetXY()
  return math.abs(x - mine.x) < 0.002 and math.abs(y - mine.y) < 0.002
end

local function ClearCurrentWaypoint()
  if C_Map.HasUserWaypoint() and SamePoint(C_Map.GetUserWaypoint()) then
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
      C_SuperTrack.SetSuperTrackedUserWaypoint(false)
    end
    C_Map.ClearUserWaypoint()
  end
end

-- Take our marker down (the spot stays wanted).
local function Clear()
  if not mine then return end
  placing = true
  pcall(ClearCurrentWaypoint)
  placing = false
  mine = nil
  if ns.db then ns.db.ourPin = nil end
end

-- Put the game's marker on the wanted spot (hoisted to avoid per-call closure & Vector2D GC).
local function PlaceInner()
  if not want then return end
  -- The sparkle on the nearest node never takes over a pin someone else
  -- placed (you, or Quest Glint). A node you clicked or a farming route does.
  if not want.user and C_Map.HasUserWaypoint() then return end
  local mapID = want.mapID or (ns.ZoneMap and ns.ZoneMap())
  if not mapID then return end
  if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(mapID) then
    local fallback = ns.ZoneMap and ns.ZoneMap()
    if not fallback or fallback == mapID or not C_Map.CanSetUserWaypointOnMap(fallback) then return end
    mapID = fallback
  end
  local mx, my = ns.WorldToMap(want.continent, want.x, want.y, mapID)
  if not mx then return end
  C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, mx, my))
  C_SuperTrack.SetSuperTrackedUserWaypoint(true)
  local actual = C_Map.GetUserWaypoint and C_Map.GetUserWaypoint()
  if actual and actual.uiMapID and actual.position and actual.position.GetXY then
    local ax, ay = actual.position:GetXY()
    mine = { mapID = actual.uiMapID, x = ax, y = ay }
  else
    mine = { mapID = mapID, x = mx, y = my }
  end
  -- 1.15.1: remembered across /reload and logout, so a pin we left
  -- behind can be taken down next time (the game keeps map pins).
  ns.db.ourPin = { mapID = mine.mapID, x = mine.x, y = mine.y }
  poke = true -- show it straight away
end

local function Place()
  if not want or not (ns.db.worldMark or want.alwaysPin)
      or not (C_Map.SetUserWaypoint and C_SuperTrack and UiMapPoint and CreateVector2D) then return end
  placing = true
  pcall(PlaceInner)
  placing = false
  if SyncWatchDriver then SyncWatchDriver() end
end

-- Show the marker once you're within range (or anywhere in the zone for an
-- active route pin), and take it down when you leave.
local function CheckRange()
  if not want then
    inSparkleRange = false
    return
  end
  local continent, px, py = ns.PlayerWorldPos()
  local sameContinent = continent ~= nil and continent == want.continent
  local farSparkle = true
  if sameContinent then
    local d = math.sqrt((want.x - px) ^ 2 + (want.y - py) ^ 2)
    if inSparkleRange then farSparkle = d > Range() + LEAVE else farSparkle = d > Range() end
  end
  inSparkleRange = not farSparkle
  local wantPin = sameContinent and (want.alwaysPin or inSparkleRange)
  if not wantPin then Clear() elseif not mine then Place() end
end

function ns.UnmarkInWorld()
  want = nil
  inSparkleRange = false
  Clear()
  if SyncWatchDriver then SyncWatchDriver() end
end

-- user: you asked for this node (clicked it, or the farming route).
-- alwaysPin: keep the Map Pin placed even beyond shineRange (farming route).
function ns.MarkInWorld(continent, x, y, user, alwaysPin, mapID)
  Clear()
  inSparkleRange = false
  local keepPin = alwaysPin and true or false
  if not (ns.db.worldMark or keepPin) then
    want = nil
    if SyncWatchDriver then SyncWatchDriver() end
    return
  end
  wantBuf.continent, wantBuf.x, wantBuf.y = continent, x, y
  wantBuf.user, wantBuf.alwaysPin, wantBuf.mapID = user and true or false, keepPin, mapID
  want = wantBuf
  CheckRange()
  if SyncWatchDriver then SyncWatchDriver() end
end

---------------------------------------------------------------------------
-- The sparkle
---------------------------------------------------------------------------

local glow = CreateFrame("Frame", "GatherLabelsWorldGlow", UIParent)
glow:SetSize(80, 80)
glow:SetFrameStrata("BACKGROUND")
glow:EnableMouse(false)
glow:Hide()

-- Star colour by node type: herbs soft green, ore icy blue, fish aqua,
-- chests gold. Each a little white so it reads as light.
local TINT = {
  herb = { 0.75, 1, 0.7 }, ore = { 0.75, 0.88, 1 }, fish = { 0.6, 1, 0.95 }, treasure = { 1, 0.88, 0.5 },
}
local tint = TINT.herb

local SPARKS = 3
local random = math.random

-- A four-pointed star (the game's cooldown flash, turned upright).
local function Star(layer, size)
  local tex = glow:CreateTexture(nil, layer)
  tex:SetTexture("Interface\\Cooldown\\star4")
  tex:SetBlendMode("ADD")
  tex:SetRotation(math.pi / 4)
  tex:SetSize(size, size)
  return tex
end

-- Big star in the middle, slowly breathing.
glow.core = Star("ARTWORK", 36)
glow.core:SetPoint("CENTER", 0, 6)
local breathe = glow.core:CreateAnimationGroup()
breathe:SetLooping("BOUNCE")
local breatheScale = breathe:CreateAnimation("Scale")
if breatheScale.SetScaleFrom then
  breatheScale:SetScaleFrom(0.85, 0.85)
  breatheScale:SetScaleTo(1, 1)
else
  breatheScale:SetScale(1.18, 1.18)
end
breatheScale:SetDuration(1.4)
breatheScale:SetSmoothing("IN_OUT")

-- Small stars that pop up around it, twinkle, drift up a little and fade,
-- each time somewhere new.
glow.sparks = {}
for i = 1, SPARKS do
  local spark = Star("OVERLAY", 12)
  spark:SetAlpha(0)
  local group = spark:CreateAnimationGroup()
  local fadeIn = group:CreateAnimation("Alpha")
  fadeIn:SetFromAlpha(0)
  fadeIn:SetToAlpha(1)
  fadeIn:SetOrder(1)
  local rise = group:CreateAnimation("Translation")
  rise:SetOrder(1)
  local fadeOut = group:CreateAnimation("Alpha")
  fadeOut:SetFromAlpha(1)
  fadeOut:SetToAlpha(0)
  fadeOut:SetOrder(2)
  local function Again()
    if not glow:IsShown() then return end
    local size = random(8, 16)
    spark:SetSize(size, size)
    spark:SetVertexColor(tint[1], tint[2], tint[3])
    spark:ClearAllPoints()
    spark:SetPoint("CENTER", glow, "CENTER", random(-24, 24), random(-10, 30))
    local time = 0.35 + random() * 0.5
    fadeIn:SetDuration(time)
    local delay = 0.4 + random() * 1.6
    fadeIn:SetStartDelay(delay)
    rise:SetOffset(0, random(4, 10))
    rise:SetDuration(time)
    rise:SetStartDelay(delay)
    fadeOut:SetDuration(0.4 + random() * 0.5)
    group:Play()
  end
  group:SetScript("OnFinished", Again)
  glow.sparks[i] = { tex = spark, group = group, again = Again }
end

-- A faint ring spreading out from the spot now and then.
glow.ring = glow:CreateTexture(nil, "BACKGROUND")
glow.ring:SetTexture("Interface\\Cooldown\\ping4")
glow.ring:SetBlendMode("ADD")
glow.ring:SetPoint("CENTER", 0, -6)
glow.ring:SetSize(50, 20)
glow.ring:SetAlpha(0)
local ripple = glow.ring:CreateAnimationGroup()
ripple:SetLooping("REPEAT")
local spread = ripple:CreateAnimation("Scale")
if spread.SetScaleFrom then
  spread:SetScaleFrom(0.5, 0.5)
  spread:SetScaleTo(1.6, 1.6)
else
  spread:SetScale(3.2, 3.2)
end
spread:SetDuration(1.6)
local ringIn = ripple:CreateAnimation("Alpha")
ringIn:SetFromAlpha(0)
ringIn:SetToAlpha(0.45)
ringIn:SetDuration(0.3)
local ringOut = ripple:CreateAnimation("Alpha")
ringOut:SetFromAlpha(0.45)
ringOut:SetToAlpha(0)
ringOut:SetStartDelay(0.3)
ringOut:SetDuration(1.3)
local ringPause = ripple:CreateAnimation("Alpha")
ringPause:SetFromAlpha(0)
ringPause:SetToAlpha(0)
ringPause:SetStartDelay(1.6)
ringPause:SetDuration(2)


local function SetTint(name)
  tint = TINT[name and ns.Category(name) or "herb"] or TINT.herb
  glow.core:SetVertexColor(tint[1], tint[2], tint[3])
  glow.ring:SetVertexColor(tint[1], tint[2], tint[3])
end

local function Animate()
  breathe:Stop()
  ripple:Stop()
  for _, spark in ipairs(glow.sparks) do
    spark.group:Stop()
    spark.tex:SetAlpha(0)
  end
  glow.ring:SetAlpha(0)
  if not glow:IsShown() or (ns.db and ns.db.shineAnim == false) then return end
  breathe:Play()
  ripple:Play()
  for _, spark in ipairs(glow.sparks) do spark.again() end
end

glow:SetScript("OnShow", function()
  SetTint(ns.MarkedName())
  Animate()
end)
glow:SetScript("OnHide", function()
  breathe:Stop()
  ripple:Stop()
  for _, spark in ipairs(glow.sparks) do
    spark.group:Stop()
    spark.tex:SetAlpha(0)
  end
end)

local navFrame
local function NavFrame()
  if not navFrame and C_Navigation and C_Navigation.GetFrame then navFrame = C_Navigation.GetFrame() end
  return navFrame
end

local function IsStillMineWaypoint()
  return C_Map.HasUserWaypoint() and SamePoint(C_Map.GetUserWaypoint())
end

local function CheckNavVisible()
  return C_SuperTrack.IsSuperTrackingUserWaypoint()
    and C_Navigation.HasValidScreenPosition()
    and not C_Navigation.WasClampedToScreen()
end

-- 1.15.1: on entering the world, take down a map pin Gather Labels left
-- behind before a /reload or logout, unless something still wants it
-- (a node you clicked or a route re-places its own).
local leftover = CreateFrame("Frame")
leftover:RegisterEvent("PLAYER_ENTERING_WORLD")
leftover:SetScript("OnEvent", function(self)
  self:UnregisterEvent("PLAYER_ENTERING_WORLD")
  local old = ns.db and ns.db.ourPin
  if not old or want then return end
  ns.db.ourPin = nil
  pcall(function()
    if not C_Map.HasUserWaypoint() then return end
    local point = C_Map.GetUserWaypoint()
    if not (point and point.uiMapID == old.mapID and point.position) then return end
    local x, y = point.position:GetXY()
    if math.abs(x - old.x) < 0.002 and math.abs(y - old.y) < 0.002 then
      placing = true
      if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
        C_SuperTrack.SetSuperTrackedUserWaypoint(false)
      end
      C_Map.ClearUserWaypoint()
      placing = false
    end
  end)
  placing = false
end)

local watch = CreateFrame("Frame")
watch:RegisterEvent("NAVIGATION_FRAME_CREATED")
watch:RegisterEvent("NAVIGATION_FRAME_DESTROYED")
watch:RegisterEvent("USER_WAYPOINT_UPDATED")
watch:SetScript("OnEvent", function(_, event)
  if event == "NAVIGATION_FRAME_DESTROYED" then
    navFrame = nil
    glow:ClearAllPoints()
    glow:Hide()
    glow._shown = false
    glow._nav = nil
    glow._occluded = nil
  elseif event == "NAVIGATION_FRAME_CREATED" then
    navFrame = nil
  elseif event == "USER_WAYPOINT_UPDATED" and mine and not placing then
    -- Someone else (you, or another addon) moved the map pin.
    local ok, still = pcall(IsStillMineWaypoint)
    if ok and not still then
      mine = nil
      if not C_Map.HasUserWaypoint() then
        -- 1.15.2: you took our pin down: it stays down. The nearest-node
        -- sparkle skips that node; a clicked node's arrow goes away too.
        if auto then dismissed = { continent = auto.continent, x = auto.x, y = auto.y } end
        auto = nil
        want = nil
        inSparkleRange = false
        if ns.db then ns.db.ourPin = nil end
        if ns.TargetName and ns.TargetName() and not (ns.RouteActive and ns.RouteActive()) and ns.ClearTarget then
          ns.ClearTarget()
        end
      elseif want then
        -- Leave their pin alone; ours comes back once theirs is gone.
        want.user = false
      end
    end
  end
end)

-- 1.9.2: a fishing pool gets the close-up glow (Glow.lua) instead of the
-- star, in teal and in your glow style.
local pooled = false
local function Unpool()
  if pooled and ns.GlowOnPool then ns.GlowOnPool(nil) end
  pooled = false
end

local wait, rangeWait, watchRunning = 0, 0, false
local function WatchOnUpdate(_, elapsed)
  wait = wait - elapsed
  rangeWait = rangeWait - elapsed
  if rangeWait <= 0 then
    rangeWait = 0.5
    if want then CheckRange() end
  end
  if wait > 0 and not poke then return end
  poke = false
  -- The sparkle sits on the game's marker, which follows the spot by
  -- itself; this only checks now and then whether it should show.
  if not mine and not glow:IsShown() then
    Unpool()
    if not want then
      SyncWatchDriver()
      return
    end
    wait = 0.5
    return
  end
  wait = 0.1
  local show = false
  local nav = mine and inSparkleRange and (ns.db and ns.db.worldMark) and NavFrame()
  if nav then
    local ok, vis = pcall(CheckNavVisible)
    if ok then show = vis end
  end
  local onPool = false
  if show then
    if glow._nav ~= nav then
      glow._nav = nav
      glow:ClearAllPoints()
      glow:SetPoint("CENTER", nav, "CENTER")
    end
    -- Dimmer when something is in the way.
    local ok, state = pcall(C_Navigation.GetTargetState)
    local occluded = ok and Enum and Enum.NavigationState and state == Enum.NavigationState.Occluded or false
    if glow._occluded ~= occluded then
      glow._occluded = occluded
      glow:SetAlpha(occluded and 0.3 or 0.5)
    end
    local name = ns.MarkedName()
    if name ~= glow.name then
      glow.name = name
      SetTint(name)
    end
    if name and ns.Category(name) == "fish" and ns.GlowOnPool then
      onPool = ns.GlowOnPool(nav, name, occluded) == true
    end
  end
  if onPool then pooled = true else Unpool() end
  local wantShown = show and not onPool
  if glow._shown ~= wantShown then
    glow._shown = wantShown
    glow:SetShown(wantShown)
  end
end

SyncWatchDriver = function()
  local active = (want ~= nil) or (mine ~= nil) or glow:IsShown()
  if active then
    if not watchRunning then
      watchRunning = true
      wait, rangeWait = 0, 0
      watch:SetScript("OnUpdate", WatchOnUpdate)
    end
  elseif watchRunning then
    watchRunning = false
    watch:SetScript("OnUpdate", nil)
    glow._nav = nil
    Unpool()
  end
end

-- Setting turned off or on while the arrow is showing.
-- Range slider or "Sparkle moves" changed.
function ns.SparkleChanged()
  Animate()
  if want then CheckRange() end
end

function ns.WorldMarkChanged()
  if not ns.db.worldMark then
    auto = nil
  end
  if ns.TargetName and ns.TargetName() and ns.RemarkTarget then
    ns.RemarkTarget()
  elseif not ns.db.worldMark then
    ns.UnmarkInWorld()
  end
  if SyncAutoDriver then SyncAutoDriver() end
end

---------------------------------------------------------------------------
-- Shine nearby nodes
---------------------------------------------------------------------------

-- With "Sparkle the nearest node" on, the sparkle goes by itself to the
-- closest node of the kinds you picked, as soon as it shows on the minimap,
-- and moves on to the next one once it's gathered. The game only lets
-- addons put one marker in the world at a time, so it is always the nearest
-- one. A node you click, or a farming route, comes first.

local KEEP = 10 -- yards a new node must be closer by before the sparkle jumps to it

function ns.MarkedName()
  return (ns.TargetName and ns.TargetName()) or (auto and auto.name)
end

-- 1.9.2: with the close-up glow on (and Fishing pools ticked on its tab),
-- the nearest fishing pool is marked by itself too, so it can glow.
local function PoolGlow()
  local db = ns.db
  return db and db.glow and db.worldMark and not (db.glowKinds and db.glowKinds.fish == false) and true or false
end

local function Wanted(name)
  local category = ns.Category(name)
  if not category or not ns.IsDrawn(name) then return false end
  if category == "fish" and PoolGlow() then return true end
  return ns.db.autoShine and ns.db.shine[category] and true or false
end

-- Nodes in range now: what the scanner reads off the minimap (Forever), or
-- saved spots within the minimap's reach. Checked 4 times a second, so the
-- list and its entries are reused rather than made anew each time.
local list, pool = {}, {}
local function Add(n, x, y, name)
  local node = pool[n]
  if not node then node = {}; pool[n] = node end
  node.x, node.y, node.name = x, y, name
  list[n] = node
  return n
end

local function Nearby(continent, px, py)
  local n = 0
  if ns.HasLiveDots and ns.HasLiveDots() then
    if ns.liveContinent == continent and ns.liveDots then
      local r2 = Range() ^ 2
      for _, dot in ipairs(ns.liveDots) do
        if Wanted(dot.name) and (dot.x - px) ^ 2 + (dot.y - py) ^ 2 <= r2 then
          n = Add(n + 1, dot.x, dot.y, dot.name)
        end
      end
    end
  else
    local radius, cell = math.min(ns.MinimapRadius(), Range()), ns.CELL
    local r2 = radius * radius
    local cells = ns.db.spots[continent]
    if cells then
      local fishOnly = (not ns.db.autoShine) and PoolGlow()
      for i = math.floor((px - radius) / cell), math.floor((px + radius) / cell) do
        for j = math.floor((py - radius) / cell), math.floor((py + radius) / cell) do
          local spots = cells[ns.CellKeyXY(i, j)]
          if spots then
            for k = 1, #spots do
              local spot = spots[k]
              if (not fishOnly or spot.c == "fish") and (spot.x - px) ^ 2 + (spot.y - py) ^ 2 <= r2 then
                local name = ns.ShownName(spot)
                if name and Wanted(name) then
                  n = Add(n + 1, spot.x, spot.y, name)
                end
              end
            end
          end
        end
      end
    end
  end
  for i = n + 1, #list do list[i] = nil end
  return list
end

local function StopAuto()
  if auto then
    auto = nil
    if not (ns.TargetName and ns.TargetName()) then ns.UnmarkInWorld() end
  end
end

local lastAutoContinent, lastAutoX, lastAutoY, lastAutoRange, lastAutoScans, lastAutoRadius, lastAutoPoolGlow, lastAutoHasLive
local autoDirty = true

local function UpdateAuto()
  local db = ns.db
  if not db or not (db.autoShine or PoolGlow()) or not db.worldMark or (ns.TargetName and ns.TargetName()) then
    if auto and ns.TargetName and ns.TargetName() then auto = nil else StopAuto() end
    lastAutoContinent = nil
    return
  end
  local continent, px, py = ns.PlayerWorldPos()
  if not continent then
    StopAuto()
    lastAutoContinent = nil
    return
  end
  local range = Range()
  local scans = ns.liveScans
  local minimapRadius = ns.MinimapRadius()
  local poolGlow = PoolGlow()
  local hasLive = ns.HasLiveDots and ns.HasLiveDots() or false
  if not autoDirty and lastAutoContinent == continent and lastAutoRange == range and lastAutoScans == scans
      and lastAutoRadius == minimapRadius and lastAutoPoolGlow == poolGlow and lastAutoHasLive == hasLive
      and (not auto or want) and lastAutoX and (lastAutoX - px) ^ 2 + (lastAutoY - py) ^ 2 < 1 then
    return
  end
  autoDirty = false
  lastAutoContinent, lastAutoX, lastAutoY, lastAutoRange, lastAutoScans, lastAutoRadius, lastAutoPoolGlow, lastAutoHasLive =
    continent, px, py, range, scans, minimapRadius, poolGlow, hasLive
  local best, bestDist, current
  for _, node in ipairs(Nearby(continent, px, py)) do
    if dismissed and dismissed.continent == continent
        and (node.x - dismissed.x) ^ 2 + (node.y - dismissed.y) ^ 2 < 225 then
      -- you took this one's pin down
    else
    local d = (node.x - px) ^ 2 + (node.y - py) ^ 2
    if not bestDist or d < bestDist then best, bestDist = node, d end
    if auto and auto.continent == continent and (node.x - auto.x) ^ 2 + (node.y - auto.y) ^ 2 < 225 then
      current = node
    end
    end
  end
  if not best then StopAuto() return end
  -- Stay on the node you're heading to unless another is clearly closer.
  if current and math.sqrt((current.x - px) ^ 2 + (current.y - py) ^ 2) - math.sqrt(bestDist) < KEEP then
    if not want then ns.MarkInWorld(continent, auto.x, auto.y) end
    return
  end
  autoBuf.continent, autoBuf.x, autoBuf.y, autoBuf.name = continent, best.x, best.y, best.name
  auto = autoBuf
  ns.MarkInWorld(continent, best.x, best.y)
end

local autoWait, autoRunning = 0, false
local autoFrame = CreateFrame("Frame")
local function AutoOnUpdate(_, elapsed)
  autoWait = autoWait - elapsed
  if autoWait > 0 then return end
  if not ns.db or not ns.db.worldMark or not (ns.db.autoShine or PoolGlow())
      or (ns.TargetName and ns.TargetName()) then
    if auto then UpdateAuto() end
    SyncAutoDriver()
    return
  end
  autoWait = 0.25
  UpdateAuto()
end

SyncAutoDriver = function()
  local db = ns.db
  local shouldRun = db ~= nil and db.worldMark and (db.autoShine or PoolGlow())
    and not (ns.TargetName and ns.TargetName())
  if shouldRun then
    if not autoRunning then
      autoRunning = true
      autoWait = 0
      autoFrame:SetScript("OnUpdate", AutoOnUpdate)
    end
  elseif autoRunning then
    autoRunning = false
    autoFrame:SetScript("OnUpdate", nil)
  end
end

local autoInit = CreateFrame("Frame")
autoInit:RegisterEvent("PLAYER_LOGIN")
autoInit:SetScript("OnEvent", function(self)
  self:UnregisterEvent("PLAYER_LOGIN")
  SyncAutoDriver()
end)

function ns.ShineChanged()
  autoWait = 0
  autoDirty = true
  if ns.db and not ns.db.autoShine and not PoolGlow() then StopAuto() end
  SyncAutoDriver()
end

-- Key Bindings > AddOns > Gather Labels.
BINDING_HEADER_GATHERLABELS = "Gather Labels"
BINDING_NAME_GATHERLABELS_SHINE = "Sparkle the nearest node on/off"

function GatherLabels_ToggleShine()
  if ns.db then ns.ToggleShine() end
end

function ns.ToggleShine()
  ns.Set("autoShine", not ns.db.autoShine)
  ns.Print("Sparkle on the nearest node " .. (ns.db.autoShine and "on." or "off."))
end
