-- Lay out and refresh the selected frame's editing panels.
local _, UI = ...
local W, L, F = UI.Controls, UI.Layout, UI.Window
local V, R, G = UI.Visibility, UI.Rules, UI.MouseoverGroups
local style = UI.Style
local inset = style.canvasInset
local requiredWidth = 2 * math.max(style.quick.minimumColumn,
    math.max(W.RangeMinimumWidth(false), style.rules.parameterWidth) + style.sectionInset + style.rules.border)
    + style.columnGap
local active

function UI.InspectorTwoColumnWidth()
    return requiredWidth + style.reflowBuffer + F.inspectorWidthInsets
end

-- A separate display copy keeps disabled controls away from both drafts.
-- Membership, padding and feature switches remain on the selected frame.
local notice
local pulseOwner, pulseLabel
local function ResetPulse()
    if not pulseOwner then return end
    pulseOwner:SetScript("OnUpdate", nil)
    pulseLabel:SetTextColor(unpack(W.colors.text))
    if pulseOwner == notice then notice.title:SetTextColor(unpack(W.colors.text)) end
    pulseOwner, pulseLabel = nil, nil
end

-- Keep animation off the switch itself. Its OnUpdate already moves the knob.
local function Pulse(cover)
    ResetPulse()
    local reason = cover and cover.lockReason or UI.inspectorLock
    if not reason then return end
    local toggle = reason == "group" and G.enable or reason == "hidden" and V.quick.hide
        or reason == "map" and V.quick.native or V.quick.follow
    pulseOwner = reason == "follow" and notice or UI.window.detail.content
    pulseLabel = toggle.label
    local elapsed = 0
    pulseOwner:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed >= .55 then ResetPulse(); return end
        local t = math.sin(elapsed * math.pi / .55)
        local a, b = W.colors.text, W.colors.warning
        local r, g, blue = a[1]+(b[1]-a[1])*t, a[2]+(b[2]-a[2])*t, a[3]+(b[3]-a[3])*t
        if pulseOwner == notice then notice.title:SetTextColor(r,g,blue) end
        pulseLabel:SetTextColor(r,g,blue)
    end)
end

local reasons = {
    map = "Turn on Hide Instead of Fade to edit these settings.",
    hidden = "Turn off Always Hidden to edit these settings.",
    follow = "Edit the group or turn off Follow Group Visibility.",
    group = "Turn on Enable Group Visibility in Members to edit these settings.",
}

local function BindNotice(id)
    UI.followRecord = nil
    if notice then notice:Hide() end
    if not id then return end
    local source = G.Source(id)
    UI.followRecord = UI.Model.Copy(source.record)
    UI.followRecord.index = UI.draft.record.index
    if not notice then
        notice = W.Frame("Frame", UI.window.detail.content)
        notice.title = W.Label(notice, "Visibility controlled by Group")
        notice.message = W.Label(notice, "", "help")
        -- Use a constant link target. The escaped name is display text only.
        notice:SetHyperlinksEnabled(true)
        notice:SetScript("OnHyperlinkClick", function(self, target)
            if target == "konggroup:source" then UI.SelectGroups(self.id) end
        end)
        notice:SetScript("OnHide", ResetPulse)
    end
    notice.id = id
    local label = G.Name(id):gsub("|","||")
    local link = W.ColorText(W.colors.accent, "|Hkonggroup:source|h" .. label .. "|h")
    notice.message:SetText("This frame is taking its visibility and rules from the Mouseover Group " .. link .. ".")
    notice:Show()
end

local function TextWidth(label)
    return math.ceil((label.GetUnboundedStringWidth or label.GetStringWidth)(label))
end

local function LayoutNotice(width, wide)
    if not notice or not notice:IsShown() then return 0 end
    L.Place(notice, inset, 4, width)
    local title, message = notice.title, notice.message
    local offset = TextWidth(title) + 12
    local inline = wide and offset + TextWidth(message) + 2 <= width
    local x, y = inline and offset or 0, inline and 3 or 25
    L.Place(title, 0, 3)
    L.Place(message, x, y)
    local height = y + L.MeasureText(message, width - x) + 6
    notice:SetHeight(height)
    return height + 6
end

