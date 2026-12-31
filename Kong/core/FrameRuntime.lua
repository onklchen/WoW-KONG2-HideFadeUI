-- Own the running rules, management state and relationships of each frame.
local _, A = ...
local Runtime = {}
A.FrameRuntime = Runtime
local Motion = A.FadeController
local ProfileData = A.ProfileData
local FramePath = A.FramePath
local GroupRuntime = A.GroupRuntime
local SecretAlpha = A.SecretAlpha
local Ownership = A.AlphaOwnership
local Hidden = A.HideOwnership
local BindingMode = A.BindingMode
local Relations = A.FrameRelationships
local Conditions = A.Conditions
local Registry = A.FrameRegistry
local VERSION = A.ProfileData.VERSION

-- Only an individually disabled, validated frame may borrow its saved rules.
local deferredRules = setmetatable({}, {__mode = "k"})
local unregisteringFrames = setmetatable({}, {__mode = "k"})
local suspendedRegions = setmetatable({}, {__mode = "k"})
-- The map renderer can go black after a fade, including inherited cluster
-- opacity. Native visibility can observe rules without acquiring alpha.
function Runtime.NoFade(region)
    return A.NativeVisibility.Active(region) or A.MinimapVisibility.IsMap(region)
end

function Runtime.Enabled(settings, region)
    return Kong_Settings and Kong_Settings.enabled and settings.managementEnabled ~= false and not settings._legacyBlocked
        and not Relations.blocked[region] and not Relations.native[region]
end

local function ShouldManageAlpha(settings, region)
    return Runtime.Enabled(settings, region) and not Runtime.NoFade(region)
end

local function ShouldObserve(settings, region)
    if A.MinimapVisibility.IsMap(region) then return settings.minimapHide ~= nil and Runtime.Enabled(settings, region) end
    return Runtime.Enabled(settings, region) and not settings.justHide
end

-- Group members can share a saved tree while supporting different outputs.
-- A map keeps curve-only expressions dormant, including after a resume.
function Runtime.AllowsRule(settings, trigger)
    return not settings.minimapHide or not A.NativeVisibility.Restricted(trigger.Condition)
end

local function Managed(region)
    local settings = Kong_Frames[region]
    return settings and ShouldObserve(settings, region) and not suspendedRegions[region]
end

local CANNOT_SAVE = "Nameless frames cannot be saved."
-- Fixed 1.6a baseline for missing fields and profile exchange. New profiles use ProfileData.New.
local TriggerDefaults = {
    secondsIn = .2,
    secondsOut = 1,
    secondsTillOut = 0,
    alphaIn = 1,
    alphaOut = 0,
}

-- Runtime fallback shared by frame defaults; profile data stays plain and serializable.
local profileDefaults = setmetatable({}, {__index = TriggerDefaults})

-- Dummy condition
local MouseoverTypeName = "Frame has Mouse Focus"
Conditions:RegisterParameter(MouseoverTypeName, {
    type = "Truth",
    category = "Kong",
    isHidden = true,
    value = false,
})

local function NewMouseoverCondition(deferActivation)
    local condition = {name = "Condition", Parameters = {{name = MouseoverTypeName}}}
    Conditions:Inflate(condition, nil, deferActivation)
    return condition
end

function A.CreateTrigger(Frame)

    local Trigger = {}
    setmetatable(Trigger, {__index = Kong_Frames[Frame].TriggerDefaults or profileDefaults})

    if Kong_Frames[Frame].TriggerDefaults then
        Trigger.refs = 0
    else
        Trigger.Frame = Frame
    end

    return Trigger
end

