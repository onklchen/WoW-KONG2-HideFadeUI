-- Build condition trees and dispatch events, samples and listener updates.
local _, addon = ...
local Conditions = {}
addon.Conditions = Conditions
Conditions.Client = addon.Client

local pairs = _G.pairs;
local ipairs = _G.ipairs;
local active = setmetatable({}, {__mode = "k"})
local suspended = setmetatable({}, {__mode = "k"})
local dormantChildren = setmetatable({}, {__mode = "k"})
local opaqueRecords = setmetatable({}, {__mode = "k"})
local missingEvents, chatEvents = {}, {}
-- Never edit shared definitions or persist per-instance event choices.
local eventOverrides = setmetatable({}, {__mode = "k"})
local pollingOverrides = setmetatable({}, {__mode = "k"})
local EVENT_FALLBACK_PERIOD = 1
local nextPollAt = math.huge
local pollWait = math.huge
local clock = GetTime
local refreshRegistered = false

-- The list chosen on activation or operand replacement. Selection alone
-- does not guarantee that the client accepted every registration.
function Conditions.SelectedEvents(node)
    return eventOverrides[node] or node.Events
end

local function PollPeriod(param)
    if param.receivesUpdates then
        local override = pollingOverrides[param]
        if override ~= false then return override or param.updatePeriod end
        return nil
    end
    if param.eventOnly or param.type == "Event" or type(param.Call) ~= "function" then return nil end
    local events = Conditions.SelectedEvents(param)
    if not events then return nil end
    for _, event in pairs(events) do
        if missingEvents[event] then return EVENT_FALLBACK_PERIOD end
    end
end

-- Each listener stores an absolute due time. The complete listener table is
-- traversed only when the earliest scheduled condition is due, not per frame.
local function StartPolling(Param, initialDelay)
    local due = clock() + initialDelay
    Conditions.UpdateListeners[Param] = due
    if due < nextPollAt then
        nextPollAt = due
        pollWait = initialDelay
    end
    Conditions.frame:SetScript("OnUpdate", Conditions.PollUpdates)
end

local function StopPolling(Param)
    Conditions.UpdateListeners[Param] = nil
    if not next(Conditions.UpdateListeners) then
        nextPollAt = math.huge
        pollWait = math.huge
        Conditions.frame:SetScript("OnUpdate", nil)
    end
end

function Conditions:SetPolling(node, enabled, period, firstDue)
    if not active[node] or not node.receivesUpdates then return end
    local oldPeriod = PollPeriod(node)
    if enabled then
        pollingOverrides[node] = period
        local nextPeriod = PollPeriod(node)
        if not self.UpdateListeners[node] or oldPeriod ~= nextPeriod then
            local delay = firstDue and math.max(0, firstDue - clock()) or nextPeriod
            StartPolling(node, delay)
        end
    else
        pollingOverrides[node] = false
        if self.UpdateListeners[node] then StopPolling(node) end
    end
end

-- Runtime-only sources use the same deadline driver as individual nodes.
function Conditions:SetSourcePolling(source, enabled, due)
    if not enabled then return StopPolling(source) end
    StartPolling(source, due and math.max(0, due - clock()) or source.updatePeriod)
end

function Conditions:IsActive(node)
    return active[node] == true
end

local function StopRefreshWhenIdle()
    if refreshRegistered and not next(active) then
        Conditions.frame:UnregisterEvent("PLAYER_REGEN_ENABLED")
        refreshRegistered = false
    end
end
local function InRestrictedCombat()
    return type(InCombatLockdown) == "function" and InCombatLockdown()
end
local function IsSecret(v)
    return type(issecretvalue) == "function" and issecretvalue(v)
end
-- Never perform arithmetic/comparisons on secret values, including outside combat.
-- A distinct marker is required: nil is a valid result for some conditions.
Conditions.PAUSED = Conditions.PAUSED or {}
-- A condition deliberately omitted from Boolean composition (e.g. an
-- unlearned spell) is distinct from both false and a secret/unknown value.
Conditions.INACTIVE = Conditions.INACTIVE or {}
Conditions.IsSecretValue = IsSecret
local function IsSecretError(message)
    return type(message) == "string" and message:lower():find("secret", 1, true) ~= nil
end
local function ContainsSecret(...)
    for i = 1, select("#", ...) do
        if IsSecret(select(i, ...)) then return true end
    end
    return false
end

-- Preserve the original condition name in saved profiles. A missing implementation
-- stays editable as an inert placeholder rather than aborting the entire profile.
function Conditions:MakePlaceholder(name, expectedType)
    if self.Parameters[name] then return end
    if type(expectedType) == "table" then expectedType = expectedType[1] end
    if not expectedType or expectedType == "Any" then expectedType = "Truth" end
    self:RegisterParameter(name, {
        type = expectedType, category = "Unavailable", isHidden = true,
        description = "Legacy condition unavailable on this client; original settings retained.",
        GetConfigString = function(self) return "Unavailable: " .. self.name end,
        Call = function(self) return self.value end,
        unavailable = true,
    })
