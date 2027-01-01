-- Filter and display frame entries and their pending changes.
local _, UI = ...
local M, S, W = UI.Model, UI.Storage, UI.Controls
local C = UI.FrameCatalog
local style, L = UI.Style, UI.Layout
local size = style.sidebar
local labelLeft, labelRight = 14, 8
local B = {headers = {}, rows = {}, groupRows = {}, groupCategory = "Mouse Over Groups",
    newCategory = "New Frames", recent = setmetatable({}, {__mode = "k"})}
UI.Sidebar = B
local combined = "Status Bars & Menus"
B.categories = {"Action Bars", "Unit Frames", combined, "Minimap & Widgets", "Quests & Objectives", "Chat", "Other"}
local valid = {}
for _, name in ipairs(B.categories) do valid[name] = true end

local names = {}
local function Names(category, words)
    for name in words:gmatch("%S+") do names[name:lower()] = category end
end
Names("Action Bars", [[
    MainMenuBar MainActionBar BonusActionBarFrame OverrideActionBar PetActionBarFrame PetActionBar
    StanceBarFrame StanceBar ShapeshiftBarFrame PossessBarFrame ExtraActionBarFrame ExtraAbilityContainer
    ZoneAbilityFrame MultiBarBottomLeft MultiBarBottomRight MultiBarRight MultiBarLeft MultiBar5
    MultiBar6 MultiBar7 MultiCastActionBarFrame GamepadMainActionBarFrame
]])
Names("Unit Frames", [[
    PlayerFrame TargetFrame TargetFrameToT FocusFrame FocusFrameToT PetFrame PersonalResourceDisplayFrame
    PartyFrame CompactPartyFrame CompactRaidFrameContainer CompactRaidFrameManager BossTargetFrameContainer ArenaEnemyFrames
]])
Names(combined, [[
    StatusTrackingBarManager MainStatusTrackingBarContainer SecondaryStatusTrackingBarContainer MainMenuExpBar ReputationWatchBar HonorWatchBar
    ArtifactWatchBar ExperienceBar ExhaustionLevelFillBar CastingBarFrame PlayerCastingBarFrame PetCastingBarFrame
    TotemFrame MirrorTimer1 MirrorTimer2 MirrorTimer3 SwingTimerMainHandFrame SwingTimerOffHandFrame SwingTimerRangedFrame
]])
Names("Minimap & Widgets", [[
    Minimap MinimapCluster MinimapBackdrop MinimapZoneTextButton MinimapZoomIn MinimapZoomOut
    GameTimeFrame TimeManagerClockButton QueueStatusButton QueueStatusMinimapButton ZoneTextFrame SubZoneTextFrame
    UIWidgetTopCenterContainerFrame UIWidgetBelowMinimapContainerFrame UIWidgetPowerBarContainerFrame
    DurabilityFrame TalkingHeadFrame MiniMapTracking DamageMeter BuffFrame DebuffFrame DeadlyDebuffFrame ExternalDefensivesFrame TemporaryEnchantFrame
]])
Names("Quests & Objectives", [[
    ObjectiveTrackerFrame QuestWatchFrame WatchFrame QuestLogFrame QuestLogPopupDetailFrame QuestFrame
]])
Names("Chat", [[
    GeneralDockManager ChatFrameMenuButton ChatFrameChannelButton ChatAlertFrame QuickJoinToastButton
]])
Names(combined, [[
    MainMenuBarBackpackButton ContainerFrameCombinedBags MicroMenu MicroMenuContainer MicroButtonAndBagsBar BagBar BagsBar
    BagBarExpandToggle BackpackTokenFrame CharacterMicroButton SpellbookMicroButton TalentMicroButton AchievementMicroButton
    QuestLogMicroButton GuildMicroButton LFDMicroButton CollectionsMicroButton EJMicroButton StoreMicroButton
    MainMenuMicroButton HelpMicroButton CharacterFrame SpellBookFrame PlayerTalentFrame CollectionsJournal
    EncounterJournal FriendsFrame CommunitiesFrame GameMenuFrame
]])
-- Classify familiar frame names without resolving a live object. Exact entries
-- take priority over patterns for numbered frame families.
local function Known(name)
    if type(name) ~= "string" then return end
    name = name:lower()
    if names[name] then return names[name] end
    if name:match("^damagemeter") or name:match("^buffframe") or name:match("^debuffframe")
        or name:match("^buffbutton%d+$") or name:match("^debuffbutton%d+$") then return "Minimap & Widgets" end
    if name:match("^actionbutton%d+$") or name:match("^multibar%w+button%d+$") or name:match("^petactionbutton%d+$") or name:match("^stancebutton%d+$") then return "Action Bars" end
    if name:match("^partymemberframe%d+$") or name:match("^boss%d+targetframe$") or name:match("^arenaenemyframe%d+$")
        or name:match("^compactraidgroup%d+$") or name:match("^compactraidframe%d+$") then return "Unit Frames" end
    if name:match("^chatframe%d+$") or name:match("^chatframe%d+tab$") or name:match("^chatframe%d+editbox$") or name:match("^chatframe%d+buttonframe$") then return "Chat" end
    if name:match("^containerframe%d+$") or name:match("^characterbag%d+slot$") then return combined end
end

local function SafeName(region)
    if not M.api.CanReadRegion(region) then return end
    local ok, name = pcall(function() return region:GetName() end)
    return ok and not M.lib.IsSecretValue(name) and type(name) == "string" and name ~= "" and name or nil
end

local function ReadableName(name)
    return (name:gsub("(%u)(%u%l)", "%1 %2"):gsub("([%l%d])(%u)", "%1 %2"):gsub("(%a)(%d+)", "%1 %2"))
end