-- Use the same rule setup for initial load and for a detached, suspended build.
-- The caller synchronizes Secret alpha once the entire frame is ready.
local function LoadFrameRules(region, settings, rules, inactive, source)
    local mouseover
    if source then
        for index, saved in ipairs(source) do rules[index] = ProfileData.Copy(saved) end
    end
    for _, trigger in ipairs(rules) do
        setmetatable(trigger, {__index = settings.TriggerDefaults})
        trigger.refs, trigger.conditionActive = 0, false
        local dormant = inactive or not Runtime.AllowsRule(settings, trigger)
        Conditions:Inflate(trigger.Condition, nil, dormant)
        if not dormant then trigger.Condition:AddListener(A.OnConditionStateChange, region, trigger) end
        local leaf = trigger.Condition.Parameters[1]
        if leaf and leaf.name == MouseoverTypeName then mouseover = trigger end
    end
    if not mouseover then
        mouseover = A.CreateTrigger(region)
        rules[#rules + 1] = mouseover
        mouseover.Condition = NewMouseoverCondition(inactive)
        mouseover.conditionActive = false
        if not inactive then mouseover.Condition:AddListener(A.OnConditionStateChange, region, mouseover) end
    end
    return mouseover
end

local function ReleaseLoadedRules(rules)
    for _, trigger in ipairs(rules) do
        local condition = trigger.Condition
        if type(condition) == "table" and getmetatable(condition) then
            local ok, err = pcall(Conditions.Deflate, Conditions, condition)
            if not ok then Kong_Warning("Could not clean up failed condition: %s", tostring(err)) end
        end
    end
end

---@param region KongRegion
---@return boolean ok
---@return string|nil reason
local function PrepareRules(region)
    local source = deferredRules[region]
    if not source then return true end
    local settings, rules = Kong_Frames[region], {}
    local ok, mouseover = pcall(LoadFrameRules, region, settings, rules, true, source)
    if not ok then
        ReleaseLoadedRules(rules)
        local reason = not Conditions.IsSecretValue(mouseover) and type(mouseover) == "string" and mouseover
        return false, "Could not load saved rules" .. (reason and ": " .. reason:gsub("^.-:%d+: ", "") or ".")
    end
    -- Keep the frame handle used by the editor. Publish only a complete list.
    for index, trigger in ipairs(rules) do settings[index] = trigger end
    settings.Mouseover = mouseover
    deferredRules[region] = nil
    return true
end

function A.RefreshManagement(region)
    local settings = Kong_Frames[region]
    if not settings then return end
    if not ShouldObserve(settings, region) then
        suspendedRegions[region] = true
        Motion.Cancel(region)
        SecretAlpha.UnbindKeepingAlpha(region)
        for _, trigger in ipairs(settings) do
            trigger.Condition:RemoveListener(A.OnConditionStateChange)
            Conditions:Suspend(trigger.Condition)
            trigger.refs, trigger.conditionActive, trigger.lastFadeTime = 0, false, nil
        end
        A.Mouseover.Clear(region)
        GroupRuntime.FrameLoaded(settings.index, true)
        A.Visibility.ApplyVisibility(region)
    elseif suspendedRegions[region] then
        local ready, reason = PrepareRules(region)
        if not ready then Kong_Warning("%s", reason); return false, reason end
        if ShouldManageAlpha(settings, region) then A.Visibility.BeginAlphaManagement(region) end
        for _, trigger in ipairs(settings) do
            trigger.Condition:RemoveListener(A.OnConditionStateChange)
            trigger.refs, trigger.conditionActive, trigger.lastFadeTime = 0, false, nil
            if Runtime.AllowsRule(settings, trigger) then
                Conditions:Resume(trigger.Condition)
                trigger.Condition:AddListener(A.OnConditionStateChange, region, trigger)
                if trigger ~= settings.Mouseover and not trigger.Condition.paused and trigger.Condition:IsMet() then
                    trigger.refs, trigger.conditionActive = 1, true
                end
            end
        end
        suspendedRegions[region] = nil
        GroupRuntime.FrameLoaded(settings.index, region)
        SecretAlpha.Sync(region, settings)
        A.Visibility.ApplyVisibility(region)
    end
    if settings.mouseoverEnabled == false and settings.Mouseover then
        settings.Mouseover.refs, settings.Mouseover.conditionActive = 0, false
        settings.Mouseover.lastFadeTime = nil
        A.Mouseover.Clear(region)
    end
    if Managed(region) and BindingMode.Reveals(region) then A.Visibility.PreviewFrame(region) end
    A.Mouseover.Invalidate()
end

local SyncRelationships
local relationshipRefreshPending
local watchedCompact = setmetatable({}, {__mode = "k"})
local function ScheduleRelationshipRefresh(recheck)
    if relationshipRefreshPending then
        if recheck then relationshipRefreshPending = "bind" end
        return
    end
    if not Kong_Settings or not Kong_Settings.enabled
        or not (recheck and Relations.WatchesRelations(Kong_Frames) or Relations.WatchesLayout(Kong_Frames)) then return end
    if C_Timer and C_Timer.After then
        relationshipRefreshPending = recheck and "bind" or "layout"
        C_Timer.After(0, function()
            local refreshBindings = relationshipRefreshPending == "bind"
            relationshipRefreshPending = nil
            if Kong_Settings and Kong_Settings.enabled then SyncRelationships(nil, refreshBindings) end
        end)
    else
        SyncRelationships(nil, recheck)
    end
end

local function RefreshLayout() ScheduleRelationshipRefresh() end

-- Hooks outlive the profile. Reserve each event during registration so a
-- reentrant refresh cannot duplicate it. Retry failures on the next sync.
local function TryLayoutHook(compact, watched, event)
    local hook = compact.HookScript
    if type(hook) ~= "function" then return end
    watched[event] = true
    local ok, result = pcall(hook, compact, event, RefreshLayout)
    if not ok or (not Conditions.IsSecretValue(result) and result == false) then
        watched[event] = nil
    end
end

local function WatchCompactLayout(compact)
    local watched = watchedCompact[compact]
    if not watched then
        watched = {}
        watchedCompact[compact] = watched
    end
    if not watched.OnShow then TryLayoutHook(compact, watched, "OnShow") end
    if not watched.OnHide then TryLayoutHook(compact, watched, "OnHide") end
end

local function SetLayoutBlocked(region, blocked)
    if not region or Relations.blocked[region] == blocked then return end
    Relations.blocked[region] = blocked
    A.RefreshManagement(region)
end

local function BindRelationships(retry)
    local oldParty, oldCompact = Relations.party, Relations.compact
    local focusChanged = Relations.Bind(retry)
    if oldParty and oldParty ~= Relations.party then SetLayoutBlocked(oldParty, nil) end
    if oldCompact and oldCompact ~= Relations.compact then
        Relations.boundary[oldCompact] = nil
        SetLayoutBlocked(oldCompact, nil)
    end
    return focusChanged
end

local function ChangeChildMode(pair, child, settings, mode)
    pair.mode = mode
    pair.overriding = nil
    Relations.followers[pair.parent] = nil
    if mode ~= "follow" and settings and ShouldManageAlpha(settings, child) and not Ownership.Has(child) then
        A.Visibility.BeginAlphaManagement(child)
    end
end

local function SyncChild(pair, edited, retry)
    local child = pair.child
    if not child then
        pair.mode = nil
        return false
    end
    local parentSettings = Kong_Frames[pair.parent]
    local mode
    if parentSettings and ShouldManageAlpha(parentSettings, pair.parent) then
        mode = parentSettings[pair.option] == true and "independent" or "follow"
    end
    local changed = pair.mode ~= mode
    local settings = Kong_Frames[child]
    Relations.boundary[child] = mode == "independent" and true or nil
    if changed then ChangeChildMode(pair, child, settings, mode) end

    if mode == "independent" then Relations.Detach(child)
    elseif not mode or changed then Relations.Release(child) end
    if settings and (changed or edited == child or retry and mode == "follow") then
        A.Visibility.ApplyVisibility(child, not changed)
    elseif not settings and mode == "follow" then
        Relations.Release(child)
    end
    return changed
end

local function SyncPartyLayout()
    local party, compact = Relations.party, Relations.compact
    local settings = Kong_Frames[party]
    local mode
    if settings and Kong_Settings and Kong_Settings.enabled and settings.managementEnabled ~= false and not settings._legacyBlocked then
        mode = settings.linkPartyLayouts
    end
    -- False selects separate layouts. Only nil disables layout coordination.
    if mode ~= nil and compact then WatchCompactLayout(compact) end
    local blockedParty = mode == false and Relations.CompactShown() or nil
    local blockedCompact = mode == true and true or nil
    if compact then Relations.boundary[compact] = mode == false and true or nil end
    SetLayoutBlocked(party, blockedParty)
    SetLayoutBlocked(compact, blockedCompact)
end

SyncRelationships = function(edited, retry)
    local focusChanged = BindRelationships(retry)
    for region in pairs(Relations.rangeMembers) do
        if Relations.UpdateNativeRange(region) then A.RefreshManagement(region) end
    end
    for _, pair in ipairs(Relations.pairsByName) do
        if SyncChild(pair, edited, retry) then focusChanged = true end
    end
    SyncPartyLayout()
    A.WindowParts.Sync(edited)
    A.FrameFeatures.Sync()
    if focusChanged then A.Mouseover.Invalidate() end
end

--- No return values. Query registration separately. Anonymous regions stay session-only.
---@param region KongRegion
---@param persistencePath? KongFramePath
function Kong_RegisterFrame(region, persistencePath)
    if Kong_Settings and not ProfileData.IsCurrent(Kong_Settings.profile) then return end
    if not FramePath.IsManageable(region) then return end
    if Kong_Frames[region] then return end
    A.WindowParts.Release(region)
    A.MinimapButtons.Release(region)
    Kong_Frames[region] = {}
    Relations.UpdateNativeRange(region)
    if ShouldManageAlpha(Kong_Frames[region], region) then A.Visibility.BeginAlphaManagement(region) end
    local framePath = persistencePath or Registry.FindGlobalIndex(region)
    if ( framePath ~= nil ) then
        Kong_Frames[region].index = framePath
    else
        Kong_Frames[region].index = {}
        Kong_Warning(CANNOT_SAVE)
    end
    Kong_Frames[region].version = VERSION
    Kong_Frames[region].TriggerDefaults = A.CreateTrigger(region)
    Kong_Frames[region].Mouseover = Kong_AddTrigger(region, NewMouseoverCondition(not ShouldObserve(Kong_Frames[region], region)))
    if Relations.native[region] or Relations.blocked[region] then A.RefreshManagement(region) end
    SecretAlpha.Sync(region, Kong_Frames[region])
    SyncRelationships(region)
    if BindingMode.Reveals(region) then A.Visibility.PreviewFrame(region) end
    A.Mouseover.Invalidate()
end

--- Explicit removal also deletes the stored record.
---@param region KongRegion
---@param restoreVisible? boolean
function Runtime.UnregisterFrame(region, restoreVisible)
    if not Kong_Frames[region] then return end
    unregisteringFrames[region] = true
    suspendedRegions[region] = true
    A.Mouseover.Clear(region)
    A.Visibility.SafeGetAlpha(region)
    Motion.Cancel(region)
    SecretAlpha.UnbindKeepingAlpha(region)
    for i = #Kong_Frames[region], 1, -1 do
        Kong_RemoveTrigger(region, Kong_Frames[region][i])
    end
    unregisteringFrames[region] = nil
    Motion.Cancel(region)
    local path = Registry.Remove(region)
    deferredRules[region] = nil
    Kong_Frames[region] = nil
    suspendedRegions[region] = nil
    if restoreVisible and not Relations.native[region] and not Relations.blocked[region] then
        A.Visibility.SetAlphaOrRetry(region, 1, true)
    else A.Visibility.SafeRestore(region) end
    Hidden.Release(region)
    Relations.rangeMembers[region], Relations.native[region] = nil, nil
    SyncRelationships()
    Registry.RetryConflicts(region, path)
    A.Mouseover.Invalidate()
end

---@param region KongRegion
---@param trigger KongTrigger
function A.OnConditionStateChange(region, trigger)
    if not Managed(region) or (trigger == Kong_Frames[region].Mouseover and Kong_Frames[region].mouseoverEnabled == false) or trigger.Condition.paused
       or SecretAlpha.IsGateTrigger(region, trigger) then return end
    local isMet = not not trigger.Condition:IsMet()
    -- Re-evaluating an unchanged result after a pause must not increment
    -- or decrement the reference counter a second time.
    if trigger.conditionActive == isMet then return end
    trigger.conditionActive = isMet
    if isMet then
        A.FadeIn(region, trigger)
    else
        A.FadeOut(region, trigger)
    end
end

---@param region KongRegion
---@param condition KongCondition
---@param internal? boolean # Suppress the edit notification for internal installation.
---@return KongTrigger|nil trigger
---@return string|nil reason # Deferred rules could not be prepared.
function Kong_AddTrigger(region, condition, internal)
    local ready, reason = PrepareRules(region)
    if not ready then return nil, reason end
    local trigger = A.CreateTrigger(region)
    trigger.Condition = condition
    if Managed(region) then
        trigger.Condition:AddListener(A.OnConditionStateChange, region, trigger)
    else
        Conditions:Suspend(condition)
    end
    table.insert(Kong_Frames[region], trigger)
    if not internal then Registry.Changed(Kong_Frames[region]) end
    trigger.conditionActive = false
    SecretAlpha.Sync(region, Kong_Frames[region])
    if Managed(region) and not trigger.Condition.paused and not SecretAlpha.IsGateTrigger(region, trigger)
        and trigger.Condition:IsMet() then
        trigger.conditionActive = true
        A.FadeIn(region, trigger)
    end
    A.Mouseover.Invalidate()
    return trigger
end

---@param region KongRegion
---@param trigger KongTrigger
function Kong_RemoveTrigger(region, trigger)
    if trigger.conditionActive and trigger.refs > 0 then
        A.FadeOut(region, trigger)
    end
    trigger.Condition:RemoveListener(A.OnConditionStateChange)
    Conditions:Deflate(trigger.Condition)
    for i, v in ipairs(Kong_Frames[region]) do
        if ( v == trigger ) then
            table.remove(Kong_Frames[region], i)
            break
        end
    end
    if Kong_Frames[region].Mouseover == trigger then
        Kong_Frames[region].Mouseover = nil
        A.Mouseover.Clear(region)
    end
    if not unregisteringFrames[region] then
        Registry.Changed(Kong_Frames[region])
        SecretAlpha.Sync(region, Kong_Frames[region])
    end
    A.Mouseover.Invalidate()
end

-- Roll back all runtime state for a failed frame. The saved record was never changed.
local function RollBackSavedFrame(region, setting)
    suspendedRegions[region] = true
    Motion.Cancel(region)
    local unbound, problem = pcall(SecretAlpha.UnbindKeepingAlpha, region)
    if not unbound then Kong_Warning("Could not unbind failed frame: %s", tostring(problem)) end
    deferredRules[region] = nil
    ReleaseLoadedRules(setting)
    GroupRuntime.FrameLoaded(setting.index, true)
    A.Visibility.SafeRestore(region)
    Hidden.Release(region)
    Kong_Frames[region], suspendedRegions[region] = nil, nil
    A.WindowParts.Sync()
    A.FrameFeatures.Sync()
    A.Mouseover.Clear(region)
    A.Mouseover.Invalidate()
end

-- Preserve placeholder type selection and client-specific resolution in load
-- order. Only inspect records that already passed CheckSavedRecord.
local function KnownCondition(node)
    local definition = Conditions.Parameters[node.name]
    if not definition or definition.unavailable or definition.unavailableOnClient or definition.ResolveUnavailable then return false end
    if node.Parameters then
        for index, child in pairs(node.Parameters) do
            if type(index) == "number" and index >= 1 and index == math.floor(index)
                and not KnownCondition(child) then return false end
        end
    end
    return true
end

local function CanDeferRules(record)
    if record.managementEnabled ~= false then return false end
    for _, trigger in ipairs(record) do
        if not KnownCondition(trigger.Condition) then return false end
        if trigger.KongConfigTree and not KnownCondition(trigger.KongConfigTree.base) then return false end
    end
    return true
end

--- Attach on success. A rejected record remains available for recovery.
---@param region KongRegion
---@param persisted KongFrameRecord
local function ActivateSavedFrame(region, persisted)
    local setting
    local ok, err = pcall(function()
        local source, original = GroupRuntime.Resolve(persisted, persisted.index)
        local deferred = CanDeferRules(source)
        if deferred then
            setting = {}
            for key, value in pairs(source) do
                if type(key) ~= "number" then setting[key] = ProfileData.Copy(value) end
            end
        else
            setting = ProfileData.Copy(source)
        end
        setting._groupLocal = original and ProfileData.Copy(original)
        setting.mouseoverArea = GroupRuntime.CleanFrameArea(setting.mouseoverArea)
        A.WindowParts.Release(region)
        A.MinimapButtons.Release(region)
        Relations.UpdateNativeRange(region)
        if ShouldManageAlpha(setting, region) then A.Visibility.BeginAlphaManagement(region) end
        Kong_Frames[region] = setting

        setmetatable(setting.TriggerDefaults, {__index = profileDefaults})
        setting.TriggerDefaults.Frame = region
        if deferred then
            deferredRules[region] = source
        else
            setting.Mouseover = LoadFrameRules(region, setting, setting, not ShouldObserve(setting, region))
        end

        A.RefreshManagement(region)
        SecretAlpha.Sync(region, setting)
        if Managed(region) then
            for _, trigger in ipairs(setting) do
                if Runtime.AllowsRule(setting, trigger) and not trigger.Condition.paused and not SecretAlpha.IsGateTrigger(region, trigger)
                    and trigger.Condition:IsMet() then
                    trigger.conditionActive = true
                    trigger.refs = 1
                end
            end
            if Kong_Settings.enabled then A.Visibility.ApplyVisibility(region) end
        end
        GroupRuntime.FrameLoaded(setting.index, Managed(region) and region or true)
        SyncRelationships(region)
        A.Mouseover.Invalidate()
    end)
    if not ok then
        if setting and Kong_Frames[region] == setting then RollBackSavedFrame(region, setting) end
        Registry.ReportIssue(persisted, "settings", err)
        return
    end
    Registry.Attach(region, persisted)
end

--- Return a detached copy, including dormant children. May materialize deferred rules.
---@param region KongRegion
---@return KongFrameInput|nil record
---@return string|nil reason
function Runtime.Export(region)
    local settings = Kong_Frames[region]
    if not settings then return nil, "Frame is no longer managed" end
    local ready, reason = Runtime.PrepareRules(region)
    if not ready then return nil, reason end
    if settings._groupLocal then
        local original = ProfileData.Copy(settings._groupLocal)
        original.index = settings.index
        return original
    end
    local record = ProfileData.Copy(settings)
    record.loader = nil
    for index, trigger in ipairs(settings) do
        record[index].Condition = Conditions:Serialize(trigger.Condition, record[index].Condition)
        if trigger._legacy then A.LegacyImport.Snapshot(trigger, record[index]) end
    end
    return record
end

-- Serialize the installed tree, including generated rules and dormant children.
-- Store is the last fallible step before Apply relinquishes its rollback state.
--- Validation can raise. Call inside the transaction or shutdown guard.
---@param region KongRegion
---@return boolean ok
---@return string|nil reason
function Runtime.Persist(region)
    local settings = Kong_Frames[region]
    local record, reason = Runtime.Export(region)
    if not record then return false, reason end
    if type(record.index) ~= "string" then return false, "Frame has no persistence path" end
    A.RecordValidation.Record(record)
    if Kong_Frames[region] ~= settings then return false, Registry.Stale end
    return Registry.Store(region, record)
end

--- Skip untouched deferred rules and anonymous registrations.
---@param region KongRegion
---@param settings KongFrameSettings
---@return boolean ok
---@return string|nil reason
function Runtime.Checkpoint(region, settings)
    -- Disabled, unmaterialized entries already own their complete saved rules.
    -- Anonymous legacy registrations are session-only.
    if deferredRules[region] or type(settings.index) == "table" then return true end
    return Runtime.Persist(region)
end

function Runtime.Unload(region, settings)
    A.Visibility.SafeGetAlpha(region)
    Motion.Cancel(region)
    SecretAlpha.UnbindKeepingAlpha(region)
    A.Visibility.SafeRestore(region)
    Hidden.Release(region)
end

-- Run even when restoring the visual state failed.
--- Release listeners and mappings only. Checkpoint before teardown.
---@param region KongRegion
---@param settings KongFrameSettings
function Runtime.Detach(region, settings)
    for _, trigger in ipairs(settings) do
        trigger.refs = nil
        trigger.conditionActive = nil
        trigger.lastFadeTime = nil
        trigger.Condition:RemoveListener(A.OnConditionStateChange)
        Conditions:Deflate(trigger.Condition)
    end
    settings.loader = nil
    settings.Mouseover = nil
    settings.TriggerDefaults.Frame = nil
    Kong_Frames[region] = nil
    Registry.Detach(region)
end

function Runtime.Reset()
    Kong_Frames = {}
    deferredRules = setmetatable({}, {__mode = "k"})
    suspendedRegions = setmetatable({}, {__mode = "k"})
    unregisteringFrames = setmetatable({}, {__mode = "k"})
end

Runtime.Defaults = profileDefaults
Runtime.FactoryDefaults = TriggerDefaults
Runtime.Managed = Managed
Runtime.ShouldManageAlpha = ShouldManageAlpha
Runtime.ShouldObserve = ShouldObserve
Runtime.PrepareRules = PrepareRules
Runtime.NewMouseoverCondition = NewMouseoverCondition
Runtime.MouseoverTypeName = MouseoverTypeName
Runtime.SyncRelationships = SyncRelationships
Runtime.ScheduleRelationshipRefresh = ScheduleRelationshipRefresh
Runtime.ActivateSavedFrame = ActivateSavedFrame