end

function Conditions:RefreshAll()
    local done = {}
    local function refresh(param)
        if done[param] then return end
        done[param] = true
        if param.Parameters then
            for _, child in ipairs(param.Parameters) do refresh(child) end
        end
        if param.Call and not param.unavailable then param:SetValue() end
    end
    for param in pairs(active) do refresh(param) end
end


-- Client Interface --------------------------------------------------------------------------------
local function CreateParameter(self, deferActivation, name, ...)
    assert(type(name) == "string", "Bad param #1 (string expected, got "..tostring(name)..")")
    local definition = self.Parameters[name]
    assert(definition, "Invalid name: "..name)

    local Parameter = {
        name = name,
    }

    if definition.ParameterTypes then
        Parameter.Parameters = {...}
    else
        Parameter.value = ...
        if Parameter.value == nil and definition.isUserEntered then Parameter.value = definition.value end
    end

    self:Inflate(Parameter, nil, deferActivation)

    -- A new editor node gets its defaults once. A saved node never comes
    -- through this path, so its selected children remain unchanged.
    local defaults = Parameter.Init
    if defaults then
        local function CreateChild(...)
            return CreateParameter(self, deferActivation, ...)
        end
        xpcall(function() defaults(Parameter, CreateChild) end, geterrorhandler())
    end

    return Parameter
end

function Conditions:Create(name, ...)
    return CreateParameter(self, false, name, ...)
end

function Conditions:CreateSuspended(name, ...)
    return CreateParameter(self, true, name, ...)
end

local function UnbindEvents(node)
    local events = Conditions.SelectedEvents(node)
    eventOverrides[node] = nil
    if events then
        for _, event in pairs(events) do Conditions:UnregisterEvent(event, node) end
    end
end

local function BindEvents(node, events)
    if events ~= node.Events then eventOverrides[node] = events end
    if events then
        for _, event in pairs(events) do Conditions:RegisterEvent(event, node) end
    end
end

-- Only non-periodic predicates may change their event list. A failed
-- registration still needs the engine's normal one-second fallback.
function Conditions:UseEvents(node, events)
    if not active[node] or node.receivesUpdates then return false end
    events = events or node.Events
    if Conditions.SelectedEvents(node) == events then return false end
    UnbindEvents(node)
    if self.UpdateListeners[node] then StopPolling(node) end
    BindEvents(node, events)
    return true
end

--- Release engine state in place and restore dormant operands.
---@param Param KongCondition
function Conditions:Deflate(Param)
    assert(type(Param) == "table", "Bad param #1 (table expected, got "..tostring(Param)..")")
    assert(type(Param.name) == "string", "Name required, got "..tostring(Param.name)..")")

    if not active[Param] and not suspended[Param] then return end
    local wasActive = active[Param]
    active[Param], suspended[Param] = nil, nil
    self:CancelScheduled(Param)
    if wasActive and Param.OnDeactivate then
        xpcall(function() Param:OnDeactivate() end, geterrorhandler())
    end
    if wasActive then UnbindEvents(Param) end

    StopPolling(Param)
    pollingOverrides[Param] = nil
    active[Param] = nil

    Param.ValueListeners = nil
    Param.StructureListeners, Param.structureCallback = nil, nil

    if Param.Parameters then
        for _, child in ipairs(Param.Parameters) do
            -- Placeholder nodes may carry nested records without an active
            -- implementation. Leave those untouched.
            if active[child] or suspended[child] then self:Deflate(child) end
        end
        -- Saved parameters unknown to this client did not participate in
        -- evaluation. Put them back at their original numeric positions.
        local dormant = dormantChildren[Param]
        if dormant then
            for position, child in pairs(dormant) do
                Param.Parameters[position] = child
            end
            dormantChildren[Param] = nil
        end
    end

    if not Param.isUserEntered and not Param.unavailable then
        Param.value = nil
    end

    -- Runtime-only omission marker must never leak into SavedVariables.
    Param.inactive = nil
    Param.paused = nil
    Param._errorReported = nil
    Param._eventErrorReported = nil
    Param._updateErrorReported = nil
    setmetatable(Param, nil)
    local original = opaqueRecords[Param]
    if original then
        for key in pairs(Param) do Param[key] = nil end
        for key, value in pairs(original) do Param[key] = value end
        opaqueRecords[Param] = nil
    end
    if wasActive then StopRefreshWhenIdle() end
end

