-- Manage frame selection, pending drafts and the configuration window.
local _, UI = ...
local M, W, S = UI.Model, UI.Controls, UI.Storage
local api, R, T, G = M.api, UI.Rules, UI.RuleLinks, UI.MouseoverGroups
UI.additions, UI.removals, UI.drafts, UI.issues, UI.tab = {}, {}, {}, {}, "Behavior"
UI.pendingByRegion, UI.removedPicks = {}, {}
local defaultEntry = {defaults = true, index = "__KongDefaultVisibility", label = "Default Visibility"}

local function EntryKey(entry)
    return entry.key or entry.saved or entry.index
end
UI.EntryKey = EntryKey

local function PendingCount()
    local count = #UI.additions + (next(G.changes) and 1 or 0)
    for _ in pairs(UI.removals) do count = count + 1 end
    for entryKey in pairs(UI.drafts) do
        if not UI.removals[entryKey] then count = count + 1 end
    end
    if UI.editing and UI.selected and not UI.selected.temporary
        and not UI.drafts[EntryKey(UI.selected)] and not UI.removals[EntryKey(UI.selected)] then
        count = count + 1
    end
    return count
end

function UI.HasPending()
    return PendingCount() > 0
end

local function FadeStatus(box)
    local elapsed = GetTime() - box.fadeAt
    if elapsed >= .1 then UI.Status()
    elseif elapsed >= 0 then box:SetAlpha(1 - elapsed / .1) end
end

function UI.Status(text, success)
    UI.message = text or ""
    local window = UI.window
    if not window then return end
    local box = window.statusBox
    W.HideTooltip(box)
    box.help = UI.message
    box:EnableMouse(UI.message ~= "")
    box:SetAlpha(1)
    box.fadeAt = success and GetTime() + 3 or nil
    box:SetScript("OnUpdate", success and FadeStatus or nil)
    window.status:SetText(UI.message)
    local color = UI.HasPending() and W.colors.warning or success and W.colors.success or W.colors.muted
    window.status:SetTextColor(unpack(color))
end

function UI.UpdateActions()
    local count = PendingCount()
    local suffix = count > 0 and (" (" .. count .. ")") or ""
    UI.window.apply.label:SetText("Apply" .. suffix)
    UI.window.apply:SetEnabled(count > 0)
    UI.window.revert:SetEnabled(count > 0)
    UI.window.feedback(count > 0)
end

local function PendingText()
    local entry = UI.selected
    local issue = entry and UI.issues[EntryKey(entry)]
    UI.Status(issue and (entry.label .. " - " .. issue) or "Pending changes")
    UI.UpdateActions()
end

local function PaintDefaultTile()
    local entry, row = defaultEntry, UI.window.defaultVisibility
    local pending, issue = UI.drafts[EntryKey(entry)], UI.issues[EntryKey(entry)]
    UI.Sidebar.PaintTile(row, UI.selected and UI.selected.defaults or false,
        issue and "danger" or pending and "warning" or nil)
    row.help = "Visibility and fade defaults for the active profile"
        .. (pending and "\nPending changes" or "") .. (issue and ("\n" .. issue) or "")
end

function UI.GroupsChanged()
    UI.RefreshList()
    UI.RenderPanel()
    PendingText()
end

function UI.MarkDirty()
    if UI.groupView then
        G.MarkDirty()
        PendingText()
        UI.UpdateInspector()
        return
    end
    local entry = UI.selected
    local first = not UI.dirty or UI.issues[EntryKey(entry)] ~= nil
    UI.issues[EntryKey(entry)] = nil
    if entry.temporary then
        entry.draft = UI.draft
    else
        local pending = UI.drafts[EntryKey(entry)] or {entry = entry}
        pending.draft = UI.draft
        UI.drafts[EntryKey(entry)] = pending
    end
    UI.dirty = true
    if first then
        if entry.defaults then PaintDefaultTile() else UI.Sidebar.UpdatePending(EntryKey(entry)) end
    end
    PendingText()
    UI.UpdateInspector()
end

function UI.InputChanged(edit)
    UI.invalidInput = nil
    if edit:GetText() == edit.lastCommitted then UI.EndInput(edit); return end
    UI.editing = edit
    PendingText()
end

function UI.EndInput(edit)
    if UI.editing ~= edit then return end
    UI.editing = nil
    if not UI.HasPending() then UI.Status() end
    UI.UpdateActions()
end

function UI.FlushEdits()
    UI.Editor.Flush()
    UI.Visibility.Flush()
    G.Flush()
end

local function GroupsFor(frameKey)
    return frameKey ~= nil and api.GroupNames(frameKey) or {}
end

function UI.GroupNames()
    local names = {}
    for _, name in ipairs(api.GroupNames()) do names[name] = true end
    for entryKey, pending in pairs(UI.drafts) do
        if not UI.removals[entryKey] then
            for _, name in ipairs(pending.draft.groups) do names[name] = true end
        end
    end
    for _, entry in ipairs(UI.additions) do
        for _, name in ipairs(entry.draft and entry.draft.groups or {}) do names[name] = true end
    end
    return names
end

function UI.PathLabel(frameKey)
    if type(frameKey) ~= "string" then return "Unnamed region - session only" end
    return frameKey:gsub('%["([%a_][%w_]*)"%]', ".%1"):gsub("^%.", "")
end

function UI.CurrentRegion(entry)
    return entry.key and api.EditRegion(entry.key)
end

function UI.EntryCurrent(entry)
    if entry.group then return entry == UI.selected and UI.groupView and G.selected == entry.group end
    if entry.temporary then return not api.Registered(entry.region) end
    if entry.defaults then return entry.revision == api.DefaultsVersion() end
    return api.CheckEdit(entry.key, entry.revision, UI.CurrentRegion(entry), entry.saved)
end

-- List entries describe one observed state. Refreshing the list must not
-- silently refresh a pending draft or an already open confirmation dialog.
local function FrameEntry(region, saved, frameKey, label)
    local editKey, revision = api.EditTarget(region, saved)
    return {region = region, saved = saved, index = frameKey, label = label,
        key = editKey, revision = revision, loadIssue = saved and api.PendingIssue(saved)}
end
UI.FrameEntry = FrameEntry

local function ClearDraft()
    R.Reset()
    UI.selected, UI.draft, UI.dirty = nil, nil, false
    UI.editing, UI.invalidInput = nil, nil
