-- Identify UI regions under the cursor and preview frame selection.
local _, UI = ...
local M, W = UI.Model, UI.Controls
local C, D = UI.FrameCatalog, UI.FrameDiscovery
local pickerLayers = UI.Style.pickerLayers
local Layers = UI.PickerLayers
local Hidden = UI.PickerHidden
local P = {}
UI.Picker = P
local function Public(value) return not M.lib.IsSecretValue(value) end
local CanRead = M.api.CanReadRegion

local function Available()
    return not P.combat and not W.InCombat() and C_System and type(C_System.GetFrameStack) == "function"
end

local function Running()
    return P.active and Available() and UI.window:IsShown()
end

local function UpdateSwitch()
    local toggle = UI.window.pick
    toggle:SetChecked(P.active == true)
    toggle:SetEnabled(Available() == true)
    if P.combat or W.InCombat() then
        toggle.help = "You can turn the frame picker on after combat."
    elseif not Available() then
        toggle.help = "Frame picking is unavailable on this client."
    else
        toggle.help = "Click a frame to select it. Click a newly added frame again to undo the addition.\n\nScroll to reach overlapping frames. Right-click for more options. Press Esc to stop picking."
    end
end

P.UpdateSwitch = UpdateSwitch

-- Borrowed arrays never escape a synchronous preview. Menu data owns its lists.
function P.Scratch(key)
    local pool = P.work
    if not pool then return {} end
    local t = pool[key]
    if not t then t = {}; pool[key] = t
    else for k in pairs(t) do t[k] = nil end end
    return t
end

local function Independent(f)
    return f == _G.PetFrame or f == _G.TargetFrameToT or f == _G.FocusFrameToT
        or f == _G.MainStatusTrackingBarContainer or f == _G.SecondaryStatusTrackingBarContainer
end
P.Independent = Independent

local automaticIgnored = {MoLibPixelPerfectFrame = true, WeakAurasFrame = true,
    WorldFrame = true, GameTooltip = true, MotionSicknessFrame = true, TimerTracker = true,
    GlobalFXBackgroundModelScene = true, GlobalFXMediumModelScene = true, GlobalFXDialogModelScene = true}

local function ReadUsable(region, explicit)
    if type(region.IsObjectType) ~= "function" or type(region.GetName) ~= "function" then return false end
    local ancestor, seen, depth = region, {}, 0
    local excluded = false
    while ancestor do
        depth = depth + 1
        if depth > 64 or seen[ancestor] then return false end
        local owned = ancestor.kongConfigOwned
        if not Public(owned) or owned or Layers.IsTooltip(ancestor) then return false end
        seen[ancestor] = true
        if type(ancestor.GetName) == "function" then
            local name = ancestor:GetName()
            if not Public(name) then return false end
            if automaticIgnored[name] or (ancestor == region and name == "ContainerFrameContainer") then
                if not explicit then return false end
                excluded = true
            end
        end
        ancestor = type(ancestor.GetParent) == "function" and ancestor:GetParent() or nil
        if not Public(ancestor) then return false end
        if ancestor and not CanRead(ancestor) then return false end
    end
    -- The picker only positions its own overlays. Anchoring restrictions
    -- on a readable target do not prevent walking or inspecting it.
    return true, excluded
end

local function Usable(region, explicit, checked)
    if not checked and not CanRead(region) then return false end
    local ok, usable, automaticExcluded = pcall(ReadUsable, region, explicit)
    return ok and Public(usable) and usable == true, automaticExcluded
end

function P.CanInspect(region, explicit)
    if not M.api.IsFrameRegion(region) or region == UIParent then return false end
    return Usable(region, explicit, true)
end

local function Finite(value)
    return Public(value) and type(value) == "number" and value > -math.huge and value < math.huge
end

local function ReadEdges(region)
    return region:GetLeft(), region:GetBottom(), region:GetWidth(), region:GetHeight()
end

local function ReadRect(region) return region:GetRect() end

local function ReadProjectedRect(region, read)
    local l, b, w, h = read(region)
    if not (Finite(l) and Finite(b) and Finite(w) and Finite(h)) or w <= 0 or h <= 0 then return end
    local owner = type(region.GetEffectiveScale) == "function" and region or region:GetParent()
    if not Public(owner) or (owner ~= region and not CanRead(owner)) then return end
    local scale, parentScale = owner:GetEffectiveScale(), UIParent:GetEffectiveScale()
    if not (Finite(scale) and Finite(parentScale)) or scale <= 0 or parentScale <= 0 then return end
    scale = scale / parentScale
    return l * scale, b * scale, w * scale, h * scale
end

local function ProjectRect(region, read)
    local ok, left, bottom, width, height = pcall(ReadProjectedRect, region, read)
    if ok and Finite(left) and Finite(bottom) and Finite(width) and Finite(height) then
        return left, bottom, width, height
    end
end

local function FrameRect(region)
    local left, bottom, width, height = ProjectRect(region, ReadEdges)
    if left then return left, bottom, width, height end
    return ProjectRect(region, ReadRect)
end

local function ReadVisibility(region) return region:IsVisible() end

local function PlayerContainer(region)
    -- Blizzard anchors this direct child to all points of PlayerFrame.
    local player = _G.PlayerFrame
    if not Public(player) or region ~= player then return end
    local ok, container = pcall(function()
        local child = region.PlayerFrameContainer
        if not Public(child) or not M.api.IsFrameRegion(child) then return end
        local parent, shown = child:GetParent(), child:IsVisible()
        if Public(parent) and parent == region and Public(shown) and shown == true then return child end
    end)
    if ok then return container end
end

-- The returned visibility is independent of whether coordinates can be read.
local function Bounds(region, includeHidden, checked)
    if not checked and not CanRead(region) then return end
    local ok, shown = pcall(ReadVisibility, region)
    local visible, container
    if ok and Public(shown) and type(shown) == "boolean" then visible = shown end
    if visible == nil then
        container = PlayerContainer(region)
        if container then visible = true end
    end
    if not visible and not includeHidden then return end
    local left, bottom, width, height = FrameRect(region)
    if not left and visible then
        container = container or PlayerContainer(region)
        if container then
            left, bottom, width, height = FrameRect(container)
        end
    end
    return left, bottom, width, height, visible
end

P.Bounds = Bounds

local function ScreenSized(width, height)
    return width >= UIParent:GetWidth() * 0.9 and height >= UIParent:GetHeight() * 0.85
end

local function PassiveScene(region)
    if type(region.GetObjectType) ~= "function" then return false end
    local kind = region:GetObjectType()
    if not Public(kind) or kind ~= "ModelScene" or type(region.IsMouseEnabled) ~= "function" then return false end
    local mouse = region:IsMouseEnabled()
    return Public(mouse) and mouse == false
end

local function ReadAlpha(region)
    local getter = region.GetEffectiveAlpha or region.GetAlpha
    return getter(region)
end

local function Rendered(region, left, bottom, width, height, visible, boundsOnly)
    if not visible or not left or left + width <= 0 or bottom + height <= 0
        or left >= UIParent:GetWidth() or bottom >= UIParent:GetHeight() then return false end
    if boundsOnly then return true end
    local ok, alpha = pcall(ReadAlpha, region)
    if not ok or not Public(alpha) or type(alpha) ~= "number" then return P.active == true end
    return alpha > 0
end

-- Discovery owns paths and their lifetime. The picker supplies its access policy.
function P.Path(region)
    return D.Path(region, P.CanInspect)
end

-- A cached path is only a hint: object fields can change during a Picker session.
local function ReadCandidate(region, explicit, preview, path, includeHidden)
    local usable, automaticExcluded = P.CanInspect(region, explicit)
    if not usable then return end
    local managed = M.api.Registered(region)
    local left, bottom, width, height, visible = Bounds(region, includeHidden, true)
    if not includeHidden and (not visible or not left and not managed) then return end
    local hidden = not visible or (includeHidden == true and not Rendered(region, left, bottom, width, height, visible, managed))
    local screenFilling = width ~= nil and ScreenSized(width, height)
    automaticExcluded = automaticExcluded or screenFilling or (not managed and PassiveScene(region))
    if automaticExcluded and not explicit then return end
    path = path or P.Path(region)
    if not Public(path) or type(path) ~= "string" then return end
    local cached = preview and P.previewPaths and P.previewPaths[region]
    local now = GetTime()
    if not (cached and cached.path == path and now - cached.time < 1) then
        local resolved, canonical = M.api.ResolvePath(path)
        if not Public(resolved) or resolved ~= region then
            if D.ForgetPath(region, path) then
                if P.previewPaths then P.previewPaths[region] = nil end
            end
            return
        end
        if includeHidden and Public(canonical) and type(canonical) == "string" then path = canonical end
        if preview then
            cached = cached or {}
            cached.path, cached.time = path, now
            P.previewPaths[region] = cached
        end
    end
    return {region = region, path = path, explicit = explicit, automaticExcluded = automaticExcluded,
        hidden = hidden, screenFilling = screenFilling}