-- Suspension keeps tree identity/data but releases all evaluation subscriptions.
---@param node KongCondition
function Conditions:Suspend(node)
    if not active[node] then return end
    active[node], suspended[node] = nil, true
    self:CancelScheduled(node)
    StopPolling(node)
    pollingOverrides[node] = nil
    if node.OnDeactivate then xpcall(function() node:OnDeactivate() end, geterrorhandler()) end
    UnbindEvents(node)
    for _, child in ipairs(node.Parameters or {}) do self:Suspend(child) end
    StopRefreshWhenIdle()
end

local function Activate(node)
    suspended[node], active[node] = nil, true
    if not refreshRegistered then
        refreshRegistered = Conditions.frame:RegisterEvent("PLAYER_REGEN_ENABLED") ~= false
    end
    BindEvents(node, node.SelectEvents and node:SelectEvents() or node.Events)
    if node.receivesUpdates then StartPolling(node, node.updatePeriod) end
    if node.OnActivate and not node.unavailable then xpcall(function() node:OnActivate() end, geterrorhandler()) end
    if node.unavailable then
        node:Pause()
    elseif node.Call then
        xpcall(function() node:SetValue() end, geterrorhandler())
    end
end

---@param node KongCondition
function Conditions:Resume(node)
    if not suspended[node] or node._legacyPause then return end
    for _, child in ipairs(node.Parameters or {}) do self:Resume(child) end
    Activate(node)
end

-- Runtime and editor must agree on client-specific legacy operands.
function Conditions:DefinitionFor(node)
    local definition = node and self.Parameters[node.name]
    if definition and definition.ResolveUnavailable then
        return definition.ResolveUnavailable(node) or definition
    end
    return definition
end

-- Resolvers may select different implementations for the same saved name.
-- Only the method lookup is shared. Each node owns its values and listeners.
local instanceMetas = setmetatable({}, {__mode = "kv"})

--- Inflate in place. The same table now has engine methods.
---@param Param KongConditionRecord|KongCondition
---@param expectedType? string|string[]
---@param deferActivation? boolean
function Conditions:Inflate(Param, expectedType, deferActivation)
    assert(type(Param) == "table", "Bad param #1 (table expected, got "..tostring(Param)..")")
    assert(type(Param.name) == "string", "Name required, got "..tostring(Param.name)..")")
    if not self.Parameters[Param.name] then self:MakePlaceholder(Param.name, expectedType) end

    if not getmetatable(Param) then
        -- A rejected legacy expression stays inspectable, with no active
        -- descendants, event subscriptions or implicit default evaluation.
        if Param._legacyPause then
            opaqueRecords[Param] = addon.ProfileData.Copy(Param)
            deferActivation = true
        end
        local definition = self.Parameters[Param.name]
        if definition.unavailable then
            opaqueRecords[Param] = addon.ProfileData.Copy(Param)
            definition = self:DefinitionFor(Param)
        end
        if Param.name == "Unit is Mounted" then Param._check = nil end
        local meta = instanceMetas[definition]
        if not meta then
            meta = {__index = definition}
            instanceMetas[definition] = meta
        end
        setmetatable(Param, meta)
        suspended[Param] = true
        -- Event timestamps are session-local. Resume keeps the live value;
        -- inflating a saved record starts with the definition's default.
        if Param.type == "Event" and not Param.unavailable then Param.value = nil end

        Param.ValueListeners = {}
        Param.StructureListeners, Param.structureCallback = nil, nil

        Param.Parameters = Param.Parameters or {}
        if Param.ParameterTypes then
            -- Keep extra serialized children outside the active expression
            -- tree, but restore them on Deflate for full round-tripping.
            local expected = #Param.ParameterTypes
            if #Param.Parameters > expected then
                local dormant = {}
                for i = expected + 1, #Param.Parameters do
                    dormant[i] = Param.Parameters[i]
                    Param.Parameters[i] = nil
                end
                dormantChildren[Param] = dormant
            end
            for i, paramType in ipairs(Param.ParameterTypes) do
                if not Param.Parameters[i] then
                    local kind = type(paramType) == "table" and paramType[1] or paramType
                    local default = Conditions:GetTypeDefault(kind == "Any" and "Truth" or kind):GetName()
                    Param.Parameters[i] = CreateParameter(self, deferActivation, default)
                else
                    self:Inflate(Param.Parameters[i], paramType, deferActivation)
                end

                if Param.Parameters[i].AddListener then
                    Param.Parameters[i]:AddListener(Param.SetValue, Param)
                end
                if Param.Parameters[i].AddStructureListener then
                    Param.Parameters[i]:AddStructureListener(Param.FireStructureChanged, Param)
                end
            end
        end

        if Param._legacyPause then Param:Pause()
        elseif not deferActivation then Activate(Param) end
    end
end