local function DisplayName(entry, fullName)
    local path = entry.label:gsub("^_G%.", "")
    -- Keep dots inside bracket keys. Only path separators introduce a child.
    local masked = path:gsub("%b[]", function(key) return string.rep(" ", #key) end)
    local parents, start = {}, 1
    for separator in masked:gmatch("()%.") do
        parents[#parents + 1] = ReadableName(path:sub(start, separator - 1))
        start = separator + 1
    end
    if #parents > 0 then return ReadableName(path:sub(start)), table.concat(parents, " > ") end
    return ReadableName(fullName or path)
end

function B.FrameParts(path) return DisplayName({label = path}) end

function B.FrameTitle(path)
    local child, parent = B.FrameParts(path)
    return parent and parent .. " > " .. child or child
end

local function Measure(value)
    if not B.measure then
        B.measure = W.Label(UI.window.sidebar, "")
        B.measure:SetWordWrap(false)
        B.measure:Hide()
    end
    B.measure:SetText(value)
    return B.measure.GetUnboundedStringWidth and B.measure:GetUnboundedStringWidth() or B.measure:GetStringWidth()
end

local function PreviousCharacter(value, last)
    repeat
        last = last - 1
        local nextByte = value:byte(last + 1)
    until last == 0 or nextByte < 128 or nextByte >= 192
    return last
end

local function Ellipsize(value, width)
    if Measure(value) <= width then return value end
    if Measure("...") > width then return "" end
    local last = #value
    while last > 0 do
        last = PreviousCharacter(value, last)
        local head = value:sub(1, last):gsub("[%s>]+$", "") .. "..."
        if Measure(head) <= width then return head end
    end
    return "..."
end

function B.FitPath(child, parent, width)
    if parent and Measure(child) <= width then
        local full = parent .. " > " .. child
        if Measure(full) <= width then return full, parent, child end
        local available = width - Measure(" > " .. child)
        local prefix = Ellipsize(parent, available)
        if prefix ~= "" then return prefix .. " > " .. child, prefix, child end
    end
    local shortened = Ellipsize(child, width)
    return shortened, nil, shortened
end

function B.FitResult(child, parent, suffix, width, tag)
    if tag then width = width - Measure(tag) end
    if suffix and Measure(child .. suffix) > width then suffix = nil end
    local _, prefix, name = B.FitPath(child, parent, width - (suffix and Measure(suffix) or 0))
    return prefix, name, suffix
end

local function TooltipLines(name, status, issue)
    local lines = {}
    local width = math.min(238, UIParent:GetWidth() * .55)
    while Measure(name) > width do
        local last = #name
        while last > 0 and Measure(name:sub(1, last)) > width do last = PreviousCharacter(name, last) end
        if last == 0 then break end
        local separator = name:sub(1, last):match("^.*%.()")
        if separator and separator > last / 2 then last = separator - 1 end
        lines[#lines + 1] = {text = name:sub(1, last)}
        name = name:sub(last + 1)
    end
    if name ~= "" then lines[#lines + 1] = {text = name} end
    lines[#lines + 1] = {text = status, color = W.colors.accent}
    if issue then lines[#lines + 1] = {text = issue, color = W.colors.danger} end
    return lines
end

local function FitLabel(row, contentWidth)
    -- Use the scroll child's final width even while row anchors are being updated.
    local width = math.max(0, math.floor(contentWidth or row:GetWidth()) - labelLeft - labelRight - 1)
    local query = B.query
    if width ~= row.labelWidth then
        row.labelWidth, row.fittedLabel = width, B.FitPath(row.childName, row.parentName, width)
    elseif row.labelQuery == query then return end
    row.labelQuery = query
    local label = row.fittedLabel
    local first, last
    if query and query ~= "" then first, last = label:lower():find(query, 1, true) end
    if first then label = label:sub(1, first - 1) .. W.ColorText(W.colors.accent, label:sub(first, last)) .. label:sub(last + 1) end
    if row.displayedLabel ~= label then
        row.displayedLabel = label
        row.label:SetText(label)
    end
end

local function SetLabel(row, child, parent)
    if row.childName ~= child or row.parentName ~= parent then
        row.childName, row.parentName, row.labelWidth = child, parent, nil
    end
    FitLabel(row, row ~= B.preview and UI.window.listWidth or nil)
end

function B.LayoutLabels(width)
    for _, row in ipairs(B.rows) do
        if row.entry and row:IsShown() and row.childName then FitLabel(row, width) end
    end
    for _, row in ipairs(B.groupRows) do
        if row:IsShown() and row.childName then FitLabel(row, width) end
    end
end

function B.Auto(entry, fullName)
    local path = type(entry.index) == "string" and entry.index or ""
    path = path:gsub("^_G%.", ""):gsub("^%.", "")
    local root = path:match('^%["([^"\\]+)"%]') or path:match("^([%a_][%w_]*)")
    local byPath, byName = Known(root), Known(fullName or (entry.region and SafeName(entry.region)))
    if byPath and byName and byPath ~= byName then return "Other" end
    if byPath or byName then return byPath or byName end
    local current, seen = entry.region, {}
    for _ = 1, 8 do
        if not M.api.CanReadRegion(current) then break end
        local ok, parent = pcall(function() return current:GetParent() end)
        if not ok or M.lib.IsSecretValue(parent) or not parent or seen[parent] then break end
        seen[parent], current = true, parent
        local category = Known(SafeName(parent))
        if category then return category end
    end
    return "Other"
end

function B.Key(path)
    if type(path) == "string" and path ~= "" then return M.api.PathKey(path) or path end
end

local function OverrideKey(state, path)
    local key = B.Key(path)
    if not key then return end
    if state.overrides[path] ~= nil then return path end
    if state.overrides[key] ~= nil then return key end
    local legacy
    for candidate in pairs(state.overrides) do
        if B.Key(candidate) == key and (not legacy or candidate < legacy) then legacy = candidate end
    end
    return legacy or key
end

function B.Category(entry)
    if entry.temporary then return entry.categoryOverride or B.newCategory end
    local state = S.SidebarState()
    local key = state and OverrideKey(state, entry.index)
    local override = key and state.overrides[key]
    return valid[override] and override or B.Auto(entry)
end

function B.Assign(entry, category)
    if entry.temporary and (valid[category] or category == B.newCategory) then
        entry.categoryOverride = category ~= B.newCategory and category or nil
        return true
    end
    if not valid[category] then return false end
    local state = S.SidebarState(true)
    local key = state and OverrideKey(state, entry.index)
    if not key then return false end
    state.overrides[key] = category ~= B.Auto(entry) and category or nil
    return true
end

function B.SaveCategory(entry, category, state)
    local key = OverrideKey(state, entry.index)
    if key then state.overrides[key] = category end
end

function B.Rename(oldPath, newPath)
    local state = S.SidebarState()
    if not state or oldPath == newPath then return end
    local old, new = OverrideKey(state, oldPath), OverrideKey(state, newPath)
    -- Prune the old key after the list refresh, since a duplicate may still use it.
    if old and new and old ~= new then state.overrides[new] = state.overrides[old] or state.overrides[new] end
end

-- Index the full sidebar before pruning overrides. A legacy path may still
-- refer to a configured frame under its canonical key.
function B.Prepare(entries, choices)
    local state = S.SidebarState()
    local overrides = state and state.overrides or {}
    local canonical, configured, legacy = {}, {}, {}
    for _, entry in ipairs(entries) do
        local key = B.Key(entry.index)
        canonical[entry] = key
        if key then configured[key] = true end
        if entry.region then configured[entry.region] = true end
    end
    for path in pairs(overrides) do
        local key = B.Key(path)
        if not key or not configured[key] then
            overrides[path] = nil
        elseif not legacy[key] or path < legacy[key] then
            legacy[key] = path
        end
    end
    local added = {name = B.newCategory, frames = {}}
    local groups, byName = {}, {[B.newCategory] = added}
    for _, name in ipairs(B.categories) do
        local group = {name = name, frames = {}}
        groups[#groups + 1], byName[name] = group, group
    end
    local details = {}
    for _, entry in ipairs(entries) do
        local key, path = canonical[entry], entry.index
        -- Prefer the exact spelling, then the canonical key, then a stable legacy alias.
        local override = key and overrides[path]
        if override == nil and key then
            override = overrides[key]
            if override == nil then override = overrides[legacy[key]] end
        end
        local fullName = entry.region and SafeName(entry.region)
        local category = entry.temporary and B.Category(entry) or valid[override] and override or B.Auto(entry, fullName)
        local child, parent = DisplayName(entry)
        local pathText = tostring(path)
        local text = entry.label .. " " .. pathText .. " " .. category .. " " .. (parent or "") .. " " .. child
        if fullName and not parent then child = ReadableName(fullName) end
        details[entry] = {text = text:lower(), sort = entry.label:lower(), index = pathText,
            standard = C.Find(key, entry.region, fullName),
            child = child, parent = parent, tooltip = fullName or entry.label:gsub("^_G%.", "")}
        local frames = byName[category].frames
        frames[#frames + 1] = entry
    end
    for _, group in ipairs(groups) do
        table.sort(group.frames, function(a, b)
            local first, second = details[a], details[b]
            if first.sort == second.sort then return first.index < second.index end
            return first.sort < second.sort
        end)
    end
    table.sort(added.frames, function(a, b) return a.order > b.order end)
    local category = B.groupCategory:lower()
    local groupChoices = {}
    for _, choice in ipairs(choices) do
        groupChoices[#groupChoices + 1] = {id = choice.id, name = choice.name,
            text = choice.name:lower() .. " " .. category, label = choice.name:gsub("|", "||")}
    end
    B.preparedGroups, B.details, B.groupChoices, B.configured = groups, details, groupChoices, configured
    B.newGroup = added
end

function B.Tile(parent, height, click, help, solid)
    local row = W.Button(parent, "", 150, click, help, solid and "nav" or "flat", height)
    row.label:ClearAllPoints()
    row.label:SetPoint("LEFT", labelLeft, 0)
    row.label:SetPoint("RIGHT", -labelRight, 0)
    row.label:SetJustifyH("LEFT")
    row.stripe = row:CreateTexture(nil, "ARTWORK")
    row.stripe:SetPoint("TOPLEFT")
    row.stripe:SetPoint("BOTTOMLEFT")
    row.stripe:SetWidth(3)
    row.stripe:Hide()
    return row
end

function B.PaintTile(row, selected, state, muted)
    selected = selected == true
    local tone = selected and W.colors.accent or muted and W.colors.muted or nil
    if row.selected == selected and row.stateColor == state and row.labelTone == tone then return end
    row.stateColor = state
    row.labelTone = tone
    W.Selected(row, selected)
    if selected or state then row.stripe:SetColorTexture(unpack(W.colors[state or "accent"])) end
    row.stripe:SetShown(selected or state ~= nil)
end

local function IsCollapsed(state, name)
    if not state then return false end
    local value = state.collapsed[name]
    if value == nil and name == combined then
        return state.collapsed["Status Bars"] or state.collapsed["Bags & Menus"]
    end
    return value
end

-- Only explicit selections animate. Reuse the normal layout as the end state.
local motion, driver
local function Place(item, y, height)
    local field = item.categoryFill and "offset" or "topOffset"
    if item[field] ~= y then
        item[field] = y
        item:ClearAllPoints()
        item:SetPoint("TOPLEFT", 0, -y)
        item:SetPoint("TOPRIGHT", 0, -y)
    end
    if item:GetHeight() ~= height then item:SetHeight(height) end
end

local function Step(_, elapsed)
    local m = motion
    m.time = math.min(size.duration, m.time + elapsed)
    local remaining = (1 - m.time / size.duration)^2
    for _, move in ipairs(m.moves) do
        Place(move.item, move.y + remaining * move.dy, move.h + remaining * move.dh)
    end
    if m.delta ~= 0 then m.scroll.content:SetHeight(m.height + remaining * m.delta) end
    if m.focus then
        local top, current = m.focus.topOffset, m.scroll:GetVerticalScroll()
        local limit = top + m.focus:GetHeight() - m.scroll:GetHeight()
        if top < current then m.scroll:SetVerticalScroll(top)
        elseif limit > current then m.scroll:SetVerticalScroll(limit) end
    end
    if m.time >= size.duration then
        driver:SetScript("OnUpdate", nil)
        motion = nil
        L.ClampScroll(m.scroll)
    end
end

local function LayoutItem(item, y, height)
    local old = item.categoryFill and item.offset or item.topOffset
    if motion and old and item:IsShown() and (old ~= y or item:GetHeight() ~= height) then
        table.insert(motion.moves, {item = item, y = y, h = height, dy = old - y, dh = item:GetHeight() - height})
    end
    Place(item, y, height)
    item:Show()
end

function B.Choose(callback, value)
    B.animate = true
    callback(value)
    B.animate = nil
end

local function FinishCategory(group, y, last)
    local header = B.headers[group.name]
    local fill = header.categoryFill
    fill:ClearAllPoints()
    fill:SetPoint("TOPLEFT", header, "TOPLEFT")
    fill:SetPoint("BOTTOMRIGHT", last or header, "BOTTOMRIGHT", 0, last and -size.categoryBottom or 0)
    fill:Show()
    return y + (last and size.categoryBottom or 0) + size.categoryGap
end

local function Header(group, y, count, searching, dragging, hoverExpanded)
    local name = group.name
    local isNew = name == B.newCategory
    local header = B.headers[name]
    if not header then
        header = W.Button(UI.window.frameList.content, name:upper(), 166, function()
            if isNew or B.searching or B.gesture or UI.window.fullLayout then return end
            local state = S.SidebarState(true)
            if state then state.collapsed[name] = not IsCollapsed(state, name); B.Draw() end
        end, isNew and "Pending additions. Apply saves these frames."
            or name == B.groupCategory and "Click to expand or collapse. Drag a frame onto a group to add it, then click Apply."
            or "Drag a frame here to change its category. Kong saves the category immediately for existing frames.\n\nClick the heading to expand or collapse the category.", "flat", size.header)
        header.label:ClearAllPoints()
        header.label:SetPoint("LEFT", 5, 0)
        header.label:SetPoint("RIGHT", -20, 0)
        header.label:SetJustifyH("LEFT")
        header.label:SetFont(style.font, size.categoryFont, "")
        header.indicator = W.Label(header, "", 13, W.colors.accent)
        header.indicator:SetPoint("RIGHT", -5, 0)
        local fill = UI.window.frameList.content:CreateTexture(nil, "BACKGROUND")
        fill:SetColorTexture(unpack(W.colors.sidebar))
        header.categoryFill = fill
        B.headers[name] = header
    end
    local state = S.SidebarState()
    local expanded = isNew or searching or hoverExpanded or (UI.window.fullLayout and B.compactExpanded == name) or not IsCollapsed(state, name)
    LayoutItem(header, y, size.header)
    local indicator = not isNew and not dragging and count > 0 and (expanded and "-" or "+") or ""
    if header.mark ~= indicator then
        header.mark = indicator
        header.indicator:SetText(indicator)
    end
    header.labelTone = W.colors.accent
    if header.selected ~= false then W.Selected(header, false) end
    header:Show()
    return expanded
end

local function CanRemove(row)
    local entry = row.entry
    return entry and (not UI.window.fullLayout or entry.temporary) and not UI.removals[UI.EntryKey(entry)] and not B.gesture
end

local function AddSwitch(row)
    local switch = W.Frame("Button", row)
    row.management = switch
    switch:SetPoint("TOPLEFT")
    switch:SetPoint("BOTTOMLEFT")
    switch:SetWidth(9)
    switch:SetFrameLevel(row:GetFrameLevel() + 1)
    -- Overlay the stripe itself. A background behind it disappears against
    -- the row hover and can obscure status colors on a child button.
    local hover = switch:CreateTexture(nil, "OVERLAY")
    switch.highlight = hover
    hover:SetPoint("TOPLEFT")
    hover:SetPoint("BOTTOMLEFT")
    hover:SetWidth(3)
    hover:Hide()
    switch:SetScript("OnEnter", function()
        local tone = W.colors[row.stateColor or "accentHover"]
        hover:SetColorTexture(tone[1] + (1 - tone[1]) * .45, tone[2] + (1 - tone[2]) * .45, tone[3] + (1 - tone[3]) * .45, 1)
        hover:Show()
    end)
    switch:SetScript("OnLeave", function() hover:Hide() end)
    switch:SetScript("OnHide", function() hover:Hide() end)
    W.Tooltip(switch)
    switch:SetScript("OnMouseDown", function() switch.entry = row.entry end)
    switch:SetScript("OnClick", function()
        if not B.gesture and row.entry and switch.entry == row.entry then UI.ToggleManagement(row.entry) end
    end)
end

local function FrameTile(parent)
    local row = B.Tile(parent, size.row, function(self)
        if self.suppressClick then self.suppressClick = false; return end
        B.Choose(UI.Select, self.entry)
    end)
    AddSwitch(row)
    row.remove = W.CloseButton(row, size.compact, function() UI.Remove(row.entry) end, "Remove this frame", "flat")
    row.remove:SetFrameLevel(row:GetFrameLevel() + 1)
    row.remove:SetPoint("RIGHT", -3, 0)
    row.remove.hoverDanger, row.remove.danger = true, true
    row.remove:Hide()
    row:HookScript("OnEnter", function()
        row.remove:SetShown(CanRemove(row) == true)
        if row.entry and not UI.window.fullLayout then UI.Picker.SidebarHover(row) end
    end)
    row:HookScript("OnLeave", function()
        if not row.remove:IsMouseOver() then
            row.remove:Hide()
            if UI.Picker.sidebarHover == row then UI.Picker.SidebarHover() end
        end
    end)
    row:HookScript("OnHide", function()
        if row.addedTint then
            row.addedPulse:Stop()
            row.tintKey, row.tintTime = nil, nil
            row.addedTint:Hide()
        end
        row.remove:Hide()
        if UI.Picker.sidebarHover == row then UI.Picker.SidebarHover() end
    end)
    row.remove:HookScript("OnLeave", function()
        if not row:IsMouseOver() then
            row.remove:Hide()
            if UI.Picker.sidebarHover == row then UI.Picker.SidebarHover() end
        end
    end)
    B.Bind(row)
    row.helpLines = function(self)
        return TooltipLines(self.tooltipName, self.tooltipStatus, self.tooltipIssue)
    end
    return row
end

function B.MarkAdded(entry)
    B.recent[UI.EntryKey(entry)] = {time = GetTime(), profile = M.api.ProfileKey()}
end

local function PaintAddedTint(row, key, temporary)
    local recent = not temporary and B.recent[key]
    local started = recent and recent.profile == M.api.ProfileKey() and recent.time or nil
    local age = started and math.max(0, GetTime() - started)
    if age and age >= 4 then B.recent[key], started, age = nil, nil, nil end
    if row.tintKey == key and row.tintTime == started and row.tintTemporary == temporary then return end
    row.tintKey, row.tintTime, row.tintTemporary = key, started, temporary
    local show = temporary == true or started ~= nil
    if not row.addedTint then
        if not show then return end
        local tint = row:CreateTexture(nil, "BACKGROUND", nil, -1)
        tint:SetAllPoints()
        local r, g, b = unpack(W.colors.accent)
        tint:SetColorTexture(r, g, b, .22)
        row.addedTint = tint
        row.addedPulse = tint:CreateAnimationGroup()
        row.addedFade = row.addedPulse:CreateAnimation("Alpha")
        row.addedFade:SetToAlpha(0)
        row.addedPulse:SetScript("OnFinished", function() tint:Hide() end)
    end
    row.addedPulse:Stop()
    row.addedTint:SetShown(show)
    if started then
        row.addedFade:SetStartDelay(math.max(0, 3 - age))
        row.addedFade:SetFromAlpha(math.min(1, 4 - age))
        row.addedFade:SetDuration(math.min(1, 4 - age))
        row.addedPulse:Play()
    end
end

-- Choose a tile's warning color separately from its status text. Issues and
-- removals take precedence over pending edits, even when management is off.
local function PaintFrameTile(row)
    local entry = row.entry
    local applied = entry.saved or entry.record
    local key = UI.EntryKey(entry)
    local removing, pending = UI.removals[key], UI.drafts[key]
    local issue = UI.issues[key] or entry.loadIssue and entry.loadIssue.message
    local disabled = entry.region and M.api.IsDisabled(entry.region)
        or (not entry.region or entry.temporary) and applied and applied.managementEnabled == false
    local draft = pending and pending.draft or entry.draft
    if draft then disabled = draft.record.managementEnabled == false end
    row.management:SetShown(not removing and not (entry.loadIssue and entry.loadIssue.kind == "settings"))
    row.management.help = disabled and "Enable Frame" or "Disable Frame"
    local state = (issue or removing) and "danger" or (pending or entry.temporary) and "warning"
        or disabled and "disabled" or nil
    local info = removing and "Pending removal" or entry.temporary and "Pending addition"
        or not entry.region and "Not loaded" or disabled and "Management disabled"
        or not M.api.Enabled() and "Kong disabled" or "Active"
    if pending and not removing then info = info .. " - Pending changes" end
    if row.helpName ~= row.tooltipName or row.tooltipStatus ~= info then
        row.help = row.tooltipName .. "\n" .. W.ColorText(W.colors.accent, info)
        row.helpName = row.tooltipName
    end
    row.tooltipStatus, row.tooltipIssue = info, issue
    local selected = UI.selected and UI.EntryKey(UI.selected) == key or false
    if UI.groupView then
        selected = false
        if not state and UI.MouseoverGroups.Contains(entry, UI.MouseoverGroups.selected) then state = "accent" end
    end
    B.PaintTile(row, selected, state,
        not entry.region or removing ~= nil)
    PaintAddedTint(row, key, entry.temporary)
end

function B.UpdatePending(entryKey)
    for _, row in ipairs(B.rows) do
        if row.entry and UI.EntryKey(row.entry) == entryKey then PaintFrameTile(row); return end
    end
end

local function PositionTile(row, y, fixed)
    local height = (fixed or row.selected) and size.row or size.compact
    if motion and row.selected and not fixed and not UI.groupView then motion.focus = row end
    LayoutItem(row, y, height)
    return y + height
end

local function PaintGroupTile(row)
    local id = row.groupChoice.id
    B.PaintTile(row, UI.groupView and UI.MouseoverGroups.selected == id or false,
        UI.MouseoverGroups.changes[id] and "warning" or nil)
end

local function DrawMouseoverGroups(window, y, dragging)
    local shown = 0
    local group = B.visibleGroups
    local choices = dragging and B.groupChoices or group and group.frames
    if not UI.window.fullLayout and choices and #choices > 0 then
        local expanded = Header(group, y, #choices, B.searching, false, dragging and B.gesture.groupsExpanded)
        B.groupsCollapsed = not expanded
        y = y + size.header
        local last
        if expanded then
            for index, choice in ipairs(choices) do
                local row = B.groupRows[index]
                if not row then
                    row = B.Tile(window.frameList.content, size.row, function(self)
                        if not B.gesture then B.Choose(UI.SelectGroups, self.groupChoice.id) end
                    end)
                    local remove = W.CloseButton(row, size.compact, function()
                        if not B.gesture then UI.MouseoverGroups.Delete(row.groupChoice.id) end
                    end, "Delete Group", "flat")
                    remove:SetFrameLevel(row:GetFrameLevel() + 1)
                    remove:SetPoint("RIGHT", -3, 0)
                    remove.hoverDanger, remove.danger = true, true
                    remove:Hide()
                    row:HookScript("OnEnter", function() remove:SetShown(not B.gesture) end)
                    row:HookScript("OnLeave", function() if not remove:IsMouseOver() then remove:Hide() end end)
                    remove:HookScript("OnLeave", function() if not row:IsMouseOver() then remove:Hide() end end)
                    row:HookScript("OnHide", function() remove:Hide() end)
                    B.groupRows[index] = row
                end
                row.groupChoice = choice
                row.help = choice.label
                PaintGroupTile(row)
                y, shown, last = PositionTile(row, y + size.compactGap), index, row
                SetLabel(row, choice.label)
            end
        end
        y = FinishCategory(group, y, last)
    else
        local header = B.headers[B.groupCategory]
        if header then header:Hide(); header.categoryFill:Hide() end
    end
    for index = shown + 1, #B.groupRows do B.groupRows[index]:Hide() end
    return y
end

function B.UpdateGroupPending(id)
    for _, row in ipairs(B.groupRows) do
        if row.groupChoice.id == id and row:IsShown() then
            B.PaintTile(row, UI.groupView and UI.MouseoverGroups.selected == id or false, "warning")
            return
        end
    end
end

function B.ExpandGroups()
    local state = S.SidebarState()
    if state then state.collapsed[B.groupCategory] = nil end
end

function B.RevealGroup(id)
    local scroll = UI.window.frameList
    for _, row in ipairs(B.groupRows) do
        if row.groupChoice.id == id and row:IsShown() then
            local current = scroll:GetVerticalScroll()
            local bottom = row.topOffset + row:GetHeight()
            if row.topOffset < current then scroll:SetVerticalScroll(row.topOffset)
            elseif bottom > current + scroll:GetHeight() then scroll:SetVerticalScroll(bottom - scroll:GetHeight()) end
            L.ClampScroll(scroll)
            return
        end
    end
end

-- Lay out the sidebar from prepared rows. During a drag, expose category headers
-- as drop targets even for empty categories and omit the frame tiles.
function B.Draw()
    local window = UI.window
    local dragging = B.gesture and B.gesture.started == true
    if driver then driver:SetScript("OnUpdate", nil) end
    motion = nil
    if B.animate and not dragging and not UI.window.fullLayout then
        motion = {moves = {}, time = 0, scroll = window.frameList}
    end
    B.animate = nil
    local y, count = 2, 0
    local function DrawGroup(group, dropTarget)
        local total = #group.frames
        if (not dragging and total > 0) or dropTarget then
            local expanded = Header(group, y, total, B.searching, dragging)
            y = y + size.header
            local last
            if expanded and not dragging then
                for _, entry in ipairs(group.frames) do
                    count = count + 1
                    local row = B.rows[count]
                    if not row then row = FrameTile(window.frameList.content); B.rows[count] = row end
                    local reassigned = row.entry ~= entry
                    if reassigned and UI.Picker.sidebarHover == row then UI.Picker.SidebarHover() end
                    row.entry = entry
                    local details = B.details[entry]
                    row.tooltipName = details.tooltip
                    PaintFrameTile(row)
                    y, last = PositionTile(row, y + size.compactGap), row
                    SetLabel(row, details.child, details.parent)
                    if not CanRemove(row) or (reassigned and not UI.window.fullLayout) then row.remove:Hide()
                    elseif UI.window.fullLayout then row.remove:SetShown(row:IsMouseOver() or row.remove:IsMouseOver()) end
                end
            end
            y = FinishCategory(group, y, last)
        elseif B.headers[group.name] then
            B.headers[group.name]:Hide()
            B.headers[group.name].categoryFill:Hide()
        end
    end
    if B.newGroup then DrawGroup(B.newGroup, dragging and B.gesture.entry.temporary) end
    if dragging or UI.window.fullLayout then window.defaultVisibility:Hide()
    else
        y = PositionTile(window.defaultVisibility, y, true) + size.categoryGap
    end
    local emptyStart, hasNew = y, B.newGroup and #B.newGroup.frames > 0
    y = DrawMouseoverGroups(window, y, dragging)
    for _, group in ipairs(B.groups or {}) do DrawGroup(group, dragging) end
    for index = count + 1, #B.rows do B.rows[index]:Hide(); B.rows[index].entry = nil end
    local empty = y == emptyStart and not dragging and not hasNew
    L.Place(window.listEmpty, 10, y + 4)
    window.listEmpty:SetShown(empty)
    window.listEmpty:SetText(UI.window.fullLayout and UI.Picker.active and "Click a frame in the game to add it"
        or B.searching and "No matching frames or groups" or "No configured frames")
    local height = empty and y + 26 or y
    if motion and #motion.moves > 0 then
        motion.height = height
        motion.delta = window.frameList.content:GetHeight() - height
        if not driver then
            driver = W.Frame("Frame", window)
            driver:SetScript("OnHide", function() if motion then Step(driver, size.duration) end end)
        end
        driver:SetScript("OnUpdate", Step)
        Step(driver, 0)
    else
        motion = nil
        window.frameList.content:SetHeight(height)
    end
    L.ClampScroll(window.frameList)
end

function B.Reveal(entry)
    local category = B.Category(entry)
    local key = UI.EntryKey(entry)
    if UI.window.fullLayout then
        local expanded = category ~= B.newCategory and category or nil
        if B.compactExpanded ~= expanded then
            B.compactExpanded = expanded
            B.Draw()
        end
    elseif not B.searching then
        local state = S.SidebarState()
        if IsCollapsed(state, category) then
            state.collapsed[category] = false
            B.Draw()
        end
    end
    if B.searching and not entry.temporary then
        for candidate, details in pairs(B.details) do
            if UI.EntryKey(candidate) == key and not details.text:find(B.query, 1, true) then
                UI.window.search:SetText("")
                return B.Reveal(entry)
            end
        end
    end
    local scroll = UI.window.frameList
    for _, row in ipairs(B.rows) do
        if row.entry and UI.EntryKey(row.entry) == key and row:IsShown() then
            local y = row.topOffset
            local current = scroll:GetVerticalScroll()
            if y < current then scroll:SetVerticalScroll(y)
            elseif y + row:GetHeight() > current + scroll:GetHeight() then
                scroll:SetVerticalScroll(y + row:GetHeight() - scroll:GetHeight())
            end
            L.ClampScroll(scroll)
            return
        end
    end
end

function B.Filter(search)
    B.Cancel(false)
    B.searching, B.query = search ~= "", search
    B.groups = B.preparedGroups
    if B.searching then
        local groups, query = {}, C.Query(search)
        for _, group in ipairs(B.preparedGroups) do
            local frames = {}
            for _, entry in ipairs(group.frames) do
                local details = B.details[entry]
                if entry.temporary or details.text:find(search, 1, true)
                    or (details.standard and query.key ~= "" and C.Match(details.standard, query)) then
                    frames[#frames + 1] = entry
                end
            end
            groups[#groups + 1] = {name = group.name, frames = frames}
        end
        B.groups = groups
    end
    local matched = {}
    for _, choice in ipairs(B.groupChoices) do
        if choice.text:find(search, 1, true) then matched[#matched + 1] = choice end
    end
    B.visibleGroups = {name = B.groupCategory, frames = matched}
    B.Draw()
end

local function Rect(frame)
    local ok, left, bottom, width, height, scale = pcall(function()
        return frame:GetLeft(), frame:GetBottom(), frame:GetWidth(), frame:GetHeight(), frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    end)
    for _, value in pairs({left, bottom, width, height, scale}) do
        if M.lib.IsSecretValue(value) or type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then return end
    end
    if ok and left and bottom and width and height and scale then return left * scale, bottom * scale, width * scale, height * scale, scale end
end

local function Inside(frame, x, y)
    local left, bottom, width, height = Rect(frame)
    return left and x >= left and x <= left + width and y >= bottom and y <= bottom + height
end

function B.Cancel(redraw)
    if B.timer then B.timer:Cancel(); B.timer = nil end
    local gesture = B.gesture
    B.gesture, B.target, B.groupTarget = nil, nil, nil
    if gesture then gesture.row.suppressClick = true end
    if B.preview then B.preview:Hide() end
    if B.receiver then
        B.receiver:UnregisterEvent("GLOBAL_MOUSE_UP")
        B.receiver:UnregisterEvent("PLAYER_REGEN_DISABLED")
        B.receiver:EnableKeyboard(false)
        B.receiver:Hide()
    end
    if redraw ~= false and gesture and gesture.started then B.Draw() end
    if gesture and gesture.started then UI.Picker.RefreshConfigHighlight() end
end

local function CreatePreview()
    if B.preview then return end
    B.preview = B.Tile(UIParent, size.row)
    B.preview:SetFrameStrata("TOOLTIP")
    B.preview:SetFrameLevel(8900)
    B.preview:EnableMouse(false)
    B.preview:Hide()
end

-- Hit-test sidebar drops in content coordinates after any edge scroll. The
-- three return slots distinguish a category, a group row and a collapsed header.
function B.Target(x, y, autoscroll)
    local scroll = UI.window.frameList
    local left, bottom, width, height, scale = Rect(scroll)
    if not left or x < left or x > left + width - scroll.gutter * scale or y < bottom or y > bottom + height then return end
    local localY = (bottom + height - y) / scale
    if autoscroll then
        local step = localY < 16 and -8 or localY > height / scale - 16 and 8 or 0
        if step ~= 0 then
            scroll:SetVerticalScroll(math.max(0, math.min(scroll:GetVerticalScrollRange(), scroll:GetVerticalScroll() + step)))
            L.ClampScroll(scroll)
        end
    end
    local contentY = localY + scroll:GetVerticalScroll()
    local pending = B.headers[B.newCategory]
    if B.gesture and B.gesture.entry.temporary and pending and pending:IsShown()
        and contentY >= pending.offset and contentY < pending.offset + size.header then return B.newCategory end
    for _, name in ipairs(B.categories) do
        local header = B.headers[name]
        if header and header:IsShown() and contentY >= header.offset and contentY < header.offset + size.header then return name end
    end
    for _, row in ipairs(B.groupRows) do
        if row:IsShown() and contentY >= row.topOffset and contentY < row.topOffset + row:GetHeight() then return nil, row end
    end
    local groups = B.headers[B.groupCategory]
    if groups and groups:IsShown() and contentY >= groups.offset and contentY < groups.offset + size.header then
        return nil, nil, B.groupsCollapsed
    end
end

local function GroupDropState(entry, id)
    if UI.removals[UI.EntryKey(entry)] or entry.loadIssue and entry.loadIssue.kind == "settings"
        or not UI.MouseoverGroups.Name(id) then return "unavailable" end
    local groups, available = UI.GroupMemberSettings(entry)
    if not available then return "unavailable" end
    for _, group in ipairs(groups) do
        if group == id then return "member" end
    end
    return "add"
end

-- Promote a press to a drag only after the movement threshold. Capture the
-- preview and suppress the click before redrawing the source row.
function B.Poll()
    local gesture = B.gesture
    if not gesture then return end
    if W.InCombat() then B.Cancel(); return end
    local x, y = W.CursorPosition()
    if not x or gesture.profile ~= M.api.ProfileKey() or not UI.window:IsShown() or not Inside(UI.window.sidebar, x, y) then B.Cancel(); return end
    if not gesture.started and (x - gesture.x)^2 + (y - gesture.y)^2 >= 36 then
        gesture.started = true
        UI.FrameSearch.Close()
        UI.Picker.RefreshConfigHighlight()
        gesture.row.suppressClick = true
        W.HideTooltip()
        CreatePreview()
        gesture.childName, gesture.parentName = gesture.row.childName, gesture.row.parentName
        SetLabel(B.preview, gesture.childName, gesture.parentName)
        B.PaintTile(B.preview, true, gesture.row.stateColor)
        B.Draw()
        B.preview:Show()
        W.SetKeyboardReceiver(B.receiver, true)
    end
    if not gesture.started then return end
    local category, group, collapsed = B.Target(x, y, true)
    if collapsed then
        local now = GetTime()
        gesture.groupsHoveredAt = gesture.groupsHoveredAt or now
        if now - gesture.groupsHoveredAt >= .35 then
            gesture.groupsExpanded = true
            B.target, B.groupTarget = nil, nil
            B.Draw()
            -- Recheck the target because expansion moves rows under the cursor.
            category, group = B.Target(x, y)
        end
    else
        gesture.groupsHoveredAt = nil
    end
    if category ~= B.target then
        if B.target then W.Selected(B.headers[B.target], false) end
        if category then W.Selected(B.headers[category], true) end
        B.target = category
    end
    if group ~= B.groupTarget then
        if B.groupTarget then PaintGroupTile(B.groupTarget) end
        B.groupTarget = group
        if group then
            local choice = group.groupChoice
            local state = GroupDropState(gesture.entry, choice.id)
            B.PaintTile(group, state == "add", state ~= "add" and "muted" or nil, state ~= "add")
            local caption = state == "add" and ("Add to " .. choice.label)
                or state == "member" and "Already in group" or "Group unavailable"
            SetLabel(B.preview, caption)
        else
            SetLabel(B.preview, gesture.childName, gesture.parentName)
        end
    end
    local left, bottom, width, height = Rect(UI.window.sidebar)
    local previewWidth = math.min(162, width - 8)
    B.preview:SetWidth(previewWidth)
    FitLabel(B.preview)
    B.preview:ClearAllPoints()
    B.preview:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT",
        math.max(left + 4, math.min(x + 8, left + width - previewWidth - 4)),
        math.max(bottom + size.row + 4, math.min(y + 10, bottom + height - 4)))
end

function B.Finish()
    local gesture = B.gesture
    if not gesture then return end
    if W.InCombat() then B.Cancel(); return end
    local x, y = W.CursorPosition()
    local sameProfile = gesture.profile == M.api.ProfileKey()
    if not gesture.started then
        local select = x and sameProfile and Inside(UI.window.frameList, x, y) and Inside(gesture.row, x, y)
        B.Cancel()
        if select then B.Choose(UI.Select, gesture.entry) end
        return
    end
    local category, group
    if x and sameProfile then category, group = B.Target(x, y) end
    local entry = gesture.entry
    if group then
        local choice = group.groupChoice
        B.Cancel()
        if GroupDropState(entry, choice.id) ~= "add" then return end
        UI.FlushEdits()
        if UI.MouseoverGroups.Name(choice.id) and UI.ChangeGroupMember(entry, choice.id, true) then
            UI.GroupsChanged()
            UI.Status("Added to " .. choice.label .. " - Apply to save")
        end
    elseif category and category ~= B.Category(entry) then
        local ok = B.Assign(entry, category)
        B.Cancel()
        if ok then
            UI.RefreshList()
            if entry.temporary then B.Reveal(entry) end
            UI.Status(entry.temporary and "Pending category - Apply to save" or "Category saved")
        else UI.Status("Category metadata is unavailable") end
    else
        B.Cancel()
    end
end

local function Schedule()
    if not B.gesture or not C_Timer or type(C_Timer.NewTimer) ~= "function" then return end
    B.timer = C_Timer.NewTimer(.03, function()
        B.timer = nil
        B.Poll()
        if B.gesture and type(IsMouseButtonDown) == "function" then
            local ok, down = pcall(IsMouseButtonDown, "LeftButton")
            if ok and not M.lib.IsSecretValue(down) and not down then B.Finish() end
        end
        Schedule()
    end)
end

function B.Press(row, button)
    if UI.window.fullLayout or button ~= "LeftButton" or not row.entry then return end
    B.Cancel()
    row.suppressClick = false
    if W.InCombat() or not B.Key(row.entry.index) then return end
    if not B.receiver then
        B.receiver = W.Frame("Frame", UIParent)
        B.receiver:SetSize(1, 1)
        B.receiver:SetPoint("TOPLEFT")
        B.receiver:SetFrameStrata("TOOLTIP")
        B.receiver:SetFrameLevel(8900)
        B.receiver:EnableMouse(false)
        B.receiver:SetScript("OnEvent", function(_, event, released)
            if event == "PLAYER_REGEN_DISABLED" then B.Cancel()
            elseif not M.lib.IsSecretValue(released) and released == "LeftButton" then B.Finish() end
        end)
        B.receiver:SetScript("OnKeyDown", function(self, key)
            if not W.CanUseKeyboardReceiver(self) then return end
            self:SetPropagateKeyboardInput(key ~= "ESCAPE")
            if key == "ESCAPE" then B.Cancel() end
        end)
    end
    local x, y = W.CursorPosition()
    if not x then return end
    B.gesture = {entry = row.entry, row = row, x = x, y = y, profile = M.api.ProfileKey()}
    B.receiver:Show()
    pcall(B.receiver.RegisterEvent, B.receiver, "GLOBAL_MOUSE_UP")
    B.receiver:RegisterEvent("PLAYER_REGEN_DISABLED")
    Schedule()
end

function B.Bind(row)
    row:RegisterForDrag("LeftButton")
    row:HookScript("OnMouseDown", function(self, button) B.Press(self, button) end)
    row:HookScript("OnMouseUp", function(_, button) if button == "LeftButton" then B.Finish() end end)
    row:SetScript("OnDragStart", B.Poll)
    row:SetScript("OnDragStop", function()
        -- Hiding the source tile can end the native drag before the button is released.
        if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then B.Finish() end
    end)
end