end

local function Candidate(region, explicit, preview, path, includeHidden)
    if not Public(region) or not region then return end
    local ok, item = pcall(ReadCandidate, region, explicit, preview, path, includeHidden)
    return ok and item or nil
end

local ObjectName = D.Name
P.SearchName = ObjectName
P.FieldPath = D.FieldPath

function P.SearchCandidate(region, path)
    local item = Candidate(region, true, false, path, true)
    if item then return D.Classify(item) end
end

local function PrettyPath(path)
    return path and path:gsub('%["([%a_][%w_]*)"%]', ".%1"):gsub("^%.", "") or ""
end

local function Name(region)
    local name = ObjectName(region)
    if name then return name end
    local path = P.Path(region)
    return path and (path:match('%["([^"\\]+)"%]$') or path:match("%.([%a_][%w_]*)$") or PrettyPath(path)) or "Unresolved region"
end

local function Describe(item)
    if not CanRead(item.region) then return "Unavailable region" end
    local ok, kind = pcall(function() return item.region:GetObjectType() end)
    local description = ok and Public(kind) and type(kind) == "string" and kind or "Region"
    return ObjectName(item.region) and description or "Unnamed " .. description
end

local function NewHighlight(fill, border)
    local overlay = W.Frame("Frame", UIParent)
    overlay:SetFrameStrata(pickerLayers.strata)
    overlay:EnableMouse(false); overlay:EnableMouseWheel(false)
    W.Backdrop(overlay, fill, border)
    overlay:Hide()
    return overlay
end

local function EnsureHighlight()
    if not P.highlight then
        P.highlight = NewHighlight(W.colors.pickerSelection, W.colors.pickerBorder)
    end
end

local function PaintRect(overlay, left, bottom, width, height)
    if left ~= overlay.left or bottom ~= overlay.bottom or width ~= overlay.width or height ~= overlay.height then
        overlay:ClearAllPoints()
        overlay:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, bottom)
        overlay:SetSize(width, height)
        overlay.left, overlay.bottom, overlay.width, overlay.height = left, bottom, width, height
    end
    overlay:Show()
end

local function PaintOverlay(overlay, region)
    if not region then overlay:Hide(); return end
    local box = Hidden.Box(region)
    if box then return PaintRect(overlay,box.l,box.b,box.w,box.h) end
    local left, bottom, width, height, visible = Bounds(region)
    if not Rendered(region, left, bottom, width, height, visible, M.api.Registered(region)) then
        overlay:Hide()
        return
    end
    PaintRect(overlay, left, bottom, width, height)
end

local staged, freeOverlays = {}, {}