end

local function ClearPending()
    UI.additions, UI.removals, UI.drafts, UI.issues = {}, {}, {}, {}
    UI.pendingByRegion, UI.removedPicks = {}, {}
    G.changes, G.version = {}, nil
end

function UI.SyncProfile()
    local profile = api.Profile()
    local changed = UI.profileRecord and UI.profileRecord ~= profile
    UI.profileRecord = profile
    if changed then
        UI.Picker.Stop()
        UI.FrameSearch.Close()
        UI.FrameDiscovery.Reset()
        UI.Picker.SidebarHover()
        ClearDraft(); ClearPending()
        UI.groupView, G.selected = nil, nil
    end
    return changed
end

function UI.DropAddition(entry)
    UI.pendingByRegion[entry.region] = nil
    for index, item in ipairs(UI.additions) do
        if item == entry then table.remove(UI.additions, index); break end
    end
end

-- A failed live export must not fall through to an outdated saved record.
local function ReadRecord(entry, region)
    if entry.defaults then return {TriggerDefaults = M.Copy(api.Defaults())} end
    if region then return api.Export(region) end
    return M.Copy(entry.saved)
end

-- Flush the current editor before switching frames. A profile change invalidates
-- the requested selection and any draft from the old profile.
function UI.Select(entry, discard)
    UI.FlushEdits()
    if UI.SyncProfile() then
        W.ClosePopups()
        UI.RefreshList()
        UI.RenderPanel(true)
        UI.UpdateActions()
        UI.Status("Profile changed - unsaved changes discarded")
        return
    end
    local previous, inputIssue = UI.selected, UI.invalidInput
    local same = UI.selected and EntryKey(UI.selected) == EntryKey(entry)
    if same and UI.dirty and not discard then return end
    -- Prefer the pending entry and its draft together. A stale list entry can be
    -- refreshed only if it still identifies the same edit target.
    local pending = UI.drafts[EntryKey(entry)]
    if pending then
        entry = pending.entry
    elseif entry.defaults then
        entry.revision = api.DefaultsVersion()
    elseif not entry.temporary and not UI.EntryCurrent(entry) then
        local current = UI.CurrentRegion(entry)
        local frameKey = current and api.FramePathFor(current) or entry.saved and entry.saved.index
        local fresh
        if current then
            fresh = FrameEntry(current, nil, frameKey, UI.PathLabel(frameKey))
        elseif entry.saved then
            UI.RefreshList()
            fresh = UI.listSnapshot and UI.listSnapshot.saved[entry.saved]
        end
        if not fresh or fresh.key ~= entry.key or not UI.EntryCurrent(fresh) then
            UI.Status(api.StaleEdit)
            return
        end
        entry = fresh
    end
    local draft = pending and pending.draft or entry.temporary and entry.draft
    local region = not entry.defaults and UI.CurrentRegion(entry) or nil
    local issue = entry.saved and api.PendingIssue(entry.saved)
    local brokenSettings = issue and issue.kind == "settings"
    entry.loadIssue = issue
    if brokenSettings then draft = nil end
    if not draft and not brokenSettings then
        local record, reason = ReadRecord(entry, region)
        if not record then UI.Status(reason or "Frame is no longer available"); return end
        draft = {record = record, groups = entry.defaults and {} or region and api.Groups(region) or GroupsFor(record.index)}
    end
    W.ClosePopups()
    R.Reset()
    if not same and not entry.defaults then UI.tab = UI.preferredFrameTab or "Behavior" end
    if UI.tab == "Members" then UI.tab = "Behavior" end
    UI.selected, UI.groupView = entry, nil
    if not entry.defaults and not entry.temporary then entry.region = region end
    UI.draft = draft
    if draft and not entry.defaults then T.Remember(draft.record) end
    UI.dirty = entry.temporary == true or pending ~= nil
    UI.editing, UI.invalidInput = nil, nil
    UI.RefreshList()
    UI.RenderPanel(not same)
    if UI.HasPending() then PendingText()
    else UI.UpdateActions(); UI.Status() end
    if not same and previous and inputIssue and not UI.issues[EntryKey(entry)] then
        UI.Status(previous.label .. " - " .. inputIssue)
    end
end

function UI.SelectDefaults() UI.Select(defaultEntry) end

-- Keep group navigation out of frame persistence and removal lists.
function UI.SelectGroups(id)
    UI.FlushEdits()
    local changed = UI.SyncProfile()
    W.ClosePopups()
    ClearDraft()
    UI.groupView = true
    if not changed and id then G.selected = id end
    UI.Sidebar.ExpandGroups()
    UI.RefreshList()
    UI.Sidebar.RevealGroup(G.selected)
    UI.RenderPanel(true)
    UI.UpdateActions()
    UI.Status(UI.HasPending() and "Pending changes" or nil)
end
-- Use draft rules for the trigger-only label when a pending source supersedes the live frame.
function UI.GroupMemberSettings(entry)
    local entryKey = EntryKey(entry)
    local pending = UI.drafts[entryKey]
    local draft = pending and pending.draft or entry.draft
    local region = UI.CurrentRegion(entry)
    if region and not draft and not next(G.changes) then return api.Groups(region), true, api.TriggerOnly(region), api.RecordForFrame(region) end
    local record = draft and draft.record or entry.saved or entry.record or region and api.RecordForFrame(region)
    local mouse = record and record.mouseoverEnabled
    if record and record.followGroup then
        local enabled, _, reveal = G.State(record.followGroup)
        if enabled then mouse = reveal end
    end
    local triggerOnly = record and record.managementEnabled ~= false and not record.justHide
        and mouse == false and (region ~= nil or entry.temporary)
    return draft and draft.groups or GroupsFor(entry.index), record ~= nil, triggerOnly, record
end

