-- Build shared window frames, headers and dialog decorations.
local _, UI = ...
local W, style = UI.Controls, UI.Style
local colors = style.colors

local function CloseButton(owner, frame, existing)
    local close = existing
    if not close then
        close = W.Frame("Button", owner)
        close:SetSize(26, 26)
        close:SetPoint("TOPRIGHT", -6, -5)
        close:SetNormalTexture("Interface/Buttons/UI-Panel-MinimizeButton-Up")
        close:SetPushedTexture("Interface/Buttons/UI-Panel-MinimizeButton-Down")
        close:SetHighlightTexture("Interface/Buttons/UI-Panel-MinimizeButton-Highlight", "ADD")
    end
    close:SetScript("OnClick", function() frame:Hide() end)
    W.Tooltip(close, "Close")
    return close
end

local function Window(name, parent, width, height)
    local frame = CreateFrame("Frame", name, parent)
    frame.kongConfigOwned = true
    frame:SetSize(width, height)
    frame:SetPoint("CENTER", parent)
    frame:SetClampedToScreen(true)
    frame:SetToplevel(true)
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:Hide()
    if UISpecialFrames then table.insert(UISpecialFrames, name) end
    return frame
end

local function DragHeader(frame, inset, top, height)
    local header = W.Frame("Frame", frame)
    header:SetFrameLevel(frame:GetFrameLevel() + 2)
    header:SetPoint("TOPLEFT", inset, -top)
    header:SetPoint("TOPRIGHT", -inset, -top)
    header:SetHeight(height)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function() frame:StartMoving() end)
    header:SetScript("OnDragStop", function() frame:StopMovingOrSizing() end)
    return header
end

local function DialogRim(frame, inset, legacyBackdrop)
    local border = W.TryTemplate("Frame", frame, "DialogBorderNoCenterTemplate")
    if border then
        border:SetAllPoints(frame)
    else
        local legacy = legacyBackdrop and W.TryTemplate("Frame", frame, "BackdropTemplate")
        if legacy and legacy.SetBackdrop then
            border = legacy
            border:SetAllPoints(frame)
            border:SetBackdrop({edgeFile = "Interface/DialogFrame/UI-DialogBox-Border", edgeSize = 24})
            border:SetBackdropBorderColor(unpack(colors.untinted))
        else
            if legacy then legacy:Hide() end
            border = W.Frame("Frame", frame)
            border:SetAllPoints(inset)
            W.Backdrop(border, colors.transparent)
        end
    end
    border:SetAlpha(.78)
    border:SetFrameLevel(frame:GetFrameLevel() + 1)
    return border
end