local function UpdateStagedOverlays()
    for region, overlay in pairs(staged) do
        if not P.active or not UI.pendingByRegion[region] then
            overlay:Hide()
            staged[region] = nil
            freeOverlays[#freeOverlays + 1] = overlay
        end
    end
    if not P.active then return end
    for region in pairs(UI.pendingByRegion) do
        local overlay = staged[region]
        if not overlay then
            overlay = table.remove(freeOverlays)
            if not overlay then
                local r, g, b = unpack(W.colors.accent)
                overlay = NewHighlight({r, g, b, .20}, {r, g, b, .85})
                overlay:SetFrameLevel(pickerLayers.staged)
            end
            staged[region] = overlay
        end
        PaintOverlay(overlay, region)
    end
end

local function PaintHighlight(region)
    if region then EnsureHighlight() end
    if P.highlight then PaintOverlay(P.highlight, not (P.active and region and staged[region]) and region or nil) end
end

-- Only this owned overlay changes. Previewing never changes the confirmed selection.
local function Highlight(region, explicit, preview)
    local candidate = region and Candidate(region, explicit or (region == P.selected and P.selectedExplicit), preview, nil, Hidden.Box(region) ~= nil)
    PaintHighlight(candidate and region)
end

local highlightElapsed = 0
local function FollowConfigFrame(_, elapsed)
    highlightElapsed = highlightElapsed + elapsed
    if highlightElapsed >= .15 then
        highlightElapsed = 0
        P.RefreshConfigHighlight()
    end
end

local function PaintExtendedOutline(area)
    if area and M.api.MouseoverAreaSpace then
        local ok, _, _, width, height = pcall(M.api.MouseoverAreaSpace)
        if ok and width then
            if not P.extendedOutline then
                local r, g, b = unpack(W.colors.accent)
                P.extendedOutline = NewHighlight(W.colors.transparent, {r, g, b, .65})
                P.extendedOutline:SetFrameStrata("HIGH")
                P.extendedOutline:SetFrameLevel(7499)
            end
            PaintRect(P.extendedOutline, area.x * width, area.y * height, area.w * width, area.h * height)
            return
        end
    end
    if P.extendedOutline then P.extendedOutline:Hide() end
end

-- Leave the highlight to the active picker while it tracks the cursor or shows
-- a menu. In the editor, search preview takes priority over sidebar hover and selection.
-- Keep a separate pool so a group preview never changes picker selection.
-- Membership includes unapplied edits. Repaint only on inspector refresh.
local groupOverlays = {}
local function GroupHighlight(id)
    local used = 0
    if id then
        for _, entry in ipairs(UI.entries) do
            if entry.region and not UI.removals[UI.EntryKey(entry)]
                and UI.MouseoverGroups.Contains(entry, id) and P.CanInspect(entry.region, true) then
                used = used + 1
                local overlay = groupOverlays[used]
                if not overlay then
                    overlay = NewHighlight(W.colors.pickerSelection, W.colors.pickerBorder)
                    overlay:SetFrameStrata("HIGH")
                    overlay:SetFrameLevel(7500)
                    groupOverlays[used] = overlay
                end
                PaintOverlay(overlay, entry.region)
            end
        end
    end
    for i = used+1, #groupOverlays do groupOverlays[i]:Hide() end
end

function P.RefreshConfigHighlight()
    if P.active and (not P.paused or P.menu and P.menu:IsShown()) then return end
    local window = UI.window
    local region, group
    local popup = W.TopPopup()
    if window and window:IsShown() and not P.combat and not W.InCombat() and not (UI.Sidebar.gesture and UI.Sidebar.gesture.started)
        and (not popup or popup == (UI.FrameSearch and UI.FrameSearch.results)) then
        if UI.groupView and not P.active and not P.searchPreview then group = UI.MouseoverGroups.selected end
        local item = P.searchPreview
        if item then
            local candidate = P.SearchCandidate(item.region, item.path)
            region = candidate and candidate.region
        end
        if not region then
            local hovered = P.sidebarHover
            local entry = hovered and hovered.entry or UI.selected
            local target = entry and entry.region
            if target and not UI.removals[UI.EntryKey(entry)] and P.CanInspect(target, true) then region = target end
        end
    end
    GroupHighlight(group)
    PaintHighlight(region)
    local visibility = UI.Visibility
    local area = not P.combat and not W.InCombat() and visibility and visibility.UpdateExtendedArea and visibility.UpdateExtendedArea()
    PaintExtendedOutline(region and UI.selected and UI.selected.region == region and area)
    if P.active then return end
    if P.highlight then
        if P.highlight:GetFrameStrata() ~= "HIGH" then
            P.highlight:SetFrameStrata("HIGH")
            P.highlight:SetFrameLevel(7500)
        end
    end
    local follow = window and window:IsShown() and (area or P.highlight and P.highlight:IsShown())
    if follow and not P.configFollow then P.configFollow = W.Frame("Frame", window) end
    if P.configFollow then P.configFollow:SetScript("OnUpdate", follow and FollowConfigFrame or nil) end
end

function P.SearchPreview(item)
    P.searchPreview = item
    P.RefreshConfigHighlight()
end

function P.SidebarHover(row)
    if row or P.sidebarHover then
        P.sidebarHover = row
        P.RefreshConfigHighlight()
    end
end

local recentChat = {}
local function Chat(message)
    message = message:gsub("|", "||"):gsub("%c", " ")
    local now = GetTime()
    if recentChat[message] and now - recentChat[message] < 3 then return end
    for recent, sent in pairs(recentChat) do
        if now - sent >= 3 then recentChat[recent] = nil end
    end
    recentChat[message] = now
    print(W.ColorText(W.colors.accent, "Kong") .. " " .. message)
end

function P.SyncSelection()
    if not Running() then return end
    local entry = UI.selected
    P.selected = entry and not UI.removals[UI.EntryKey(entry)] and entry.region or nil
    P.selectedExplicit = P.selected ~= nil
    UpdateStagedOverlays()
end

function P.Select(region, explicit, path, includeHidden)
    if not Running() then return end
    if M.api.IsReservedRegion(region) then Chat("This frame is reserved by Blizzard."); return end
    local item = Candidate(region, explicit, false, path, includeHidden)
    if not item then return end
    local entry, reason = UI.PickRegion(region, item.path, nil, true)
    if not Running() then return end
    if not entry then
        if reason then Chat(reason) end
        return
    end
    P.hover = nil
    UI.Sidebar.Reveal(entry)
    Highlight(region, explicit)
end

local function MenuHighlight()
    if not Running() then return end
    local ref = P.menuRef
    Highlight(ref or P.selected, ref and P.menuExplicit, true)
end

function P.CloseMenu()
    P.menuRef, P.menuExplicit = nil, nil
    W.HideTooltip()
    if P.menu then
        P.menu.filter:ClearFocus()
        P.menu:StopMovingOrSizing()
        P.menu:Hide()
        P.menu.items, P.menu.action = nil, nil
        P.menu.filter:SetText("")
        for _, row in ipairs(P.menu.rows) do
            row:Hide()
            row.item, row.action, row.help = nil, nil, nil
            row.label:SetText("")
            row.context:SetText("")
        end
        for _, label in ipairs(P.menu.headings) do label:Hide() end
    end
    if Running() then Highlight(P.selected) end
end

local function ReadParent(region) return region:GetParent() end

-- Only automatic picks use these boundaries. Explicit inspection always
-- retains the original objects, including unnamed regions and map pins.
local function Closed(f)
    if f == PlayerFrame or f == TargetFrame or f == FocusFrame or f == PetFrame
        or f == TargetFrameToT or f == FocusFrameToT or f == PartyFrame
        or f == CompactPartyFrame or f == BossTargetFrameContainer then return true end
    local name = ObjectName(f)
    return name and name:match("^Boss%d+TargetFrame$") and _G[name] == f and not BossTargetFrameContainer
end

local function Button(f)
    local value = f:IsObjectType("Button")
    return Public(value) and value == true
end

-- Explicit targets are resolved before walking the minimap. An addon may
-- reparent these objects while leaving the original Blizzard field intact.
local mapPaths = {
    "Minimap", "MinimapCluster.IndicatorFrame.MailFrame", "MiniMapMailFrame",
    "MinimapCluster.Tracking.Button", "MiniMapTracking", "MinimapCluster.ZoneTextButton",
    "MinimapZoneTextButton", "TimeManagerClockButton", "QueueStatusButton",
    "MiniMapBattlefieldFrame", "Minimap.ZoomIn", "Minimap.ZoomOut",
    "MinimapBackdrop.ExternalEventURLButton",
}
local mapNames = {
    MinimapZoomIn=true, MinimapZoomOut=true, MinimapToggleButton=true,
    GameTimeFrame=true, MiniMapWorldMapButton=true, ExpansionLandingPageMinimapButton=true,
}

local function Seed(state, f, priority)
    if not Public(f) or not CanRead(f) or f == MinimapCluster then return end
    if not state.rank[f] then state.list[#state.list+1] = f end
    state.rank[f] = math.max(priority, state.rank[f] or 0)
end

local function RegisteredButtons(state)
    if not LibStub or not LibStub.GetLibrary then return end
    local lib = LibStub:GetLibrary("LibDBIcon-1.0", true)
    if not lib or not lib.GetButtonList or not lib.GetMinimapButton then return end
    local names = lib:GetButtonList()
    if not Public(names) or type(names) ~= "table" then return end
    for i=1,math.min(256,#names) do
        if Public(names[i]) and type(names[i]) == "string" then
            local ok,f = pcall(lib.GetMinimapButton,lib,names[i])
            if ok then Seed(state,f,3) end
        end
    end
end

local function MergeControlPaths()
    -- Merge shared controls once per editor session. Resolve the objects
    -- again on each refresh because addons can replace them.
    if not mapPaths.merged and M.api.MinimapControlNames then
        local known = {}
        for _, path in ipairs(mapPaths) do known[path] = true end
        for path in M.api.MinimapControlNames():gmatch("%S+") do
            if not known[path] and not mapNames[path] then mapPaths[#mapPaths+1] = path end
        end
        mapPaths.merged = true
    end
end

function P.MapSeeds()
    local now = GetTime()
    local old = P.mapSession
    if old and now < old.expires then return old.list end
    local state = {list={}, rank={}, discovered=old and old.discovered or {}, expires=now+.75}
    P.mapSession = state
    MergeControlPaths()
    for _,path in ipairs(mapPaths) do
        local ok,f,canonical = pcall(M.api.ResolvePath,path)
        if ok and Public(f) and CanRead(f) and Public(canonical) and type(canonical) == "string" then
            Seed(state,f,f == Minimap and 1 or 4)
            if C.Find(canonical,f,ObjectName(f)) then P.catalog[f] = canonical end
            D.ForgetMiss(f)
        end
    end
    for name in pairs(mapNames) do Seed(state,_G[name],4) end
    pcall(RegisteredButtons,state)
    return state.list
end

-- Returns a priority, never an address. The normal resolver must still
-- validate the candidate before it can be highlighted or selected.
local function MapControl(f, related)
    if f == Minimap then return 1 end
    if f == MinimapCluster or not CanRead(f) then return end
    local state = P.mapSession
    local known = state and state.rank[f]
    if known then return known end
    if related and P.catalog and P.catalog[f] then return 4 end
    if not Button(f) then return end
    local name = ObjectName(f)
    if name and mapNames[name] then return 4 end
    if name and name:match("^LibDBIcon10_.+") then return 3 end
    if f.pinTemplate or f.dataProvider or f.GetPinTemplate or f.pinID or f.mapID then return end
    local lower = name and name:lower() or ""
    if lower:find("pin",1,true) or lower:find("node",1,true) or lower:find("marker",1,true)
        or lower:find("gather",1,true) or lower:find("quest",1,true) then return end
    local movable = f.IsMovable and f:IsMovable()
    local launcher = lower:find("minimapbutton",1,true) or lower:find("minimapicon",1,true)
    if not launcher and (not Public(movable) or not movable) then return end
    if not related and not launcher then
        local _, anchor = f:GetPoint(1)
        if not Public(anchor) or (anchor ~= Minimap and anchor ~= MinimapCluster) then return end
    end
    local l,b,w,h = Bounds(f)
    local ml,mb,mw,mh = Bounds(Minimap)
    if not l or not ml or w > mw*.5 or h > mh*.5 then return end
    local dx = (2*(l-ml)+w)/mw-1
    local dy = (2*(b-mb)+h)/mh-1
    if dx*dx+dy*dy >= .74 then return 2 end
end

function P.MapRank(f, related)
    local ok, rank = pcall(MapControl,f,related)
    if ok then return rank end
end

local function AnchoredToMap(f)
    if not CanRead(f) or not f.GetPoint then return false end
    local ok,_,anchor = pcall(f.GetPoint,f,1)
    return ok and Public(anchor) and anchor and (anchor == Minimap or anchor == MinimapCluster)
end

-- Promote a cursor hit to a useful ancestor. At the minimap boundary prefer a
-- catalog target or ranked control before falling back to the map itself.
local function Automatic(f)
    local current, button, control, curated, mapTarget = f
    for i=1,64 do
        if not current or current == UIParent then
            if not curated and button and AnchoredToMap(button) and not P.MapRank(button,true) then
                return Minimap or MinimapCluster
            end
            return curated or button or f
        end
        if not CanRead(current) or current.kongConfigOwned or Layers.IsTooltip(current) then return end
        if Closed(current) then return current end
        if current == Minimap or current == MinimapCluster then
            if mapTarget then return mapTarget end
            if control and P.MapRank(control,true) then return control end
            return current
        end
        local isButton = Button(current)
        if P.catalog and P.catalog[current] and current ~= StatusTrackingBarManager then
            mapTarget = mapTarget or current
            if (current == f or isButton) and not curated then curated = current end
        end
        if isButton then button, control = current,current end
        current = current:GetParent()
        if not Public(current) then return end
    end
end

function P.AutoOwner(f)
    local ok, owner = pcall(Automatic,f)
    if ok then return owner end
end

local function Terminal(f)
    return Closed(f) or Button(f)
end

function P.Terminal(f)
    local ok, terminal = pcall(Terminal,f)
    return not ok or terminal
end

-- Sample with the capture active and keep stack order. Some unit-frame stacks
-- only expose the child under the cursor, so also offer its managing ancestor.
function P.StackCandidates(preview, includeOther)
    local candidates = preview and P.Scratch("candidates") or {}
    local seen, checkedParents = P.Scratch("seen"), P.Scratch("parents")
    local x, y = W.CursorPosition()
    local others = includeOther and {} or nil
    if not C_System or type(C_System.GetFrameStack) ~= "function" then
        return candidates, "Frame Stack selection is unavailable on this client."
    end
    local ok, stack = pcall(C_System.GetFrameStack)
    if not ok or not Public(stack) or type(stack) ~= "table" then
        Highlight(P.selected, nil, preview)
        return candidates, "The client could not provide a readable Frame Stack. Try Refresh."
    end
    local function Add(region)
        if not includeOther then
            region = P.AutoOwner(region)
            if not region then return end
        end
        if seen[region] or Hidden.Box(region) then return end
        seen[region] = true
        local item = Candidate(region, includeOther, preview)
        if not item then return end
        if region == _G.StatusTrackingBarManager then
            if not includeOther then return end
            item.automaticExcluded = true
        end
        local list = item.automaticExcluded and others or candidates
        item.explicit = item.automaticExcluded == true
        list[#list + 1] = item
    end
    -- Transparent hosts can own independently visible, ID-addressed windows.
    local function AddWindows(host)
        if not host.GetNumChildren or not host.GetChildren then return end
        local alpha = ReadAlpha(host)
        if not Public(alpha) or alpha ~= 0 then return end
        local n = host:GetNumChildren()
        if not Finite(n) or n < 1 or n > 256 then return end
        local x, y = W.CursorPosition()
        if not x then return end
        for _, f in ipairs({host:GetChildren()}) do
            if Public(f) and not seen[f] and CanRead(f) then
                local id = f:GetID()
                if Finite(id) and id > 0 then
                    local l, b, w, h = Bounds(f)
                    if l and x >= l and x <= l+w and y >= b and y <= b+h then Add(f) end
                end
            end
        end
    end
    local function ReadID(f) return f:GetID() end
    -- Supplement cursor hits with eligible ancestors under the pointer. Stop on a
    -- previously checked chain because multiple hits can share the same parents.
    local function AddParents(region)
        for _ = 1, 64 do
            if checkedParents[region] or not CanRead(region) then return end
            checkedParents[region] = true
            local ok, parent = pcall(ReadParent, region)
            if not ok or not Public(parent) or not parent or parent == UIParent then return end
            if not seen[parent] and CanRead(parent) then
                local success, id = pcall(ReadID, parent)
                if Independent(parent) or (P.catalog and P.catalog[parent]) or M.api.Registered(parent) or (success and Finite(id) and id > 0) then
                    local l, b, w, h = Bounds(parent)
                    if x and l and x >= l and x <= l+w and y >= b and y <= b+h then Add(parent) end
                end
            end
            region = parent
        end
    end
    -- Bound processing of untrusted API results without global scans.
    local readable = pcall(function()
        for index = 1, 2048 do
            local region = stack[index]
            if not Public(region) then
                -- Secret entries are skipped before comparisons or table indexing.
            elseif region == nil then break
            else
                Add(region)
                AddParents(region)
                if includeOther then
                    local owner = P.AutoOwner(region)
                    if owner then Add(owner) end
                end
            end
        end
    end)
    if readable then
        for i = 1, #candidates do pcall(AddWindows, candidates[i].region) end
    end
    if not readable then return {}, "The client returned an inaccessible Frame Stack." end
    return candidates, nil, others
end

function P.WalkChildren(root, visit, yieldStep, framesOnly)
    local seen, visited, limited = {}, 0, false
    local function Branch(region, depth)
        if depth > 8 or visited >= 256 then limited = true; return end
        if not Public(region) or not region or seen[region] or not Usable(region, true) then return end
        if yieldStep then yieldStep() end
        seen[region], visited = true, visited + 1
        if visit(region, depth) == false then limited = true; return false end
        if framesOnly and P.Terminal(region) then return end
        local children = D.Children(region, framesOnly, depth == 0)
        if children.limited then limited = true end
        for _, child in ipairs(children) do
            if Branch(child, depth + 1) == false then return false end
            if visited >= 256 then limited = true; break end
        end
    end
    Branch(root, 0)
    return limited
end

-- Only cache membership. Visibility is sampled once per menu opening.
local function Visibility(f)
    local l,b,w,h,visible = Bounds(f,true)
    if visible == false then return 2 end
    if l and (l+w<=0 or b+h<=0 or l>=UIParent:GetWidth() or b>=UIParent:GetHeight()) then return 2 end
    local ok,a = pcall(ReadAlpha,f)
    if not ok or not Public(a) or type(a) ~= "number" then return 1 end
    if a <= 0 then return 2 end
    if not l or not visible then return 1 end
    return 0
end

local function Rank(items)
    for i,item in ipairs(items) do
        local f = item.region
        local state = Visibility(f)
        item.hidden, item.unknown = state==2, state==1
        D.Classify(item)
        local kind = M.api.Registered(f) and 0 or item.namedFrame and 1 or item.frame and 2 or 3
        item.rank = item.standard and -1 or item.automaticExcluded and 20 or (item.technical and 8 or 0) + state*4+kind
        item.distance = item.depth or item.ancestorDepth or 0
        item.sequence = i
    end
    table.sort(items,function(a,b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        if a.distance ~= b.distance then return a.distance < b.distance end
        if a.standard and b.standard and a.standard.order ~= b.standard.order then
            return a.standard.order < b.standard.order
        end
        return a.sequence < b.sequence
    end)
    return items
end

local function Boundary(f)
    return P.catalog and P.catalog[f] or Independent(f)
end

-- Seed known descendants before a large decorative subtree can consume
-- the budget. Stop at catalog entries and expand them only on demand.
local function Discover(root)
    local nodes, seen = {}, {[root]=true}
    local function Queue(f,d)
        if seen[f] then return end
        if #nodes >= 256 then nodes.limited=true; return end
        seen[f]=true
        nodes[#nodes+1]={region=f,depth=d}
    end
    for _, node in ipairs(D.Curated(root)) do Queue(node.region, node.depth) end
    local function Expand(f,d)
        local list=D.Children(f, false, d == 0)
        if list.limited then nodes.limited=true end
        for _,child in ipairs(list) do Queue(child,d+1) end
    end
    Expand(root,0)
    local i=1
    while i<=#nodes and #nodes<256 do
        local node=nodes[i]
        if node.depth<8 and not Boundary(node.region) and Usable(node.region,true) then
            Expand(node.region,node.depth)
        end
        i=i+1
    end
    nodes.limited=nodes.limited or i<=#nodes
    return nodes
end

function P.ChildCandidates(root, inspect)
    if not Running() or not CanRead(root) then return {} end
    local cache = D.Snapshot(root)
    if not cache.menu then cache.menu = Discover(root) end
    local nodes = cache.menu
    local items={}
    for _,node in ipairs(nodes) do
        local d=D.Distance(node.region,root,P.catalog)
        local item=d and inspect(node.region)
        if item then item.depth=d;items[#items+1]=item end
    end
    Rank(items)
    items.limited=nodes.limited or #items>128
    for i=#items,129,-1 do items[i]=nil end
    return items
end

-- Keep traversal independent of eligibility. Hidden and unaddressable
-- wrappers can contain controls which become available later.
function P.Branch(owner)
    local frames, seen = {}, {[owner]=true}
    local function Include(f)
        if not seen[f] then frames[#frames+1]=f; seen[f]=true end
    end
    if owner == MinimapCluster then
        for _,f in ipairs(P.MapSeeds()) do Include(f) end
    end
    -- Catalog descendants do not compete with decorative objects for the
    -- bounded traversal budget. Closed units remain a hard boundary.
    for f in pairs(P.catalog or {}) do
        if not seen[f] then
            local parent = f
            for i=1,8 do
                if not CanRead(parent) then break end
                local ok,v = pcall(ReadParent,parent)
                if not ok or not Public(v) or not v or v == UIParent then break end
                if v == owner then
                    if P.AutoOwner(f) == f then Include(f) end
                    break
                end
                parent = v
            end
        end
    end
    P.WalkChildren(owner, function(f, level)
        if level > 0 and not seen[f] and P.AutoOwner(f) == f then Include(f) end
    end, nil, true)
    return frames
end

function P.BranchItem(f, preview)
    if f ~= _G.StatusTrackingBarManager then return Candidate(f, false, preview) end
end

local function Cursor()
    local x, y = W.CursorPosition()
    return x or 0, y or 0
end

local function SyncKeyboard()
    local receive = Running() and not W.focusedEdit and not W.TopPopup() and not UI.Sidebar.gesture
    if P.keyboard ~= receive then
        P.keyboard = receive
        W.SetKeyboardReceiver(P.capture, receive)
    end
end

local function Icon(texture, atlas, tone)
    texture:Hide()
    texture:SetVertexColor(unpack(W.colors.muted))
    if texture.SetDesaturated then pcall(texture.SetDesaturated, texture, false) end
    if not atlas or not texture.SetAtlas or not C_Texture or type(C_Texture.GetAtlasInfo) ~= "function" then return false end
    local ok, info = pcall(C_Texture.GetAtlasInfo, atlas)
    if not ok or not Public(info) or not info then return false end
    if not pcall(texture.SetAtlas, texture, atlas, false) then return false end
    if texture.SetDesaturated then
        local neutral, applied = pcall(texture.SetDesaturated, texture, true)
        if not neutral or applied == false then return false end
    else
        -- Omit potentially colored artwork when this client cannot neutralize it.
        return false
    end
    texture:SetVertexColor(unpack(tone)); texture:Show()
    return true
end

local function MatchText(text, query)
    local first, last
    if query ~= "" then first, last = text:lower():find(query, 1, true) end
    local function Escape(value) return (value:gsub("|", "||")) end
    if first then
        return Escape(text:sub(1, first - 1)) .. W.ColorText(W.colors.accent, Escape(text:sub(first, last)))
            .. Escape(text:sub(last + 1))
    end
    return Escape(text)
end

local function MenuItems(items, query)
    if query == "" then return items end
    local matches, heading = {}
    local standardQuery = C.Query(query)
    for _, item in ipairs(items) do
        if item.heading then
            heading = item
        elseif item.back or item.menuText:find(query, 1, true)
            or (item.standard and standardQuery.key ~= "" and C.Match(item.standard, standardQuery)) then
            if heading then matches[#matches + 1] = heading; heading = nil end
            matches[#matches + 1] = item
        end
    end
    return matches
end

-- Match the existing selection path, including a saved entry whose
-- region is currently unavailable. Navigation rows have no frame action.
local function ShowVerb(row, item)
    if not item.region or item.navigate or item.disabled then
        row.verb:Hide()
        return false
    end
    local configured = UI.Sidebar.configured
    local existing = UI.pendingByRegion[item.region] or M.api.Registered(item.region)
        or configured and (configured[item.region] or configured[UI.Sidebar.Key(item.path)])
    row.verb:SetText(existing and "Select" or "Add")
    row.verb:Show()
    return true
end

local function PaintMenu(menu, opening)
    local query = menu.filter:GetText():lower():match("^%s*(.-)%s*$")
    local items = MenuItems(menu.items, query)
    local headingStep, rowStep = 22, 36
    local total = 0
    for _, item in ipairs(items) do total = total + (item.heading and headingStep or rowStep) end
    local empty = #items == 0 or #items == 1 and items[1].back and query ~= ""
    if empty then total = total + 24 end
    -- Filtering changes the usable row width without moving the menu under the cursor.
    if opening then
        local height = math.max(1, math.min(84 + math.max(62, total), 504, UIParent:GetHeight() - 16))
        menu:SetSize(menu.width, height)
    end
    local width = W.SizeMenuContent(menu.scroll, menu.width - 12, total, menu:GetHeight() - 78)
    local y, rowCount, headingCount = 0, 0, 0
    for _, item in ipairs(items) do
        if item.heading then
            headingCount = headingCount + 1
            local label = menu.headings[headingCount]
            if not label then label = W.Label(menu.scroll.content, "", "section"); menu.headings[headingCount] = label end
            label:ClearAllPoints(); label:SetPoint("TOPLEFT", 8, -y - 4)
            label:SetWidth(width - 8); label:SetHeight(16); label:SetText(item.heading); label:Show()
            y = y + headingStep
        else
            rowCount = rowCount + 1
            local row = menu.rows[rowCount]
            if not row then
                row = W.Button(menu.scroll.content, "", width, function(self)
                    if not Running() then return end
                    local chosen, callback = self.item, self.action
                    P.CloseMenu()
                    if chosen and chosen.navigate then chosen.navigate()
                    elseif chosen and chosen.region then callback(chosen) end
                end, nil, "flat")
                row:RegisterForClicks("LeftButtonUp")
                row:SetHeight(34)
                row.label:SetHeight(14); row.label:SetJustifyH("LEFT")
                -- A label leaves selection on the row and navigation on the arrow.
                row.verb = W.Label(row, "", nil, W.colors.accent)
                row.verb:SetPoint("RIGHT", -32, 0)
                row.verb:SetWidth(46)
                row.verb:SetJustifyH("CENTER")
                row.context = W.Label(row, "", nil, W.colors.muted)
                row.context:SetHeight(12); row.context:SetWordWrap(false)
                row.icon = row:CreateTexture(nil, "ARTWORK")
                row.icon:SetSize(14, 14); row.icon:SetPoint("LEFT", 8, 0)
                row.nextIcon = W.Frame("Frame", row)
                row.nextIcon:SetSize(14, 14); row.nextIcon:SetPoint("RIGHT", -6, 0)
                W.SubmenuArrow(row.nextIcon, row)
                row:EnableMouseWheel(true)
                row:SetScript("OnMouseWheel", function(_, delta) menu:GetScript("OnMouseWheel")(menu, delta) end)
                row:HookScript("OnEnter", function(self)
                    if not Running() then return end
                    if self.item and self.item.region then Highlight(self.item.region, self.item.explicit)
                    else MenuHighlight() end
                end)
                row:HookScript("OnLeave", function()
                    if P.active then MenuHighlight() end
                end)
                menu.rows[rowCount] = row
            end
            local selected = item.region ~= nil and (item.region == P.selected or UI.pendingByRegion[item.region] ~= nil)
            row:SetEnabled(not item.disabled)
            local tone = item.disabled and W.colors.disabled or selected and W.colors.accent or W.colors.muted
            local left = Icon(row.icon, selected and "common-icon-checkmark" or item.parent and "common-dropdown-icon-back"
                or item.back and "common-dropdown-icon-back" or nil, tone)
            local right = item.navigate and not item.back
            row.nextIcon:SetShown(not not right)
            if item.expand and not row.arrow then
                local arrow=W.Button(row, "", 26, function()
                    local open=row.item and row.item.expand
                    if open and Running() then open() end
                end, "Browse children", "flat")
                W.SubmenuArrow(arrow)
                arrow:RegisterForClicks("LeftButtonUp")
                arrow:SetHeight(30)
                arrow:SetPoint("RIGHT",-2,0)
                arrow:EnableMouseWheel(true)
                arrow:SetScript("OnMouseWheel",function(_,d) menu:GetScript("OnMouseWheel")(menu,d) end)
                arrow:HookScript("OnEnter", function()
                    if Running() and row.item then Highlight(row.item.region,row.item.explicit) end
                end)
                arrow:HookScript("OnLeave",MenuHighlight)
                row.arrow=arrow
            end
            if row.arrow then row.arrow:SetShown(item.expand~=nil) end
            local inset = ShowVerb(row, item) and 82 or (right or item.expand) and 32 or 8
            row.item, row.action = item, menu.action
            row.help = item.region and (item.menuName .. "\n" .. item.path .. "\n" .. item.menuContext):gsub("|", "||")
                or item.help
            if item.region then row.help = UI.Compatibility.FrameHelp(item.region, item.path, row.help) end
            row.label:ClearAllPoints(); row.label:SetPoint("TOPLEFT", left and 28 or 8, -3)
            row.label:SetPoint("TOPRIGHT", -inset, -3)
            local nameWidth = width - (left and 28 or 8) - inset
            row.label:SetText(MatchText(UI.Sidebar.FitPath(item.menuName, nil, nameWidth), query))
            row.context:ClearAllPoints(); row.context:SetPoint("BOTTOMLEFT", left and 28 or 8, 3)
            row.context:SetPoint("BOTTOMRIGHT", -inset, 3)
            row.context:SetText(MatchText(UI.Sidebar.FitPath(item.menuContext, nil, nameWidth), query))
            row:ClearAllPoints(); row:SetPoint("TOPLEFT", 0, -y)
            row:SetWidth(width); W.Selected(row, selected); row:Show()
            y = y + rowStep
        end
    end
    for index = rowCount + 1, #menu.rows do menu.rows[index]:Hide(); menu.rows[index].item, menu.rows[index].action = nil, nil end
    for index = headingCount + 1, #menu.headings do menu.headings[index]:Hide() end
    menu.empty:SetShown(empty)
    menu.empty:SetPoint("TOPLEFT", 8, -y - 4)
    menu.scroll:SetVerticalScroll(0); menu.scroll.bar:SetValue(0)
end

local function CreateMenu()
    local menu = W.Frame("Frame", UIParent)
    menu:SetFrameStrata(pickerLayers.menuStrata)
    menu:SetFrameLevel(pickerLayers.menu)
    menu:SetClampedToScreen(true); menu:EnableMouse(true); menu:EnableMouseWheel(true); menu:SetMovable(true)
    W.MenuBackdrop(menu)
    local header = W.Frame("Frame", menu)
    header:SetPoint("TOPLEFT", 8, -4); header:SetPoint("TOPRIGHT", -94, -4)
    header:SetHeight(25); header:EnableMouse(true); header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function() menu:StartMoving() end)
    header:SetScript("OnDragStop", function()
        menu:StopMovingOrSizing()
        P.menuPosition = {x = menu:GetLeft(), y = menu:GetTop()}
    end)
    W.Tooltip(header, "Drag to move the frame menu")
    menu.title = W.Label(header, "", "section")
    menu.title:SetPoint("LEFT", 3, 0); menu.title:SetPoint("RIGHT", -3, 0); menu.title:SetWordWrap(false)
    local refresh = W.Button(menu, "Refresh", 74, function()
        P.Refresh()
        Chat("Frame Stack refreshed. Right-click a frame to inspect it again.")
    end, "Clear cached frame paths and children", "flat")
    refresh:SetPoint("TOPRIGHT", -10, -5)
    menu.filter = W.SidebarSearch(menu, "Filter Frame Stack")
    menu.filter:SetPoint("TOPLEFT", 10, -34); menu.filter:SetPoint("TOPRIGHT", -10, -34)
    menu.filter:HookScript("OnTextChanged", function()
        if menu.items and menu:IsShown() then PaintMenu(menu) end
    end)
    menu.filter:HookScript("OnEditFocusGained", SyncKeyboard)
    menu.filter:HookScript("OnEditFocusLost", SyncKeyboard)
    menu.filter:SetScript("OnEscapePressed", P.CloseMenu)
    menu.scroll = W.Scroll(menu)
    menu.scroll:SetPoint("TOPLEFT", 6, -72); menu.scroll:SetPoint("BOTTOMRIGHT", -6, 6)
    menu:SetScript("OnMouseWheel", function(_, delta) menu.scroll:GetScript("OnMouseWheel")(menu.scroll, delta) end)
    menu.empty = W.Label(menu.scroll.content, "No matching frames", "placeholder")
    menu.rows, menu.headings = {}, {}
    menu:Hide()
    return menu
end

local function ExcludedLast(items)
    local ordered, tail, heading, grouped = {}, {}, nil, false
    for _, item in ipairs(items) do
        if item.heading then
            heading, grouped = item, true
        elseif item.automaticExcluded and not item.standard then
            tail[#tail + 1] = item
        else
            if heading then ordered[#ordered + 1], heading = heading, nil end
            ordered[#ordered + 1] = item
        end
    end
    if #tail > 0 and grouped then ordered[#ordered + 1] = {heading = "OTHER FRAMES & REGIONS"} end
    for _, item in ipairs(tail) do ordered[#ordered + 1] = item end
    return ordered
end

-- Pause live picking while the menu owns selection. Measure the filtered rows
-- before choosing a side of the origin and clamping the menu to the screen.
function P.OpenMenu(items, title, action, origin)
    if not Running() then return end
    P.Pause()
    P.CloseMenu()
    P.menuRef, P.menuExplicit = origin and origin.reference, origin and origin.explicit
    P.menu = P.menu or CreateMenu()
    local menu = P.menu
    -- Keep the menu stable during filtering and only grow while browsing children.
    local maximum = math.max(1, math.min(458, UIParent:GetWidth() - 16))
    local width = math.min(maximum, math.max(300, P.browseWidth or 0))
    if not menu.measure then
        menu.measure = W.Label(menu, "")
        menu.measure:SetWordWrap(false)
        menu.measure:Hide()
    end
    items = ExcludedLast(items)
    menu.width, menu.items, menu.action = width, items, action
    menu.title:SetText(title)
    menu.filter:SetText("")
    for _, item in ipairs(items) do
        if not item.heading then
            if item.region then
                local _, parent = UI.Sidebar.FrameParts(PrettyPath(item.path))
                item.standard = item.standard or C.Find(item.path, item.region, ObjectName(item.region))
                item.menuName = item.standard and item.standard.name or UI.Sidebar.FrameParts(Name(item.region))
                item.menuContext = Describe(item)
                if M.api.Registered(item.region) then item.menuContext = item.menuContext .. " - Managed"
                elseif UI.pendingByRegion[item.region] then item.menuContext = item.menuContext .. " - Pending" end
                if item.hidden then item.menuContext = item.menuContext .. " - Hidden"
                elseif item.unknown then item.menuContext = item.menuContext .. " - Visibility unknown" end
                if parent then item.menuContext = item.menuContext .. " - " .. parent end
                item.menuText = (item.path .. " " .. item.menuName .. " " .. item.menuContext):lower()
            else
                item.menuName, item.menuContext = item.label, item.context or ""
                item.menuText = (item.menuName .. " " .. item.menuContext):lower()
            end
        end
    end
    for _, item in ipairs(items) do
        if width >= maximum then break end
        local label = menu.measure
        label:SetText(item.heading or item.menuName or "")
        local measured = (label.GetUnboundedStringWidth or label.GetStringWidth)(label)
        local reserve = item.region and 120 or 80
        width = math.min(maximum, math.max(width, math.ceil(measured) + reserve))
    end
    menu.width, P.browseWidth = width, width
    PaintMenu(menu, true)
    local height = menu:GetHeight()
    local x, cy = origin and origin.x, origin and origin.y
    if not x then x, cy = Cursor() end
    if P.menuPosition then
        x, cy = P.menuPosition.x, P.menuPosition.y
    elseif origin and origin.left then
        local right, left = origin.left + origin.width + 10, origin.left - width - 10
        if right + width <= UIParent:GetWidth() - 8 then x = right
        elseif left >= 8 then x = left
        elseif origin.bottom - height >= 16 then cy = origin.bottom - 8
        elseif origin.bottom + origin.height + height + 16 <= UIParent:GetHeight() then
            cy = origin.bottom + origin.height + height + 8
        else x = x + 12 end
    end
    menu:ClearAllPoints()
    menu:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", math.max(8, math.min(x, UIParent:GetWidth() - width - 8)),
        math.max(8, math.min(cy - height, UIParent:GetHeight() - height - 8)))
    MenuHighlight()
    menu:Show()
end

local function MenuCandidate(region)
    return Candidate(region, true, false, nil, true)
end

function P.ParentCandidates(region)
    local items, seen, current = {}, {}, region
    for depth = 1, 64 do
        if not CanRead(current) then break end
        local ok, parent = pcall(function() return current:GetParent() end)
        if not ok or not Public(parent) or not parent or seen[parent] or parent == UIParent then break end
        seen[parent], current = true, parent
        local item = MenuCandidate(parent)
        if item then
            item.ancestorDepth = depth
            items[#items + 1] = item
        end
    end
    return items
end

-- Offer the window's own controls when the cursor landed on a separate overlay.
-- The user can still select and configure the part itself.
function P.RelatedWindow(region)
    for _ = 1, 16 do
        if not CanRead(region) or region == UIParent then return end
        local linked = M.api.PartOwner(region)
        if linked and CanRead(linked) then return linked end
        local ok, key = pcall(region.GetName, region)
        if ok and Public(key) and type(key) == "string" and rawequal(_G[key], region) then
            local meter = key:match("^DetailsRowFrame(%d+)$") or key:match("^Details_SwitchButtonFrame(%d+)$")
                or key:match("^Details_WindowFrameAntiMenuOverlap(%d+)$")
            local window = key:match("^(ChatFrame%d+)Tab$") or key:match("^(ChatFrame%d+)ButtonFrame$")
                or key:match("^(ChatFrame%d+)EditBox$")
            if meter then window = "DetailsBaseFrame" .. meter end
            if key == "GeneralDockManager" or key == "ChatFrameMenuButton" or key == "ChatFrameChannelButton" then
                window = "ChatFrame1"
            end
            if window and CanRead(_G[window]) then return _G[window] end
        end
        local success, parent = pcall(region.GetParent, region)
        if not success or not Public(parent) then return end
        region = parent
    end
end

-- Build the context menu around the current region. Reserve parent and related
-- window identities before ranking overlapping candidates by region.
function P.OpenContext(reference, candidates, origin, explicit, additional)
    local current = reference and Candidate(reference, explicit or (reference == P.selected and P.selectedExplicit),
        false, nil, true)
    if not current and (reference or not additional or #additional == 0) then return end
    candidates = candidates or {}
    local seen, parents, overlap, others = {}, {}, {}, {}
    local function AddOther(item)
        if seen[item.region] then return end
        seen[item.region] = true
        others[#others + 1] = item
    end
    if current then
        seen[reference] = true
        for _, item in ipairs(P.ParentCandidates(reference)) do
            if item.automaticExcluded then AddOther(item)
            elseif not seen[item.region] then seen[item.region] = true; parents[#parents + 1] = item end
        end
    end
    local suggested = current and P.RelatedWindow(reference)
    local related = suggested and not seen[suggested] and MenuCandidate(suggested)
    if related then seen[suggested] = true end
    for _, item in ipairs(additional or {}) do AddOther(item) end
    local collected, collectedSet = {}, {}
    local function Collect(item)
        if item.automaticExcluded then AddOther(item)
        elseif not seen[item.region] and not collectedSet[item.region] then
            collectedSet[item.region] = true; collected[#collected + 1] = item
        end
    end
    for _, item in ipairs(candidates) do
        Collect(item)
        for _, parent in ipairs(P.ParentCandidates(item.region)) do Collect(parent) end
    end
    for _, item in ipairs(Rank(collected)) do
        if item.frame or item.standard then overlap[#overlap+1]=item;seen[item.region]=true
        else AddOther(item) end
    end
    Rank(others)
    local items = current and {{heading = "CURRENT FRAME"}, current} or {}
    if related then
        items[#items + 1] = {heading = "RELATED WINDOW"}
        items[#items + 1] = related
    end
    local function ParentEntry(item)
        local entry = {}
        for key, value in pairs(item) do entry[key] = value end
        entry.parent = true
        return entry
    end
    local function Select(item) P.Select(item.region, item.explicit, item.path, true) end
    local function Back()
        P.OpenContext(reference, candidates, origin, current and current.explicit, additional)
    end
    local function HasContents(item)
        return item.frame and item.standard and D.HasChildren(item.region)
    end
    local function Browse(label,members,back,context)
        local function Return() Browse(label,members,back,context) end
        local rows={{label="Back",back=true,navigate=back}}
        local curated=false
        if #members == 0 then rows[#rows+1]={label="No selectable children",disabled=true} end
        for _,member in ipairs(members) do
            local item=member
            if curated and not item.standard then rows[#rows+1]={heading="OTHER ITEMS"} end
            curated=item.standard ~= nil
            if HasContents(item) then
                item.expand=function()
                    local nested=P.ChildCandidates(item.region,MenuCandidate)
                    local nextOrigin={reference=item.region,explicit=item.explicit}
                    for key,v in pairs(context or {}) do
                        if key~="reference" and key~="explicit" then nextOrigin[key]=v end
                    end
                    Browse(item.standard.name,nested,Return,nextOrigin)
                end
            end
            rows[#rows+1]=item
        end
        if members.limited then
            rows[#rows+1]={label="More items may be available", disabled=true,
                help="Pick a child frame and open its Children menu to narrow the list."}
        end
        P.OpenMenu(rows,label,Select,context)
    end
    local function Submenu(label, members)
        return {label = label .. " (" .. #members .. ")", help = "Click to browse these frames.", navigate = function()
            Browse(label,members,Back,origin)
        end}
    end
    -- Limit direct parent and overlap entries together. Keep the rest accessible
    -- through submenus and defer child discovery until expansion.
    local total = 1 + #parents + #overlap
    local parentLimit = total <= 10 and #parents or math.min(1, #parents)
    if #parents > 0 then
        items[#items + 1] = {heading = "PARENT"}
        for index = 1, parentLimit do items[#items + 1] = ParentEntry(parents[index]) end
        if parentLimit < #parents then
            local more = {}
            for index = parentLimit + 1, #parents do more[#more + 1] = ParentEntry(parents[index]) end
            items[#items + 1] = Submenu("More Parents", more)
        end
    end
    if #overlap > 0 then
        items[#items + 1] = {heading = "OVERLAPPING FRAMES"}
        local limit = math.min(#overlap, math.max(0, 10 - 1 - parentLimit))
        for index = 1, limit do items[#items + 1] = overlap[index] end
        if limit < #overlap then
            local more = {}
            for index = limit + 1, #overlap do more[#more + 1] = overlap[index] end
            items[#items + 1] = Submenu("More Frames", more)
        end
    end
    if reference and D.HasChildren(reference) then
        items[#items + 1] = {heading = "CHILDREN"}
        items[#items + 1] = {label = "Children", navigate = function()
            if not Running() then return end
            Browse("Children", P.ChildCandidates(reference, MenuCandidate), Back, origin)
        end}
    end
    if #others > 0 then
        items[#items + 1] = {heading = "OTHER REGIONS"}
        items[#items + 1] = Submenu("Other Regions", others)
    end
    for _, item in ipairs(items) do
        if not item.parent and HasContents(item) then
            local chosen=item
            item.expand=function()
                local nested=P.ChildCandidates(chosen.region,MenuCandidate)
                Browse(chosen.standard.name,nested,Back,{reference=chosen.region,explicit=chosen.explicit})
            end
        end
    end
    P.OpenMenu(items, "Frame Menu", Select, origin)
end

local function Over(frame)
    if not frame or not frame:IsShown() then return false end
    local ok, value = pcall(frame.IsMouseOver, frame)
    return ok and Public(value) and value == true
end

local function Preview(item, deeper, previous)
    if previous and previous.region == P.hover then Layers.FadeOut(previous.region) end
    P.hover = item and item.region or nil
    PaintHighlight(P.hover)
    Layers.Hint(item, deeper)
end

local function Target(preview, menu, delta)
    local candidates, problem, others = P.StackCandidates(preview, menu)
    if problem then
        P.hover = nil
        PaintHighlight(nil)
        Layers.Pause()
        if not preview then Chat(problem) end
        return
    end
    local item, deeper, previous = Hidden.Resolve(candidates, delta, preview, menu, Candidate)
    Preview(item, deeper, previous)
    return item, candidates, others
end

local function ConfigOwnsPointer()
    local window = UI.window
    return W.TopPopup() or W.focusedEdit or window.moving or window.resizing or window.grip.pickerResizing
        or UI.Sidebar.gesture or UI.RuleTree.drag or Over(window) or UI.MouseoverGroups.OwnsPointer()
end

-- GLOBAL_MOUSE_DOWN can close a popup before the button receives OnClick.
-- A world click must originate in the game and still hit the preview on release.
local function Press(_, button)
    P.press = nil
    if not Running() then return end
    if P.menu and P.menu:IsShown() then
        P.CloseMenu()
        if button ~= "RightButton" then return end
    elseif P.paused or ConfigOwnsPointer() then
        if W.focusedEdit then W.focusedEdit:ClearFocus() end
        return
    end
    P.press = {button = button, region = P.hover}
end

function P.Click(button)
    local press = P.press
    P.press = nil
    if not press or press.button ~= button or not Running() or ConfigOwnsPointer() then return end
    local shown = P.hover
    Hidden.Update(NewHighlight, PaintRect, Candidate)
    local item, candidates, others = Target(false, button == "RightButton")
    if not candidates then return end
    if button == "LeftButton" then
        -- A newly arrived button may have replaced the preview since the last tick.
        if not item or item.region ~= shown or shown ~= press.region then return end
        local pending = UI.pendingByRegion[item.region]
        if pending then UI.Remove(pending, true)
        else P.Select(item.region, item.explicit, item.path, item.placeholder) end
        if P.active then P.HoverPreview() end
    elseif button == "RightButton" then
        item = item or candidates[1] or (P.selected and MenuCandidate(P.selected))
        if item or (others and #others > 0) then
            local x, y = Cursor()
            local origin = {x = x, y = y, reference = item and item.region, explicit = item and item.explicit}
            local box = item and Hidden.Box(item.region)
            if box then origin.left, origin.bottom, origin.width, origin.height = box.l,box.b,box.w,box.h
            elseif item then origin.left, origin.bottom, origin.width, origin.height = Bounds(item.region) end
            P.browseWidth = nil
            P.OpenContext(item and item.region, candidates, origin, item and item.explicit, others)
        else Chat("No selectable frame under the cursor.") end
    end
end

function P.Pause()
    if P.active and not P.paused then
        P.paused, P.hover, P.press = true, nil, nil
        Layers.Stop()
        Hidden.ResetHit()
    end
end

function P.HoverPreview(delta)
    if not Running() then return end
    if P.menu and P.menu:IsShown() then
        P.Pause()
        return
    end
    if ConfigOwnsPointer() then
        P.Pause()
        P.RefreshConfigHighlight()
        return
    end
    if P.paused then
        P.paused = nil
        Layers.Start()
        PaintExtendedOutline()
    else
        Layers.UpdateTips()
    end
    Hidden.Update(NewHighlight, PaintRect, Candidate)
    UpdateStagedOverlays()
    Target(true, false, delta)
end

-- Keep cursor motion smooth without walking the stack while editing in Kong.
local function OnUpdate(_, elapsed)
    if not Running() then P.Stop(); return end
    -- Coalesce load events. Rebuild once and keep an open menu intact.
    if P.catalog ~= D.Catalog() then
        P.catalog, P.mapSession = D.Catalog(), nil
        P.previewPaths = setmetatable({}, {__mode = "k"})
        Hidden.Index()
        Hidden.Update(NewHighlight, PaintRect, Candidate)
    end
    SyncKeyboard()
    if not P.paused then Layers.KeepTipsSilent() end
    local motion = P.motion
    local x, y = W.CursorPosition()
    if not x or not motion then return end
    if x ~= motion.x or y ~= motion.y then
        motion.x, motion.y, motion.idle = x, y, 0
        if not P.paused then Layers.Position(x, y) end
    end
    -- Hidden placeholders can move or become live while the inspector owns input.
    if P.paused then
        motion.overlays = (motion.overlays or 0) + elapsed
        if motion.overlays >= .5 then
            motion.overlays = 0
            Hidden.Update(NewHighlight, PaintRect, Candidate)
            UpdateStagedOverlays()
        end
    end
    motion.idle, motion.elapsed = motion.idle + elapsed, motion.elapsed + elapsed
    if motion.elapsed >= (motion.idle >= .25 and .15 or .05) then
        motion.elapsed = 0
        P.HoverPreview()
    end
end

function P.Refresh(starting)
    if not Running() then return end
    if not starting then UI.FrameSearch.InvalidateIndex() end
    P.CloseMenu()
    Layers.Stop()
    P.work, P.catalog = {}, D.Catalog()
    Hidden.Index()
    P.motion = {idle = 0, elapsed = 0}
    P.previewPaths, P.hover = setmetatable({}, {__mode = "k"}), nil
    P.press, P.paused = nil, true
    Hidden.Update(NewHighlight, PaintRect, Candidate)
    P.SyncSelection()
    P.HoverPreview()
end

function P.Stop(closing)
    if not P.active then return end
    P.active = false
    P.capture:SetScript("OnUpdate", nil)
    P.capture:Hide()
    P.capture:EnableMouse(false)
    P.capture:EnableMouseWheel(false)
    P.capture:EnableKeyboard(false)
    P.capture:UnregisterEvent("GLOBAL_MOUSE_DOWN")
    P.press, P.paused, P.keyboard = nil, nil, nil
    Layers.Stop()
    Hidden.Clear()
    P.work, P.catalog, P.motion = nil, nil, nil
    recentChat = {}
    UpdateStagedOverlays()
    P.CloseMenu()
    P.selected = nil
    P.hover, P.previewPaths, P.selectedExplicit = nil, nil, nil
    P.menuPosition, P.browseWidth = nil, nil
    P.highlight:Hide()
    P.highlight:ClearAllPoints()
    P.highlight.left = nil
    PaintExtendedOutline()
    local window = UI.window
    window:SetFrameStrata(P.windowStrata)
    window:SetFrameLevel(P.windowLevel)
    UI.MouseoverGroups.SetPickerLayer(false)
    UpdateSwitch()
    if not closing then
        if window.fullLayout then UI.Sidebar.Draw() end
        P.RefreshConfigHighlight()
    end
end

function P.CombatChanged(inCombat)
    P.combat = inCombat
    if inCombat then P.Stop() end
    UpdateSwitch()
    P.RefreshConfigHighlight()
end

function P.Start()
    if P.active then return end
    if not Available() or not UI.window:IsShown() then UpdateSwitch(); return end
    if UI.FrameSearch then UI.FrameSearch.Close() end
    EnsureHighlight()
    GroupHighlight(nil)
    PaintExtendedOutline()
    if P.configFollow then P.configFollow:SetScript("OnUpdate", nil) end
    P.highlight:SetFrameStrata(pickerLayers.strata)
    P.highlight:SetFrameLevel(pickerLayers.highlight)
    if not P.capture then
        P.capture = W.Frame("Button", UIParent)
        P.capture:SetAllPoints(UIParent)
        P.capture:SetFrameStrata(pickerLayers.strata)
        P.capture:SetFrameLevel(pickerLayers.capture)
        P.capture:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        P.capture:SetScript("OnMouseDown", Press)
        P.capture:SetScript("OnClick", function(_, button) P.Click(button) end)
        P.capture:SetScript("OnMouseWheel", function(_, delta) P.HoverPreview(delta) end)
        P.capture:SetScript("OnKeyDown", function(self, key)
            if not W.CanUseKeyboardReceiver(self) then return end
            if W.TopPopup() or W.focusedEdit or UI.Sidebar.gesture then
                self:SetPropagateKeyboardInput(true)
                return
            end
            self:SetPropagateKeyboardInput(key ~= "ESCAPE")
            if key == "ESCAPE" then
                if P.menu and P.menu:IsShown() then P.CloseMenu()
                else UI.SetPickerActive(false) end
            end
        end)
        P.capture:SetScript("OnEvent", function()
            if P.menu and P.menu:IsShown() and Over(UI.window) and not Over(P.menu) then P.CloseMenu() end
        end)
    end
    W.ClosePopups()
    W.HideTooltip()
    local window = UI.window
    P.windowStrata, P.windowLevel = window:GetFrameStrata(), window:GetFrameLevel()
    window:SetFrameStrata(pickerLayers.strata)
    window:SetFrameLevel(pickerLayers.window)
    UI.MouseoverGroups.SetPickerLayer(true)
    P.active = true
    UpdateSwitch()
    pcall(P.capture.RegisterEvent, P.capture, "GLOBAL_MOUSE_DOWN")
    P.capture:SetScript("OnUpdate", OnUpdate)
    P.capture:EnableMouse(true)
    P.capture:EnableMouseWheel(true)
    if P.capture.SetMouseMotionEnabled and P.capture.SetMouseClickEnabled then
        P.capture:SetMouseClickEnabled(true)
        P.capture:SetMouseMotionEnabled(false)
    elseif P.capture.SetPropagateMouseMotion then
        P.capture:SetPropagateMouseMotion(true)
    end
    SyncKeyboard()
    P.capture:Show()
    P.Refresh(true)
    if window.fullLayout then UI.Sidebar.Draw() end
end
