-- Alpha ownership, ordinary fades, preview and combat recovery.
local _, A = ...
local Motion = A.FadeController
local Policy = A.TriggerPolicy
local RegionAccess = A.RegionAccess
local SecretAlpha = A.SecretAlpha
local Ownership = A.AlphaOwnership
local Hidden = A.HideOwnership
local BindingMode = A.BindingMode
local Relations = A.FrameRelationships
local Runtime = A.FrameRuntime
local Native = A.NativeVisibility

local configPreviewActive = false

function A.IsConfigPreviewActive()
    return configPreviewActive
end

function A.UsesPreviewAlpha(region)
    return configPreviewActive or BindingMode.Reveals(region)
end

local function IsUnsafeRegion(region)
    return not RegionAccess.CanRead(region) or RegionAccess.IsReserved(region)
end

local function SafeGetAlpha(region)
    if IsUnsafeRegion(region) then return nil end
    local ok, alpha = pcall(region.GetAlpha, region)
    if not ok or (issecretvalue and issecretvalue(alpha))
       or type(alpha) ~= "number" then
        -- The Secret Alpha Aspect survives SetAlpha(1); a region previously
        -- controlled by the gate can use Kong's last known plain alpha.
        return SecretAlpha.KnownAlpha(region)
    end
    Ownership.Observe(region, alpha)
    return alpha
end

local function WriteAlpha(region, alpha, position)
    if IsUnsafeRegion(region) then return false end
    if (issecretvalue and issecretvalue(alpha)) or type(alpha) ~= "number" then
        return false
    end
    local value = math.max(0, math.min(1, alpha))
    if Ownership.Matches(region, value) then
        local readOK, current = pcall(region.GetAlpha, region)
        if readOK and not (issecretvalue and issecretvalue(current))
            and type(current) == "number" and Ownership.AtTarget(current, value) then
            SecretAlpha.RecordPlain(region, value)
            return true
        end
    end
    local ok = Ownership.Write(region, value)
    if ok then
        Ownership.Record(region, value)
        A.WindowParts.Apply(region, value, position)
        SecretAlpha.RecordPlain(region, value)
        local follower = Relations.followers[region]
        if follower then SecretAlpha.Redraw(follower) end
    end
    return ok
end

-- Only a live alpha receiver may advance a transition. A delayed or
-- restored motion loses permission as soon as the receiver changes mode.
local function WriteFadeStep(region, alpha, position)
    if Runtime.Output(region) ~= "ALPHA" then return false end
    return WriteAlpha(region, alpha, position)
end

-- Restores can outlive a binding and Always Hidden can still own zero.
-- Neither may write to a reserved identity or an active native controller.
local function SafeSetAlpha(region, alpha)
    if Native.BlocksAlpha(region) then return false end
    return WriteAlpha(region, alpha)
end

local pendingRestores = setmetatable({}, {__mode = "k"})
local function SetAlphaOrRetry(region, value, release)
    -- Explicit release can request a final write without activation.
    if Native.BlocksAlpha(region) then return end
    if WriteAlpha(region, value) then
        pendingRestores[region] = nil
        if release then Ownership.Forget(region) end
    else
        pendingRestores[region] = {value = value, release = release}
    end
end

local function SafeRestore(region)
    if Ownership.NeedsRestore(region) then
        SetAlphaOrRetry(region, Ownership.RestoreValue(region), true)
    else
        local pending = pendingRestores[region]
        if pending and (not pending.release or Ownership.Has(region)) then pendingRestores[region] = nil end
        Ownership.Forget(region)
    end
end

local function BeginAlphaManagement(region)
    if IsUnsafeRegion(region) or Native.BlocksAlpha(region) then return end
    pendingRestores[region] = nil
    Ownership.Capture(region, SecretAlpha.KnownAlpha(region))
end

-- Discovery can promote a live receiver to a native-only identity. Drop
-- even pending restores without writing a baseline to the new target.
local function RetireAlpha(region)
    Motion.Cancel(region)
    SecretAlpha.UnbindKeepingAlpha(region)
    pendingRestores[region] = nil
    Ownership.Forget(region)
end