function W.SettingsWindow(name, parent, title, width, height)
    local frame = Window(name, parent, width, height)
    frame:SetFrameStrata("DIALOG")
    frame:SetFrameLevel(30)
    local classicEra = UI.Model.lib.Client.isClassicEra
    local chrome = W.TryTemplate("Frame", frame, "SettingsFrameTemplate")
        or W.TryTemplate("Frame", frame, "ButtonFrameTemplateNoPortrait", name .. "Chrome")
    if chrome then
        local chromeLevel = frame:GetFrameLevel() + (classicEra and 1 or 0)
        chrome:SetFrameLevel(chromeLevel)
        chrome:SetAllPoints(frame)
        chrome:EnableMouse(false)
        -- The host keeps the public frame name used by the Kong engine.
        if chrome.NineSlice then chrome.NineSlice:SetFrameLevel(chromeLevel) end
        if classicEra and chrome.Bg then chrome.Bg:Hide() end
    end

    -- Settings' base is opaque. The gradient is optional on clients that
    -- use the legacy gradient API or have no Settings background frame.
    local owner = not classicEra and chrome and chrome.Bg and chrome.Bg.CreateTexture and chrome.Bg or frame
    owner:SetFrameLevel(frame:GetFrameLevel())
    if owner ~= frame then owner:Show() end
    -- On Era keep the backdrop beneath the whole native rim and titlebar.
    local layer = classicEra and "BACKGROUND" or "ARTWORK"
    local base = owner:CreateTexture(nil, layer, nil, 0)
    base:SetPoint("TOPLEFT", frame, "TOPLEFT", 7, -18)
    base:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -3, 3)
    base:SetColorTexture(unpack(colors.background))
    if type(CreateColor) == "function" and type(base.SetGradient) == "function" then
        local gradient = owner:CreateTexture(nil, layer, nil, 1)
        gradient:SetAllPoints(base)
        gradient:SetTexture("Interface/Buttons/WHITE8X8")
        local ok = pcall(gradient.SetGradient, gradient, "VERTICAL",
            CreateColor(unpack(colors.windowGradientLight)), CreateColor(unpack(colors.windowGradientShade)))
        gradient:SetShown(ok)
        gradient:SetAlpha(.65)
    end
    if not chrome then
        local inset = W.Frame("Frame", frame)
        inset:SetAllPoints(base)
        DialogRim(frame, inset, true)
    end

    local header = DragHeader(frame, 45, 2, 24)
    local label = chrome and ((chrome.NineSlice and chrome.NineSlice.Text) or chrome.TitleText)
    if not label then label = W.Label(header, "", 15) end
    label:ClearAllPoints()
    label:SetPoint("CENTER", header, "CENTER")
    label:SetJustifyH("CENTER")
    label:SetText(title)
    label:SetFont(style.font, 15, "")
    label:SetTextColor(unpack(colors.text))
    frame.title, frame.titleBar = label, header
    frame.close = CloseButton(frame, frame, chrome and (chrome.ClosePanelButton or chrome.CloseButton))
    frame.close:SetFrameLevel(frame:GetFrameLevel() + 3)
    return frame
end

function W.Window(name, parent, title, width, height)
    local frame = Window(name, parent, width, height)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    -- Match the Showcase child window: the inset fill belongs to the window's
    -- background layer and the Blizzard rim sits one frame level above it.
    local face = frame:CreateTexture(nil, "BACKGROUND", nil, -2)
    face:SetPoint("TOPLEFT", frame, "TOPLEFT", 7, -7)
    face:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -7, 7)
    face:SetColorTexture(unpack(colors.panel))
    local border = DialogRim(frame, face)
    local header = DragHeader(frame, style.window.childInset, 9, 32)
    frame.title = W.Label(header, title, 16)
    frame.title:SetPoint("LEFT", 22, 0)
    frame.title:SetPoint("RIGHT", -22, 0)
    frame.title:SetJustifyH("CENTER")
    frame.title:SetWordWrap(false)
    frame.close = W.CloseButton(frame, 22, function() frame:Hide() end, "Close", "flat")
    frame.close.labelTone = colors.muted
    frame.close.Paint()
    frame.close:SetPoint("TOPRIGHT", -13, -13)
    function frame:UpdateDialogLevels()
        local level = self:GetFrameLevel()
        border:SetFrameLevel(level + 1)
        header:SetFrameLevel(level + 2)
        self.close:SetFrameLevel(level + 3)
    end
    frame:UpdateDialogLevels()
    frame:HookScript("OnShow", function(self)
        local width = math.max(1, UIParent:GetWidth() - 32)
        local height = math.max(1, UIParent:GetHeight() - 32)
        self:SetScale(math.min(1, width / self:GetWidth(), height / self:GetHeight()))
    end)
    return frame
end

local function WireMenu(button, entries, help, options)
    W.Tooltip(button, help)
    local keepAnchor = options and options.keepAnchor
    button:SetScript("OnClick", function(self)
        W.HideTooltip(self)
        if keepAnchor and W.menu and W.menu.keepAnchor == self then W.menu:Hide()
        else W.Menu(self, entries(), nil, nil, options) end
    end)
    if keepAnchor then
        button:HookScript("OnHide", function(self)
            if W.menu and W.menu.keepAnchor == self then W.menu:Hide() end
        end)
    end
    return button
end

