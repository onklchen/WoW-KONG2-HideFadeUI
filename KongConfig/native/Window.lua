-- Construct the configuration window and connect its controls.
local _, UI = ...
local W, L, style = UI.Controls, UI.Layout, UI.Style
local colors, d, side = style.colors, style.window, style.sidebar
local searchFooter = side.searchHeight + side.searchGap
local pickerTop = 34
local profileLeft, profileTextInset = 14, 6
local pickerFooter = d.footerOffset + style.actionGap
local pickerMinHeight = pickerTop + pickerFooter + side.inset
    + side.header + 3 * (side.row + side.rowGap)
local F = {
    inspectorWidthInsets = 2 * d.inspectorInset + style.scrollbarWidth + 2 * style.canvasInset,
}
UI.Window = F

local anchors = {
    TOPLEFT = {0, 1}, TOP = {.5, 1}, TOPRIGHT = {1, 1},
    LEFT = {0, .5}, CENTER = {.5, .5}, RIGHT = {1, .5},
    BOTTOMLEFT = {0, 0}, BOTTOM = {.5, 0}, BOTTOMRIGHT = {1, 0},
}

local function Number(value, default)
    return type(value) == "number" and value == value and math.abs(value) < math.huge and value or default
end

local function Clamp(value, min, max)
    return math.max(min, math.min(max, value))
end

local function FitPosition(window, point, relative, x, y, scale)
    local mx, my = UIParent:GetWidth(), UIParent:GetHeight()
    local wx, wy = window:GetWidth() * scale, window:GetHeight() * scale
    local a, b = anchors[point], anchors[relative]
    local marginX = math.max(0, math.min(d.screenMargin, (mx - wx) / 2))
    local marginY = math.max(0, math.min(d.screenMargin, (my - wy) / 2))
    local left, bottom = mx * b[1] + x * scale - wx * a[1], my * b[2] + y * scale - wy * a[2]
    x = x + (Clamp(left, marginX, mx - wx - marginX) - left) / scale
    y = y + (Clamp(bottom, marginY, my - wy - marginY) - bottom) / scale
    window:ClearAllPoints()
    window:SetPoint(point, UIParent, relative, x, y)
end

local function ResizeBounds(window, minWidth, minHeight, maxWidth, maxHeight)
    -- Classic's PanelResizeButton also clamps OnSizeChanged independently
    -- of the frame. Update both limits before switching layouts.
    local grip = window.grip
    if grip.SetMinWidth then grip:SetMinWidth(minWidth) end
    if grip.SetMinHeight then grip:SetMinHeight(minHeight) end
    if grip.SetMaxWidth then grip:SetMaxWidth(maxWidth) end
    if grip.SetMaxHeight then grip:SetMaxHeight(maxHeight) end
    if window.SetResizeBounds then
        window:SetResizeBounds(minWidth, minHeight, maxWidth, maxHeight)
    elseif window.SetMinResize then
        window:SetMinResize(minWidth, minHeight)
        if window.SetMaxResize then window:SetMaxResize(maxWidth, maxHeight) end
    end
end

local function LayoutTitleText(window)
    local offset = d.titleTextLift
    if PixelUtil and PixelUtil.GetPixelToUIUnitFactor then
        offset = offset * PixelUtil.GetPixelToUIUnitFactor() / window:GetEffectiveScale()
    end
    if offset == window.titleTextOffset then return end
    window.titleTextOffset = offset
    window.title:ClearAllPoints()
    window.title:SetPoint("CENTER", window.titleBar, "CENTER", 0, offset)
    local label = window.profile.label
    label:ClearAllPoints()
    label:SetPoint("LEFT", window.profile, "LEFT", profileTextInset, offset)
    label:SetPoint("RIGHT", window.profile, "RIGHT", -profileTextInset, offset)
end

