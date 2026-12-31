-- Manage rule edits and the selected expression in the draft.
local _, UI = ...
local M, C, W, E = UI.Model, UI.Catalog, UI.Controls, UI.Editor
local L, style = UI.Layout, UI.Style
local T, V = UI.RuleLinks, UI.RuleTree
local size, colors = style.rules, style.colors
local R = {cards = {}, listeners = {}}
UI.Rules = R


local function Mode(trigger)
    local expression, mode = M.Expression(trigger)
    local canNegate, reason = M.CanNegate(expression)
    local action = M.RuleAction(trigger)
    if action == "show" or action == "hide" then return expression, mode, true end
    local defaults, fallback = R.record.TriggerDefaults, M.api.Defaults()
    local active = trigger.alphaIn or defaults.alphaIn or fallback.alphaIn
    if mode == "Custom" or active <= (defaults.alphaOut or fallback.alphaOut) then
        return M.RuleCondition(trigger), nil, false, "This legacy rule uses custom alpha behavior."
    end
    return expression, mode, canNegate, reason
end

local function HasSpellRange(node, depth)
    if not node or depth > 64 then return false end
    if node.name == "Unit in Range of Spell" then return true end
    for _, child in ipairs(node.Parameters or {}) do
        if HasSpellRange(child, depth + 1) then return true end
    end
    return false
end

-- Resolve the card's status in priority order. A stale edit or changed draft
-- cannot be described by a live result. Never use a secret result as a Lua flag.
local function Status(card)
    local record, trigger = R.record, card.item.trigger
    local warning, dimmed, explanation = C.RuleStatus(trigger)
    local issue = card.pathIssue
    local condition = M.RuleCondition(trigger)
    local region, path = UI.selected.region, UI.selected.index
    local nativeRange = M.api.UsesNativeRangeFade and M.api.UsesNativeRangeFade(region)
    if M.api.IsGroupFadeContainer and M.api.IsGroupFadeContainer(region, path) and HasSpellRange(condition, 0) then
        explanation = "This condition fades the entire group. Blizzard range fading applies to individual compact members."
    end
    warning, dimmed = warning or issue, dimmed or issue ~= nil
    card.warning = warning or card.selfReference
    local root, secret = card.live, card.hasSecret
    local state, tone
    if R.stale then state, tone = "Frame changed - reload this frame", colors.warning
    elseif T.ConditionOnly(trigger) then state = "Condition only"
    elseif nativeRange then
        state, tone = "Opacity managed by Blizzard", colors.warning
        explanation = "Blizzard applies native range opacity on this member. Add a group rule to the container to fade the whole group."
    elseif M.api.UsesLinkedPartyFade and M.api.UsesLinkedPartyFade(region) then state = "Uses Party Frames rules"
    elseif record.justHide and not R.map then state = "Inactive - Always Hidden"
    elseif warning then state, tone = warning, colors.warning
    elseif card.selfReference then state, tone = "Self-reference - may flicker", colors.warning
    elseif record.managementEnabled == false then state = "Frame management disabled"
    elseif not M.api.Enabled() then state = "Kong disabled"
    elseif UI.dirty and T.CardChanged(record, trigger) then state, tone = "Draft rule", colors.pending
    elseif UI.selected.group then state = "Evaluated on each following frame"
    elseif not UI.selected.region then state = "Saved - Frame not loaded"
    elseif secret then state = "Saved Secret rule"
    elseif not root or root.paused or type(root.IsMet) ~= "function" then state = "Trigger state unavailable"
    else
        local ok, active = pcall(root.IsMet, root)
        if not ok or M.lib.IsSecretValue(active) then state = "Trigger state unavailable"
        elseif active then state, tone = "Active - Triggered", colors.success
        else state = "Active - Not Triggered" end
    end
    card.statusTone = tone
    card.state, card.dimmed = state, dimmed
    local detail = explanation or issue or C.Status(condition)
    card.help = (card.eventSummary or M.Summary(condition)) .. "\n" .. state .. (detail ~= "" and "\n" .. detail or "")
    if card.selfReference then card.help = card.help .. "\n" .. card.selfReference end
    V.UpdateStatus(card)
end

function R.ChangeMode(card, choice)
    UI.FlushEdits()
    local trigger = card.item.trigger
    if choice == card.mode then return end
    local ok, reason = R.EditRule(trigger, function() return M.SetMode(trigger, choice, R.record.TriggerDefaults) end)
    if not ok then
        if E.trigger == trigger then E.Inspect() end
        UI.Status(reason)
        return
    end
    if E.trigger == trigger then
        E.RefreshCondition()
    end
end

function R.Toggle(row)
    UI.FlushEdits()
    W.ClosePopups()
    local data = row.data
    if not data or not data.card then return end
    local scroll = UI.window.detail
    local offset = row.offset - scroll:GetVerticalScroll()
    if R.expanded == data.trigger and R.owner == data.owner then
        R.expanded, R.owner = nil, nil
    else
        R.expanded, R.owner = data.trigger, data.owner
    end
    R.OpenEditor()
    UI.LayoutInspector()
    scroll:SetVerticalScroll(math.max(0, row.offset - offset))
    L.ClampScroll(scroll)