function W.Gear(parent, entries, help)
    local button = W.Action(parent, "", style.gearSize, nil, help, 22)
    local gear = button:CreateTexture(nil, "OVERLAY")
    gear:SetSize(17, 17)
    gear:SetPoint("CENTER")
    gear:SetTexture(311226)
    return WireMenu(button, entries, help)
end

local function DropdownArrow(button)
    local dimensions = style.dropdown
    local arrow = W.Frame("Frame", button)
    arrow:SetSize(dimensions.arrowSize, dimensions.arrowSize)
    arrow:SetPoint("RIGHT", -dimensions.padding, 0)
    if arrow.CreateLine then
        local left = arrow:CreateLine(nil, "ARTWORK")
        left:SetStartPoint("CENTER", arrow, -3, 1)
        left:SetEndPoint("CENTER", arrow, 0, -2)
        left:SetColorTexture(unpack(colors.muted))
        left:SetThickness(1)
        local right = arrow:CreateLine(nil, "ARTWORK")
        right:SetStartPoint("CENTER", arrow, 0, -2)
        right:SetEndPoint("CENTER", arrow, 3, 1)
        right:SetColorTexture(unpack(colors.muted))
        right:SetThickness(1)
    else
        local label = W.Label(arrow, "v", 11, colors.muted)
        label:SetPoint("CENTER")
    end
    return arrow
end

local function CompactControl(parent, width, caption, disclosure)
    local dimensions = style.dropdown
    local button = W.Frame("Button", parent)
    button:SetSize(width, dimensions.height)
    local paint = W.Backdrop(button, colors.background)
    local arrow
    if disclosure then
        arrow = W.Label(button, "+", 13, colors.muted)
        arrow:SetPoint("RIGHT", -dimensions.padding, 0)
        arrow:SetWidth(dimensions.arrowSize)
        arrow:SetJustifyH("CENTER")
        button.indicator = function(open) arrow:SetText(open and "-" or "+") end
    else
        arrow = DropdownArrow(button)
    end
    local label = W.Label(button, caption)
    label:SetPoint("LEFT", dimensions.padding, 0)
    label:SetPoint("RIGHT", arrow, "LEFT", -style.fieldGap, 0)
    label:SetWordWrap(false)
    label:SetJustifyV("MIDDLE")
    button.label = label
    function button:SetCaption(text) label:SetText(text) end
    function button:TooltipText()
        local measure = label.GetUnboundedStringWidth or label.GetStringWidth
        local text = label:GetText()
        if text and measure(label) > label:GetWidth() and not (self.help and self.help:find(text, 1, true)) then
            return self.help and text .. "\n" .. self.help or text
        end
        return self.help
    end
    function button:PaintMenuState()
        local open = W.menu and W.menu.keepAnchor == self and W.menu:IsShown()
        local active = self:IsEnabled() and (self.hovered or open)
        paint(active and colors.controlHover or colors.background, active and colors.controlBorderHover or colors.border)
    end
    button:HookScript("OnEnter", function(self) self.hovered = true; self:PaintMenuState() end)
    button:HookScript("OnLeave", function(self) self.hovered = false; self:PaintMenuState() end)
    button:HookScript("OnHide", function(self) self.hovered = false; self:PaintMenuState() end)
    local enable = button.SetEnabled
    function button:SetEnabled(on)
        enable(self, on)
        self:SetAlpha(on and 1 or .4)
        self:PaintMenuState()
    end
    button:PaintMenuState()
    return button
end

function W.Disclosure(parent, caption, callback)
    local button = CompactControl(parent, 145, caption, true)
    button:SetScript("OnClick", callback)
    return button
end

local function CompactDropdown(parent, width, entries, caption, help)
    local button = CompactControl(parent, width, caption)
    return WireMenu(button, entries, help, {keepAnchor = true, minWidth = style.dropdown.menuMinimum})
end

