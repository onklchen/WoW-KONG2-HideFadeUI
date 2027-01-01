-- Public show/hide rules for reviewed targets. A feature selects the owner
-- and resolves its target and hover surface. HideOwnership alone writes.
local _, A = ...
local Native = {}
A.NativeVisibility = Native
local C, Hidden = A.Conditions, A.HideOwnership
local active, serial = {}, 0

-- A feature reserves actual objects, including former identities still
-- referenced by a registration. A reservation alone never authorizes Hide.
local protected = setmetatable({}, {__mode = "k"})

function Native.Protect(region, feature)
    if C.IsSecretValue(region) or not region or protected[region] then return end
    protected[region] = feature
    if Kong_Frames and Kong_Frames[region] then
        A.Visibility.RetireAlpha(region)
        A.RefreshManagement(region)
        -- Return only an Always Hidden claim from the previous identity.
        -- Never restore alpha to the newly reserved stock object.
        Hidden.Release(region)
    elseif A.Visibility.Pending(region) then
        A.Visibility.RetireAlpha(region)
    end
end

function Native.ReservedBy(region, feature)
    return protected[region] == feature
end

function Native.BlocksAlpha(region)
    return active[region] ~= nil or protected[region] ~= nil
end

-- An ancestor may count as hover for a distinct surface owned by a feature.
function Native.FocusOwner(region)
    local feature = protected[region]
    local owner = feature and feature.FocusOwner and feature.FocusOwner(region)
    if owner and Native.Surface(owner) then return owner end
    return nil
end

-- Classify the static operands only. Unknown power or unit inputs cannot
-- prove that a secondary resource is public on this client.
local function RestrictedPower(args)
    local power, unit = args[1], args[2]
    local def = power and C.Parameters[power.name]
    if (power and C.IsSecretValue(power.value)) or (unit and C.IsSecretValue(unit.value)) then return true end
    local value = power and (power.value or (def or {}).value)
    local token = unit and (unit.value or (C.Parameters[unit.name] or {}).value)
    return (def and def.automaticPower) or token ~= "player" or not C.IsPublicSecondaryPowerType(value)
end

-- A native decision cannot consume an alpha curve. Preserve restricted
-- rules for exchange and for other members of the same visibility group.
function Native.Restricted(node)
    if not A.Client.isMainline or not node then return false end
    if node.name == "Unit Health is Low" or C.IsVisualSpellRange(node) then return true end
    if node.name == "Unit Power is Low" then return RestrictedPower(node.Parameters or {}) end
    for _, child in ipairs(node.Parameters or {}) do
        if Native.Restricted(child) then return true end
    end
    return false
end

local function Cancel(state)
    state.generation = state.generation + 1
    state.pending, state.due = nil, nil
    C:CancelScheduled(state)
end

local function Release(state)
    Cancel(state)
    local old = state.target
    state.target = nil
    if old then Hidden.Release(old, state.token) end
end

-- Keep only public deadline data across Apply. Never revive a callback
-- belonging to an earlier binding, even when its owner object is reused.
function Native.CaptureDeadline(region)
    local feature = protected[region]
    local state = active[feature and feature.Owner and feature.Owner() or region]
    return state and state.pending
end

local function Arm(state, pending)
    Cancel(state)
    local generation = state.generation
    local remaining = pending.time - GetTime()
    state.pending = pending
    if remaining > 0 and C:Schedule(state, remaining, function()
        if active[pending.owner] ~= state or state.generation ~= generation or state.pending ~= pending then return end
        state.pending, state.due = nil, true
        Native.Refresh(pending.owner)
    end) then return true end
    state.pending, state.due = nil, true
end

function Native.RestoreDeadline(saved)
    if not saved then return end
    local state = active[saved.owner]
    if not state or state.target ~= saved.target then return end
    local show, delay = A.TriggerPolicy.Native(Kong_Frames[saved.owner])
    if show or delay ~= saved.delay then return end
    -- Undo a premature zero-delay draft only through its actual owner.
    if state.due and saved.time > GetTime() then
        Release(state)
        Native.Refresh(saved.owner)
        state = active[saved.owner]
    end
    local pending = state and state.pending
    if not pending or pending.target ~= saved.target or pending.delay ~= saved.delay then return end
    if pending.time == saved.time and saved.time > GetTime() then return end
    if not Arm(state, saved) then Native.Refresh(saved.owner) end
end

local function Wait(region, state, delay, previous)
    if state.pending and state.pending.delay == delay then return true end
    -- A new target invalidates the callback but keeps an unchanged delay's
    -- absolute deadline. An edited duration starts a fresh interval.
    local due = previous and previous.delay == delay and previous.time or GetTime() + delay
    return Arm(state, {owner=region, target=state.target, delay=delay, time=due})
end

local function Visible(region)
    if not A.RegionAccess.CanRead(region) then return false end
    local ok, visible = pcall(region.IsVisible, region)
    return ok and not C.IsSecretValue(visible) and visible == true
end

-- A transfer can keep a blocked hide or an unexpired deadline, never
-- the outgoing owner's permission to make a later write.
local function RequestHide(region, state, destination, surface, delay)
    local previous = state.pending
    if state.target and state.target ~= destination then Release(state) end
    if active[region] ~= state then return end
    if (state.due or not delay or delay <= 0) and Hidden.Retain(destination, state.token) then
        Cancel(state)
        state.target, state.due = destination, true
        return
    end
    if not Hidden.Claim(destination, state.token) then return Release(state) end
    state.target = destination
    if Hidden.State(destination, state.token) == "hidden" then return end
    if not Visible(destination) or (surface ~= destination and not Visible(surface)) then return Release(state) end
    if not state.due and delay and delay > 0 and Wait(region, state, delay, previous) then return end
    if state.pending then Cancel(state) end
    state.due = true
    state.writing = true
    local result = Hidden.Native(destination, state.token, state.current)
    state.writing = nil
    if result == false then Release(state) end
