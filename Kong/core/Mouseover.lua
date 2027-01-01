-- Focus transitions and the shared mouse / pending-frame driver.
local _, A = ...
local RegionAccess = A.RegionAccess
local GroupRuntime = A.GroupRuntime
local BindingMode = A.BindingMode
local Relations = A.FrameRelationships
local Bounds = A.HoverBounds
local Registry = A.FrameRegistry
local Runtime = A.FrameRuntime
local Features = A.FrameFeatures
local Native = A.NativeVisibility

local lastMouseFocus, lastGroupHit
local lastMouseStart = nil -- closest tracked parent; avoid work between its children
-- Reusable sets: mouseover is an effective on/off state, not a ref count.
local activeMouseovers = {}
local nextMouseovers = {}
local mouseStateDirty = true
local mouseDemandDirty, mouseDemand = true, false
local hasAreaCandidates, hitTestWindows = false, false
local MOUSEOVER_INTERVAL = 0.100
local focusInvalidated = true
local layoutDirty = false
local newTicker = C_Timer and C_Timer.NewTicker
local newTimer = C_Timer and C_Timer.NewTimer
local driverTicker, driverInterval
local driverElapsed = 0
local function StopDriverTicker()
    local ticker = driverTicker
    driverTicker, driverInterval = nil, nil
    driverElapsed = 0
    if ticker then ticker:Cancel() end
end

-- Share one driver between hover checks and pending frame discovery. Hover sets
-- the faster cadence. Use OnUpdate only if a timer cannot drive the work.
local function UpdateDriver()
    local mouse = Kong_Settings and Kong_Settings.enabled and (mouseDemand or mouseDemandDirty)
    local search = Kong_Settings and Kong_Settings.enabled and Registry.HasPending()
    local interval = mouse and MOUSEOVER_INTERVAL or (search and Registry.Period or nil)
    if driverInterval ~= interval then StopDriverTicker() end
    driverInterval = interval
    if interval and not driverTicker and type(newTicker) == "function" then
        local remaining = Registry.NextScan() - GetTime()
        -- Switching back to scan-only mode must account for time already spent waiting.
        local firstTick = interval == Registry.Period and remaining < Registry.Period - .001 and type(newTimer) == "function"
        local ticker
        local function Tick()
            -- A replaced timer can no longer drive this interval.
            if not ticker or driverTicker ~= ticker then return end
            if firstTick then driverTicker, driverInterval = nil, nil end
            A.OnUpdate(nil, nil, GetTime(), interval == Registry.Period)
            if firstTick and not driverTicker then UpdateDriver() end
        end
        local ok
        if firstTick then
            ok, ticker = pcall(newTimer, math.max(.001, remaining), Tick)
            if not ok or not ticker then firstTick, newTimer = false, nil end
        end
        if not firstTick then ok, ticker = pcall(newTicker, interval, Tick) end
        if ok and ticker then driverTicker = ticker else newTicker = nil end
    end
    local script = interval and not driverTicker and A.OnUpdate or nil
    if KongUIFader:GetScript("OnUpdate") ~= script then KongUIFader:SetScript("OnUpdate", script) end
end

local function InvalidateMouseover()
    mouseStateDirty, mouseDemandDirty = true, true
    focusInvalidated = true
    UpdateDriver()
end

local function InvalidateMouseLayout()
    -- The closest managed child may be unchanged while its ancestors move.
    focusInvalidated, mouseStateDirty = true, true
    -- A dormant owner can regain its target without a mouse driver.
    if Kong_Frames and next(Kong_Frames) then A.FrameFeatures.Discover(true) end
    if not driverInterval then Native.RefreshAll() end
    layoutDirty = true
    GroupRuntime.InvalidateAreaGeometry()
end

local function ResetMouseFocus()
    lastMouseFocus, lastMouseStart, lastGroupHit = nil, nil, nil
    focusInvalidated = true
end

