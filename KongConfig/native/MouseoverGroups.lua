-- Edit mouseover group membership, names and activation areas.
local _, UI = ...
local M, W, L, style = UI.Model, UI.Controls, UI.Layout, UI.Style
local api = M.api
local G = {changes = {}}
UI.MouseoverGroups = G

local function Caption(name)
    return (name:gsub("|", "||"))
end

-- Frame drafts keep the original group key. A rename also moves the saved
-- memberships of frames and paths that are currently unavailable.
function G.Name(id)
    local change = G.changes[id]
    if change == false then return nil end
    return change and change.name or id
end

function G.GroupKeys(names)
    local aliases, used, keys = {}, {}, {}
    for id, change in pairs(G.changes) do
        if change and change.name ~= id then aliases[change.name] = id end
    end
    for _, name in ipairs(names) do
        local id = aliases[name] or name
        if not used[id] then keys[#keys + 1], used[id] = id, true end
    end
    table.sort(keys)
    return keys
end

function G.Choices()
    local ids, choices = UI.GroupNames(), {}
    for id in pairs(G.changes) do ids[id] = true end
    for id in pairs(ids) do
        local name = G.Name(id)
        if name then choices[#choices + 1] = {id = id, name = name} end
    end
    table.sort(choices, function(a, b) return a.name < b.name end)
    return choices
end

function G.AvailableName(text, except)
    if not api.ValidateGroupDetails then return nil, "Update Kong to manage Mouseover Groups" end
    local name, reason = api.ValidateGroupName(text)
    if not name then return nil, reason end
    local key = name:lower()
    for _, choice in ipairs(G.Choices()) do
        if choice.id ~= except and (choice.id:lower() == key or choice.name:lower() == key) then
            return nil, "Mouseover Group already exists"
        end
    end
    if G.changes[name] ~= nil and name ~= except then return nil, "Apply or Revert the pending group change first" end
    return name
end

-- Keep original ids in drafts through rename. A dormant reference survives
-- disabling the source, but never a deliberate membership removal.
function G.Source(id)
    local change = G.changes[id]
    if change == false then return end
    if change then return change.visibility end
    if api.GroupVisibility then return api.GroupVisibility(id) end
end

-- Read flags without cloning a rule tree for each member or render pass.
function G.State(id)
    local change = G.changes[id]
    if change == nil and api.GroupVisibilityState then return api.GroupVisibilityState(id) end
    local source = G.Source(id)
    if source then return source.enabled, source.force, source.record.mouseoverEnabled end
end

function G.Active(draft)
    local id = draft and not draft.record.justHide and draft.record.followGroup
    if not id then return end
    for _, key in ipairs(draft.groups) do
        if key == id then
            if G.State(id) then return id end
        end
    end
end

function G.Contains(entry, id)
    if not id then return false end
    for _, name in ipairs(UI.GroupMemberSettings(entry)) do
        if name == id then return true end
    end
    return false
end

function G.Join(record, id, joined)
    if not joined then
        if record.followGroup == id then record.followGroup = nil end
        return
    end
    local enabled, force = G.State(id)
    if enabled and force and not record.followGroup then record.followGroup = id end
end

-- Paste may replace several memberships at once. Apply join defaults only
-- after preset adaptation has decided whether to preserve the original list.
function G.ReconcileMemberships(before, after)
    local old, current, forced = {}, {}, nil
    for _, id in ipairs(before.groups) do old[id] = true end
    for _, id in ipairs(after.groups) do current[id] = true end
    local previous = before.record.followGroup
    if previous and current[previous] then
        after.record.followGroup = previous
        return true
    end
    for _, id in ipairs(after.groups) do
        if not old[id] then
            local enabled, force = G.State(id)
            if enabled and force then
                if forced then return false, "Several groups request visibility. Join them individually." end
                forced = id
            end
        end
    end
    local id = after.record.followGroup
    after.record.followGroup = forced or (current[id] and id or nil)
    return true
end

local function EditGroup(id)
    local change = G.changes[id]
    if not change then
        change = {name = id, areas = api.GroupAreas(id), visibility = G.Source(id)}
        G.version = G.version or api.GroupVersion()
        G.changes[id] = change
    end
    return change
end

-- Force is an assignment, not a lock. Never re-arm it automatically.
function G.CheckForce(draft)
    for _, id in ipairs(draft.groups or {}) do
        if id ~= draft.record.followGroup then
            local _, force = G.State(id)
            if force then
                EditGroup(id).visibility.force = false
                if UI.Sidebar.UpdateGroupPending then UI.Sidebar.UpdateGroupPending(id) end
            end
        end
    end
end

local function MemberOf(draft, id)
    if not id or not G.Name(id) then return false end
    for _, key in ipairs(draft.groups) do if key == id then return true end end
    return false
end

local function SetSource(draft, id)
    -- Enable only the selected source. Restore its saved rules without
    -- replaying Force or borrowing the member's local settings.
    if id and not G.State(id) then
        local change = EditGroup(id)
        change.visibility = change.visibility or {record = UI.groupView and G.selected == id and UI.draft.record or M.NewRecord()}
        change.visibility.enabled = true
        if UI.Sidebar.UpdateGroupPending then UI.Sidebar.UpdateGroupPending(id) end
    end
    draft.record.followGroup = id
    G.CheckForce(draft)
end

-- Keep the return choice on this frame draft only. Committing or reverting
-- drops the draft. A removed membership can never be restored by cycling.
function G.RememberSource(draft, id)
    local current = draft.record.followGroup
    if current ~= id and MemberOf(draft, current) then
        draft.otherSources = draft.otherSources or {}
        draft.otherSources[id] = current
    end
end

function G.Cycle(draft, id)
    if draft.record.justHide or not MemberOf(draft, id) then return end
    local current = draft.record.followGroup
    if not MemberOf(draft, current) then current = nil end
    local other = draft.otherSources and draft.otherSources[id]
    if current and current ~= id then
        G.RememberSource(draft, id)
        SetSource(draft, id)
    elseif current == id then
        SetSource(draft, nil)
    else
        SetSource(draft, MemberOf(draft, other) and other or id)
    end
    return true
end

function G.Follow(id)
    local draft = UI.draft
    if not draft or UI.groupView or draft.record.justHide or id and not MemberOf(draft, id) then return end
    UI.FlushEdits()
    SetSource(draft, id)
    UI.MarkDirty()
    UI.RenderPanel()
end

-- The group inspector borrows the frame editors, never a frame identity.
-- Browsing without edits must not allocate a pending change.
function G.Bind()
    local id = G.selected
    if not id then UI.selected, UI.draft = nil, nil; return end
    if UI.selected and UI.selected.group == id then return end
    local source = G.Source(id)
    UI.selected = {group = id, index = "__Group", label = G.Name(id)}
    UI.draft = {record = source and source.record or M.NewRecord(), groups = {}}
    UI.RuleLinks.Remember(UI.draft.record)
    UI.dirty = G.changes[id] ~= nil
    UI.tab = "Members"
end

function G.MarkDirty()
    local change = EditGroup(G.selected)
    change.visibility = change.visibility or {enabled = false}
    change.visibility.record = UI.draft.record
    UI.dirty = true
    if UI.Sidebar.UpdateGroupPending then UI.Sidebar.UpdateGroupPending(G.selected) end
    return change.visibility
end

function G.Switch(key, checked)
    UI.FlushEdits()
    local source = G.MarkDirty()
    source[key] = checked
    if key == "force" and checked then
        -- Skip unrelated members before Export can materialize their deferred rules.
        for _, entry in ipairs(UI.entries) do
            local names, _, _, record = UI.GroupMemberSettings(entry)
            for _, name in ipairs(names) do
                if name == G.selected then
                    if not UI.removals[UI.EntryKey(entry)] and not UI.ChangeGroupMember(entry, name, true, true) then
                        if not record or record.followGroup ~= name then source.force = false end
                    end
                    break
                end
            end
        end
    end
    UI.GroupsChanged()
end

function G.Keep(id, source)
    local change = EditGroup(id)
    if source then change.visibility = {enabled = true, force = false, record = source} end
end

function G.Applied()
    G.selected = G.selected and G.Name(G.selected)
    G.changes, G.version = {}, nil
end

function G.Rename(id)
    local profile, version = api.Profile(), api.GroupVersion()
    W.Message("Rename Group", "Group name", function(text)
        if profile ~= api.Profile() or version ~= api.GroupVersion() or not G.Name(id) then return end
        local name, reason = G.AvailableName(text, id)
        if not name then UI.Status(reason); return end
        if G.Name(id) ~= name then EditGroup(id).name = name end
        UI.GroupsChanged()
    end, G.Name(id), "Rename", function(text) return G.AvailableName(text, id) end)
end

function G.Delete(id)
    local profile, version = api.Profile(), api.GroupVersion()
    W.Message("Delete " .. Caption(G.Name(id)), "Apply removes the group, its memberships and its hover areas.", function()
        if profile ~= api.Profile() or version ~= api.GroupVersion() then UI.Status("Groups changed - start again"); return end
        G.version = G.version or version
        G.changes[id] = false
        if G.selected == id then G.selected = nil end
        UI.GroupsChanged()
    end, nil, "Delete Group")
end

local function MemberLists()
    local members, available, categories = {}, {}, {}
    for _, entry in ipairs(UI.entries) do
        if not UI.removals[UI.EntryKey(entry)] then
            local groups, availableRecord, triggerOnly, record = UI.GroupMemberSettings(entry)
            local joined
            for _, id in ipairs(groups) do
                if id == G.selected then joined = true; break end
            end
            local blocked = entry.loadIssue and entry.loadIssue.kind == "settings"
            if joined then
                categories[UI.Sidebar.Category(entry)] = true
                members[#members + 1] = {entry = entry, blocked = blocked,
                    triggerOnly = triggerOnly, record = record}
            elseif availableRecord and not blocked then
                available[#available + 1] = {label = entry.label, entry = entry}
            end
        end
    end
    return members, available, categories
end

local function MatchingFrames(query, exact)
    local matches, key = {}, query:lower()
    for _, item in ipairs(G.frames.available or {}) do
        local path = item.label:lower()
        local title = UI.Sidebar.FrameTitle(item.label)
        local name = title:lower()
        if exact and (path == key or name == key) or not exact and (path:find(key, 1, true) or name:find(key, 1, true)) then
            matches[#matches + 1] = {label = Caption(title), help = Caption(item.label), entry = item.entry,
                rank = key == "" and (G.frames.categories[UI.Sidebar.Category(item.entry)] and 0 or 1)
                    or (path == key or name == key) and 0 or (path:find(key, 1, true) == 1 or name:find(key, 1, true) == 1) and 1 or 2}
        end
    end
    table.sort(matches, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.label:lower() < b.label:lower()
    end)
    return matches
end

local overlay, drag
local rectangles = {}
local keys = {"x", "y", "w", "h"}
local labels = {x = "X (%)", y = "Y (%)", w = "Width (%)", h = "Height (%)"}

local function Areas(id)
    local change = G.changes[id]
    return change and change.areas or api.GroupAreas and api.GroupAreas(id) or {}
end

local function FormatPercent(value)
    return (("%.1f"):format(value * 100):gsub("%.0$", ""))
end

local function StopDrag()
    drag = nil
    if overlay then overlay:SetScript("OnUpdate", nil) end
end

local function MarkAreasDirty()
    UI.Sidebar.UpdateGroupPending(G.selected)
    UI.UpdateActions()
    UI.Status("Pending changes")
end

local function UpdateFields(slot, rect, skip)
    local row = G.areas.rows[slot]
    if not row or not row.fields then return end
    for _, key in ipairs(keys) do
        local field = row.fields[key].edit
        if field ~= skip then
            local text = FormatPercent(rect[key])
            if field:GetText() ~= text then field:SetText(text) end
        end
    end
end

local function StoreRect(slot, rect, skip)
    EditGroup(G.selected).areas[slot] = rect
    MarkAreasDirty()
    UpdateFields(slot, rect, skip)
    G.PaintAreas()
end

local function SelectArea(slot)
    G.activeArea = slot
    G.PaintAreas()
end

local function MoveArea()
    if not drag or W.InCombat() then return end
    local x, y = W.CursorPosition()
    if not x then return end
    local width, height = UIParent:GetSize()
    if width <= 0 or height <= 0 then return end
    local origin = drag.rect
    local dx, dy = (x - drag.x) / width, (y - drag.y) / height
    local rect = api.Copy(origin)
    if drag.resize then
        rect.w = math.max(math.min(.02, origin.w), math.min(1 - origin.x, origin.w + dx))
        rect.h = math.max(math.min(.02, origin.h), math.min(origin.y + origin.h, origin.h - dy))
        rect.y = origin.y + origin.h - rect.h
    else
        rect.x = math.max(0, math.min(1 - origin.w, origin.x + dx))
        rect.y = math.max(0, math.min(1 - origin.h, origin.y + dy))
    end
    api.RoundGroupArea(rect)
    local current = Areas(G.selected)[drag.slot]
    if current and not api.Equal(rect, current) then StoreRect(drag.slot, rect) end
end

local function FinishDrag()
    MoveArea()
    StopDrag()
end

local function DragUpdate()
    if W.InCombat() then StopDrag()
    else
        local ok, down = pcall(IsMouseButtonDown, "LeftButton")
        if ok and not M.lib.IsSecretValue(down) and down == false then FinishDrag()
        else MoveArea() end
    end
end

local function StartDrag(slot, resize)
    if W.InCombat() then return end
    G.Flush()
    local rect = Areas(G.selected)[slot]
    if not rect then return end
    local x, y = W.CursorPosition()
    if not x then return end
    SelectArea(slot)
    drag = {slot = slot, resize = resize, rect = api.Copy(rect), x = x, y = y}
    overlay:SetScript("OnUpdate", DragUpdate)
end

local function Overlay()
    if overlay then return overlay end
    overlay = W.Frame("Frame", UIParent)
    overlay:SetAllPoints(UIParent)
    G.SetPickerLayer(UI.Picker.active)
    overlay:Hide()
    overlay:EnableMouse(false)
    overlay:SetScript("OnEvent", function(_, event, button)
        if event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
            StopDrag()
            G.PaintAreas()
        elseif not M.lib.IsSecretValue(button) and button == "LeftButton" then
            FinishDrag()
        end
    end)
    return overlay
end

local function MakeRectangle(slot)
    local frame = W.Frame("Frame", Overlay())
    frame.stroke = W.Backdrop(frame)
    frame:SetScript("OnMouseDown", function(_, button) if button == "LeftButton" then StartDrag(slot, false) end end)
    frame:SetScript("OnMouseUp", FinishDrag)
    frame.grip = W.Frame("Button", frame)
    frame.grip:SetSize(18, 18)
    frame.grip:SetPoint("BOTTOMRIGHT", -1, 1)
    frame.grip:SetNormalTexture("Interface/ChatFrame/UI-ChatIM-SizeGrabber-Up")
    frame.grip:SetHighlightTexture("Interface/ChatFrame/UI-ChatIM-SizeGrabber-Highlight")
    frame.grip:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then StartDrag(slot, true) end
    end)
    frame.grip:SetScript("OnMouseUp", FinishDrag)
    return frame
end

function G.OwnsPointer()
    if drag then return true end
    if not overlay or not overlay:IsShown() then return false end
    for _, frame in ipairs(rectangles) do
        if frame:IsShown() and frame:IsMouseOver() then return true end
    end
    return false
end

function G.SetPickerLayer(active)
    if not overlay then return end
    local layers = UI.Style.pickerLayers
    overlay:SetFrameStrata(active and layers.strata or "HIGH")
    overlay:SetFrameLevel(active and layers.areas or 1)
end

function G.PaintAreas()
    if not G.frame or not G.frame:IsShown() or not UI.window:IsShown() or not UI.groupView then return end
    local areas = Areas(G.selected)
    local layer = Overlay()
    local width, height = UIParent:GetSize()
    local editable = not W.InCombat()
    for slot, rect in ipairs(areas) do
        local frame = rectangles[slot] or MakeRectangle(slot)
        rectangles[slot] = frame
        local selected = slot == G.activeArea
        frame:ClearAllPoints()
        frame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", rect.x * width, rect.y * height)
        frame:SetSize(rect.w * width, rect.h * height)
        frame:SetFrameLevel(layer:GetFrameLevel() + (selected and 3 or 1))
        frame.stroke(selected and W.colors.pickerSelection or {.10, .42, .58, .11},
            selected and W.colors.accent or W.colors.pickerBorder)
        frame:EnableMouse(editable)
        frame.grip:SetShown(selected and editable)
        frame:Show()
        local row = G.areas.rows[slot]
        if row then
            row.link.labelTone = selected and W.colors.accent or nil
            row.link.Paint()
            row.remove:SetEnabled(editable)
            if row.fields then
                for _, field in pairs(row.fields) do field.edit:SetEnabled(editable) end
            end
        end
    end
    for slot = #areas + 1, #rectangles do rectangles[slot]:Hide() end
    G.areas.add:SetEnabled(editable and type(api.GroupAreas) == "function")
    if not layer:IsShown() then layer:Show() end
end

local function EditCoordinate(row, key, edit)
    if W.InCombat() or not G.frame:IsShown() then return end
    local value = tonumber(edit:GetText())
    if not value or value ~= value or value < 0 or value > 100 then return end
    local current = Areas(G.selected)[row.slot]
    if not current then return end
    local rect = api.Copy(current)
    rect[key] = value / 100
    if rect.w <= 0 or rect.h <= 0 or rect.x + rect.w > 1.000001 or rect.y + rect.h > 1.000001 then return end
    api.RoundGroupArea(rect)
    if api.Equal(rect, current) then return end
    SelectArea(row.slot)
    StoreRect(row.slot, rect, edit)
end

local function MakeCoordinateFields(row)
    row.fields = {}
    for _, key in ipairs(keys) do
        local edit = W.Edit(row)
        edit:SetHeight(24)
        local label = W.Label(row, labels[key], "help")
        row.fields[key] = {edit = edit, label = label}
        -- SetText can notify after rendering. Never write rounded display values back.
        edit:HookScript("OnTextChanged", function(self, userInput)
            if userInput then EditCoordinate(row, key, self) end
        end)
        edit:HookScript("OnEditFocusGained", function() SelectArea(row.slot) end)
        edit:HookScript("OnEditFocusLost", function()
            local rect = Areas(G.selected)[row.slot]
            if rect then UpdateFields(row.slot, rect) end
        end)
    end
end

function G.Flush()
    StopDrag()
    for _, row in ipairs(G.areas and G.areas.rows or {}) do
        for _, field in pairs(row.fields or {}) do
            if field.edit:HasFocus() then field.edit:ClearFocus() end
        end
    end
end

local function AddArea()
    if W.InCombat() then return end
    local areas = EditGroup(G.selected).areas
    local rect = {x = .38, y = .38, w = .24, h = .18}
    local x, y, windowW, windowH = UI.Picker.Bounds(UI.window)
    local w, h = UIParent:GetSize()
    if x and w > 0 and h > 0 then
        local free = {
            {space = x / w, axis = "x", near = true},
            {space = (w - x - windowW) / w, axis = "x"},
            {space = y / h, axis = "y", near = true},
            {space = (h - y - windowH) / h, axis = "y"},
        }
        table.sort(free, function(a, b) return a.space > b.space end)
        for _, side in ipairs(free) do
            local size = side.axis == "x" and rect.w or rect.h
            if side.space >= size + .02 then
                local centered = (side.space - size) * .5
                rect[side.axis] = side.near and centered or 1 - size - centered
                break
            end
        end
    end
    areas[#areas + 1] = api.RoundGroupArea(rect)
    G.activeArea = #areas
    UI.GroupsChanged()
end

local function LayoutSection(section, width)
    section:SetWidth(width)
    -- Keep one inspector scrollbar. Reserve room for the area action before measuring the title.
    local titleWidth, height = width, 0
    local add = section.add
    local margin = add and (add.artOverhang or 0) or 0
    local space = add and add:GetWidth() + margin * 2 + 12 or 0
    local stacked = add and width - space < 132
    if add and not stacked then titleWidth = width - space end
    local titleHeight = L.MeasureSection(section.title, titleWidth)
    height = titleHeight
    if add then
        local x = width - add:GetWidth() - margin
        if stacked then
            L.Place(add, x, titleHeight + margin)
            height = titleHeight + add:GetHeight() + 2 * margin
        else
            height = math.max(titleHeight, add:GetHeight())
            L.Place(add, x, (height - add:GetHeight()) / 2)
        end
    end
    L.Place(section.title, 0, stacked and 0 or (height - titleHeight) / 2)
    height = height + style.verticalSpacing.heading
    if not section.fill then
        section.fill = section:CreateTexture(nil, "BACKGROUND")
        section.fill:SetColorTexture(unpack(W.colors.sidebar))
    end
    section.fill:ClearAllPoints()
    section.fill:SetPoint("TOPLEFT", 0, -height)
    section.fill:SetPoint("BOTTOMRIGHT")
    height = height + 6
    if section.input then
        L.Place(section.input, 6, height, width - 12)
        height = height + section.input:GetHeight() + 6
        section.column:SetShown(section.count > 0)
        if section.count > 0 then height = height + 18 end
    end
    if section.count == 0 then
        L.Place(section.empty, 6, height)
        height = height + L.MeasureText(section.empty, width - 12) + 6
    else
        for index = 1, section.count do
            local row = section.rows[index]
            L.Place(row, 6, height, width - 12)
            if row.fields then
                local columns = width - 12 >= 300 and 4 or 2
                local cell = (width - 12) / columns
                for fieldIndex, key in ipairs(keys) do
                    local offset = 27 + math.floor((fieldIndex - 1) / columns) * 46
                    local x = ((fieldIndex - 1) % columns) * cell
                    L.Place(row.fields[key].label, x, offset)
                    L.Place(row.fields[key].edit, x, offset + 15, cell - 6)
                end
                row:SetHeight(28 + math.ceil(4 / columns) * 46)
            end
            height = height + row:GetHeight() + (section.input and 1 or style.fieldGap)
        end
    end
    section:SetHeight(height)
    return height
end

local function Create()
    local frame = W.Frame("Frame", UI.window.detail.content)
    G.frame = frame
    G.hint = W.Label(frame, "Hover over any member or Hover Area to show the entire group.", "help")
    G.frames = W.Frame("Frame", frame)
    G.frames.title = W.Section(G.frames, "Frames of this group")
    G.frames.empty = W.Label(G.frames, "No frames in this group.", "help")
    G.frames.rows = {}
    G.frames.input = W.Autocomplete(G.frames, {
        hint = "Search & Add Frames", openEmpty = true,
        match = function(_, text) return MatchingFrames(text, false) end,
        exact = function(_, text)
            local matches = MatchingFrames(text, true)
            if #matches == 1 then return matches[1] end
        end,
        accept = function(edit, item)
            if not UI.ChangeGroupMember(item.entry, G.selected, true) then return end
            edit:SetCompletion("")
            UI.GroupsChanged()
        end,
        restore = function(edit) edit:SetCompletion("") end,
        invalid = function() UI.Status("Choose a matching frame to add it to this group") end,
    })
    UI.window.detail:HookScript("OnVerticalScroll", function() G.frames.input:CloseSuggestions() end)
    G.frames.column = W.Label(G.frames, "Visibility", "help")
    G.frames.column:SetPoint("TOPRIGHT", G.frames.input, "BOTTOMRIGHT", -28, -6)
    G.frames.column:SetWidth(76)
    G.frames.column:SetJustifyH("CENTER")
    G.areas = W.Frame("Frame", frame)
    G.areas.title = W.Section(G.areas, "Hover Areas")
    G.areas.add = W.Action(G.areas, "Add Area", 95, AddArea, nil, 27)
    G.areas.empty = W.Label(G.areas, "No hover areas in this group.", "help")
    G.areas.rows = {}
    G.enable = W.Check(frame, "Enable Group Visibility", false, function(on) G.Switch("enabled", on) end,
        "Let members use the same visibility rules. Hovering still works with this off. Only frames with Mouseover turned on appear. Invisible hover areas let clicks through.")
    G.force = W.Check(frame, "Force Group Visibility", false, function(on) G.Switch("force", on) end,
        "Switch all members to this group’s rules. New members follow unless they already follow another group. Choosing different rules turns this off.")
    frame.blocks = {
        {frame = G.hint, role = "intro", layout = L.MeasureText},
        {frame = G.enable, layout = function(check, width) check:Measure(width); return check:GetHeight() end},
        {frame = G.force, layout = function(check, width) check:Measure(width); return check:GetHeight() end},
        {frame = G.frames, role = "section", layout = LayoutSection},
        {frame = G.areas, role = "section", layout = LayoutSection},
    }
end

local function RenderRows(section, entries, render)
    for index, value in ipairs(entries) do
        local row = section.rows[index]
        if not row then
            row = W.Frame("Frame", section)
            row:SetHeight(28)
            row.link = W.Button(row, "", 100, nil, nil, "flat")
            row.link:HookScript("OnEnter", function(self) self.label:SetTextColor(unpack(W.colors.accent)) end)
            row.link.label:SetJustifyH("LEFT")
            row.link:SetPoint("LEFT", 0, 0)
            row.link:SetPoint("RIGHT", section.input and -108 or -28, 0)
            if section.input then
                row.source = W.Button(row, "", 76, nil, nil, "flat", 26)
                row.source:SetPoint("RIGHT", -28, 0)
            end
            row.remove = W.CloseButton(row, 24, nil, nil, "flat")
            row.remove:SetPoint("RIGHT")
            row.remove.hoverDanger, row.remove.danger = true, true
            row.remove:HookScript("OnLeave", function(self) self.label:SetTextColor(unpack(W.colors.muted)) end)
            row.remove.Paint()
            row.remove.label:SetTextColor(unpack(W.colors.muted))
            section.rows[index] = row
        end
        render(row, value, index)
        row:Show()
    end
    for index = #entries + 1, #section.rows do section.rows[index]:Hide() end
    section.count = #entries
    section.empty:SetShown(#entries == 0)
end

-- Preserve the chosen source label while inactive. Only Always Hidden locks the choice.
local function BindSource(row, member, id)
    local button, record = row.source, member.record
    local source = record and record.followGroup
    if source and not G.Name(source) then source = nil end
    local label = source == id and "Group" or source and "Other" or "Own"
    local help = source and "Following " .. Caption(G.Name(source)) or "Using this frame’s own rules"
    local paused = record and record.justHide
    local inactive = source and not G.State(source)
    if paused then help = "Always Hidden pauses this choice."
    elseif inactive then help = Caption(G.Name(source)) .. " is off. Using this frame’s own rules." end
    button.label:SetText(label)
    button.help = member.blocked and "Repair this frame’s settings first." or help
    button.labelTone = (paused or inactive) and W.colors.disabled or label == "Group" and W.colors.accent
        or label == "Other" and W.colors.warning or W.colors.text
    button:SetEnabled(record ~= nil and not paused and not member.blocked)
    button:SetScript("OnClick", function() UI.CycleMember(member.entry, id) end)
    button.Paint()
end

function G.Render()
    if not G.frame then Create() end
    local id = G.selected
    if G.renderedGroup and G.renderedGroup ~= id then G.Flush(); G.activeArea = nil end
    G.renderedGroup = id
    G.frame:Show()
    local active, forced = G.State(id)
    G.enable:SetChecked(active == true)
    G.force:Show()
    G.force:SetEnabled(active == true)
    G.force:SetChecked(forced == true)
    G.frames.input:SetCompletion("")
    local members, available, categories = MemberLists()
    G.frames.title.caption:SetText("Members (" .. #members .. ")")
    G.frames.available, G.frames.categories = available, categories
    local enabled = type(api.GroupAreas) == "function"
    G.frames.input:SetEnabled(enabled and #available > 0)
    G.areas.add:SetEnabled(enabled)
    RenderRows(G.frames, members, function(row, member)
        local entry = member.entry
        BindSource(row, member, id)
        row.link.label:SetText(Caption(entry.label) .. (member.triggerOnly and "  -  Trigger only" or ""))
        row.link.help = Caption(entry.label) .. (member.triggerOnly and "\nReveals the group but stays hidden on hover." or "")
        row.link:SetScript("OnClick", function()
            UI.tab = "Behavior"
            UI.Select(entry)
        end)
        row.remove.help = member.blocked and "Repair this frame's saved settings to edit its membership" or "Remove frame from group"
        row.remove:SetEnabled(enabled and not member.blocked)
        row.remove:SetScript("OnClick", function()
            if not UI.ChangeGroupMember(entry, id, false) then return end
            G.Keep(id)
            UI.GroupsChanged()
        end)
    end)
    local areas = Areas(id)
    if not G.activeArea or not areas[G.activeArea] then G.activeArea = areas[1] and 1 or nil end
    G.areas.title.caption:SetText("Hover Areas (" .. #areas .. ")")
    RenderRows(G.areas, areas, function(row, area, slot)
        row.slot = slot
        if not row.fields then
            MakeCoordinateFields(row)
            row.link:ClearAllPoints()
            row.link:SetPoint("TOPLEFT", 0, 0)
            row.link:SetPoint("TOPRIGHT", -28, 0)
            row.remove:ClearAllPoints()
            row.remove:SetPoint("TOPRIGHT")
        end
        row.link.label:SetText(("Area %d"):format(slot))
        row.link.help = "Select this hover area"
        row.link:SetScript("OnClick", function() SelectArea(slot) end)
        UpdateFields(slot, area)
        row.remove.help = "Remove hover area"
        row.remove:SetEnabled(enabled)
        row.remove:SetScript("OnClick", function()
            table.remove(EditGroup(id).areas, slot)
            if G.activeArea and G.activeArea > slot then G.activeArea = G.activeArea - 1 end
            UI.GroupsChanged()
        end)
    end)
    local layer = Overlay()
    layer:RegisterEvent("PLAYER_REGEN_DISABLED")
    layer:RegisterEvent("PLAYER_REGEN_ENABLED")
    pcall(layer.RegisterEvent, layer, "GLOBAL_MOUSE_UP")
    G.PaintAreas()
    UI.LayoutInspector()
end

function G.Layout(width)
    local height = L.Stack(G.frame.blocks, width)
    G.frame:SetHeight(height)
    return height
end

function G.Suspend()
    G.Flush()
    if G.frame then G.frame:Hide() end
    if overlay then
        overlay:Hide()
        overlay:UnregisterAllEvents()
    end
end