-- Retire motion and the Secret binding before publishing native mode.
-- A later foreign write displaces our baseline. Never read a curve result
-- to choose the next action. Refuse the switch if restoration is blocked.
local function ReleaseAlpha(region)
    local gated = SecretAlpha.IsActive(region)
    SecretAlpha.UnbindKeepingAlpha(region)
    if not gated and Ownership.NeedsRestore(region) then SafeGetAlpha(region) end
    SafeRestore(region)
    if pendingRestores[region] then
        BeginAlphaManagement(region)
        SecretAlpha.Sync(region, Kong_Frames[region])
        return false
    end
    -- Until the baseline is accepted a plain fade still owns its deadline.
    Motion.Cancel(region)
    return true
end

Motion.Configure(WriteFadeStep)
SecretAlpha.Configure(IsUnsafeRegion, SafeSetAlpha, function(region)
    if A.ResumePlainAfterSecret then A.ResumePlainAfterSecret(region) end
end)

function A.CanRunSecretFade(region)
    return not Native.BlocksAlpha(region) and not Relations.blocked[region] and not Relations.native[region]
end

local function FollowParent(region, pair)
    Relations.followers[pair.parent] = nil
    pair.overriding = nil
    Motion.Cancel(region)
    SafeRestore(region)
    Relations.Release(region)
end

local function PrepareRelatedFade(region, settings)
    local pair = Relations.pair[region]
    if not pair or pair.mode ~= "follow" or A.UsesPreviewAlpha(region) then return true end
    if not Policy.HasActiveAlphaRule(settings) then
        FollowParent(region, pair)
        return false
    end
    local initial
    if not pair.overriding then initial = Relations.PublicAlpha(region) end
    if not Relations.Detach(region) then return false end
    if not Ownership.Has(region) then BeginAlphaManagement(region) end
    pair.overriding = true
    return true, initial
end

function A.ResolveRelatedSecretAlpha(region, trueAlpha, falseAlpha, trueOwn, falseOwn)
    local pair = Relations.pair[region]
    if not pair or pair.mode ~= "follow" then return trueAlpha, falseAlpha end
    if not trueOwn and not falseOwn then
        FollowParent(region, pair)
        return
    end
    if not Ownership.Has(region) then BeginAlphaManagement(region) end
    if trueOwn and falseOwn then
        Relations.followers[pair.parent] = nil
        if Relations.Detach(region) then return trueAlpha, falseAlpha end
        return
    end
    Relations.followers[pair.parent] = region
    local localAlpha = Ownership.RestoreValue(region)
    local parentAlpha = Relations.PublicAlpha(pair.parent)
    local inheritedAlpha = localAlpha
    if Relations.WasIndependent(region) then
        -- Blizzard or another owner already broke inheritance.
        Relations.followers[pair.parent] = nil
    elseif parentAlpha ~= nil and Relations.Detach(region) then
        inheritedAlpha = parentAlpha * localAlpha
    else
        -- With an unreadable parent alpha, let the client compose both layers.
        if not Relations.Release(region) then return end
    end
    return trueOwn and trueAlpha or inheritedAlpha, falseOwn and falseAlpha or inheritedAlpha
end

function A.RelatedSecretStopped(region)
    local pair = Relations.pair[region]
    if pair then Relations.followers[pair.parent] = nil end
end

function A.RelatedSecretWritten(region)
    A.WindowParts.Apply(region, nil)
    local follower = Relations.followers[region]
    if follower then SecretAlpha.Redraw(follower) end
end

-- Reuse the safe alpha sampled for TriggerPolicy so the fade starts from the same value.
local function FadeFromKnownAlpha(region, initial, toAlpha, duration, startDelay, speed, fromInherited)
    if not Kong_Settings or not Kong_Settings.enabled then return end
    if A.UsesPreviewAlpha(region) then return end
    if type(toAlpha) ~= "number" then return end
    if fromInherited and initial ~= toAlpha and ((duration or 0) > 0 or (startDelay or 0) > 0) then
        if not SafeSetAlpha(region, initial) then return end
    end
    return Motion.Start(region, initial, math.max(0, math.min(1, toAlpha)), duration, startDelay, speed)
end

