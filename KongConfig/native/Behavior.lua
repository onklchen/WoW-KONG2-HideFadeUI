-- Display rule summaries and route interactions to the rule editor.
local _, UI = ...
local Q, L, W, style = UI.QuickConditions, UI.Layout, UI.Controls, UI.Style
local size, colors = style.quick, style.colors
local B = {}
UI.Behavior = B

local function OpenRule(card)
    UI.Rules.expanded, UI.Rules.owner = card, nil
    UI.SetTab("Conditions")
    if card and UI.Rules.active then
        for i = 1, UI.Rules.count do
            local view = UI.Rules.cards[i]
            if view.item.trigger == card then
                local scroll = UI.window.detail
                scroll:SetVerticalScroll(view.offset or 0)
                L.ClampScroll(scroll)
                break
            end
        end
    end
end

local function Current(item)
    return item and UI.tab == "Behavior" and UI.draft and UI.draft.record == item.record
end

local function Click(row, button)
    UI.FlushEdits()
    local item = row.item
    if not Current(item) or item.disabled then return end
    W.HideTooltip(row)
    if button == "RightButton" then
        if item.card then OpenRule(item.cards[1]) end
        return
    end
    local ok, reason = Q.Cycle(item)
    if not ok then UI.Status(reason or "Could not update this condition."); return end
    B.Render()
    UI.MarkDirty()
end

-- Moving between the row and its inline controls changes the mouse target.
local function TrackHover(row, region)
    local function Highlight()
        row.hover:Show()
        W.ShowDots(row.predicate, true)
        W.ShowDots(row.value, true)
    end
    local function Clear()
        row.hover:Hide()
        W.ShowDots(row.predicate, false)
        W.ShowDots(row.value, false)
    end
    region:HookScript("OnEnter", Highlight)
    region:HookScript("OnLeave", Clear)
    if region == row then region:HookScript("OnHide", Clear) end
end

local function Editable(row)
    local button = W.Frame("Button", row)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:SetHeight(size.buttonHeight)
    button.text = W.Label(button, "", nil, colors.text)
    button.text:SetPoint("CENTER")
    button.dots = {}
    TrackHover(row, button)
    button:HookScript("OnEnter", function() button.text:SetTextColor(unpack(colors.accent)) end)
    local function Reset() button.text:SetTextColor(unpack(colors.text)) end
    button:HookScript("OnLeave", Reset)
    button:HookScript("OnHide", Reset)
    W.Tooltip(button)
    return button
end

local function Predicate(row)
    local button = Editable(row)
    button:SetScript("OnClick", function(self, mouse)
        if mouse == "RightButton" then Click(row, mouse); return end
        UI.FlushEdits()
        if not Current(row.item) then return end
        W.HideTooltip(self)
        local ok, reason = Q.Invert(row.item)
        if not ok then UI.Status(reason or "This condition cannot be inverted."); return end
        B.Render()
        UI.MarkDirty()
    end)
    row.predicate = button
end

local function Threshold(row)
    local button = Editable(row)
    row.value = button
    local edit = W.Edit(row, 46)
    row.edit = edit
    TrackHover(row, edit)
    edit:SetHeight(size.buttonHeight)
    edit:SetMaxLetters(10)
    edit:SetTextInsets(2, 2, 0, 0)
    edit:SetJustifyH("CENTER")
    edit:Hide()
    button:SetScript("OnClick", function(self, mouse)
        if mouse == "RightButton" then Click(row, mouse); return end
        UI.FlushEdits()
        if not Current(row.item) or row.item.disabled then return end
        W.HideTooltip(self)
        B.edit = edit
        W.SetDraftText(edit, tostring(row.item.threshold))
        button:Hide()
        edit:Show()
        UI.LayoutInspector()
        edit:SetFocus()
        edit:HighlightText()
    end)
    W.DraftEdit(edit, function(text)
        local item = row.item
        if not Current(item) then return end
        local number = tonumber((text:gsub(",", "."):gsub(item.unit == "%" and "%%$" or "s$", "")))
        if number == item.threshold then return tostring(number) end
        local ok, reason = Q.SetThreshold(item, number)
        if not ok then return nil, reason end
        B.Render()
        UI.MarkDirty()
        return tostring(number)
    end)
    edit:HookScript("OnEditFocusLost", function()
        B.edit = nil
        edit:Hide()
        button:SetShown(row.item and row.item.threshold ~= nil)
        if Current(row.item) then UI.LayoutInspector() end
    end)
end