local function ActionArrow(button, above)
    button.dropdownArt = true
    local arrow
    if W.HasAtlas("common-dropdown-c-button-hover-arrow") then
        arrow = button:CreateTexture(nil, "OVERLAY")
        arrow:SetAtlas("common-dropdown-c-button-hover-arrow", true)
        if above then arrow:SetRotation(math.pi) end
    else
        arrow = W.Label(button, above and "^" or "v", 11, colors.text)
    end
    arrow:SetPoint(above and "TOP" or "BOTTOM", 0, above and 5 or -5)
    arrow:Hide()
    button:HookScript("OnEnter", function() arrow:Show() end)
    button:HookScript("OnLeave", function() arrow:Hide() end)
    button:HookScript("OnHide", function() arrow:Hide() end)
end

function W.PresetDropdown(parent, caption, width, callback, help, height)
    local button = W.Action(parent, caption, width, callback, help, height)
    ActionArrow(button, true)
    local plus
    local iconSize, gap, iconOffset = 20, 3, 0
    if not UI.Model.lib.Client.isClassicEra and W.HasAtlas("ui-hud-minimap-zoom-in") then
        plus = button:CreateTexture(nil, "ARTWORK")
        plus:SetAtlas("ui-hud-minimap-zoom-in", false)
        iconOffset = 1.5
    else
        plus = W.Label(button, "+", 18, colors.accent)
        plus:SetFont(style.font, 18, "OUTLINE")
        plus:SetJustifyH("CENTER")
        plus:SetJustifyV("MIDDLE")
        plus:SetWordWrap(false)
    end
    plus:SetSize(iconSize, iconSize)
    local label = button.label
    label:ClearAllPoints()
    local measure = label.GetUnboundedStringWidth or label.GetStringWidth
    local textWidth = math.ceil(measure(label))
    local span = iconSize + gap + textWidth
    local full = math.max(width, span + 14)
    button:SetWidth(full)
    local inset = (full - span) / 2
    label:SetPoint("LEFT", inset + iconSize + gap - 2, 0)
    local value, start, target, elapsed = 0, 0, 0, 0
    local function Paint()
        local w = full + (height - full) * value
        button:SetWidth(w)
        plus:SetPoint("LEFT", inset + ((height - iconSize) / 2 - inset) * value + iconOffset, -iconOffset)
        -- Fade the caption before its space is taken by the search field.
        local opacity = math.max(0, 1 - value * 8)
        label:SetAlpha(opacity)
        label:SetShown(opacity > 0)
    end
    local function Animate(self, dt)
        elapsed = math.min(1, elapsed + dt / .1)
        value = start + (target - start) * elapsed * elapsed * (3 - 2 * elapsed)
        Paint()
        if elapsed == 1 then self:SetScript("OnUpdate", nil) end
    end
    function button:SearchFocus(focused)
        self.searchFocused = focused
        local nextTarget = focused and not self.hovered and 1 or 0
        if nextTarget == target then return end
        start, target, elapsed = value, nextTarget, 0
        self:SetScript("OnUpdate", Animate)
    end
    Paint()
    local function RefreshWidth(self) self:SearchFocus(self.searchFocused) end
    button:HookScript("OnEnter", RefreshWidth)
    button:HookScript("OnLeave", RefreshWidth)
    button:HookScript("OnHide", function(self)
        self:SetScript("OnUpdate", nil)
        self.searchFocused, value, target = nil, 0, 0
        Paint()
        if W.menu and W.menu.keepAnchor == button then W.menu:Hide() end
    end)
    return button
end

function W.Dropdown(parent, width, entries, caption, help, skin)
    if skin == "compact" then return CompactDropdown(parent, width, entries, caption, help) end
    local button, options = nil, {keepAnchor = true}
    if skin == "textLink" or skin == "link" then
        button = W.Button(parent, caption or "", width, nil, help, skin, 20)
    else
        button = W.Action(parent, caption or "", width, nil, help, style.dropdown.height)
        ActionArrow(button, false)
        if skin == "template" then
            -- Leave room for Secret badges and the three built-in sections.
            options.minWidth, options.maxHeight = 310, 384
        end
    end
    function button:SetCaption(text) self.label:SetText(text) end
    return WireMenu(button, entries, help, options)