--- Acquire one activation reference. Only the first starts a fade.
---@param region KongRegion
---@param trigger KongTrigger
function A.FadeIn(region, trigger)
    if not Runtime.Managed(region) then return end
    trigger.refs = trigger.refs + 1
    if ( trigger.refs == 1 ) then
        A.CalculateFadeIn(region)
    end
end

-- Both directions start ordinary motion only after the secret gate and parent policy
-- have had a chance to take over. A sampled zero is a valid starting value.
local function PrepareOrdinaryFade(region, sampled)
    local setting = Kong_Frames[region]
    if not setting or not Runtime.Managed(region) then return end
    if Runtime.Output(region) == "NATIVE" then Native.Refresh(region); return end
    if SecretAlpha.Refresh(region) then return end
    local proceed, start = PrepareRelatedFade(region, setting)
    if not proceed then return end
    -- A parent handoff can change local opacity after the end-time sample.
    if sampled and Relations.pair[region] then sampled = nil end
    local current = start or sampled or SafeGetAlpha(region)
    if current == nil then return end
    return setting, current, start ~= nil
end

function A.CalculateFadeIn(region)
    local setting, current, inherited = PrepareOrdinaryFade(region)
    if not setting then return end
    local target, seconds, delay, speed = Policy.OnActivated(setting, current)
    if target ~= nil then FadeFromKnownAlpha(region, current, target, seconds, delay, speed, inherited) end
end

--- Release one reference. Recalculate when the last one ends.
---@param region KongRegion
---@param trigger KongTrigger
function A.FadeOut(region, trigger)
    trigger.refs = trigger.refs - 1
    assert(trigger.refs >= 0, "Condition reference count became negative")
    if trigger.refs == 0 then A.CalculateFadeOut(region, trigger) end
end

-- Mouse and condition releases share the same end time. A recalculation
-- without a departing trigger must preserve the previous deadline.
function A.CalculateFadeOut(region, ended)
    local sampled
    if ended then
        if SecretAlpha.IsActive(region) then SecretAlpha.Refresh(region); return end
        if Runtime.Output(region) == "NATIVE" then
            ended.lastFadeTime = GetTime()
        else
            sampled = SafeGetAlpha(region)
            ended.lastFadeTime = Policy.EndedAt(ended, sampled, GetTime())
        end
    end
    local setting, current, inherited = PrepareOrdinaryFade(region, sampled)
    if not setting then return end
    local target, seconds, delay, speed = Policy.OnDeactivated(setting, current)
    FadeFromKnownAlpha(region, current, target, seconds, delay, speed, inherited)
end

local function PreviewFrame(region)
    if not Runtime.Managed(region) then return end
    if Runtime.Output(region) == "NATIVE" then Native.Refresh(region); return end
    SafeGetAlpha(region)
    Motion.Cancel(region)
    if SecretAlpha.IsActive(region) then SecretAlpha.SetConstant(region, 1)
    else SafeSetAlpha(region, 1) end
end

-- Reconcile a frame after a lifecycle change using its current settings.
local function ApplyVisibility(region, keepCurrentFade)
    local settings = Kong_Frames[region]
    if Native.BlocksAlpha(region) then Native.Refresh(region); return end
    if not Runtime.ShouldManageAlpha(settings, region) then
        if Ownership.NeedsRestore(region) then SafeGetAlpha(region) end
        Motion.Cancel(region)
        SecretAlpha.Suspend(region, true)
        SafeRestore(region)
        local pair = Relations.pair[region]
        if pair and pair.mode == "follow" then FollowParent(region, pair) end
        Hidden.Release(region)
    elseif Runtime.Output(region) == "ALWAYS_HIDDEN" then
        local pair = Relations.pair[region]
        if pair and pair.mode then Relations.Detach(region) end
        BeginAlphaManagement(region)
        SafeGetAlpha(region)
        SetAlphaOrRetry(region, 0)
        Hidden.Apply(region)
    else
        Hidden.Release(region)
        pendingRestores[region] = nil
        local bindingReveal = BindingMode.Reveals(region)
        if bindingReveal or configPreviewActive then
            if bindingReveal or not keepCurrentFade then PreviewFrame(region) end
            return
        end
        if SecretAlpha.IsActive(region) then
            SecretAlpha.Resume(region)
        elseif Runtime.Managed(region) and not (keepCurrentFade and Motion.IsRunning(region)) then
            local proceed, start = PrepareRelatedFade(region, settings)
            if not proceed then return end
            local current = start or SafeGetAlpha(region)
            -- A failed write while unbinding a Secret gate can leave GetAlpha unreadable.
            if current == nil and SecretAlpha.NeedsPlainRecovery(region) and Ownership.Has(region) then
                local baseline = Ownership.RestoreValue(region)
                if SafeSetAlpha(region, baseline) then current = baseline end
            end
            if current == nil then return end
            local target, seconds, delay, speed = Policy.Reconcile(settings, current)
            FadeFromKnownAlpha(region, current, target, seconds, delay, speed, start ~= nil)
        end
    end