-- Catch clicks over disabled descendants, including labels outside the
-- checkbox hit rectangle. Keep the scrollbar and local controls reachable.
local function Lock(frame, locked, label, reason)
    if not frame then return end
    local cover = frame.followCover
    if locked and not cover then
        cover = W.Frame("Button", frame)
        frame.followCover = cover
        cover:SetFrameLevel(frame:GetFrameLevel()+40)
        cover:SetPoint("TOPLEFT")
        cover:SetPoint("BOTTOMRIGHT", label or frame, "BOTTOMRIGHT")
        cover:SetScript("OnMouseDown", Pulse)
        cover:HookScript("OnHide", ResetPulse)
        W.Tooltip(cover)
    end
    if cover then
        cover.lockReason = reason
        cover.help = reasons[reason or UI.inspectorLock]
        cover:SetShown(locked == true)
    end
end

-- Render and tab clicks must agree even after an external selection change.
function UI.TabLocked(name)
    return UI.inspectorLock and name ~= "Members" and (name ~= "Behavior" or UI.inspectorLock == "group")
end

local function BindLocks(window, view, fixed)
    for name, tab in pairs(window.tabs) do
        if fixed and name == "Conditions" then Lock(tab, true, nil, "map")
        else Lock(tab, UI.TabLocked(name)) end
    end
    if view == G then
        Lock(G.force, UI.inspectorLock == "group", G.force.label)
    elseif view == V and V.quick then
        local hidden = UI.inspectorLock == "hidden"
        local blocked = hidden or UI.inspectorLock == "follow"
        -- Local map locks leave the two independent member switches usable.
        Lock(V.mouse, fixed, nil, "map")
        Lock(V.special.right, fixed, nil, "map")
        Lock(V.mouse.hover, blocked, V.mouse.hover.label)
        Lock(UI.Behavior.frame, blocked)
        for _, check in ipairs({V.quick.override, V.quick.relationship, V.quick.follow, V.mouse.extend}) do
            Lock(check, hidden, check.label)
        end
        Lock(V.quick.source, hidden)
        Lock(V.groups, hidden)
    end
end

function UI.LayoutInspector()
    local window = UI.window
    if not window or not window.detail then return end
    local content = window.detail.content
    local width = math.max(1, content:GetWidth() - 2 * inset)
    content.twoColumns = L.Fits(width, requiredWidth, content.twoColumns == true)
    if not active then return end
    local height
    if active == V or active == R or active == G then
        local offset = LayoutNotice(width, content.twoColumns)
        L.Place(active.frame, inset, 4 + offset, width)
        height = active.Layout(width, content.twoColumns and 2 or 1) + 8 + offset
    else
        L.Place(window.noticeBox, 6, 6)
        height = L.MeasureText(window.noticeBox, width - 6) + 18
    end
    content:SetHeight(math.max(1, height))
    L.ClampScroll(window.detail)
end

function UI.SuspendInspector()
    if active == V then V.Suspend()
    elseif active == R then R.Suspend()
    elseif active == G then G.Suspend() end
    active = nil
end

-- Describe the selected draft, never sample the frame or evaluate conditions.
-- Only actionable rules count. The native policy releases excluded-only sets.
local function VisibilityMode(record, map)
    if map and not record.minimapHide then return "Always Visible" end
    if not map and record.justHide then return "Always Hidden" end
    if UI.followRecord then return "Group Controlled" end
    local model = UI.Model
    local hover, excluded
    for _, trigger in ipairs(record) do
        if not model.api.IsConditionOnly(trigger) then
            if model.IsMouseover(trigger) then
                hover = record.mouseoverEnabled ~= false
            elseif map and model.api.MinimapRestricted(trigger.Condition) then
                excluded = true
            else
                return "Rule-based Visibility"
            end
        end
    end
    if hover then return "Mouseover Only" end
    if map then return excluded and "Always Visible" or "Always Hidden" end
    local resting = record.TriggerDefaults.alphaOut or model.api.Defaults().alphaOut
    return resting == 0 and "Always Hidden" or "Always Visible"
end

-- One status label outside the switch hit area. Keep pending additions and
-- missing paths visible alongside the mode. Removal supersedes both.
local function FrameStatus(selection, record, removing)
    if removing then return "· Pending Removal", W.colors.warning end
    local disabled = record.managementEnabled == false
    local mode = disabled and "Currently disabled" or VisibilityMode(record, UI.Model.MapSelection())
    local issue = selection.loadIssue
    local detail = selection.temporary and "Pending addition - Apply to save"
        or issue and issue.message or not selection.region and "Not loaded"
    local tone = (disabled or issue) and W.colors.warning or selection.temporary and W.colors.pending or W.colors.muted
    return "· " .. mode .. (detail and " · " .. detail or ""), tone
