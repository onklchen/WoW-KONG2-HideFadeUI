-- Measure content and place controls within the available width.
local _, UI = ...
local style = UI.Style
local L = {}
UI.Layout = L

function L.Place(frame, x, y, width)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", x, -y)
    if width then frame:SetWidth(math.max(1, width)) end
end

function L.MeasureText(label, width)
    label:SetWidth(math.max(1, width))
    label:SetHeight(0)
    local height = math.ceil(label:GetStringHeight())
    label:SetHeight(height)
    return height
end

function L.MeasureSection(heading, width)
    local caption = heading.caption
    local height = L.MeasureText(caption, width)
    heading:SetSize(width, height)
    local measure = caption.GetUnboundedStringWidth or caption.GetStringWidth
    local remaining = width - math.ceil(measure(caption)) - style.verticalSpacing.heading
    if remaining >= style.sectionInset then heading.line:SetWidth(remaining) end
    heading.line:SetShown(remaining >= style.sectionInset)
    return height
end

function L.Fits(width, required, previous)
    return width >= required + (previous == false and style.reflowBuffer or 0)
end

local spacing = style.verticalSpacing

function L.StackGap(previous, role)
    if not previous then return 0 end
    if role == "heading" or role == "section" then return spacing.section end
    if previous == "intro" then return spacing.intro end
    if previous == "heading" then return spacing.heading end
    if role == "related" then return style.fieldGap end
    return spacing.field
end

-- Each block owns its inside layout. This stack owns space between visible blocks.
function L.Stack(blocks, width, columns)
    local y, previous = 0, nil
    for _, block in ipairs(blocks) do
        local frame = block.frame
        if frame:IsShown() then
            local inset = block.inset or 0
            local margin = frame.artOverhang or 0
            local available = math.max(1, width - inset - 2 * margin)
            y = y + L.StackGap(previous, block.role)
            L.Place(frame, inset + margin, y + margin)
            y = y + (block.layout and block.layout(frame, available, columns) or frame:GetHeight()) + 2 * margin
            previous = block.role or "field"
        end
    end
    return y
end

function L.ColumnWidth(width, columns)
    if columns == 1 then return math.min(style.singleColumnMaximum, width) end
    return math.min(style.formColumnMaximum, (width - (columns - 1) * style.columnGap) / columns)
end

-- Paired settings share a column width and advance by the tallest field in each row.
function L.Grid(items, count, width, columns, layout)
    if count == 0 then return 0 end
    local cell = L.ColumnWidth(width, columns)
    local y, column, rowHeight = 0, 0, 0
    local previous, role
    for index = 1, count do
        local item = items[index]
        if column > 0 and (item.gridWide or item.startRow) then
            y, column, rowHeight, previous = y + rowHeight, 0, 0, role
        end
        if column == 0 then
            role = item.gridRole or "field"
            y = y + L.StackGap(previous, role)
        end
        local available = item.gridWide and width or cell
        L.Place(item, column * (cell + style.columnGap), y)
        rowHeight = math.max(rowHeight, layout(item, available))
        column = column + 1
        if item.gridWide or item.endRow or column == columns then
            y, column, rowHeight, previous = y + rowHeight, 0, 0, role
        end
    end
    return y + rowHeight
end

function L.Item(frame, minWidth, width)
    return {frame = frame, margin = frame.artOverhang or 0, minWidth = minWidth, width = width}
end

local function Occupied(item)
    return (item.width or item.minWidth or item.frame:GetWidth()) + 2 * item.margin
end

function L.RowWidth(items, gap)
    local width = 0
    for index, item in ipairs(items) do
        width = width + Occupied(item) + (index > 1 and gap or 0)
    end
    return width
end

-- Measure row membership and artwork margins before giving a flexible field its width.
function L.Flow(parent, items, width, gap, rowGap)
    local rows, breaks = {}, {}
    local previous = parent.flowBreaks
    local row
    for index, item in ipairs(items) do
        local occupied = Occupied(item)
        local fits = row and L.Fits(width, row.width + gap + occupied, previous and previous[item.frame])
        if index > 1 then breaks[item.frame] = fits == true end
        if not fits then
            row = {width = 0, height = 0}
            rows[#rows + 1] = row
        end
        row.width = row.width + occupied + (#row > 0 and gap or 0)
        row.height = math.max(row.height, item.frame:GetHeight() + 2 * item.margin)
        row[#row + 1] = item
    end
    parent.flowBreaks = breaks
    local y = 0
    for index, line in ipairs(rows) do
        if index > 1 then y = y + rowGap end
        local x = 0
        for _, item in ipairs(line) do
            local frame = item.frame
            if item.minWidth then frame:SetWidth(math.max(1, item.minWidth + width - line.width)) end
            L.Place(frame, x + item.margin, y + (line.height - frame:GetHeight()) / 2)
            x = x + (item.width or frame:GetWidth()) + 2 * item.margin + gap
        end
        y = y + line.height
    end
    parent:SetSize(width, math.max(1, y))
    return y
end

function L.ClampScroll(scroll)
    local value = math.max(0, math.min(scroll:GetVerticalScrollRange(), scroll:GetVerticalScroll()))
    scroll:SetVerticalScroll(value)
    scroll.bar:SetValue(value)
end