end

local tabSlices = {
    {"uiframe-tab-left", "_uiframe-tab-center", "uiframe-tab-right"},
    {"uiframe-activetab-left", "_uiframe-activetab-center", "uiframe-activetab-right"},
}
local topTabVisible = .825

-- Use the native tab only after its art, resize and selection helpers pass.
-- Fall back to atlas slices or a plain button with the same SetSelected contract.
function W.Tab(parent, caption, callback)
    local canSlice = true
    for _, atlases in ipairs(tabSlices) do
        for _, atlas in ipairs(atlases) do
            if not W.HasAtlas(atlas) then canSlice = false end
        end
    end
    if canSlice and PanelTemplates_TabResize and PanelTemplates_SelectTab and PanelTemplates_DeselectTab then
        local tab = W.TryTemplate("Button", parent, "PanelTopTabButtonTemplate", "KongConfigTab" .. caption)
        if tab then
            if tab.Text and tab.isTopTab and tab.Left and tab.Middle and tab.Right
                and tab.LeftActive and tab.MiddleActive and tab.RightActive
                and (not tab.Left.GetAtlas or tab.Left:GetAtlas() == tabSlices[1][1]) then
                tab:SetText(caption)
                if pcall(PanelTemplates_TabResize, tab, 20, nil, 70)
                    and pcall(PanelTemplates_SelectTab, tab) and pcall(PanelTemplates_DeselectTab, tab) then
                    for _, piece in ipairs(tab.TabTextures or {}) do
                        piece:SetTexCoord(0, 1, 1, 1 - topTabVisible)
                        piece:SetHeight(piece:GetHeight() * topTabVisible / .75)
                    end
                    function tab:SetSelected(selected)
                        if selected then PanelTemplates_SelectTab(self) else PanelTemplates_DeselectTab(self) end
                        self.captionOffset = selected and -1 or -5
                        self.Text:SetPoint("CENTER", self, "CENTER", 0, self.captionOffset)
                    end
                    tab:SetScript("OnClick", callback)
                    tab.tabOverhang = 8
                    return tab
                end
            end
            tab:Hide()
        end
    end

    if canSlice then
        local button = W.Frame("Button", parent)
        local function Slices(atlases, leftOffset, rightOffset, layer)
            local left = button:CreateTexture(nil, layer)
            left:SetPoint("BOTTOMLEFT", leftOffset, 0)
            local right = button:CreateTexture(nil, layer)
            right:SetPoint("BOTTOMRIGHT", rightOffset, 0)
            local middle = button:CreateTexture(nil, layer)
            middle:SetPoint("BOTTOMLEFT", left, "BOTTOMRIGHT")
            middle:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")
            local pieces = {left, middle, right}
            for index, piece in ipairs(pieces) do
                piece:SetAtlas(atlases[index], true)
                piece:SetTexCoord(0, 1, 1, 1 - topTabVisible)
                piece:SetHeight(piece:GetHeight() * topTabVisible)
            end
            return pieces
        end
        local idle = Slices(tabSlices[1], -3, 7, "BACKGROUND")
        local active = Slices(tabSlices[2], -1, 8, "BACKGROUND")
        local highlight = Slices(tabSlices[1], -3, 7, "HIGHLIGHT")
        for _, piece in ipairs(highlight) do piece:SetBlendMode("ADD"); piece:SetAlpha(.4) end
        local label = W.Label(button, caption, 12)
        button:SetSize(math.max(70, math.ceil(label:GetStringWidth()) + 22), 32)
        button.tabOverhang = 8
        button:SetScript("OnClick", callback)
        function button:SetSelected(selected)
            for _, piece in ipairs(idle) do piece:SetShown(not selected) end
            for _, piece in ipairs(active) do piece:SetShown(selected) end
            for _, piece in ipairs(highlight) do piece:SetShown(not selected) end
            self.captionOffset = selected and -1 or -5
            label:SetPoint("CENTER", self, "CENTER", 0, self.captionOffset)
        end
        button:SetSelected(false)
        return button
    end

    local button = W.Button(parent, caption, 90, callback, nil, nil, 32)
    button:SetWidth(math.max(70, math.ceil(button.label:GetStringWidth()) + 22))
    local line = button:CreateTexture(nil, "OVERLAY")
    line:SetPoint("TOPLEFT", 1, -1); line:SetPoint("TOPRIGHT", -1, -1)
    line:SetHeight(2); line:SetColorTexture(unpack(colors.accent))
    function button:SetSelected(selected)
        line:SetShown(selected)
        W.Selected(self, selected)
    end
    return button
