-- Opacity and hover links for composite windows.
-- Only the owning frame has a saved setting. Never reparent or hide other frames.
local _, A = ...
local chat, access = A.ChatWindows, A.RegionAccess
local secret = A.Conditions.IsSecretValue
local meter = A.DetailsProvider
local parts, windows, owners, hover = {}, {}, {}, {}
local controlGroups = {}
local ownership = A.AlphaOwnership
local watched = setmetatable({}, {__mode = "k"})
local pending = setmetatable({}, {__mode = "k"})
local Same = ownership.SameAlpha
local M = {}
A.WindowParts = M

local function Read(frame, key)
    if not access.CanRead(frame) then return end
    local ok, value = pcall(frame[key], frame)
    if ok and not secret(value) then return value end
end

function M.Option(name)
    if type(name) ~= "string" then return end
    if chat.IsWindow(name) then return chat.LinkOption end
    if meter.WindowID(name) or (A.Client.isMainline and name == "DamageMeter") then
        return "linkMeterParts"
    end
end

local function Write(region, entry, alpha)
    entry.busy = true
    local ok = pcall(region.SetAlpha, region, alpha)
    entry.busy = nil
    if ok then entry.applied = alpha end
    return ok
end

local function Limit(region, entry, alpha)
    entry.quiet = nil
    local current = Read(region, "GetAlpha")
    if type(current) ~= "number" then return end
    if not Same(current, entry.applied) then entry.base = current end
    local group = owners[entry.root]
    if entry.control then alpha = chat.ControlAlpha(region, entry, group, alpha, Read) end
    local target = alpha and (group.override and alpha or math.min(entry.base, alpha)) or entry.base
    if not ownership.AtTarget(current, target) and not Write(region, entry, target) then return end
    -- Only a verified zero with an installed external writer hook is stable.
    if target == 0 and entry.control and not entry.input then
        entry.quiet = watched[region] and watched[region].alpha
    end
end

function M.Apply(root, alpha, position)
    local group = owners[root]
    if not group then return end
    group.alpha = alpha
    -- Always reconcile at the endpoint, on relink and during focus changes.
    -- Inputs must still verify Blizzard focus on every write.
    local skipIdle = position and position < 1 and group.controls and chat.ControlsHidden(group)
    for region, entry in pairs(group.members) do
        if not (skipIdle and entry.quiet) then Limit(region, entry, alpha) end
    end
end

-- A message can hold the window at full alpha across both focus and
-- hover changes. Update the controls even when no root setter runs.
local function UpdateControls(group)
    for region, entry in pairs(group.members) do
        if entry.control then Limit(region, entry, group.alpha) end
    end
end

function M.RefreshControls(tracked, hovered)
    for root, group in pairs(controlGroups) do
        local active = hovered and (tracked == root or hovered[root] == true)
        -- Preview updates have no hover sample. Preserve the last real hit.
        if not hovered or group.hovered ~= active then
            if hovered then group.hovered = active end
            UpdateControls(group)
        end
    end
end

local function Reapply(region)
    if secret(region) then return end
    local entry = parts[region]
    if not entry or entry.busy then return end
    local group = owners[entry.root]
    if not group then return end
    Limit(region, entry, group.alpha)
end

-- One SetAlpha hook for both kinds of ownership: a linked part can become
-- a separately managed frame and later be linked again.
local function ExternalWrite(region, value)
    if secret(region) then return end
    local entry = parts[region]
    if not entry then ownership.OnOverrideAlpha(region, value); return end
    if entry.busy then return end
    entry.quiet = nil
    if secret(value) or type(value) ~= "number" then return end
    entry.base = value
    Reapply(region)
end

local function Restore(region, entry)
    pending[region] = nil
    if not entry.applied then return end
    local current = Read(region, "GetAlpha")
    if type(current) ~= "number" or (Same(current, entry.applied) and not Write(region, entry, entry.base)) then
        pending[region] = entry
    end
end

function M.Retry()
    for region, entry in pairs(pending) do
        if not Kong_Frames[region] and not parts[region] then Restore(region, entry)
        else pending[region] = nil end
    end