-- Fit the window in UIParent space. Picker mode has its own minimum size and
-- cannot exceed the full layout's scale. Clamp the size before positioning.
function F.Fit(window, saved, initial)
    local width = math.max(1, UIParent:GetWidth() - 2 * d.screenMargin)
    local height = math.max(1, UIParent:GetHeight() - 2 * d.screenMargin)
    if window.fullLayout then
        local point, _, relative, x, y = window:GetPoint()
        if saved and anchors[saved.point] and anchors[saved.relativePoint] then
            point, relative = saved.point, saved.relativePoint
            x, y = Number(saved.x, 0), Number(saved.y, 0)
        end
        local pickerWidth = window.sideMinimum + d.pickerLeft + d.pickerRight
        local scale = math.min(window.fullLayout.scale, width / pickerWidth, height / pickerMinHeight)
        local maxHeight = math.max(pickerMinHeight, math.min(d.maxHeight, math.floor(height / scale)))
        local maxWidth = math.max(pickerWidth, math.min(d.maxWidth, math.floor(width / scale)))
        window.pickerMaxHeight, window.pickerMaxWidth = maxHeight, maxWidth
        window:SetScale(scale)
        LayoutTitleText(window)
        ResizeBounds(window, pickerWidth, pickerMinHeight, maxWidth, maxHeight)
        window:SetSize(Clamp(Number(saved and saved.width, window:GetWidth()), pickerWidth, maxWidth),
            Clamp(Number(saved and saved.height, window:GetHeight()), pickerMinHeight, maxHeight))
        FitPosition(window, point or "TOPLEFT", relative or "TOPLEFT", x or 0, y or 0, scale)
        return
    end
    local scale = math.min(1, width / window.minWidth, height / window.minHeight)
    local maxWidth = math.max(window.minWidth, math.min(d.maxWidth, math.floor(width / scale)))
    local maxHeight = math.max(window.minHeight, math.min(d.maxHeight, math.floor(height / scale)))
    window:SetScale(scale)
    LayoutTitleText(window)
    ResizeBounds(window, window.minWidth, window.minHeight, maxWidth, maxHeight)
    local point, _, relative, x, y = window:GetPoint(1)
    local w, h = window:GetWidth(), window:GetHeight()
    local fallbackWidth = initial and window.initialWidth or window.minWidth
    if saved then
        point, relative, x, y = saved.point, saved.relativePoint, saved.x, saved.y
        w, h = Number(saved.width, fallbackWidth), Number(saved.height, h)
    elseif initial then
        w = fallbackWidth
    end
    window:SetSize(Clamp(w, window.minWidth, maxWidth), Clamp(h, window.minHeight, maxHeight))
    point = anchors[point] and point or "CENTER"
    relative = anchors[relative] and relative or point
    FitPosition(window, point, relative, Number(x, 0), Number(y, 0), scale)
end

local function StopPickerResize(grip)
    if not grip.pickerResizing then return end
    grip.pickerResizing = nil
    grip:SetScript("OnUpdate", nil)
end

local function StartPickerResize(grip, window)
    local startX, startY = W.CursorPosition()
    local left, top = window:GetLeft(), window:GetTop()
    if not startY or not left or not top then return end
    local scale = window:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local startWidth, startHeight = window:GetSize()
    local minWidth = window.sideMinimum + d.pickerLeft + d.pickerRight
    local maxWidth = math.max(minWidth, math.min(window.pickerMaxWidth, (UIParent:GetWidth() - d.screenMargin) / scale - left))
    local maxHeight = math.max(pickerMinHeight, math.min(window.pickerMaxHeight, top - d.screenMargin / scale))
    window:ClearAllPoints()
    window:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    grip.pickerResizing = true
    -- Keep the top-left corner fixed while dragging.
    grip:SetScript("OnUpdate", function(self)
        if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then StopPickerResize(self); return end
        local x, y = W.CursorPosition()
        if y then
            local height = Clamp(startHeight + (startY - y) / scale, pickerMinHeight, maxHeight)
            local width = Clamp(startWidth + (x - startX) / scale, minWidth, maxWidth)
            if width ~= window:GetWidth() or height ~= window:GetHeight() then window:SetSize(width, height) end
        end
    end)
end

