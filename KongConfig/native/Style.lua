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
