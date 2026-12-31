-- Render rule rows and handle tree selection and drag operations.
local _, UI = ...
local M, W, L, T, C = UI.Model, UI.Controls, UI.Layout, UI.RuleLinks, UI.Catalog
local colors = W.colors
local V = {rows = {}, lines = {}, collapsed = setmetatable({}, {__mode = "k"})}
UI.RuleTree = V
local rowHeight, pitch, indent, inset = 42, 52, 18, 3

local function Rect(frame, tone, layer)
    local texture = frame:CreateTexture(nil, layer or "ARTWORK")
    texture:SetColorTexture(unpack(tone))
    return texture
end

local function Grip(parent)
    local grip = W.Frame("Button", parent)
    grip:SetSize(20, rowHeight)
    for x = 0, 1 do
        for y = 0, 2 do
            local dot = Rect(grip, colors.muted)
            dot:SetSize(2, 2)
            dot:SetPoint("CENTER", (x - .5) * 5, (y - 1) * 5)
        end
    end
    return grip
end

local function Edit(operation)
    UI.FlushEdits()
    if not UI.Rules.active or V.record ~= UI.draft.record then return end
    local ok, reason = operation()
    if ok then
        local rules = UI.Rules
        local changed = 0
        for _, trigger in ipairs(V.record) do
            if not M.IsMouseover(trigger) then
                changed = changed + 1
                if not rules.cards[changed] or rules.cards[changed].item == nil or rules.cards[changed].item.trigger ~= trigger then
                    changed = -1
                    break
                end
            end
        end
        if changed ~= rules.count then rules.Render() end
        UI.MarkDirty()
        if UI.Editor.trigger then UI.Editor.Inspect() end
    else
        UI.Status(reason or "This combination is unavailable.")
    end
end

local function LinkOptions(target, source, placement)
    local operator = T.Flat(T.Expression(target)) or "And"
    local _, _, secret = T.SourceOptions(source)
    local entries = {}
    for _, only in ipairs(secret and {true} or {true, false}) do
        local ok, reason = T.Link(V.record, target, source, operator, only, true, placement)
        entries[#entries + 1] = {
            label = only and "Combine into One Rule" or "Also Keep a Separate Rule",
            help = reason or (only and "Only the combined rule will show or hide the frame."
                or "The dragged condition can still show or hide the frame on its own.\n\nEditing the condition changes it in both rules."),
            disabled = not ok,
            action = function() Edit(function() return T.Link(V.record, target, source, operator, only, false, placement) end) end,
        }
    end
    return entries, secret
end

local function CommitDrop(anchor, entries, direct, x, y)
    if not direct then W.Menu(anchor, entries, x, y); return end
    local entry = entries[1]
    if entry.disabled then UI.Status(entry.help) else entry.action() end
end

local function ChooseSource(row)
    local record, target = V.record, row.data.trigger or row.data.owner
    local placement = row.data.kind == "group" and {subgroup = true} or nil
    local items = {}
    for _, card in ipairs(V.cards) do
        local source = card.item.trigger
        if source ~= target then
            local available, reason
            for _, item in ipairs(LinkOptions(target, source, placement)) do
                available = available or not item.disabled
                reason = reason or item.help
            end
            items[#items + 1] = {label = card.number .. " - " .. card.conditionSummary, category = "Conditions",
                unavailable = not available, reason = not available and reason or nil, trigger = source}
        end
    end
    W.Choose("Link Existing Condition", items, function(item)
        if UI.draft and UI.draft.record == record and row.data and (row.data.trigger or row.data.owner) == target then
            local entries, direct = LinkOptions(target, item.trigger, placement)
            CommitDrop(row.hit, entries, direct)
        end
    end)
end

local function RoleEntry(trigger)
    local only = T.ConditionOnly(trigger)
    if not only and (T.Expression(trigger) or not T.Referenced(V.record, trigger)) then return end
    local ok, reason = T.SetConditionOnly(V.record, trigger, not only, true)
    return {
        label = only and "Also Use as a Separate Rule" or "Use Only in Combined Rules", disabled = not ok,
        help = reason or (only and "Use this condition in a separate rule as well." or "Keep this condition in linked rules and turn off its separate action."),
        action = function() Edit(function() return T.SetConditionOnly(V.record, trigger, not only) end) end,
    }
end