end

function UI.UpdateInspector()
    -- Inline edits can change the mode without rebuilding the whole panel.
    if (active == V or active == R) and UI.draft and not UI.groupView and not UI.selected.defaults then
        local text, tone = FrameStatus(UI.selected, UI.draft.record)
        UI.window.path:SetText(text)
        UI.window.path:SetTextColor(unpack(tone))
    end
    if active == V then
        V.Refresh()
        UI.LayoutInspector()
    elseif active == R then
        R.UpdateStatus()
    end
end

-- Resolve one blocker for all controls. A remembered but disabled group
-- leaves local settings editable. Never redirect edits to a different owner.
local function BindAvailability(draft, globals, removing)
    ResetPulse()
    local enabled = UI.groupView and G.State(G.selected)
    local map = draft and UI.Model.MapSelection()
    local fixed = map and not draft.record.minimapHide
    local following
    UI.inspectorLock = nil
    if UI.groupView then
        if not enabled then UI.inspectorLock = "group" end
    elseif draft and not globals and not removing then
        if fixed then
            if UI.tab == "Conditions" then UI.tab = "Behavior" end
        elseif not map and draft.record.justHide then
            UI.inspectorLock = "hidden"
        elseif draft.record.followGroup then
            following = G.Active(draft)
            if following then UI.inspectorLock = "follow" end
        end
    end
    if UI.TabLocked(UI.tab) then UI.tab = UI.groupView and "Members" or "Behavior" end
    BindNotice(following)
    return enabled, fixed
end

-- Select one inspector view and suspend the old owner before rendering its
-- replacement. A removal or unreadable draft needs a notice instead of edit controls.
function UI.RenderPanel(resetScroll)
    if not UI.window then return end
    UI.Picker.RefreshConfigHighlight()
    if UI.window.fullLayout then return end
    local window, selection, draft = UI.window, UI.selected, UI.draft
    local removing = selection and UI.removals[UI.EntryKey(selection)]
    local issue = selection and selection.loadIssue
    local globals = selection and selection.defaults
    local nextView
    local enabled, fixed = BindAvailability(draft, globals, removing)
    if UI.groupView and UI.tab == "Members" then nextView = G
    elseif draft and not removing then nextView = (globals or UI.tab ~= "Conditions") and V or R end
    if active ~= nextView then UI.SuspendInspector() end
    active = nextView or true
    window.noticeBox:SetShown(nextView == nil)
    if UI.groupView then
        F.UpdateHeading(window, (G.Name(G.selected) or ""):gsub("|", "||"), "Mouse Over Group", nil, true, false,
            enabled == true)
    elseif not draft and issue then
        F.UpdateHeading(window, selection.label, removing and "· Pending Removal" or "Saved settings need repair",
            W.colors.warning, false, false, nil, nil, removing)
        window.noticeBox:SetText(removing and "Apply removes this saved entry. Revert keeps it." or issue.message)
        window.noticeBox:SetTextColor(unpack(W.colors.warning))
    elseif not draft then
        F.UpdateHeading(window, "Select a frame", "", nil, false, false)
        window.noticeBox:SetText("Select a managed frame, pick one in the game UI, or add a frame by name.")
        window.noticeBox:SetTextColor(unpack(W.colors.muted))
    elseif globals then
        local name = UI.Model.api.ProfileLabel()
        F.UpdateHeading(window, "Default Visibility", "Profile defaults - " .. name, nil, true, false)
    else
        local title = UI.Sidebar.FrameTitle(UI.PathLabel(draft.record.index))
        local path, tone = FrameStatus(selection, draft.record, removing)
        if removing then
            window.noticeBox:SetText("Click Apply to remove this frame's Kong settings. Kong normally resets its alpha to 1.\n\nClick Revert to keep the frame and discard all pending edits in this profile.")
            window.noticeBox:SetTextColor(unpack(W.colors.warning))
        end
        F.UpdateHeading(window, title, path, tone, removing == nil, removing == nil, nil, fixed, removing)
        window.management:SetChecked(not removing and draft.record.managementEnabled ~= false)
    end
    if nextView then
        nextView.Render()
        BindLocks(window, nextView, fixed)
    else BindLocks(window); UI.LayoutInspector() end
    if resetScroll then
        window.detail:SetVerticalScroll(0)
        L.ClampScroll(window.detail)
    end
end