-- Stage membership on the frame's existing draft to preserve unrelated edits.
-- Temporary entries carry their own draft until the frame is created.
local function EditMember(entry, change)
    -- A new pick can reuse the same path after Revert. Check the original draft first.
    if entry.temporary and UI.pendingByRegion[entry.region] ~= entry then return end
    local entryKey = EntryKey(entry)
    if UI.removals[entryKey] or entry.loadIssue and entry.loadIssue.kind == "settings" then return end
    local selected = not UI.groupView and UI.selected and EntryKey(UI.selected) == entryKey
    local pending = UI.drafts[entryKey]
    if pending then entry = pending.entry elseif selected then entry = UI.selected end
    if not UI.EntryCurrent(entry) then UI.Status(api.StaleEdit); return end
    local draft = pending and pending.draft or entry.draft or selected and UI.draft
    local region = UI.CurrentRegion(entry)
    if not draft then
        local record, reason = ReadRecord(entry, region)
        if not record then UI.Status(reason or "Frame is no longer available"); return end
        draft = {record = record, groups = region and api.Groups(region) or GroupsFor(entry.index)}
    end

    if not change(draft) then return end
    if entry.temporary then
        entry.draft = draft
    elseif not pending then
        UI.drafts[entryKey] = {entry = entry, draft = draft}
    end
    if selected then UI.draft, UI.dirty = draft, true end
    UI.issues[entryKey] = nil
    return true
end

