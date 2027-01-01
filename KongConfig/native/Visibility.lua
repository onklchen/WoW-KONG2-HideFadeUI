-- Edit frame visibility options and mouseover areas.
local _, UI = ...
local M, W, L, style = UI.Model, UI.Controls, UI.Layout, UI.Style
local G, B = UI.MouseoverGroups, UI.Behavior
local V = {}
UI.Visibility = V
local defaultPadding = 10
local mapHelp = "Minimap only supports hiding without fading."

local function SelectedOption()
    local entry = UI.selected
    return entry and not entry.defaults and M.api.RelationshipOption
        and M.api.RelationshipOption(entry.region, entry.index)
end
local meterText = {"Link Meter Windows",
    "Mouseover includes all session windows, even those opened later. Windows with their own rules stay separate."}
local relationshipText = {
    minimapButtons = {"Fade Minimap Buttons",
        "Show addon buttons while you hover over the map or a linked button."},
    linkChatParts = {"Link Chat Parts",
        "Fade this window's tab, buttons and inactive input with it. Main Chat also includes docked windows. Separately configured frames keep their rules."},
    linkMeterParts = {"Link Details! Parts",
        "Fade the rows and mouse overlay of this Details! window with it. Separate settings take priority."},
    independentPet = {"Independent Pet",
        "Use the Pet Frame's own visibility settings. When off, it follows the Player Frame unless an active Pet Frame rule overrides it."},
    independentToT = {"Independent ToT",
        "Use Target of Target's own visibility settings. When off, it follows the Target Frame unless an active Target of Target rule overrides it."},
    linkPartyLayouts = {"Link Party Layouts",
        "Use these rules for both party layouts. Separate raid-style party settings are kept and resume when unlinked."},
}

local labels = {
    alphaIn = "Shown alpha (%)", alphaOut = "Hidden alpha (%)", secondsIn = "Fade in (s)",
    secondsOut = "Fade out (s)", secondsTillOut = "Fade Out Delay (s)",
}

local timeLimits = {
    secondsIn = {slider = 3, input = 30},
    secondsOut = {slider = 5, input = 30},
    secondsTillOut = {slider = 10, input = 60},
}

local rangeHelp = {
    alphaIn = "How visible the frame is when shown. Lower this to see more of the game through it.",
    alphaOut = "How much of the frame remains visible when hidden. Move the slider all the way left to make it disappear completely.",
    secondsIn = "A shorter fade makes the frame appear faster. A longer fade brings it into view more gradually.",
    secondsOut = "How quickly the frame fades to its hidden opacity. A longer fade makes the change more gradual.",
    secondsTillOut = "How long the frame stays visible before fading out. A short delay helps prevent flickering when a condition changes briefly.",
}

local function Grid(parent)
    local grid = W.Frame("Frame", parent)
    grid.ranges = {}
    for index, field in ipairs(M.fadeFields) do
        local range = W.Range(grid)
        range.startRow = field == "secondsTillOut"
        grid.ranges[index] = range
    end
    return grid
end

local function LayoutRange(range, width)
    return range:Layout(width, range.config and range.config.global)
end

