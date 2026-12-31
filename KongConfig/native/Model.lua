-- Adapt the core configuration API to editable records and expressions.
local _, UI = ...
---@type KongConfigAPI
local api = Kong_GetConfigAPI()
local Conditions = api.Conditions
local M = {api = api, lib = Conditions, Equal = api.Equal}
UI.Model = M

function M.MapSelection()
    local entry = UI.selected
    return entry and not entry.defaults and not entry.group and api.RelationshipOption
        and api.RelationshipOption(entry.region, entry.index) == "minimapButtons"
end

function M.Profiles()
    local entries = api.Profiles()
    table.sort(entries, function(a, b) return a.label:lower() < b.label:lower() end)
    return entries
end

local fadeFields = {"alphaIn", "alphaOut", "secondsIn", "secondsOut", "secondsTillOut"}
M.fadeFields = fadeFields

function M.Copy(value) return api.Copy(value) end
function M.Node(name, ...)
    return {name = name, Parameters = {...}}
end
function M.Number(value) return {name = "User-Entered Number", value = value} end
function M.Root(node) return M.Node("Condition", node) end

--- Linked rules edit the stored base expression.
---@param trigger KongTriggerRecord
---@return KongConditionRecord root
function M.RuleCondition(trigger)
    local tree = trigger.KongConfigTree
    return tree and tree.base or trigger.Condition
end

function M.SetRuleCondition(trigger, root)
    local tree = trigger.KongConfigTree
    if tree then tree.base = root else trigger.Condition = root end
end

function M.RuleAction(trigger)
    local tree = trigger.KongConfigTree
    if api.IsConditionOnly(trigger) then return tree.action end
    return trigger.visibilityAction
end

function M.SetRuleAction(trigger, action)
    local tree = trigger.KongConfigTree
    if api.IsConditionOnly(trigger) then tree.action = action else trigger.visibilityAction = action end
end

function M.Default(name)
    local prepared = Conditions:CreateSuspended(name)
    local node = Conditions:Serialize(prepared)
    Conditions:Deflate(prepared)
    return node
end

function M.Type(node)
    local definition = node and Conditions.Parameters[node.name]
    return definition and definition.type
end

-- Read only the detached frame operand using the same conversion as the rule.
-- The visibility condition itself would read alpha and may start polling if activated.
function M.ReadsOwnVisibility(condition, region)
    if not api.IsFrameRegion(region) then return false end

    local function Matches(operand)
        if type(operand) ~= "table" or M.Type(operand) ~= "Frame" then return false end
        local node = M.Copy(operand)
        local matches
        local ok = pcall(function()
            Conditions:Inflate(node, "Frame", true)
            Conditions:ValidatePrepared(node, function(prepared)
                local target = prepared:GetValue()
                matches = not Conditions.IsSecretValue(target) and rawequal(target, region)
            end)
        end)
        pcall(Conditions.Deflate, Conditions, node)
        return ok and matches
    end

    local seen = {}
    local function Visit(node, depth)
        if type(node) ~= "table" or seen[node] or depth > 64 then return false end
        seen[node] = true
        local definition = Conditions.Parameters[node.name]
        if not definition or definition.unavailable or type(node.Parameters) ~= "table" then return false end
        if node.name == "Frame Is Visible" then return Matches(node.Parameters[1]) end
        for index in ipairs(definition.ParameterTypes or {}) do
            if Visit(node.Parameters[index], depth + 1) then return true end
        end
        return false
    end
    return Visit(condition, 0)
end

function M.IsMouseover(trigger)
    local root = trigger and trigger.Condition
    local leaf = root and root.name == "Condition" and root.Parameters and root.Parameters[1]
    return leaf and leaf.name == "Frame has Mouse Focus" or false
end