function UI.ChangeGroupMember(entry, id, add, force)
    return EditMember(entry, function(draft)
        local slot
        for i, name in ipairs(draft.groups) do
            if name == id then slot = i; break end
        end
        if force then
            if not slot or draft.record.followGroup == id then return end
            G.RememberSource(draft, id)
            draft.record.followGroup = id
        elseif add then
            if slot then return end
            G.Join(draft.record, id, true)
            draft.groups[#draft.groups + 1] = id
            table.sort(draft.groups)
        elseif slot then
            table.remove(draft.groups, slot)
            G.Join(draft.record, id, false)
        else
            return
        end

        G.CheckForce(draft)
        return true
    end)
end

function UI.CycleMember(entry, id)
    if not UI.groupView or G.selected ~= id then return end
    UI.FlushEdits()
    if EditMember(entry, function(draft) return G.Cycle(draft, id) end) then UI.GroupsChanged() end
end

function UI.ToggleManagement(entry)
    UI.FlushEdits()
    if not EditMember(entry, function(draft)
        draft.record.managementEnabled = draft.record.managementEnabled == false
        return true
    end) then return end
    UI.Sidebar.UpdatePending(EntryKey(entry))
    PendingText()
    UI.Picker.RefreshConfigHighlight()
    if UI.groupView or UI.selected and EntryKey(UI.selected) == EntryKey(entry) then UI.RenderPanel() end
end

function UI.SetTab(name)
    if UI.TabLocked(name) or (UI.selected and UI.selected.defaults) then return end
    if not UI.groupView then UI.preferredFrameTab = name end
    if UI.tab == name then return end
    UI.FlushEdits()
    W.ClosePopups()
    UI.tab = name
    UI.RenderPanel(true)
end

function UI.SetManagement(checked)
    if not UI.draft or UI.selected.defaults then return end
    if checked ~= (UI.draft.record.managementEnabled ~= false) then UI.ToggleManagement(UI.selected) end
end

local function StageAddition(region, path, preset, fromPicker)
    -- Only a second world click can set aside a draft. Explicit presets and
    -- search results always start fresh, even if they resolve to the same frame.
    local entry = fromPicker and UI.removedPicks[region]
    UI.removedPicks[region] = nil
    if not entry or entry.index ~= path then
        local record = preset or M.NewRecord()
        record.index = path or {}
        entry = {temporary = true, region = region, index = record.index, record = record,
            label = path and UI.PathLabel(path) or "Unnamed region",
            draft = {record = M.Copy(record), groups = GroupsFor(record.index), newPath = path}}
    end
    local previous = UI.additions[#UI.additions]
    entry.order = previous and previous.order + 1 or 1
    UI.additions[#UI.additions + 1] = entry
    UI.pendingByRegion[region] = entry
    return entry
end

-- Presets preflight the complete selection before staging. Select and rebuild
-- the sidebar once, after all ordinary drafts are visible to Apply and Revert.
function UI.StagePreset(members, group, source)
    local first
    for _, member in ipairs(members) do
        local entry = StageAddition(member.region, member.path, member.record)
        if group then
            entry.draft.groups[#entry.draft.groups + 1] = group
            if member.follow then entry.draft.record.followGroup = group end
        end
        first = first or entry
    end
    if first and source then G.Keep(group, source) end
    if first then UI.Select(first, true) end
    return first
end

function UI.PickRegion(region, explicitPath, preset, fromPicker, selectOnly)
    if api.IsReservedRegion(region) or not api.CanReadRegion(region) then
        UI.Status("This frame cannot be managed")
        return nil, UI.message
    end
    UI.FlushEdits()
    if UI.SyncProfile() then
        UI.ShowSelection(nil)
        UI.Status("Profile changed - unsaved changes discarded")
        return nil, UI.message
    end
    if api.Registered(region) then
        local entry = UI.listSnapshot and UI.listSnapshot.live[region]
        if not entry or not UI.EntryCurrent(entry) then
            UI.RefreshList()
            entry = UI.listSnapshot.live[region]
        end
        if entry then UI.Select(entry) end
        return entry, "Already managed"
    end
    local pending = UI.pendingByRegion[region]
    if pending then
        UI.Select(pending)
        return pending, "Already pending"
    end
    for _, saved in ipairs(api.SavedFrames() or {}) do
        if type(saved) == "table" and api.ResolvePath(saved.index) == region then
            UI.RefreshList()
            local entry = UI.listSnapshot.saved[saved]
            if entry then UI.Select(entry) end
            return entry, "Already saved"
        end
    end
    if selectOnly then
        UI.Status("This frame changed. Search again.")
        return nil, UI.message
    end
    local path
    if explicitPath then
        if not UI.Picker.CanInspect(region, true) then
            local message = "Cannot safely inspect this frame"
            UI.Status(message)
            return nil, message
        end
        local valid, canonical = api.CheckPath(explicitPath, region)
        if not valid then
            UI.Status(canonical)
            return nil, canonical
        end
        path = canonical
    else
        local ok, found = pcall(UI.Picker.Path, region)
        if ok then path = found end
    end
    local entry = StageAddition(region, path, preset, fromPicker)
    UI.Select(entry, true)
    return entry
end

function UI.Remove(entry, fromPicker)
    if not entry or ((fromPicker or UI.window.fullLayout) and not entry.temporary) then return end
    if entry.temporary and UI.pendingByRegion[entry.region] ~= entry then return end
    UI.FlushEdits()
    if UI.profileRecord ~= api.Profile() then
        UI.Status("Profile changed; select the frame again")
        return
    end
    local selected = UI.selected and EntryKey(UI.selected) == EntryKey(entry)
    if entry.temporary then
        UI.DropAddition(entry)
        if fromPicker then UI.removedPicks[entry.region] = entry end
        if selected then ClearDraft() end
    else
        local draft = UI.drafts[EntryKey(entry)]
        if not UI.EntryCurrent(entry) or (draft and not UI.EntryCurrent(draft.entry)) then
            UI.Status(api.StaleEdit)
            UI.RefreshList()
            return
        end
        UI.removals[EntryKey(entry)] = {entry = entry}
    end
    UI.issues[EntryKey(entry)] = nil
    UI.RefreshList()
    if selected then UI.RenderPanel(true) end
    UI.UpdateActions()
    UI.Status(entry.temporary and "Pending frame removed" or "Pending removal - Apply to remove, Revert to keep")
end

function UI.RefreshList()
    local window = UI.window
    if not window or not window.search then return end
    local savedFrames = api.SavedFrames()
    local entries, live, saved = {}, {}, {}
    local liveCount = 0
    for region, frameKey in api.FramePaths do
        local entry = FrameEntry(region, nil, frameKey, UI.PathLabel(frameKey))
        entries[#entries + 1], live[region] = entry, entry
        liveCount = liveCount + 1
    end
    for slot, record in ipairs(savedFrames or {}) do
        saved[slot] = record
        if type(record) == "table" and not api.FrameForRecord(record) then
            local label = type(record.index) == "string" and UI.PathLabel(record.index) or "Saved entry " .. slot
            local entry = FrameEntry(nil, record, record.index, label)
            entries[#entries + 1] = entry
            saved[record] = entry
        end
    end
    for _, entry in ipairs(UI.additions) do entries[#entries + 1] = entry end
    table.sort(entries, function(a, b) return a.label:lower() < b.label:lower() end)
    UI.entries = entries
    UI.listSnapshot = {profile = api.ProfileKey(), live = live, count = liveCount, saved = saved, frames = savedFrames}
    local choices = G.Choices()
    if UI.groupView then
        local found
        for _, choice in ipairs(choices) do if choice.id == G.selected then found = true; break end end
        if not found then G.selected = choices[1] and choices[1].id end
        G.Bind()
        if not G.selected then UI.groupView, UI.tab = nil, "Behavior" end
    end
    UI.Sidebar.Prepare(entries, choices)
    UI.Sidebar.Filter(window.fullLayout and "" or window.search:GetText():lower())
    local label = api.ProfileLabel()
    UI.Window.UpdateProfile(window, label)
    PaintDefaultTile()
    UI.Picker.SyncSelection()
end

local function ListChanged()
    local state, frames = UI.listSnapshot, api.SavedFrames()
    if not state or state.profile ~= api.ProfileKey() or state.frames ~= frames then return true end
    local liveCount = 0
    for region, frameKey in api.FramePaths do
        local entry = state.live[region]
        if not entry or entry.index ~= frameKey or not api.CheckEdit(entry.key, entry.revision, region) then return true end
        liveCount = liveCount + 1
    end
    if liveCount ~= state.count then return true end
    local savedCount = 0
    for slot, record in ipairs(frames or {}) do
        if state.saved[slot] ~= record then return true end
        savedCount = slot
        if type(record) == "table" then
            local entry = state.saved[record]
            if api.FrameForRecord(record) then
                if entry then return true end
            elseif not entry or entry.index ~= record.index or entry.loadIssue ~= api.PendingIssue(record)
                or entry.revision ~= api.EditRevision(entry.key) then
                return true
            end
        end
    end
    return savedCount ~= #state.saved
end

function UI.FilterList()
    if not UI.window or not UI.window.search then return end
    if UI.SyncProfile() then
        UI.RefreshList()
        UI.RenderPanel(true)
        UI.UpdateActions()
        return
    end
    if ListChanged() then UI.RefreshList(); return end
    UI.Sidebar.Filter(UI.window.fullLayout and "" or UI.window.search:GetText():lower())
end

function UI.SetPickerActive(enabled)
    local settings = S.Initialize()
    if settings.version == 1 then settings.pickerEnabled = enabled == true end
    if enabled then
        UI.FlushEdits()
        if UI.SyncProfile() then UI.ShowSelection(nil) end
        UI.Picker.Start()
    else
        UI.Picker.Stop()
    end
end

function UI.ToggleCompact()
    local window = UI.window
    local compact = not window.fullLayout
    UI.FlushEdits()
    UI.FrameSearch.Close()
    window.search:ClearFocus()
    W.ClosePopups()
    UI.Picker.CloseMenu()
    UI.Sidebar.Cancel()
    UI.Picker.SidebarHover()
    UI.SuspendInspector()
    UI.Sidebar.compactExpanded = nil
    local saved = UI.Window.SetCompact(window, compact)
    UI.RefreshList()
    local same = saved.selection == UI.selected and saved.group == G.selected
    if compact or not same then
        if UI.selected and not UI.selected.defaults then UI.Sidebar.Reveal(UI.selected) end
    else
        window.frameList:SetVerticalScroll(saved.scroll)
        UI.Layout.ClampScroll(window.frameList)
    end
    UI.RenderPanel(not same)
    if not compact and same then
        window.detail:SetVerticalScroll(saved.detailScroll)
        UI.Layout.ClampScroll(window.detail)
    end
    UI.UpdateActions()
end

function UI.ShowSelection(entry)
    if entry and entry.group then
        ClearDraft()
        UI.RefreshList()
        UI.RenderPanel(true)
        UI.UpdateActions()
        return
    end
    if entry and (entry.defaults or entry.temporary or UI.drafts[EntryKey(entry)] or UI.removals[EntryKey(entry)]
        or UI.CurrentRegion(entry) or UI.EntryCurrent(entry)) then
        UI.Select(entry, true)
    else
        ClearDraft()
        UI.RefreshList()
        UI.RenderPanel(true)
        UI.UpdateActions()
    end
end

function UI.Revert()
    UI.FrameSearch.Close()
    UI.FlushEdits()
    W.ClosePopups()
    UI.SyncProfile()
    UI.invalidInput = nil
    local selected = UI.selected
    if selected and selected.saved and not UI.EntryCurrent(selected) then
        UI.RefreshList()
        for _, item in ipairs(UI.entries) do
            if item.key == selected.key then selected = item; break end
        end
    end
    ClearPending()
    UI.ShowSelection(selected and not selected.temporary and selected or nil)
    UI.Status("Changes reverted", true)
end

function UI.PasteSettings(bundle, title, adapt, labels, optInGroups)
    if not UI.draft then return end
    local valid, errorMessage = UI.Templates.ValidateBundle(bundle)
    if not valid then UI.Status(errorMessage); return end
    UI.FlushEdits()
    local destination = UI.draft
    local available = M.Copy(bundle.scopes)
    if not adapt and available.groups == nil and available.mouseover then available.groups = true end
    if UI.groupView then
        available.groups = nil
        available.other = nil
        labels = {mouseover = "Mouseover", fade = labels and labels.fade or "Visibility"}
    elseif destination.record.followGroup and G.Active(destination) then
        available.conditions, available.fade, available.mouseover = nil, nil, nil
    end
    W.Scope(title, available, function(scopes)
        if destination ~= UI.draft then UI.Status("Frame changed; start this action again"); return end
        local result, reason = UI.Templates.Paste(UI.draft, bundle, scopes)
        if not result then UI.Status(reason); return end
        local memberships = scopes.groups or scopes.groups == nil and scopes.mouseover
        if memberships then result.groups = G.GroupKeys(result.groups) end
        local note
        if adapt then
            local accepted
            accepted, note = adapt(result, scopes)
            if not accepted then UI.Status(note); return end
        end
        if memberships and not UI.groupView then
            local ok, problem = G.ReconcileMemberships(destination, result)
            if not ok then UI.Status(problem); return end
            G.CheckForce(result)
        end
        R.Reset()
        UI.draft = result
        UI.MarkDirty()
        UI.RenderPanel()
        if note then UI.Status(note) end
    end, labels, optInGroups)
end

local function ChangeProfile(command, name)
    if command == "create" or command == "copy" then
        local reason
        name, reason = api.ValidateProfileName(name)
        if not name then UI.Status(reason); return end
    elseif command == "load" and name == api.ProfileKey() then
        UI.Status("That profile is already active")
        return
    elseif command == "delete" then
        api.ProfileCommand(command, name)
        UI.RefreshList()
        return
    end

    local expected = api.Profile()
    local function Run()
        if expected ~= api.Profile() then UI.Status("Profile changed - start again"); return end
        UI.FrameSearch.Close()
        UI.Picker.SidebarHover()
        local source = api.ProfileKey()
        R.DetachListeners()
        UI.Sidebar.Cancel()
        if command == "restore" then
            local ok, reason = api.ResolveHeld(name.profile, name.path, name.saved, true)
            if not ok then UI.RenderPanel(); UI.Status(reason); return end
        elseif command == "reset" then
            local ok, reason = api.ResetProfile(name)
            if not ok then UI.RenderPanel(); UI.Status(reason); return end
        else
            api.ProfileCommand(command, name)
            if api.ProfileKey() == source then
                UI.RenderPanel()
                UI.Status("The profile could not be changed")
                return
            end
        end
        ClearDraft()
        ClearPending()
        UI.groupView, G.selected = nil, nil
        UI.profileRecord = api.Profile()
        UI.FrameDiscovery.Reset()
        UI.Picker.Refresh(true)
        UI.RefreshList()
        UI.RenderPanel(true)
        UI.UpdateActions()
        UI.Status(command == "reset" and "Profile reset" or "Profile loaded")
        api.PreviewAll()
    end
    UI.FlushEdits()
    if UI.HasPending() then W.Message("Change profile", "Discard unsaved changes?", Run) else Run() end
end

local function ReviewSettings(profile, x)
    local list, present = api.ImportDetails(profile), {}
    for _, frame in ipairs(profile.Frames) do
        local path = type(frame) == "table" and api.PathKey(frame.index)
        if path then present[path] = true end
    end
    for path, saved in pairs(x.held or {}) do
        list[#list + 1] = {profile = profile, label = path, path = path, saved = saved,
            category = present[path] and "Changed" or "Removed", active = present[path]}
    end
    for name in pairs(x.missingAreas or {}) do
        list[#list + 1] = {label = tostring(name), category = "Group areas"}
    end
    for name in pairs(x.missingGroups or {}) do
        list[#list + 1] = {label = tostring(name), category = "Group members"}
    end
    for _, frame in ipairs(x.rejected or {}) do
        local problem = api.RecordProblem(frame)
        list[#list + 1] = {label = tostring(type(frame) == "table" and frame.index or "Invalid frame"), category = "Invalid",
            detail = problem, help = problem}
    end
    for _, item in ipairs(x.invalidEntries or {}) do
        list[#list + 1] = {label = tostring(item.path), category = "Invalid", detail = item.reason, help = item.reason}
    end
    W.Choose("Inactive profile settings", list, function(item)
        if item.profile and item.profile ~= api.Profile() then UI.Status("Profile changed"); return end
        if item.detail then
            W.Message(item.category, item.label .. "\n" .. item.detail)
            return
        end
        if not item.active then
            UI.Status(item.path and "Settings retained. Add this frame again to review them." or "Inactive data retained for recovery.")
            return
        end
        W.Choose(item.label, {{label = "Restore saved Kong settings", restore = true},
            {label = "Keep current settings and discard the saved variant"}}, function(choice)
            W.Message("Resolve profile change", choice.label .. " for " .. item.label .. "?", function()
                UI.FlushEdits()
                if UI.HasPending() then UI.Status("Apply or revert edits first"); return end
                if profile ~= api.Profile() then UI.Status("Profile changed"); return end
                if choice.restore then ChangeProfile("restore", item)
                else
                    local ok, reason = api.ResolveHeld(profile, item.path, item.saved, false)
                    UI.Status(ok and "Current settings kept" or reason)
                end
            end)
        end)
    end)
end

-- Recheck the proposed destination on click. A stale Create must never
-- overwrite a profile added while the menu was open.
local function CharacterProfileEntry()
    local character, existing = api.CharacterProfile()
    return {
        label = existing and "Use character profile" or "Create character profile",
        disabled = not character or existing == api.ProfileKey(),
        help = character or "Your full character name is unavailable.",
        action = function()
            local label, key = api.CharacterProfile()
            if not label or character ~= label or key ~= existing then
                UI.Status("Character profile changed - open the menu again")
                return
            end
            ChangeProfile(key and "load" or "copy", key or label)
        end,
    }
end

function UI.ProfileMenu()
    local profiles = M.Profiles()
    local removable
    for _, item in ipairs(profiles) do
        if not item.current and item.name ~= api.DefaultProfile then removable = true; break end
    end
    local shared = api.ProfileKey() == api.DefaultProfile
    local entries = {
        {label = "New profile", action = function()
            W.Message("New profile", "Profile name", function(name) ChangeProfile("create", name) end, "", "Create Profile", api.ValidateProfileName)
        end},
        {label = "Copy current profile", action = function()
            W.Message("Copy profile", "New profile name", function(name) ChangeProfile("copy", name) end, "", "Copy Profile", api.ValidateProfileName)
        end},
        CharacterProfileEntry(),
        {label = "Rename current profile", disabled = shared, help = shared and "The shared Default profile keeps its name." or nil,
            action = function()
                local profile = api.Profile()
                W.Message("Rename profile", "New profile name", function(name)
                    if profile ~= api.Profile() then UI.Status("Profile changed - start again"); return end
                    local ok, reason = api.RenameProfile(name)
                    if ok then
                        UI.RefreshList()
                        if UI.selected and UI.selected.defaults then
                            local displayName = api.ProfileLabel()
                            UI.window.path:SetText("Profile defaults - " .. displayName)
                        end
                        UI.Status("Profile renamed")
                    else UI.Status(reason) end
                end, api.ProfileLabel(), "Rename", function(name)
                    return api.ValidateProfileName(name, api.ProfileKey())
                end)
            end},
        {label = "Reset current profile", danger = true, action = function()
            local key, profile = api.ProfileKey(), api.Profile()
            W.Message("Reset profile", "Remove all settings in this profile?", function()
                if profile ~= api.Profile() then UI.Status("Profile changed - start again"); return end
                ChangeProfile("reset", key)
            end)
        end},
        {label = "Delete profile...", danger = true, disabled = not removable, help = not removable and "There are no inactive profiles to delete." or nil,
            action = function()
                local items = {}
                for _, item in ipairs(M.Profiles()) do
                    if not item.current and item.name ~= api.DefaultProfile then
                        items[#items + 1] = {label = item.label, name = item.name, category = "Profile", danger = true}
                    end
                end
                W.Choose("Delete profile", items, function(item)
                    W.Message("Delete profile", "Delete " .. item.label .. "?", function() ChangeProfile("delete", item.name) end)
                end)
            end},
    }
    local profile = api.Profile()
    local x = profile and profile._exchange
    if profile and (#api.ImportDetails(profile) > 0 or x and (x.held or x.rejected or x.missingAreas or x.missingGroups or x.invalidEntries)) then
        entries[#entries + 1] = {label = "Review inactive settings...", action = function()
            if profile == api.Profile() then ReviewSettings(profile, x or {}) end
        end}
    end
    entries[#entries + 1] = {divider = true}
    for _, item in ipairs(profiles) do
        entries[#entries + 1] = {label = item.label, selected = item.current,
            action = function() ChangeProfile("load", item.name) end}
    end
    return entries
end

local function EditFramePath()
    if not UI.draft then return end
    UI.FlushEdits()
    local draft, entry = UI.draft, UI.selected
    W.Message("Edit persistence path", "Frame name or path - saved with Apply", function(value)
        if UI.draft ~= draft then return end
        draft.newPath = value
        UI.MarkDirty()
    end, draft.newPath or (type(draft.record.index) == "string" and draft.record.index or ""), "Set Path", function(text)
        if UI.draft ~= draft then return nil, "Frame changed. Open the dialog again." end
        return api.CheckPath(text, entry.temporary and entry.region or UI.CurrentRegion(entry), entry.saved)
    end)
end

local function NamedSource()
    local source = M.Copy(UI.draft)
    source.groups = {}
    for _, id in ipairs(UI.draft.groups) do
        local name = G.Name(id)
        if name then source.groups[#source.groups + 1] = name end
    end
    return source
end

local actions = {
    use = {"Use Frame Preset...", function() UI.Presets.UseSelected() end},
    copy = {"Copy Settings...", function()
        if not UI.draft then return end
        UI.FlushEdits()
        local source = NamedSource()
        local scopes = UI.groupView and {conditions=true, fade=true, mouseover=true, groups=false} or S.all
        W.Scope("Copy settings", scopes, function(scopes) S.Copy(source, scopes); UI.Status("Settings copied") end)
    end},
    paste = {"Paste Settings...", function()
        if S.clipboard then UI.PasteSettings(S.clipboard, "Paste settings - replace selected sections") else UI.Status("Copy settings from a frame first") end
    end},
    reset = {"Reset Settings...", function()
        if not UI.draft then return end
        local bundle = UI.Templates.Transfer({record = M.NewRecord(), groups = {}}, S.all)
        UI.PasteSettings(bundle, "Reset settings - replace selected sections")
    end},
    transfer = {"Copy to Frames...", function()
        if not UI.draft then return end
        UI.FlushEdits()
        if UI.dirty then UI.Status("Apply or Revert before copying directly to other frames"); return end
        local origin = UI.selected
        if not UI.EntryCurrent(origin) then UI.Status(api.StaleEdit); return end
        local source, profile, targets = M.Copy(UI.draft), api.Profile(), {}
        for _, entry in ipairs(UI.entries or {}) do
            if not entry.temporary and not UI.removals[EntryKey(entry)] and type(entry.index) == "string"
                and EntryKey(entry) ~= EntryKey(UI.selected) and not (entry.loadIssue and entry.loadIssue.kind == "settings") then
                targets[#targets + 1] = entry
            end
        end
        if #targets == 0 then UI.Status("No other configured frames"); return end
        W.Scope("Choose sections to copy", S.all, function(scopes)
            local bundle = UI.Templates.Transfer(source, scopes)
            local valid, reason = UI.Templates.ValidateBundle(bundle)
            if not valid then UI.Status(reason); return end
            local ruleEntries = {}
            for index, trigger in ipairs(bundle.conditions or {}) do
                if not T.ConditionOnly(trigger) then
                    local action = trigger.visibilityAction == "hide" and "Hide" or "Show"
                    ruleEntries[#ruleEntries + 1] = {index = index, label = action .. " - " .. M.Summary(trigger.Condition)}
                end
            end
            local function ChooseTargets(rules)
                local selection = rules and {}
                for _, rule in ipairs(rules or {}) do selection[#selection + 1] = rule.index end
                if not ((selection and #selection > 0) or scopes.fade or scopes.mouseover or scopes.groups or scopes.other) then
                    UI.Status("Select at least one section or rule to copy.")
                    return
                end

                W.Targets(targets, function(selected)
                    local names, sections = {}, {}
                    for _, entry in ipairs(selected) do names[#names + 1] = entry.label end
                    for _, item in ipairs({{"conditions", "Rules to add"}, {"fade", "Fade"}, {"mouseover", "Mouseover"}, {"groups", "Group Memberships"}, {"other", "Behavior"}}) do
                        if scopes[item[1]] and (item[1] ~= "conditions" or #selection > 0) then
                            sections[#sections + 1] = item[2]
                        end
                    end
                    if #names == 0 then return end

                    -- Apply the bundle per destination. Recheck revisions and drafts
                    -- before each write. Count only successful changes.
                    local function Transfer()
                        if profile ~= api.Profile() then UI.Status("Profile changed; start again"); return end
                        if not UI.EntryCurrent(origin) then UI.Status(api.StaleEdit); return end
                        local copied, failed, report = 0, 0, {}
                        for _, entry in ipairs(selected) do
                            local ok, reason, stats
                            if profile ~= api.Profile() or not UI.EntryCurrent(entry) then
                                reason = api.StaleEdit
                            elseif UI.drafts[EntryKey(entry)] or UI.removals[EntryKey(entry)] then
                                reason = "Apply or Revert pending changes before copying to this frame."
                            else
                                local region = UI.CurrentRegion(entry)
                                local record
                                record, reason = ReadRecord(entry, region)
                                local draft = {record = record, groups = region and api.Groups(region) or GroupsFor(entry.index)}
                                local result
                                if type(record) == "table" then
                                    result, reason, stats = UI.Templates.Paste(draft, bundle, scopes, selection)
                                end
                                if result and (scopes.groups or scopes.groups == nil and scopes.mouseover) then
                                    local accepted, issue = G.ReconcileMemberships(draft, result)
                                    if not accepted then result, reason = nil, issue end
                                end
                                if result then
                                    local changed = not M.Equal(draft, result)
                                    if not changed then
                                        ok = true
                                    elseif region then
                                        ok, reason = UI.TransferFrame(region, result.record, result.groups, entry)
                                    else
                                        ok, reason = api.ApplyPending(entry.saved, result.record, result.groups, nil, entry.key, entry.revision)
                                    end
                                    if ok and changed then copied = copied + 1 end
                                end
                            end
                            if not ok then
                                failed = failed + 1
                                report[#report + 1] = entry.label .. " - " .. (reason or "Settings are unavailable.")
                            elseif reason and type(reason) == "string" then
                                report[#report + 1] = entry.label .. " - " .. reason
                            elseif stats and (#stats.duplicates > 0 or #stats.rejected > 0) then
                                report[#report + 1] = entry.label .. " - " .. stats.added .. " added, "
                                    .. #stats.duplicates .. " already present"
                                for _, index in ipairs(stats.duplicates) do
                                    report[#report + 1] = M.Summary(bundle.conditions[index].Condition) .. " - already present"
                                end
                                for _, rejected in ipairs(stats.rejected) do
                                    report[#report + 1] = M.Summary(bundle.conditions[rejected.index].Condition)
                                        .. " - " .. rejected.reason
                                end
                            end
                        end
                        UI.RefreshList()
                        local summary = "Copied to " .. copied .. " frame(s)" .. (failed > 0 and (" - " .. failed .. " failed") or "")
                        UI.Status(summary)
                        if #report > 0 then W.Message("Transfer results", summary .. "\n\n" .. table.concat(report, "\n")) end
                    end
                    local ruleNames = {}
                    for _, rule in ipairs(rules or {}) do ruleNames[#ruleNames + 1] = rule.label end
                    local ruleSummary = #ruleNames > 0 and "\n\nAdd rules:\n" .. table.concat(ruleNames, "\n") or ""
                    W.Message("Copy to frames", "Save immediately to: " .. table.concat(names, ", ")
                        .. "\nSections: " .. table.concat(sections, ", ") .. ruleSummary, Transfer)
                end)
            end
            if #ruleEntries > 1 then W.Targets(ruleEntries, ChooseTargets, true)
            else ChooseTargets(scopes.conditions and ruleEntries or nil) end
        end)
    end},
    save = {"Save as Frame Preset...", function()
        if not UI.draft then return end
        UI.FlushEdits()
        local source = NamedSource()
        W.Scope("Save preset sections", S.all, function(scopes)
            W.Message("Save as Frame Preset", "Preset name", function(name)
                name = name:match("^%s*(.-)%s*$")
                local function Save()
                    local ok, reason = S.Save(name, source, scopes)
                    UI.Status(ok and "Preset saved" or reason)
                end
                if S.Templates()[name] then W.Message("Replace preset", "Replace preset " .. name .. "?", Save) else Save() end
            end, "", "Save Preset", function(text)
                local name = text:match("^%s*(.-)%s*$")
                if name == "" or #name > 80 then return nil, "Use a preset name with 1-80 characters" end
                return name
            end)
        end)
    end},
}

function UI.SettingsMenu()
    local entries = {}
    if not UI.draft or UI.selected.defaults then return entries end
    local selected = UI.selected
    if selected.group then
        local id = selected.group
        if G.State(id) then
            for _, item in ipairs({actions.use, actions.copy, actions.paste}) do
                entries[#entries + 1] = {label = item[1], action = item[2], disabled = item == actions.paste and not S.clipboard}
            end
        end
        entries[#entries + 1] = {label = "Rename Group", action = function() G.Rename(id) end}
        entries[#entries + 1] = {label = "Delete Group", action = function() G.Delete(id) end}
        return entries
    end
    if not selected.temporary and not UI.EntryCurrent(selected) then
        entries[#entries + 1] = {label = "Reload this frame", action = function()
            W.Message("Reload this frame", "Discard edits to this frame only?", function()
                if UI.selected ~= selected then return end
                local key = EntryKey(selected)
                UI.drafts[key], UI.removals[key], UI.issues[key] = nil, nil, nil
                ClearDraft()
                UI.RefreshList()
                for _, item in ipairs(UI.entries) do
                    if item.key == key then UI.Select(item, true); return end
                end
                UI.ShowSelection(nil)
                UI.Status("Frame is no longer available")
            end)
        end}
    end
    local function AddAction(item)
        local locked = item == actions.use and UI.draft.record.followGroup and G.Active(UI.draft) ~= nil
        local empty = item == actions.paste and not S.clipboard
        entries[#entries + 1] = {label = item[1], action = item[2], disabled = empty or locked,
            help = locked and "Edit the group or stop following it first." or empty and "Copy settings from a frame first." or nil}
    end
    AddAction(actions.use)
    AddAction(actions.save)
    entries[#entries + 1] = {divider = true}
    AddAction(actions.copy)
    AddAction(actions.paste)
    AddAction(actions.transfer)
    AddAction(actions.reset)
    entries[#entries + 1] = {divider = true}
    entries[#entries + 1] = {label = "Check visibility", action = function()
        if UI.selected == selected then UI.CheckVisibility(selected) end
    end, help = "Check this frame and its parents for visibility conflicts."}
    entries[#entries + 1] = {label = "Edit persistence path", action = EditFramePath,
        help = "Choose the frame name or path Kong will use after reload. Apply to save it."}
    return entries
end

local resourceEvents = {
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
    "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER", "PLAYER_ENTERING_WORLD",
    "PLAYER_SPECIALIZATION_CHANGED", "UPDATE_SHAPESHIFT_FORM", "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED",
    "SPELLS_CHANGED", "UNIT_PET", "ADDON_LOADED",
}

function UI.WindowShown(window)
    UI.Picker.combat = W.InCombat() and true or false
    UI.Window.Fit(window)
    UI.Editor.InvalidateSpellBook()
    M.lib.InvalidatePrimaryPower()
    for _, event in ipairs(resourceEvents) do pcall(window.RegisterEvent, window, event) end
end

-- Window subscriptions refresh open controls only. A combat-time scan can
-- leave a saved spell unresolved until the book is readable again.
function UI.WindowEvent(window, event, unit)
    if event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
        UI.Picker.CombatChanged(event == "PLAYER_REGEN_DISABLED")
        if event == "PLAYER_REGEN_ENABLED" and UI.Editor.trigger then UI.Editor.InvalidateSpellBook() end
        return
    end
    if event == "ADDON_LOADED" then UI.FrameSearch.InvalidateIndex(); return end
    if event == "DISPLAY_SIZE_CHANGED" or event == "UI_SCALE_CHANGED" then
        UI.Window.Fit(window)
        G.PaintAreas()
        UI.Picker.RefreshConfigHighlight()
        return
    end
    local secretUnit = M.lib.IsSecretValue(unit)
    if event == "SPELLS_CHANGED" then UI.Editor.InvalidateSpellBook(); return end
    if event == "UNIT_PET" then
        if secretUnit or unit == "player" then
            UI.Editor.InvalidateSpellBook()
            R.UpdateStatus()
        end
        return
    end
    if event == "PLAYER_ENTERING_WORLD" then UI.FrameSearch.InvalidateIndex() end
    if event == "PLAYER_SPECIALIZATION_CHANGED" or event == "PLAYER_ENTERING_WORLD" then UI.Editor.InvalidateSpellBook() end
    if secretUnit or (event ~= "UNIT_MAXPOWER" and event ~= "UNIT_DISPLAYPOWER" and event ~= "PLAYER_SPECIALIZATION_CHANGED")
        or unit == nil or unit == "player" then
        M.lib.InvalidatePrimaryPower()
        R.UpdateStatus()
    end
end

function UI.WindowHidden(window)
    UI.Picker.Stop(true)
    if window.statusBox.fadeAt then UI.Status() end
    window.moving, window.resizing = nil, nil
    UI.FrameSearch.EndSession()
    UI.Picker.SidebarHover()
    UI.Picker.RefreshConfigHighlight()
    window:StopMovingOrSizing()
    UI.Sidebar.Cancel()
    for _, event in ipairs(resourceEvents) do window:UnregisterEvent(event) end
    UI.FlushEdits()
    UI.SuspendInspector()
    UI.Editor.InvalidateSpellBook()
    window.feedback(false)
    W.HideTooltip()
    W.ClosePopups()
    if window.fullLayout then
        UI.Window.SetCompact(window, false)
        UI.Sidebar.compactExpanded = nil
    end
    local current = S.Initialize()
    if current.version == 1 then
        current.window = UI.Window.Geometry(window)
        current.window.layoutVersion = 3
        current.window.compact = window.compactGeometry
    end
    UI.FrameDiscovery.Reset()
    api.Resume()
end

function KongConfig_Show()
    if not Kong_Initialized then
        Kong_Warning("No compatible profile loaded. Use /kong profile list and /kong profile load <name>.")
        return
    end
    if not api.CanReadRegion(UIParent) then return end
    if not UI.window then UI.Window.Create(S.Initialize().window) end
    local opening = not UI.window:IsShown()
    local changedProfile = UI.SyncProfile()
    if api.BeginPreview then api.BeginPreview() end
    UI.window:Show()
    api.RefreshFrames()
    local selected = UI.selected
    if UI.groupView then
        UI.RefreshList()
        UI.RenderPanel()
    elseif not selected then
        UI.SelectDefaults()
    elseif selected and not selected.defaults and not selected.temporary and not UI.drafts[EntryKey(selected)] then
        UI.ShowSelection(selected)
    else
        UI.RefreshList()
        UI.RenderPanel()
    end
    api.PreviewAll()
    if UI.HasPending() then PendingText()
    else
        if not UI.message or changedProfile then UI.Status() end
        UI.UpdateActions()
    end
    if opening then
        local settings = S.Initialize()
        if settings.version == 1 and settings.pickerEnabled == false then
            UI.Picker.UpdateSwitch()
        else
            UI.Picker.Start()
        end
    end
end