end

function W.RuleArrow(button)
    local expanded, active
    local paint
    if W.HasAtlas("common-icon-forwardarrow") then
        local arrow = button:CreateTexture(nil, "OVERLAY")
        arrow:SetAtlas("common-icon-forwardarrow")
        arrow:SetSize(13, 13)
        arrow:SetPoint("CENTER")
        paint = function(open, lit)
            arrow:SetRotation(open and -math.pi / 2 or 0)
            arrow:SetDesaturated(not lit)
            arrow:SetVertexColor(unpack(lit and colors.untinted or colors.muted))
        end
    else
        local lines = {}
        for i = 1, 2 do
            local line = button:CreateLine(nil, "ARTWORK")
            line:SetThickness(2)
            lines[i] = line
        end
        paint = function(open, lit)
            for i, line in ipairs(lines) do
                local side = i == 1 and -4 or 4
                line:SetStartPoint("CENTER", button, open and side or -2, open and 2 or side)
                line:SetEndPoint("CENTER", button, open and 0 or 2, open and -2 or 0)
                line:SetColorTexture(unpack(lit and colors.accent or colors.muted))
            end
        end
    end
    return function(open, hover)
        local lit = open or hover
        if expanded == open and active == lit then return end
        expanded, active = open, lit
        paint(open, lit)
    end
end

-- A submenu opens sideways. Share the rule glyph and hover tint, but
-- leave the direction fixed even when the child menu is visible.
function W.SubmenuArrow(button, owner)
    local paint = W.RuleArrow(button)
    owner = owner or button
    local function Reset() paint(false, false) end
    owner:HookScript("OnEnter", function() paint(false, owner:IsEnabled()) end)
    owner:HookScript("OnLeave", Reset)
    owner:HookScript("OnHide", Reset)
    Reset()
end

-- Each clip exposes one side of the full plate. Only the buttons receive clicks.
function W.ChangeActions(parent, revert, apply)
    local left, right, height = 38, 104, style.actionHeight
    local group = W.Frame("Frame", parent)
    group:SetSize(left + right, height)
    local margin = style.actionOverhang
    local function Segment(first, text, callback, help)
        local clip = W.Frame("Frame", group)
        clip:SetClipsChildren(true)
        clip:SetPoint("TOPLEFT", group, "TOPLEFT", first and -margin or left, margin)
        clip:SetPoint("BOTTOMRIGHT", group, "BOTTOMRIGHT", first and -right or margin, -margin)
        local button = W.Button(clip, text, first and left or right, callback, help, "action", height, group)
        local side = first and "LEFT" or "RIGHT"
        button:SetPoint(side, group, side)
        button.disabledAlpha = .5
        return button
    end
    local undo = Segment(true, "", revert, "Revert Changes\n\nDiscard all pending changes in this profile.")
    local save = Segment(false, "Apply", apply, "Apply Changes\n\nSave all pending changes in this profile.")
    local icon = undo:CreateTexture(nil, "ARTWORK")
    icon:SetAtlas("common-icon-undo", false)
    icon:SetSize(18, 18)
    icon:SetPoint("CENTER", left * .05, 0)
    undo:HookScript("OnDisable", function() icon:SetDesaturated(true) end)
    undo:HookScript("OnEnable", function() icon:SetDesaturated(false) end)
    local divider = save:CreateTexture(nil, "OVERLAY")
    divider:SetPoint("TOPLEFT", 0, -7)
    divider:SetPoint("BOTTOMLEFT", 0, 6)
    divider:SetWidth(1)
    divider:SetColorTexture(1, 1, 1, .15)
    return group, undo, save