end

local function Add()
    UI.FlushEdits()
    local draft = UI.draft
    W.Choose("Custom Rule", C.RuleItems(), function(item)
        if UI.draft ~= draft then return end
        local record = draft.record
        local ok, reason = T.Append(record, {{Condition = M.Root(C.Create(item)), visibilityAction = "show"}})
        if not ok then UI.Status(reason); return end
        UI.MarkDirty()
        R.Render()
    end)
end

function R.TemplateEntries()
    local entries, draft = {}, UI.draft
    if not draft or not UI.selected or UI.selected.defaults then return entries end
    local saved = UI.Presets.Saved(true)
    if #saved > 0 then
        entries[#entries + 1] = {label = "My Presets", heading = true, disabled = true}
        for _, item in ipairs(saved) do entries[#entries + 1] = item end
        entries[#entries + 1] = {divider = true}
    end
    for _, item in ipairs(UI.Templates.Builtins()) do
        if not (M.MapSelection() and M.lib.Client.isMainline and (item.health or item.mana)) then
            if item.section then
                entries[#entries + 1] = {label = item.section, heading = true, disabled = true}
            end
            local label = item.name
            if M.lib.Client.isMainline and (item.health or item.mana) then
                label = label .. "  " .. W.ColorText(colors.secret, "Secret")
            end
            local available, reason = UI.Templates.AppendBuiltin(draft, item, nil, true)
            entries[#entries + 1] = {
                label = label, help = reason or item.help, disabled = not available,
                action = function()
                    if UI.draft ~= draft then return end
                    UI.FlushEdits()
                    local ok, problem = UI.Templates.AppendBuiltin(draft, item)
                    if not ok then UI.Status(problem); return end
                    UI.MarkDirty()
                    R.Render()
                end,
            }
        end
    end
    entries[#entries + 1] = {divider = true}
    entries[#entries + 1] = {label = "Use Frame Preset...", help = "Choose entire sections to replace.",
        action = function() if UI.draft == draft then UI.Presets.UseSelected() end end}
    return entries
end

local function LayoutToolbar(toolbar, width)
    return L.Flow(toolbar, R.toolbarItems, width, style.actionGap, style.verticalSpacing.field)
end

local function Build(parent)
    R.frame = W.Frame("Frame", parent)
    local function Key(text, tone) return W.ColorText(tone or colors.accent, text) end
    R.intro = W.Label(R.frame, "A rule shows or hides this frame when its conditions match. Start with a template or add a rule. Click " .. Key("Show") .. " or "
        .. Key("Hide", style.quick.hide) .. " to switch actions. Click " .. Key("If") .. " or " .. Key("If Not")
        .. " to invert the condition. Click the title to edit it or right-click for more options."
        .. "\n\nUse the dotted handle to drag one rule onto another and combine their conditions. " .. Key("AND") .. " requires all to match, "
        .. Key("OR") .. " requires at least one. Drop between rules to reorder or at the left edge to make a condition independent.", "help")
    R.toolbar = W.Frame("Frame", R.frame)
    R.template = W.Dropdown(R.toolbar, size.templateWidth, R.TemplateEntries, "Rule Templates",
        "Add rules without replacing existing settings. Apply saves your changes.", "template")
    R.add = W.Action(R.toolbar, "Custom Rule", size.customWidth, Add, "Add an independent visibility rule.", 28)
    R.toolbarItems = {L.Item(R.template), L.Item(R.add)}
    R.note = W.Label(R.frame, "", 11, colors.muted)
    R.secretNote = W.ColorText(colors.secret, "Secret") .. " values are protected by WoW. Each frame can use one at a time."
    R.notice = W.Label(R.frame, "", 11, colors.muted)
    R.empty = W.Label(R.frame, "No rules yet. Add a rule or apply a template.", 11, colors.muted)
    R.headerBlocks = {
        {frame = R.intro, role = "intro", layout = L.MeasureText},
        {frame = R.toolbar, layout = LayoutToolbar},
        {frame = R.notice, role = "intro", layout = L.MeasureText},
        {frame = R.note, role = "intro", layout = L.MeasureText},
        {frame = R.empty, layout = L.MeasureText},
    }
    V.Build(R.frame)
    R.frame:Hide()
end

function R.PreferredWidth(parent)
    if not R.frame then Build(parent) end
    local inset = style.sectionInset + size.border
    return math.max(L.RowWidth(R.toolbarItems, style.actionGap), size.editorPreferredWidth + 2 * inset)
        + style.reflowBuffer
end

function R.UpdateStatus()
    if not R.active then return end
    UI.secretPreview = M.api.SecretPreview(R.record)
    R.map = M.api.RelationshipOption and M.api.RelationshipOption(UI.selected.region, UI.selected.index) == "minimapButtons"
    R.notice:SetShown(not R.map and R.record.justHide == true)
    R.notice:SetText("Always Hidden is enabled. These rules are preserved and inactive.")
    local hasSecret = false
    for index = 1, R.count do
        local card = R.cards[index]
        local trigger = card.item.trigger
        local expression, mode, enabled, reason = Mode(trigger)
        card.mode, card.canChangeMode = mode, enabled
        card.pathIssue = T.LegacyIssue(trigger, R.record)
        card.selfReference = nil
        if UI.dirty and not T.ConditionOnly(trigger) and T.CardChanged(R.record, trigger)
            and M.ReadsOwnVisibility(trigger.Condition, UI.selected.region) then
            local name = (UI.selected.label or UI.PathLabel(R.record.index)):gsub("|", "||")
            card.selfReference = "This rule reads the visibility of " .. name .. ", the frame it controls. It may flicker."
        end
        card.conditionSummary = M.Summary(expression)
        card.eventSummary = E.EventSummary(expression, mode)
        card.modeReason = reason
        card.hasSecret = C.ContainsSecret(M.RuleCondition(trigger)) or C.ContainsSecret(trigger.Condition)
        hasSecret = hasSecret or card.hasSecret
        Status(card)
    end
    local note = R.secretNote
    if UI.secretPreview.rangeMayLead then
        note = note .. "\nAn earlier target range check can take priority over the health or power check shown here when WoW protects its result."
    end
    R.note:SetText(note)
    R.note:SetShown(hasSecret)
    V.Render(R.record, R.cards, R.count)
    E.RefreshFade()
    UI.LayoutInspector()
end

function R.Layout(width, columns)
    local y = L.Stack(R.headerBlocks, width)
    if R.count > 0 or V.frame:IsShown() then y = y + style.verticalSpacing.intro end
    if V.frame:IsShown() then y = y + V.Layout(width, y, columns) + size.gap end
    R.frame:SetHeight(y)
    return y
end

function R.EditRule(trigger, edit)
    local ok, reason = T.Edit(R.record, trigger, edit)
    if ok then UI.MarkDirty() end
    return ok, reason
end

function R.OpenEditor()
    if R.expanded then
        E.Open(R.frame, R.expanded)
    else
        E.Suspend()
    end
end

function R.DetachListeners()
    M.api.ObserveEdit(nil)
    for _, card in ipairs(R.cards) do card.live = nil end
    for _, entry in ipairs(R.listeners) do
        if type(entry.root.RemoveListener) == "function" then entry.root:RemoveListener(entry.callback) end
    end
    R.listeners = {}
end

local function InvalidateLive()
    R.DetachListeners()
    R.stale = true
    if not R.active then return end
    for i = 1, R.count do
        local card = R.cards[i]
        Status(card)
    end
end

function R.Suspend()
    E.Suspend()
    V.CancelDrag()
    R.active = false
    R.DetachListeners()
    UI.secretPreview = nil
    if R.frame then R.frame:Hide() end
end

function R.Reset()
    R.Suspend()
    R.owner = nil
    R.expanded, R.record, R.stale, R.count = nil, nil, nil, 0
    for _, card in ipairs(R.cards) do card.item = nil end
    V.record, V.cards, V.ids = nil, nil, nil
end

-- Detach listeners before reusing cards. Match a draft to its live rule by the
-- saved slot and checked revision because draft order can differ from live order.
function R.Render()
    if not R.frame then Build(UI.window.detail.content) end
    R.active, R.record = true, UI.followRecord or UI.draft.record
    R.DetachListeners()
    local rules = M.Rules(R.record)
    if M.MapSelection() then
        for i = #rules, 1, -1 do
            if M.api.MinimapRestricted(rules[i].trigger.Condition) then table.remove(rules, i) end
        end
    end
    R.count = #rules
    local entry = UI.selected
    local region = entry.key and M.api.EditRegion(entry.key)
    R.stale = not entry.group and not entry.temporary and not M.api.CheckEdit(entry.key, entry.revision, region, entry.saved)
    if region and not R.stale then M.api.ObserveEdit(entry.key, InvalidateLive) end
    local found = false
    for index, item in ipairs(rules) do
        local card = R.cards[index]
        if not card then card = {}; R.cards[index] = card end
        card.item = item
        card.number = index
        local saved = not UI.followRecord and T.SavedCard(R.record, item.trigger)
        card.live = region and not R.stale and saved and M.api.LiveRule(entry.key, entry.revision, saved.index) or nil
        local root = card.live
        if UI.window:IsShown() and root and root.AddListener and root.RemoveListener then
            local function Changed()
                if R.active and UI.window:IsShown() then Status(card) end
            end
            root:AddListener(Changed)
            R.listeners[#R.listeners + 1] = {root = root, callback = Changed}
        end
        found = found or R.expanded == item.trigger
    end
    for index = #rules + 1, #R.cards do
        local card = R.cards[index]
        card.item, card.live = nil, nil
    end
    if not found then R.expanded, R.owner = nil, nil; E.Suspend() end
    R.empty:SetShown(#rules == 0)
    R.frame:Show()
    R.UpdateStatus()
    if R.expanded and (E.location ~= "card" or E.trigger ~= R.expanded) then R.OpenEditor() end
    UI.LayoutInspector()
end
