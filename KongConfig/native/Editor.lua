-- Inspect and edit parameters of the selected condition.
local _, UI = ...
local M, C, W = UI.Model, UI.Catalog, UI.Controls
local L, style = UI.Layout, UI.Style
local E = {}
UI.Editor = E

local groups = {And = "AND", Or = "OR", Not = "NOT", Condition = true}
local eventWindow, numberInput = "Event Occurred Recently", "User-Entered Number"
local frameInput, textInput = "Convert Text to Frame", "User-Entered Text"
local playerSpell, petSpell = "Convert Text to Spell", "Convert Text to Pet Spell"
local rangeRule, Range = "Unit in Range of Spell", M.api.SpellRange
local Quest = M.api.QuestActivity
local rangeBranches = {
    {key = "harmful", label = "Harmful", help = "Check attackable targets with this spell. Off treats them as always in range. "
        .. "With a Show rule, enemies can always be shown while allies are checked against healing range."},
    {key = "helpful", label = "Helpful", help = "Check assistable targets with this spell. Off treats them as always in range. "
        .. "For example, use NOT with Hide to dim enemies beyond Aimed Shot range and keep allies visible."},
}
local spellBooks = {}

local function ChildPath(path, index)
    local result = M.Copy(path)
    result[#result + 1] = index
    return result
end

function E.Flush()
    if UI.RuleTree and UI.RuleTree.edit and UI.RuleTree.edit:HasFocus() then UI.RuleTree.edit:ClearFocus() end
    for _, field in ipairs(E.fields or {}) do
        if field.edit:HasFocus() then field.edit:ClearFocus() end
        if field.spell then
            if field.spell:HasFocus() then field.spell:ClearFocus() end
            field.spell:CloseSuggestions()
        end
    end
    if E.window then
        for _, range in ipairs(E.window.fadeGrid.ranges) do
            if range.edit:HasFocus() then range.edit:ClearFocus() end
        end
    end
end

local function ReplaceNode(trigger, path, previous, node)
    if M.Get(M.RuleCondition(trigger), path) ~= previous then return end
    if #path == 0 and node.name ~= "Condition" then node = M.Root(node) end
    local ok, reason = UI.Rules.EditRule(trigger, function()
        M.SetRuleCondition(trigger, M.Replace(M.RuleCondition(trigger), path, node))
    end)
    if E.trigger == trigger then E.Inspect() end
    if not ok then UI.Status(reason) end
end

function E.ChooseReplacement(trigger)
    UI.FlushEdits()
    local draft = UI.draft
    local node, _, path = M.Expression(trigger)
    if M.IsNegated(node) then path, node = ChildPath(path, 1), node.Parameters[1] end
    local items = C.RuleItems(M.RuleCondition(trigger))
    for index = #items, 1, -1 do
        if items[index].name == "Frame has Mouse Focus" then table.remove(items, index) end
    end
    W.Choose("Replace Condition", items, function(item)
        if UI.draft ~= draft or not UI.Rules.active then return end
        for _, current in ipairs(draft.record) do
            if current == trigger then
                ReplaceNode(trigger, path, node, C.Create(item))
                return
            end
        end
    end)
end

local function ChangeParameter(binding, replacement)
    local trigger, path, previous = binding.trigger, binding.path, binding.node
    if not binding.comparison then
        ReplaceNode(trigger, path, previous, replacement)
        return
    end
    local root = M.RuleCondition(trigger)
    if M.Get(root, path) ~= previous then return end
    local parentPath, index = M.Copy(path), path[#path]
    parentPath[#parentPath] = nil
    local comparison = M.Get(root, parentPath)
    local left, right = comparison.Parameters[1], comparison.Parameters[2]
    if index == 1 then
        left = replacement
        local kind = M.Type(left)
        if kind ~= M.Type(right) then
            right = kind == "Text" and {name = textInput, value = ""} or M.Number(0)
        end
    else
        right = replacement
    end
    local operator = C.Comparison(comparison.name)
    local name = operator.numeric and M.Type(left) ~= "Number" and "Equal" or comparison.name
    ReplaceNode(trigger, parentPath, comparison, M.Node(name, left, right))
end

local function CalculationMenu(binding, draft)
    local trigger, node = binding.trigger, binding.node
    W.Choose("Use calculation", C.Calculations(), function(item)
        if E.trigger ~= trigger or UI.draft ~= draft then return end
        local left = M.Type(node) == "Number" and node or M.Number(0)
        local right = (item.name == "Multiplication" or item.name == "Division") and 1 or 0
        local replacement = item.name == "Percent" and M.Node(item.name, left)
            or M.Node(item.name, left, M.Number(right))
        ChangeParameter(binding, replacement)
    end)
end

local function ParameterChoices(field)
    local binding = field.binding
    if not binding or binding.trigger ~= E.trigger then return {} end
    local node, path = binding.node, binding.path
    local trigger, draft = binding.trigger, UI.draft
    local choices, travel = {}, C.TravelMode(node)
    local items = binding.operator and C.Operators(M.Type(node.Parameters[1]))
        or binding.travel and C.TravelChoices() or C.ParameterItems(binding, M.RuleCondition(trigger))
    for _, item in ipairs(items) do
        local selected = item.travelEither and travel and travel.travelEither
            or not item.travelEither and node.name == item.name and not item.eventWindow
        choices[#choices + 1] = {
            label = item.label,
            selected = selected == true,
            disabled = item.unavailable,
            help = item.help,
            action = function()
                if selected or UI.draft ~= draft or E.trigger ~= trigger then return end
                UI.FlushEdits()
                if binding.operator then
                    ReplaceNode(trigger, path, node, M.Node(item.name, node.Parameters[1], node.Parameters[2]))
                else
                    ChangeParameter(binding, C.Create(item))
                end
            end,
        }
    end
    local parameter = binding.parameter
    if parameter and parameter.expression and C.Accepts(binding.expected, "Number") then
        choices[#choices + 1] = {label = "Use calculation...", action = function()
            if UI.draft ~= draft or E.trigger ~= trigger then return end
            UI.FlushEdits()
            CalculationMenu(binding, draft)
        end}
    end
    return choices
end

local function ChooseFrame(binding)
    local trigger, draft = binding.trigger, UI.draft
    UI.FlushEdits()
    UI.FrameSearch.ChooseReference(function(region, path)
        if E.trigger ~= trigger or UI.draft ~= draft then return end
        local reference = M.Node(frameInput, {name = textInput, value = path})
        ReplaceNode(trigger, binding.path, binding.node, reference)
        if UI.selected and region == UI.selected.region then
            UI.Status("This rule reads the visibility of its own frame and may flicker.")
        end
    end)
end

function E.EventSummary(expression, mode)
    local negated = M.IsNegated(expression)
    local window = negated and expression.Parameters[1] or expression
    if not window or window.name ~= eventWindow or (mode ~= "Show when" and mode ~= "Hide when") then return end
    local event, duration = window.Parameters and window.Parameters[1], window.Parameters and window.Parameters[2]
    if not event or not duration or duration.name ~= numberInput then return end
    local action = mode == "Show when" and "Show" or "Hide"
    local summary = M.Summary(event)
    local detail = action .. (negated and " except for " or " for ") .. M.Summary(duration) .. " s after " .. summary
    if event.name == "Unit Health Update" or event.name == "Unit Power Update" then
        return detail, negated and ("NOT " .. summary) or summary
    end
    return detail
end

local function Book(pet)
    pet = pet == true
    if spellBooks[pet] then return spellBooks[pet] end
    local spells = {}
    if M.api.ListBookSpells then
        local ok, result = pcall(M.api.ListBookSpells, pet)
        if ok and type(result) == "table" then spells = result end
    end
    spellBooks[pet] = spells
    return spells
end

-- Rank spellbook matches for both lookup and suggestions. Stored spells bypass
-- the side filter and break ties in slot order so existing choices stay visible.
local function SpellCandidates(binding, query, exact, stored)
    local matches, key = {}, query:lower()
    if key == "" then return matches end
    local numeric = key:match("^%d+$") ~= nil
    local queryID = numeric and tonumber(key)
    local seen = {}
    for _, spell in ipairs(Book(binding.pet)) do
        local name = spell.name:lower()
        local registered, override = tostring(spell.id or ""), tostring(spell.override or "")
        local rank
        if numeric then
            if queryID == spell.id or queryID == spell.override then rank = 0
            elseif not exact and (registered:find(key, 1, true) == 1 or override:find(key, 1, true) == 1) then rank = 1 end
        elseif name == key then rank = 0
        elseif not exact then
            local index = name:find(key, 1, true)
            if index then rank = index == 1 and 1 or 2 end
        end
        local identity = spell.id or spell.name
        if rank and binding.rangeBranch and not stored then
            local harmful, helpful = Range.SpellSides(spell.id or spell.name)
            local inappropriate = binding.rangeBranch.key == "harmful" and harmful == false and helpful == true
                or binding.rangeBranch.key == "helpful" and helpful == false and harmful == true
            if inappropriate then rank = nil end
        end
        if rank and not seen[identity] then
            seen[identity] = true
            local label = spell.name .. (spell.rank and (" - " .. spell.rank) or "")
            local help = spell.id and ("Spell ID " .. spell.id) or nil
            matches[#matches + 1] = {label = label:gsub("|", "||"), help = help, icon = spell.icon,
                name = spell.name, value = spell.id and tostring(spell.id) or spell.name, slot = spell.slot, rank = rank}
        end
    end
    table.sort(matches, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        if stored then return a.slot < b.slot end
        if a.name ~= b.name then return a.name < b.name end
        return a.slot > b.slot
    end)
    for index = #matches, 9, -1 do matches[index] = nil end
    return matches
end

local function SetKnownSpell(edit, binding)
    local saved = binding.rangeBranch and Range.Options(binding.node)[binding.rangeBranch.key]
        or not binding.rangeBranch and binding.node.value
    saved = saved or ""
    local item = SpellCandidates(binding, saved, true, true)[1]
    edit:SetCompletion(item and item.name or saved, item and item.icon)
end

local function EditRange(binding, update)
    if not binding or binding.trigger ~= E.trigger or not binding.rangeBranch then return end
    local node = M.Get(M.RuleCondition(E.trigger), binding.path)
    if node ~= binding.node then return end
    local ok, reason = UI.Rules.EditRule(E.trigger, function()
        node.rangeSpells = M.Copy(Range.Options(node))
        update(node.rangeSpells, binding.rangeBranch.key)
    end)
    E.Inspect()
    if not ok then UI.Status(reason) end
end

local autoHelp = "Use Auto if unavailable\n\n"
    .. "If the selected spell is missing from your spellbook, Auto (Class & Spec) uses your class, specialization and form to choose a check for this target. "
    .. "It may check a different distance. Kong keeps your spell and uses it again as soon as it returns.\n\n"
    .. "Being out of range never triggers Auto. Kong waits if the spellbook is still loading. "
    .. "If Auto cannot check the target, the rule pauses.\n\n"
    .. "Turn this off to pause the rule whenever the selected spell is missing."
local rangeLabels = {
    available = "Available", missing = "Not learned · Paused", auto = "Not learned · Using Auto",
    unknown = "Spellbook unavailable", empty = "Choose a spell", unassigned = "Spell not assigned",
}

-- Show the choice for each side, independent of the current target. Never
-- read a protected range sample to describe the spellbook.
local function UpdateRangeField(field)
    local binding = field.binding
    local node, key = binding.node, binding.rangeBranch.key
    local state = Range.Selection(node, key)
    local toggle = field.rangeAuto
    toggle:SetShown(not node._legacySingle and state ~= "disabled" and state ~= "unassigned")
    toggle:SetChecked(Range.AutoEnabled(node, key))
    field.rangeStatus:SetText(rangeLabels[state] or "")
    local color = state == "available" and W.colors.success or state == "auto" and W.colors.accent or W.colors.warning
    field.rangeStatus:SetTextColor(unpack(color))
    field.rangeStatus:SetShown(state ~= "disabled")
end

local function BindFallback(field, branch)
    if not branch then
        if field.rangeAuto then field.rangeAuto:Hide(); field.rangeStatus:Hide() end
        return
    end
    if not field.rangeAuto then
        field.rangeAuto = W.Check(field, "Use Auto if unavailable", true, function(checked)
            EditRange(field.binding, function(options, key) options[key .. "Auto"] = checked end)
        end, autoHelp)
        field.rangeStatus = W.Label(field, "", 11, W.colors.muted)
        field.rangeStatus:SetWordWrap(true)
    end
    UpdateRangeField(field)
end

-- Refresh only visible range inputs. A spellbook event must not commit a
-- draft, replace text being typed or reopen an inspector that has closed.
local function RefreshRangeFields()
    if not E.trigger then return end
    local changed
    for i = 1, E.parameterCount or 0 do
        local field = E.fields[i]
        local binding = field.binding
        if binding and binding.trigger == E.trigger and binding.rangeBranch then
            if not field.spell:HasFocus() then SetKnownSpell(field.spell, binding) end
            UpdateRangeField(field)
            changed = true
        end
    end
    if changed then UI.LayoutInspector() end
end

-- An internal retry is already fresh. Do not invalidate the index again
-- or reset the retry budget. RefreshRangeFields preserves focused drafts.
local function BookRecovered()
    spellBooks = {}
    RefreshRangeFields()
end

function E.InvalidateSpellBook()
    spellBooks = {}
    if Range then Range.Invalidate("editor") end
    if not E.trigger then return end
    for i = 1, E.parameterCount or 0 do
        local binding = E.fields[i].binding
        if binding and binding.rangeBranch then
            if not M.lib:Schedule(E, .1, RefreshRangeFields, true) then RefreshRangeFields() end
            return
        end
    end
end

local function CreateSpellInput(field)
    return W.Autocomplete(field, {
        hint = "Name or Spell ID", icon = true, minimum = 3, first = true, menuMinimum = style.rules.parameterWide,
        match = function(_, text) return SpellCandidates(field.binding, text, false) end,
        exact = function(_, text) return SpellCandidates(field.binding, text, true)[1] end,
        restore = function(edit)
            if field.binding and field.binding.spell then SetKnownSpell(edit, field.binding) end
        end,
        accept = function(_, item)
            local binding = field.binding
            if not binding or binding.trigger ~= E.trigger or not binding.spell then return end
            if binding.rangeBranch then
                EditRange(binding, function(options, key)
                    if options.unassigned then options[key .. "Enabled"] = true end
                    options[key], options.unassigned = item.value, nil
                end)
                return
            end
            local node = M.Get(M.RuleCondition(E.trigger), binding.path)
            if node ~= binding.node then return end
            local ok, reason = UI.Rules.EditRule(E.trigger, function() node.value = item.value end)
            E.Inspect()
            if not ok then UI.Status(reason) end
        end,
        invalid = function() UI.Status("No learned spell matches this name or Spell ID") end,
    })
end

-- Only timed quest triggers need a duration field.
local function AppendQuestTriggers(entries, node, path)
    local timed, options = false, Quest.Options(node)
    for _, trigger in ipairs(Quest.triggers) do
        entries[#entries + 1] = {node = node, path = path, questTrigger = trigger}
        if trigger.key ~= "ready" and Quest.Available(trigger) and Quest.Enabled(options, trigger.key) then timed = true end
    end
    return timed
end

local function AppendRangeRows(entries, node, path, parameters)
    for _, parameter in ipairs(parameters) do
        entries[#entries + 1] = {node = parameter.node, path = ChildPath(path, parameter.index),
            expected = parameter.expected, label = parameter.label,
            startRow = parameter.index == 1, endRow = parameter.index == 2}
    end
    local selector = node.Parameters and node.Parameters[1]
    if selector and selector.name == playerSpell then
        local pending = Range.Options(node).unassigned
        if pending then
            local label = pending == "" and "Saved expression retained. Choose a spell to activate this rule."
                or "Assign saved spell: " .. pending:gsub("|", "||")
            entries[#entries + 1] = {heading = label}
        end
        for _, rangeBranch in ipairs(rangeBranches) do
            entries[#entries + 1] = {node = node, path = path, spell = true, label = "", rangeBranch = rangeBranch}
        end
    end
end

-- A shortcut binds directly to its input. Recurse only when the child still
-- needs its own fields, keeping the complete operand path for edits.
local function AppendOperand(entries, node, path, parameter, isRange, comparison)
    local child, childPath = parameter.node, ChildPath(path, parameter.index)
    local event = node.name == eventWindow and parameter.index == 1
    local duration = node.name == eventWindow and parameter.index == 2
    local reference = node.name == "Frame Is Visible" and child.name == frameInput
        and child.Parameters and child.Parameters[1] and child.Parameters[1].name == textInput
    if not isRange then
        local label = event and "After" or duration and "For" or parameter.label
        entries[#entries + 1] = {node = child, path = childPath, expected = parameter.expected, label = label, event = event, duration = duration,
            parameter = parameter, comparison = comparison ~= nil, frameReference = reference}
    end
    if child.name == petSpell or (not isRange and child.name == playerSpell) then
        local input = child.Parameters and child.Parameters[1]
        if input and input.name == "User-Entered Text" then
            entries[#entries + 1] = {node = input, path = ChildPath(childPath, 1), spell = true,
                pet = child.name == petSpell, label = ""}
        else
            return child, childPath
        end
    elseif not reference and not parameter.fixed and #(child.Parameters or {}) > 0 and not C.TravelMode(child) then
        return child, childPath
    elseif not isRange and C.TravelMode(child) then
        entries[#entries].travel = true
    end
end

-- Flatten the expression into display entries. Carry the original operand path
-- through headings and shortcuts so edits still address the correct child.
local function AppendSettings(entries, node, path, depth, branch)
    if not node or depth > 64 then return end
    local travel = C.TravelMode(node)
    if travel then
        entries[#entries + 1] = {node = node, path = path, travel = true, label = "Travel mode"}
        return
    end
    local operator = groups[node.name]
    if operator then
        if type(operator) == "string" then
            entries[#entries + 1] = {heading = branch and M.Summary(node) or operator}
        end
        for index, child in ipairs(node.Parameters or {}) do
            AppendSettings(entries, child, ChildPath(path, index), depth + 1, operator ~= true)
        end
        return
    end
    local parameters = C.Parameters(node)
    if branch then
        local definition = M.lib.Parameters[node.name]
        local title = #parameters > 0 and ((definition and definition.ui and definition.ui.label) or node.name) or M.Summary(node)
        entries[#entries + 1] = {heading = title}
    end
    if Quest and node.name == Quest.name and not AppendQuestTriggers(entries, node, path) then return end
    local comparison = C.Comparison(node.name)
    if comparison then
        entries[#entries + 1] = {node = node, path = path, label = "Operator", operator = comparison}
    end
    local isRange = Range and node.name == rangeRule
    if isRange then AppendRangeRows(entries, node, path, parameters) end
    -- Range selectors already have rows. Their nested spell inputs still need the
    -- same traversal as other operands.
    for _, parameter in ipairs(parameters) do
        local child, childPath = AppendOperand(entries, node, path, parameter, isRange, comparison)
        if child then AppendSettings(entries, child, childPath, depth + 1, false) end
    end
    if node.name == eventWindow then
        entries[#entries + 1] = {note = "Each new event restarts the timer."}
    end
end

local function EditQuestTrigger(binding, checked)
    if not binding or E.trigger ~= binding.trigger then return end
    local trigger, node = binding.trigger, binding.node
    UI.FlushEdits()
    if M.Get(M.RuleCondition(trigger), binding.path) ~= node then return end
    local ok, reason = UI.Rules.EditRule(trigger, function()
        local options = M.Copy(Quest.Options(node))
        options[binding.questTrigger.key] = checked
        node.questActivity = options
    end)
    if E.trigger == trigger then E.Inspect() end
    if not ok then UI.Status(reason) end
end

function E.RefreshFade()
    if not E.trigger then return end
    local window = E.window
    local available = not UI.Rules.owner and not UI.RuleLinks.ConditionOnly(E.trigger)
    window.fade:SetShown(available)
    window.fadeGrid:SetShown(available and E.fadeOpen)
    window.fade.indicator(E.fadeOpen)
    if window.fadeGrid:IsShown() then
        window.fadeGrid.source = E.trigger
        UI.Visibility.ConfigureFadeGrid(window.fadeGrid, M.api.Defaults())
    end
end

local function Field(window)
    local field = W.Frame("Frame", window.parameters)
    field.label = W.Label(field, "", 12, W.colors.text)
    field.label:SetPoint("TOPLEFT")
    field.label:SetWordWrap(false)
    field.edit = W.Edit(field, style.rangeValueWidth)
    field.edit:SetPoint("TOPLEFT", field, "TOPLEFT", 0, -style.rules.parameterTop)
    field.edit:SetHeight(style.dropdown.height)
    field.typeButton = W.Button(field, "Source", style.rules.parameterTypeWidth + 12, function(button)
        UI.FlushEdits()
        W.Menu(button, ParameterChoices(field))
    end, "Choose a value or expression for this parameter.", nil, style.dropdown.height)
    field.typeButton:SetPoint("LEFT", field.edit, "RIGHT", style.actionGap, 0)
    field.select = W.Dropdown(field, style.rules.parameterWidth, function() return ParameterChoices(field) end,
        nil, nil, "compact")
    field.select:SetPoint("TOPLEFT", 0, -style.rules.parameterTop)
    return field
end

local function FieldError(field, message)
    if message and not field.problem then
        field.problem = W.Label(field, "", 11, W.colors.warning)
        field.problem:SetWordWrap(true)
        field.edit:HookScript("OnTextChanged", function(_, userInput)
            if userInput and field.problem:IsShown() then
                field.problem:Hide()
                UI.LayoutInspector()
            end
        end)
    end
    if field.problem then
        field.problem:SetText(message or "")
        field.problem:SetShown(message ~= nil)
        UI.LayoutInspector()
    end
end

local function FixedNumberError(value, settings)
    if not settings or settings.min == nil then return end
    if settings.integer and value ~= math.floor(value) then
        return settings.max and ("Enter a whole number from " .. settings.min .. " to " .. settings.max)
            or "Enter a nonnegative whole number"
    end
    if value < settings.min or (settings.max and value > settings.max) then
        if settings.max then return "Enter a value from " .. settings.min .. " to " .. settings.max end
        return settings.suffix == "s" and "Enter a nonnegative duration in seconds" or "Enter a nonnegative number"
    end
end

local function InspectExpression(window, trigger)
    local base, mode, path = M.Expression(trigger)
    local node, entries = base, {}
    if M.IsNegated(node) then path, node = ChildPath(path, 1), node.Parameters[1] end
    AppendSettings(entries, node, path, 0, false)
    local negate, reason = M.CanNegate(base)
    window.negate:SetShown(UI.RuleLinks.Expression(trigger) ~= nil and not UI.Rules.owner)
    window.negate:SetChecked(M.IsNegated(base))
    window.negate:SetEnabled(negate and mode ~= "Custom")
    window.negate.help = reason or "Invert the first condition without changing the rule's action."
    local description = C.Status(node)
    if node and node.name == eventWindow and description == M.Label(M.lib.Parameters[eventWindow].description) then
        description = ""
    end
    window.description:SetText(description)
    window.description:SetShown(description ~= "")
    window.nodeTitle:SetShown(#entries > 0)
    return entries
end

local function BindFieldLabel(field, entry)
    field.heading = entry.heading ~= nil
    field.note, field.wide = entry.note ~= nil, entry.event or entry.frameReference
    field.fullWidth = field.heading or field.note or entry.frameReference or entry.spell
    field.duration = entry.duration
    field.gridRole = field.heading and "heading" or field.note and "intro" or nil
    field.startRow, field.endRow = entry.startRow, entry.endRow
    field.label:SetText(entry.note or M.Label(entry.heading or entry.label))
    field.label:SetShown(entry.questTrigger == nil)
    field.label:SetTextColor(unpack(field.heading and W.colors.accent or field.note and W.colors.muted or W.colors.text))
    field.label:SetWordWrap(field.heading or field.note)
end

local function ShowInputs(field, entry, editable, def, fixed)
    local parameter = entry.parameter
    field.inputWidth = editable and def.type == "Number"
        and (fixed and fixed.integer and not fixed.max and style.rules.identifierWidth or style.rangeValueWidth)
        or style.rules.textInputWidth
    field.edit:SetShown(editable == true)
    field.typeButton:SetShown(editable == true and parameter ~= nil and parameter.expression == true)
    field.select:SetShown(field.binding ~= nil and not editable and not entry.spell and not entry.frameReference and not entry.questTrigger)
end

local function ShowOptionalControls(field, entry, suffix)
    if entry.questTrigger and not field.questToggle then
        field.questToggle = W.Check(field, "", false, function(checked) EditQuestTrigger(field.binding, checked) end)
        field.questToggle:SetPoint("TOPLEFT", 0, -3)
    end
    if field.questToggle then field.questToggle:SetShown(entry.questTrigger ~= nil) end
    if suffix and not field.unit then
        field.unit = W.Label(field, "", 12, W.colors.muted)
        field.unit:SetPoint("LEFT", field.edit, "RIGHT", style.fieldGap, 0)
    end
    if field.unit then
        field.unit:SetText(suffix or "")
        field.unit:SetShown(suffix ~= nil and suffix ~= false)
    end
    if entry.frameReference and not field.framePicker then
        field.framePicker = W.Button(field, "", 260, function()
            if field.binding then ChooseFrame(field.binding) end
        end, "Find a frame to use in this condition", nil, style.dropdown.height)
        field.framePicker:SetPoint("TOPLEFT", field, "TOPLEFT", 0, -style.rules.parameterTop)
    end
    if field.framePicker then field.framePicker:SetShown(entry.frameReference == true) end
end

local function ShowSpellControls(field, entry)
    if entry.spell and not field.spell then
        field.spell = CreateSpellInput(field)
        field.spell:SetHeight(28)
    end
    local rangeBranch = entry.rangeBranch
    if rangeBranch then
        if not field.rangeToggle then
            field.rangeToggle = W.Check(field, "", false, function(enabled)
                EditRange(field.binding, function(options, key) options[key .. "Enabled"] = enabled end)
            end)
            field.rangeToggle:SetPoint("TOPLEFT", 0, -3)
            local width = 0
            for _, branch in ipairs(rangeBranches) do
                field.rangeToggle.label:SetText(branch.label)
                width = math.max(width, field.rangeToggle:Measure())
            end
            field.rangeInputInset = width + style.actionGap
        end
        local toggle = field.rangeToggle
        toggle.label:SetText(rangeBranch.label)
        toggle:SetChecked(Range.Options(entry.node)[rangeBranch.key .. "Enabled"] == true)
        W.Tooltip(toggle, rangeBranch.help)
        toggle:Measure()
        field.spellInset = field.rangeInputInset
    else
        field.spellInset = 0
    end
    BindFallback(field, rangeBranch)
    if field.rangeToggle then field.rangeToggle:SetShown(rangeBranch ~= nil) end
    if field.spell then field.spell:SetShown(entry.spell == true) end
end

local function ReadLiteral(text, def, fixed)
    if def.type ~= "Number" then return text end
    local value = tonumber(text)
    if not value or value ~= value or math.abs(value) == math.huge then return nil, "Enter a finite number" end
    local problem = FixedNumberError(value, fixed)
    if problem then return nil, problem end
    if fixed and fixed.integer then value = math.floor(value) end
    return value
end

local function BindLiteral(field, entry, trigger, def, fixed)
    local value = entry.node.value
    W.Tooltip(field.edit, C.Status(entry.node))
    W.SetDraftText(field.edit, tostring(value == nil and "" or value))
    W.DraftEdit(field.edit, function(text)
        local parsed, reason = ReadLiteral(text, def, fixed)
        if reason then FieldError(field, reason); return nil, reason end
        if parsed ~= entry.node.value then
            -- Commit through the rule editor. If validation fails, rebind to the restored
            -- expression before showing the error.
            local ok, problem = UI.Rules.EditRule(trigger, function() entry.node.value = parsed end)
            if not ok then
                E.Inspect()
                FieldError(field, problem)
                return nil, problem
            end
        end
        FieldError(field)
        return fixed and fixed.integer and tostring(parsed) or text
    end)
end

local function BindSelection(field, entry, fixed)
    local parameter = entry.parameter
    local travel = C.TravelMode(entry.node)
    local summary = entry.node.name == playerSpell and "Specific Spell"
        or entry.node.name == petSpell and "Pet Spell" or travel and travel.label or M.Summary(entry.node)
    local saved = fixed or (parameter and parameter.units and not parameter.units[entry.node.name])
    field.select:SetCaption(entry.operator and entry.operator.label or entry.event and C.Caption(entry.node.name)
        or saved and "Saved: " .. summary or summary)
    field.select.help = summary .. "\n" .. C.Status(entry.node)
end

local function BindFieldValue(field, entry, editable, def, fixed)
    if entry.questTrigger then
        local choice, toggle = entry.questTrigger, field.questToggle
        toggle.label:SetText(choice.label)
        toggle:SetChecked(Quest.Enabled(Quest.Options(entry.node), choice.key) == true)
        toggle:SetEnabled(Quest.Available(choice))
        W.Tooltip(toggle, Quest.Available(choice) and choice.help or "Unavailable on this client")
    elseif entry.spell then
        SetKnownSpell(field.spell, field.binding)
    elseif entry.frameReference then
        local path = entry.node.Parameters[1].value
        local label = type(path) == "string" and path ~= "" and UI.PathLabel(path):gsub("|", "||") or nil
        field.framePicker.label:SetText(label or "Select frame...")
        field.framePicker.help = label and (label .. "\nClick to select a different frame.") or "Find a frame to use in this condition"
    elseif editable then
        BindLiteral(field, entry, field.binding.trigger, def, fixed)
    elseif field.binding then
        BindSelection(field, entry, fixed)
    end
end

-- Refresh the binding and visibility even for controls created on an earlier pass.
-- Persistent click handlers read field.binding at click time.
local function BindField(field, entry, trigger)
    if field.problem then field.problem:Hide() end
    local binding = entry.node and {
        trigger = trigger, node = entry.node, path = entry.path, expected = entry.expected,
        travel = entry.travel, spell = entry.spell, pet = entry.pet,
        rangeBranch = entry.rangeBranch,
        parameter = entry.parameter, operator = entry.operator, comparison = entry.comparison,
        questTrigger = entry.questTrigger,
    }
    field.binding = binding
    BindFieldLabel(field, entry)
    local def = binding and M.lib.Parameters[binding.node.name]
    local editable = not entry.spell and def and def.isUserEntered
    local parameter = entry.parameter
    local fixed = parameter and parameter.fixed
    local suffix = editable and fixed and fixed.suffix
    ShowInputs(field, entry, editable, def, fixed)
    ShowOptionalControls(field, entry, suffix)
    ShowSpellControls(field, entry)
    BindFieldValue(field, entry, editable, def, fixed)
    field:Show()
end

-- Bind the selected expression to pooled inspector fields. A field index is
-- a display position and can represent a different node after each edit.
function E.Inspect()
    local window, trigger = E.window, E.trigger
    local entries = InspectExpression(window, trigger)
    local observer
    for _, entry in ipairs(entries) do
        if entry.rangeBranch then observer = BookRecovered; break end
    end
    if Range and Range.ObserveBook then Range.ObserveBook(observer) end
    for index, entry in ipairs(entries) do
        local field = E.fields[index] or Field(window)
        E.fields[index] = field
        BindField(field, entry, trigger)
    end
    for index = #entries + 1, #E.fields do
        local field = E.fields[index]
        field:Hide()
        field.binding = nil
    end
    E.parameterCount = #entries
    UI.LayoutInspector()
end

function E.RefreshCondition()
    E.Flush()
    E.Inspect()
end

local function InputInset(field)
    if field.typeButton:IsShown() then return field.typeButton:GetWidth() + style.actionGap end
    if field.unit and field.unit:IsShown() then return field.unit:GetStringWidth() + style.fieldGap end
    return 0
end

-- Keep status beside the switch when possible, and stack on narrow panels.
local function LayoutRangeStatus(field, width, height)
    local status, toggle = field.rangeStatus, field.rangeAuto
    if not status or not status:IsShown() then return height end
    local y, x = height + style.fieldGap, 0
    local bottom = y
    if toggle:IsShown() then
        L.Place(toggle, 0, y)
        bottom = y + toggle:GetHeight()
        local inset = toggle:Measure(width) + style.actionGap
        status:SetWidth(0)
        if inset + math.ceil(status:GetStringWidth()) <= width then x = inset
        else y = bottom + style.fieldGap end
    end
    local h = L.MeasureText(status, width - x)
    if x > 0 then y = y + math.max(0, (toggle:GetHeight() - h) / 2) end
    L.Place(status, x, y)
    return math.max(bottom, y + h)
end

local function LayoutParameter(field, width)
    field:SetWidth(width)
    local height
    if field.heading or field.note then
        height = L.MeasureText(field.label, width)
    elseif field.questToggle and field.questToggle:IsShown() then
        field.questToggle:Measure(width)
        height = field.questToggle:GetHeight() + 3
    elseif field.spell and field.spell:IsShown() then
        local x, y = field.spellInset, 0
        if x > 0 and width - x < style.rules.spellInputMinimum then
            x, y = 0, field.rangeToggle:GetHeight() + 3 + style.fieldGap
        end
        L.Place(field.spell, x, y, math.min(style.rules.textInputWidth, width - x))
        height = LayoutRangeStatus(field, width, y + field.spell:GetHeight())
    else
        local inputInset = InputInset(field)
        local preferred = field.wide and style.rules.parameterWide or style.rules.parameterWidth
        local controlWidth = math.min(width, preferred)
        field.label:SetWidth(width)
        field.label:SetHeight(0)
        field.edit:SetWidth(math.max(1, math.min(field.inputWidth, width - inputInset)))
        field.select:SetWidth(controlWidth)
        if field.framePicker then field.framePicker:SetWidth(controlWidth) end
        height = style.rules.parameterTop + style.dropdown.height
    end
    if field.problem and field.problem:IsShown() then
        L.Place(field.problem, 0, height + style.fieldGap, width)
        height = height + style.fieldGap + L.MeasureText(field.problem, width)
    end
    field:SetHeight(height)
    return height
end

local function TextWidth(label)
    return math.ceil((label.GetUnboundedStringWidth or label.GetStringWidth)(label))
end

-- Measure the complete field, including the unit suffix or Source button.
local function FieldWidth(field)
    if field.fullWidth then return end
    if field.questToggle and field.questToggle:IsShown() then return field.questToggle:Measure() end
    local label = TextWidth(field.label)
    if field.edit:IsShown() then
        return math.max(label, field.inputWidth + InputInset(field))
    end
    local dropdown = style.dropdown
    local caption = TextWidth(field.select.label) + 2 * dropdown.padding + dropdown.arrowSize + style.fieldGap
    local preferred = field.wide and style.rules.parameterWide or style.rules.parameterWidth
    return math.max(label, math.min(preferred, math.max(80, caption)))
end

-- Short inputs can share a row even in a single-column Inspector.
-- Keep the unit with its duration if all three event fields would not fit.
local function LayoutParameters(parameters, width)
    local gap = style.columnGap
    local y, previous, i = 0, nil, 1
    for index = 1, E.parameterCount do
        local field = E.fields[index]
        field.minimum = FieldWidth(field)
    end
    while i <= E.parameterCount do
        local first = E.fields[i]
        local role = first.gridRole or "field"
        y = y + L.StackGap(previous, role)
        local last, total = i, first.minimum or width
        if first.minimum then
            while last < E.parameterCount and last < i + 2 do
                local nextField = E.fields[last + 1]
                if E.fields[last].endRow or nextField.startRow or not nextField.minimum then break end
                local occupied = total + gap + nextField.minimum
                if occupied > width then break end
                if last > i and not nextField.duration then break end
                local following = last + 2 <= E.parameterCount and E.fields[last + 2]
                if first.wide and following and following.duration and occupied + gap + following.minimum > width then break end
                last, total = last + 1, occupied
            end
        end
        local x, height, spare = 0, 0, math.max(0, width - total)
        for index = i, last do
            local field = E.fields[index]
            local room = math.min(width, field.minimum or width)
            if field.select:IsShown() and field.minimum then
                local preferred = field.wide and style.rules.parameterWide or style.rules.parameterWidth
                local growth = math.max(0, math.min(spare, preferred - room))
                room, spare = room + growth, spare - growth
            end
            if index == last then room = math.max(1, width - x) end
            L.Place(field, x, y)
            height = math.max(height, LayoutParameter(field, room))
            x = x + room + gap
        end
        y, previous, i = y + height, role, last + 1
    end
    parameters:SetSize(width, y)
    return y
end

local function LayoutDisclosure(button, width)
    button:SetWidth(width)
    return button:GetHeight()
end

local function LayoutNegation(toggle, width)
    toggle:Measure(width)
    return toggle:GetHeight()
end

function E.Layout(width, columns)
    local window = E.window
    window:SetWidth(width)
    window.parameters:SetShown(window.nodeTitle:IsShown())
    local height = L.Stack(window.blocks, width, columns)
    window:SetHeight(math.max(1, height))
    return height
end

function E.Suspend()
    M.lib:CancelScheduled(E)
    E.Flush()
    if Range and Range.ObserveBook then Range.ObserveBook(nil) end
    if E.window then E.window:Hide() end
    E.trigger, E.location = nil, nil
end

local function Build(parent)
    local window = W.Frame("Frame", parent)
    E.window, E.fields = window, {}
    window.negate = W.Check(window, "Invert first condition", false, function()
        UI.FlushEdits()
        local ok, reason = UI.Rules.EditRule(E.trigger, function() return M.ToggleRuleNot(E.trigger) end)
        E.RefreshCondition()
        if not ok then UI.Status(reason) end
    end)
    window.description = W.Label(window, "", "help")
    window.nodeTitle = W.Section(window, "Condition settings")
    window.parameters = W.Frame("Frame", window)
    window.fade = W.Disclosure(window, "Fade Overrides", function()
        E.Flush()
        E.fadeOpen = not E.fadeOpen
        E.RefreshFade()
        UI.LayoutInspector()
    end)
    window.fadeGrid = UI.Visibility.NewFadeGrid(window)
    window.blocks = {
        {frame = window.negate, layout = LayoutNegation},
        {frame = window.description, role = "intro", layout = L.MeasureText},
        {frame = window.nodeTitle, role = "heading", layout = L.MeasureSection},
        {frame = window.parameters, layout = LayoutParameters},
        {frame = window.fade, role = "section", layout = LayoutDisclosure},
        {frame = window.fadeGrid, layout = UI.Visibility.LayoutFadeGrid},
    }
    local detail = UI.window.detail
    local scrollOffset = detail:GetVerticalScroll()
    detail:HookScript("OnVerticalScroll", function(_, offset)
        if offset == scrollOffset then return end
        scrollOffset = offset
        for _, field in ipairs(E.fields) do if field.spell then field.spell:CloseSuggestions() end end
    end)
end

function E.Open(parent, trigger)
    E.Suspend()
    if not E.window then Build(parent) end
    E.trigger, E.location, E.fadeOpen = trigger, "card", false
    E.window:Show()
    E.RefreshFade()
    E.Inspect()
end