local function AddGrip(window)
    local grip = W.TryTemplate("Button", window, "PanelResizeButtonTemplate")
    if grip and type(grip.Init) == "function" then
        grip:Init(window, window.minWidth, window.minHeight, d.maxWidth, d.maxHeight)
    else
        if grip then grip:Hide() end
        grip = W.Frame("Button", window)
        grip:SetSize(16, 16)
        grip:SetNormalTexture("Interface/ChatFrame/UI-ChatIM-SizeGrabber-Up")
        grip:SetHighlightTexture("Interface/ChatFrame/UI-ChatIM-SizeGrabber-Highlight")
        grip:SetPushedTexture("Interface/ChatFrame/UI-ChatIM-SizeGrabber-Down")
        grip:SetScript("OnMouseDown", function(_, button)
            if button == "LeftButton" then window:StartSizing("BOTTOMRIGHT") end
        end)
        grip:SetScript("OnMouseUp", function() window:StopMovingOrSizing() end)
    end
    grip:SetPoint("BOTTOMRIGHT", -6, 6)
    grip:SetFrameLevel(window:GetFrameLevel() + 5)
    grip:EnableMouse(true)
    local resize, release = grip:GetScript("OnMouseDown"), grip:GetScript("OnMouseUp")
    grip:SetScript("OnMouseDown", function(self, button)
        window.resizing = button == "LeftButton"
        if window.fullLayout then
            if button == "LeftButton" then StartPickerResize(self, window) end
        elseif resize then
            resize(self, button)
        end
    end)
    grip:SetScript("OnMouseUp", function(self, button)
        window.resizing = nil
        if window.fullLayout then StopPickerResize(self)
        elseif release then release(self, button) end
    end)
    grip:HookScript("OnHide", function(self)
        StopPickerResize(self)
        window.resizing = nil
        window:StopMovingOrSizing()
        self.isActive = false
    end)
    W.Tooltip(grip, "Drag to resize")
    window.grip = grip
end

local function LayoutFrameList(window)
    local sidebar = window.sidebar
    local filterHeight = window.clearFilter:IsShown() and window.clearFilter:GetHeight() + side.rowGap or 0
    L.Place(window.frameList, 0, side.inset)
    window.frameList:SetSize(sidebar:GetWidth(), math.max(1, sidebar:GetHeight() - side.inset - searchFooter - filterHeight))
    L.ClampScroll(window.frameList)
end

local function UpdateClearFilter(window)
    local search, clear = window.search, window.clearFilter
    local shown = window:IsShown() and search:IsShown() and not window.fullLayout
        and not window.searchFocused and search:GetText() ~= ""
    if clear:IsShown() == shown then return end
    clear:SetShown(shown)
    if not window.fullLayout and window:IsShown() then LayoutFrameList(window) end
end

local function Sidebar(window)
    local sidebar = W.Frame("Frame", window)
    window.sidebar = sidebar
    local list = W.Scroll(sidebar, true)
    window.frameList = list
    window.defaultVisibility = UI.Sidebar.Tile(list.content, side.row, function() UI.Sidebar.Choose(UI.SelectDefaults) end,
        "Visibility and fade defaults for the active profile", true)
    window.defaultVisibility.label:SetText("Default Visibility")
    window.listEmpty = W.Label(list.content, "", 11, colors.muted)
    window.listEmpty:SetPoint("TOPLEFT", 10, -6)
    window.listEmpty:SetWordWrap(true)
    list.content:HookScript("OnSizeChanged", function(_, width)
        window.listEmpty:SetWidth(math.max(1, width - 18))
        if window.listWidth ~= width then
            window.listWidth = width
            UI.Sidebar.LayoutLabels(width)
        end
    end)
    local tools = W.Frame("Frame", window)
    window.searchTools = tools
    tools:SetHeight(side.searchHeight)
    tools:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMLEFT")
    window.presets = W.PresetDropdown(tools, "Add Preset", 100, UI.Presets.Open,
        "Add a frame with suggested rules. Review the settings before you click Apply.", side.searchHeight)
    window.presets:SetPoint("BOTTOMLEFT", 0, 0)
    window.search = UI.FrameSearch.Build(tools)
    window.search:SetPoint("BOTTOMLEFT", window.presets, "BOTTOMRIGHT", side.inset, 0)
    window.search:SetPoint("BOTTOMRIGHT", tools, "BOTTOMRIGHT", 0, 0)
    W.Tooltip(window.search, "Find suggested frames or search visible and hidden frames. Enter an exact name or path to add it.")
    local divider = sidebar:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(unpack(colors.border))
    divider:SetPoint("BOTTOMLEFT", 0, searchFooter)
    divider:SetPoint("BOTTOMRIGHT", 0, searchFooter)
    divider:SetHeight(1)
    window.searchDivider = divider
    local clear = W.Button(sidebar, "Clear Filter", 88, function()
        window.search:SetText("")
    end, "Clear the search text and show all configured frames and groups.", "link", side.header)
    clear:SetPoint("BOTTOMLEFT", 0, searchFooter + side.rowGap)
    clear:SetFrameLevel(window.search:GetFrameLevel() + 1)
    clear:Hide()
    window.clearFilter = clear
    window.search:HookScript("OnTextChanged", function() UpdateClearFilter(window) end)
    window.search:HookScript("OnEditFocusGained", function()
        window.searchFocused = true
        window.presets:SearchFocus(true)
        UpdateClearFilter(window)
    end)
    local function EndSearchFocus()
        window.searchFocused = nil
        window.presets:SearchFocus(false)
        UpdateClearFilter(window)
    end
    -- Browsing can briefly blur the edit box. Keep the preset width and
    -- filter layout until both the edit and its results lose ownership.
    local search = UI.FrameSearch
    window.search:HookScript("OnEditFocusLost", function()
        if search.input == window.search and search.results:IsShown() then return end
        EndSearchFocus()
    end)
    search.results:HookScript("OnHide", function()
        if search.input == window.search and not window.search:HasFocus() then EndSearchFocus() end
    end)
    window.search:HookScript("OnHide", EndSearchFocus)