end

-- Resolve only on application or layout refresh. Geometry reads reuse the
-- surface even when the target is hidden. Recheck before any native write.
local function Apply(region, state)
    local settings = Kong_Frames[region]
    if not settings then return Release(state) end
    local destination, surface = state.resolve(region, settings)
    local ready = A.RegionAccess.CanRead(destination) and A.RegionAccess.CanRead(surface)
        and not A.RegionAccess.IsReserved(destination)
    local oldSurface = state.surface
    state.surface = ready and surface or nil
    if state.ready ~= ready then
        state.ready = ready
        A.RefreshManagement(region)
    elseif ready and oldSurface ~= surface then
        -- A valid replacement must not reuse cached bounds or mouse focus.
        A.Mouseover.Invalidate()
    end
    if not ready or not A.FrameRuntime.Managed(region) or A.IsConfigPreviewActive() then return Release(state) end
    if active[region] ~= state or Kong_Frames[region] ~= settings then return end
    local show, delay = A.TriggerPolicy.Native(settings)
    if show then return Release(state) end
    RequestHide(region, state, destination, surface, delay)
end

-- Only an owned, confirmed hide can end a linked animation early.
function Native.HiddenTarget(region)
    local state = active[region]
    local target = state and state.target
    if target and Hidden.State(target, state.token) == "hidden" then return target end
end

function Native.Refresh(region)
    local state = active[region]
    if not state then return end
    if state.refreshing then
        if state.writing then state.recheck = true end
        return
    end
    -- Resuming listeners can synchronously ask for visibility again.
    state.refreshing = true
    local ok, err = pcall(Apply, region, state)
    -- A native Hide script may enter preview or change the order. Recheck
    -- once after the setter returns. Never recurse through the same hook.
    if ok and state.recheck and active[region] == state then ok, err = pcall(Apply, region, state) end
    state.refreshing, state.writing, state.recheck = nil, nil, nil
    if not ok then
        state.surface = nil
        Release(state)
        geterrorhandler()(err)
    elseif state.target and active[region] == state and A.FrameFeatures.hoverGroup then
        -- A deadline or combat recovery can finish after the mouse sample.
        A.FrameFeatures.hoverGroup.Settle(region)
    end
end

function Native.RefreshAll()
    for region in pairs(active) do Native.Refresh(region) end
end

function Native.Ready(region)
    local state = active[region]
    return state and state.ready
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
    if not target or Hidden.State(target, state.token) ~= "hidden" then return end
    if state.canReveal then
        if state.canReveal(target, surface) then return surface end
    elseif surface == target and A.RegionAccess.CanRead(target) then
        local ok, parent = pcall(target.GetParent, target)
        if ok and Visible(parent) then return surface end
    end
end

local function Prepare(region, settings, resolve, canReveal, fixed)
    local previous = active[region]
    local ok, target, surface = pcall(resolve, region, settings)
    if not ok or C.IsSecretValue(target) or C.IsSecretValue(surface) then return nil end
    if not fixed and (not A.RegionAccess.CanRead(target) or not A.RegionAccess.CanRead(surface)
        or A.RegionAccess.IsReserved(target)) then return nil end
    serial = serial + 1
    local state = {resolve=resolve, canReveal=canReveal, token=serial, generation=0, ready=not fixed}
    -- Native-only identities can wait for an earlier release. A switch
    -- from alpha requires a valid destination before the handoff.
    if not fixed and not Hidden.Available(target, previous and previous.token or state.token) then return nil end
    if previous then Release(previous) end
    if not fixed then
        if not Hidden.Claim(target, state.token) then return nil end
        state.target = target
    end
    return state
end

-- Only callers with a reviewed resolver can enter this path. Reserve the
-- target before retiring alpha so a conflicting request has no side effects.
function Native.Enable(region, resolve, canReveal)
    local settings = Kong_Frames[region]
    if not settings then return false end
    local fixed = protected[region] ~= nil
    if not fixed and (settings.justHide or not A.FrameRuntime.Managed(region)) then return false end
    local previous = active[region]
    local state = Prepare(region, settings, resolve, canReveal, fixed)
    if not state then return false end
    if not fixed and not previous and not A.Visibility.ReleaseAlpha(region) then
        Release(state)
        return false
    end
    if active[region] ~= previous or Kong_Frames[region] ~= settings then Release(state); return false end
    active[region] = state
    function state.current()
        if active[region] ~= state or not state.target or not A.FrameRuntime.Managed(region)
            or A.IsConfigPreviewActive() then return false end
        local live = Kong_Frames[region]
        local destination, hover = resolve(region, live)
        return not C.IsSecretValue(destination) and not C.IsSecretValue(hover)
            and destination == state.target and hover == state.surface and Visible(destination)
            and (hover == destination or Visible(hover)) and not A.TriggerPolicy.Native(live)
    end
    if not fixed then A.FrameRuntime.SwitchOutput(region, true) end
    Native.Refresh(region)
    A.Mouseover.Invalidate()
    return true
end

function Native.Disable(region, teardown)
    local state = active[region]
    if not state then return end
    active[region] = nil
    Release(state)
    if not teardown and Kong_Frames[region] and not active[region] then
        if protected[region] or not state.ready then A.RefreshManagement(region)
        else A.FrameRuntime.SwitchOutput(region, false) end
    end
    A.Mouseover.Invalidate()
end
