-- Map editor cards to their underlying triggers and expressions.
local _, UI = ...
local M, C = UI.Model, UI.Catalog
local T = {limit = 8}
UI.RuleLinks = T

local baselines = setmetatable({}, {__mode = "k"})
local tokens = setmetatable({}, {__mode = "k"})

local function Token(trigger)
    if not tokens[trigger] then tokens[trigger] = {} end
    return tokens[trigger]
end

function T.SameCard(copy, original)
    tokens[copy] = Token(original)
end

local function Metadata(trigger)
    return trigger.KongConfigTree or {base = trigger.Condition}
end

T.ConditionOnly = M.api.IsConditionOnly

function T.Expression(trigger)
    local tree = trigger.KongConfigTree
    return tree and tree.expression
end

local function SetConditionOnly(trigger, enabled)
    local tree, action = Metadata(trigger), M.RuleAction(trigger)
    trigger.KongConfigTree = tree
    tree.conditionOnly, tree.action = enabled or nil, enabled and action or nil
    trigger.visibilityAction = not enabled and action or nil
end

local function InputName(node)
    return node.name == "Unit Health is Low" and "Health" or "Power"
end

-- Validate declared operands and collect secret and focus usage for link checks.
-- The seen set covers the current path so siblings may reuse the same node.
local function Walk(node, expected, depth, state, seen)
    if type(node) ~= "table" or type(node.name) ~= "string" or seen[node] or depth > 64 then
        state.problem = "Condition tree exceeds depth 64 or has invalid structure."
        return
    end
    state.depth = math.max(state.depth, depth)
    local def = M.lib:DefinitionFor(node)
    if C.IsSecret(node) then state.secrets[#state.secrets + 1] = node end
    if node.name == "Frame has Mouse Focus" then state.mouseFocus = true end
    if not def or def.unavailable or def.unavailableOnClient or not C.Accepts(expected, def.type) then
        state.problem = "Unavailable or incompatible condition: " .. M.Label(node.name)
    elseif def.isUserEntered then
        local value = node.value
        if def.type == "Number" and (type(value) ~= "number" or value ~= value or math.abs(value) == math.huge)
            or def.type ~= "Number" and type(value) ~= "string" then
            state.problem = "Invalid value for " .. M.Label(node.name)
        end
    end
    seen[node] = true
    local types = def and def.ParameterTypes or {}
    local args = type(node.Parameters) == "table" and node.Parameters or {}
    for index, kind in ipairs(types) do
        if args[index] then Walk(args[index], kind, depth + 1, state, seen) end
    end
    if #args < #types then state.problem = "Missing parameters for " .. M.Label(node.name) end
    seen[node] = nil
end

local function Shape(root)
    local shape = {depth = 0, secrets = {}}
    Walk(root, "Truth", 0, shape, {})
    if #shape.secrets > 0 and shape.depth > 30 then shape.problem = "Secret expression exceeds depth 30." end
    return shape
end

-- Identity follows the card that supplies the input, even when the leaf moves
-- into another action. Threshold changes keep the same input and remain editable.
local function Tag(shape, trigger, origins)
    for index, leaf in ipairs(shape.secrets) do
        local args = leaf.Parameters or {}
        local input = InputName(leaf)
        local selector = M.Summary(args[input == "Health" and 1 or 2])
        if input == "Power" then selector = M.Summary(args[1]) .. "/" .. selector end
        origins[leaf] = origins[leaf] or {token = Token(trigger), key = index .. ":" .. input .. ":" .. selector, name = input}
    end
end

local function Compile(trigger, sources, origins)
    local tree = trigger.KongConfigTree
    if not tree then
        return M.Copy(trigger.Condition)
    end
    if T.ConditionOnly(trigger) then
        if tree.expression then return nil, "A condition-only card cannot have a combination." end
        return M.Root(M.Node("False"))
    end
    local base, mode, path = M.Expression(trigger)
    local root = M.Copy(tree.base)
    if tree.expression or tree.negated then
        if mode == "Custom" then return nil, "This saved rule has no standard Condition root." end
        if tree.negated then root.Parameters[1] = M.Node("Not", root.Parameters[1]) end
    end
    if not tree.expression then return root end
    if tree.negated then table.insert(path, 2, 1) end
    local used, visited, usedOwn, marked = {}, {}, false, false
    local function CopyOperand(node, card)
        local copy = M.Copy(node)
        local sourceTree = card.KongConfigTree
        if card ~= trigger and sourceTree and sourceTree.negated and not sourceTree.expression then
            copy = M.Node("Not", copy)
        end
        Tag(Shape(copy), card, origins)
        return copy
    end
    -- Compile saved links into copied operands. Each node, local operand and source
    -- ID may occur only once in this traversal, even across sibling branches.
    local function Visit(node, depth)
        if type(node) ~= "table" or visited[node] or depth > 62 then return end
        visited[node] = true
        if node.group ~= nil then
            if node.group ~= true or (node.op ~= "And" and node.op ~= "Or") then return end
            marked = true
        end
        if node.op == "Own" and not usedOwn then
            usedOwn = true
            return CopyOperand(base, trigger)
        elseif node.op == "Rule" and node.id and not used[node.id] then
            local source = sources[node.id]
            if not source or source == trigger then return end
            local condition, sourceMode = M.Expression(source)
            if sourceMode == "Custom" then return end
            used[node.id] = true
            return CopyOperand(condition, source)
        elseif node.op == "Not" then
            local child = Visit(node[1], depth + 1)
            if child then return M.Node("Not", child) end
        elseif node.op == "And" or node.op == "Or" then
            local left = Visit(node[1], depth + 1)
            local right = left and Visit(node[2], depth + 1)
            if left and right then return M.Node(node.op, left, right) end
        end
    end
    local expression = Visit(tree.expression, 0)
    if not expression or not usedOwn then return nil, "This combination needs its own condition and distinct, existing source cards." end
    if marked or tree.limited then
        local _, operands = T.Flat(tree.expression)
        if not operands then return nil, "A combination supports one subgroup and one additional level." end
        if T.OperandCount(tree.expression) > T.limit then
            return nil, "A combination can contain up to eight conditions including its own."
        end
    end
    return M.Replace(root, path, expression)
end

local function Analyze(record)
    local result = {rows = {}, byToken = {}, count = 0, inputs = {}}
    local sources, origins, probes = {}, {}, {}
    for _, trigger in ipairs(record) do
        if trigger.KongConfigRuleID then sources[trigger.KongConfigRuleID] = trigger end
    end
    for index, trigger in ipairs(record) do
        local root, problem = Compile(trigger, sources, origins)
        if not root then
            root = M.Copy(trigger.Condition)
        end
        local shape = Shape(root)
        Tag(shape, trigger, origins)
        local row = {trigger = trigger, root = root, actual = M.Copy(trigger.Condition), shape = shape, error = problem,
            tree = M.Copy(trigger.KongConfigTree)}
        result.rows[index], result.byToken[Token(trigger)] = row, row
        local probe = {Condition = root}
        probes[index] = probe
    end
    if M.lib.Client.isMainline then
        result.probes, result.origins = probes, origins
        local preview = M.api.SecretPreview(probes)
        result.effective = origins[preview.first]
        result.supported = preview.supported
        for index, row in ipairs(result.rows) do
            row.invalid = preview.invalidRules and preview.invalidRules[probes[index]] ~= nil
            for _, leaf in ipairs(row.shape.secrets) do
                if not row.invalid then
                    local input = origins[leaf]
                    local counts = result.inputs[input.token] or {}
                    result.inputs[input.token] = counts
                    counts[input.key] = (counts[input.key] or 0) + 1
                    result.count = result.count + 1
                end
                local reason = preview.reasons[leaf]
                if reason == "extra" then row.ignored = true end
            end
        end
    end
    return result
end

---@param record KongFrameInput
---@param baseline? table
---@return table baseline
function T.Remember(record, baseline)
    if baselines[record] then return baselines[record] end
    if not baseline then
        baseline = Analyze(record)
        baseline.saved = {}
        for index, trigger in ipairs(record) do
            baseline.saved[Token(trigger)] = {index = index, rule = M.Copy(trigger)}
        end
    end
    baselines[record] = baseline
    return baselines[record]
end

function T.SavedCard(record, trigger)
    local baseline = baselines[record]
    return baseline and baseline.saved[Token(trigger)]
end

function T.CardChanged(record, trigger)
    local saved = T.SavedCard(record, trigger)
    if not saved then return true end
    for key, value in pairs(trigger) do
        if key ~= "KongConfigRuleID" and not M.Equal(value, saved.rule[key]) then return true end
    end
    for key in pairs(saved.rule) do
        if key ~= "KongConfigRuleID" and trigger[key] == nil then return true end
    end
    return false
end

local function SameInput(left, right)
    return left and right and left.token == right.token and left.key == right.key
end

local function CheckInputs(previous, next)
    -- A replacement in a draft may have a different identity from the saved
    -- source. Only legacy records with multiple inputs need the order guard.
    if next.count <= 1 then return true end
    for token, counts in pairs(next.inputs) do
        local old = previous.inputs[token] or {}
        for key, count in pairs(counts) do
            if count > (old[key] or 0) then
                return false, "This frame already uses a Secret value. Remove that rule before adding another."
            end
        end
    end
    local before = previous.probes and previous.origins[M.api.SecretPreview(previous.probes).first]
    local after = next.effective
    if before and after and not SameInput(before, after) then
        return false, "This would replace the effective Secret " .. before.name
            .. " input with another input. Kong uses only the first applicable input."
    end
    return true
end

local function Check(record, previous)
    local next = Analyze(record)
    local ok, reason = CheckInputs(previous, next)
    if not ok then return nil, reason end
    for _, row in ipairs(next.rows) do
        local old = previous.byToken[Token(row.trigger)]
        row.changed = not old or not M.Equal(row.root, old.root) or not M.Equal(row.tree, old.tree)
            or not M.Equal(row.actual, old.actual)
        if row.changed then
            local shape = row.shape
            -- Preserve existing imported rules. The map can never add a
            -- protected input through a paste, template or nested edit.
            if (record.minimapHide or UI.draft and UI.draft.record == record and M.MapSelection())
                and M.api.MinimapRestricted(row.root) then
                return nil, "The minimap requires public conditions."
            end
            if row.error or shape.problem then return nil, row.error or shape.problem end
            if T.Expression(row.trigger) then
                if shape.mouseFocus and #shape.secrets == 0 then
                    return nil, "Mouse focus can be linked only inside a supported Secret expression."
                end
            end
            if #shape.secrets > 0 then
                if not next.supported then return nil, "Visual Secret conditions are unavailable on this client." end
                if row.invalid then
                    local input = InputName(shape.secrets[1])
                    local required = input == "Power" and "Player, a supported resource and a static threshold from 0 to 100%."
                        or "Player or Pet and a static threshold from 0 to 100% in a supported Boolean expression."
                    return nil, "Secret " .. input .. " needs " .. required
                end
                if row.ignored and T.Expression(row.trigger) then
                    return nil, "This Secret input is ignored. Another rule owns the frame's effective input."
                end
            end
        end
    end
    return next
end

local function Install(plan)
    for _, row in ipairs(plan.rows) do
        local trigger, tree = row.trigger, row.trigger.KongConfigTree
        if tree and row.changed then
            if not M.Equal(trigger.Condition, row.root) then trigger.Condition = row.root end
            if not tree.expression and not tree.conditionOnly and not tree.negated then trigger.KongConfigTree = nil end
        end
    end
end

---@param record KongFrameInput
---@param previous? table
---@param inspect? boolean # Inspect without installing the compiled plan.
---@return boolean ok
---@return string|nil reason
---@return table|nil plan
function T.Validate(record, previous, inspect)
    for _, trigger in ipairs(record) do
        if trigger.KongConfigTree ~= nil then
            local ok, reason = M.api.ValidateRuleMetadata(trigger)
            if not ok then return false, reason end
        end
    end
    previous = previous or baselines[record] or Analyze({})
    local plan, reason = Check(record, previous)
    if not plan then return false, reason end
    if baselines[record] and baselines[record] ~= previous then
        local ok
        ok, reason = CheckInputs(baselines[record], plan)
        if not ok then return false, reason end
    end
    if not inspect then Install(plan) end
    return true, nil, plan
end

function T.Snapshot(record)
    return Analyze(record)
end

function T.LegacyIssue(trigger, record)
    local expression = T.Expression(trigger)
    if expression and record then
        for _, id in ipairs(T.References(expression)) do
            local found = false
            for _, source in ipairs(record) do
                if source ~= trigger and source.KongConfigRuleID == id then found = true; break end
            end
            if not found then return "Missing linked condition - repair the combination. Saved rule preserved." end
        end
    end
    local shape = Shape(trigger.Condition)
    if #shape.secrets > 0 then
        if shape.depth > 30 then return "Secret depth exceeds 30 - saved path preserved" end
        if UI.secretPreview and not UI.secretPreview.supported then return "Secret rendering unavailable - saved path preserved" end
    end
    return shape.problem
end

function T.Edit(record, trigger, edit)
    local previous = Analyze(record)
    local before = M.Copy(trigger)
    local ok, reason = edit()
    if ok ~= false then ok, reason = T.Validate(record, previous) end
    if not ok then
        trigger.Condition, trigger.visibilityAction = before.Condition, before.visibilityAction
        trigger.KongConfigTree = before.KongConfigTree
        trigger.KongConfigLegacyShow = before.KongConfigLegacyShow
    end
    return ok, reason
end

function T.Append(record, cards, inspect)
    local previous, last = Analyze(record), #record
    for _, trigger in ipairs(cards) do record[#record + 1] = trigger end
    local ok, reason = T.Validate(record, previous, inspect)
    if not ok or inspect then
        for i = #record, last + 1, -1 do record[i] = nil end
    end
    return ok, reason
end

local function VisitRefs(node, ids, seen, depth)
    if type(node) ~= "table" or seen[node] or depth > 62 then return end
    seen[node] = true
    if node.op == "Rule" then ids[#ids + 1] = node.id end
    VisitRefs(node[1], ids, seen, depth + 1)
    VisitRefs(node[2], ids, seen, depth + 1)
end

function T.References(expression)
    local ids = {}
    VisitRefs(expression, ids, {}, 0)
    return ids
end

function T.OperandCount(expression)
    return 1 + #T.References(expression)
end

function T.Referenced(record, trigger)
    local id = trigger.KongConfigRuleID
    if not id then return false end
    for _, target in ipairs(record) do
        for _, ref in ipairs(T.References(T.Expression(target))) do
            if ref == id then return true end
        end
    end
    return false
end

local function Flatten(node, operator, operand, depth, seen)
    if type(node) ~= "table" or seen[node] or depth > 62 then return false end
    seen[node] = true
    if node.op == operator and not node.group then
        return Flatten(node[1], operator, operand, depth + 1, seen) and Flatten(node[2], operator, operand, depth + 1, seen)
    end
    return operand(node, depth)
end

-- The edit view keeps the subgroup boundary even when both operators match.
-- Older expressions with one opposite-operator branch can use the same view.
function T.Flat(expression)
    if not expression then return nil, {{op = "Own"}} end
    if type(expression) ~= "table" then return end
    local op = expression.op
    if expression.group or (op ~= "And" and op ~= "Or") then return end
    local conditions, seen = {}, {}
    local group
    local function Collect(node, depth)
        if not node.group and (node.op == "Own" or node.op == "Rule") then
            conditions[#conditions + 1] = node
            return true
        end
        if group then return false end
        local negated = node.op == "Not"
        local singletonOperator = node.operator
        if negated then
            node = node[1]
            if not node or (not node.group and node.op ~= "Rule") then return false end
        end
        local members = {}
        local function Member(item)
            if item.group or item.op ~= "Rule" then return false end
            members[#members + 1] = item
            return true
        end
        local operator = node.op
        if negated and operator == "Rule" then
            members[1], operator = node, singletonOperator == "And" and "And" or "Or"
        elseif (operator ~= "And" and operator ~= "Or")
            or not Flatten(node[1], operator, Member, depth + 1, seen)
            or not Flatten(node[2], operator, Member, depth + 1, seen) then return false end
        group = {op = "Group", operator = operator, members = members, negated = negated}
        conditions[#conditions + 1] = group
        return true
    end
    if Flatten(expression, op, Collect, 0, seen) then return op, conditions, group end
end

local function Balance(operator, nodes, first, last)
    if first == last then return nodes[first] end
    local middle = math.floor((first + last) / 2)
    return {op = operator, Balance(operator, nodes, first, middle), Balance(operator, nodes, middle + 1, last)}
end

local function Compose(operator, nodes)
    local operands = {}
    for _, node in ipairs(nodes) do
        if node.op ~= "Group" then
            operands[#operands + 1] = node
        elseif #node.members > 0 then
            local group = Balance(node.operator, node.members, 1, #node.members)
            if #node.members > 1 then group.group = true end
            if node.negated then
                group = {op = "Not", group, operator = #node.members == 1 and node.operator or nil}
            end
            operands[#operands + 1] = group
        end
    end
    if #operands > 1 then return M.Copy(Balance(operator, operands, 1, #operands)) end
end

local function Trial(record, changes, inspect)
    local previous, old, originalByEdit = Analyze(record), {}, {}
    for index, trigger in ipairs(record) do
        if changes[trigger] then
            old[index] = trigger
            local edited = changes[trigger]
            T.SameCard(edited, trigger)
            originalByEdit[edited] = trigger
            record[index] = edited
        end
    end
    local ran, ok, reason, plan = pcall(T.Validate, record, previous, true)
    for index, trigger in pairs(old) do record[index] = trigger end
    if not ran then return false, "The rule change could not be validated." end
    if not ok or inspect then return ok, reason end
    for original, edited in pairs(changes) do
        original.KongConfigTree, original.KongConfigRuleID = edited.KongConfigTree, edited.KongConfigRuleID
        original.visibilityAction = edited.visibilityAction
    end
    for _, row in ipairs(plan.rows) do row.trigger = originalByEdit[row.trigger] or row.trigger end
    Install(plan)
    return true
end

function T.SetConditionOnly(record, trigger, enabled, inspect)
    if enabled and (T.Expression(trigger) or not T.Referenced(record, trigger)) then
        return false, "Only a linked source without its own combination can be condition-only."
    end
    local edited = M.Copy(trigger)
    SetConditionOnly(edited, enabled)
    return Trial(record, {[trigger] = edited}, inspect)
end

local function NextID(record)
    local last = 0
    for _, trigger in ipairs(record) do last = math.max(last, trigger.KongConfigRuleID or 0) end
    return last + 1
end

local function BuildCopies(record, rules, selection, fades)
    local included, byID, ids, cards = {}, {}, {}, {}
    local nextID = NextID(record)
    for index, trigger in ipairs(rules) do
        if trigger.KongConfigRuleID then byID[trigger.KongConfigRuleID] = index end
    end
    for index in pairs(selection) do
        included[index] = true
        for _, id in ipairs(T.References(T.Expression(rules[index]))) do
            included[byID[id]] = true
        end
    end
    for index, trigger in ipairs(rules) do
        if included[index] and trigger.KongConfigRuleID then
            ids[trigger.KongConfigRuleID] = nextID
            nextID = nextID + 1
        end
    end
    local function Remap(node)
        if not node then return end
        if node.op == "Rule" then node.id = ids[node.id] end
        Remap(node[1])
        Remap(node[2])
    end
    for index, trigger in ipairs(rules) do
        if included[index] then
            local copy = M.Copy(trigger)
            copy.KongConfigRuleID = ids[trigger.KongConfigRuleID]
            if not selection[index] then
                SetConditionOnly(copy, true)
                local tree = copy.KongConfigTree
                if tree.expression then tree.negated = nil end
                tree.expression, tree.limited = nil, nil
            else
                Remap(T.Expression(copy))
                if fades and fades[index] then
                    for _, key in ipairs(M.fadeFields) do copy[key] = fades[index][key] end
                end
            end
            cards[#cards + 1] = copy
        end
    end
    return cards
end

-- Stage related rules together so shared source cards are copied once.
--- Preserve dependencies and report duplicate or rejected selections.
---@param record KongFrameInput
---@param rules KongTriggerRecord[]
---@param selection integer[]
---@param fades? KongFadeSettings[]
---@return KongRuleCopyResult|nil result
---@return string|nil reason
function T.CopyRules(record, rules, selection, fades)
    local requested, missing = {}, {}
    local result = {added = 0, duplicates = {}, rejected = {}}
    local function SameRule(left, right)
        return not T.ConditionOnly(left)
            and (left.visibilityAction or "show") == (right.visibilityAction or "show")
            and M.Equal(left.Condition, right.Condition)
    end
    for _, index in ipairs(selection) do
        local trigger = rules[index]
        local duplicate = false
        for _, existing in ipairs(record) do
            if SameRule(existing, trigger) then duplicate = true; break end
        end
        for _, other in ipairs(requested) do
            if SameRule(rules[other], trigger) then duplicate = true; break end
        end
        if duplicate then
            result.duplicates[#result.duplicates + 1] = index
        else
            missing[index] = true
            requested[#requested + 1] = index
        end
    end
    if #requested == 0 then return result end
    local ok = T.Append(record, BuildCopies(record, rules, missing, fades))
    if ok then
        result.added = #requested
        return result
    end

    local accepted = {}
    for _, index in ipairs(requested) do
        accepted[index] = true
        local valid, reason = T.Append(record, BuildCopies(record, rules, accepted, fades), true)
        if valid then
            result.added = result.added + 1
        else
            accepted[index] = nil
            result.rejected[#result.rejected + 1] = {index = index, reason = reason}
        end
    end
    if result.added > 0 then
        local valid, reason = T.Append(record, BuildCopies(record, rules, accepted, fades))
        if not valid then return nil, reason end
    end
    return result
end

function T.SourceOptions(source)
    local base, mode = M.Expression(source)
    if mode == "Custom" then return nil, "This card has no standard Boolean condition." end
    local shape = Shape(base)
    local secret = #shape.secrets > 0
    if shape.problem then return nil, shape.problem, secret end
    if T.Expression(source) and secret then return nil, "This Secret input already has its own combination.", true end
    return true, nil, secret
end

local function FindOperand(nodes, key)
    if key == nil then return end
    for index, node in ipairs(nodes) do
        if key == node.id or (key == "group" and node.op == "Group") then return index end
    end
end

local function LocateRule(nodes, group, id)
    local index = FindOperand(nodes, id)
    if index then return nodes, index end
    if group then
        index = FindOperand(group.members, id)
        if index then return group.members, index end
    end
end

local function RemoveRef(node, id, depth)
    if type(node) ~= "table" or depth > 62 then return nil end
    if node.op == "Rule" then return node.id ~= id and node or nil end
    if node.op == "Own" then return node end
    local left = RemoveRef(node[1], id, depth + 1)
    if node.op == "Not" then return left and {op = node.op, left} end
    local right = RemoveRef(node[2], id, depth + 1)
    return left and right and {op = node.op, group = node.group, left, right} or left or right
end

local function Unlink(expression, id)
    local op, nodes, group = T.Flat(expression)
    if nodes then
        local list, index = LocateRule(nodes, group, id)
        if list then table.remove(list, index) end
        return Compose(op, nodes)
    end
    local remaining = RemoveRef(expression, id, 0)
    return remaining and remaining.op ~= "Own" and remaining or nil
end

local function WithoutLink(target, source)
    local id, expression = source.KongConfigRuleID, T.Expression(target)
    for _, ref in ipairs(T.References(expression)) do
        if ref == id then
            local edited = M.Copy(target)
            edited.KongConfigTree.expression = Unlink(expression, id)
            return edited
        end
    end
end

function T.Detach(record, target, source, inspect)
    local edited = WithoutLink(target, source)
    if not edited then return false, "This condition is no longer linked to that rule." end
    local changes = {[target] = edited}
    if T.ConditionOnly(source) then
        local independent = M.Copy(source)
        SetConditionOnly(independent, false)
        changes[source] = independent
    end
    return Trial(record, changes, inspect)
end

-- Link or move a source by rule ID. Stage the source role, destination and any
-- previous owner together so Trial validates the resulting graph as a unit.
function T.Link(record, target, source, operator, useOnly, inspect, placement)
    if target == source or T.ConditionOnly(target) or (operator ~= "And" and operator ~= "Or") then
        return false, "Choose a different rule with an independent action."
    end
    local ok, reason = T.SourceOptions(source)
    if not ok then return false, reason end
    if useOnly and T.Expression(source) then return false, "A rule with its own combination must keep its independent action." end
    local _, mode = M.Expression(target)
    if mode == "Custom" then return false, "This card has no standard Boolean condition." end
    local expression = T.Expression(target)
    local op, nodes, group = T.Flat(expression)
    if not nodes then return false, "This saved nested expression can be kept, cleared or unlinked as a whole." end
    if op and op ~= operator then return false, "Change the operator on the target rule first." end
    placement = placement or {}
    local from = placement.from
    local oldList, oldPosition = LocateRule(nodes, group, source.KongConfigRuleID)
    if oldList and from ~= target then return false, "This rule already uses that condition." end
    if from == target and not oldList then return false, "This condition is no longer linked to that rule." end
    if not oldList and T.OperandCount(expression) >= T.limit then
        return false, "A combination can contain up to eight conditions including its own."
    end
    -- Resolve the insertion point after removal because a move can shift its index.
    if oldList then table.remove(oldList, oldPosition) end
    if placement.groupWith and group then return false, "This rule already has a subgroup." end
    if placement.subgroup and not group then return false, "The subgroup is no longer available." end
    local destination = placement.subgroup and group.members or nodes
    local key = placement.groupWith or placement.before
    local position = key and FindOperand(destination, key) or not key and #destination + 1
    if not position then return false, "The insertion position is no longer available." end
    if not placement.groupWith and oldList == destination and position == oldPosition then
        return false, "This condition is already in that position."
    end
    local edited, identified = M.Copy(target), M.Copy(source)
    identified.KongConfigRuleID = source.KongConfigRuleID or NextID(record)
    if useOnly and not T.ConditionOnly(source) then SetConditionOnly(identified, true) end
    if not useOnly and T.ConditionOnly(source) then SetConditionOnly(identified, false) end
    local reference = {op = "Rule", id = identified.KongConfigRuleID}
    if placement.groupWith then
        local member = destination[position]
        if member.op ~= "Rule" then return false, "Group with a linked condition." end
        destination[position] = {op = "Group", operator = "Or", members = {member, reference}}
    else
        table.insert(destination, position, reference)
    end
    edited.KongConfigTree = Metadata(edited)
    edited.KongConfigTree.expression = Compose(operator, nodes)
    edited.KongConfigTree.limited = true
    local changes = {[target] = edited, [source] = identified}
    if from and from ~= target then
        changes[from] = WithoutLink(from, source)
        if not changes[from] then return false, "This condition is no longer linked to its original rule." end
    end
    return Trial(record, changes, inspect)
end

function T.ToggleNegation(record, trigger, subgroup)
    local edited = M.Copy(trigger)
    local tree = Metadata(edited)
    if subgroup then
        local operator, nodes, group = T.Flat(tree.expression)
        if not group then return false, "This rule has no editable subgroup." end
        group.negated = not group.negated
        tree.expression = Compose(operator, nodes)
        tree.limited = true
    else
        local _, mode = M.Expression(trigger)
        if mode == "Custom" then return false, "This saved rule has no standard Condition root." end
        tree.negated = not tree.negated or nil
    end
    edited.KongConfigTree = tree
    return Trial(record, {[trigger] = edited})
end

function T.ChangeGroup(record, trigger, operation, id, subgroup)
    local expression = T.Expression(trigger)
    if not expression then return false, "This rule has no linked conditions." end
    local edited = M.Copy(trigger)
    if operation == "remove" then
        edited.KongConfigTree.expression = Unlink(expression, id)
    elseif operation == "clear" then
        edited.KongConfigTree.expression = nil
    elseif operation == "And" or operation == "Or" then
        local operator, nodes, group = T.Flat(expression)
        if not nodes then return false, "This saved nested expression keeps its original operators." end
        if T.OperandCount(expression) > T.limit then return false, "Reduce the combination to eight conditions before changing its operator." end
        if subgroup then
            if not group then return false, "The subgroup is no longer available." end
            group.operator = operation
        else
            operator = operation
        end
        edited.KongConfigTree.expression = Compose(operator, nodes)
        edited.KongConfigTree.limited = true
    else
        return false, "Unsupported combination operator."
    end
    return Trial(record, {[trigger] = edited})
end

function T.Remove(record, trigger)
    local previous, affected, id = Analyze(record), {}, trigger.KongConfigRuleID
    for index, item in ipairs(record) do
        if item == trigger then
            table.remove(record, index)
            for _, target in ipairs(record) do
                local expression = T.Expression(target)
                for _, ref in ipairs(T.References(expression)) do
                    if ref == id then
                        affected[target] = expression
                        target.KongConfigTree.expression = Unlink(expression, id)
                        break
                    end
                end
            end
            local ok, reason = T.Validate(record, previous)
            if not ok then
                for target, expression in pairs(affected) do target.KongConfigTree.expression = expression end
                table.insert(record, index, trigger)
            end
            return ok, reason
        end
    end
    return false
end

function T.Template(record, target, sources, operator, inspect, subgroup)
    local id, cards, references = NextID(record), {target}, {}
    for _, source in ipairs(sources) do
        source.KongConfigRuleID = id
        SetConditionOnly(source, true)
        cards[#cards + 1] = source
        references[#references + 1] = {op = "Rule", id = id}
        id = id + 1
    end
    local operand = subgroup and {op = "Group", operator = subgroup, members = references} or references[1]
    target.KongConfigTree = {base = target.Condition, expression = Compose(operator, {{op = "Own"}, operand}),
        limited = true}
    return T.Append(record, cards, inspect)
end

-- Remove whole actions in one validated edit. Retain operands still used by
-- another action, including a card losing only its independent Show/Hide.
function T.RemoveActions(record, cards)
    local previous, selected, needed, released, original = Analyze(record), {}, {}, {}, {}
    for _, card in ipairs(cards) do selected[card] = true end
    for i, card in ipairs(record) do
        original[i] = card
        local target = selected[card] and released or needed
        for _, id in ipairs(T.References(T.Expression(card))) do target[id] = true end
    end
    for i = #record, 1, -1 do
        local card = record[i]
        local id = card.KongConfigRuleID
        if selected[card] and needed[id] then
            local copy = M.Copy(card)
            T.SameCard(copy, card)
            SetConditionOnly(copy, true)
            copy.KongConfigTree.expression = nil
            record[i] = copy
        elseif selected[card] or (released[id] and not needed[id] and T.ConditionOnly(card)) then
            table.remove(record, i)
        end
    end
    local ok, reason = T.Validate(record, previous)
    if not ok then
        for i, card in ipairs(original) do record[i] = card end
    end
    return ok, reason
end

-- Add new operands and their links in one validation pass. A cancelled
-- subgroup chooser or rejected Secret must never leave a spare rule.
function T.AddLinked(record, target, cards, subgroup)
    local present = false
    for _, card in ipairs(record) do if card == target then present = true; break end end
    local op, nodes, group = T.Flat(T.Expression(target))
    if not present or not nodes or T.ConditionOnly(target) or T.OperandCount(T.Expression(target)) + #cards > T.limit then
        return false, "This rule cannot accept more conditions."
    end
    if subgroup and not group or #cards == 2 and group then return false, "The group has changed." end
    local previous, old, last = Analyze(record), target.KongConfigTree, #record
    local refs, id = {}, NextID(record)
    for i, card in ipairs(cards) do
        card.KongConfigRuleID = id + i - 1
        SetConditionOnly(card, true)
        refs[i] = {op = "Rule", id = card.KongConfigRuleID}
        record[last + i] = card
    end
    if subgroup then group.members[#group.members + 1] = refs[1]
    elseif #refs == 2 then nodes[#nodes + 1] = {op = "Group", operator = "Or", members = refs}
    else nodes[#nodes + 1] = refs[1] end
    local tree = M.Copy(Metadata(target))
    tree.expression, tree.limited = Compose(op or "And", nodes), true
    target.KongConfigTree = tree
    local ok, reason = T.Validate(record, previous)
    if not ok then
        target.KongConfigTree = old
        for i = #record, last + 1, -1 do record[i] = nil end
    end
    return ok, reason
end

function T.UnlinkSource(record, owner, source)
    if T.ConditionOnly(source) then
        local uses = 0
        for _, other in ipairs(record) do
            for _, id in ipairs(T.References(T.Expression(other))) do
                if id == source.KongConfigRuleID then uses = uses + 1 end
            end
        end
        if uses == 1 then return T.Remove(record, source) end
    end
    return T.ChangeGroup(record, owner, "remove", source.KongConfigRuleID)
end

function T.Duplicate(record, trigger, inspect)
    for index, card in ipairs(record) do
        if card == trigger then
            local ids = {}
            for _, item in ipairs(record) do
                if item.KongConfigRuleID then ids[item.KongConfigRuleID] = true end
            end
            for _, id in ipairs(T.References(T.Expression(trigger))) do
                if not ids[id] then return false, "Repair missing links before duplicating this rule." end
            end
            return T.Append(record, BuildCopies(record, record, {[index] = true}), inspect)
        end
    end
    return false, "Rule no longer available."
end

function T.Move(record, trigger, before)
    local from, to
    for i, card in ipairs(record) do
        if card == trigger then from = i end
        if card == before then to = i end
    end
    if not from or before and not to then return false, "Rule no longer available." end
    local previous = Analyze(record)
    to = to or #record + 1
    if to > from then to = to - 1 end
    if to == from then return false, "Already in this position." end
    table.remove(record, from)
    table.insert(record, to, trigger)
    local ok, reason = T.Validate(record, previous)
    if not ok then
        table.remove(record, to)
        table.insert(record, from, trigger)
    end
    return ok, reason
end