end

function M.Release(region)
    local entry = parts[region]
    if not entry then
        if pending[region] then Restore(region, pending[region]) end
        return
    end
    parts[region] = nil
    local group = owners[entry.root]
    if group then group.members[region] = nil end
    entry.root = nil
    Restore(region, entry)
end

function M.Owner(region)
    local entry = parts[region]
    return entry and entry.root
end

function M.Count(region)
    local group, n = owners[region], 0
    if group then for _ in pairs(group.members) do n = n + 1 end end
    return n
end

-- Ordinary parts must not receive the same window opacity twice.
local function Independent(region, candidates)
    local current = region
    for _ = 1, 24 do
        if Read(current, "IsIgnoringParentAlpha") == true then return true end
        current = Read(current, "GetParent")
        if not current or current == UIParent or current == WorldFrame then return true end
        if candidates[current] or Kong_Frames[current] then return false end
    end
    return false
end

local function Collect(root, name, candidates)
    local function Include(region, kind)
        if A.FramePath.IsManageable(region) and region ~= root and not Kong_Frames[region] then
            candidates[region] = kind or "part"
        end
    end
    local id = meter.WindowID(name)
    if id then
        meter.VisitParts(id, Include)
        return
    end
    chat.Collect(root, name, windows, Include, Read)
end

-- Hooks outlive the profile. Reserve each callback before registration because
-- a hook can re-enter Sync. Only an error or public false permits another try.
local function EnsureHook(region, key, register, method, callback)
    local state = watched[region]
    if state and state[key] or type(register) ~= "function" then return end
    if not state then state = {}; watched[region] = state end
    state[key] = true
    local ok, result = pcall(register, region, method, callback)
    if not ok or (not secret(result) and result == false) then state[key] = nil end
end

local function WatchAlpha(region)
    EnsureHook(region, "alpha", hooksecurefunc, "SetAlpha", ExternalWrite)
end

local function Attach(root, region, kind)
    local entry = parts[region]
    if not entry then
        entry = pending[region] or {}
        pending[region] = nil
        entry.root = root
        parts[region], owners[root].members[region] = entry, entry
    elseif entry.root ~= root then return end
    chat.SetRole(entry, kind)
    WatchAlpha(region)
    EnsureHook(region, "show", region.HookScript, "OnShow", Reapply)
    if entry.input then chat.WatchInput(region, EnsureHook, Reapply) end
end

-- An embed can reparent rows after login. Permanent hooks retain no records.
local function EmbedChanged()
    for root, name in pairs(windows) do
        if meter.WindowID(name) and owners[root] then M.Sync(); return end
    end
end

-- Sessions inherit parent alpha. Cache only the hover sources.
local function SessionsChanged(root)
    if owners[root] and windows[root] == "DamageMeter" then M.Queue() end
end

local function CollectSessions(root)
    local sessions = {}
    if type(root.SetupSessionWindow) == "function" then
        EnsureHook(root, "sessions", hooksecurefunc, "SetupSessionWindow", SessionsChanged)
    end
    if type(root.ForEachSessionWindow) == "function" then
        pcall(root.ForEachSessionWindow, root, function(window)
            if not secret(window) and access.CanRead(window) and rawequal(Read(window, "GetParent"), root) then
                sessions[window] = true
            end
        end)
    end
    return sessions
end

-- Compute the complete set before changing ownership. An inherited strip
-- is eligible only when the feature identified its direct parent.
local function CollectDesired()
    local desired = {}
    local chatNeeded
    for root, name in pairs(windows) do
        local option = M.Option(name)
        local record = Kong_Frames[root]
        if option and record and record[option] and A.FrameRuntime.ShouldManageAlpha(record, root)
            and access.CanRead(root) and rawequal(_G[name], root) then
            if option == chat.LinkOption then chatNeeded = true
            elseif name ~= "DamageMeter" then
                EnsureHook(root, "meter", root.HookScript, "OnShow", M.Queue)
                meter.WatchEmbed(EnsureHook, EmbedChanged)
            end
            local candidates = {}
            if name ~= "DamageMeter" then Collect(root, name, candidates) end
            local eligible = {}
            desired[root] = eligible
            for region, kind in pairs(candidates) do
                if kind == chat.InheritedStrip or Independent(region, candidates) then eligible[region] = kind end
            end
        end
    end
    return desired, chatNeeded