-- Call only on a region already checked in the current walk.
local function ReadParent(region)
    local root = A.WindowParts.Owner(region)
    if root then return root end
    local getParent = region.GetParent
    if type(getParent) ~= "function" then return end
    local ok, parent = pcall(getParent, region)
    if ok then
        if _G.DamageMeter and rawequal(parent, _G.DamageMeter) then
            local record = Kong_Frames[parent]
            if record and (not record.linkMeterParts or Kong_Frames[region]) then return end
        end
        return parent
    end
end

local function FindFirstTrackedRegion(focus, group)
    -- A separately managed child remains the ordinary hover target. Finish
    -- the same parent walk for an independent feature group when needed.
    local tracked, region = nil, focus
    local checkGroup = group and group.Active()
    while region do
        if not tracked then
            if Runtime.Managed(region) then tracked = region
            else tracked = Native.FocusOwner(region) end
        end
        if checkGroup and group.HoverTarget(region) then return tracked, true end
        if tracked and not checkGroup or Relations.boundary[region] then break end
        region = ReadParent(region)
        if not RegionAccess.CanRead(region) then break end
    end
    return tracked, false
end

function A.ForEachTrackedRegion(region, callback, ...)
    local visited
    while RegionAccess.CanRead(region) do
        if Runtime.Managed(region) then
            callback(region, ...)
            if Native.Active(region) then visited = region end
        end
        local owner = Native.FocusOwner(region)
        if owner and owner ~= visited then callback(owner, ...) end
        if Relations.boundary[region] then return end
        region = ReadParent(region)
    end
end

-- Build the effective mouseover set without allocating tables per poll.
-- A group member is added once even if several parents/groups match.
local function ReceivesMouseover(region)
    local setting = Kong_Frames[region]
    -- This reference also supplies the nested Mouse Focus leaf of a Secret rule.
    return setting and setting.mouseoverEnabled ~= false and setting.Mouseover and Runtime.Managed(region)
end

local function MarkMouseoverMember(region)
    if ReceivesMouseover(region) then nextMouseovers[region] = true end
end

local function MarkMouseoverSource(region)
    local setting = Kong_Frames[region]
    if setting and Runtime.Managed(region) then
        MarkMouseoverMember(region)
        GroupRuntime.ForEachMember(setting.index, MarkMouseoverMember)
    end
end

-- Only mouseover uses binary refs. All other condition triggers retain their
-- existing activation counters and listener behavior.
local function SetMouseoverActive(region, active)
    local setting = Kong_Frames[region]
    local trigger = setting and setting.Mouseover
    if not trigger or not Runtime.Managed(region) or setting.mouseoverEnabled == false then return end
    if (trigger.refs > 0) == active then return end
    trigger.refs = active and 1 or 0
    if active then
        A.CalculateFadeIn(region)
    else
        A.CalculateFadeOut(region, trigger)
    end
end

local function RefreshMouseover(tracked)
    for region in pairs(nextMouseovers) do nextMouseovers[region] = nil end
    if tracked then
        A.ForEachTrackedRegion(tracked, MarkMouseoverSource)
    end

    if hasAreaCandidates then
        GroupRuntime.ForEachHoveredAreaMember(MarkMouseoverMember)
        GroupRuntime.ForEachHoveredFrameArea(MarkMouseoverSource)
    end

    -- Activations precede deactivations; unchanged membership never fades.
    for region in pairs(nextMouseovers) do
        if not activeMouseovers[region] then SetMouseoverActive(region, true) end
    end
    for region in pairs(activeMouseovers) do
        if not nextMouseovers[region] then SetMouseoverActive(region, false) end
    end
    A.WindowParts.RefreshControls(tracked, nextMouseovers)
    activeMouseovers, nextMouseovers = nextMouseovers, activeMouseovers
end

-- A linked window may synthesize a direct hover. Keep the actual top
-- focus for obstruction checks, including unreadable results.
local function FocusedRegion()
    local focus = Bounds.Focus()
    if focus == false then return nil, false end
    if hitTestWindows and (focus == nil or rawequal(focus, WorldFrame)) then
        local under = A.WindowParts.Hit()
        if under then return under, focus end
    end
    return focus, focus
end