local function AddCondition(target, subgroup, pair)
    local record, added = V.record, {}
    local choices = C.RuleItems()
    for i = #choices, 1, -1 do
        if choices[i].name == "Frame has Mouse Focus" then table.remove(choices, i) end
    end
    local function Choose(item)
        if not UI.draft or UI.draft.record ~= record or not UI.Rules.active then return end
        added[#added + 1] = {Condition = M.Root(C.Create(item)), visibilityAction = "show"}
        if pair and #added == 1 then W.Choose("Subgroup - second condition", choices, Choose); return end
        Edit(function()
            local ok, reason = T.AddLinked(record, target, added, subgroup)
            if ok then V.collapsed[target] = nil end
            return ok, reason
        end)
    end
    W.Choose(pair and "Subgroup - first condition" or "Add Condition", choices, Choose)
end

-- Build actions for this occurrence in the tree. Replacing a shared source affects
-- all uses, while removing a link needs the owner of this particular row.
local function Actions(row)
    local data = row.data
    local entries = {}
    if data.trigger then
        entries[#entries + 1] = {label = "Replace Condition...", action = function()
            UI.Editor.ChooseReplacement(data.trigger)
        end, help = data.shared and "This changes the condition in every rule that uses it."
            or "Choose a new condition and keep the rule's action and links."}
    end
    if data.kind == "rule" or data.kind == "group" then
        local expression = T.Expression(data.trigger or data.owner)
        local _, operands, group = T.Flat(expression)
        local full = T.OperandCount(expression) >= T.limit
        local target = data.trigger or data.owner
        if operands and not full then
            entries[#entries + 1] = {label = "Add Condition...", action = function()
                AddCondition(target, data.kind == "group")
            end}
            if not group and T.OperandCount(expression) + 2 <= T.limit then
                entries[#entries + 1] = {label = "Add Subgroup...", help = "Choose two conditions to start a subgroup.",
                    action = function() AddCondition(target, false, true) end}
            end
        end
        if #V.cards > 1 then
            entries[#entries + 1] = {label = "Link Existing Condition...", disabled = not operands or full,
                help = not operands and "This saved nested expression keeps its existing operators."
                    or full and "A combination can contain up to eight conditions including its own."
                    or "Add a source condition to this rule.",
                action = function() ChooseSource(row) end}
        end
        if expression and data.kind == "rule" then
            entries[#entries + 1] = {label = "Clear Links", danger = true, action = function()
                Edit(function() return T.ChangeGroup(V.record, data.trigger, "clear") end)
            end}
        end
    end
    if data.kind == "rule" then
        local ok, reason = T.Duplicate(V.record, data.trigger, true)
        entries[#entries + 1] = {label = "Duplicate Rule", disabled = not ok, help = reason,
            action = function() Edit(function() return T.Duplicate(V.record, data.trigger) end) end}
    end
    if data.owner and data.trigger then
        local ok, reason = T.Detach(V.record, data.owner, data.trigger, true)
        entries[#entries + 1] = {label = "Make Independent", disabled = not ok, help = reason,
            action = function() Edit(function() return T.Detach(V.record, data.owner, data.trigger) end) end}
        entries[#entries + 1] = {label = "Remove Link", danger = true, action = function()
            Edit(function() return T.UnlinkSource(V.record, data.owner, data.trigger) end)
        end}
    end
    if data.kind == "mixed" then
        for _, id in ipairs(T.References(T.Expression(data.owner))) do
            local card = V.ids[id]
            if card then
                entries[#entries + 1] = {label = "Unlink Condition " .. card.number .. " - " .. card.conditionSummary,
                    danger = true, action = function()
                        Edit(function() return T.ChangeGroup(V.record, data.owner, "remove", id) end)
                    end}
                if T.ConditionOnly(card.item.trigger) then entries[#entries + 1] = RoleEntry(card.item.trigger) end
            end
        end
    end
    if data.trigger then
        local role = RoleEntry(data.trigger)
        if role and (not data.owner or not T.ConditionOnly(data.trigger)) then entries[#entries + 1] = role end
    end
    if data.kind == "rule" or data.kind == "orphan" then
        entries[#entries + 1] = {label = data.kind == "rule" and "Remove Rule" or "Remove Condition",
            danger = true, action = function() Edit(function() return T.RemoveActions(V.record, {data.trigger}) end) end}
    end
    return entries
end

local function OpenActions(row)
    UI.FlushEdits()
    if not row.data then return end
    local x, y = W.CursorPosition()
    W.Menu(row.hit, Actions(row), x, y)
end

local function IsReleased()
    if not IsMouseButtonDown then return false end
    local down = IsMouseButtonDown("LeftButton")
    return not M.lib.IsSecretValue(down) and down == false
end

function V.CancelDrag()
    local drag = V.drag
    if not drag then return end
    V.drag = nil
    V.frame:SetScript("OnUpdate", nil)
    V.ghost:Hide()
    V.insertLine:Hide()
    if drag.target then drag.target.target:Hide() end
    if drag.focus then drag.focus.target:Hide() end
    drag.from.body:SetAlpha(1)
end

local function IndependentLine(drag)
    local y = V.listTop - 2
    for index = 1, V.count do
        local row = V.rows[index]
        if row.data.kind == "rule" then
            if row.data.card.number >= drag.from.data.card.number then return row.y - 3 end
            y = row.tail.bottom + 2
        end
    end
    return y
end

-- Only the narrow edges of a rule offer a reorder. In the middle the
-- same drag can still link a condition to another rule.
local function MoveTarget(localY, width, last)
    for i = 1, V.count do
        local row = V.rows[i]
        if row.data.kind == "rule" and localY <= row.y + 6 then
            return {move = true, before = row.data.trigger, left = inset, width = width - 2 * inset, y = row.y - 5}
        end
        if localY < row.bottom - 6 then break end
    end
    if localY >= last.bottom - 6 then
        return {move = true, left = inset, width = width - 2 * inset, y = last.bottom + 2}
    end
end

-- Leaving a subgroup inserts immediately after its last child, before
-- the next sibling if one exists.
local function LeaveGroup(row, parent, width)
    local group = row.branchParent
    local nextRow = V.rows[group.tail.index + 1]
    local before = nextRow and nextRow.branchParent == parent and nextRow.data.trigger.KongConfigRuleID
    local left = inset + indent
    return {parent = parent, before = before, left = left, width = width - left - inset,
        y = before and nextRow.y - 3 or group.tail.bottom + 1}
end

-- Source headers have a central pairing zone only when the rule has no
-- group. At either edge preserve insertion order within the current branch.
local function RowTarget(row, parent, index, localY, width)
    local after, before, groupWith = row.tail
    local subgroup = row.data.kind == "group" or row.depth == 2
    local focus = subgroup and (row.data.kind == "group" and row or row.branchParent) or nil
    if row.data.kind == "source" then
        local offset = localY - row.y
        local header = row.headerHeight or rowHeight
        if not subgroup and not parent.data.hasGroup and offset >= 9 and offset <= header - 9 then
            groupWith, focus = row.data.trigger.KongConfigRuleID, row
        elseif offset < header / 2 then
            before = row
        else
            local nextRow = V.rows[index + 1]
            if index < V.count and nextRow.branchParent == row.branchParent then before = nextRow end
        end
    end
    local key = before and (before.data.kind == "group" and "group"
        or before.data.trigger and before.data.trigger.KongConfigRuleID)
    local left = inset + indent * ((subgroup or groupWith) and 2 or 1)
    return {parent = parent, before = key, subgroup = subgroup, groupWith = groupWith, focus = focus,
        left = left, width = width - left - inset, y = before and before.y - 3 or after.bottom + 1}
end

-- Convert cursor coordinates once. Test reordering before the two gutters
-- so a rule boundary wins over the row beneath it.
local function DropTarget(drag, x, y)
    if not x or not UI.window.detail:IsMouseOver() then return end
    local frame = V.frame
    local scale = UIParent:GetEffectiveScale() / frame:GetEffectiveScale()
    local localX, localY = x * scale - frame:GetLeft(), frame:GetTop() - y * scale
    local width, height = frame:GetWidth(), frame:GetHeight()
    if localX < 0 or localX > width or localY < V.listTop - 3 or localY > height then return end
    local last = V.rows[V.count]
    if drag.from.data.kind == "rule" then
        local move = MoveTarget(localY, width, last)
        if move then return move end
    end
    local independent = drag.owner and (localX < inset + indent or localY >= last.bottom)
    for index = 1, V.count do
        if independent then break end
        local row = V.rows[index]
        local parent = row.ruleRow
        if drag.owner and row == parent and localY >= row.y - (pitch - rowHeight) and localY < row.y then
            independent = true
            break
        end
        -- The two gutters offer separate drops: leave the subgroup, or leave the rule.
        if drag.depth == 2 and row.depth == 2 and row.ruleRow.data.trigger == drag.owner
            and localX < row.x and localY >= row.y and localY <= row.y + row:GetHeight() then
            return LeaveGroup(row, parent, width)
        end
        if parent and parent.data.trigger ~= drag.source and row ~= drag.from and row:IsMouseOver() then
            return RowTarget(row, parent, index, localY, width)
        end
    end
    if independent then
        return {detach = true, left = inset, width = width - 2 * inset, y = IndependentLine(drag)}
    end
end

local function DropOptions(drag, drop)
    local source, owner = drag.source, drag.owner
    if drop.move then
        local key = drop.before or "last"
        if not drag.moves[key] then
            drag.moves[key] = {{disabled = drop.before == source,
                action = function() Edit(function() return T.Move(V.record, source, drop.before) end) end}}
        end
        return drag.moves[key], true
    end
    if drop.detach then
        if not drag.detach then
            local ok, reason = T.Detach(V.record, owner, source, true)
            drag.detach = {disabled = not ok, help = reason,
                action = function() Edit(function() return T.Detach(V.record, owner, source) end) end}
        end
        return {drag.detach}, true
    end
    local target = drop.parent.data.trigger
    local key = drop.groupWith and "group:" .. drop.groupWith
        or (drop.subgroup and "inner:" or "outer:") .. tostring(drop.before or 0)
    local options = drag.options[target]
    if not options then options = {}; drag.options[target] = options end
    local reorder = target == owner
    if not options[key] then
        local placement = {from = owner, before = drop.before, subgroup = drop.subgroup, groupWith = drop.groupWith}
        if reorder then
            local op = T.Flat(T.Expression(target))
            local only = T.ConditionOnly(source)
            local ok, reason = T.Link(V.record, target, source, op, only, true, placement)
            options[key] = {direct = true, items = {{disabled = not ok, help = reason,
                action = function() Edit(function() return T.Link(V.record, target, source, op, only, false, placement) end) end}}}
        else
            local items, direct = LinkOptions(target, source, placement)
            options[key] = {items = items, direct = direct}
        end
    end
    return options[key].items, options[key].direct
end

local function FinishDrag()
    local drag = V.drag
    if not drag then return end
    local x, y = W.CursorPosition()
    local drop = DropTarget(drag, x, y)
    V.CancelDrag()
    if not drop then return end
    local entries, direct = DropOptions(drag, drop)
    CommitDrop(drop.parent and drop.parent.hit, entries, direct, x, y)
end

-- Update the rule drag preview after edge scrolling moves rows under the cursor.
-- Show a drop marker only when at least one drop action is enabled.
local function FollowCursor(_, elapsed)
    local drag = V.drag
    if IsReleased() then FinishDrag(); return end
    local x, y = W.CursorPosition()
    if not x then return end
    V.ghost:ClearAllPoints()
    V.ghost:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x + 14, y - 10)
    local scroll = UI.window.detail
    if elapsed and scroll:IsMouseOver() then
        local scale = scroll:GetEffectiveScale() / UIParent:GetEffectiveScale()
        local position = y / scale
        local speed = position > scroll:GetTop() - 26 and -240 or position < scroll:GetBottom() + 26 and 240 or 0
        if speed ~= 0 then
            local offset = math.max(0, math.min(scroll:GetVerticalScrollRange(), scroll:GetVerticalScroll() + speed * elapsed))
            scroll:SetVerticalScroll(offset)
            scroll.bar:SetValue(offset)
        end
    end
    local drop = DropTarget(drag, x, y)
    local available = false
    if drop then
        for _, entry in ipairs(DropOptions(drag, drop)) do
            if not entry.disabled then available = true; break end
        end
    end
    local target = available and drop.parent or nil
    if target ~= drag.target then
        if drag.target then drag.target.target:Hide() end
        drag.target = target
        if target then target.target:Show() end
    end
    local focus = available and drop.focus or nil
    if focus ~= drag.focus then
        if drag.focus then drag.focus.target:Hide() end
        drag.focus = focus
        if focus then focus.target:Show() end
    end
    local hint = ""
    if target then
        local op, _, group = T.Flat(T.Expression(target.data.trigger))
        local link = drop.groupWith and "Or" or drop.subgroup and group and group.operator or op or "And"
        hint = "+ " .. link:upper() .. "   "
    end
    if hint ~= drag.hint then
        drag.hint = hint
        V.ghost.title:SetText(hint .. drag.from.data.title)
    end
    if available then L.Place(V.insertLine, drop.left, drop.y, drop.width) end
    V.insertLine:SetShown(available)
end

local function Face(parent)
    local face = W.Frame("Frame", parent)
    face:SetHeight(rowHeight)
    face.paint = W.Backdrop(face, colors.panel)
    face.title = W.Label(face, "", 12)
    face.title:SetWordWrap(false)
    face.title:SetJustifyV("MIDDLE")
    face.title:SetJustifyH("LEFT")
    return face
end

local function StartDrag(row)
    local x = W.CursorPosition()
    if not x or not row.data or not row.data.trigger then return end
    W.ClosePopups()
    UI.FlushEdits()
    if not V.ghost then
        local ghost = Face(UIParent)
        ghost:EnableMouse(false)
        ghost:SetFrameStrata("TOOLTIP")
        ghost:SetSize(250, rowHeight)
        ghost.title:SetPoint("LEFT", 26, 0)
        ghost.title:SetPoint("RIGHT", -8, 0)
        ghost.paint(colors.selected, colors.accent)
        ghost.grip = Grip(ghost)
        ghost.grip:SetPoint("LEFT", 3, 0)
        ghost.grip:EnableMouse(false)
        V.ghost = ghost
    end
    V.ghost.title:SetText(row.data.title)
    V.drag = {from = row, source = row.data.trigger, owner = row.data.owner, depth = row.depth, options = {}, moves = {}}
    row.body:SetAlpha(.58)
    V.ghost:Show()
    V.frame:SetScript("OnUpdate", FollowCursor)
    FollowCursor()
end

local function Chip(parent, callback)
    local button = W.Button(parent, "", 47, callback, "", "flat", 23)
    button.label:SetFont(UI.Style.font, 10, "")
    button.label:ClearAllPoints()
    button.label:SetPoint("LEFT", 2, 0)
    button.label:SetPoint("RIGHT", -2, 0)
    return button
end

local function MakeRow()
    local row = W.Frame("Frame", V.frame)
    row:SetHeight(rowHeight)
    row.body = Face(row)
    row.body:SetAllPoints(row)
    local face = row.body
    row.target = Rect(face, colors.ruleDropTarget, "ARTWORK")
    row.target:SetAllPoints(face)
    row.target:Hide()
    local hit = W.Frame("Button", face)
    hit:SetAllPoints(face)
    row.hit = hit
    hit:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    hit:SetScript("OnClick", function(_, button)
        if button == "RightButton" then OpenActions(row)
        elseif row.data.kind == "group" then row.fold()
        else UI.Rules.Toggle(row) end
    end)
    row.more = W.Button(face, "...", 23, function() OpenActions(row) end, "Rule Actions", "flat", 22)
    row.more:SetFrameLevel(hit:GetFrameLevel() + 2)
    row.more:SetPoint("RIGHT", face, "TOPRIGHT", -17, -rowHeight / 2)
    row.more:SetAlpha(0)
    row.hover = Rect(face, colors.highlight, "ARTWORK")
    row.hover:SetAllPoints()
    row.hover:Hide()
    local function Highlight()
        row.hover:Show()
        row.more:SetAlpha(1)
        W.ShowDots(row.value, true)
        row.indicate(row.open, true)
    end
    local function Clear()
        row.hover:Hide()
        row.more:SetAlpha(0)
        W.ShowDots(row.value, false)
        row.indicate(row.open, false)
    end
    row.highlight, row.clear = Highlight, Clear
    row:HookScript("OnHide", Clear)
    W.Tooltip(hit, "")
    row.grip = Grip(face)
    row.grip:SetPoint("LEFT", face, "TOPLEFT", 20, -rowHeight / 2)
    row.grip:SetFrameLevel(hit:GetFrameLevel() + 1)
    row.grip:RegisterForClicks("RightButtonUp")
    row.grip:SetScript("OnClick", function(_, button) if button == "RightButton" then OpenActions(row) end end)
    row.grip:RegisterForDrag("LeftButton")
    row.grip:SetScript("OnDragStart", function() StartDrag(row) end)
    row.grip:SetScript("OnDragStop", FinishDrag)
    W.Tooltip(row.grip, "")
    row.action = Chip(face, function(_, button)
        if button == "RightButton" then OpenActions(row); return end
        local data = row.data
        if data.kind == "group" then
            Edit(function() return T.ChangeGroup(V.record, data.owner, data.outer == "And" and "Or" or "And") end)
        else
            local card = data.card
            UI.Rules.ChangeMode(card, card.mode == "Show when" and "Hide when" or "Show when")
        end
    end)
    row.logic = Chip(face, function(_, button)
        if button == "RightButton" then OpenActions(row); return end
        local data = row.data
        Edit(function()
            return T.ChangeGroup(V.record, data.owner, data.operator == "And" and "Or" or "And", nil, data.kind == "group" or data.inner)
        end)
    end)
    row.action:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.logic:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.predicate = Chip(face, function(_, button)
        if button == "RightButton" then OpenActions(row); return end
        local data = row.data
        Edit(function()
            if data.kind == "group" then return T.ToggleNegation(V.record, data.owner, true) end
            if data.whole then return T.ToggleNegation(V.record, data.trigger) end
            return T.Edit(V.record, data.trigger, function() return M.ToggleRuleNot(data.trigger) end)
        end)
    end)
    row.predicate:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.predicate:SetFrameLevel(hit:GetFrameLevel() + 1)
    row.action:SetFrameLevel(hit:GetFrameLevel() + 1)
    row.logic:SetFrameLevel(hit:GetFrameLevel() + 1)
    row.status = W.Circle(face, 9)
    row.status:SetPoint("RIGHT", face, "TOPRIGHT", -8, -rowHeight / 2)
    row.secret = W.Label(face, "Secret", 10, colors.secret)
    row.summary = W.Label(face, "", 11, colors.muted)
    row.summary:SetWordWrap(true)
    row.fold = function()
        local owner = row.data.owner
        if UI.Rules.owner == owner then
            UI.FlushEdits()
            UI.Rules.expanded, UI.Rules.owner = nil, nil
            UI.Editor.Suspend()
        end
        V.collapsed[owner] = not V.collapsed[owner] or nil
        V.Render(V.record, V.cards, #V.cards)
        UI.LayoutInspector()
    end
    row.disclosure = W.Frame("Button", face)
    row.disclosure:SetScript("OnClick", function()
        if row.data.kind == "group" then row.fold() else UI.Rules.Toggle(row) end
    end)
    W.Tooltip(row.disclosure, "Expand or collapse.")
    row.disclosure:SetSize(19, 26)
    row.disclosure:SetPoint("LEFT", face, "TOPLEFT", 1, -rowHeight / 2)
    row.disclosure:SetFrameLevel(hit:GetFrameLevel() + 1)
    row.indicate = W.RuleArrow(row.disclosure)
    for _, part in ipairs({hit, row.more, row.grip, row.action, row.logic, row.predicate, row.disclosure}) do
        part:HookScript("OnEnter", row.highlight)
        part:HookScript("OnLeave", row.clear)
    end
    return row
end

function V.UpdateStatus(card)
    if not card.treeRows then return end
    for _, row in ipairs(card.treeRows) do
        local data = row.data
        if data and data.card == card then
            local shared = #card.treeRows > 1 or data.shared
            local tone = card.warning and colors.warning or data.kind == "rule" and card.statusTone
            row.status:SetShown(data.kind == "rule" or not not card.warning)
            row.status:SetVertexColor(unpack(tone or colors.muted))
            local color = card.dimmed and colors.muted or colors.text
            row.body.title:SetTextColor(unpack(color))
            if row.value then row.value.text:SetTextColor(unpack(color)) end
            if row.prefix then row.prefix:SetTextColor(unpack(color)) end
            row.hit.help = card.help .. (shared and "\n\nShared condition. Edits affect all uses." or "")
                .. "\n\nClick to edit. Right-click for more actions."
        end
    end
end

local function Summary(expression, own, depth)
    if type(expression) ~= "table" or type(expression.op) ~= "string" or depth > 62 then return "Unavailable condition" end
    if expression.op == "Own" then return own end
    if expression.op == "Rule" then
        local card = V.ids[expression.id]
        return card and card.conditionSummary or "Missing condition"
    end
    local left = Summary(expression[1], own, depth + 1)
    if expression.op == "Not" then return left == "Player is in Combat" and "Out of Combat" or "NOT (" .. left .. ")" end
    local right = Summary(expression[2], own, depth + 1)
    return "(" .. left .. " " .. expression.op:upper() .. " " .. right .. ")"
end

local function BuildValue(row)
    local button = W.Frame("Button", row.body)
    button:SetHeight(20)
    button.text = W.Label(button, "", 12, colors.text)
    button.text:SetPoint("CENTER")
    button.dots = {}
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then OpenActions(row); return end
        UI.FlushEdits()
        local item = row.data.value
        if not item then return end
        local edit = row.edit
        V.edit, edit.item = edit, item
        W.SetDraftText(edit, tostring(item.threshold))
        row.value:Hide()
        edit:Show()
        edit:SetFocus()
        edit:HighlightText()
    end)
    W.Tooltip(button, "Click to edit this value.")
    button:SetFrameLevel(row.hit:GetFrameLevel() + 1)
    button:HookScript("OnEnter", row.highlight)
    button:HookScript("OnLeave", row.clear)
    row.value = button
    local edit = W.Edit(row.body, 46)
    edit:SetFrameLevel(row.hit:GetFrameLevel() + 2)
    edit:SetHeight(22)
    edit:SetTextInsets(2, 2, 0, 0)
    edit:SetJustifyH("CENTER")
    edit:SetMaxLetters(10)
    edit:Hide()
    row.edit = edit
    W.DraftEdit(edit, function(text)
        local item = edit.item
        if not item or not UI.Rules.active or UI.draft.record ~= item.record then return end
        local number = tonumber((text:gsub(",", "."):gsub(item.unit == "%" and "%%$" or "s$", "")))
        if number == item.threshold then return tostring(number) end
        local ok, reason = UI.QuickConditions.SetThreshold(item, number)
        if not ok then return nil, reason end
        UI.MarkDirty()
        if UI.Editor.trigger == item.card then UI.Editor.Inspect() end
        return tostring(number)
    end)
    edit:HookScript("OnEditFocusLost", function()
        V.edit, edit.item = nil, nil
        edit:Hide()
        button:SetShown(row.data ~= nil and row.data.value ~= nil)
    end)
end

-- A row is a pooled occurrence of a card. Keep the last direct child for
-- connectors and propagate the last descendant for the branch background.
local function AcquireRow(data, parent)
    V.count = V.count + 1
    local row = V.rows[V.count]
    if not row then row = MakeRow(); V.rows[V.count] = row end
    row.data, row.branchParent, row.lastChild, row.tail = data, parent, nil, row
    row.depth = parent and parent.depth + 1 or 0
    row.index = V.count
    row.ruleRow = parent and parent.ruleRow or data.kind == "rule" and row or nil
    if data.card then table.insert(data.card.treeRows, row) end
    if parent then parent.lastChild = row end
    local ancestor = parent
    while ancestor do ancestor.tail, ancestor = row, ancestor.branchParent end
    row.body.paint(parent and colors.panel or colors.sidebar, colors.transparent)
    if not parent and not row.surface then
        row.surface = W.Frame("Frame", V.frame)
        row.surface:SetFrameLevel(V.frame:GetFrameLevel())
        W.Backdrop(row.surface, colors.sidebar, colors.border)
    end
    if row.surface then row.surface:SetShown(not parent) end
    return row
end

local function DescribeCard(view, data, parent)
    local trigger = data.trigger
    local base, mode = M.Expression(trigger)
    local tree = trigger.KongConfigTree
    local linked = T.Expression(trigger)
    data.shared = (view.uses[trigger.KongConfigRuleID] or 0) > (T.ConditionOnly(trigger) and 1 or 0)
    -- The root If controls the whole expression. Linked rows edit only
    -- the referenced operand, even when it also owns a separate group.
    data.whole = (linked ~= nil and not parent) or (not linked and tree and tree.negated)
    data.predicate = true
    data.canNegate = mode ~= "Custom" and (data.whole or M.CanNegate(base)) == true
    local negative = M.IsNegated(base)
    data.negated = data.whole and tree.negated or (not data.whole and negative)
    if negative and not data.whole then base = base.Parameters[1] end
    local value, title = UI.QuickConditions.CardValue(view.record, trigger)
    if data.whole and negative then value, title = nil, nil end
    data.title = title or M.Summary(base)
    if base and base.name == "Unit in Combat" then data.title = "In Combat" end
    data.value = value
end

local function BindRowValue(row, data)
    local value = data.value
    if value then
        if not row.value then BuildValue(row) end
        row.value.text:SetText(tostring(value.threshold) .. value.unit)
        W.Underline(row.value, row.hover:IsShown())
    end
    if row.prefix then row.prefix:Hide() end
    if row.value then row.value:SetShown(data.value ~= nil and not row.edit:IsShown()) end
end

local function BindGrip(row, data)
    local canDrag = data.kind == "source" or data.kind == "rule" and #V.cards > 1
        or data.kind == "orphan" and #V.cards > 1 and T.SourceOptions(data.trigger)
    row.grip:SetShown(canDrag == true)
    row.grip.help = data.kind == "source" and (row.depth == 2
        and "Drop one indent left or on the rule above to leave the subgroup. Drop farther left to restore an independent action."
        or "Drop on the middle of another linked condition to group them. Drop left of the tree rows to restore an independent action.")
        or "Drop on a rule to link this condition. Drop on the middle of a linked condition to make a subgroup."
end

local function BindAction(row, data, groupRow)
    if data.action then
        row.action.label:SetText(data.action)
        row.action.labelTone = data.action == "Hide" and UI.Style.quick.hide or colors.accent
        W.Selected(row.action, not groupRow)
        local enabled = groupRow and data.mutable or data.card and data.card.canChangeMode
        row.action.help = groupRow and "Switch how this subgroup connects to the rule."
            or enabled and not M.RuleAction(data.trigger) and "Legacy rule. Switch between revealing the frame when the condition is true or false."
            or enabled and "Switch between Show and Hide. Hide takes priority when both match."
            or data.card and data.card.modeReason or "This saved action is fixed."
        row.action:SetEnabled(enabled == true)
        row.action:EnableMouse(enabled == true)
    end
    row.action:SetShown(data.action ~= nil)
end

local function BindPredicate(row, data, groupRow)
    row.predicate:SetShown(data.predicate == true)
    if data.predicate then
        local word = data.negated and "If Not" or "If"
        if groupRow or data.kind == "source" and data.chip then word = data.negated and "Not" or "If" end
        row.predicate.label:SetText(word)
        row.predicate.help = groupRow and "Invert this subgroup." or data.whole and "Invert the entire rule, including linked conditions."
            or "Invert this condition. The action stays the same."
        row.predicate:SetEnabled(data.canNegate)
        row.predicate:EnableMouse(data.canNegate)
        row.predicate.labelTone = data.negated and colors.accent or colors.muted
        row.predicate.Paint()
    end
end

local function BindLogic(row, data, groupRow)
    row.logic:SetWidth(groupRow and 132 or data.kind == "operand" and 52 or 45)
    row.logic.label:SetText(data.chip or "")
    row.logic:SetShown(data.chip ~= nil)
    row.logic.help = (groupRow or data.inner) and "Switch all conditions inside the subgroup between AND and OR."
        or "Switch all linked conditions of this rule between AND and OR. Right-click for link actions."
    local canSwitch = data.operator ~= nil and data.mutable == true
    row.logic:SetEnabled(canSwitch)
    row.logic:EnableMouse(canSwitch)
    row.logic.labelTone = data.operator and colors.accent or colors.muted
    row.logic.Paint()
end

local function BindSummary(row, data, groupRow)
    local secret = data.card and C.ContainsSecret(M.RuleCondition(data.trigger)) or data.secret
    row.secret:SetShown(secret == true)
    row.disclosure:SetShown(groupRow or data.card ~= nil)
    local collapsed = groupRow and V.collapsed[data.owner] == true
    local summary = collapsed and data.summary or data.shared and "Shared condition"
    if data.kind == "rule" and data.whole and data.negated and T.Expression(data.trigger) then
        summary = "If Not applies to the whole rule."
    end
    if data.card and data.card.warning then
        summary = W.ColorText(colors.warning, tostring(data.card.warning))
    end
    row.summary:SetShown(summary ~= nil and summary ~= false)
    if summary then row.summary:SetText(summary) end
    row.status:Hide()
    row.hit.help = (data.summary or data.title) .. "\nRight-click for link actions."
end

local function Emit(view, data, parent)
    local row = AcquireRow(data, parent)
    if data.card then DescribeCard(view, data, parent) end
    BindRowValue(row, data)
    BindGrip(row, data)
    row.body.title:SetText(data.title)
    row.body.title:SetTextColor(unpack(colors.text))
    local groupRow = data.kind == "group"
    BindAction(row, data, groupRow)
    BindPredicate(row, data, groupRow)
    BindLogic(row, data, groupRow)
    BindSummary(row, data, groupRow)
    row:Show()
    return row
end

-- Count references before emitting rows. A source may follow all its owners.
-- Track the expanded source during this pass so reordering needs no second search.
local function IndexCards(record, cards, count, rules)
    local view = {record = record, uses = {}}
    local expandedID = rules.expanded and rules.expanded.KongConfigRuleID
    for index = 1, count do
        local card = cards[index]
        local trigger = card.item.trigger
        card.offset = nil
        V.cards[index], card.treeRows = card, {}
        if trigger.KongConfigRuleID then V.ids[trigger.KongConfigRuleID] = card end
        for _, id in ipairs(T.References(T.Expression(trigger))) do
            view.uses[id] = (view.uses[id] or 0) + 1
            if id == expandedID then
                view.firstOwner = view.firstOwner or trigger
                if trigger == rules.owner then view.currentOwner = trigger end
            end
        end
    end
    return view
end

local function RestoreOwner(view, rules)
    if not rules.expanded or view.currentOwner then return end
    rules.owner = nil
    -- A condition-only source has no action row to host its editor.
    if view.firstOwner and T.ConditionOnly(rules.expanded) then
        rules.owner = view.firstOwner
        V.collapsed[rules.owner] = nil
    end
end

local function SourceTitle(card)
    local trigger = card.item.trigger
    local tree = trigger.KongConfigTree
    local title = card.conditionSummary
    if tree and tree.negated and not tree.expression then return "NOT (" .. title .. ")" end
    return title
end

local function EmitSource(view, node, owner, parent, operator, mutable, inner)
    local source = V.ids[node.id]
    if source then
        Emit(view, {kind = "source", trigger = source.item.trigger, card = source, owner = owner, title = SourceTitle(source),
            chip = operator and operator:upper(), operator = operator, mutable = mutable, inner = inner}, parent)
    end
end

local function EmitGroup(view, trigger, row, node, op, mutable)
    local titles, secret = {}, false
    for _, member in ipairs(node.members) do
        local source = V.ids[member.id]
        titles[#titles + 1] = source and SourceTitle(source) or "Missing condition"
        secret = secret or source and source.hasSecret
    end
    local summary = "(" .. table.concat(titles, " " .. node.operator:upper() .. " ") .. ")"
    local subgroup = Emit(view, {kind = "group", owner = trigger, operator = node.operator, outer = op, mutable = mutable,
        action = op:upper(), chip = node.operator == "And" and "All of the following" or "Any of the following", secret = secret,
        predicate = true, negated = node.negated, canNegate = mutable,
        title = "", summary = node.negated and "NOT " .. summary or summary}, row)
    if not V.collapsed[trigger] then
        for index, member in ipairs(node.members) do
            EmitSource(view, member, trigger, subgroup, index > 1 and node.operator or nil, mutable, true)
        end
    end
end

local function EmitMixed(view, trigger, row, expression)
    -- Older nested expressions retain their exact structure. Expose
    -- source editors without implying a flat sequence of operators.
    Emit(view, {kind = "mixed", owner = trigger, chip = "Logic", title = Summary(expression, "this rule", 0)}, row)
    for _, id in ipairs(T.References(expression)) do
        local source = V.ids[id]
        if source then
            Emit(view, {kind = "operand", trigger = source.item.trigger, owner = trigger,
                card = source, chip = "Input", title = SourceTitle(source)}, row)
        end
    end
end

local function EmitRule(view, card)
    local trigger = card.item.trigger
    local expression = T.Expression(trigger)
    local op, nodes, group = T.Flat(expression)
    local mutable = T.OperandCount(expression) <= T.limit
    if not group then V.collapsed[trigger] = nil end
    local action = card.mode == "Show when" and "Show" or card.mode == "Hide when" and "Hide" or "Rule"
    local row = Emit(view, {kind = "rule", trigger = trigger, card = card, title = card.conditionSummary, action = action,
        hasGroup = group ~= nil})
    if not expression then return end
    if not nodes then return EmitMixed(view, trigger, row, expression) end
    for _, node in ipairs(nodes) do
        if node.op == "Rule" then
            EmitSource(view, node, trigger, row, op, mutable)
        elseif node.op == "Group" then
            EmitGroup(view, trigger, row, node, op, mutable)
        end
    end
end

local function EmitOrphans(view)
    V.orphanStart = V.count + 1
    for _, card in ipairs(V.cards) do
        local trigger = card.item.trigger
        if T.ConditionOnly(trigger) and not view.uses[trigger.KongConfigRuleID] then
            Emit(view, {kind = "orphan", trigger = trigger, card = card,
                title = SourceTitle(card)})
        end
    end
end

local function FinishRows(count)
    for _, card in ipairs(V.cards) do V.UpdateStatus(card) end
    V.orphans:SetShown(V.count >= V.orphanStart)
    for index = V.count + 1, #V.rows do
        local row = V.rows[index]
        row:Hide()
        if row.surface then row.surface:Hide() end
        row.data = nil
    end
    V.frame:SetShown(count > 0)
end

function V.Render(record, cards, count)
    V.record, V.cards, V.ids, V.count = record, {}, {}, 0
    V.CancelDrag()
    local view = IndexCards(record, cards, count, UI.Rules)
    RestoreOwner(view, UI.Rules)
    for _, card in ipairs(V.cards) do
        if not T.ConditionOnly(card.item.trigger) then EmitRule(view, card) end
    end
    EmitOrphans(view)
    FinishRows(count)
end

function V.Build(parent)
    V.frame = W.Frame("Frame", parent)
    V.orphans = W.Label(V.frame, "Unlinked conditions", 11, colors.muted)
    V.insertLine = Rect(V.frame, colors.accent, "OVERLAY")
    V.insertLine:SetHeight(2)
    V.insertLine:Hide()
    V.frame:HookScript("OnHide", V.CancelDrag)
    V.frame:Hide()
end

local function Align(region, face, x, y)
    region:ClearAllPoints()
    region:SetPoint("LEFT", face, "TOPLEFT", x, -rowHeight / 2 - y)
end

-- Fill each line from the left. Keep the final word with the value and
-- Secret badge when the whole phrase fits on a fresh line.
local function FitTitle(row, text, width, extra)
    if row.fitText == text and row.fitWidth == width and row.fitExtra == extra then return end
    local label = row.body.title
    local measure = label.GetUnboundedStringWidth or label.GetStringWidth
    local lines, line = {}, ""
    for word, after in text:gmatch("(%S+)()") do
        local candidate = line == "" and word or line .. " " .. word
        label:SetText(candidate)
        local needed = math.ceil(measure(label))
        local last = after > #text
        if last and needed + extra > width then
            label:SetText(word)
            if math.ceil(measure(label)) + extra <= width then needed = needed + extra end
        end
        if line ~= "" and needed > width then
            lines[#lines + 1], line = line, word
        else
            line = candidate
        end
    end
    label:SetText(line)
    if math.ceil(measure(label)) + extra > width then
        lines[#lines + 1], line = line, ""
    end
    row.fitText, row.fitWidth, row.fitExtra = text, width, extra
    row.head, row.tailText = table.concat(lines, "\n"), line
end

-- Reserve space for the inline value and Secret label when splitting the title.
-- Measure the prefix separately so the controls align with the final text line.
local function LayoutTitle(row, x, width)
    local face, data = row.body, row.data
    local title, text = face.title, data.title
    local value = data.value and row.value
    local secret = row.secret:IsShown() and row.secret
    local extra = (value and value:GetWidth() + 3 or 0) + (secret and secret:GetStringWidth() + 3 or 0)
    local y = 0
    if row.prefix then row.prefix:Hide() end
    if extra > 0 and text ~= "" then
        if not row.prefix then
            row.prefix = W.Label(face, "", 12)
            row.prefix:SetWordWrap(true)
            row.prefix:SetTextColor(unpack(data.card and data.card.dimmed and colors.muted or colors.text))
        end
        FitTitle(row, text, width, extra)
        if row.head ~= "" then
            row.prefix:SetText(row.head)
            row.prefix:Show()
            L.Place(row.prefix, x, 14)
            y = L.MeasureText(row.prefix, width) + 3
        end
        text = row.tailText
    end
    title:SetText(text)
    title:SetWordWrap(true)
    title:SetJustifyV("TOP")
    local w = text == "" and 0 or extra > 0 and math.ceil((title.GetUnboundedStringWidth or title.GetStringWidth)(title)) or width
    local h = text ~= "" and L.MeasureText(title, math.max(1, w)) or 0
    L.Place(title, x, 14 + y)
    local cursor = x + w
    if value then
        if w > 0 then cursor = cursor + 3 end
        Align(value, face, cursor, y)
        Align(row.edit, face, math.min(cursor, x + width - row.edit:GetWidth()), y)
        cursor = cursor + value:GetWidth()
    end
    if secret then
        if cursor + 3 + secret:GetStringWidth() > x + width then
            y, cursor = y + 20, x
        end
        Align(secret, face, cursor + 3, y)
    end
    return rowHeight + y + math.max(0, h - 14)
end

local function LayoutRow(row, width)
    local face, data = row.body, row.data
    local compact = width < 255
    local start, right = 40, width - 41
    local actionWidth, predicateWidth = compact and 36 or 45, compact and 36 or 43
    local x = start + actionWidth + predicateWidth + 3
    if row.action:IsShown() then
        row.action:SetWidth(actionWidth)
        Align(row.action, face, start, 0)
    end
    if row.predicate:IsShown() then
        row.predicate:SetWidth(predicateWidth)
        Align(row.predicate, face, start + actionWidth, 0)
    end
    if row.logic:IsShown() then
        if data.kind == "group" then
            local available = right - x
            row.logic:SetWidth(math.min(132, available))
            row.logic.label:SetText(available < 130 and data.operator:upper() .. " group" or data.chip)
            Align(row.logic, face, x, 0)
            x = x + row.logic:GetWidth()
        else
            row.logic:SetWidth(actionWidth)
            Align(row.logic, face, start, 0)
        end
    end
    local height = rowHeight
    if data.kind == "group" then
        if row.secret:IsShown() then
            local wrap = x + row.secret:GetStringWidth() + 3 > right
            Align(row.secret, face, wrap and start + actionWidth + predicateWidth + 3 or x + 3, wrap and 21 or 0)
            if wrap then height = height + 21 end
        end
    else
        height = LayoutTitle(row, x, math.max(1, right - x))
    end
    if row.summary:IsShown() then
        L.Place(row.summary, start, height - 4)
        height = height + L.MeasureText(row.summary, right - start) + 5
    end
    row.headerHeight = height
    return height
end

-- Measure rows and the inline editor before drawing connectors. A shared card
-- can appear under multiple owners, so expansion matches both trigger and owner.
function V.Layout(width, top, columns)
    L.Place(V.frame, 0, top, width)
    local y, lineCount = 5, 0
    V.listTop = y
    local rules, editor = UI.Rules, UI.Editor
    local editing = false
    local function Line(x, at, w, h)
        lineCount = lineCount + 1
        local texture = V.lines[lineCount]
        if not texture then texture = Rect(V.frame, colors.border, "BORDER"); V.lines[lineCount] = texture end
        L.Place(texture, x, at, w)
        texture:SetHeight(h)
        texture:Show()
    end
    for index = 1, V.count do
        if index == V.orphanStart then
            L.Place(V.orphans, 10, y + 3)
            y = y + 23
        end
        local row = V.rows[index]
        row.x = inset + row.depth * indent
        row.y = y
        local rowWidth = width - row.x - inset
        L.Place(row, row.x, y, rowWidth)
        local height = LayoutRow(row, rowWidth)
        row:SetHeight(height)
        row.offset = top + y
        local data = row.data
        local expanded = data.card and rules.expanded == data.trigger and rules.owner == data.owner
        row.open = not not (expanded or data.kind == "group" and not V.collapsed[data.owner])
        row.indicate(row.open, row.hover:IsShown())
        if data.card and (expanded or not data.card.offset or data.kind == "rule" and not rules.owner) then
            data.card.offset = row.offset
        end
        y = y + height
        if expanded and editor.trigger == data.trigger then
            editing = true
            local pad = UI.Style.sectionInset
            local available = rowWidth - 2 * pad
            L.Place(editor.window, row.x + pad, top + y + 6)
            y = y + editor.Layout(available, available >= 2 * UI.Style.quick.minimumColumn + UI.Style.columnGap and columns or 1) + 14
        end
        row.bottom = y
        local following = index < V.count and V.rows[index + 1]
        y = y + (following and following.branchParent and 2 or pitch - rowHeight)
    end
    if editor.trigger and not editing then editor.window:Hide() end
    if editing then editor.window:Show() end
    -- Branch surfaces need the final bottom of their last descendant, including the editor.
    for index = 1, V.count do
        local row = V.rows[index]
        if not row.branchParent then
            L.Place(row.surface, inset - 1, row.y - 1, width - 2 * inset + 2)
            row.surface:SetHeight(row.tail.bottom - row.y + 2)
        end
        if row.branchParent then Line(row.x - 9, row.y + rowHeight / 2, 9, 1) end
        if row.lastChild then
            local start = row.bottom
            Line(row.lastChild.x - 9, start, 1, row.lastChild.y + rowHeight / 2 - start)
        end
    end
    for index = lineCount + 1, #V.lines do V.lines[index]:Hide() end
    V.frame:SetHeight(y + inset)
    return V.frame:GetHeight()
end