local function LayoutGrid(grid, width, columns)
    grid:SetWidth(width)
    local rows = grid.visible or grid.ranges
    local height = L.Grid(rows, #rows, width, columns, LayoutRange)
    grid:SetHeight(height)
    return height
end
-- Omit hidden alpha rows from layout and lock their callbacks without touching saved values.
local function ConfigureGrid(grid, defaults)
    local record = UI.draft.record
    local frameValues, source = (UI.followRecord or record).TriggerDefaults, grid.source
    local inherited = source == frameValues and defaults or frameValues
    local map = M.MapSelection()
    grid.visible = map and {} or nil
    for index, field in ipairs(M.fadeFields) do
        local limits = timeLimits[field]
        local alpha = not limits
        local min = field == "alphaIn" and (frameValues.alphaOut or defaults.alphaOut) or 0
        local max = field == "alphaOut" and (frameValues.alphaIn or defaults.alphaIn)
            or limits and limits.slider or 1
        local locked = map and alpha
        local range = grid.ranges[index]
        range:SetShown(not locked)
        if map and not locked then grid.visible[#grid.visible + 1] = range end
        range:Configure({
            source = source, label = map and field == "secondsTillOut" and "Hide Delay (s)" or labels[field],
            help = locked and mapHelp or map and field == "secondsTillOut" and "Wait this long before hiding." or rangeHelp[field],
            value = locked and 1 or rawget(source, field), locked = locked or UI.followRecord ~= nil,
            inherited = inherited[field] or defaults[field], global = UI.selected.defaults,
            inheritLabel = source == frameValues and "Default Visibility" or "this frame's Visibility settings",
            inputMax = limits and limits.input,
            min = locked and 0 or min, max = locked and 1 or max, alpha = alpha,
            change = function(value) if not locked and not UI.followRecord then source[field] = value; UI.MarkDirty() end end,
        })
    end
end

V.NewFadeGrid, V.LayoutFadeGrid, V.ConfigureFadeGrid = Grid, LayoutGrid, ConfigureGrid

local function LayoutSection(section, width, columns)
    section:SetWidth(width)
    local height = L.Stack(section.blocks, width, columns)
    section:SetHeight(height)
    return height
end

local function LayoutScope(button, width)
    button:SetWidth(L.ColumnWidth(width, 1))
    return button:GetHeight()
end

local function QuickHint(record)
    if M.api.UsesNativeRangeFade and M.api.UsesNativeRangeFade(UI.selected.region) then
        return "Blizzard manages this member's opacity for range. Configure the whole group on its container."
    end
    if M.api.UsesLinkedPartyFade and M.api.UsesLinkedPartyFade(UI.selected.region) then
        return "This layout currently uses the Party Frames settings."
    end
    if record.justHide then
        if record.managementEnabled == false then return "Enable frame management and Apply to hide this frame." end
        if not M.api.Enabled() then return "Hiding resumes when Kong is enabled." end
        local restriction = UI.selected.region and M.api.HideStatus(UI.selected.region)
        return restriction
    end
end

local function Changed()
    if UI.followRecord or UI.draft.record.followGroup then UI.RenderPanel() else V.Render() end
    UI.MarkDirty()
    UI.Picker.RefreshConfigHighlight()
end

local function MeasureFrame(region)
    if not region or not M.api.MouseoverAreaSpace then return end
    local left, bottom, width, height = UI.Picker.Bounds(region, true)
    if not left then return end
    local ok, originX, originY, screenWidth, screenHeight = pcall(M.api.MouseoverAreaSpace)
    if not ok or not screenWidth then return end
    return {x = left - originX, y = bottom - originY, w = width, h = height,
        screenWidth = screenWidth, screenHeight = screenHeight}
end

local function FrameArea(frame, padding)
    if not frame then return end
    local pad = padding or defaultPadding
    local screenWidth, screenHeight = frame.screenWidth, frame.screenHeight
    local x, y = math.max(0, frame.x - pad), math.max(0, frame.y - pad)
    local right = math.min(screenWidth, frame.x + frame.w + pad)
    local top = math.min(screenHeight, frame.y + frame.h + pad)
    if right <= x or top <= y then return end
    return {x = x / screenWidth, y = y / screenHeight, w = (right - x) / screenWidth,
        h = (top - y) / screenHeight, padding = padding}
end

-- Keep preview coordinates out of the draft. The core measures its own layout.
function V.UpdateExtendedArea()
    local entry, draft = UI.selected, UI.draft
    if not UI.window or not UI.window:IsShown() or UI.window.fullLayout or not entry or not entry.region
        or not draft or UI.removals[UI.EntryKey(entry)] then return end
    local record = draft.record
    if M.MapSelection() and not record.minimapHide then return end
    if not record.mouseoverArea or record.justHide or record.managementEnabled == false then return end
    return FrameArea(MeasureFrame(entry.region), record.mouseoverArea.padding)
end

local function ToggleExtendedArea(checked)
    UI.FlushEdits()
    UI.draft.record.mouseoverArea = checked and {padding = defaultPadding} or nil
    Changed()
end

local function SetAreaPadding(value)
    local area = UI.draft.record.mouseoverArea
    if not area then return false, "Enable Extend Mouseover Area first." end
    if area.padding ~= value then
        area.padding = value
        UI.MarkDirty()
        UI.Picker.RefreshConfigHighlight()
    end
    return true
end

-- Membership stays local even when a group supplies the display rules.
local function MembershipChoices()
    local draft, joined, items = UI.draft, {}, {}
    for _, id in ipairs(draft.groups) do joined[id] = true end
    local function Change(id, add)
        if UI.draft ~= draft then return end
        UI.FlushEdits()
        if add then
            draft.groups[#draft.groups + 1] = id
            table.sort(draft.groups)
        else
            for i, current in ipairs(draft.groups) do
                if current == id then table.remove(draft.groups, i); break end
            end
            G.Keep(id)
        end
        G.Join(draft.record, id, add)
        G.CheckForce(draft)
        UI.MarkDirty()
        UI.RefreshList()
        UI.RenderPanel()
    end
    for _, choice in ipairs(G.Choices()) do
        local id = choice.id
        items[#items + 1] = {label = choice.name:gsub("|", "||"), selected = joined[id],
            help = joined[id] and "Leave this group." or "Join this group.",
            action = function() Change(id, not joined[id]) end}
    end
    items.create = function(name)
        if UI.draft ~= draft then return end
        local id, reason = G.AvailableName(name)
        if not id then UI.Status(reason); return end
        W.ClosePopups()
        G.Keep(id)
        Change(id, true)
    end
    return items
end

local function SelectScope(scope, draft)
    if draft ~= UI.draft then return end
    UI.FlushEdits()
    W.ClosePopups()
    V.scope = scope
    V.Render()
end

local function ScopeChoices()
    local draft = UI.draft
    if not draft or UI.selected.defaults then return {} end
    local items = {
        {label = "Default Visibility", selected = V.scope == nil,
            action = function() SelectScope(nil, draft) end},
        {label = "MouseOver", selected = V.scope == "mouseover",
            action = function() SelectScope("mouseover", draft) end},
    }
    for _, item in ipairs(M.Rules(draft.record)) do
        local trigger = item.trigger
        if not UI.RuleLinks.ConditionOnly(trigger) and not (M.MapSelection() and M.api.MinimapRestricted(trigger.Condition)) then
            items[#items + 1] = {label = M.Summary(M.RuleCondition(trigger)), selected = V.scope == trigger,
                action = function() SelectScope(trigger, draft) end}
        end
    end
    return items
end

local function LayoutToggle(toggle, width)
    local label = toggle.label
    local space = math.max(1, width - toggle:GetWidth() - 8)
    label:SetWordWrap(true)
    local height = math.max(toggle:GetHeight(), L.MeasureText(label, space))
    toggle:Measure(width)
    if height > toggle:GetHeight() then
        local point, parent, anchor, left, top = toggle:GetPoint()
        toggle:SetPoint(point, parent, anchor, left, top - (height - toggle:GetHeight()) / 2)
    end
    return height
end

local function LayoutToggles(actions, width, columns)
    actions:SetWidth(width)
    local count = #actions.items
    while count > 1 and not actions.items[count]:IsShown() do count = count - 1 end
    local height = L.Grid(actions.items, count, width, columns, LayoutToggle)
    actions:SetHeight(height)
    return height
end

local reasons = {
    managed = "Managed separately in Kong",
    moved = "Outside the minimap",
    fading = "Already using mouseover fading",
    protected = "Protected",
    blocked = "Restricted or unreadable",
}

-- Show the committed inventory only on hover. Never pass a region to
-- the tooltip or allow an addon name to introduce WoW formatting.
local function MapTooltip(toggle)
    if V.quick.relationshipOption ~= "minimapButtons" then return toggle.help end
    local linked, skipped, _, details = M.api.MinimapButtonStatus(UI.selected.region, toggle.sourceKey)
    if not linked then return toggle.help end
    local lines = {}
    for _, item in ipairs(details) do
        local name = item.name or "Unnamed frame"
        name = name:gsub("|", "||"):gsub("%c", " ")
        lines[#lines + 1] = name .. " · " .. reasons[item.reason]
    end
    table.sort(lines)
    local counts = linked .. " linked · " .. skipped .. " skipped"
    if linked + skipped == 0 then lines[1] = "No buttons or controls available." end
    return toggle.help .. "\n\n" .. counts .. (#lines > 0 and "\n" .. table.concat(lines, "\n") or "")
end

local function FollowChoices()
    local draft = UI.draft
    local items = {}
    for _, id in ipairs(draft.groups) do
        if G.Name(id) then
            items[#items + 1] = {help = not G.State(id) and "Enable group visibility and follow this group." or nil,
                label = G.Name(id):gsub("|", "||") .. (G.State(id) and "" or " (inactive)"), selected = id == draft.record.followGroup,
                action = function() if draft == UI.draft then G.Follow(id) end end}
        end
    end
    return items
end

local function BindFollow(quick, record)
    local id = record.followGroup
    local active = id and G.Active(UI.draft)
    local member = id ~= nil or #UI.draft.groups > 0
    local available = not record.justHide and member
    quick.follow:SetShown(member)
    quick.follow:SetEnabled(available)
    quick.source:SetEnabled(available)
    quick.follow:SetChecked(active ~= nil)
    quick.source:SetShown(quick.follow:IsShown())
    quick.source:SetCaption(id and ((G.Name(id) or id):gsub("|", "||") .. (active and "" or " (inactive)")) or "None")
    return active
end

local function MapScopes()
    local draft = UI.draft
    local function Choice(label, value)
        return {label = label, selected = draft.record.minimapHide == value, action = function()
            if draft ~= UI.draft or not draft.record.minimapHide then return end
            UI.FlushEdits()
            draft.record.minimapHide = value
            Changed()
        end}
    end
    return {Choice("Minimap only", "container"), Choice("Entire Cluster", "cluster")}
end

-- IM Style belongs to WoW. Read the setting again on every click, including
-- after focus changes. Blizzard may clear a draft when it rebuilds chat.
local function ChatStyle()
    if not Settings or not Settings.GetValue then return end
    local ok, value = pcall(Settings.GetValue, "chatStyle")
    if ok and not M.lib.IsSecretValue(value) and (value == "im" or value == "classic") then
        return value
    end
end

local function CanChangeStyle()
    if not (Settings and Settings.SetValue and ChatFrameUtil and ChatFrameUtil.GetActiveWindow) then return false end
    local ok, active = pcall(ChatFrameUtil.GetActiveWindow)
    return ok and not M.lib.IsSecretValue(active) and active == nil
end

local function RefreshStyle(check)
    local value = ChatStyle()
    check:SetChecked(value == "im")
    check:SetEnabled(value ~= nil and CanChangeStyle())
end

local function ChangeStyle(on)
    local check = V.quick.im
    local value = on and "im" or "classic"
    local old = ChatStyle()
    if old and old ~= value and CanChangeStyle() then
        local ok = pcall(Settings.SetValue, "chatStyle", value)
        if not ok or ChatStyle() ~= value then
            UI.Status("Could not change the WoW chat style.")
        elseif M.lib.Client.isClassicEra and ChatFrameUtil.UpdateChatFrames and CanChangeStyle() then
            -- Modern clients already do this in their chatStyle callback.
            if not pcall(ChatFrameUtil.UpdateChatFrames) then UI.Status("Chat style changed. Reload the UI to refresh chat.") end
        end
    end
    RefreshStyle(check)
end

-- Keep listeners only while the Behavior tab displays this setting.
local function WatchStyle(check)
    if check.chatListeners then return end
    local handles = {}
    check.chatListeners = handles
    local function refresh()
        if check.chatListeners == handles then RefreshStyle(check) end
    end
    local function listen(register, ...)
        if not register then return end
        local ok, handle = pcall(register, ...)
        if ok and handle then handles[#handles+1] = handle end
    end
    listen(Settings and Settings.SetOnValueChangedCallback, "chatStyle", refresh, check)
    if EventRegistry then
        listen(EventRegistry.RegisterCallbackWithHandle, EventRegistry, "ChatFrame.OnEditBoxFocusGained",
            function() check:SetEnabled(false) end, check)
        -- FocusLost fires before Blizzard clears its active edit box.
        listen(EventRegistry.RegisterCallbackWithHandle, EventRegistry, "ChatFrame.OnEditBoxFocusLost",
            function() if C_Timer and C_Timer.After then C_Timer.After(0, refresh) else refresh() end end, check)
        listen(EventRegistry.RegisterFrameEventAndCallbackWithHandle, EventRegistry, "CVAR_UPDATE",
            function(_, name) if not M.lib.IsSecretValue(name) and name == "chatStyle" then refresh() end end, check)
    end
    refresh()
end

local function UnwatchStyle(check)
    if not check.chatListeners then return end
    for _, handle in ipairs(check.chatListeners) do handle:Unregister() end
    check.chatListeners = nil
end

local function Build(parent)
    V.frame = W.Frame("Frame", parent)

    local quick = W.Frame("Frame", V.frame)
    V.quick = quick
    V.mapNotice = W.Label(V.frame, mapHelp, "help")
    quick.native = W.Check(quick, "Hide Instead of Fade", false, function(on)
        UI.FlushEdits()
        local record = UI.draft.record
        record.minimapHide = on and "container" or nil
        if on and not M.Mouseover(record) then
            record[#record + 1] = {Condition = M.Root(M.Node("Frame has Mouse Focus"))}
            record.mouseoverEnabled = true
        end
        UI.MarkDirty()
        if UI.window.tabs then UI.RenderPanel() else V.Render() end
        UI.Picker.RefreshConfigHighlight()
    end, "Off keeps the minimap visible. Turn on to use mouseover and conditions.")
    local special = W.Frame("Frame", V.frame)
    V.special = special
    special.map = W.Section(special, "Minimap Settings")
    special.chat = W.Section(special, "Chat Settings")
    local left, right = W.Frame("Frame", special), W.Frame("Frame", special)
    special.left, special.right = left, right
    quick.scopeLabel = W.Label(right, "Conditionally Hide:")
    quick.scope = W.Dropdown(right, style.formColumnMaximum, MapScopes, "Minimap only",
        "Hide just the map or include the surrounding controls.", "compact")
    quick.heading = W.Section(quick, "Frame Behavior")
    quick.help = W.Label(quick, "", "help")
    quick.actions = W.Frame("Frame", quick)
    quick.hide = W.Check(quick.actions, "Always Hidden", false, function(checked)
        UI.FlushEdits()
        UI.draft.record.justHide = checked
        if UI.window.tabs then UI.MarkDirty(); UI.RenderPanel() else Changed() end
    end, "Hide this frame without fading. Its rules and mouseover settings stay saved but won't run.\n\nSome frames can only be made transparent and may still block clicks.")
    local function ChangeLink(checked)
        if not quick.relationshipOption then return end
        UI.FlushEdits()
        UI.draft.record[quick.relationshipOption] = checked
        Changed()
    end
    quick.standardLink = W.Check(quick.actions, "", false, ChangeLink)
    quick.specialLink = W.Check(left, "", false, ChangeLink)
    quick.override = W.Check(quick.actions, "Override Alpha Control", false, function(checked)
        UI.FlushEdits()
        UI.draft.record.detailsOverrideAlpha = checked
        Changed()
    end, "Other addons can no longer dim this frame using SetAlpha. Kong controls its opacity. Other addons can still hide or show it.")
    quick.controls = W.Check(left, "Fade Minimap Controls", false, function(checked)
        UI.FlushEdits()
        UI.draft.record.minimapControls = checked
        Changed()
    end, "Show map controls, mail and queue icons only on mouseover.")
    quick.chatControls = W.Check(left, "Fade Chat Controls", false, function(on)
        if quick.relationshipOption ~= "linkChatParts" or not UI.draft.record.linkChatParts then return end
        UI.FlushEdits()
        UI.draft.record.fadeChatControls = on
        Changed()
    end, "Show side buttons on window or group mouseover. Includes Quick Join on the main chat window when available. Focused input stays visible. Tabs follow the chat window. Requires Link Chat Parts.")
    quick.im = W.Check(right, "IM Style (WoW Setting)", false, ChangeStyle,
        "Switch between IM Style and Classic Style for all chat windows immediately. This WoW setting is independent of Apply and Revert. Finish typing first.")
    quick.im:Hide()
    quick.im:HookScript("OnShow", WatchStyle)
    quick.im:HookScript("OnHide", UnwatchStyle)
    for _, toggle in ipairs({quick.hide, quick.override, quick.chatControls, quick.im}) do
        toggle.normalHelp = toggle.help
        if toggle.SetMotionScriptsWhileDisabled then toggle:SetMotionScriptsWhileDisabled(true) end
    end
    quick.actions.items = {quick.hide, quick.override, quick.standardLink}
    quick.specialLink.sourceKey, quick.controls.sourceKey = "minimapButtons", "minimapControls"
    quick.specialLink.TooltipText, quick.controls.TooltipText = MapTooltip, MapTooltip
    left.blocks = {
        {frame = quick.specialLink, layout = LayoutToggle},
        {frame = quick.controls, layout = LayoutToggle},
        {frame = quick.chatControls, layout = LayoutToggle},
    }
    right.blocks = {
        {frame = quick.im, layout = LayoutToggle},
        {frame = quick.scopeLabel, layout = L.MeasureText},
        {frame = quick.scope, role = "related", layout = LayoutScope},
    }
    local grouping = W.Frame("Frame", V.frame)
    V.grouping = grouping
    grouping.heading = W.Section(grouping, "Frame Grouping")
    quick.follow = W.Check(grouping, "Follow Group Visibility", false, function(on)
        if not on then G.Follow(nil); return end
        quick.follow:SetChecked(false)
        W.Menu(quick.source, FollowChoices(), nil, nil, {keepAnchor = true, minWidth = style.dropdown.menuMinimum})
    end, "Follow one group's rules. This also enables visibility for that group. Always Hidden pauses following.")
    quick.source = W.Dropdown(grouping, style.formColumnMaximum, FollowChoices, "None", "Choose one group or use local rules.", "compact")
    quick.blocks = {
        {frame = quick.heading, role = "heading", layout = L.MeasureSection},
        {frame = quick.native, layout = LayoutToggle},
        {frame = quick.actions, layout = LayoutToggles},
        {frame = quick.help, role = "related", layout = L.MeasureText},
    }

    local mouse = W.Frame("Frame", V.frame)
    V.mouse = mouse
    mouse.heading = W.Section(mouse, "Mouse Over")
    mouse.hover = W.Check(mouse, "Show on Mouse Over", false, function(checked)
        UI.FlushEdits()
        local record = UI.draft.record
        record.mouseoverEnabled = checked
        if checked then
            record.justHide = false
            if not M.Mouseover(record) then record[#record + 1] = {Condition = M.Root(M.Node("Frame has Mouse Focus"))} end
        end
        Changed()
    end, "Reveal the frame while hovering over it. Adjust the fade in Visibility.")
    mouse.extend = W.Check(mouse, "Extend Mouseover Area", false, ToggleExtendedArea,
        "Include empty space inside the frame and an optional margin. Updates after layout changes. Other windows can block it.")
    for _, toggle in ipairs({quick.hide, quick.standardLink, quick.specialLink, quick.controls, quick.override, quick.chatControls, quick.im, mouse.hover, mouse.extend}) do
        toggle.dimLabelWhenOff = true
    end
    mouse.padding = W.Range(mouse, true)
    local groups = W.Frame("Frame", grouping)
    V.groups = groups
    groups.heading = W.Label(groups, "Mouseover Groups")
    groups.input = W.Dropdown(groups, style.formColumnMaximum, MembershipChoices,
        "None", "Select a group to join or leave it.", "compact")
    mouse.blocks = {
        {frame = mouse.heading, role = "heading", layout = L.MeasureSection},
        {frame = mouse.hover, layout = LayoutToggle},
        {frame = mouse.extend, layout = LayoutToggle},
        {frame = mouse.padding, role = "related", inset = style.sectionInset, layout = LayoutRange},
    }

    local values = W.Frame("Frame", V.frame)
    V.values = values
    values.heading = W.Section(values, "Override Default Visibility")
    values.help = W.Label(values, "", "help")
    values.select = W.Dropdown(values, style.formColumnMaximum, ScopeChoices, "Default Visibility",
        "Choose which visibility overrides to edit.", "compact")
    values.grid = Grid(values)
    values.add = W.Action(values, "Add mouseover reveal", 168, function()
        UI.FlushEdits()
        local record = UI.draft.record
        if not M.Mouseover(record) then
            record[#record + 1] = {Condition = M.Root(M.Node("Frame has Mouse Focus"))}
            Changed()
        end
    end, nil, 27)

    values.blocks = {
        {frame = values.heading, role = "heading", layout = L.MeasureSection},
        {frame = values.select, layout = LayoutScope},
        {frame = values.help, role = "intro", layout = L.MeasureText},
        {frame = values.add},
        {frame = values.grid, layout = LayoutGrid},
    }
end

local function RenderGroups()
    local names = {}
    for _, id in ipairs(UI.draft.groups) do
        local name = G.Name(id)
        if name then names[#names + 1] = name:gsub("|", "||") end
    end
    V.groups.input:SetCaption(#names > 0 and table.concat(names, ", ") or "None")
end

-- Keep frame diagnostics visible while the group owns the disabled local rule sections.
function V.Refresh()
    if not V.frame or not V.frame:IsShown() then return end
    local quick, mouse, record = V.quick, V.mouse, UI.draft.record
    if quick:IsShown() then
        local map = quick.relationshipOption == "minimapButtons"
        local hint = not map and QuickHint(record) or nil
        quick.help:SetText(hint or "")
        quick.help:SetShown(hint ~= nil)
        local area = record.mouseoverArea
        mouse.padding:SetShown((map or not record.justHide) and mouse.extend:IsShown() and area ~= nil)
        if mouse.padding:IsShown() then
            mouse.padding:Configure({
                source = record, label = "", value = area.padding,
                help = "Set how far the mouseover area extends on each side, in UI units. A larger area makes the frame easier to reveal.",
                inherited = defaultPadding, min = 0, max = 100, global = true,
                unit = "UI units", sliderStep = 1, emptyResets = true, change = SetAreaPadding,
                locked = map and not record.minimapHide,
            })
        end
    end
    local grid = V.values.grid
    if V.values:IsShown() and grid.source then ConfigureGrid(grid, M.api.Defaults()) end
end

local function LayoutGrouping(y, width, cell, split, gap)
    local section, quick = V.grouping, V.quick
    L.Place(section, 0, y, width)
    L.Place(section.heading, 0, 0)
    -- Both dropdowns share a baseline even if either label wraps.
    local start = L.MeasureSection(section.heading, width) + L.StackGap("heading", "field")
    local groups, follow = V.groups, quick.follow
    L.Place(groups, 0, start, cell)
    local labelHeight = L.MeasureText(groups.heading, cell)
    local toggleHeight = follow:IsShown() and follow:GetHeight() or 0
    local h = math.max(labelHeight, toggleHeight)
    if follow:IsShown() then
        local x = split and cell + style.columnGap or 0
        local y = start + (split and 0 or h + style.fieldGap + groups.input:GetHeight() + gap)
        L.Place(follow, x, y)
        local measured = LayoutToggle(follow, cell)
        if split then h = math.max(h, measured) end
        L.Place(quick.source, x, y + (split and h or measured) + style.fieldGap)
        LayoutScope(quick.source, cell)
        toggleHeight = y - start + (split and h or measured) + style.fieldGap + quick.source:GetHeight()
    end
    L.Place(groups.heading, 0, (h-labelHeight)/2)
    L.Place(groups.input, 0, h + style.fieldGap)
    local first = h + style.fieldGap + LayoutScope(groups.input, cell)
    groups:SetHeight(first)
    local height = math.max(first, toggleHeight)
    section:SetHeight(start + height)
    return start + height
end

-- Stack each column independently. On narrow windows the second column
-- moves below the first without separating a switch from its dependency.
local function LayoutSpecial(y, width, cell, split, gap)
    local section = V.special
    L.Place(section, 0, y, width)
    L.Place(section.heading, 0, 0)
    local start = L.MeasureSection(section.heading, width) + L.StackGap("heading", "field")
    L.Place(section.left, 0, start)
    local left = LayoutSection(section.left, cell, 1)
    local offset = split and 0 or left + gap
    L.Place(section.right, split and cell + style.columnGap or 0, start + offset)
    local right = LayoutSection(section.right, cell, 1)
    local height = start + math.max(left, right + offset)
    section:SetHeight(height)
    return height
end

function V.Layout(width, columns)
    if UI.groupView and V.mouse:IsShown() then
        L.Place(V.mouse, 0, 0)
        local y = LayoutSection(V.mouse, width, 1) + style.verticalSpacing.section
        L.Place(B.frame, 0, y)
        local height = y + B.Layout(width)
        V.frame:SetHeight(height)
        return height
    end
    if not V.quick:IsShown() then
        L.Place(V.values, 0, 0)
        local height = LayoutSection(V.values, width, columns)
        V.frame:SetHeight(height)
        return height
    end
    -- Span both columns so the map notice stays above all controls.
    local gap = style.verticalSpacing.section
    local y = 0
    if V.mapNotice:IsShown() then
        L.Place(V.mapNotice, 0, 0)
        V.mapNotice:SetWordWrap(columns ~= 2)
        y = L.MeasureText(V.mapNotice, width) + gap
    end
    local split = columns == 2 and V.mouse:IsShown()
    local cell = split and L.ColumnWidth(width, columns) or width
    L.Place(V.quick, split and cell + style.columnGap or 0, y)
    local top = LayoutSection(V.quick, cell, 1)
    if V.mouse:IsShown() then
        L.Place(V.mouse, 0, y + (split and 0 or top + gap))
        local mouseHeight = LayoutSection(V.mouse, cell, 1)
        top = split and math.max(top, mouseHeight) or top + gap + mouseHeight
    end
    y = y + top
    if V.special:IsShown() then
        y = y + gap
        y = y + LayoutSpecial(y, width, cell, split, gap)
    end
    if V.grouping:IsShown() then
        y = y + gap
        y = y + LayoutGrouping(y, width, cell, split, gap)
    end
    if B.frame:IsShown() then
        L.Place(B.frame, 0, y + gap)
        y = y + gap + B.Layout(width)
    end
    V.frame:SetHeight(y)
    return y
end

local function BindRelationship(quick, record, option)
    local text = option and relationshipText[option]
    local meter = option == "linkMeterParts" and ((UI.selected.region and UI.selected.region == _G.DamageMeter)
        or UI.selected.index == "DamageMeter" or UI.selected.index == '["DamageMeter"]')
    if meter then text = meterText end
    quick.relationshipOption = option
    quick.relationship:SetShown(text ~= nil)
    if text then
        quick.relationship.label:SetText(text[1])
        quick.relationship.help = text[2]
        if option == "linkPartyLayouts" and record[option] == nil and not UI.selected.temporary then
            quick.relationship.help = text[2] .. " This saved entry uses legacy inheritance until the switch is changed."
        end
        quick.relationship:SetChecked(record[option] == true)
    end
end

-- Paint frame-specific restrictions without changing stored switches.
-- IM Style reflects the live client even while the frame draft is dirty.
local function BindSpecial(quick, record, option, map)
    local chat = option == "linkChatParts"
    local specific = map or chat
    quick.actions:SetShown(not map)
    quick.standardLink:SetShown(not specific and option ~= nil)
    quick.relationship = specific and quick.specialLink or quick.standardLink
    V.special.map:SetShown(map)
    V.special.chat:SetShown(chat)
    V.special.heading = map and V.special.map or V.special.chat
    quick.chatControls:SetShown(chat)
    quick.chatControls:SetChecked(record.fadeChatControls == true)
    quick.chatControls:SetEnabled(record.linkChatParts == true and not record.justHide)
    quick.im:SetShown(chat)
    if chat then RefreshStyle(quick.im) end
    quick.native:SetShown(map)
    quick.native:SetChecked(map and record.minimapHide ~= nil)
    quick.scopeLabel:SetShown(map)
    quick.scope:SetShown(map)
    quick.scope:SetEnabled(map and record.minimapHide ~= nil)
    quick.scopeLabel:SetAlpha(record.minimapHide and 1 or .4)
    quick.scope:SetCaption(record.minimapHide == "cluster" and "Entire Cluster" or "Minimap only")
end

-- Ordinary and special sections have separate controls. Bind the current
-- one after choosing its column to avoid inheriting another frame's help.
local function BindToggles(quick, record, option, map)
    BindSpecial(quick, record, option, map)
    quick.hide:SetShown(not map)
    quick.hide:SetEnabled(not map)
    quick.hide.help = map and mapHelp or quick.hide.normalHelp
    quick.hide:SetChecked(not map and record.justHide == true)
    quick.controls:SetShown(map == true)
    quick.controls:SetChecked(map and record.minimapControls == true)
    quick.override:SetShown(not map)
    quick.override:SetEnabled(not map and not record.justHide)
    quick.relationship:SetEnabled(map or not record.justHide)
    quick.override.help = map and mapHelp or quick.override.normalHelp
    quick.override:SetChecked(not map and record.detailsOverrideAlpha == true)
    BindRelationship(quick, record, option)
end

-- A group owns the reveal rule. Each frame keeps its local hit geometry.
local function RenderBehavior(record, effective, option, map, fixed)
    local quick, mouse = V.quick, V.mouse
    local enabled = not fixed and (map or not record.justHide)
    local reveal = M.Mouseover(effective)
    mouse.hover:SetChecked(effective.mouseoverEnabled ~= false and reveal ~= nil)
    mouse.hover:Show()
    V.groups:SetShown(not UI.groupView)
    if UI.groupView then
        mouse.hover:SetEnabled(true)
        mouse.extend:Hide()
        mouse.padding:Hide()
        B.Render()
        UI.LayoutInspector()
        return
    end
    BindToggles(quick, record, option, map)
    local following = not fixed and BindFollow(quick, record)
    mouse.extend:SetShown(M.api.MouseoverAreaSpace ~= nil)
    mouse.extend:SetChecked(record.mouseoverArea ~= nil)
    mouse.extend:SetEnabled(enabled)
    if not fixed then RenderGroups() end
    mouse.hover:SetEnabled(enabled and not following)
    V.groups.input:SetEnabled(enabled)
    V.groups:SetAlpha(enabled and 1 or .5)
    B.Render()
    V.Refresh()
    UI.LayoutInspector()
end

-- Bind Behavior or Visibility to the current draft. Fade scope belongs to one
-- record, and a rule can own overrides only while it has its own action.
function V.Render()
    if not V.frame then Build(UI.window.detail.content) end
    local record, global = UI.draft.record, UI.selected.defaults
    local quick, mouse, values = V.quick, V.mouse, V.values
    if V.record ~= record then V.scope = nil end
    V.record = record
    V.frame:Show()
    local behavior = not global and UI.tab == "Behavior"
    local option = SelectedOption()
    local map = option == "minimapButtons"
    local fixed = map and not record.minimapHide
    V.mapNotice:SetShown(behavior and map)
    quick:SetShown(behavior and not UI.groupView)
    mouse:SetShown(behavior)
    V.special:SetShown(behavior and not UI.groupView and (map or option == "linkChatParts"))
    if behavior and not B.frame then B.Build(V.frame) end
    if B.frame then B.frame:SetShown(behavior) end
    values:SetShown(not behavior)
    values.heading:SetShown(not global)
    values.select:SetShown(not global and not fixed)
    V.grouping:SetShown(behavior and not UI.groupView and not fixed)
    local effective = UI.followRecord or record
    if behavior then return RenderBehavior(record, effective, option, map, fixed) end
    local source, caption, help = effective.TriggerDefaults, "Default Visibility",
        global and "These values apply to frames that inherit profile defaults."
            or "Turn a switch on to set a frame-specific value."
    if not global and not fixed and not UI.followRecord then
        local reveal = M.Mouseover(record)
        if V.scope == "mouseover" then
            source, caption = reveal, "MouseOver"
            help = record.mouseoverEnabled == false and "Mouseover reveal is off. Enable Show on Mouse Over in Behavior."
                or "Edit how the frame fades when hovered or when a mouseover group member is hovered."
        elseif V.scope then
            local chosen
            for _, item in ipairs(M.Rules(record)) do
                if item.trigger == V.scope and not UI.RuleLinks.ConditionOnly(item.trigger) then chosen = item.trigger; break end
            end
            V.scope = chosen
            if chosen then
                source, caption = chosen, M.Summary(M.RuleCondition(chosen))
                help = "Turn a switch on to give this rule its own value."
            end
        end
    end
    values.select:SetEnabled(not UI.followRecord)
    values.select:SetCaption(caption)
    values.select.help = caption .. "\nChoose which visibility overrides to edit."
    values.help:SetText(map and "Fade times apply only to buttons and controls. Hide Delay also applies to the minimap when hiding is enabled." or help)
    values.add:SetShown(source == nil)
    values.grid.source = source
    values.grid:SetShown(source ~= nil)
    V.Refresh()
    UI.LayoutInspector()
end

function V.Flush()
    if not V.values then return end
    if B.edit and B.edit:HasFocus() then B.edit:ClearFocus() end
    if V.mouse.padding.edit:HasFocus() then V.mouse.padding.edit:ClearFocus() end
    for _, range in ipairs(V.values.grid.ranges) do
        if range.edit:HasFocus() then range.edit:ClearFocus() end
    end
end

function V.Suspend()
    V.Flush()
    if V.frame then V.frame:Hide() end
end