end

-- Called only when a previously active Secret Gate disappears because its
-- Power type is no longer available. Reconstruct ordinary references without
-- touching Mouseover's independently tracked focus state.
function A.ResumePlainAfterSecret(region)
    local setting = Kong_Frames and Kong_Frames[region]
    if not setting or not Runtime.Managed(region) or SecretAlpha.IsActive(region) then return end
    Motion.Cancel(region)
    for _, trigger in ipairs(setting) do
        if trigger ~= setting.Mouseover then
            trigger.refs = 0
            trigger.conditionActive = false
            trigger.lastFadeTime = nil
        end
    end
    for _, trigger in ipairs(setting) do
        if trigger ~= setting.Mouseover and Runtime.AllowsRule(setting, trigger) and not trigger.Condition.paused
           and not SecretAlpha.IsGateTrigger(region, trigger) and trigger.Condition:IsMet() then
            trigger.conditionActive = true
            trigger.refs = 1
        end
    end
    ApplyVisibility(region)
end

local function RetryAfterCombat()
    local enabled = Kong_Settings and Kong_Settings.enabled
    for region, pending in pairs(pendingRestores) do
        local settings = Kong_Frames[region]
        -- A detached restore may outlive registration into a disabled profile.
        if not settings and pending.release and Ownership.NeedsRestore(region) then
            -- A foreign writer may have taken over during combat, after
            -- the failed restore and before the retry.
            SafeGetAlpha(region)
            if Ownership.NeedsRestore(region) then
                SetAlphaOrRetry(region, pending.value, true)
            else
                SafeRestore(region)
            end
        elseif not settings or (pending.release and not Ownership.Has(region) and not Runtime.ShouldManageAlpha(settings, region)) then
            SetAlphaOrRetry(region, pending.value, pending.release)
        elseif not enabled then
            ApplyVisibility(region, true)
        end
    end
    Hidden.Retry(function(region)
        local settings = Kong_Frames[region]
        return settings and settings.justHide and Runtime.ShouldManageAlpha(settings, region)
    end)
    if enabled then
        for region in pairs(Kong_Frames) do ApplyVisibility(region, true) end
    end
end

local function BeginPreview()
    configPreviewActive = true
    A.WindowParts.RefreshControls()
    A.NativeVisibility.RefreshAll()
end

local function Resume()
    configPreviewActive = false
    A.WindowParts.RefreshControls()
    A.SpellRange.ReleaseUnused()
    for region in pairs(Kong_Frames) do
        ApplyVisibility(region)
    end
    A.Mouseover.Invalidate()
end

A.Visibility = {
    SafeGetAlpha = SafeGetAlpha,
    SafeRestore = SafeRestore,
    ReleaseAlpha = ReleaseAlpha,
    RetireAlpha = RetireAlpha,
    BeginAlphaManagement = BeginAlphaManagement,
    SetAlphaOrRetry = SetAlphaOrRetry,
    PreviewFrame = PreviewFrame,
    ApplyVisibility = ApplyVisibility,
    IsUnsafeRegion = IsUnsafeRegion,
    RetryAfterCombat = RetryAfterCombat,
    Pending = function(region) return pendingRestores[region] ~= nil end,
    BeginPreview = BeginPreview,
    Resume = Resume,
}