-- Validators can inspect computed arguments without evaluating the entire rule
-- or running the activation hooks of the detached tree.
local function ReadValidationValue(node)
    if node.combatSensitive and InRestrictedCombat() then return node.value end
    node.GetValue = nil
    local ok, value = pcall(node.Call, node)
    node.GetValue = ReadValidationValue
    if ok and not IsSecret(value) and value ~= Conditions.PAUSED then return value end
    return node.value
end

function Conditions:ValidatePrepared(root, validate, previous)
    local reads = {}
    local function PrepareReads(node)
        if not suspended[node] or node.unavailable then return end
        if node.Call and not node.isUserEntered and node.type ~= "Event" and rawget(node, "GetValue") == nil then
            node.GetValue = ReadValidationValue
            reads[#reads + 1] = node
        end
        for index in ipairs(node.ParameterTypes or {}) do PrepareReads(node.Parameters[index]) end
    end
    local ok, reason = pcall(function()
        PrepareReads(root)
        validate(root, previous)
    end)
    for _, node in ipairs(reads) do node.GetValue = nil end
    if not ok then error(reason, 0) end
end

-- Base Function -----------------------------------------------------------------------------------
Conditions.BaseParameter = Conditions.BaseParameter or {}
Conditions.BaseParameter.category = "Misc"

function Conditions.BaseParameter:GetName()
    return self.name
end

function Conditions.BaseParameter:GetType()
    return self.type
end

function Conditions.BaseParameter:GetVersion()
    return self.version or 1
end

function Conditions.BaseParameter:GetParameter(index)
    return self.Parameters[index]
end

-- Only fixed Player/Pet operands may narrow a shared event. Keep the
-- ordinary listener filters for aliases, mixed units and older clients.
local resources = {UNIT_HEALTH=true, UNIT_MAXHEALTH=true, UNIT_POWER_UPDATE=true, UNIT_MAXPOWER=true}
local registeredUnit = {}
local function SharedUnit(listeners)
    local unit
    for node in pairs(listeners) do
        local slot = node.resourceUnit
        local child = slot and node.Parameters and node.Parameters[slot]
        if not child or IsSecret(child.value) then return end
        local token = child.name == "Player" and "player" or child.name == "Pet" and "pet"
        if not token or child.value ~= token or (unit and unit ~= token) then return end
        unit = token
    end
    return unit
end

-- Rebind only on subscription changes. Fall back to the existing global
-- registration and missing-event policy if the client refuses a filter.
local function BindResource(event, listeners)
    local frame = Conditions.frame
    local unit = frame.RegisterUnitEvent and SharedUnit(listeners)
    if registeredUnit[event] == (unit or false) then return true end
    if registeredUnit[event] ~= nil then frame:UnregisterEvent(event) end
    registeredUnit[event] = nil
    if unit then
        local ok, accepted = pcall(frame.RegisterUnitEvent, frame, event, unit)
        if ok and not IsSecret(accepted) and accepted ~= false then
            registeredUnit[event] = unit
            return true
        end
    end
    local ok, accepted = pcall(frame.RegisterEvent, frame, event)
    if ok and not IsSecret(accepted) and accepted ~= false then
        registeredUnit[event] = false
        return true
    end
    return false
end

local function RefreshResource(event, listeners)
    if BindResource(event, listeners) then return end
    missingEvents[event] = true
    Conditions.EventListeners[event] = nil
    for node in pairs(listeners) do
        local period = PollPeriod(node)
        if period and not Conditions.UpdateListeners[node] then StartPolling(node, period) end
    end
end

function Conditions.BaseParameter:SetParameter(index, Parameter, preservePrevious)
    assert(type(index) == "number", "Bad param #1 (number expected, got "..tostring(index)..")")
    assert(type(Parameter) == "table", "Bad param #2 (table expected, got "..tostring(Parameter)..")")

    local previousParam = self.Parameters[index]

    -- Remove the old parameter
    if previousParam then
        if previousParam.RemoveListener then
            previousParam:RemoveListener(self.SetValue, self)
        end
        if previousParam.RemoveStructureListener then
            previousParam:RemoveStructureListener(self.FireStructureChanged, self)
        end
        if not preservePrevious then
            Conditions:Deflate(previousParam)
        end
    end

    -- Add the new parameter
    self.Parameters[index] = Parameter
    if suspended[self] then Conditions:Suspend(Parameter) end
    if Parameter.AddListener then
        Parameter:AddListener(self.SetValue, self)
    end
    if Parameter.AddStructureListener then
        Parameter:AddStructureListener(self.FireStructureChanged, self)
    end

    if active[self] and self.SelectEvents then
        Conditions:UseEvents(self, self:SelectEvents())
    end
    if active[self] and self.resourceUnit == index then
        for _, event in ipairs(Conditions.SelectedEvents(self) or {}) do
            local row = resources[event] and Conditions.EventListeners[event]
            if row and row[self] then RefreshResource(event, row) end
        end
    end
    self:SetValue()
    self:FireStructureChanged()

    return previousParam
end

function Conditions.BaseParameter:IsValid()
    return true
end

function Conditions.BaseParameter:AddListener(arg1, arg2, ...)

    local Instance, Callback, Parameters

    if type(arg1) == "table" then
        assert(type(arg2) == "function",
            "Bad param #2 (function expected, got "..tostring(arg2)..")")

        Instance = arg1
        Callback = arg2
        Parameters = {arg1, ...}
    else
        assert(type(arg1) == "function",
            "Bad param #1 (table or function expected, got "..tostring(arg1)..")")

        Instance = 1
        Callback = arg1
        Parameters = {arg2, ...}
    end

    self.ValueListeners[Callback] = self.ValueListeners[Callback] or {}
    assert(nil == self.ValueListeners[Callback][Instance], "Listener already registered")
    self.ValueListeners[Callback][Instance] = Parameters
    if self.OnValueListenersChanged then self:OnValueListenersChanged() end
end

function Conditions.BaseParameter:RemoveListener(arg1, arg2)

    local Instance, Callback

    if type(arg1) == "table" then
        assert(type(arg2) == "function",
            "Bad param #2 (function expected, got "..tostring(arg2)..")")

        Instance = arg1
        Callback = arg2

    else
        assert(type(arg1) == "function",
            "Bad param #1 (table or function expected, got "..tostring(arg1)..")")

        Instance = 1
        Callback = arg1
    end

    -- Unload/Apply may detach an already suspended registration.
    if not self.ValueListeners or not self.ValueListeners[Callback]
        or not self.ValueListeners[Callback][Instance] then return end
    self.ValueListeners[Callback][Instance] = nil

    if not next(self.ValueListeners[Callback]) then
        self.ValueListeners[Callback] = nil
    end
    if self.OnValueListenersChanged then self:OnValueListenersChanged() end
end

function Conditions.BaseParameter:FireValueChanged()
    -- Skip the dispatch closure when there is nobody to notify.
    local listeners = self.ValueListeners
    if not listeners or not next(listeners) then return end
    -- Each dispatch owns its callback state. Nested condition updates must not
    -- overwrite the callback/arguments of the outer dispatch.
    local callback, params
    local function fire()
        callback(unpack(params))
    end
    for Callback, Instances in pairs(listeners) do
        for _, Params in pairs(Instances) do
            callback, params = Callback, Params
            xpcall(fire, geterrorhandler())
        end
    end
end

function Conditions.BaseParameter:GetValue()
    if self.inactive then return Conditions.INACTIVE end
    return self.value
end

function Conditions.BaseParameter:SetInactive()
    if self._legacyRequired then return self:Pause() end
    Conditions:CancelScheduled(self)
    if self.inactive and not self.paused then return false end
    self.inactive = true
    self.paused = nil
    -- No periodic range checks while the configured ability is unavailable.
    -- SPELLS_CHANGED / target changes can resume the condition immediately.
    if self.receivesUpdates then StopPolling(self) end
    self:FireValueChanged()
    return false
end

-- Notify dependent expressions when the ability to evaluate changes, even if
-- the last *valid* value is identical. An unavailable value is not false.
function Conditions.BaseParameter:Pause()
    Conditions:CancelScheduled(self)
    if self.paused and not self.inactive then return false end
    self.inactive = nil
    self.paused = true
    self:FireValueChanged()
    return false
end

function Conditions.BaseParameter:SetValue(value, sampled)
    if suspended[self] then return false end
    if self.unavailable or IsSecret(value) then return self:Pause() end
    if self.combatSensitive and InRestrictedCombat() then
        return self:Pause()
    end
    if self.Parameters then
        for _, child in ipairs(self.Parameters) do
            if child.paused or child.unavailable then return self:Pause() end
            -- Logical operators decide how an omitted leaf affects siblings.
            -- Other operators cannot safely consume a missing input.
            if child.inactive and self.name ~= "Condition" and self.name ~= "And"
                and self.name ~= "Or" and self.name ~= "Not" then
                return self:SetInactive()
            end
        end
    end
    if value == nil and not sampled then
        if not self.Call or self.unavailable then return false end
        local status, result = pcall(self.Call, self)
        if not status then
            -- Unexpected errors are reported once; secret-value errors are
            -- expected restrictions, not add-on defects or user-action errors.
            if not IsSecretError(result) and not self._errorReported then
                self._errorReported = true
                if type(geterrorhandler) == "function" then
                    geterrorhandler()("Kong condition '" .. self.name .. "': " .. tostring(result))
                end
            end
            return self:Pause()
        end
        value = result
    end
    if IsSecret(value) or value == Conditions.PAUSED then
        return self:Pause()
    end
    if value == Conditions.INACTIVE then return self:SetInactive() end
    -- A Call might have discovered a paused descendant during evaluation.
    if self.Parameters then
        for _, child in ipairs(self.Parameters) do
            if child.paused or child.unavailable then return self:Pause() end
            if child.inactive and self.name ~= "Condition" and self.name ~= "And"
                and self.name ~= "Or" and self.name ~= "Not" then
                return self:SetInactive()
            end
        end
    end
    local resumed = self.paused or self.inactive
    self.paused = nil
    self.inactive = nil
    if resumed and self.receivesUpdates and not Conditions.UpdateListeners[self] then
        local period = PollPeriod(self)
        if period then StartPolling(self, period) end
    end
    self._errorReported = nil
    local changed = value ~= self.value
    if changed then self.value = value end
    if changed or resumed then self:FireValueChanged() end
    return true
end

-- One subscriber: structureCallback is the function and StructureListeners
-- holds its single target directly. Multiple subscribers use a callback map.
-- Replace that map on mutation so changes take effect on the next dispatch.
function Conditions.BaseParameter:AddStructureListener(callback, ...)
    assert(type(callback) == "function", "Expected a structure callback")
    local current, single = self.StructureListeners, self.structureCallback
    if select("#", ...) == 1 and type((...)) == "table" and (not current or single == callback) then
        self.structureCallback, self.StructureListeners = callback, ...
        return
    end
    local updated = {}
    if single then
        updated[single] = {current}
        self.structureCallback = nil
    elseif current then
        for fn, args in pairs(current) do updated[fn] = args end
    end
    updated[callback] = {n = select("#", ...), ...}
    self.StructureListeners = updated
end

function Conditions.BaseParameter:RemoveStructureListener(callback)
    local current, single = self.StructureListeners, self.structureCallback
    if not current then return end
    if single then
        if single == callback then self.StructureListeners, self.structureCallback = nil, nil end
    elseif current[callback] then
        local updated = {}
        for fn, args in pairs(current) do
            if fn ~= callback then updated[fn] = args end
        end
        self.StructureListeners = next(updated) and updated or nil
    end
end

function Conditions.BaseParameter:FireStructureChanged()
    if self.IsMet and Conditions.RootChanged then Conditions.RootChanged(self) end
    local current, single = self.StructureListeners, self.structureCallback
    if not current then return end
    if single then
        xpcall(function() single(current) end, geterrorhandler())
    else
        for fn, args in pairs(current) do
            xpcall(function() fn(unpack(args, 1, args.n or #args)) end, geterrorhandler())
        end
    end
end

function Conditions.BaseParameter:GetConfigString()
    return self.configString or self.name
end

function Conditions.BaseParameter:OnEvent(_)
    self:SetValue()
end

Conditions.BaseParameter.updatePeriod = .1
function Conditions.BaseParameter:OnUpdate(_)
    self:SetValue()
end

-- A frame export already owns an independent deep copy of this subtree.
---@param parameter KongCondition
---@param copied? table # Independent deep copy of this node, if already available.
---@return KongConditionRecord record
function Conditions:Serialize(parameter, copied)
    local visited = {}
    local function Restore(source, destination)
        if visited[source] then return visited[source] end
        local original = opaqueRecords[source]
        if original then return addon.ProfileData.Copy(original) end
        visited[source] = destination
        local implementation = Conditions.Parameters[source.name]
        if implementation and not implementation.isUserEntered and not implementation.unavailable then
            destination.value = nil
        end
        for index, child in ipairs(source.Parameters or {}) do
            destination.Parameters[index] = Restore(child, destination.Parameters[index])
        end
        for index, child in pairs(dormantChildren[source] or {}) do
            destination.Parameters[index] = addon.ProfileData.Copy(child)
        end
        return destination
    end
    return Restore(parameter, copied or addon.ProfileData.Copy(parameter))
end

-- Condition API -----------------------------------------------------------------------------------
function Conditions:RegisterParameter(name, Param)
    assert(type(name) == "string", "Bad param #1 (string expected, got "..tostring(name)..")")
    assert(type(Param) == "table", "Bad param #2 (table expected, got "..tostring(Param)..")")
    assert(type(Param.type) == "string", "Type required, got "..tostring(Param.type)..")")

    Param.name = name
    if Param.type == "Power" and type(Param.value) == "number" then
        Param.unavailableOnClient = not addon.Client.SupportsPower(Param.value)
    end
    setmetatable(Param, {__index=Conditions.BaseParameter})
    if Param:GetVersion() > self:GetParameterVersion(Param.name) then
        self.Parameters[name] = Param
        self.TypeDefaults[Param.type] = self.TypeDefaults[Param.type] or Param
    end
end

function Conditions:GetParameterVersion(name)
    assert(type(name) == "string", "Bad param #1 (string expected, got "..tostring(name)..")")

    if self.Parameters[name] then
        return self.Parameters[name].version or 1
    end
    return 0
end

function Conditions:SetTypeDefault(class, name)
    assert(type(class) == "string", "Bad param #1 (string expected, got "..tostring(class)..")")
    assert(type(name) == "string", "Bad param #1 (string expected, got "..tostring(name)..")")
    assert(self.Parameters[name], "Invalid Function name: "..name)

    self.TypeDefaults[class] = self.Parameters[name]
end

-- Internal ----------------------------------------------------------------------------------------
function Conditions:GetTypeDefault(class)
    assert(type(class) == "string" or type(class) == "table",
        "Bad param #1 (string or table expected, got "..tostring(class)..")")

    if (type(class) == "table") then
        return self.TypeDefaults[class[1]] or error("Unknown type: "..class[1])
    else
        return self.TypeDefaults[class] or error("Unknown type: "..class)
    end
end

-- One cancellable deadline per owner, shared by conditions and observers.
-- The token also invalidates C_Timer.After callbacks on older clients.
local deadlines = setmetatable({}, {__mode = "k"})
function Conditions:HasScheduledWithin(owner, delay)
    local token = deadlines[owner]
    return token ~= nil and token.due <= clock() + math.max(0.001, delay)
end

function Conditions:CancelScheduled(owner)
    local token = deadlines[owner]
    deadlines[owner] = nil
    if token then token.callback = nil end
    if token and token.timer and token.timer.Cancel then token.timer:Cancel() end
end

function Conditions:Schedule(owner, delay, callback, keepPending)
    if suspended[owner] then return false end
    if keepPending and deadlines[owner] then return true end
    self:CancelScheduled(owner)
    if not addon.Client.capabilities.timers then return false end
    if IsSecret(delay) or type(delay) ~= "number" or delay ~= delay
        or delay == math.huge or delay == -math.huge then return false end
    delay = math.max(0.001, delay)
    local token = {due = clock() + delay, callback = callback, owner = setmetatable({owner}, {__mode = "v"})}
    deadlines[owner] = token
    local function fire()
        local currentOwner = token.owner[1]
        if not currentOwner or deadlines[currentOwner] ~= token then return end
        deadlines[currentOwner] = nil
        local pending = token.callback
        token.callback = nil
        if pending then xpcall(pending, geterrorhandler()) end
    end
    if C_Timer.NewTimer then token.timer = C_Timer.NewTimer(delay, fire)
    else C_Timer.After(delay, fire) end
    return true
end

function Conditions:RegisterEvent(event, Param)
    local listeners = self.EventListeners[event]
    if not listeners and not missingEvents[event] then
        local ok, registered = true, true
        if not resources[event] and not (event == "PLAYER_REGEN_ENABLED" and refreshRegistered) then
            ok, registered = pcall(self.frame.RegisterEvent, self.frame, event)
        end
        -- Older clients may return nil on success.
        if ok and registered ~= false then
            listeners = {}
            if event:sub(1, 9) == "CHAT_MSG_" then chatEvents[event] = true end
            self.EventListeners[event] = listeners
        else
            missingEvents[event] = true
        end
    end
    if not listeners then
        local period = PollPeriod(Param)
        if period and not self.UpdateListeners[Param] then StartPolling(Param, period) end
        return false
    end
    listeners[Param] = true
    if resources[event] then RefreshResource(event, listeners) end
    return not missingEvents[event]
end

function Conditions:UnregisterEvent(event, Param)
    local listeners = self.EventListeners[event]
    if not listeners then return end
    listeners[Param] = nil
    if not next(listeners) then
        self.EventListeners[event] = nil
        registeredUnit[event] = nil
        if event ~= "PLAYER_REGEN_ENABLED" or not refreshRegistered then
            self.frame:UnregisterEvent(event)
        end
    elseif resources[event] then
        RefreshResource(event, listeners)
    end
end

Conditions.frame = CreateFrame("Frame");

Conditions.frame:SetScript("OnEvent", function(_, event, ...)
    if Conditions.EventListeners[event] then
        local secretArgs = ContainsSecret(...)
        for Param in pairs(Conditions.EventListeners[event]) do
            -- Some event filters guard each argument and can still use the
            -- readable parts of a mixed payload.
            local guardedArgs = secretArgs and not Param.handlesSecretEventArguments
            if (Param.combatSensitive and InRestrictedCombat())
                or (guardedArgs and not Param.recheckOnSecretEvent) then
                Param:Pause()
            else
                -- Some safe predicates only need to re-read their public API
                -- value. A secret UNIT_* event argument must not pause them
                -- indefinitely or be inspected by their OnEvent filters.
                local result, errMsg
                if guardedArgs and Param.refireOnSecretEvent then
                    -- A stable UnitToken parameter (e.g. Target) must notify
                    -- dependent conditions even if the token string is unchanged.
                    result, errMsg = pcall(Param.FireValueChanged, Param)
                elseif guardedArgs then
                    result, errMsg = pcall(Param.SetValue, Param)
                else
                    result, errMsg = pcall(Param.OnEvent, Param, event, ...)
                end
                if not result then
                    if IsSecretError(errMsg) then
                        Param:Pause()
                    elseif not Param._eventErrorReported then
                        Param._eventErrorReported = true
                        geterrorhandler()(errMsg)
                    end
                else
                    Param._eventErrorReported = nil
                end
            end
        end
    end
end)

-- Cache only a public result within one synchronous dispatch. Nested
-- events get an independent scope, even at the same GetTime timestamp.
local batch, spare
local revision = 0
function Conditions.ReadOnce(key, read, ...)
    if batch == nil then return read(...) end
    if batch == false then batch, spare = spare or {}, nil end
    local result = batch[key]
    if result == nil then
        local started = revision
        result = read(...)
        -- A nested event inside the reader may have invalidated this sample.
        if started == revision and not IsSecret(result) then batch[key] = result end
    end
    return result
end

local function EndBatch(parent)
    if batch then
        for key in pairs(batch) do batch[key] = nil end
        spare = batch
    end
    -- A nested event may have replaced the target or its reaction.
    -- The outer dispatch must sample again even at the same timestamp.
    if parent then
        revision = revision + 1
        for key in pairs(parent) do parent[key] = nil end
    end
    batch = parent
end

-- Extend event-style reads to synchronous timer and native range callbacks.
-- Restore the caller's scope on failure. No sample survives the callback.
local currentEvent
function Conditions.IsPowerUpdate()
    return currentEvent == "UNIT_POWER_UPDATE" or currentEvent == "UNIT_MAXPOWER"
end

function Conditions.WithReadBatch(callback, ...)
    local parent, previousEvent = batch, currentEvent
    currentEvent = nil
    batch = false
    local ok, err = pcall(callback, ...)
    currentEvent = previousEvent
    EndBatch(parent)
    if not ok then error(err, 0) end
end

local dueNodes = {}
-- Snapshot due listeners only after the driver reaches its deadline.
local function DispatchDue(now, elapsed)
    -- A callback can dissolve a group and register its last member.
    -- Never iterate the live hash across that insertion.
    local count = 0
    for node, due in pairs(Conditions.UpdateListeners) do
        if due <= now then
            count = count + 1
            dueNodes[count] = node
        end
    end
    for i = 1, count do
        local Param = dueNodes[i]
        dueNodes[i] = nil
        local due = Conditions.UpdateListeners[Param]
        if due and due <= now then
            Conditions.UpdateListeners[Param] = now + PollPeriod(Param)
            if Param.combatSensitive and InRestrictedCombat() then
                Param:Pause()
            else
                local result, errMsg = pcall(Param.OnUpdate, Param, elapsed)
                if not result then
                    if IsSecretError(errMsg) then
                        Param:Pause()
                    elseif not Param._updateErrorReported then
                        Param._updateErrorReported = true
                        geterrorhandler()(errMsg)
                    end
                else
                    Param._updateErrorReported = nil
                end
            end
        end
    end
end

function Conditions.PollUpdates(_, elapsed)
    pollWait = pollWait - elapsed
    if pollWait > 0 then return end
    local now = clock()
    if now < nextPollAt then
        pollWait = nextPollAt - now
        return
    end
    Conditions.WithReadBatch(DispatchDue, now, elapsed)
    nextPollAt = math.huge
    for _, due in pairs(Conditions.UpdateListeners) do
        if due < nextPollAt then nextPollAt = due end
    end
    pollWait = nextPollAt - clock()
    if nextPollAt == math.huge then
        Conditions.frame:SetScript("OnUpdate", nil)
    end
end

Conditions.Parameters = {}
Conditions.TypeDefaults = {}
Conditions.EventListeners = {}
Conditions.UpdateListeners = {}
local originalOnEvent = Conditions.frame:GetScript("OnEvent")
local function DispatchEvent(self, event, ...)
    currentEvent = event
    originalOnEvent(self, event, ...)
    -- Refresh children before parents once restrictions are lifted.
    if event == "PLAYER_REGEN_ENABLED" then Conditions:RefreshAll() end
end

Conditions.frame:SetScript("OnEvent", function(self, event, ...)
    -- Drop the entire chat payload before the batch and secret-argument scan.
    if chatEvents[event] then Conditions.WithReadBatch(DispatchEvent, self, event)
    else Conditions.WithReadBatch(DispatchEvent, self, event, ...) end
end)