-- Keep words and clickable fragments in the same flow. Reuse the text
-- regions across edits, and only measure them when binding a new title.
local function Title(row, item)
    local parts, words = row.parts, row.words
    local used, count = 0, 0
    local function Add(region, width)
        count = count + 1
        parts[count] = region
        region.inlineWidth = math.ceil(width)
    end
    local function Text(text)
        for word in text:gmatch("%S+") do
            used = used + 1
            local label = words[used]
            if not label then
                label = W.Label(row, "")
                label:SetWordWrap(false)
                words[used] = label
            end
            label:SetText(word)
            label:Show()
            Add(label, label:GetStringWidth())
        end
    end
    if item.predicate then
        Text(item.prefix)
        if not row.predicate then Predicate(row) end
        local button = row.predicate
        button.text:SetText(item.predicate)
        button.help = "Click to switch to “" .. item.alternate .. "”. This keeps the current action."
        button:SetEnabled(not item.disabled)
        button:Show()
        W.Underline(button, row.hover:IsShown())
        Add(button, button:GetWidth())
        Text(item.tail)
    else
        if row.predicate then row.predicate:Hide() end
        Text(item.label)
    end
    if item.threshold then
        if not row.value then Threshold(row) end
        local button = row.value
        button.text:SetText(tostring(item.threshold) .. item.unit)
        button.help = item.unit == "%" and "Click to change the percentage." or "Click to change the duration in seconds."
        button:SetEnabled(not item.disabled)
        button:SetShown(not row.edit:IsShown())
        W.Underline(button, row.hover:IsShown())
        Add(button, button:GetWidth())
    elseif row.value then row.value:Hide() end
    if item.secret then Add(row.secret, row.secret:GetStringWidth()) end
    row.secret:SetShown(item.secret == true)
    for i = used + 1, #words do words[i]:Hide() end
    for i = count + 1, #parts do parts[i] = nil end
end

local function CreateRow(parent)
    local row = W.Frame("Button", parent)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", Click)
    if row.SetMotionScriptsWhileDisabled then row:SetMotionScriptsWhileDisabled(true) end
    local hover = row:CreateTexture(nil, "BACKGROUND")
    row.hover = hover
    hover:Hide()
    TrackHover(row, row)
    hover:SetAllPoints()
    hover:SetColorTexture(unpack(colors.highlight))
    local button = W.Frame("Frame", row)
    button:SetSize(size.buttonWidth, size.buttonHeight)
    button:SetPoint("TOPRIGHT", -size.inset, -(size.row - size.buttonHeight) / 2)
    row.paint = W.Backdrop(button)
    row.state = W.Label(button, "", size.font)
    row.state:SetPoint("CENTER")
    row.parts, row.words = {}, {}
    row.secret = W.Label(row, "Secret", 10, colors.secret)
    W.Tooltip(row)
    return row
end