end

local function Rebuild()
    local desired, chatNeeded = CollectDesired()
    -- Release stale links first. A part moving to another root must be free when Attach runs.
    for region, entry in pairs(parts) do
        if not desired[entry.root] or not desired[entry.root][region] then M.Release(region) end
    end
    for root in pairs(owners) do
        if not desired[root] then owners[root], controlGroups[root] = nil, nil end
    end
    for root, candidates in pairs(desired) do
        owners[root] = owners[root] or {members = {}}
        if windows[root] == "DamageMeter" then owners[root].sessions = CollectSessions(root) end
        owners[root].override = ownership.OverrideEnabled(Kong_Frames[root])
        for region, kind in pairs(candidates) do
            Attach(root, region, kind)
        end
        controlGroups[root] = chat.LinkControls(owners[root], Kong_Frames[root], windows[root])
        local alpha = Read(root, "GetAlpha")
        M.Apply(root, type(alpha) == "number" and alpha or nil)
    end
    chat.SetRelink(chatNeeded and M.Queue or nil)
    if not next(owners) then A.Conditions:CancelScheduled(M) end
    A.Mouseover.InvalidateLayout()
end

local function Deferred()
    if next(owners) then Rebuild() end
end

function M.Active() return next(owners) ~= nil end

function M.Queue()
    if next(owners) and not A.Conditions:Schedule(M, 0, Deferred, true) then Rebuild() end
end

local function Track(region, record)
    local name = Read(region, "GetName")
    local option = M.Option(name)
    if option and rawequal(_G[name], region) and (option == chat.LinkOption or record[option]) then
        windows[region] = name
    else windows[region] = nil end
end

function M.Sync(edited)
    -- Reconcile roots before the window-only fast paths, even for unnamed frames.
    ownership.SyncOverrides(edited, WatchAlpha)
    if edited then
        local known = windows[edited]
        Track(edited, Kong_Frames[edited])
        if not known and not windows[edited] then
            if chat.NeedsRelink(edited, Read) then Rebuild() end
            return
        end
        if not next(owners) and not Kong_Frames[edited][chat.LinkOption] and not Kong_Frames[edited].linkMeterParts then return end
    else
        for region in pairs(windows) do
            if not Kong_Frames[region] then windows[region] = nil end
        end
    end
    if next(owners) or next(windows) then Rebuild() end
end

function M.Reset()
    ownership.ResetOverrides()
    A.Conditions:CancelScheduled(M)
    for region in pairs(parts) do M.Release(region) end
    for region in pairs(owners) do owners[region], controlGroups[region] = nil, nil end
    for region in pairs(windows) do windows[region] = nil end
    for region in pairs(hover) do hover[region] = nil end
    chat.SetRelink(nil)
end

function M.PrepareHover(receives)
    for region in pairs(hover) do hover[region] = nil end
    for root, name in pairs(windows) do
        if A.FrameRuntime.Managed(root) and (owners[root] or chat.IsWindow(name))
            and (controlGroups[root] or receives(root) or A.GroupRuntime.HasHoverReceiver(Kong_Frames[root].index, receives)) then
            hover[root] = true
        end
    end
    return next(hover) ~= nil, next(controlGroups) ~= nil
end

local function Inside(region)
    return Read(region, "IsMouseOver") == true and Read(region, "IsVisible") == true
end

function M.Hit()
    for root in pairs(hover) do
        local group = owners[root]
        if group and group.sessions then
            for window in pairs(group.sessions) do
                if not Kong_Frames[window] and Inside(window) then return root end
            end
        elseif Inside(root) then return root end
        if group then
            for part in pairs(group.members) do if Inside(part) then return root end end
        end
    end
end