end

local function Inspector(window)
    local inspector = W.Frame("Frame", window)
    window.inspector = inspector
    inspector.header = W.Frame("Frame", inspector)
    inspector.header:SetPoint("TOPLEFT")
    inspector.header:SetPoint("TOPRIGHT")
    inspector.header:SetHeight(50)
    window.management = W.Check(inspector.header, "Enable Frame", true, UI.SetManagement,
        "Manage this frame with Kong. Apply saves. Disabling management restores the unmanaged frame.")
    window.management:SetPoint("TOPLEFT", 5, -26)
    function window.management:TooltipText()
        local entry = UI.selected
        return entry and UI.Compatibility.FrameHelp(entry.region, entry.index, self.help) or self.help
    end
    window.heading = W.Label(inspector.header, "", 18)
    window.heading:SetHeight(24)
    window.heading:SetWordWrap(false)
    window.heading:SetJustifyV("MIDDLE")
    window.path = W.Label(inspector.header, "", nil, colors.muted)
    window.path:SetHeight(16)
    window.path:SetJustifyV("MIDDLE")
    window.path:SetWordWrap(false)

    local inset = W.Frame("Frame", inspector)
    inspector.inset = inset
    W.Backdrop(inset, colors.secondary)
    window.tabs, window.tabOrder = {}, {"Members", "Behavior", "Visibility", "Conditions"}
    local previous
    for _, name in ipairs(window.tabOrder) do
        local tab = W.Tab(inset, name, function() UI.SetTab(name) end)
        tab:SetFrameLevel(inset:GetFrameLevel() + 3)
        if previous then tab:SetPoint("BOTTOMLEFT", previous, "BOTTOMRIGHT", style.tabGap, 0)
        else tab:SetPoint("BOTTOMLEFT", inset, "TOPLEFT", 0, 0) end
        previous, window.tabs[name] = tab, tab
    end
    window.details = W.Gear(inspector, UI.SettingsMenu,
        "Settings\nApply a preset or copy settings.")
    window.details:SetFrameLevel(inset:GetFrameLevel() + 3)
    window.detail = W.Scroll(inset, false, true)
    window.detail:HookScript("OnVerticalScroll", function()
        local menu = W.menu
        if menu and menu.keepAnchor and menu.keepAnchor.PaintMenuState then menu:Hide() end
    end)
    window.noticeBox = W.Label(window.detail.content, "", 12, colors.muted)
    window.noticeBox:SetWordWrap(true)
end

local function Footer(window)
    local footer = W.Frame("Frame", window)
    window.footer = footer
    window.pick = W.Check(footer, "Activate Frame Picker", false, UI.SetPickerActive, "")
    if window.pick.SetMotionScriptsWhileDisabled then window.pick:SetMotionScriptsWhileDisabled(true) end
    window.changeActions, window.revert, window.apply = W.ChangeActions(footer, UI.Revert, UI.Apply)
    window.statusBox = W.Frame("Frame", footer)
    window.statusBox:SetHeight(16)
    window.statusBox:EnableMouse(true)
    W.Tooltip(window.statusBox, "")
    window.status = W.Label(window.statusBox, "", 11, colors.muted)
    window.status:SetAllPoints()
    window.status:SetJustifyH("RIGHT")
    window.status:SetWordWrap(false)
    window.feedback, window.warnApply = W.PrimaryFeedback(window.apply, window.changeActions)
    window.apply:Disable()
    window.revert:Disable()