-- Refresh a reused shortcut from its rule mode. A dim Show indicates an absent
-- rule. Keep the action clickable unless the shortcut itself is disabled.
local function Bind(row, item)
    local mode = item.mode
    row.item = item
    row:SetEnabled(not item.disabled)
    row:SetAlpha(item.disabled and .45 or 1)
    Title(row, item)
    row.state:SetText(mode == "custom" and "Custom" or mode == "hide" and "Hide" or "Show")
    row.state:SetTextColor(unpack(mode == "show" and colors.accent or mode == "hide" and size.hide
        or mode == "custom" and colors.text or colors.disabled))
    row.paint(mode == "show" and colors.selected or mode == "hide" and size.hideFill or mode and colors.secondary or colors.transparent,
        mode == "custom" and colors.accent or mode and colors.border or colors.transparent)
    local hint = mode == "show" and "Click to switch to Hide."
        or mode and (#item.cards > 1 and "Click to remove all matching rules." or "Click to remove this rule.")
        or "Click to show this frame when the condition matches."
    row.help = item.label .. "\n\n" .. (item.disabled or (item.help .. "\n\n" .. hint
        .. (item.card and " Right-click to edit in Conditions." or "")))
end

function B.Build(parent)
    local frame = W.Frame("Frame", parent)
    B.frame, B.sections, B.rows = frame, {}, {}
    B.title = W.Section(frame, "Quick Conditions")
    local help = W.Frame("Frame", frame)
    help:SetAllPoints(B.title)
    help:EnableMouse(true)
    W.Tooltip(help, "Quick Conditions\n\nA dim Show means the rule is off. Click to switch between Show, Hide and off. A matching Hide takes priority over Show. Mouseover can still reveal the frame.\n\nCustom marks combined or overlapping rules. Click to remove them or right-click to edit.")
    for i, section in ipairs(Q.sections) do
        local block = {title = W.Label(frame, section[1]:upper(), 10, colors.muted), rows = {}}
        block.fill = frame:CreateTexture(nil, "BACKGROUND")
        block.fill:SetColorTexture(unpack(colors.sidebar))
        B.sections[i] = block
        for j = 2, #section do
            local key = section[j]
            local row = CreateRow(frame)
            block.rows[#block.rows + 1], B.rows[key] = row, row
        end
    end
    B.note = W.Label(frame, W.ColorText(colors.secret, "Secret")
        .. " values are protected by WoW. Each frame can use one at a time. Remove the current rule to choose another.", "help")
    return frame
end

function B.Render()
    local record = UI.followRecord or UI.draft.record
    local map = UI.Model.MapSelection()
    local items = Q.Items(record, UI.groupView and "__Group" or UI.PathLabel(record.index))
    for key, row in pairs(B.rows) do
        local item = items[key]
        if map and item then
            if item.secret or (key == "inRange" and UI.Model.lib.Client.isMainline)
                or item.card and UI.Model.api.MinimapRestricted(item.card.Condition) then
                item = nil
            elseif not record.minimapHide then
                item.disabled = "Enable Hide Instead of Fade to use conditions."
            end
        end
        if item and UI.followRecord then item.disabled = "Visibility controlled by Group" end
        row:SetShown(item ~= nil and not item.unavailable)
        if item then Bind(row, item) else row.item = nil end
    end
    B.note:SetShown(not map and UI.Model.lib.Client.isMainline == true)
end

local function LayoutRow(row, width)
    local start = size.inset
    width = width - size.inset - size.buttonWidth - size.gap
    local x, y = start, (size.row - size.buttonHeight) / 2
    local parts = row.parts
    for i, part in ipairs(parts) do
        local widget = part == row.value and row.edit:IsShown() and row.edit or part
        local w = widget == row.edit and widget:GetWidth() or part.inlineWidth
        local need = w
        if parts[i + 1] == row.secret then
            need = need + 3 + row.secret.inlineWidth
        elseif part == row.predicate and row.value and parts[i + 1] == row.value then
            -- Wrap "Below 80% Secret" as one phrase when a full line can hold it.
            local amount = row.edit:IsShown() and row.edit:GetWidth() or row.value.inlineWidth
            local phrase = w + 3 + amount + (row.secret:IsShown() and 3 + row.secret.inlineWidth or 0)
            if phrase <= width - start then need = phrase end
        end
        if x > start and x + need > width and part ~= row.secret then
            x, y = start, y + size.buttonHeight
        end
        local control = part == row.predicate or part == row.value
        local offset = control and 0 or (size.buttonHeight - part:GetStringHeight()) / 2
        L.Place(widget, x, y + offset)
        x = x + w + 3
    end
    local height = y + size.buttonHeight + (size.row - size.buttonHeight) / 2
    row:SetHeight(height)
    return height
end

function B.Layout(width)
    local required = 2 * size.listColumnMinimum + style.columnGap
    B.split = L.Fits(width, required, B.split == true)
    local cell = B.split and L.ColumnWidth(width, 2) or width
    B.frame:SetWidth(width)
    L.Place(B.title, 0, 0)
    local start = L.MeasureSection(B.title, width) + style.verticalSpacing.heading
    local offsets = {start, start}
    for i, block in ipairs(B.sections) do
        local side = B.split and (i == 2 or i == 3) and 2 or 1
        local x, y = (side - 1) * (cell + style.columnGap), offsets[side]
        local visible = false
        for _, row in ipairs(block.rows) do
            if row:IsShown() then
                if not visible then
                    if y > start then y = y + style.verticalSpacing.intro end
                    block.top = y
                    y = y + size.inset
                    L.Place(block.title, x + size.inset, y)
                    y = y + L.MeasureText(block.title, cell - 2 * size.inset) + style.fieldGap
                    visible = true
                end
                L.Place(row, x, y, cell)
                y = y + LayoutRow(row, cell)
            end
        end
        if visible then
            y = y + style.fieldGap
            L.Place(block.fill, x, block.top, cell)
            block.fill:SetHeight(y - block.top)
        end
        block.fill:SetShown(visible)
        block.title:SetShown(visible)
        offsets[side] = y
    end
    local height = math.max(unpack(offsets))
    if B.note:IsShown() then
        height = height + style.verticalSpacing.intro
        L.Place(B.note, 0, height)
        height = height + L.MeasureText(B.note, width)
    end
    B.frame:SetHeight(height)
    return height
end
