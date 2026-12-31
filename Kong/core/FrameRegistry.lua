-- Saved paths, load order, pending entries and live-to-saved identity.
local _, A = ...
local Registry = {}
A.FrameRegistry = Registry
local ProfileData = A.ProfileData
local FramePath = A.FramePath
local RegionAccess = A.RegionAccess
local GroupRuntime = A.GroupRuntime
local Conditions = A.Conditions
local Validation = A.RecordValidation

local FRAME_FIND_PERIOD = 1.0
local frameFindAt = 0
-- Bind to the prepared account list. Character fields may shadow the legacy fallback.
local savedFrames
---@return KongFrameRecord[]|nil records # Borrowed until profile reset.
function Registry.SavedFrames() return savedFrames end

local pendingRecords = {}
local pendingReadScratch
local frameIssues = {}
local invalidFrameSlots = {}
-- Each active region owns a runtime copy of its unchanged SavedVariables node.
local recordByRegion = setmetatable({}, {__mode = "k"})
local activatedRecords = setmetatable({}, {__mode = "k"})
-- Compiled legacy frame paths belong to the saved record, not a runtime copy.
-- A missing frame can be retried without copying its full condition tree.
local loaderByRecord = setmetatable({}, {__mode = "k"})
-- Session identities are allocated only for entries seen by the editor.
-- Runtime records survive Apply, but serialized snapshots can change on Persist.
-- A pending identity follows its record through activation, never through a path.
local targets
local observed, onChanged

--- Pass a live region or a pending record. Missing owners yield no key.
---@param region? KongRegion
---@param saved? KongFrameRecord
---@return KongEditKey|nil editKey
---@return integer|nil revision
function Registry.Target(region, saved)
    local owner = region and Kong_Frames[region] or saved
    if not owner then return end
    targets = targets or setmetatable({}, {__mode = "kv"})
    local editKey = targets[owner]
    if not editKey then
        editKey = {region = region, revision = 0}
        targets[owner] = editKey
    end
    return editKey, editKey.revision
end

---@param editKey? KongEditKey
---@return KongRegion|nil region
function Registry.Region(editKey)
    local region = editKey and editKey.region
    if region and targets and targets[Kong_Frames[region]] == editKey then return region end
end

-- The editor has only one visible rule panel. Never keep its callbacks on
-- serialized records or ask the panel to rebuild during a runtime transaction.
function Registry.Observe(editKey, callback)
    observed, onChanged = editKey, callback
end

local function Invalidate(editKey)
    if not editKey then return end
    editKey.revision = editKey.revision + 1
    if editKey == observed and onChanged then
        local notify = onChanged
        observed, onChanged = nil, nil
        xpcall(notify, geterrorhandler())
    end
end

function Registry.Changed(owner)
    if targets then Invalidate(targets[owner]) end
end

function Conditions.RootChanged(root)
    if not targets then return end
    for owner, editKey in pairs(targets) do
        if editKey.region then
            for _, trigger in ipairs(owner) do
                if trigger.Condition == root then Invalidate(editKey); return end
            end
        end
    end
end

function Registry.GroupChanged(members)
    if targets and members then
        for owner, editKey in pairs(targets) do
            if members[owner.index] ~= nil then Invalidate(editKey) end
        end
    end
end

Registry.Stale = "Frame changed. Reload this frame before applying edits."