end

local function PlaceCompactSwitch(window, left, width, height)
    local toggle = window.pick
    toggle:Measure(width)
    L.Place(toggle, left,
        height - d.footerOffset + (style.actionHeight - toggle:GetHeight()) / 2)
end

local function Layout(window)
    if window.fullLayout then
        local w, h = window:GetSize()
        local sidebarWidth, insideHeight = w - d.pickerLeft - d.pickerRight, h - pickerTop - pickerFooter
        L.Place(window.sidebar, d.pickerLeft, pickerTop)
        window.sidebar:SetSize(sidebarWidth, insideHeight)
        L.Place(window.frameList, 0, side.inset)
        window.frameList:SetSize(sidebarWidth, insideHeight - side.inset)
        PlaceCompactSwitch(window, d.pickerLeft, sidebarWidth, h)
        L.ClampScroll(window.frameList)
        return
    end
    local w, h = math.max(window.minWidth, window:GetWidth()), math.max(window.minHeight, window:GetHeight())
    if window.profile.profileName then F.UpdateProfile(window, window.profile.profileName) end
    if w == window.lastWidth and h == window.lastHeight then return end
    window.lastWidth, window.lastHeight = w, h
    local sidebarWidth = window.sideMinimum + math.max(0, w - window.sidebarGrowthWidth) * .265
    local inspectorX = d.margin + sidebarWidth + d.gap
    local insideWidth = w - inspectorX - d.margin
    local sidebarHeight = h - d.top - d.footerOffset
    local insideHeight = sidebarHeight - searchFooter
    local sidebar = window.sidebar
    L.Place(sidebar, d.margin, d.top)
    sidebar:SetSize(sidebarWidth, sidebarHeight)
    LayoutFrameList(window)

    local inspector = window.inspector
    L.Place(inspector, inspectorX, d.top)
    inspector:SetSize(insideWidth, insideHeight)
    L.Place(inspector.inset, 0, d.header)
    inspector.inset:SetSize(insideWidth, insideHeight - d.header)
    L.Place(window.detail, d.inspectorInset, d.inspectorInset)
    window.detail:SetSize(insideWidth - 2 * d.inspectorInset - style.scrollbarWidth,
        insideHeight - d.header - 2 * d.inspectorInset)

    window.footer:SetAllPoints(window)
    local rowBottom = d.top + sidebarHeight
    local actions = window.changeActions
    L.Place(actions, w - d.margin - actions:GetWidth(), rowBottom - (side.searchHeight + actions:GetHeight()) / 2)
    local center = rowBottom + side.searchGap + window.pick:GetHeight() / 2
    L.Place(window.pick, d.margin, center - window.pick:GetHeight() / 2)
    local statusX = math.max(inspectorX, d.margin + window.pickerSpace)
    L.Place(window.statusBox, statusX, center - window.statusBox:GetHeight() / 2, w - d.margin - statusX)
    F.SizeHeading(window)
    UI.LayoutInspector()
end

function F.Geometry(window)
    local point, _, relativePoint, x, y = window:GetPoint()
    return {point = point, relativePoint = relativePoint, x = x, y = y,
        width = window:GetWidth(), height = window:GetHeight()}
end

local function UpdateSizeButton(window)
    local button = window.sizeButton
    local compact = window.fullLayout ~= nil
    local atlas = compact and "uitools-icon-external-window" or "uitools-icon-collapse-window"
    local present = W.HasAtlas(atlas)
    button.icon:SetShown(present)
    button.fallback:SetShown(not present)
    if present then button.icon:SetAtlas(atlas, false)
    else button.fallback:SetText(compact and "+" or "-") end
    button.help = compact and "Expand window" or "Collapse window"
end

