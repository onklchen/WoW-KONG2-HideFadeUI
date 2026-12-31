-- Public show/hide rules for reviewed targets. A feature selects the owner
-- and resolves its target and hover surface. HideOwnership alone writes.
local _, A = ...
local Native = {}
A.NativeVisibility = Native
local C, Hidden = A.Conditions, A.HideOwnership
local active = {}

-- A native decision cannot consume an alpha curve. Preserve restricted
-- rules for exchange and for other members of the same visibility group.
function Native.Restricted(node)
    if not A.Client.isMainline or not node then return false end
    if node.name == "Unit Health is Low" or C.IsVisualSpellRange(node) then return true end
    if node.name == "Unit Power is Low" then
        local args = node.Parameters or {}
        local power, unit = args[1], args[2]
        local def = power and C.Parameters[power.name]
        local value = power and (power.value or (def or {}).value)
        local token = unit and (unit.value or (C.Parameters[unit.name] or {}).value)
        return (def and def.automaticPower) or token ~= "player" or not C.IsPublicSecondaryPowerType(value)
    end
    for _, child in ipairs(node.Parameters or {}) do
        if Native.Restricted(child) then return true end
    end
    return false
end

-- Mouseover wins over Hide. Hide-only rule sets default to shown. Ignore
-- opacity endpoints, even if a parent profile uses identical alpha values.
local function Decision(settings)
    local hover = settings.Mouseover
    if hover and hover.refs > 0 then return true end
    local hasHide, hasShow, reveal, last
    for _, trigger in ipairs(settings) do
        if trigger ~= hover and not A.TriggerPolicy.IsConditionOnly(trigger) and not Native.Restricted(trigger.Condition) then
            if trigger.visibilityAction == "hide" then
                if trigger.refs > 0 then return false, trigger.secondsTillOut end
                hasHide = true
            else
                hasShow = true
                if trigger.refs > 0 then reveal = true end
            end
        end
        if trigger.lastFadeTime and (not last or trigger.lastFadeTime > last.lastFadeTime) then last = trigger end
    end
    if reveal or (hasHide and not hasShow) then return true end
    return false, (last or settings.TriggerDefaults).secondsTillOut
end

local function Release(state)
    C:CancelScheduled(state)
    state.waiting, state.due = nil, nil
    local old = state.target
    state.target = nil
    if old then Hidden.Release(old, true) end
end

local function Visible(region)
    if not A.RegionAccess.CanRead(region) then return false end
    local ok, visible = pcall(region.IsVisible, region)
    return ok and not C.IsSecretValue(visible) and visible == true
end

-- Resolve only on application or layout refresh. Geometry reads reuse the
-- surface even when the target is hidden. Recheck before any native write.
local function Apply(region, state)
    if not A.FrameRuntime.Managed(region) or A.IsConfigPreviewActive() then return Release(state) end
    local settings = Kong_Frames[region]
    local destination, surface = state.resolve(region, settings)
    state.surface = surface
    if not destination or not surface then return Release(state) end
    if state.target and state.target ~= destination then Release(state) end
    local show, delay = Decision(settings)
    if show then return Release(state) end
    if state.target and Hidden.State(state.target) == "hidden" then return end
    if not Visible(destination) or (surface ~= destination and not Visible(surface)) then return end
    -- A delayed hide must use the current rule result and target. Disabling
    -- the owner cancels its own deadline without touching any other owner.
    if not state.due and delay and delay > 0 then
        if state.waiting == delay then return end
        state.waiting = delay
        if C:Schedule(state, delay, state.elapsed) then return end
    end
    state.due, state.target = true, destination
    if Hidden.Native(destination) == false then Release(state) end
end

function Native.Refresh(region)
    local state = active[region]
    if not state then return end
    local ok, err = pcall(Apply, region, state)
    if not ok then
        state.surface = nil
        Release(state)
        geterrorhandler()(err)
    end
end

function Native.RefreshAll()
    for region in pairs(active) do Native.Refresh(region) end
end

function Native.Active(region) return active[region] ~= nil end

function Native.Geometry(region)
    local state = active[region]
    if state then return state.surface end
    return region
end

-- Only a hide we still own permits an invisible hit. Features with a
-- different hover surface must verify the remaining links themselves.
function Native.Surface(region)
    local state = active[region]
    local surface = state and state.surface
    if not surface then return end
    if Visible(surface) then return surface end
    local target = state.target
    if not target or Hidden.State(target) ~= "hidden" then return end
    if state.canReveal then
        if state.canReveal(target, surface) then return surface end
    elseif surface == target and A.RegionAccess.CanRead(target) then
        local ok, parent = pcall(target.GetParent, target)
        if ok and Visible(parent) then return surface end
    end
end

function Native.Enable(region, resolve, canReveal)
    if active[region] then Release(active[region]) end
    local state = {resolve = resolve, canReveal = canReveal}
    active[region] = state
    function state.elapsed()
        state.waiting, state.due = nil, true
        Native.Refresh(region)
    end
    Native.Refresh(region)
    A.Mouseover.Invalidate()
end

function Native.Disable(region)
    local state = active[region]
    if not state then return end
    active[region] = nil
    Release(state)
    A.Mouseover.Invalidate()
end