---@param record KongFrameInput|KongFrameRecord
---@return KongRuleItem[] rules # Skips the generated mouseover trigger.
function M.Rules(record)
    local rules = {}
    for index, trigger in ipairs(record) do
        if not M.IsMouseover(trigger) then rules[#rules + 1] = {index = index, trigger = trigger} end
    end
    return rules
end

---@param record KongFrameInput|KongFrameRecord
---@return KongTriggerRecord|nil trigger
---@return integer|nil index
function M.Mouseover(record)
    for index, trigger in ipairs(record) do
        if M.IsMouseover(trigger) then return trigger, index end
    end
end

function M.Get(node, path)
    for _, index in ipairs(path) do
        node = node and node.Parameters and node.Parameters[index]
    end
    return node
end

function M.Replace(root, path, node)
    if #path == 0 then return node end
    local parent = root
    for index = 1, #path - 1 do parent = parent.Parameters[path[index]] end
    parent.Parameters[path[#path]] = node
    return root
end

function M.Label(text)
    return (tostring(text or ""):gsub("%*", ""):gsub("%s+$", ""))
end

local function SpellName(value)
    if Conditions.IsSecretValue(value) or type(value) ~= "string" then return end
    local id = value:match("^%d+$") and tonumber(value)
    local getName = C_Spell and C_Spell.GetSpellName or GetSpellInfo
    if not (id and getName) then return value end
    local ok, name = pcall(getName, id)
    if ok and not Conditions.IsSecretValue(name) and type(name) == "string" then return name end
    return value
end

local function QuestSummary(node, activity)
    local options = activity.Options(node)
    local count, label = 0, nil
    for _, trigger in ipairs(activity.triggers) do
        if activity.Enabled(options, trigger.key) then
            count, label = count + 1, trigger.label
        end
    end
    if count == 0 then return "Quest Activity - No triggers" end
    if count == 1 then return "Quest Activity - " .. label end
    return "Quest Activity - " .. count .. " triggers"
end

local function RangeSummary(node, children, depth)
    local options = api.SpellRange.Options(node)
    local target = M.Summary(children[2], depth + 1)
    if options.unassigned then return target .. " in range - assign saved spell" end
    local checks = {}
    if options.harmfulEnabled then checks[#checks + 1] = "Harmful " .. (SpellName(options.harmful) or "spell") end
    if options.helpfulEnabled then checks[#checks + 1] = "Helpful " .. (SpellName(options.helpful) or "spell") end
    return target .. " in range - " .. (#checks > 0 and table.concat(checks, " / ") or "Checks off")
end

local function FormattedSummary(node, definition, children, depth)
    local format = definition.configString
    if not format and rawget(definition, "GetConfigString") then
        local ok, text = pcall(definition.GetConfigString, node)
        if ok and type(text) == "string" then format = text end
    end
    format = M.Label(format or node.name)
    return (format:gsub("{(%d+)}", function(index)
        return M.Summary(children[tonumber(index)], depth + 1)
    end))
end

-- Summarize a saved expression without evaluating it. Handle options that live
-- outside the child list before expanding the generic parameter placeholders.
function M.Summary(node, depth)
    depth = depth or 0
    if not node or depth > 40 then return "[unavailable structure]" end
    local definition = Conditions.Parameters[node.name]
    if not definition then return "[Unknown] " .. M.Label(node.name) end
    if definition.isUserEntered then return tostring(node.value == nil and "" or node.value) end
    if node.name == "Condition" then return M.Summary(node.Parameters and node.Parameters[1], depth + 1) end
    local children = node.Parameters or {}
    local activity = api.QuestActivity
    if activity and node.name == activity.name then
        return QuestSummary(node, activity)
    end
    if node.name == "Unit in Range of Spell" and api.SpellRange
        and children[1] and children[1].name == "Convert Text to Spell" then
        return RangeSummary(node, children, depth)
    elseif node.name == "Convert Text to Pet Spell" then
        local literal = children[1]
        local name = literal and literal.name == "User-Entered Text" and SpellName(literal.value)
        if name then return name end
    end
    if node.name == "And" or node.name == "Or" then
        return "(" .. M.Summary(children[1], depth + 1) .. ") " .. node.name:upper()
            .. " (" .. M.Summary(children[2], depth + 1) .. ")"
    elseif node.name == "Not" then
        local child = children[1]
        if child and child.name == "Unit in Combat" then return "Out of Combat" end
        return "NOT (" .. M.Summary(children[1], depth + 1) .. ")"
    end
    return FormattedSummary(node, definition, children, depth)
end

local function PlainNot(node)
    if not node or node.name ~= "Not" or not node.Parameters
        or #node.Parameters ~= 1 then return false end
    for key in pairs(node) do
        if key ~= "name" and key ~= "Parameters" then return false end
    end
    return true
end

function M.Expression(trigger)
    local root, action = M.RuleCondition(trigger), M.RuleAction(trigger)
    if not root or root.name ~= "Condition" or not root.Parameters or not root.Parameters[1] then
        return root, "Custom", {}
    end
    local expression = root.Parameters[1]
    if action == "show" or action == "hide" then return expression, action == "hide" and "Hide when" or "Show when", {1} end
    if not trigger.KongConfigLegacyShow and PlainNot(expression) then
        return expression.Parameters[1], "Hide when", {1, 1}
    end
    return expression, "Show when", {1}
end

function M.IsNegated(node) return PlainNot(node) end

function M.ToggleRuleNot(trigger)
    local expression, mode, path = M.Expression(trigger)
    if mode == "Custom" then return false, "This saved rule has no standard Condition root." end
    local replacement, reason = M.Negate(expression)
    if not replacement then return false, reason end
    if not M.RuleAction(trigger) and mode == "Show when" then
        trigger.KongConfigLegacyShow = PlainNot(replacement) or nil
    end
    M.SetRuleCondition(trigger, M.Replace(M.RuleCondition(trigger), path, replacement))
    return true
end

function M.CanNegate(node)
    local definition = Conditions:DefinitionFor(node)
    if not definition or definition.unavailable or definition.type ~= "Truth" then
        return false, "Only known Boolean expressions can be negated. Wrap an event in a time window first."
    end
    local catalog = UI.Catalog
    if Conditions.Client.isMainline and catalog then
        local function Supported(current, depth)
            if not catalog.ContainsSecret(current) then return true end
            if depth > 28 then return false end
            if catalog.IsSecret(current) then return true end
            if current.name ~= "Condition" and current.name ~= "And" and current.name ~= "Or" and current.name ~= "Not" then return false end
            for _, child in ipairs(current.Parameters or {}) do
                if not Supported(child, depth + 1) then return false end
            end
            return true
        end
        if not Supported(node, 0) then
            return false, "Secret expressions support AND / OR / NOT around Low predicates only"
        end
    end
    return true
end

function M.Negate(node)
    local allowed, reason = M.CanNegate(node)
    if not allowed then return nil, reason end
    if PlainNot(node) then
        return node.Parameters[1]
    end
    return M.Node("Not", node)
end

function M.SetMode(trigger, mode, defaults)
    local expression, current = M.Expression(trigger)
    if current == mode then return true end
    local action = M.RuleAction(trigger)
    if action == "show" or action == "hide" then M.SetRuleAction(trigger, mode == "Hide when" and "hide" or "show"); return true end
    if current == "Custom" then return false, "Preserve this legacy root in the advanced editor" end
    local inherited = api.Defaults()
    local active = trigger.alphaIn
    if active == nil then active = defaults.alphaIn or inherited.alphaIn end
    local resting = defaults.alphaOut or inherited.alphaOut
    if active <= resting then return false, "Custom alpha branches: edit the expression without Show/Hide labels" end
    local allowed, reason = M.CanNegate(expression)
    if not allowed then return false, reason end
    local root = M.RuleCondition(trigger)
    if mode == "Hide when" then root.Parameters[1] = M.Node("Not", expression)
    else root.Parameters[1] = expression end
    trigger.KongConfigLegacyShow = (mode == "Show when" and PlainNot(expression)) or nil
    return true
end

---@return KongFrameInput record # Does not yet identify a region.
function M.NewRecord()
    return {TriggerDefaults = {}, managementEnabled = true, mouseoverEnabled = true, justHide = false,
        {Condition = M.Root(M.Node("Frame has Mouse Focus"))},
    }
end
