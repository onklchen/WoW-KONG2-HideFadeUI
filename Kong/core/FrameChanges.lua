-- Prepare and commit one frame at a time. Never retain a draft after returning.
local _, A = ...
---@type KongConfigAPI
local configAPI = Kong_GetConfigAPI()
local Motion = A.FadeController
local ProfileData = A.ProfileData
local FramePath = A.FramePath
local GroupRuntime = A.GroupRuntime
local SecretAlpha = A.SecretAlpha
local Relations = A.FrameRelationships
local Conditions = A.Conditions
local Validation = A.RecordValidation
local Registry = A.FrameRegistry
local Runtime = A.FrameRuntime
local VERSION = A.ProfileData.VERSION

-- Only public fade data is captured. Secret alpha is rebuilt by SecretAlpha.
local function Problem(reason)
    if Conditions.IsSecretValue(reason) or type(reason) ~= "string" then return "Unexpected change error" end
    return (reason:gsub("^.-:%d+: ", ""))
end

local function Replace(target, source)
    for key in pairs(target) do target[key] = nil end
    for key, value in pairs(source) do target[key] = value end
end

local function Attempt(failures, label, action, ...)
    local ok, reason = pcall(action, ...)
    if not ok then failures[#failures + 1] = label .. ": " .. Problem(reason) end
end

-- Deflate is idempotent on a released root. Suspend a still-active root if a
-- module fails repeatedly, so failed cleanup cannot continue driving the frame.
local function Release(root, failures)
    local ok, reason = pcall(Conditions.Deflate, Conditions, root)
    if ok then return end
    failures[#failures + 1] = "Rule cleanup: " .. Problem(reason)
    if not pcall(Conditions.Deflate, Conditions, root) then
        Attempt(failures, "Suspend", Conditions.Suspend, Conditions, root)
    end
end

local function Failure(reason, failures)
    if #failures == 0 then return false, Problem(reason), "restored" end
    return false, Problem(reason) .. " (recovery incomplete: " .. table.concat(failures, ", ") .. ")", "incomplete"
end

local function Refresh(region)
    local ok, reason = A.RefreshManagement(region)
    if ok == false then error(reason or "Could not refresh frame") end
end

local function RestoreFrame(region, settings, previous, backups, staged, oldRoots, groups, fade, deadline, mouseRefs, reason)
    local failures = {}
    Attempt(failures, "Unbind", SecretAlpha.Unbind, region)
    local removed = {}
    local function Discard(trigger)
        local root = trigger.Condition
        if not root or removed[root] then return end
        removed[root] = true
        Attempt(failures, "Listener", root.RemoveListener, root, A.OnConditionStateChange)
        if not oldRoots[root] then Release(root, failures) end
    end
    for _, trigger in ipairs(settings) do Discard(trigger) end
    for _, trigger in ipairs(staged) do Discard(trigger) end
    for trigger, backup in pairs(backups) do
        Replace(trigger, backup.fields)
        setmetatable(trigger, backup.meta)
    end
    Replace(settings, previous)
    Runtime.BindOutput(region, settings)
    Registry.RestorePath(region, previous.index)
    Attempt(failures, "Groups", GroupRuntime.RestoreMemberships, groups)
    for _, trigger in ipairs(settings) do
        local root = trigger.Condition
        Attempt(failures, "Detach", root.RemoveListener, root, A.OnConditionStateChange)
        if Runtime.ShouldObserve(settings, region) and Runtime.AllowsRule(settings, trigger) then
            Attempt(failures, "Attach", root.AddListener, root, A.OnConditionStateChange, region, trigger)
        else
            Attempt(failures, "Suspend", Conditions.Suspend, Conditions, root)
        end
    end
    Attempt(failures, "Management", Refresh, region)
    Attempt(failures, "Relationships", Runtime.SyncRelationships, region)
    Attempt(failures, "Mouseover", A.Mouseover.Restore, region, settings, mouseRefs)
    Attempt(failures, "Alpha binding", SecretAlpha.Sync, region, settings)
    Attempt(failures, "Visibility", A.Visibility.ApplyVisibility, region)
    Attempt(failures, "Native deadline", A.NativeVisibility.RestoreDeadline, deadline)
    if fade and Runtime.ShouldManageAlpha(settings, region) and Runtime.Managed(region) and not A.UsesPreviewAlpha(region) and not SecretAlpha.IsActive(region) then
        Attempt(failures, "Fade", Motion.Restore, region, fade)
    end
    return Failure(reason, failures)
end

local function StageRecord(record, previous, groupNames, region, live, inspect)
    local staged, validatedGroups, owned, reused = nil, nil, {}, {}
    local success, message = pcall(function()
        Validation.Record(record)
        if groupNames ~= nil then
            local reason
            validatedGroups, reason = GroupRuntime.ValidateNames(groupNames)
            assert(validatedGroups, reason)
        end
        staged = ProfileData.Copy(record)
        A.LegacyImport.Reconcile(staged)
        if record.mouseoverArea ~= nil then
            staged.mouseoverArea = assert(GroupRuntime.CleanFrameArea(record.mouseoverArea), "Invalid Extend Mouseover Area padding")
        end
        staged.index, staged.version = previous.index, VERSION
        local oldRoots = {}
        for index, trigger in ipairs(previous) do
            oldRoots[index] = live and Conditions:Serialize(trigger.Condition) or trigger.Condition
        end
        for index, trigger in ipairs(staged) do
            local root = trigger.Condition
            local definition = Conditions.Parameters[root.name]
            assert(not definition or definition.unavailable or type(definition.IsMet) == "function",
                "Condition root must provide IsMet")
            local oldIndex
            -- Match by content, including after a reorder, without sharing one root between rules.
            for candidate, oldRoot in ipairs(oldRoots) do
                if not reused[candidate] and ProfileData.Equal(root, oldRoot) then oldIndex = candidate; break end
            end
            local oldRoot = oldIndex and oldRoots[oldIndex] or oldRoots[index]
            Validation.Tree(root, oldRoot, "Truth", {}, 0)
            if live and oldIndex then
                reused[oldIndex] = true
                trigger.Condition = previous[oldIndex].Condition
            else
                owned[#owned + 1] = root
                Conditions:Inflate(root, "Truth", true)
                assert(root.unavailable or type(root.IsMet) == "function", "Condition root must provide IsMet")
                Conditions:ValidatePrepared(root, Validation.Condition, oldRoot)
            end
        end
        if live then
            setmetatable(staged.TriggerDefaults, {__index = Runtime.Defaults})
            staged.TriggerDefaults.Frame = region
            for _, trigger in ipairs(staged) do
                setmetatable(trigger, {__index = staged.TriggerDefaults})
                trigger.refs, trigger.conditionActive = 0, false
            end
        end
        if inspect or not live then
            for _, root in ipairs(owned) do Conditions:Deflate(root) end
            owned = {}
        end
    end)
    if not success then
        for _, root in ipairs(owned) do pcall(Conditions.Deflate, Conditions, root) end
        return nil, tostring(message)
    end
    return staged, nil, reused, validatedGroups, owned
end

-- Validate drafts even when there are no active followers yet.
function Runtime.ValidateSource(record, previous)
    local staged, reason = StageRecord(record, previous and previous.record or {}, nil, nil, false)
    return staged ~= nil, reason
end

local function StageLive(record, settings, names, region, inspect)
    if not record.followGroup then return StageRecord(record, settings, names, region, true, inspect) end
    local localRecord, problem, _, groups = StageRecord(record,
        settings._groupLocal or Registry.RecordForFrame(region) or {}, names, nil, false)
    if not localRecord then return nil, problem end
    local effective, original = GroupRuntime.Resolve(localRecord, settings.index, groups)
    local staged, reason, reused, validated, owned = StageRecord(effective, settings, names, region, true, inspect)
    if staged then staged._groupLocal = original end
    return staged, reason, reused, validated, owned
end

-- Staging can reuse a condition at a different position. Its listener still
-- needs the new trigger, so reordering counts as a structural edit.
local function SameConditionRoots(settings, staged)
    if #settings ~= #staged then return false end
    for index, trigger in ipairs(staged) do
        if not settings[index] or trigger.Condition ~= settings[index].Condition then return false end
    end
    return true
end

-- Keep live trigger identities, event deadlines and Secret branch state.
local function UpdateScalars(settings, staged)
    for key in pairs(settings) do
        if type(key) ~= "number" and key ~= "Mouseover" then settings[key] = nil end
    end
    for key, value in pairs(staged) do
        if type(key) ~= "number" and key ~= "Mouseover" then settings[key] = value end
    end
    for index, trigger in ipairs(settings) do
        for key in pairs(trigger) do
            if key ~= "Condition" and key ~= "refs" and key ~= "conditionActive" and key ~= "lastFadeTime" then
                trigger[key] = nil
            end
        end
        for key, value in pairs(staged[index]) do
            if key ~= "Condition" and key ~= "refs" and key ~= "conditionActive" then trigger[key] = value end
        end
        setmetatable(trigger, {__index = settings.TriggerDefaults})
    end
end

local function ReplaceTriggers(region, settings, staged)
    Motion.Cancel(region)
    SecretAlpha.Unbind(region)
    for _, trigger in ipairs(settings) do
        trigger.Condition:RemoveListener(A.OnConditionStateChange)
    end
    Replace(settings, staged)
    Runtime.BindOutput(region, settings)
    local activate = Runtime.Managed(region)
    for _, trigger in ipairs(settings) do
        if activate and Runtime.AllowsRule(settings, trigger) then
            Conditions:Resume(trigger.Condition)
            trigger.Condition:AddListener(A.OnConditionStateChange, region, trigger)
        else
            Conditions:Suspend(trigger.Condition)
        end
        local leaf = trigger.Condition.Parameters[1]
        if leaf and leaf.name == Runtime.MouseoverTypeName then settings.Mouseover = trigger end
    end
    if not settings.Mouseover then
        local condition = Runtime.NewMouseoverCondition(not Runtime.ShouldObserve(settings, region))
        settings.Mouseover = Kong_AddTrigger(region, condition, true)
    end
end

-- SecretAlpha.Sync must classify gate triggers before ordinary activation.
local function ActivateTriggers(region, settings)
    for _, trigger in ipairs(settings) do
        if Runtime.Managed(region) and Runtime.AllowsRule(settings, trigger) and not trigger.conditionActive and not trigger.Condition.paused
            and not SecretAlpha.IsGateTrigger(region, trigger)
            and type(trigger.Condition.IsMet) == "function" and trigger.Condition:IsMet() then
            trigger.conditionActive = true
            A.FadeIn(region, trigger)
        end
    end
end

local function Install(region, settings, staged, validatedGroups, structureChanged)
    -- Keep scalar edits on the existing roots so listeners, refs and pending
    -- deadlines survive (install_paths.lua and install_guards.lua).
    if structureChanged then ReplaceTriggers(region, settings, staged)
    else UpdateScalars(settings, staged) end

    -- RefreshManagement can suspend or resume this region. Its FrameLoaded
    -- updates must see the new groups. Clear stale hover hits on replacement
    -- so the next scan can activate the new mouseover trigger.
    GroupRuntime.SetMemberships(settings.index, region, validatedGroups)
    if structureChanged then A.Mouseover.Clear(region) end
    Refresh(region)
    -- Relationships can change child management. Classify gate-owned roots
    -- before ActivateTriggers can count them as ordinary fades (install_order.lua).
    Runtime.SyncRelationships(region)
    local bound = SecretAlpha.Sync(region, settings)
    if structureChanged then ActivateTriggers(region, settings) end
    A.Mouseover.Invalidate()

    -- Refresh bindings and invalidate hover even in preview or while disabled.
    -- Skip only the final visibility pass. ApplyFrame rechecks any edit key
    -- and revision after callbacks, before publishing the snapshot.
    if A.IsConfigPreviewActive() or not Kong_Settings.enabled then return end
    if structureChanged then
        A.ResumePlainAfterSecret(region)
        if SecretAlpha.IsActive(region) then SecretAlpha.Resume(region) end
    elseif not bound then
        -- Scalar edits leave trigger references unchanged after Sync.
        A.CalculateFadeIn(region)
        A.CalculateFadeOut(region)
    end
end

local function ApplyFrame(region, record, groupNames, path, editKey, revision)
    local settings = Kong_Frames[region]
    if not settings then return false, "Frame is no longer managed" end
    if path then
        local valid, canonical = configAPI.CheckPath(path, region)
        if not valid then return false, canonical end
        path = canonical
    end
    A.FrameFeatures.Discover(true)
    local ready, problem = Runtime.PrepareRules(region)
    if not ready then return false, problem end
    local staged, message, reused, validatedGroups, owned = StageLive(record, settings, groupNames, region)
    if not staged then return false, message end

    -- Preparation may have called back into another addon.
    if settings ~= Kong_Frames[region] or (editKey and not Registry.Valid(editKey, revision, region)) then
        for _, root in ipairs(owned) do pcall(Conditions.Deflate, Conditions, root) end
        return false, Registry.Stale
    end
    local groups = GroupRuntime.CaptureMemberships(settings.index, path)
    local fade = Motion.Capture(region)
    local deadline = A.NativeVisibility.CaptureDeadline(region)
    local previous, oldRoots = {}, {}
    for key, value in pairs(settings) do previous[key] = value end
    local previousMouseoverRefs = previous.Mouseover and previous.Mouseover.refs
    for _, trigger in ipairs(settings) do oldRoots[trigger.Condition] = true end
    local structureChanged = not SameConditionRoots(settings, staged)
    local triggerBackups = {}
    for _, trigger in ipairs(settings) do
        local fields = {}
        for key, value in pairs(trigger) do fields[key] = value end
        triggerBackups[trigger] = {fields = fields, meta = getmetatable(trigger)}
    end
    local success, reason = pcall(function()
        Install(region, settings, staged, validatedGroups, structureChanged)
        if settings ~= Kong_Frames[region] or (editKey and not Registry.Valid(editKey, revision, region)) then
            error(Registry.Stale)
        end
        if path and path ~= settings.index then Registry.Rename(region, path) end
        local saved, problem = Runtime.Persist(region)
        if not saved then error(problem or "Could not save frame") end
    end)
    if not success then
        return RestoreFrame(region, settings, previous, triggerBackups, staged, oldRoots,
            groups, fade, deadline, previousMouseoverRefs, reason)
    end
    -- The new frame owns its connections now. Cleanup must not roll it back.
    local failures = {}
    -- Keep the old group deadline intact until persistence succeeds.
    local group = A.FrameFeatures.hoverGroup
    if group then Attempt(failures, "Group timing", group.RefreshTiming) end
    for index, trigger in ipairs(previous) do
        if not reused[index] then Release(trigger.Condition, failures) end
    end
    if #failures > 0 then
        local warning = "Applied with cleanup warning: " .. table.concat(failures, ", ")
        Kong_Warning("%s", warning)
        return true, warning, "cleanup"
    end
    return true
end

-- SetAlpha hooks and addon callbacks can re-enter while a frame is changing.
local applying = {}
function Runtime.IsApplying()
    return next(applying) ~= nil
end

--- Commit per target. Cleanup means success. Restored and incomplete describe rollback.
---@param region KongRegion
---@param record KongFrameInput
---@param groupNames? string[]
---@param path? KongFramePath
---@param editKey? KongEditKey
---@param revision? integer
---@return boolean ok
---@return string|nil message # Failure reason or a post-commit cleanup warning.
---@return "restored"|"incomplete"|"cleanup"|nil state
function configAPI.Apply(region, record, groupNames, path, editKey, revision)
    if editKey and not Registry.Valid(editKey, revision, region) then return false, Registry.Stale end
    if not region or applying[region] then return false, "Frame is unavailable or already changing" end
    local owner = Kong_Frames[region]
    applying[region] = true
    local called, ok, reason, state = pcall(ApplyFrame, region, record, groupNames, path, editKey, revision)
    if not called or ok or state == "incomplete" then Registry.Changed(owner) end
    applying[region] = nil
    if not called then return false, "Check frame state: " .. Problem(ok), "incomplete" end
    return ok, reason, state
end

---@param region KongRegion
---@param record KongFrameInput
---@param groups? string[]
---@return boolean ok
---@return string pathOrReason
---@return KongRegion|nil resolved
function configAPI.ValidateCreate(region, record, groups)
    if not FramePath.IsManageable(region) then return false, "Target is not a manageable region" end
    if Kong_Frames[region] then return false, "Frame is already managed" end
    local staged, reason = StageRecord(record, {TriggerDefaults = ProfileData.Copy(Runtime.FactoryDefaults)}, groups, nil, false)
    if not staged then return false, reason end
    if type(record.index) ~= "string" then return false, "A stable frame path is required" end
    return configAPI.CheckPath(record.index, region)
end

-- A picked region remains entirely outside runtime and persistence until Apply.
--- Register and apply together. On failure remove the new registration.
---@param region KongRegion
---@param record KongFrameInput
---@param groups? string[]
---@return boolean ok
---@return string|nil message # Failure reason or a post-commit cleanup warning.
---@return "restored"|"incomplete"|"cleanup"|nil state
function configAPI.Create(region, record, groups)
    if not FramePath.IsManageable(region) then return false, "Target is not a manageable region" end
    if Kong_Frames[region] then return false, "Frame is already managed; select it again" end
    local staged, reason = StageRecord(record, {TriggerDefaults = ProfileData.Copy(Runtime.FactoryDefaults)}, groups, nil, false)
    if not staged then return false, reason end
    if staged.linkPartyLayouts == nil and Relations.Option(region) == "linkPartyLayouts" then
        staged.linkPartyLayouts = false
    end
    local located, path = true, type(record.index) == "string" and record.index or nil
    if not path then located, path = pcall(Registry.FindGlobalIndex, region) end
    if not located then return false, "This region cannot be saved safely" end
    -- Create must persist. A miss would repeat the entire lookup during
    -- registration, then install and roll back an unsavable frame.
    if not path then return false, "Frame has no persistence path" end
    local valid, canonical = configAPI.CheckPath(path, region)
    if not valid then return false, canonical end
    path = canonical
    local called, ok, message, state = pcall(function()
        Kong_RegisterFrame(region, path)
        return configAPI.Apply(region, staged, groups)
    end)
    if not called or not ok then
        if Kong_Frames[region] then
            local removed, err = pcall(Runtime.UnregisterFrame, region)
            if not removed then return false, "Check new frame: " .. Problem(err), "incomplete" end
        end
        return false, Problem(called and message or ok), state
    end
    return true, message, state
end

---@param region KongRegion|nil
---@param saved KongFrameRecord|nil
---@param record KongFrameInput
---@param groupNames? string[]
---@return boolean ok
---@return string|nil reason
function configAPI.ValidateApply(region, saved, record, groupNames)
    if region then
        if not Kong_Frames[region] then return false, "Frame is no longer managed" end
        local ready, reason = Runtime.PrepareRules(region)
        if not ready then return false, reason end
    else
        local valid, problem = Registry.CheckPending(saved)
        if not valid then return false, problem end
    end
    local previous = region and Kong_Frames[region] or saved
    local staged, reason
    if region then staged, reason = StageLive(record, previous, groupNames, region, true)
    else staged, reason = StageRecord(record, previous, groupNames, nil, false, true) end
    return staged ~= nil, reason
end

--- Update the pending record in place. Reject a target that has since loaded.
---@param saved KongFrameRecord
---@param record KongFrameInput
---@param groupNames? string[]
---@param path? KongFramePath
---@param editKey? KongEditKey
---@param revision? integer
---@return boolean ok
---@return string|nil reason
---@return "restored"|"incomplete"|nil state
function configAPI.ApplyPending(saved, record, groupNames, path, editKey, revision)
    if editKey and not Registry.Valid(editKey, revision, nil, saved) then return false, Registry.Stale end
    local valid, reason = Registry.CheckPending(saved)
    if not valid then return false, reason end
    if path then
        local allowed, canonical = configAPI.CheckPath(path, nil, saved)
        if not allowed then return false, canonical end
        path = canonical
    end
    local framePath = saved.index
    local sharedPath = framePath ~= nil and Registry.PathStillUsed(framePath, saved)
    local copy, message, _, validatedGroups = StageRecord(record, saved, groupNames, nil, false)
    if not copy then return false, message end
    if editKey and not Registry.Valid(editKey, revision, nil, saved) then return false, Registry.Stale end
    if copy.followGroup then
        local effective, original = GroupRuntime.Resolve(copy, framePath, validatedGroups)
        copy = original or effective
    end
    copy.index = path or framePath
    local groups = GroupRuntime.CaptureMemberships(framePath, copy.index)
    local previous = {}
    for k, v in pairs(saved) do previous[k] = v end
    local success, problem = pcall(function()
        if copy.index ~= framePath then
            if not sharedPath then
                GroupRuntime.Rename(framePath, copy.index, true)
            elseif not validatedGroups then
                validatedGroups = GroupRuntime.Names(framePath)
            end
        end
        GroupRuntime.SetMemberships(copy.index, true, validatedGroups)
        Replace(saved, copy)
        Registry.Requeue(saved, framePath)
    end)
    if not success then
        Replace(saved, previous)
        local failures = {}
        Attempt(failures, "Groups", GroupRuntime.RestoreMemberships, groups)
        if #failures > 0 then Registry.Changed(saved) end
        return Failure(problem, failures)
    end
    Registry.Changed(saved)
    return true
end

Runtime.ApplySource = configAPI.Apply