local function QueueRecord(record)
    for _, pending in ipairs(pendingRecords) do if pending == record then return end end
    pendingRecords[#pendingRecords + 1] = record
    A.Mouseover.UpdateDriver()
end

local function ForgetPendingRecord(record)
    frameIssues[record], loaderByRecord[record] = nil, nil
    for index, pending in ipairs(pendingRecords) do
        if pending == record then table.remove(pendingRecords, index); break end
    end
    A.Mouseover.UpdateDriver()
end

local function RetryConflicts(region, frameKey)
    if not next(frameIssues) then return end
    for _, record in ipairs(savedFrames) do
        local issue = type(record) == "table" and frameIssues[record]
        if issue and issue.kind == "conflict" and ((region and issue.owner == region) or record.index == frameKey) then
            QueueRecord(record)
        end
    end
end

local function RetryRestrictedPaths()
    for record, issue in pairs(frameIssues) do
        if issue.kind == "restricted" then QueueRecord(record) end
    end
end

local function PathStillUsed(frameKey, exceptSaved, exceptRegion)
    for _, saved in ipairs(savedFrames) do
        if type(saved) == "table" and saved ~= exceptSaved and saved.index == frameKey then return true end
    end
    for region, settings in pairs(Kong_Frames) do
        if region ~= exceptRegion and settings.index == frameKey then return true end
    end
    return false
end

-- Check both the canonical path and object identity. Different paths can
-- alias one frame, and a pending record may already resolve before activation.
local function CheckFramePath(path, region, saved)
    local resolved, canonical, reason = FramePath.Resolve(path)
    if not canonical then return false, reason end
    if resolved ~= nil and not FramePath.IsManageable(resolved) then return false, "Target is not a manageable region" end
    if region and resolved ~= region then return false, reason or "Path does not resolve to this frame" end
    if resolved and not region and Kong_Frames[resolved] then return false, "This frame is already managed" end
    local owner = saved or (region and recordByRegion[region])
    for _, record in ipairs(savedFrames) do
        if type(record) == "table" and record ~= owner then
            if FramePath.Key(record.index) == canonical then return false, "Another frame already uses this path" end
            local other = activatedRecords[record]
            if resolved and not other then
                local lookup = loaderByRecord[record] or FramePath.SavedResolver(record.index)
                if lookup then other = lookup() end
            end
            if resolved and other == resolved then return false, "Another entry already refers to this region" end
        end
    end
    return true, canonical, resolved
end

function Registry.FindGlobalIndex(region)
    if not RegionAccess.CanRead(region) then return end
    local name = region:GetName()

    if not Conditions.IsSecretValue(name) and type(name) == "string" and name ~= "" then
        return FramePath.KeySuffix(name)
    end

    for k, v in pairs(_G) do
        if not Conditions.IsSecretValue(v) and rawequal(v, region) then
            local keyType = type(k)
            if keyType == "string" or keyType == "number" or keyType == "boolean" then
                return FramePath.KeySuffix(k)
            end
        end
    end

    if region.GetChildren then
        for _, child in ipairs({region:GetChildren()}) do
            name = Registry.FindGlobalIndex(child)
            if name then return name .. ":GetParent()" end
        end
    end
end

local function RenameFrame(region, newPath)
    local settings = Kong_Frames[region]
    local oldFrameKey = settings.index
    local saved = recordByRegion[region]
    if oldFrameKey ~= newPath and PathStillUsed(oldFrameKey, saved, region) then
        for _, name in ipairs(GroupRuntime.Names(oldFrameKey)) do GroupRuntime.Add(newPath, region, name) end
        GroupRuntime.FrameLoaded(oldFrameKey, true)
    else
        GroupRuntime.Rename(oldFrameKey, newPath, region)
    end
    settings.index = newPath
    if saved then
        saved.index = newPath
        loaderByRecord[saved] = nil
    end
    A.Mouseover.Invalidate()
end

---@param region KongRegion
---@param path KongFramePath
---@return boolean ok
---@return string|nil reason
function Registry.RenameChecked(region, path)
    if not Kong_Frames[region] then return false, "Frame is no longer managed" end
    local valid, canonical = CheckFramePath(path, region)
    if not valid then return false, canonical end
    local changed = Kong_Frames[region].index ~= canonical
    RenameFrame(region, canonical)
    if changed then Registry.Changed(Kong_Frames[region]) end
    return true
end

local function ReportFrameIssue(record, kind, message, owner)
    local previous = frameIssues[record]
    message = tostring(message):gsub("^.-:%d+: ", "")
    frameIssues[record] = {kind = kind, message = message, owner = owner}
    if not previous or previous.kind ~= kind or previous.message ~= message then
        local label = type(record.index) == "string" and record.index or "(missing frame path)"
        Kong_Warning("Frame configuration %s kept for recovery: %s", label, message)
    end
end

local function TrySavedFrame(record, readable)
    local resolve = loaderByRecord[record]
    if not resolve then
        local valid, issue = pcall(Validation.Record, record)
        if not valid then ReportFrameIssue(record, "settings", issue); return end
        resolve, issue = FramePath.SavedResolver(record.index)
        if not resolve then ReportFrameIssue(record, "path", issue); return end
        loaderByRecord[record] = resolve
    end
    local region, issue = resolve(readable)
    if issue then
        ReportFrameIssue(record, issue == FramePath.Unreadable and "restricted" or "path", issue)
        return
    end
    if region == nil then
        frameIssues[record] = nil
        return true
    end
    if not FramePath.IsManageable(region) then
        ReportFrameIssue(record, "path", "Path does not resolve to a manageable region")
    elseif Kong_Frames[region] then
        ReportFrameIssue(record, "conflict", "Another entry already manages this region", region)
    else
        A.FrameRuntime.ActivateSavedFrame(region, record)
    end
end

local function ClearPendingReads(readable)
    for region in pairs(readable) do readable[region] = nil end
end

local function ScanPendingFrames(now)
    frameFindAt = (now or GetTime()) + FRAME_FIND_PERIOD
    if #pendingRecords == 0 then A.Mouseover.UpdateDriver(); return end
    local readable = pendingReadScratch or {}
    pendingReadScratch = nil
    -- Preserve the old last-entry precedence when two records resolve in the same scan.
    for index = #pendingRecords, 1, -1 do
        local record = pendingRecords[index]
        if not TrySavedFrame(record, readable) then
            table.remove(pendingRecords, index)
            loaderByRecord[record] = nil
            -- Activation and issue reporting can call other code.
            ClearPendingReads(readable)
        end
    end
    ClearPendingReads(readable)
    pendingReadScratch = readable
    A.Mouseover.UpdateDriver()
end

-- An explicit refresh also rechecks records whose settings or target were invalid.
---@param profile KongProfile
function Registry.LoadProfile(profile)
    savedFrames = profile.Frames
    A.LoadFrames()
end

function A.LoadFrames()
    if not ProfileData.IsCurrent(Kong_Settings.profile) or not savedFrames then return end
    pendingRecords = {}
    for slot, record in ipairs(savedFrames) do
        if type(record) == "table" then
            if not activatedRecords[record] then
                pendingRecords[#pendingRecords + 1] = record
                loaderByRecord[record] = nil
            end
        elseif invalidFrameSlots[slot] ~= record then
            invalidFrameSlots[slot] = record
            Kong_Warning("Invalid frame entry at position %d was kept in the profile and skipped.", slot)
        end
    end
    ScanPendingFrames()
end

--- Transfer a pending edit identity to the matching live owner.
---@param region KongRegion
---@param persisted KongFrameRecord
function Registry.Attach(region, persisted)
    if targets and targets[persisted] then
        local editKey = targets[persisted]
        editKey.region = region
        targets[persisted], targets[Kong_Frames[region]] = nil, editKey
    end
    recordByRegion[region], activatedRecords[persisted] = persisted, region
    frameIssues[persisted] = nil
end

function Registry.Remove(region)
    local owner = Kong_Frames[region]
    if targets then
        local editKey = targets[owner]
        targets[owner] = nil
        Invalidate(editKey)
    end
    local persisted = recordByRegion[region]
    local path = Kong_Frames[region].index
    if persisted then
        for i, record in ipairs(savedFrames) do
            if record == persisted then
                table.remove(savedFrames, i)
                break
            end
        end
        activatedRecords[persisted] = nil
        recordByRegion[region] = nil
    end
    if PathStillUsed(path, persisted, region) then GroupRuntime.FrameLoaded(path, true)
    else GroupRuntime.RemoveFrame(path) end
    return path
end

-- Publish only a complete native record. A missing old slot is a conflict,
-- never a reason to append another copy of a previously registered frame.
--- Replace the mapped slot or append a new registration. Reject stale mappings.
---@param region KongRegion
---@param record KongFrameRecord
---@return boolean ok
---@return string|nil reason
function Registry.Store(region, record)
    local profile = Kong_Profiles[Kong_Settings.profile]
    if not ProfileData.IsCurrent(Kong_Settings.profile) or profile.Frames ~= savedFrames then
        return false, "Cannot identify the active frame list"
    end
    local previous = recordByRegion[region]
    if previous then
        local slot
        for index, saved in ipairs(profile.Frames) do
            if saved == previous then slot = index; break end
        end
        if not slot then return false, Registry.Stale end
        profile.Frames[slot] = record
        activatedRecords[previous], loaderByRecord[previous] = nil, nil
    else
        table.insert(profile.Frames, record)
    end
    recordByRegion[region], activatedRecords[record] = record, region
    return true
end

-- Detach only removes the association. Teardown must never rewrite saved data.
function Registry.Detach(region)
    local persisted = recordByRegion[region]
    if persisted then activatedRecords[persisted] = nil end
    recordByRegion[region] = nil
end

function Registry.Reset()
    savedFrames, targets = nil, nil
    Invalidate(observed)
    observed, onChanged = nil, nil
    recordByRegion = setmetatable({}, {__mode = "k"})
    activatedRecords = setmetatable({}, {__mode = "k"})
    loaderByRecord = setmetatable({}, {__mode = "k"})
    pendingRecords, frameIssues, invalidFrameSlots = {}, {}, {}
    frameFindAt, pendingReadScratch = 0, nil
end

---@param record KongFrameRecord
---@return KongRegion|nil region
function Registry.FrameForRecord(record) return activatedRecords[record] end
---@param region KongRegion
---@return KongFrameRecord|nil record
function Registry.RecordForFrame(region) return recordByRegion[region] end
function Registry.PendingIssue(record) return frameIssues[record] end
function Registry.HasPending() return #pendingRecords > 0 end
function Registry.NextScan() return frameFindAt end

function Registry.Requeue(saved, old)
    loaderByRecord[saved], frameIssues[saved] = nil, nil
    QueueRecord(saved)
    RetryConflicts(nil, old)
end

local function CheckPendingRecord(saved)
    if not savedFrames or not saved then return false, "Saved frame no longer exists" end
    if activatedRecords[saved] then return false, "This frame has loaded; select it again before applying" end
    for _, current in ipairs(savedFrames) do if current == saved then return true end end
    return false, "Saved frame no longer exists"
end

---@param editKey KongEditKey|nil
---@param revision integer|nil
---@param region? KongRegion
---@param saved? KongFrameRecord
---@return boolean current
function Registry.Valid(editKey, revision, region, saved)
    if not targets or not editKey or editKey.revision ~= revision then return false end
    if region then
        return editKey.region == region and targets[Kong_Frames[region]] == editKey
    end
    return not editKey.region and saved ~= nil and targets[saved] == editKey and CheckPendingRecord(saved) == true
end

---@param saved KongFrameRecord
---@param editKey? KongEditKey
---@param revision? integer
---@return boolean ok
---@return string|nil reason
function Registry.RemovePending(saved, editKey, revision)
    if not savedFrames then return false, Registry.Stale end
    if editKey and not Registry.Valid(editKey, revision, nil, saved) then return false, Registry.Stale end
    if activatedRecords[saved] then return false, "This frame has loaded; select it again" end
    for index, current in ipairs(savedFrames) do
        if current == saved then
            table.remove(savedFrames, index)
            if not PathStillUsed(saved.index, saved) then GroupRuntime.RemoveFrame(saved.index) end
            Registry.Changed(saved)
            if targets then targets[saved] = nil end
            ForgetPendingRecord(saved)
            RetryConflicts(nil, saved.index)
            return true
        end
    end
    return false, "Saved frame no longer exists"
end

function Registry.RenamePending(saved, path)
    local present, reason = CheckPendingRecord(saved)
    if not present then return false, reason end
    local valid, canonical = CheckFramePath(path, nil, saved)
    if not valid then return false, canonical end
    local old = saved.index
    if old ~= nil and PathStillUsed(old, saved) then
        for _, name in ipairs(GroupRuntime.Names(old)) do GroupRuntime.Add(canonical, true, name) end
    else GroupRuntime.Rename(old, canonical, true) end
    saved.index = canonical
    if old ~= canonical then Registry.Changed(saved) end
    loaderByRecord[saved], frameIssues[saved] = nil, nil
    QueueRecord(saved)
    RetryConflicts(nil, old)
    return true
end
Registry.CheckPending = CheckPendingRecord
Registry.PathStillUsed = PathStillUsed
Registry.RetryConflicts = RetryConflicts
Registry.RetryRestrictedPaths = RetryRestrictedPaths
Registry.CheckPath = CheckFramePath
Registry.Rename = RenameFrame
Registry.Scan = ScanPendingFrames
Registry.Period = FRAME_FIND_PERIOD
Registry.ReportIssue = ReportFrameIssue

function Registry.RestorePath(region, frameKey)
    local saved = recordByRegion[region]
    if saved and saved.index ~= frameKey then
        saved.index = frameKey
        loaderByRecord[saved] = nil
    end
end
