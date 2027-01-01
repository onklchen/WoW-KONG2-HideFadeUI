-- Validate serialized shape before any runtime or editor mutation.
local _, A = ...
local Conditions, ProfileData = A.Conditions, A.ProfileData
local Validation = {}
A.RecordValidation = Validation

local fadeKeys = {alphaIn = true, alphaOut = true, secondsIn = true, secondsOut = true, secondsTillOut = true}

local function CheckSavedFade(values)
    assert(type(values) == "table", "Missing fade settings")
    for key in pairs(fadeKeys) do
        local value = rawget(values, key)
        if value ~= nil then
            assert(not Conditions.IsSecretValue(value) and type(value) == "number"
                and value == value and value >= 0 and value < math.huge, "Invalid " .. key)
            assert((key ~= "alphaIn" and key ~= "alphaOut") or value <= 1, "Alpha must be between 0 and 1")
        end
    end
end

local function CheckSavedCondition(node, seen, depth)
    assert(type(node) == "table" and type(node.name) == "string", "Invalid condition node")
    assert(not seen[node] and depth <= 64, "Condition tree is cyclic or too deeply nested")
    if node.name == "Unit in Range of Spell" then assert(A.SpellRange.ValidateOptions(node)) end
    if node.Parameters == nil then return end
    assert(type(node.Parameters) == "table", "Invalid condition parameters")
    seen[node] = true
    for index, child in pairs(node.Parameters) do
        if type(index) == "number" and index >= 1 and index == math.floor(index) then
            CheckSavedCondition(child, seen, depth + 1)
        end
    end
    seen[node] = nil
end

local function CheckFrameSwitches(record)
    assert(record.managementEnabled == nil or type(record.managementEnabled) == "boolean", "Invalid management state")
    assert(record.minimapHide == nil or record.minimapHide == "container" or record.minimapHide == "cluster",
        "Invalid minimap visibility mode")
    assert(record.justHide == nil or type(record.justHide) == "boolean", "Invalid hiding mode")
    assert(record.mouseoverEnabled == nil or type(record.mouseoverEnabled) == "boolean", "Invalid mouseover state")
    for _, field in ipairs({"independentPet", "independentToT", "linkPartyLayouts", "linkChatParts", "fadeChatControls", "linkMeterParts", "minimapButtons", "minimapControls", "detailsOverrideAlpha"}) do
        assert(record[field] == nil or type(record[field]) == "boolean", "Invalid frame relationship")
    end
end

--- Raise on invalid action or linked metadata.
---@param trigger KongTriggerRecord
function Validation.Rule(trigger)
    local action = trigger.visibilityAction
    assert(action == nil or action == "show" or action == "hide", "Invalid visibility action")
    local tree = trigger.KongConfigTree
    if tree ~= nil then
        assert(type(tree) == "table", "Invalid linked rule")
        assert(tree.conditionOnly == nil or type(tree.conditionOnly) == "boolean", "Invalid linked rule mode")
        CheckSavedCondition(tree.base, {}, 0)
        assert(tree.expression == nil or type(tree.expression) == "table", "Invalid linked rule expression")
    end
end

--- Assert serialized shape. Path resolution and ownership checks are separate.
---@param record KongFrameRecord|KongFrameInput
function Validation.Record(record)
    assert(type(record) == "table", "Invalid frame settings")
    CheckFrameSwitches(record)
    assert(record.followGroup == nil or type(record.followGroup) == "string", "Invalid group reference")
    assert(record._groupLocal == nil, "Reserved frame field")
    assert(type(record.TriggerDefaults) == "table", "Missing frame fade settings")
    CheckSavedFade(record.TriggerDefaults)
    local count, last = 0, 0
    for index in pairs(record) do
        if type(index) == "number" then
            assert(index >= 1 and index < math.huge and index == math.floor(index), "Invalid rule index")
            count, last = count + 1, math.max(last, index)
        end
    end
    assert(count == last, "Rules must form a contiguous list")
    for _, trigger in ipairs(record) do
        assert(type(trigger) == "table", "Invalid rule")
        Validation.Rule(trigger)
        CheckSavedFade(trigger)
        CheckSavedCondition(trigger.Condition, {}, 0)
    end
end

-- Unchanged legacy branches remain usable even if this client cannot validate them.
local function ValidateTree(node, previous, expected, seen, depth)
    assert(type(node) == "table" and type(node.name) == "string", "Invalid condition node")
    assert(not seen[node] and depth <= 64, "Condition tree is cyclic or too deeply nested")
    seen[node] = true
    if node.name == "Unit in Range of Spell" then assert(A.SpellRange.ValidateOptions(node)) end
    local definition = Conditions:DefinitionFor(node)
    local unchanged = ProfileData.Equal(node, previous)
    if not unchanged and definition and not definition.unavailable then
        local matches = expected == "Any" or expected == nil or definition.type == expected
        if type(expected) == "table" then
            for _, kind in ipairs(expected) do if definition.type == kind then matches = true end end
        end
        assert(matches, "Unexpected parameter type for " .. node.name)
        if definition.isUserEntered then
            assert(type(node.value) == (definition.type == "Number" and "number" or "string"),
                "Invalid value for " .. node.name)
            if type(node.value) == "number" then
                assert(node.value == node.value and node.value > -math.huge and node.value < math.huge,
                    "Number must be finite")
            end
        end
    end
    if definition and not definition.unavailable and definition.ParameterTypes and #definition.ParameterTypes > 0 then
        assert(type(node.Parameters) == "table", "Missing parameters for " .. node.name)
        for index, kind in ipairs(definition.ParameterTypes) do
            ValidateTree(node.Parameters[index], previous and previous.Parameters and previous.Parameters[index], kind, seen, depth + 1)
        end
    end
    seen[node] = nil
end

local function ValidateCondition(node, previous)
    local serialized = Conditions:Serialize(node)
    if ProfileData.Equal(serialized, previous) or node.unavailable then return end
    -- Validate only parameters evaluated by the registered implementation.
    -- Legacy extra children remain opaque and may have no runtime methods.
    for index in ipairs(node.ParameterTypes or {}) do
        ValidateCondition(node.Parameters[index], previous and previous.Parameters and previous.Parameters[index])
    end
    if node.isVisualSecretGate then
        local args = node.Parameters or {}
        local isPower = node.name == "Unit Power is Low"
        local ordinaryPower = isPower and not args[1].automaticPower
            and Conditions.IsPublicSecondaryPowerType(args[1]:GetValue())
        if not ordinaryPower then
            local threshold = args[isPower and 3 or 2]
            assert(threshold and threshold.name == "User-Entered Number",
                "Secret thresholds must use a static number")
        end
    end
    local ok, valid, reason = pcall(node.IsValid, node)
    assert(ok and valid == true, reason or ("Invalid parameters for " .. node.name))
end

Validation.Tree = ValidateTree
Validation.Condition = ValidateCondition