function F.SetCompact(window, compact)
    if compact == (window.fullLayout ~= nil) then return end
    StopPickerResize(window.grip)
    window:StopMovingOrSizing()
    window.grip.isActive, window.resizing, window.moving = false, nil, nil
    local saved = window.fullLayout
    if compact then
        saved = F.Geometry(window)
        saved.scale, saved.scroll = window:GetScale(), window.frameList:GetVerticalScroll()
        saved.detailScroll = window.detail:GetVerticalScroll()
        saved.selection, saved.group = UI.selected, UI.MouseoverGroups.selected
        window.fullLayout = saved
        local left, top = window:GetLeft(), window:GetTop()
        window:ClearAllPoints()
        window:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left or 0, top or (UIParent:GetHeight() / saved.scale))
        F.Fit(window, window.compactGeometry or {
            width = window.sideMinimum + d.pickerLeft + d.pickerRight, height = math.min(saved.height, 430)})
    else
        window.compactGeometry = F.Geometry(window)
        window.fullLayout = nil
        window.lastWidth, window.lastHeight = nil, nil
        F.Fit(window, saved)
    end
    for _, control in ipairs({window.inspector, window.profile, window.changeActions,
        window.statusBox, window.searchTools, window.presets, window.search, window.searchDivider}) do
        control:SetShown(not compact)
    end
    UpdateClearFilter(window)
    UpdateSizeButton(window)
    Layout(window)
    return saved
end

function F.SizeHeading(window)
    L.Place(window.heading, 5, 0, window.inspector:GetWidth() - 10)
    local pathX = window.management:IsShown() and 11 + window.management:Measure() or 5
    window.path:ClearAllPoints()
    window.path:SetPoint("LEFT", window.inspector.header, "TOPLEFT", pathX, -37)
    window.path:SetPoint("RIGHT", window.inspector.header, "TOPRIGHT", -5, -37)
    local tab = window.tabs[UI.tab] or window.tabs.Visibility
    window.details:ClearAllPoints()
    window.details:SetPoint("RIGHT", window.inspector.inset, "TOPRIGHT", -(window.details.artOverhang or 0),
        tab:GetHeight() / 2 + (tab.captionOffset or 0))
end
-- A nil group flag selects a frame or defaults. A disabled group keeps the other tabs visible but locked.
function F.UpdateHeading(window, title, path, pathColor, tabs, frameActions, groupEnabled, fixedMap, removing)
    window.heading:SetText(title)
    window.path:SetText(path or "")
    window.path:SetTextColor(unpack(pathColor or colors.muted))
    window.management:SetShown(frameActions or not not removing)
    window.management:SetEnabled(not removing)
    if removing then window.management:SetChecked(false) end
    window.details.help = groupEnabled ~= nil and "Settings\nRename or delete this group." or "Settings\nApply a preset or copy settings."
    window.details:SetShown(frameActions or groupEnabled ~= nil)
    local previous
    for _, name in ipairs(window.tabOrder) do
        local tab = window.tabs[name]
        local visible = tabs and (name == "Members" and groupEnabled ~= nil
            or name ~= "Members" and (frameActions or groupEnabled ~= nil or name == "Visibility"))
        tab:SetShown(visible == true)
        if visible then
            tab:ClearAllPoints()
            if previous then tab:SetPoint("BOTTOMLEFT", previous, "BOTTOMRIGHT", style.tabGap, 0)
            else tab:SetPoint("BOTTOMLEFT", window.inspector.inset, "TOPLEFT", 0, 0) end
            local locked = UI.TabLocked(name) or fixedMap and name == "Conditions"
            local selected = name == ((frameActions or groupEnabled ~= nil) and UI.tab or "Visibility")
            tab:SetEnabled(true)
            tab:SetSelected(selected)
            tab:SetAlpha(locked and .45 or 1)
            if locked then tab:SetEnabled(false) end
            previous = tab
        end
    end
    F.SizeHeading(window)
end

local profileWidth = 215

function F.UpdateProfile(window, profileName)
    local button = window.profile
    local titleMeasure = window.title.GetUnboundedStringWidth or window.title.GetStringWidth
    local available = (window:GetWidth() - titleMeasure(window.title)) / 2 - profileLeft - style.actionGap
    local limit = math.max(1, math.min(profileWidth, math.floor(available)))
    if button.profileName == profileName and button.profileLimit == limit then return end
    button.profileName, button.profileLimit = profileName, limit
    local label = button.label
    local measure = label.GetUnboundedStringWidth or label.GetStringWidth
    button:SetWidth(limit)
    local short = profileName
    local title = "Profile: " .. profileName:gsub("|", "||")
    button:SetCaption(title)
    while #short > 0 and measure(label) > limit - 2 * profileTextInset do
        local start = #short
        while start > 1 and short:byte(start) >= 128 and short:byte(start) < 192 do start = start - 1 end
        short = short:sub(1, start - 1)
        button:SetCaption("Profile: " .. short:gsub("|", "||") .. "...")
    end
    button:SetWidth(math.min(limit, math.ceil(measure(label)) + 2 * profileTextInset))
    button.help = title
