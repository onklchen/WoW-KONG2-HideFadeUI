-- Share equivalent reads while keeping condition state per expression.
local _, addon = ...
local Conditions = addon.Conditions
local base = Conditions.BaseParameter.SetValue
local secret, paused = Conditions.IsSecretValue, Conditions.PAUSED

-- Pool only equivalent reads. Operators, timestamps, listeners and stored
-- values always belong to the individual expression. No shared rule trees.
local groups, memberships = {}, {}
local function Leave(node)
    local group = memberships[node]
    if not group then return end
    group.nodes[node], memberships[node] = nil, nil
    group.count = group.count - 1
    if group.shared and group.count == 1 then
        group.shared, group.valid = false, false
        local due = Conditions.UpdateListeners[group]
        Conditions:SetSourcePolling(group, false)
        local remaining = next(group.nodes)
        Conditions:SetPolling(remaining, true, nil, due)
    elseif group.count == 0 then
        groups[group.kind][group.key] = nil
    end
end

local function Apply(group, value)
    if secret(value) then value = paused end
    if group.valid and group.last == value then return end
    group.last, group.valid = value, true
    -- A callback may edit, remove or suspend a different subscriber.
    local list = group.scratch or {}
    group.scratch = nil
    local n = 0
    for node in pairs(group.nodes) do n = n + 1; list[n] = node end
    for i = 1, n do
        local node = list[i]
        list[i] = nil
        if memberships[node] == group then
            local sample = value
            if group.kind == "speed" and value ~= paused then
                if type(value) ~= "number" then sample = paused
                elseif node.name == "Unit is Moving" then sample = value > 0
                elseif node.name == "Unit Speed (Percent)" then sample = value / 7 end
            end
            base(node, sample, true)
        end
    end
    group.scratch = list
end

local function Pause(group)
    Apply(group, paused)
end

local function TargetAbsent()
    local ok, exists = pcall(UnitExists, "target")
    return ok and not secret(exists) and exists == false
end

local function Poll(group)
    if group.target and TargetAbsent() then
        -- Each child decides whether its target notification is reliable.
        local members = {}
        for node in pairs(group.nodes) do members[#members+1] = node end
        for _, node in ipairs(members) do
            if memberships[node] == group then node:SetValue() end
        end
        return
    end
    local ok, value = pcall(group.read, group.key)
    if not ok then
        Pause(group)
        if not secret(value) then error(value) end
        return
    end
    Apply(group, value)
end

local function Join(node, kind, key, read, target)
    local bucket = groups[kind]
    if not bucket then bucket = {}; groups[kind] = bucket end
    local group = bucket[key]
    if not group then
        group = {key = key, kind = kind, nodes = {}, count = 0, read = read, target = target,
            updatePeriod = node.updatePeriod, receivesUpdates = true, combatSensitive = node.combatSensitive,
            OnUpdate = Poll, Pause = Pause}
        bucket[key] = group
    end
    memberships[node], group.nodes[node] = group, true
    group.count = group.count + 1
    if group.count == 3 and not group.shared then
        local due
        for member in pairs(group.nodes) do
            local time = Conditions.UpdateListeners[member]
            if time and (not due or time < due) then due = time end
            Conditions:SetPolling(member, false)
        end
        group.shared = true
        Conditions:SetSourcePolling(group, true, due)
    elseif group.shared then
        Conditions:SetPolling(node, false)
    end
    return group
end

local function Parse(text)
    local value = SecureCmdOptionParse(text)
    if secret(value) then return paused end
    return value ~= nil
end

-- Move the node between shared samples as its input changes. Without a usable
-- group the node polls itself, except while waiting for a target event.
local function Bind(node)
    local input = node.Parameters[1]
    local kind = node.sampleKind
    local key = input and input:GetValue()
    local target, wait
    if not input or input.paused or input.inactive or input.unavailable
        or secret(key) or type(key) ~= "string" or key == "" then
        key = nil
    elseif kind == "macro" then
        if input.name ~= "User-Entered Text" then key = nil end
    elseif kind ~= "speed" and key == "target" then
        local listeners = Conditions.EventListeners.PLAYER_TARGET_CHANGED
        -- Wait without polling only when the Target operand receives the change event.
        if input.name == "Target" and listeners and listeners[input] then
            target = true
            wait = TargetAbsent()
            if wait then key = nil end
        else
            key = nil
        end
    end
    local group = memberships[node]
    if group and group.key ~= key then Leave(node); group = nil end
    if key and not group then group = Join(node, kind, key, node.sampleRead, target) end
    if group then group.valid = false end
    if not group or not group.shared then Conditions:SetPolling(node, not wait) end
end

local function SetValue(node, value)
    if Conditions:IsActive(node) then Bind(node) end
    return base(node, value)
end

local function PauseNode(node)
    local group = memberships[node]
    if group and group.last ~= paused then group.valid = false end
    return Conditions.BaseParameter.Pause(node)
end

local function Update(node)
    local group = memberships[node]
    if group and group.target and TargetAbsent() then return SetValue(node) end
    return base(node)
end

local function ReadMacro(node)
    local text = node.Parameters[1]:GetValue()
    if secret(text) then return paused end
    local group = memberships[node]
    if group and group.shared then return Conditions.ReadOnce(group, Parse, text) end
    return Parse(text)
end

local function Register(name, kind, read)
    local def = Conditions.Parameters[name]
    if not def or def.unavailable or def.unavailableOnClient or not read then return end
    def.sampleKind, def.sampleRead = kind, read
    def.SetValue, def.OnUpdate, def.OnDeactivate = SetValue, Update, Leave
    def.Pause = PauseNode
    if kind == "macro" then def.Call = ReadMacro end
end

Register("Unit is Dead", "dead", UnitIsDead)
Register("Unit is Ghost", "ghost", UnitIsGhost)
Register("Unit is Dead or Ghost", "either", UnitIsDeadOrGhost)
Register("Macro", "macro", Parse)
if addon.Client.isClassicEra then
    Register("Unit Speed", "speed", GetUnitSpeed)
    Register("Unit Speed (Percent)", "speed", GetUnitSpeed)
    Register("Unit is Moving", "speed", GetUnitSpeed)
end