-- Clear the flag before callbacks so a new invalidation survives this pass.
local function RefreshMouseDemand()
    mouseDemandDirty, mouseDemand = false, false
    -- A group source can have its own Mouseover disabled. The driver
    -- needs at least one receiver, regardless of where focus comes from.
    for region in pairs(Kong_Frames) do
        if ReceivesMouseover(region) then mouseDemand = true; break end
    end
    -- A linked group can need focus even when its owner has no hover rule.
    local group = Features.hoverGroup
    if group and group.Active() then mouseDemand = true end
    local controls
    hitTestWindows, controls = A.WindowParts.PrepareHover(ReceivesMouseover)
    mouseDemand = mouseDemand or controls
    hasAreaCandidates = GroupRuntime.RebuildAreaCandidates(ReceivesMouseover, Kong_Frames, Runtime.Managed)
    UpdateDriver()
end

-- Coalesce layout changes before sampling focus and measuring any new areas.
function A.OnUpdate(self, elapsed, tickTime, pendingTick)
    if not tickTime then
        driverElapsed = driverElapsed + elapsed
        if driverElapsed + 0.000001 < (driverInterval or MOUSEOVER_INTERVAL) then return end
        driverElapsed = 0
        tickTime = GetTime()
    end
    if not Kong_Settings or not Kong_Settings.enabled then return end
    if Registry.HasPending() and (pendingTick or tickTime + .000001 >= Registry.NextScan()) then
        Registry.Scan(tickTime)
        if not Kong_Settings.enabled then return end
    end
    if layoutDirty then
        layoutDirty = false
        A.NativeVisibility.RefreshAll()
    end
    if mouseDemandDirty then RefreshMouseDemand() end
    if not mouseDemand then return end
    local forceFocus = focusInvalidated or mouseStateDirty
    focusInvalidated = false
    local focus, top = FocusedRegion()
    local tracked = lastMouseStart
    local sample = forceFocus or focus ~= lastMouseFocus
    if sample then
        tracked, lastGroupHit = FindFirstTrackedRegion(focus, Features.hoverGroup)
        lastMouseFocus = focus
    elseif not hasAreaCandidates and not mouseStateDirty then
        -- No new focus or geometry can change the linked group this tick.
        return
    end
    local areaChanged = hasAreaCandidates and GroupRuntime.PollAreas(tickTime, top, forceFocus)
    if tracked ~= lastMouseStart or mouseStateDirty or areaChanged then
        -- Do not discard an invalidation made during a state-change callback.
        mouseStateDirty = false
        lastMouseStart = tracked
        RefreshMouseover(tracked)
    end
    -- A direct area hit can reveal a hidden surface before focus changes.
    -- Sample linked parts once, after the visibility decision has settled.
    local group = Features.hoverGroup
    if group and (sample or areaChanged) then group.Sample(lastGroupHit == true, forceFocus) end
end

local function ReconcileBindingBars()
    if not Kong_Settings or not Kong_Settings.enabled then return end
    for region in pairs(Kong_Frames) do
        if Runtime.Managed(region) and BindingMode.WasAffected(region) then A.Visibility.ApplyVisibility(region) end
    end
end

BindingMode.Configure(ReadParent, ReconcileBindingBars)

local function Clear(region)
    activeMouseovers[region], nextMouseovers[region] = nil, nil
end

local function Restore(region, settings, refs)
    Clear(region)
    if ReceivesMouseover(region) then
        settings.Mouseover.refs = refs or 0
        if settings.Mouseover.refs > 0 then activeMouseovers[region] = true end
    end
    InvalidateMouseover()
end

local function Reset()
    activeMouseovers = {}
    nextMouseovers = {}
    mouseStateDirty = true
    mouseDemandDirty, mouseDemand = true, false
    hasAreaCandidates, hitTestWindows = false, false
    ResetMouseFocus()
    StopDriverTicker()
    KongUIFader:SetScript("OnUpdate", nil)
end

A.Mouseover = {
    Invalidate = InvalidateMouseover,
    InvalidateLayout = InvalidateMouseLayout,
    ResetFocus = ResetMouseFocus,
    InvalidateFocus = function() focusInvalidated = true end,
    UpdateDriver = UpdateDriver,
    Clear = Clear,
    Restore = Restore,
    Reset = Reset,
}