end

local function TitleControls(window)
    local button = W.Frame("Button", window)
    window.sizeButton = button
    button:SetSize(23, 23)
    button:SetPoint("RIGHT", window.close, "LEFT", -2, 0)
    button:SetFrameLevel(window:GetFrameLevel() + 4)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetSize(17, 17)
    button.icon:SetPoint("CENTER")
    button.icon:SetVertexColor(unpack(colors.accent))
    button.fallback = W.Label(button, "", 17, colors.accent)
    button.fallback:SetPoint("CENTER")
    button:SetScript("OnClick", UI.ToggleCompact)
    button:SetScript("OnEnter", function() button:SetAlpha(1) end)
    button:SetScript("OnLeave", function() button:SetAlpha(.85) end)
    button:SetAlpha(.85)
    W.Tooltip(button, "")
    UpdateSizeButton(window)
    window.titleBar:HookScript("OnDragStart", function() window.moving = true end)
    window.titleBar:HookScript("OnDragStop", function() window.moving = nil end)
    window.profile = W.Dropdown(window.titleBar, profileWidth, UI.ProfileMenu, "", nil, "textLink")
    window.profile:SetPoint("LEFT", window, "TOPLEFT", profileLeft, -14)
    window.profile.label:SetJustifyH("LEFT")
    window.profile.label:SetFont(style.font, 11, "")
end

local function FitWidths(window)
    local pickWidth = window.pick:Measure() + 14
    local presetSpace = window.presets:GetWidth() + side.inset
    local searchWidth = window.search.searchMinimumWidth + presetSpace
    window.searchTools:SetWidth(searchWidth)
    window.pickerSpace = pickWidth
    local compactWidth = (window.search.shortMinimumWidth or window.search.searchMinimumWidth) + presetSpace
    window.sideMinimum = math.ceil(.80 * math.max(pickWidth, compactWidth))
    local tabWidth = (#window.tabOrder - 1) * style.tabGap + style.gearSize + 12
    for _, name in ipairs(window.tabOrder) do
        local tab = window.tabs[name]
        tabWidth = tabWidth + tab:GetWidth() + (tab.tabOverhang or 0)
    end
    local footerWidth = window.changeActions:GetWidth() + 16
    local chrome = F.inspectorWidthInsets
    local preferred = UI.Rules.PreferredWidth(window.detail.content) + chrome + style.reflowBuffer
    local fadeWidth = W.RangeMinimumWidth(false) + 2 * (style.sectionInset + style.rules.border)
    local inspector = math.max(preferred * d.inspectorMinimumRatio, fadeWidth + chrome, tabWidth, footerWidth)
    local margins = 2 * d.margin + d.gap
    window.minWidth = math.ceil(margins + math.max(window.sideMinimum + inspector, searchWidth + footerWidth))
    window.sidebarGrowthWidth = window.sideMinimum + margins + UI.InspectorTwoColumnWidth()
    window.initialWidth = math.max(window.minWidth, math.ceil(window.sidebarGrowthWidth) - 1)
end

function F.Create(saved)
    local window = W.SettingsWindow("KongConfig", UIParent, "Kong", d.width, d.height)
    UI.window, window.frame = window, window
    window.compactGeometry = type(saved) == "table" and type(saved.compact) == "table" and saved.compact or nil
    TitleControls(window)

    Sidebar(window)
    Inspector(window)
    Footer(window)
    FitWidths(window)
    local listHeight = side.inset + window.defaultVisibility:GetHeight() + 6
        + side.header + 3 * (side.row + side.rowGap) + searchFooter + 5
    window.minHeight = d.top + d.footerOffset + math.max(listHeight, d.header + 2 * d.inspectorInset + 90 + searchFooter)
    window:SetResizable(true)
    window:SetScript("OnSizeChanged", Layout)
    AddGrip(window)
    F.Fit(window, type(saved) == "table" and saved or nil, true)
    Layout(window)
    window:SetScript("OnShow", function(self)
        UpdateClearFilter(self)
        UI.WindowShown(self)
    end)
    window:SetScript("OnHide", UI.WindowHidden)
    window:SetScript("OnEvent", UI.WindowEvent)
    return window
end