end

-- Apply drives the feedback state, but the rim spans both segments outside the clips.
function W.PrimaryFeedback(button, surface)
    local face = W.Frame("Frame", surface)
    face:SetFrameLevel(button:GetFrameLevel() + 1)
    local rim = W.Frame("Frame", face)
    rim:SetFrameLevel(face:GetFrameLevel())
    rim:SetAllPoints(face)
    rim:SetAlpha(.8)
    local paintRim
    if rim.CreateLine then
        local lines = {}
        local cut = button.artOverhang and 4 or 0
        local points = {
            {"TOPLEFT", 0, -cut}, {"TOPLEFT", cut, 0},
            {"TOPRIGHT", -cut, 0}, {"TOPRIGHT", 0, -cut},
            {"BOTTOMRIGHT", 0, cut}, {"BOTTOMRIGHT", -cut, 0},
            {"BOTTOMLEFT", cut, 0}, {"BOTTOMLEFT", 0, cut},
        }
        for index, a in ipairs(points) do
            if cut > 0 or index % 2 == 0 then
                local b = points[index % #points + 1]
                local line = rim:CreateLine(nil, "ARTWORK")
                line:SetStartPoint(a[1], rim, a[2], a[3])
                line:SetEndPoint(b[1], rim, b[2], b[3])
                line:SetThickness(1.15)
                lines[#lines + 1] = line
            end
        end
        paintRim = function(color)
            for _, line in ipairs(lines) do line:SetColorTexture(unpack(color)) end
        end
    else
        local paint = W.Backdrop(rim, colors.transparent, colors.accent)
        paintRim = function(color) paint(colors.transparent, color) end
    end
    paintRim(colors.accent)

    local animation, warning
    if rim.CreateAnimationGroup then
        local function Fade(group, from, to, seconds)
            local fade = group:CreateAnimation("Alpha")
            fade:SetFromAlpha(from)
            fade:SetToAlpha(to)
            fade:SetDuration(seconds)
            fade:SetSmoothing("IN_OUT")
            return fade
        end

        animation = rim:CreateAnimationGroup()
        animation:SetLooping("BOUNCE")
        Fade(animation, .36, .86, 1.35)
        warning = rim:CreateAnimationGroup()
        for order = 1, 4 do
            local rising = order % 2 == 1
            Fade(warning, rising and .36 or 1, rising and 1 or .36, .16):SetOrder(order)
        end
    end
    local function Fit()
        local margin = button.artOverhang
        -- The atlas end caps keep their width when the center stretches.
        local x = margin and 2.25 or .75
        local y = margin and ((surface:GetHeight() + 2 * margin) * .198 - margin) or .75
        face:SetPoint("TOPLEFT", surface, "TOPLEFT", x, -y)
        face:SetPoint("BOTTOMRIGHT", surface, "BOTTOMRIGHT", -x, y)
    end
    surface:HookScript("OnSizeChanged", Fit)
    Fit()
    local wanted
    local function IsVisible()
        return wanted == true and button:IsEnabled() and button:IsVisible()
    end
    local function Update()
        local visible = IsVisible()
        face:SetShown(visible)
        if not animation then return end
        if not visible then
            warning:Stop()
            animation:Stop()
            paintRim(colors.accent)
        elseif not warning:IsPlaying() and not animation:IsPlaying() then
            animation:Play()
        end
    end
    if warning then
        warning:SetScript("OnFinished", function()
            paintRim(colors.accent)
            if IsVisible() then animation:Play() end
        end)
    end
    for _, event in ipairs({"OnEnable", "OnDisable", "OnShow", "OnHide"}) do button:HookScript(event, Update) end
    Update()
    return function(show)
        wanted = show
        Update()
    end, function()
        if not warning or not IsVisible() or warning:IsPlaying() then return end
        animation:Stop()
        paintRim(colors.warning)
        warning:Play()
    end
end
