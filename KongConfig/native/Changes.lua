-- Check all drafts before committing. Successful frames stay committed if a later one fails.
local _, UI = ...
local M, W, S = UI.Model, UI.Controls, UI.Storage
local api, R, T, G = M.api, UI.Rules, UI.RuleLinks, UI.MouseoverGroups
local EntryKey = UI.EntryKey

local function PendingChanges()
    local changes = {}
    for entryKey, pending in pairs(UI.drafts) do
        if not UI.removals[entryKey] then
            changes[#changes + 1] = {entry = pending.entry, draft = pending.draft}
        end
    end
    for _, entry in ipairs(UI.additions) do
        changes[#changes + 1] = {entry = entry, draft = entry.draft}
    end
    for _, pending in pairs(UI.removals) do
        changes[#changes + 1] = {entry = pending.entry, remove = true}
    end
    table.sort(changes, function(a, b)
        if a.remove ~= b.remove then return not a.remove end
        if a.entry.label == b.entry.label then return tostring(a.entry.index) < tostring(b.entry.index) end
        return a.entry.label < b.entry.label
    end)
    return changes
end

local function PrepareChange(change)
    local entry, draft = change.entry, change.draft
    if not UI.EntryCurrent(entry) then return false, api.StaleEdit end
    if entry.defaults then return api.ValidateDefaults(draft.record.TriggerDefaults) end
    if not entry.temporary then change.region = UI.CurrentRegion(entry) end
    if change.remove then return true end

    local valid, reason, target = T.Validate(draft.record)
    if not valid then return false, reason end
    if entry.temporary then
        change.record = M.Copy(draft.record)
        change.record.index = draft.newPath or change.record.index
        valid, reason, target = api.ValidateCreate(entry.region, change.record, draft.groups)
        if valid and entry.categoryOverride then
            change.categoryState = S.SidebarState(true)
            if not change.categoryState then return false, "Category metadata is unavailable" end
        end
    else
        valid, reason = api.ValidateApply(change.region, entry.saved, draft.record, draft.groups)
        if valid and draft.newPath then
            valid, reason, target = api.CheckPath(draft.newPath, change.region, entry.saved)
        end
    end
    if not valid then return false, reason end
    if entry.temporary or draft.newPath then change.path, change.target = reason, target end
    return true
end

local function ValidateChanges(changes)
    local paths, targets, identities, first = {}, {}, {}, nil
    for _, change in ipairs(changes) do
        local entry = change.entry
        local called, valid, reason = pcall(PrepareChange, change)
        if not called then valid, reason = false, valid end
        local identity = change.region or entry.region or EntryKey(entry)
        if valid and identities[identity] then
            local prior = identities[identity]
            UI.issues[EntryKey(prior)] = "Duplicate target: " .. entry.label
            first = first or prior
            valid, reason = false, "Duplicate target: " .. prior.label
        end
        identities[identity] = entry
        if valid and change.path then
            local peer = paths[change.path] or targets[change.target]
            if peer then
                local conflict = paths[change.path] and "Same persistence path as " or "Same frame as "
                UI.issues[EntryKey(peer)] = conflict .. entry.label
                valid, reason = false, conflict .. peer.label
                first = first or peer
            else
                paths[change.path] = entry
                if change.target then targets[change.target] = entry end
            end
        end
        if not valid then
            UI.issues[EntryKey(entry)] = tostring(reason or "Invalid settings")
            first = first or entry
        end
    end
    return first
end

local function CommitChange(change)
    local entry, draft, region = change.entry, change.draft, change.region
    local entryKey, path = EntryKey(entry), change.path
    if not UI.EntryCurrent(entry) then return false, api.StaleEdit end
    if not entry.temporary and not entry.defaults then region = UI.CurrentRegion(entry) end
    local ok, reason, state
    if change.remove then
        if region then ok, reason = api.Remove(region, entryKey, entry.revision)
        else ok, reason = api.RemovePending(entry.saved, entryKey, entry.revision) end
        if ok then UI.removals[entryKey], UI.drafts[entryKey] = nil, nil end
        return ok, reason
    elseif entry.defaults then
        ok, reason = api.ApplyDefaults(draft.record.TriggerDefaults, entry.revision)
        if ok then UI.drafts[entryKey] = nil end
        return ok, reason, entry
    elseif entry.temporary then
        region = entry.region
        ok, reason, state = api.Create(region, change.record, draft.groups)
    elseif region then
        ok, reason, state = api.Apply(region, draft.record, draft.groups, path, entryKey, entry.revision)
    else
        ok, reason, state = api.ApplyPending(entry.saved, draft.record, draft.groups, path, entryKey, entry.revision)
    end
    if not ok then return false, reason, nil, state end

    if entry.temporary then UI.DropAddition(entry)
    else UI.drafts[entryKey] = nil end
    -- An error updating the view must never queue the same write again.
    change.committed = true
    if not entry.temporary and path and path ~= entry.index then UI.Sidebar.Rename(entry.index, path) end
    if region and UI.window:IsShown() then api.Preview(region) end
    local newFrameKey = path or entry.index
    local updated = UI.FrameEntry(region, not region and entry.saved or nil, newFrameKey, UI.PathLabel(newFrameKey))
    if entry.temporary then
        if change.categoryState then UI.Sidebar.SaveCategory(updated, entry.categoryOverride, change.categoryState) end
        UI.Sidebar.MarkAdded(updated)
    end
    return true, reason, updated, state
end

local function ReportApplyIssue(entry, prefix)
    local reason = UI.issues[EntryKey(entry)] or api.StaleEdit
    UI.ShowSelection(entry)
    UI.Status(prefix .. " - " .. entry.label .. " - " .. reason)
    UI.window.warnApply()
end

-- Validate the whole batch before writing. Commits are per target, with group
-- details last. A later failure leaves earlier successful writes in place.
function UI.Apply()
    UI.removedPicks = {}
    UI.FrameSearch.Close()
    UI.FlushEdits()
    W.ClosePopups()
    if UI.SyncProfile() then
        UI.ShowSelection(nil)
        UI.Status("Profile changed - unsaved changes discarded")
        return
    end
    if UI.invalidInput then
        local reason = UI.invalidInput
        UI.invalidInput = nil
        UI.Status(reason)
        UI.window.warnApply()
        return
    end
    if not UI.HasPending() then UI.Status(); return end
    if not api.ValidateApply or not api.ValidateDefaults or not api.ValidateGroupDetails then
        UI.Status("Update Kong before applying changes")
        return
    end

    UI.issues = {}
    local profile = api.Profile()
    local changes = PendingChanges()
    local groupChanges
    if next(G.changes) then
        if G.version and api.GroupVersion() ~= G.version then
            UI.Status("Groups changed. Revert and reload.")
            UI.window.warnApply()
            return
        end
        local reason
        for _, change in pairs(G.changes) do
            if change and change.visibility then
                local valid, message = T.Validate(change.visibility.record)
                if not valid then UI.Status(change.name .. " - " .. message); UI.window.warnApply(); return end
            end
        end
        groupChanges, reason = api.ValidateGroupDetails(G.changes)
        if not groupChanges then
            UI.Status(reason)
            UI.window.warnApply()
            return
        end
    end
    local invalid = ValidateChanges(changes)
    if profile ~= api.Profile() then
        UI.SyncProfile()
        UI.ShowSelection(nil)
        UI.Status("Profile changed - unsaved changes discarded")
        return
    end
    if invalid then ReportApplyIssue(invalid, "Nothing applied"); return end

    local selected = UI.selected
    local selectedKey = selected and EntryKey(selected)
    local reveal, warning
    R.DetachListeners()
    for count, change in ipairs(changes) do
        -- An earlier commit may have changed the active profile. Never continue the
        -- batch against a different one.
        if profile ~= api.Profile() then
            UI.SyncProfile()
            UI.ShowSelection(nil)
            UI.Status("Profile changed - stopped after " .. (count - 1) .. " changes")
            return
        end
        local called, ok, reason, updated, state = pcall(CommitChange, change)
        if not called then
            -- A view refresh can fail after the core write. Count that target as committed.
            if change.committed then
                UI.Status("Changes applied to " .. count .. " - view refresh failed: " .. tostring(ok))
                UI.window.warnApply()
                return
            end
            ok, reason, state = false, ok, "incomplete"
        end
        if not ok then
            local entry = change.entry
            UI.issues[EntryKey(entry)] = tostring(reason or "Unable to apply changes")
            local prefix = count == 1 and "Nothing applied" or "Changes applied to " .. (count - 1)
            if state == "incomplete" then
                prefix = "Changes applied to " .. (count - 1) .. " - check current frame"
            elseif state == "restored" then
                prefix = prefix .. " - previous settings restored"
            end
            if warning then prefix = prefix .. " - " .. warning end
            ReportApplyIssue(entry, prefix)
            return
        end
        if state == "cleanup" then warning = change.entry.label .. " - " .. reason end
        if selectedKey == EntryKey(change.entry) then
            selected = updated
            if change.entry.temporary then reveal = updated end
        end
    end
    if groupChanges then
        if profile ~= api.Profile() then UI.SyncProfile(); UI.ShowSelection(nil); UI.Status("Profile changed - groups skipped"); return end
        local called, ok, reason = pcall(api.CommitGroupDetails, groupChanges, G.version)
        if not called or ok == false then
            UI.ShowSelection(selected)
            UI.Status("Changes applied to " .. #changes .. " - check groups: " .. tostring(called and reason or ok))
            UI.window.warnApply()
            return
        end
        G.Applied()
    end
    UI.ShowSelection(selected)
    if reveal then UI.Sidebar.Reveal(reveal) end
    UI.Status("Changes applied - " .. (#changes + (groupChanges and 1 or 0)) .. (warning and " - " .. warning or ""), not warning)
    if warning then UI.window.warnApply() end
end


-- Current cores commit the snapshot inside Apply. Older cores still need Persist.
---@param region KongRegion
---@param record KongFrameInput
---@param groups string[]|nil
---@param entry {key:KongEditKey, revision:integer}
---@return boolean ok
---@return string|nil message # Failure or post-commit warning.
function UI.TransferFrame(region, record, groups, entry)
    local ok, reason, state = api.Apply(region, record, groups, nil, entry.key, entry.revision)
    if not ok then return false, reason end
    if not api.CheckEdit(entry.key, entry.revision + 1, region) then
        return false, "Applied, but the frame changed again."
    end
    local called, saved, problem = true, true
    if not api.ApplyPersists then called, saved, problem = pcall(api.Persist, region) end
    api.Preview(region)
    if not called or not saved then
        return false, "Applied to live frame, but saving failed: " .. tostring(called and problem or saved)
    end
    return true, state == "cleanup" and reason or nil
end
