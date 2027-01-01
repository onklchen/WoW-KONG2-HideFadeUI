-- Style
do
    -- Define shared colors, dimensions and spacing for the editor.
    local _, UI = ...
    local client = UI.Model.lib.Client

    local function Tone(color, factor, alpha)
        return {color[1] * factor, color[2] * factor, color[3] * factor, alpha or 1}
    end

    local function Blend(base, tint, weight)
        return {
            base[1] + (tint[1] - base[1]) * weight,
            base[2] + (tint[2] - base[2]) * weight,
            base[3] + (tint[3] - base[3]) * weight, 1,
        }
    end

    local function Native(color, fallback)
        if color and type(color.GetRGB) == "function" then
            local r, g, b = color:GetRGB()
            return {r, g, b, 1}
        end
        return fallback
    end

    local panel = client.isForever and {.107, .096, .089, 1} or {.112, .109, .105, 1}
    local white = {1, 1, 1, 1}
    local text = Native(HIGHLIGHT_FONT_COLOR, white)
    local gold = Native(NORMAL_FONT_COLOR, {.96, .73, .21, 1})
    local background = Tone(panel, .91)
    local elevated, sidebar, border = Tone(panel, 1.38), Tone(panel, .67), Tone(panel, 2.15)
    local selection = Blend(elevated, gold, .10)
    local colors = {
        background = background, panel = panel, sidebar = sidebar, menuBackground = {0, 0, 0, 1},
        secondary = Tone(panel, .78), button = elevated, border = border,
        text = text, secondaryText = {.81, .81, .81, 1}, muted = Tone(white, client.isForever and .70 or .72),
        disabled = Native(DISABLED_FONT_COLOR, {.58, .58, .58, 1}),
        accent = gold, accentHover = Blend(gold, white, .32), highlight = {1, 1, 1, .08}, hover = Blend(sidebar, text, .08),
        selected = selection, selectedHover = Blend(selection, text, .06), pressed = Tone(panel, .65),
        success = Native(GREEN_FONT_COLOR, {.28, .76, .51, 1}),
        warning = {.97, .66, .31, 1}, danger = Native(RED_FONT_COLOR, {.96, .34, .39, 1}),
        toggleOff = {.20, .20, .20, 1}, toggleKnob = {.95, .95, .95, 1},
        secret = {1, .80, 0, 1}, scrollbar = {.40, .40, .40, 1},
        transparent = {0, 0, 0, 0}, untinted = white, disabledActionArt = Tone(white, .78),
        windowGradientLight = {1, 1, 1, .055}, windowGradientShade = {0, 0, 0, .10},
        ruleDropTarget = {.96, .73, .21, .20},
        pickerSurface = Tone(background, 1),
        pickerBorder = {.05, .75, .90, .65},
        pickerSelection = {.05, .75, .90, .20},
        rangeTrack = Blend(panel, text, .16),
        rangeDisabled = {.48, .48, .48, 1},
        controlHover = Blend(background, text, .07),
        controlBorderHover = Blend(border, text, .18),
    }
    colors.pending = colors.warning

    UI.Style = {
        colors = colors,
        font = STANDARD_TEXT_FONT or "Fonts/FRIZQT__.TTF",
        labels = {
            body = {size = 12, color = colors.text},
            help = {size = 11, color = colors.muted, wrap = true},
            section = {size = 13, color = colors.accent},
            placeholder = {size = 11, color = colors.muted, wrap = false},
            secret = {size = 11, color = colors.secret},
        },
        actionAtlas = "common-dropdown-c-button",
        actionHeight = 34,
        actionOverhang = 7,
        actionGap = 8,
        gearSize = 25,
        disclosureHeight = 36,
        tabGap = 3,
        sectionInset = 12,
        columnGap = 16,
        fieldGap = 6,
        verticalSpacing = {field = 10, heading = 8, intro = 12, section = 20},
        formColumnMaximum = 350, singleColumnMaximum = 390,
        rangeValueWidth = 48,
        rangeTrackMinimum = 58,
        rangeTrackHeight = 4,
        rangeSliderHeight = 20,
        rangeThumbSize = 13,
        rangeLabelHeight = 16,
        rangeEditHeight = 23,
        dropdown = {height = 28, padding = 8, arrowSize = 10, menuMinimum = 190},
        reflowBuffer = 8,
        scrollGutter = 16, scrollbarWidth = 8,
        canvasInset = 3,
        pickerLayers = {
            -- A top-level window can move ahead of its peers when clicked.
            -- Keep the window below every popup, even when it is raised.
            strata = "FULLSCREEN", menuStrata = "FULLSCREEN_DIALOG",
            capture = 10, staged = 300, highlight = 301, areas = 304, window = 340, menu = 150,
        },
        window = {
            width = 950, height = 650, maxWidth = 1240, maxHeight = 900, screenMargin = 16,
            margin = 26, top = 36, gap = 9, pickerLeft = 20, pickerRight = 16,
            header = 90, footerOffset = 51, inspectorInset = 8,
            childInset = 20, childBodyTop = 51, titleTextLift = 4, inspectorMinimumRatio = .70,
        },
        sidebar = {inset = 6, row = 37, rowGap = 5, compact = 20, compactGap = 2, categoryGap = 6,
            categoryBottom = 4, duration = .12, header = 22, categoryFont = 10, searchHeight = 34, searchGap = 10},
        quick = {buttonWidth = 56, buttonHeight = 20, row = 26, gap = 8, font = 11, minimumColumn = 198,
            listColumnMinimum = 248, inset = 8,
            hide = {1, .63, .28, 1}, hideFill = Blend(elevated, {.91, .36, .08}, .17)},
        rules = {border = 1, gap = 8, editorPreferredWidth = 232, parameterTop = 20,
            parameterWidth = 132, parameterWide = 220, textInputWidth = 176, identifierWidth = 68, spellInputMinimum = 110,
            parameterTypeWidth = 44, templateWidth = 138, customWidth = 104},
    }
end

-- Layout
do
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
end
