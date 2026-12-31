-- Watch requested bar values rather than animated fill positions.
local _, A = ...
local C = A.Conditions
local secret = C.IsSecretValue
local states, selected = {}, {}
local hooked = setmetatable({}, {__mode="k"})

local function Hook(object, method, callback)
    if hooked[object] then return true end
    if type(object[method]) ~= "function" or not hooksecurefunc then return false end
    local ok, result = pcall(hooksecurefunc, object, method, callback)
    if ok and not secret(result) and result ~= false then hooked[object] = true; return true end
end

local function Notify(state)
    if A.loadingWorld then return end
    local nodes = {}
    for node in pairs(state.nodes) do nodes[#nodes+1] = node end
    for _, node in ipairs(nodes) do
        if selected[node] == state then node:SetValue(GetTime()) end
    end
end

local function Values(state, value, low, high, level, cap, initial)
    if secret(value) or secret(low) or secret(high) or secret(level) or secret(cap)
        or type(value) ~= "number" or type(low) ~= "number" or type(high) ~= "number" then return end
    local changed = state.value ~= nil and (state.value ~= value or state.low ~= low or state.high ~= high
        or state.level ~= nil and level ~= nil and state.level ~= level
        or state.cap ~= nil and cap ~= nil and state.cap ~= cap)
    state.value, state.low, state.high, state.level, state.cap = value, low, high, level, cap
    if changed and not initial then Notify(state) end
end

local function OnValues(bar, value, low, high, level, cap)
    if secret(bar) then return end
    for container, state in pairs(states) do
        if state.bar == bar then
            local shown = container:GetShownBar()
            if not secret(shown) and shown == bar then Values(state, value, low, high, level, cap) end
        end
    end
end

local function Seed(state, fill)
    local low, high = fill:GetMinMaxValues()
    local level = fill.level
    if state.bar.supportsAnimation and fill.GetTargetValue then
        if secret(fill.pendingMin) or secret(fill.pendingMax) or secret(fill.pendingLevel) then return end
        low, high = fill.pendingMin or low, fill.pendingMax or high
        level = fill.pendingLevel or level
        Values(state, fill:GetTargetValue(), low, high, level, nil, true)
    else
        Values(state, fill:GetValue(), low, high, level, nil, true)
    end
end

-- ApplyPendingBarToShow updates the new bar before publishing its index.
-- Read it after that method returns, including deferred animation completions.
local function Shown(container)
    local state = states[container]
    if not state then return end
    local bar = container:GetShownBar()
    if secret(bar) or not bar then state.bar = nil; return end
    if state.bar == bar then return end
    local changed = state.previous and state.previous ~= bar
    state.previous, state.bar, state.value = bar, bar, nil
    if not Hook(bar, "SetBarValues", OnValues) then state.bar = nil; return end
    if bar.StatusBar then pcall(Seed, state, bar.StatusBar) end
    if changed then Notify(state) end
end

local function Detach(node)
    local state = selected[node]
    if not state then return end
    selected[node], state.nodes[node] = nil, nil
    if not next(state.nodes) then states[state.container] = nil end
end

local function Sample(node)
    local container = _G[node.Parameters[1].name .. "StatusTrackingBarContainer"]
    local state = selected[node]
    if state and state.container == container then return node.value end
    Detach(node)
    if not container or type(container.GetShownBar) ~= "function"
        or not Hook(container, "ApplyPendingBarToShow", Shown) then return C.PAUSED end
    state = states[container]
    if not state then
        state = {container=container, nodes={}}
        states[container] = state
        Shown(container)
    end
    state.nodes[node], selected[node] = true, state
    return -math.huge
end

for _, name in ipairs({"Main", "Secondary"}) do
    C:RegisterParameter(name, {type="Status Bar", value=name})
end
C:RegisterParameter("Status Bar Changed", {
    type="Event", category="Misc", value=-math.huge, ParameterTypes={"Status Bar"},
    Events={"PLAYER_ENTERING_WORLD"}, Call=Sample, OnDeactivate=Detach,
    OnEvent=function(node)
        Detach(node)
        node:SetValue()
    end,
})
