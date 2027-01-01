-- Build reusable controls for configuration panels and dialogs.
local _, UI = ...
local W = {}
UI.Controls = W
local style = UI.Style
local colors, labels = style.colors, style.labels
local IsSecretValue = UI.Model.lib.IsSecretValue
W.colors = colors

local function ReadCursor()
    local x, y = GetCursorPosition()
    return x, y, UIParent:GetEffectiveScale()
end

local function PublicFinite(value)
    return not IsSecretValue(value) and type(value) == "number" and value > -math.huge and value < math.huge
end

function W.CursorPosition()
    local ok, x, y, scale = pcall(ReadCursor)
    if not ok or not PublicFinite(x) or not PublicFinite(y) or not PublicFinite(scale) or scale <= 0 then return end
    x, y = x / scale, y / scale
    if PublicFinite(x) and PublicFinite(y) then return x, y end
end

function W.TryTemplate(kind, parent, name, instanceName)
    local ok, frame = pcall(CreateFrame, kind, instanceName, parent, name)
    if ok and frame then
        frame.kongConfigOwned = true
        return frame
    end
end

function W.HasAtlas(name)
    return C_Texture and type(C_Texture.GetAtlasInfo) == "function" and C_Texture.GetAtlasInfo(name) ~= nil
end

function W.Backdrop(frame, color, borderColor)
    local fill = frame:CreateTexture(nil, "BACKGROUND", nil, -2)
    fill:SetAllPoints(frame)
    local edges = {}
    if borderColor ~= false then
        for _, side in ipairs({"TOP", "BOTTOM", "LEFT", "RIGHT"}) do
            local edge = frame:CreateTexture(nil, "BORDER")
            if side == "TOP" or side == "BOTTOM" then
                edge:SetPoint(side .. "LEFT")
                edge:SetPoint(side .. "RIGHT")
                edge:SetHeight(1)
            else
                edge:SetPoint("TOP" .. side)
                edge:SetPoint("BOTTOM" .. side)
                edge:SetWidth(1)
            end
            edges[#edges + 1] = edge
        end
    end
    local function Paint(background, stroke)
        fill:SetColorTexture(unpack(background))
        for _, edge in ipairs(edges) do edge:SetColorTexture(unpack(stroke or colors.border)) end
    end
    Paint(color or colors.panel, type(borderColor) == "table" and borderColor or nil)
    return Paint
end

-- Keep Blizzard's full atlas below the opaque fill and one-unit border.
-- Black tint prevents the original trim from showing through around the edges.
function W.MenuBackdrop(frame)
    local atlas = "common-dropdown-c-bg"
    if W.HasAtlas(atlas) then
        local shadow = frame:CreateTexture(nil, "BACKGROUND", nil, -3)
        shadow:SetAtlas(atlas)
        shadow:SetVertexColor(0, 0, 0)
        -- Inset the atlas by one UI unit on each side so its trim stays under the fill.
        shadow:SetPoint("TOPLEFT", -16, 11)
        shadow:SetPoint("BOTTOMRIGHT", 16, -21)
    end
    W.Backdrop(frame, colors.menuBackground, colors.border)
end

function W.Frame(kind, parent)
    local frame = CreateFrame(kind or "Frame", nil, parent)
    frame.kongConfigOwned = true
    return frame
end

---@param parent KongRegion
---@param text? string
---@param sizeOrRole? number|string
---@param color? number[]
---@return KongRegion label
function W.Label(parent, text, sizeOrRole, color)
    local role = labels[sizeOrRole] or labels.body
    local label = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetFont(style.font, type(sizeOrRole) == "number" and sizeOrRole or role.size, "")
    label:SetText(text or "")
    label:SetTextColor(unpack(color or role.color))
    label:SetJustifyH("LEFT")
    label:SetJustifyV("TOP")
    if role.wrap ~= nil then label:SetWordWrap(role.wrap) end
    return label
end

-- Keep the line and caption in one region so both follow section visibility.
---@param parent KongRegion
---@param caption string
---@return KongRegion heading
function W.Section(parent, caption)
    local heading = W.Frame("Frame", parent)
    heading.caption = W.Label(heading, caption, "section")
    heading.caption:SetPoint("TOPLEFT")
    heading.line = heading:CreateTexture(nil, "ARTWORK")
    heading.line:SetColorTexture(unpack(colors.border))
    heading.line:SetHeight(1)
    heading.line:SetPoint("RIGHT")
    return heading
end

local tooltip

local function HelpTooltip()
    if tooltip == nil then
        tooltip = W.TryTemplate("GameTooltip", UIParent, "SharedTooltipTemplate", "KongConfigHelpTooltip")
            or W.TryTemplate("GameTooltip", UIParent, "GameTooltipTemplate", "KongConfigLegacyHelpTooltip") or false
        if tooltip then
            tooltip:SetClampedToScreen(true)
            tooltip:EnableMouse(false)
        end
    end
    return tooltip
end

function W.HideTooltip(owner)
    if tooltip and (owner == nil or tooltip:IsOwned(owner.kongHelpOwner or owner)) then tooltip:Hide() end
end

local function ShowTooltip(tip, owner, anchor, text)
    tip:SetOwner(owner, anchor)
    local lines = owner.helpLines
    if type(lines) == "function" then lines = lines(owner) end
    if lines then
        tip:ClearLines()
        for _, line in ipairs(lines) do
            local color = line.color or colors.text
            tip:AddLine(line.text, color[1], color[2], color[3], true)
        end
    else
        tip:SetText(text, colors.text[1], colors.text[2], colors.text[3], colors.text[4], true)
    end
    tip:Show()
end

function W.Tooltip(frame, text)
    frame.help = text
    if frame.tooltipInstalled then return end
    frame.tooltipInstalled = true
    frame:HookScript("OnEnter", function(self)
        local help = self.TooltipText and self:TooltipText() or self.help
        if not help or help == "" then return end
        local tip = HelpTooltip()
        if not tip then return end
        self = self.kongHelpOwner or self
        ShowTooltip(tip, self, "ANCHOR_RIGHT", help)
        if self.GetRight and self.GetEffectiveScale then
            local ok, right, width = pcall(function()
                return self:GetRight() * self:GetEffectiveScale() / UIParent:GetEffectiveScale(),
                    tip:GetWidth() * tip:GetEffectiveScale() / UIParent:GetEffectiveScale()
            end)
            if ok and not IsSecretValue(right) and not IsSecretValue(width)
                and type(right) == "number" and type(width) == "number" and right + width + 12 > UIParent:GetWidth() then
                ShowTooltip(tip, self, "ANCHOR_LEFT", help)
            end
        end
    end)
    frame:HookScript("OnLeave", W.HideTooltip)
    frame:HookScript("OnHide", W.HideTooltip)
end

---@param parent KongRegion
---@param text string
---@param width? number
---@param callback? function
---@param help? string
---@param skin? string
---@param height? number
---@param plateBounds? KongRegion
---@return KongRegion button
function W.Button(parent, text, width, callback, help, skin, height, plateBounds)
    local button = W.Frame("Button", parent)
    button:SetSize(width or 100, height or 24)
    if button.SetMotionScriptsWhileDisabled then button:SetMotionScriptsWhileDisabled(true) end
    button.label = W.Label(button, text)
    local actionAtlas = style.actionAtlas
    local native = skin == "action" and W.HasAtlas(actionAtlas)
    local padding = (width or 100) <= 32 and 2 or native and 10 or 6
    button.label:SetPoint("LEFT", padding, 0)
    button.label:SetPoint("RIGHT", -padding, 0)
    button.label:SetWordWrap(false)
    button.label:SetJustifyH("CENTER")
    button.label:SetJustifyV("MIDDLE")
    button:SetScript("OnClick", callback)
    W.Tooltip(button, help)

    local plate, paintBackground
    local nav = skin == "nav"
    local flat = nav or skin == "flat" or skin == "link"
    if native then
        local margin = style.actionOverhang
        button.artOverhang = margin
        plate = button:CreateTexture(nil, "BACKGROUND")
        local bounds = plateBounds or button
        plate:SetPoint("TOPLEFT", bounds, "TOPLEFT", -margin, margin)
        plate:SetPoint("BOTTOMRIGHT", bounds, "BOTTOMRIGHT", margin, -margin)
    elseif skin ~= "textLink" then
        paintBackground = W.Backdrop(button, colors.button, not flat)
    end
    local function Atlas(suffix)
        local name = actionAtlas .. suffix
        return W.HasAtlas(name) and name or actionAtlas
    end
    local hover, pressed, disabled
    if native then
        hover, pressed, disabled = Atlas("-hover-1"), Atlas("-pressed-1"), Atlas("-disabled")
    end
    -- Recompute button appearance from current state after hover, press or reuse.
    -- An explicit label tone wins even when the control itself is disabled.
    local function Paint()
        local enabled = button:IsEnabled()
        local tone = button.labelTone or (not enabled and colors.disabled
            or button.danger and (not button.hoverDanger or button.hovered) and colors.danger
            or skin == "textLink" and (button.hovered and colors.accentHover or colors.accent)
            or button.selected and colors.accent or skin == "link" and colors.accent or colors.text)
        button.label:SetTextColor(unpack(tone))
        button:SetAlpha(enabled and (button.dimmed and .65 or 1) or button.disabledAlpha or native and 1 or .62)
        if plate then
            plate:SetAtlas(not enabled and disabled or button.pressed and pressed or button.hovered and hover or actionAtlas, false)
            if plate.SetDesaturated then
                plate:SetDesaturated(not enabled or not button.dropdownArt and (button.pressed == true or button.hovered == true))
            end
            plate:SetVertexColor(unpack(enabled and colors.untinted or colors.disabledActionArt))
        elseif paintBackground then
            local fill = button.pressed and colors.pressed
                or button.selected and (button.hovered and colors.selectedHover or colors.selected)
                or button.hovered and colors.hover or nav and colors.sidebar or flat and colors.transparent or colors.button
            paintBackground(fill, button.selected and colors.accent or colors.border)
        end
    end
    button.Paint = Paint
    button:HookScript("OnEnable", Paint)
    button:HookScript("OnDisable", Paint)
    button:SetScript("OnMouseDown", function() button.pressed = true; Paint() end)
    button:SetScript("OnMouseUp", function() button.pressed = false; Paint() end)
    button:HookScript("OnEnter", function() button.hovered = true; Paint() end)
    button:HookScript("OnLeave", function() button.pressed, button.hovered = false, false; Paint() end)
    button:HookScript("OnHide", function() button.pressed, button.hovered = false, false; Paint() end)
    Paint()
    return button
end

function W.Action(parent, text, width, callback, help, height)
    return W.Button(parent, text, width, callback, help, "action", height or style.actionHeight)
end

function W.CloseButton(parent, size, callback, help, skin)
    local button = W.Button(parent, "x", size, callback, help, skin, size)
    button.label:ClearAllPoints()
    button.label:SetPoint("CENTER", button, "CENTER")
    return button
end

local function TrackFocus(edit)
    edit:HookScript("OnEditFocusGained", function(self)
        W.focusedEdit = self
        if UI.Picker then UI.Picker.Pause() end
    end)
    local function Release(self)
        if W.focusedEdit == self then W.focusedEdit = nil end
    end
    edit:HookScript("OnEditFocusLost", Release)
    edit:HookScript("OnHide", Release)
end

function W.Edit(parent, width, callback, background)
    local edit = W.Frame("EditBox", parent)
    edit:SetSize(width or 180, 24)
    background = background or colors.secondary
    local paint = W.Backdrop(edit, background)
    edit:SetFontObject("GameFontHighlightSmall")
    edit:SetFont(style.font, 12, "")
    edit:SetTextInsets(8, 8, 0, 0)
    edit:SetAutoFocus(false)
    edit:SetScript("OnEditFocusGained", function() paint(background, colors.accent) end)
    edit:HookScript("OnEditFocusLost", function() paint(background, colors.border) end)
    TrackFocus(edit)
    edit:SetMaxLetters(2048)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    edit:SetScript("OnEnterPressed", function(self)
        if callback then callback(self:GetText(), self) end
        self:ClearFocus()
    end)
    return edit
end

local trackTexture = "Interface/AddOns/KongConfig/media/ToggleTrack.tga"

-- Each cap takes one quarter of the source and has an explicit UI width.
local function CapsuleLayer(frame, height, inset, layer, endAtThumb)
    local left = frame:CreateTexture(nil, "BACKGROUND", nil, layer)
    local middle = frame:CreateTexture(nil, "BACKGROUND", nil, layer)
    local right = frame:CreateTexture(nil, "BACKGROUND", nil, layer)
    local pieces = {left, middle, right}
    for _, piece in ipairs(pieces) do
        piece:SetTexture(trackTexture)
        if piece.SetSnapToPixelGrid then piece:SetSnapToPixelGrid(false) end
        if piece.SetTexelSnappingBias then piece:SetTexelSnappingBias(0) end
        piece:SetHeight(height)
    end
    left:SetTexCoord(0, .25, 0, 1)
    middle:SetTexCoord(.25, .75, 0, 1)
    right:SetTexCoord(.75, 1, 0, 1)
    left:SetWidth(height / 2)
    right:SetWidth(height / 2)
    left:SetPoint("LEFT", frame, "LEFT", inset, 0)
    if endAtThumb then right:SetPoint("RIGHT", endAtThumb, "CENTER")
    else right:SetPoint("RIGHT", frame, "RIGHT", -inset, 0) end
    middle:SetPoint("LEFT", left, "RIGHT")
    middle:SetPoint("RIGHT", right, "LEFT")
    return function(color)
        for _, piece in ipairs(pieces) do piece:SetVertexColor(unpack(color)) end
    end, pieces
end

function W.SidebarSearch(parent, text, shortLabel)
    local edit = W.Frame("EditBox", parent)
    local height = style.sidebar.searchHeight
    local leftInset, rightInset = 28, 46
    edit:SetHeight(height)
    edit:SetAutoFocus(false)
    edit:SetFontObject("GameFontHighlightSmall")
    edit:SetFont(style.font, 12, "")
    TrackFocus(edit)
    edit:SetMaxLetters(2048)
    edit:SetTextInsets(leftInset, rightInset, 0, 0)

    local PaintOutline = CapsuleLayer(edit, height, 0, -2)
    local PaintFill = CapsuleLayer(edit, height - 2, 1, -1)
    PaintFill(colors.background)
    edit:HookScript("OnEditFocusGained", function() PaintOutline(colors.accent) end)
    edit:HookScript("OnEditFocusLost", function() PaintOutline(colors.border) end)
    PaintOutline(colors.border)

    local hint = W.Label(edit, text, 12, colors.muted)
    hint:SetPoint("LEFT", leftInset, 0)
    hint:SetWordWrap(false)
    if hint.SetNonSpaceWrap then hint:SetNonSpaceWrap(false) end
    local measure = hint.GetUnboundedStringWidth or hint.GetStringWidth
    -- Only entered text needs space for the loading dots and clear button.
    local padding = leftInset + math.ceil(height / 2) + 2
    edit.searchMinimumWidth = math.ceil(measure(hint)) + padding
    if shortLabel then
        hint:SetText(shortLabel)
        edit.shortMinimumWidth = math.ceil(measure(hint)) + padding
        hint:SetText(text)
    end

    local icon = edit:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("LEFT", 7, 0)
    icon:SetSize(16, 16)
    if W.HasAtlas("common-icon-zoomin") then icon:SetAtlas("common-icon-zoomin", false)
    else icon:SetTexture("Interface/Common/UI-Searchbox-Icon") end
    edit.kongSearchIcon = icon

    local clear = W.CloseButton(edit, 21, function()
        edit:SetText("")
        edit:ClearFocus()
    end, "Clear search", "flat")
    clear.danger, clear.hoverDanger = true, true
    clear:SetPoint("RIGHT", -3, 0)
    local function UpdateHint()
        local empty = edit:GetText() == ""
        hint:SetShown(empty)
        clear:SetShown(not empty)
    end
    edit:HookScript("OnTextChanged", UpdateHint)
    UpdateHint()
    return edit
end

function W.Search(parent, text, changed)
    local edit = W.TryTemplate("EditBox", parent, "SearchBoxTemplate")
    if edit then
        TrackFocus(edit)
        edit.instructionText = text
        if edit.Instructions then edit.Instructions:SetText(text) end
    else
        edit = W.Edit(parent, 180)
        local hint = W.Label(edit, text, "placeholder")
        hint:SetPoint("LEFT", 8, 0)
        hint:SetPoint("RIGHT", -8, 0)
        edit:HookScript("OnTextChanged", function(self) hint:SetShown(self:GetText() == "") end)
        edit:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
    end
    edit:SetHeight(22)
    edit:SetAutoFocus(false)
    if changed then edit:HookScript("OnTextChanged", changed) end
    return edit
end

function W.SetDraftText(edit, text)
    edit.lastCommitted = text
    if edit:GetText() ~= text then edit:SetText(text) end
end

-- All draft fields finish through focus loss. The callback updates only the
-- bound value and may refresh status while an inspector is being closed.
function W.DraftEdit(edit, commit)
    edit.commit = commit
    if edit.isDraftEdit then return end
    edit.isDraftEdit = true
    edit:HookScript("OnTextChanged", function(self, userInput)
        if userInput then UI.InputChanged(self) end
    end)
    edit:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    edit:SetScript("OnEscapePressed", function(self)
        W.SetDraftText(self, self.lastCommitted)
        self:ClearFocus()
    end)
    edit:HookScript("OnEditFocusLost", function(self)
        local text = self:GetText()
        if text ~= self.lastCommitted then
            local accepted, reason = self.commit(text)
            W.SetDraftText(self, accepted or self.lastCommitted)
            UI.EndInput(self)
            if reason then
                UI.invalidInput = reason
                UI.Status(reason)
            end
        else
            UI.EndInput(self)
        end
    end)
end

function W.ShowDots(button, shown)
    if not button then return end
    for i, dot in ipairs(button.dots) do
        dot:SetShown(shown and i <= button.dotCount)
    end
end

function W.Underline(button, shown)
    local width = math.ceil(button.text:GetStringWidth())
    if button.dotWidth == width then return end
    button.dotWidth = width
    button:SetWidth(width + 2)
    local count = math.ceil(width / 3)
    button.dotCount = count
    for i = #button.dots + 1, count do
        local dot = button:CreateTexture(nil, "OVERLAY")
        dot:SetColorTexture(unpack(colors.accent))
        dot:SetSize(1, 1)
        dot:SetPoint("BOTTOMLEFT", 1 + (i - 1) * 3, 2)
        button.dots[i] = dot
    end
    W.ShowDots(button, shown)
end

function W.Circle(parent, size, layer)
    local texture = parent:CreateTexture(nil, layer or "OVERLAY")
    texture:SetTexture("Interface/AddOns/KongConfig/media/ToggleKnob.tga")
    texture:SetSize(size, size)
    return texture
end

local defaultCheck = {
    -- Keep the hit area and label alignment independent of the artwork.
    width = 34, height = 22, trackWidth = 27, trackHeight = 14, knobSize = 11, fade = .10, slide = .075,
    on = colors.secondary, off = colors.toggleOff, knob = colors.toggleKnob,
}

---@param parent KongRegion
---@param text string
---@param value? boolean
---@param callback? fun(checked:boolean)
---@param help? string
---@param appearance? table
---@return KongRegion check
function W.Check(parent, text, value, callback, help, appearance)
    appearance = appearance or defaultCheck
    local check = W.Frame("CheckButton", parent)
    check:SetSize(appearance.width, appearance.height)
    local inset = (appearance.width - appearance.trackWidth) / 2
    local _, rim = CapsuleLayer(check, appearance.trackHeight, inset, -2)
    local _, inside = CapsuleLayer(check, appearance.trackHeight - 2, inset + 1, -1)
    local knob = W.Circle(check, appearance.knobSize)
    check.knob, check.track = knob, rim
    check.label = W.Label(check, text)
    check.label:SetPoint("LEFT", check, "RIGHT", 8, 0)
    check.label:SetJustifyV("MIDDLE")
    check.label:SetWordWrap(false)
    local offset = inset + (appearance.trackHeight - appearance.knobSize) / 2
    local travel = appearance.trackWidth - appearance.trackHeight
    local level, position, target = 0, 0, 0
    local function Tint(pieces, base, color, amount, alpha)
        local r = base[1] + (color[1] - base[1]) * amount
        local g = base[2] + (color[2] - base[2]) * amount
        local b = base[3] + (color[3] - base[3]) * amount
        for i = 1, #pieces do pieces[i]:SetVertexColor(r, g, b, alpha) end
    end
    local function Draw()
        local enabled = check:IsEnabled()
        local base = appearance.off
        local amount = enabled and level or 0
        Tint(rim, base, colors.accent, amount, 1)
        Tint(inside, base, appearance.on, amount, .30)
        local color = enabled and appearance.knob or colors.disabled
        knob:SetVertexColor(color[1], color[2], color[3], .55 + (enabled and .45 * position or 0))
        knob:SetPoint("LEFT", check, "LEFT", offset + travel * position, 0)
    end
    local function Finish()
        check:SetScript("OnUpdate", nil)
        level, position = target, target
        Draw()
    end
    local function Advance(current, step)
        if math.abs(target - current) <= step + 1e-6 then return target end
        return current + (target > current and step or -step)
    end
    local function Animate(_, elapsed)
        position = Advance(position, elapsed / appearance.slide)
        level = Advance(level, elapsed / appearance.fade)
        if position == target and level == target then Finish() else Draw() end
    end
    local function Paint(animate)
        local enabled = check:IsEnabled()
        local nextTarget = check:GetChecked() == true and 1 or 0
        if check.dimLabelWhenOff then
            check.label:SetTextColor(unpack(enabled and nextTarget == 0 and colors.muted or colors.text))
        end
        if nextTarget ~= target then
            target = nextTarget
            -- A second click reverses from the current position. Binding a new value snaps.
            if animate and enabled and check:IsVisible() then check:SetScript("OnUpdate", Animate)
            else Finish() end
        else
            Draw()
        end
        check:SetAlpha(not enabled and 0.4 or check.pressed and 0.75 or 1)
    end
    check:HookScript("OnHide", function()
        if not check.pressed and level == target and position == target then return end
        check.pressed = false
        Finish()
        check:SetAlpha(check:IsEnabled() and 1 or .4)
    end)
    local setChecked, setEnabled = check.SetChecked, check.SetEnabled
    check.SetChecked = function(self, checked) setChecked(self, checked == true); Paint() end
    check.SetEnabled = function(self, enabled) setEnabled(self, enabled); Paint() end
    function check:Measure(maximum)
        local labelWidth = self.label:GetStringWidth()
        if maximum then labelWidth = math.min(labelWidth, math.max(0, maximum - self:GetWidth() - 8)) end
        if labelWidth > 0 then labelWidth = math.ceil(labelWidth) + 8 end
        self:SetHitRectInsets(0, -labelWidth, 0, 0)
        return self:GetWidth() + labelWidth
    end
    check.onToggle = callback
    check:SetChecked(value)
    check:SetScript("OnClick", function(self)
        Paint(true)
        if self.onToggle then self.onToggle(self:GetChecked() == true) end
    end)
    check:SetScript("OnMouseDown", function() check.pressed = true; Paint() end)
    check:SetScript("OnMouseUp", function() check.pressed = false; Paint() end)
    W.Tooltip(check, help)
    check:HookScript("OnLeave", function()
        if check.pressed then check.pressed = false; Paint() end
    end)
    check:Measure()
    return check
end

function W.Selected(button, value)
    button.selected = value == true
    if button.Paint then button.Paint() end
end

function W.InCombat()
    return InCombatLockdown and InCombatLockdown()
end

function W.CanUseKeyboardReceiver(frame)
    return type(frame.SetPropagateKeyboardInput) == "function" and not W.InCombat()
end

function W.SetKeyboardReceiver(frame, enabled)
    local receive = enabled and W.CanUseKeyboardReceiver(frame) or false
    if receive then frame:SetPropagateKeyboardInput(true) end
    frame:EnableKeyboard(receive)
end

-- Outside clicks remain available when combat suspends temporary keyboard receivers.
local popupStack = {}
local popupObserver
local popupEvents = {"GLOBAL_MOUSE_DOWN", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED"}

local function SyncPopupKeyboard(enabled)
    local top = enabled and popupStack[#popupStack]
    for _, popup in ipairs(popupStack) do
        local anchor = popup.keepAnchor
        local editing = anchor and anchor.HasFocus and anchor:HasFocus()
        W.SetKeyboardReceiver(popup.dismiss, popup == top and not editing)
    end
end

local function SyncPopups()
    SyncPopupKeyboard(true)
    if popupObserver then
        for _, event in ipairs(popupEvents) do
            if #popupStack > 0 then pcall(popupObserver.RegisterEvent, popupObserver, event)
            else popupObserver:UnregisterEvent(event) end
        end
    end
end

function W.ClosePopups()
    local closing = popupStack
    popupStack = {}
    for index = #closing, 1, -1 do
        local popup = closing[index]
        popup:Hide()
        popup.dismiss:EnableKeyboard(false)
        popup.dismiss:Hide()
    end
    SyncPopups()
end

function W.DismissOutside()
    local top = popupStack[#popupStack]
    if not top then return end
    if top.containsMouse and top.containsMouse() then return end
    local ok, inside = pcall(top.IsMouseOver, top)
    if not ok or UI.Model.lib.IsSecretValue(inside) or inside then return end
    if top.keepAnchor then
        local anchorOK, overAnchor = pcall(top.keepAnchor.IsMouseOver, top.keepAnchor)
        if anchorOK and not UI.Model.lib.IsSecretValue(overAnchor) and overAnchor then return end
    end
    if top.dismissOutside then top.dismissOutside() else top:Hide() end
end

function W.TopPopup()
    return popupStack[#popupStack]
end

function W.Popup(frame)
    if not popupObserver then
        popupObserver = W.Frame("Frame", UIParent)
        popupObserver:EnableMouse(false); popupObserver:EnableMouseWheel(false); popupObserver:EnableKeyboard(false)
        popupObserver:SetScript("OnEvent", function(_, event)
            if event == "GLOBAL_MOUSE_DOWN" then W.DismissOutside()
            else SyncPopupKeyboard(event == "PLAYER_REGEN_ENABLED") end
        end)
        W.popupObserver = popupObserver
    end
    local baseLevel = math.max(frame:GetFrameLevel(), style.pickerLayers.menu + 10)
    local dismiss = W.Frame("Frame", UIParent)
    dismiss:SetSize(1, 1); dismiss:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
    dismiss:SetFrameStrata(frame:GetFrameStrata())
    dismiss:SetFrameLevel(frame:GetFrameLevel())
    dismiss:EnableMouse(false); dismiss:EnableMouseWheel(false); dismiss:EnableKeyboard(false)
    dismiss:SetScript("OnKeyDown", function(self, key)
        if popupStack[#popupStack] ~= frame or not W.CanUseKeyboardReceiver(self) then return end
        self:SetPropagateKeyboardInput(key ~= "ESCAPE")
        if key == "ESCAPE" and (not frame.cancelInput or not frame.cancelInput()) then frame:Hide() end
    end)
    dismiss:Hide()
    frame:HookScript("OnShow", function()
        for index = #popupStack, 1, -1 do if popupStack[index] == frame then table.remove(popupStack, index) end end
        local previous = popupStack[#popupStack]
        frame:SetFrameLevel(math.min(9000, math.max(baseLevel, previous and previous:GetFrameLevel() + 10 or baseLevel)))
        if frame.UpdateDialogLevels then frame:UpdateDialogLevels() end
        dismiss:SetFrameLevel(frame:GetFrameLevel())
        popupStack[#popupStack + 1] = frame
        dismiss:Show(); SyncPopups()
        if UI.Picker then
            UI.Picker.Pause()
            UI.Picker.RefreshConfigHighlight()
        end
    end)
    frame:HookScript("OnHide", function()
        dismiss:Hide(); dismiss:EnableKeyboard(false)
        frame:StopMovingOrSizing()
        for index = #popupStack, 1, -1 do if popupStack[index] == frame then table.remove(popupStack, index) end end
        SyncPopups()
        if UI.Picker then UI.Picker.RefreshConfigHighlight() end
    end)
    frame.dismiss = dismiss
end

-- Time sliders use equal space per increment. Keep typed values between ticks exact.
local function SliderPosition(value, config)
    if not config.inputMax then return value end
    if value <= .5 then return value * 20 end
    if value <= 2 then return 10 + (value - .5) * 10 end
    return 25 + (value - 2) * 2
end

local function TimeAtPosition(position)
    local tick = math.floor(position + .5)
    if tick <= 10 then return tick / 20 end
    if tick <= 25 then return (tick - 5) / 10 end
    return 2 + (tick - 25) / 2
end

local function RoundRange(value, scale, min, max)
    return math.max(min, math.min(max, math.floor(value * scale + .5) / scale))
end

local function RangeText(value, config)
    if config.alpha then return string.format("%.14g%%", value * 100) end
    local text = tostring(value)
    if tonumber(text) == value then return text end
    return string.format("%.17g", value)
end

local function RangeOverrideWidth(global)
    return global and 0 or defaultCheck.width + style.fieldGap
end

function W.RangeMinimumWidth(global)
    return RangeOverrideWidth(global) + style.rangeTrackMinimum
        + style.rangeValueWidth + style.fieldGap
end

-- A slider and numeric field share one current value. Configure only paints.
---@param parent KongRegion
---@param hideLabel? boolean
---@return KongRegion box
function W.Range(parent, hideLabel)
    local box = W.Frame("Frame", parent)
    box.label = W.Label(box, "")
    box.label:SetHeight(style.rangeLabelHeight)
    box.label:SetWordWrap(false)
    box.override = W.Check(box, "", false, function(checked)
        box.edit:ClearFocus()
        box.change(checked and box.current or nil)
    end)
    box.label:SetShown(not hideLabel)
    local labelSpace = hideLabel and 0 or style.rangeLabelHeight + style.fieldGap
    local controlY = labelSpace + style.rangeEditHeight / 2
    box:SetHeight(controlY + style.rangeEditHeight / 2)
    box.override:SetPoint("LEFT", box, "TOPLEFT", 0, -controlY)
    local slider = W.Frame("Slider", box)
    box.slider = slider
    slider:SetOrientation("HORIZONTAL")
    slider:EnableMouse(true)
    slider:SetHeight(style.rangeSliderHeight)
    slider:SetMinMaxValues(0, 1)
    local thumb = W.Circle(slider, style.rangeThumbSize)
    thumb:SetVertexColor(unpack(colors.accent))
    slider:SetThumbTexture(thumb)
    local PaintTrack = CapsuleLayer(slider, style.rangeTrackHeight, 0, -2)
    local PaintProgress, progress = CapsuleLayer(slider, style.rangeTrackHeight, 0, -1, thumb)
    PaintTrack(colors.rangeTrack)
    PaintProgress(colors.accent)
    local progressShown
    local function PaintFill()
        local minimum, maximum = slider:GetMinMaxValues()
        local span = maximum - minimum
        local position = slider:GetValue() - minimum
        -- A complete pair of caps fits once the thumb has moved a track thickness.
        local shown = span > 0 and position * slider:GetWidth() >= span * style.rangeTrackHeight
        if shown == progressShown then return end
        progressShown = shown
        for _, piece in ipairs(progress) do piece:SetShown(shown) end
    end
    PaintFill()
    if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(false) end
    box.edit = W.Edit(box, style.rangeValueWidth, nil, colors.background)
    box.edit:SetHeight(style.rangeEditHeight)
    box.edit:SetTextInsets(5, 5, 0, 0)
    box.edit:SetJustifyH("CENTER")
    box.edit:SetFont(style.font, 11, "")
    box.edit:SetPoint("RIGHT", box, "TOPRIGHT", 0, -controlY)
    -- Keep a common anchor across the label, track, switch and input.
    box:EnableMouse(true)
    for _, part in ipairs({box, slider, box.edit, box.override}) do
        part.kongHelpOwner = box
        if part.SetMotionScriptsWhileDisabled then part:SetMotionScriptsWhileDisabled(true) end
        W.Tooltip(part)
    end

    local function Changed(value)
        local previous = box.current
        box.current = value == nil and box.config.inherited or value
        local accepted, reason = box.change(value)
        if accepted == false then
            box.current = previous
            return false, reason
        end
        return true
    end
    slider:HookScript("OnMouseDown", function()
        if box.config and box.config.sliderStep then box.edit:ClearFocus() end
    end)
    slider:SetScript("OnValueChanged", function(_, position)
        if box.setting or not box.config or not slider:IsEnabled() then PaintFill(); return end
        local config = box.config
        local bounded
        if config.inputMax then
            bounded = TimeAtPosition(position)
        else
            bounded = RoundRange(position, config.alpha and 100 or 1 / (config.sliderStep or 1), config.min, config.max)
        end
        local accepted, reason
        if bounded ~= box.current then accepted, reason = Changed(bounded) end
        if not accepted then
            box.setting = true
            local current = math.max(config.min, math.min(config.max, box.current))
            slider:SetValue(SliderPosition(current, config))
            box.setting = false
            if reason then UI.Status(reason) end
        end
        PaintFill()
    end)
    W.DraftEdit(box.edit, function(text)
        local config = box.config
        if config.emptyResets and text:match("^%s*$") then
            local accepted, reason = Changed(nil)
            if not accepted then return nil, reason end
            return RangeText(config.inherited, config)
        end
        local value
        if config.alpha then
            -- Only the text field uses percentages. Keep exact inherited
            -- values when the user merely edits the formatting.
            value = tonumber((text:gsub("%%%s*$", "")))
            if PublicFinite(value) then
                if value == tonumber(tostring(box.current * 100)) then return RangeText(box.current, config) end
                value = value / 100
            end
            if not PublicFinite(value) or value < config.min or value > config.max then
                return nil, "Enter a percentage from " .. RangeText(config.min, config)
                    .. " to " .. RangeText(config.max, config) .. "."
            end
        else
            value = tonumber(text)
        end
        if not config.alpha and (not PublicFinite(value) or value < 0) then
            return nil, config.unit and ("Enter a nonnegative number of " .. config.unit .. ".")
                or "Enter a finite time of zero or more seconds."
        end
        if config.inputMax and value > config.inputMax and value ~= box.current then
            return nil, "Enter a time from 0 to " .. config.inputMax .. " seconds."
        end
        if value ~= box.current then
            local accepted, reason = Changed(value)
            if not accepted then return nil, reason end
        end
        return RangeText(value, config)
    end)

    box.label:SetPoint("TOPLEFT")
    function box:Layout(width, global)
        local offset = RangeOverrideWidth(global)
        self:SetWidth(width)
        self.label:SetWidth(width)
        self.slider:ClearAllPoints()
        self.slider:SetPoint("LEFT", self, "TOPLEFT", offset, -controlY)
        self.slider:SetWidth(math.max(1, width - offset - self.edit:GetWidth() - style.fieldGap))
        PaintFill()
        return self:GetHeight()
    end

    function box:Configure(config)
        local previous = self.config
        local sameField = previous and config.source == previous.source and config.label == previous.label
        self.config, self.change = config, config.change
        self.setting = true
        self.current = config.value == nil and config.inherited or config.value
        self.label:SetText(config.label)
        local help = config.help
        if config.inputMax then
            help = help .. "\n\nDrag up to " .. config.max .. " s or type a value up to " .. config.inputMax .. " s."
        end
        if not config.global and not config.locked then
            help = help .. "\n\nTurn on the switch to use a custom value. Turn it off to follow " .. config.inheritLabel .. "."
        end
        self.help, self.slider.help, self.edit.help, self.override.help = help, help, help, help
        self.override:SetEnabled(not config.locked)
        self.override:SetChecked(not config.locked and config.value ~= nil)
        self.override:SetShown(not config.global)
        -- The slider thumb stops at its bounds; the field displays the saved value.
        self.slider:SetMinMaxValues(SliderPosition(config.min, config), SliderPosition(config.max, config))
        local sliderValue = math.max(config.min, math.min(config.max, self.current))
        self.slider:SetValue(SliderPosition(sliderValue, config))
        PaintFill()
        if not sameField or not self.edit:HasFocus() then W.SetDraftText(self.edit, RangeText(self.current, config)) end
        local editable = not config.locked and (config.global or config.value ~= nil)
        self.label:SetTextColor(unpack(editable and colors.text or colors.muted))
        self.slider:SetEnabled(editable)
        self.edit:SetEnabled(editable)
        self.edit:SetTextColor(unpack(editable and colors.text or colors.muted))
        local tint = editable and colors.accent or colors.rangeDisabled
        PaintProgress(tint)
        thumb:SetVertexColor(unpack(tint))
        self.setting = false
    end
    return box
end

function W.Scroll(parent, flushToBar, edgeBar)
    local scroll = W.Frame("ScrollFrame", parent)
    scroll:EnableMouseWheel(true)
    local content = W.Frame("Frame", scroll)
    content:SetSize(100, 1)
    content:SetPoint("TOPLEFT")
    scroll:SetScrollChild(content)
    scroll.content = content
    -- The inspector reserves its bar outside the inset scrolling viewport.
    local bar = W.Frame("Slider", edgeBar and parent or scroll)
    bar:SetPoint("TOPRIGHT", 0, 0)
    bar:SetPoint("BOTTOMRIGHT", 0, 0)
    local barWidth = style.scrollbarWidth
    scroll.gutter = edgeBar and 0 or flushToBar and barWidth or style.scrollGutter
    bar:SetWidth(barWidth)
    bar:SetOrientation("VERTICAL")
    W.Backdrop(bar, colors.background)
    local thumb = bar:CreateTexture(nil, "ARTWORK")
    thumb:SetColorTexture(unpack(colors.scrollbar))
    thumb:SetSize(barWidth, 32)
    bar:SetThumbTexture(thumb)
    bar:SetMinMaxValues(0, 0)
    bar:SetValueStep(18)
    bar:SetScript("OnValueChanged", function(_, value) scroll:SetVerticalScroll(value) end)
    scroll.bar = bar
    bar:Hide()
    scroll:SetScript("OnScrollRangeChanged", function(self, _, height)
        height = math.max(0, height or self:GetVerticalScrollRange())
        bar:SetMinMaxValues(0, height)
        bar:SetValue(math.min(height, self:GetVerticalScroll()))
        bar:SetShown(height > 0)
    end)
    scroll:SetScript("OnSizeChanged", function(self, width)
        content:SetWidth(math.max(1, width - self.gutter))
    end)
    local function Wheel(_, delta)
        local value = math.max(0, math.min(scroll:GetVerticalScrollRange(), scroll:GetVerticalScroll() - delta * 42))
        bar:SetValue(value)
        scroll:SetVerticalScroll(value)
    end
    scroll:SetScript("OnMouseWheel", Wheel)
    if edgeBar then
        bar:EnableMouseWheel(true)
        bar:SetScript("OnMouseWheel", Wheel)
    end
    return scroll
end

-- Menu rows have fixed heights, so the gutter can be decided before the first paint.
-- Ordinary scroll frames retain their reserved space even when the bar is hidden.
function W.SizeMenuContent(scroll, width, height, viewport)
    scroll.gutter = height > viewport and style.scrollGutter or 0
    local usable = math.max(1, width - scroll.gutter)
    scroll.content:SetSize(usable, math.max(1, height))
    return usable
end

function W.ColorText(color, text)
    return string.format("|cff%02x%02x%02x%s|r", math.floor(color[1] * 255), math.floor(color[2] * 255),
        math.floor(color[3] * 255), text)
end

local actionTitles = {
    ["Change profile"] = "Discard Changes", ["Reset profile"] = "Reset Profile",
    ["Delete profile"] = "Delete Profile", ["Reload this frame"] = "Reload Frame",
    ["Edit persistence path"] = "Set Path", ["Copy to frames"] = "Copy Settings",
    ["Save as Frame Preset"] = "Save Preset", ["Replace preset"] = "Replace", ["Delete preset"] = "Delete Preset",
    ["Resolve profile change"] = "Resolve",
}

local function ValidateInput(dialog)
    if not dialog.validate then
        dialog.accept:SetEnabled(true)
        dialog.errorText:Hide()
        return true
    end
    local text = dialog.edit:GetText()
    local valid, reason = dialog.validate(text)
    dialog.accept:SetEnabled(not not valid)
    dialog.errorText:SetText(not valid and reason or "")
    dialog.errorText:SetShown(not valid and text ~= "")
    return valid
end

function W.Message(title, text, callback, value, action, validate)
    local dialog = W.message
    if not dialog then
        dialog = W.Window("KongConfigPrompt", UIParent, title, 470, 220)
        dialog:SetFrameStrata("FULLSCREEN_DIALOG")
        dialog:SetFrameLevel(400)
        dialog.textScroll = W.Scroll(dialog)
        dialog.textScroll:SetPoint("TOPLEFT", 20, -style.window.childBodyTop)
        dialog.textScroll:SetPoint("BOTTOMRIGHT", -20, 66)
        dialog.text = W.Label(dialog.textScroll.content, "")
        dialog.text:SetPoint("TOPLEFT")
        dialog.text:SetWidth(414)
        dialog.text:SetHeight(50)
        dialog.edit = W.Edit(dialog, 430)
        dialog.errorText = W.Label(dialog, "", "help", colors.danger)
        dialog.errorText:SetPoint("TOPLEFT", dialog.edit, "BOTTOMLEFT", 0, -4)
        dialog.errorText:SetPoint("TOPRIGHT", dialog.edit, "BOTTOMRIGHT", 0, -4)
        dialog.errorText:SetWordWrap(true)
        dialog.accept = W.Action(dialog, "Continue", 132, function()
            if not ValidateInput(dialog) then return end
            local pending = dialog.callback
            local input = dialog.edit:GetText()
            dialog:Hide()
            if pending then pending(input) end
        end)
        dialog.accept:SetPoint("BOTTOMRIGHT", -27, 22)
        dialog.cancel = W.Action(dialog, "Cancel", 90, function() dialog:Hide() end)
        dialog.cancel:SetPoint("RIGHT", dialog.accept, "LEFT", -22, 0)
        dialog.edit:HookScript("OnTextChanged", function() ValidateInput(dialog) end)
        dialog.edit:SetScript("OnEnterPressed", function()
            if dialog.edit:IsShown() and ValidateInput(dialog) then dialog.accept:Click() end
        end)
        dialog.edit:SetScript("OnEscapePressed", function() dialog:Hide() end)
        dialog:SetScript("OnHide", function(self)
            self.callback, self.validate = nil, nil
            self.edit:ClearFocus()
            if W.menu then W.menu:Hide() end
        end)
        W.Popup(dialog)
        W.message = dialog
    end
    dialog.title:SetText(title)
    dialog.text:SetText(text)
    local input = value ~= nil
    local width = input and 380 or 430
    local top = style.window.childBodyTop
    dialog:SetWidth(width)
    local height = math.max(18, UI.Layout.MeasureText(dialog.text, width - 56))
    local visible = math.min(input and 84 or 230, height)
    dialog.textScroll.content:SetHeight(height)
    dialog.textScroll:ClearAllPoints()
    dialog.textScroll:SetPoint("TOPLEFT", 20, -top)
    dialog.textScroll:SetPoint("TOPRIGHT", -20, -top)
    dialog.textScroll:SetHeight(visible)
    dialog.textScroll:SetVerticalScroll(0)
    dialog.edit:ClearAllPoints()
    dialog.edit:SetPoint("TOPLEFT", 20, -top - visible - 4)
    dialog.edit:SetPoint("TOPRIGHT", -20, -top - visible - 4)
    dialog:SetHeight(top + visible + (input and 95 or 74) + (input and dialog.edit:GetHeight() or 0))
    dialog.callback, dialog.validate = callback, validate
    dialog.accept.label:SetText(callback and (action or actionTitles[title] or "Continue") or "Close")
    dialog.cancel:SetShown(callback ~= nil)
    dialog.edit:SetShown(value ~= nil)
    dialog.edit:SetText(value or "")
    ValidateInput(dialog)
    dialog:Show()
    if input then dialog.edit:SetFocus(); dialog.edit:HighlightText() end
    return dialog
end

local function ChooserMatches(item, category, terms)
    if #terms == 0 then return true end
    local text = table.concat({item.label, item.name or "", category, item.help or "",
        item.description or "", item.keywords or ""}, " "):lower()
    for _, term in ipairs(terms) do
        if not text:find(term, 1, true) then return false end
    end
    return true
end

-- Keep deletion a separate click target. Pooled rows must release the
-- previous preset before they are reused by unrelated menus.
local function BindRemoval(row, item, popup)
    row.removeAction = item.removePreset
    if row.removeAction and not row.remove then
        local remove = W.CloseButton(row, 22, function()
            local action = row.removeAction
            if not action then return end
            popup:Hide()
            action()
        end, "Delete saved preset", "flat")
        row.remove = remove
        remove:SetPoint("RIGHT", -2, 0)
        remove.danger, remove.hoverDanger = true, true
        local function Paint()
            if row.removeAction then
                remove:SetAlpha((row.hovered or remove.hovered) and 1 or 0)
                if row.plus then row.plus:Hide() end
            end
        end
        row:HookScript("OnEnter", Paint)
        row:HookScript("OnLeave", Paint)
        remove:HookScript("OnEnter", Paint)
        remove:HookScript("OnLeave", Paint)
        row:HookScript("OnHide", function() row.removeAction = nil end)
    end
    if row.remove then
        row.remove:SetShown(row.removeAction ~= nil)
        row.remove:SetAlpha(row.hovered and 1 or 0)
    end
end

function W.Choose(title, items, callback)
    local dialog = W.chooser
    if not dialog then
        dialog = W.Window("KongConfigChooser", UIParent, title, 628, 460)
        dialog:SetFrameStrata("FULLSCREEN_DIALOG"); dialog:SetFrameLevel(300)
        dialog.search = W.Search(dialog, "Search conditions, values or categories", function()
            if dialog.render then dialog.render() end
        end)
        dialog.search:SetPoint("TOPLEFT", 20, -style.window.childBodyTop)
        dialog.search:SetPoint("TOPRIGHT", -20, -style.window.childBodyTop)
        if not dialog.search.ClearButton and not dialog.search.clearButton then
            local clear = W.CloseButton(dialog.search, 20, function()
                dialog.search:SetText("")
                dialog.search:SetFocus()
            end, "Clear search", "flat")
            clear:SetPoint("RIGHT", -2, 0)
            clear:Hide()
            dialog.search:SetTextInsets(8, 24, 0, 0)
            dialog.search:HookScript("OnTextChanged", function(edit) clear:SetShown(edit:GetText() ~= "") end)
            dialog.clear = clear
        end
        local separator = dialog:CreateTexture(nil, "ARTWORK")
        separator:SetColorTexture(unpack(colors.border))
        separator:SetWidth(1)
        separator:SetPoint("TOPLEFT", 166, -88)
        separator:SetPoint("BOTTOMLEFT", 166, 18)
        dialog.navigation = W.Scroll(dialog)
        dialog.navigation:SetPoint("TOPLEFT", 18, -88); dialog.navigation:SetPoint("BOTTOMLEFT", 18, 18)
        dialog.navigation:SetWidth(144)
        dialog.scroll = W.Scroll(dialog)
        dialog.scroll:SetPoint("TOPLEFT", 180, -88); dialog.scroll:SetPoint("BOTTOMRIGHT", -18, 18)
        dialog.rows, dialog.categoryRows, dialog.headers = {}, {}, {}
        dialog:SetScript("OnHide", function(self)
            self.callback, self.items, self.filter = nil, nil, nil
            for _, row in ipairs(self.rows) do row.choice = nil end
            self.search:ClearFocus()
            if W.menu then W.menu:Hide() end
        end)
        -- Keep category navigation stable while filtering chooser rows. Exact text
        -- matches take priority only within their category.
        local function Render()
            if not dialog.items then return end
            local terms = {}
            for term in dialog.search:GetText():lower():gmatch("%S+") do terms[#terms + 1] = term end
            local phrase = table.concat(terms, " ")
            local visible, categories = {}, {}
            for _, item in ipairs(dialog.items) do
                local category = item.category or "Other"
                categories[category] = math.min(categories[category] or math.huge, item.categoryOrder or math.huge)
                if (not dialog.filter or dialog.filter == category) and ChooserMatches(item, category, terms) then
                    visible[#visible + 1] = item
                end
            end
            local names = {}
            for name in pairs(categories) do names[#names + 1] = name end
            local function CategoryBefore(a, b)
                if a == b or a == "Advanced" then return false end
                if b == "Advanced" then return true end
                if categories[a] ~= categories[b] then return categories[a] < categories[b] end
                return a < b
            end
            table.sort(names, CategoryBefore)
            table.sort(visible, function(a, b)
                local left, right = a.category or "Other", b.category or "Other"
                if left ~= right then return CategoryBefore(left, right) end
                local aName, bName = a.label:lower(), b.label:lower()
                if phrase ~= "" and (aName == phrase) ~= (bName == phrase) then return aName == phrase end
                return aName < bName
            end)
            table.insert(names, 1, "All categories")
            for index, name in ipairs(names) do
                local button = dialog.categoryRows[index]
                if not button then
                    button = W.Button(dialog.navigation.content, "", 132, nil, nil, "flat")
                    button.label:SetJustifyH("LEFT")
                    button.bar = button:CreateTexture(nil, "ARTWORK")
                    button.bar:SetWidth(3)
                    button.bar:SetPoint("TOPLEFT")
                    button.bar:SetPoint("BOTTOMLEFT")
                    button.bar:SetColorTexture(unpack(colors.accent))
                    dialog.categoryRows[index] = button
                end
                button:SetPoint("TOPLEFT", 0, -(index - 1) * 28)
                button.label:SetText(name); button.help = name
                W.Selected(button, (index == 1 and not dialog.filter) or dialog.filter == name)
                button.bar:SetShown(button.selected)
                button:SetScript("OnClick", function()
                    dialog.filter = index > 1 and name or nil
                    dialog.scroll:SetVerticalScroll(0); Render()
                end)
                button:Show()
            end
            for index = #names + 1, #dialog.categoryRows do dialog.categoryRows[index]:Hide() end
            dialog.navigation.content:SetHeight(#names * 28)
            local y, last, heading = 0, nil, 0
            for index, item in ipairs(visible) do
                local category = item.category or "Other"
                if category ~= last then
                    heading = heading + 1
                    local label = dialog.headers[heading]
                    if not label then label = W.Section(dialog.scroll.content, ""); dialog.headers[heading] = label end
                    label.caption:SetText(category)
                    UI.Layout.Place(label, 6, y + 3)
                    y = y + UI.Layout.MeasureSection(label, dialog:GetWidth() - 218) + 13
                    label:Show()
                    last = category
                end
                local row = dialog.rows[index]
                if not row then
                    row = W.Button(dialog.scroll.content, "", 400, function(self)
                        -- Hide clears both the callback and the pooled row choice.
                        local choice, pending = self.choice, dialog.callback
                        if not choice or not pending then return end
                        dialog:Hide()
                        pending(choice)
                    end, nil, "flat")
                    row:SetHeight(30); row.label:SetJustifyH("LEFT")
                    row.plus = W.Label(row, "+", 15, colors.accent)
                    row.plus:SetPoint("RIGHT", -6, 0)
                    row.plus:Hide()
                    row:HookScript("OnEnter", function(self) self.plus:SetShown(self:IsEnabled()) end)
                    row:HookScript("OnLeave", function(self) self.plus:Hide() end)
                    row:HookScript("OnHide", function(self) self.plus:Hide() end)
                    dialog.rows[index] = row
                end
                row:ClearAllPoints(); row:SetPoint("TOPLEFT", 0, -y); row:SetPoint("TOPRIGHT", -4, -y)
                row.label:ClearAllPoints()
                local height = 30
                if item.description then
                    row.label:SetPoint("TOPLEFT", 8, -6)
                    row.label:SetPoint("TOPRIGHT", -26, -6)
                    if not row.description then
                        row.description = W.Label(row, "", 11, colors.muted)
                        row.description:SetPoint("TOPLEFT", 8, -24)
                        row.description:SetJustifyH("LEFT")
                        row.description:SetWordWrap(true)
                    end
                    row.description:SetText(item.description)
                    local width = math.max(1, dialog:GetWidth() - 255)
                    height = math.max(45, 30 + UI.Layout.MeasureText(row.description, width))
                else
                    row.label:SetPoint("LEFT", 6, 0)
                    row.label:SetPoint("RIGHT", -26, 0)
                end
                if row.description then row.description:SetShown(item.description ~= nil) end
                row:SetHeight(height)
                row.label:SetText((item.secret and "[Secret]  " or "") .. item.label)
                row.labelTone = item.unavailable and colors.disabled or item.secret and colors.secret or nil
                row:SetEnabled(not item.unavailable)
                row.plus:SetText(item.danger and "x" or "+")
                row.plus:SetTextColor(unpack(item.danger and colors.danger or colors.accent))
                BindRemoval(row, item, dialog)
                row.plus:SetShown(not item.removePreset and row.hovered == true and not item.unavailable)
                row.Paint()
                row.help = item.reason or (item.unavailable and "Unavailable on this client") or item.help
                row.choice = item
                row:Show(); y = y + height + 4
            end
            for index = #visible + 1, #dialog.rows do
                local row = dialog.rows[index]
                row.choice = nil
                row:Hide()
            end
            for index = heading + 1, #dialog.headers do dialog.headers[index]:Hide() end
            dialog.scroll.content:SetHeight(math.max(1, y))
        end
        dialog.render = Render
        dialog.search:SetScript("OnEscapePressed", function() dialog:Hide() end)
        W.Popup(dialog); W.chooser = dialog
    end
    dialog.title:SetText(title)
    dialog.items, dialog.callback, dialog.filter = items, callback, nil
    dialog.search:SetText("")
    dialog:Show(); dialog.render()
    dialog.search:SetFocus()
    dialog.scroll:SetVerticalScroll(0); dialog.navigation:SetVerticalScroll(0)
    return dialog
end

function W.Scope(title, available, callback, labels, optInGroups)
    local scopes = W.scope
    if not scopes then
        scopes = W.Window("KongConfigScopes", UIParent, title, 410, 296)
        scopes:SetFrameStrata("FULLSCREEN_DIALOG")
        scopes:SetFrameLevel(350)
        scopes.checks, scopes.values, scopes.labels = {}, {}, {}
        for index, item in ipairs({{"conditions", "Conditions"}, {"fade", "Visibility"},
            {"mouseover", "Mouseover"}, {"groups", "Group Memberships"}, {"other", "Behavior"}}) do
            local key = item[1]
            local check = W.Check(scopes, item[2], true, function(value)
                scopes.values[key] = value
                for _, selected in pairs(scopes.values) do if selected then scopes.accept:Enable(); return end end
                scopes.accept:Disable()
            end)
            check:SetPoint("TOPLEFT", 20, -style.window.childBodyTop - (index - 1) * 34)
            scopes.checks[key], scopes.labels[key] = check, item[2]
        end
        local button = W.Action(scopes, "Continue", 110, function()
            local selected, pending = UI.Model.Copy(scopes.values), scopes.callback
            scopes:Hide()
            if pending then pending(selected) end
        end)
        button:SetPoint("BOTTOMRIGHT", -27, 22)
        scopes.cancel = W.Action(scopes, "Cancel", 90, function() scopes:Hide() end)
        scopes.cancel:SetPoint("RIGHT", button, "LEFT", -22, 0)
        scopes.accept = button
        scopes:SetScript("OnHide", function(self) self.callback = nil end)
        W.Popup(scopes)
        W.scope = scopes
    end
    scopes.title:SetText(title)
    scopes.callback = callback
    local any = false
    for key, check in pairs(scopes.checks) do
        check.label:SetText(labels and labels[key] or scopes.labels[key])
        local enabled = available[key] == true
        scopes.values[key] = enabled and not (optInGroups and key == "groups")
        check:SetChecked(scopes.values[key])
        check:SetEnabled(enabled)
        any = any or scopes.values[key]
    end
    scopes.accept:SetEnabled(any)
    scopes:Show()
end

local function MenuRowTooltip(row)
    local label = row.label
    if label.IsTruncated and label:IsTruncated() then
        local text = label:GetText()
        if text and text ~= "" and not (row.help and row.help:find(text, 1, true)) then
            return row.help and text .. "\n" .. row.help or text
        end
    end
    return row.help
end

-- Keep a wrapped introduction above all columns while the choices scroll.
-- The same popup is reused by menus with no introduction.
local function MenuIntro(menu, text, width)
    if not text then
        if menu.intro then menu.intro:Hide() end
        return 0
    end
    if not menu.intro then
        menu.intro = W.Label(menu, "", 12, colors.muted)
        menu.intro:SetPoint("TOPLEFT", 12, -10)
        menu.intro:SetWordWrap(true)
        menu.intro:SetJustifyH("LEFT")
    end
    menu.intro:SetText(text)
    menu.intro:Show()
    return UI.Layout.MeasureText(menu.intro, width - 24) + 12
end

-- Only menus that accept a new name allocate an edit box. The shared
-- menu releases the draft callback as soon as the popup closes.
local function MenuCreate(menu, callback, width)
    if not callback then
        if menu.create then menu.create:Hide() end
        return 0
    end
    if not menu.create then
        local edit = W.Edit(menu, width - 12, function(text)
            if menu.onCreate then menu.onCreate(text) end
        end)
        menu.create = edit
        edit:SetPoint("TOPLEFT", 6, -6)
        local hint = W.Label(edit, "Create Group..", "help", colors.muted)
        hint:SetPoint("LEFT", 8, 0)
        edit:SetScript("OnTextChanged", function(self) hint:SetShown(self:GetText() == "") end)
        edit:SetScript("OnEscapePressed", function() menu:Hide() end)
        menu:HookScript("OnHide", function()
            menu.onCreate = nil
            edit:ClearFocus()
            edit:SetText("")
        end)
    end
    menu.onCreate = callback
    menu.create:SetWidth(width - 12)
    menu.create:Show()
    return menu.create:GetHeight() + 6
end

local function MenuFrame()
    local menu = W.menu
    if not menu then
        menu = W.Frame("Frame", UIParent)
        menu:SetFrameStrata("FULLSCREEN_DIALOG")
        menu:SetClampedToScreen(true)
        menu:SetFrameLevel(1000)
        W.MenuBackdrop(menu)
        menu.rows = {}
        menu.scroll = W.Scroll(menu)
        menu.scroll:SetPoint("TOPLEFT", 6, -6)
        menu.scroll:SetPoint("BOTTOMRIGHT", -6, 6)
        menu:EnableMouse(true)
        menu:HookScript("OnHide", function()
            local previous = menu.keepAnchor
            menu.keepAnchor = nil
            if previous and previous.PaintMenuState then previous:PaintMenuState() end
            for _, row in ipairs(menu.rows) do row.action = nil end
        end)
        W.Popup(menu)
        menu:Hide()
        W.menu = menu
    end
    return menu
end

-- Measure the same wrapped label at the same scale used by the final popup.
-- A narrower grid can need an additional line of introductory text.
function W.GridCapacity(anchor, width, maxHeight, intro)
    local menu = MenuFrame()
    if menu:IsShown() then menu:Hide() end
    menu:SetScale(anchor:GetEffectiveScale() / UIParent:GetEffectiveScale())
    local heading = MenuIntro(menu, intro, math.max(width, anchor:GetWidth()))
    return math.max(1, math.floor((maxHeight - heading) / 28))
end

-- Share one scrolling popup. A create field can stand alone before the
-- first choice exists. Restore the list when another menu takes over.
function W.Menu(anchor, entries, x, y, options)
    local fitAnchor = options and options.fitAnchor
    local keepAnchor = fitAnchor or options and options.keepAnchor
    if W.menu and (not keepAnchor or W.menu.keepAnchor ~= anchor or #entries == 0) then W.menu:Hide() end
    if #entries == 0 and not entries.create then return end
    local menu = MenuFrame()
    menu:ClearAllPoints()
    if x and y then
        menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y)
    else
        if options and options.above then
            menu:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 4)
        else
            menu:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
        end
    end
    local grid = options and options.grid
    menu.keepAnchor = keepAnchor and anchor or nil
    menu:SetScale(keepAnchor and anchor:GetEffectiveScale() / UIParent:GetEffectiveScale() or 1)
    local y = 0
    for index, item in ipairs(entries) do
        local row = menu.rows[index]
        if not row then
            row = W.Button(menu.scroll.content, "", 234, function(self)
                local action = self.action
                menu:Hide()
                if action then action() end
            end, nil, "flat", 27)
            row.icon = row:CreateTexture(nil, "ARTWORK")
            row.TooltipText = MenuRowTooltip
            row.icon:SetSize(17, 17)
            row.icon:SetPoint("LEFT", 5, 0)
            menu.rows[index] = row
        end
        row:ClearAllPoints()
        if grid then
            local span = (options.minWidth - 12) / grid
            row:SetPoint("TOPLEFT", (item.column - 1) * span, -item.line * 28)
            row:SetWidth(item.column == grid and span or span - 4)
        else
            row:SetPoint("TOPLEFT", 0, -y)
            row:SetPoint("TOPRIGHT", 0, -y)
        end
        -- Rows are pooled across menus. Headings must not receive hover events.
        row.hovered, row.pressed = false, false
        row:EnableMouse(not item.heading)
        if row.SetMotionScriptsWhileDisabled then row:SetMotionScriptsWhileDisabled(not item.heading) end
        row.labelTone = item.heading and colors.accent or nil
        if item.divider and not row.divider then
            row.divider = row:CreateTexture(nil, "ARTWORK")
            row.divider:SetPoint("LEFT", 6, 0)
            row.divider:SetPoint("RIGHT", -6, 0)
            row.divider:SetHeight(1)
            row.divider:SetColorTexture(unpack(colors.border))
        end
        row:SetHeight(item.divider and 9 or 27)
        row.label:SetText(item.label or "")
        row.label:SetJustifyH("LEFT")
        row.label:SetPoint("LEFT", item.icon and 27 or 6, 0)
        row.icon:SetTexture(item.icon)
        row.icon:SetShown(item.icon ~= nil)
        if row.divider then row.divider:SetShown(item.divider == true) end
        row.danger = item.danger
        row:SetEnabled(not item.divider and not item.disabled)
        W.Selected(row, item.selected)
        row.action, row.help = item.action, item.help
        row.label:SetPoint("RIGHT", item.removePreset and -28 or -6, 0)
        BindRemoval(row, item, menu)
        row:Show()
        if item.heading then row:SetAlpha(1) end
        y = grid and math.max(y, (item.line + 1) * 28) or y + (item.divider and 11 or 32)
    end
    local width = fitAnchor and anchor:GetWidth() or 260
    if options and options.minWidth then width = math.max(options.minWidth, anchor:GetWidth()) end
    local intro = MenuIntro(menu, options and options.intro, width) + MenuCreate(menu, entries.create, width)
    menu.scroll:SetShown(y > 0)
    menu.scroll:SetPoint("TOPLEFT", 6, -6 - intro)
    local viewport = math.min(math.max(28, (options and options.maxHeight or 320) - intro), y)
    if grid and y > viewport then width = width + style.scrollGutter end
    menu:SetSize(width, viewport + intro + 12)
    W.SizeMenuContent(menu.scroll, width - 12, y, viewport)
    menu.scroll:SetVerticalScroll(0)
    for index = #entries + 1, #menu.rows do menu.rows[index]:Hide() end
    menu:Show()
    if keepAnchor and anchor.PaintMenuState then anchor:PaintMenuState() end
end

function W.Targets(entries, callback, choosingRules, labels)
    local dialog = W.targets
    if not dialog then
        dialog = W.Window("KongConfigTargets", UIParent, "Copy to frames", 440, 420)
        dialog:SetFrameStrata("FULLSCREEN_DIALOG"); dialog:SetFrameLevel(350)
        dialog.scroll = W.Scroll(dialog)
        dialog.scroll:SetPoint("TOPLEFT", 20, -style.window.childBodyTop); dialog.scroll:SetPoint("BOTTOMRIGHT", -20, 66)
        dialog.rows, dialog.values = {}, {}
        dialog.accept = W.Action(dialog, "Review transfer", 126, function()
            local selected, pending = {}, dialog.callback
            for index, entry in ipairs(dialog.entries) do if dialog.values[index] then selected[#selected + 1] = entry end end
            dialog:Hide()
            if pending then pending(selected) end
        end)
        dialog.accept:SetPoint("BOTTOMRIGHT", -27, 22)
        dialog.cancel = W.Action(dialog, "Cancel", 90, function() dialog:Hide() end)
        dialog.cancel:SetPoint("RIGHT", dialog.accept, "LEFT", -22, 0)
        dialog:SetScript("OnHide", function(self) self.callback, self.entries = nil, nil end)
        W.Popup(dialog)
        W.targets = dialog
    end
    dialog.title:SetText(labels and labels.title or (choosingRules and "Choose rules to add" or "Copy to frames"))
    dialog.accept.label:SetText(labels and labels.accept or (choosingRules and "Continue" or "Review transfer"))
    dialog.callback, dialog.entries, dialog.values = callback, entries, {}
    for index, entry in ipairs(entries) do
        local row = dialog.rows[index]
        if not row then
            row = W.Check(dialog.scroll.content, "", false)
            row.label:SetPoint("RIGHT", dialog.scroll.content, "RIGHT", -6, 0)
            dialog.rows[index] = row
        end
        row:SetPoint("TOPLEFT", 0, -(index - 1) * 32)
        row.label:SetText(entry.label)
        row:Measure(dialog:GetWidth() - 2 * 18 - style.scrollGutter)
        dialog.values[index] = choosingRules == true
        row:SetChecked(dialog.values[index])
        row.onToggle = function(checked)
            dialog.values[index] = checked
            local any = false
            for _, enabled in pairs(dialog.values) do if enabled then any = true; break end end
            dialog.accept:SetEnabled(any)
        end
        row:Show()
    end
    for index = #entries + 1, #dialog.rows do dialog.rows[index]:Hide() end
    dialog:SetHeight(math.min(420, 124 + math.max(1, #entries) * 32))
    dialog.scroll.content:SetHeight(math.max(1, #entries * 32))
    dialog.scroll:SetVerticalScroll(0)
    dialog.accept:SetEnabled(choosingRules == true and #entries > 0)
    dialog:Show()
end
