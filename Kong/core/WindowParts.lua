-- Opacity and hover links for composite windows.
-- Only the owning frame has a saved setting. Never reparent or hide other frames.
local _, A = ...
local chat, access = A.ChatWindows, A.RegionAccess
local secret = A.Conditions.IsSecretValue
local meter = A.DetailsProvider
local parts, windows, owners, hover = {}, {}, {}, {}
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
    if name:match("^ChatFrame%d+$") then return "linkChatParts" end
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
    local current = Read(region, "GetAlpha")
    if type(current) ~= "number" then return end
    if not Same(current, entry.applied) then entry.base = current end
    if entry.input and Read(region, "HasFocus") ~= false then alpha = nil end
    local group = owners[entry.root]
    local target = alpha and (group.override and alpha or math.min(entry.base, alpha)) or entry.base
    if not Same(current, target) then Write(region, entry, target) end
end

function M.Apply(root, alpha)
    local group = owners[root]
    if not group then return end
    group.alpha = alpha
    for region, entry in pairs(group.members) do Limit(region, entry, alpha) end
end

local function Reapply(region)
    if secret(region) then return end
    local entry = parts[region]
    if not entry or entry.busy then return end
    local group = owners[entry.root]
    if group then Limit(region, entry, group.alpha) end
end

-- One SetAlpha hook for both kinds of ownership: a linked part can become
-- a separately managed frame and later be linked again.
local function ExternalWrite(region, value)
    if secret(region) then return end
    local entry = parts[region]
    if not entry then ownership.OnOverrideAlpha(region, value); return end
    if entry.busy or secret(value) or type(value) ~= "number" then return end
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

-- Don't write to descendants already inheriting opacity, or to explicitly configured frames.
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
    local function Include(region, input)
        if A.FramePath.IsManageable(region) and region ~= root and not Kong_Frames[region] then
            candidates[region] = input and "input" or "part"
        end
    end
    local id = meter.WindowID(name)
    if id then
        meter.VisitParts(id, Include)
        return
    end
    local function Controls(window, key)
        Include(_G[key .. "Tab"])
        Include(_G[key .. "ButtonFrame"])
        Include(chat.Input(window, key), true)
    end
    Controls(root, name)
    if name ~= "ChatFrame1" then return end
    -- A managed tab must not also receive opacity through the dock.
    local dock = GeneralDockManager
    if access.CanRead(dock) then
        local shared = false
        for managed in pairs(Kong_Frames) do
            if rawequal(Read(managed, "GetParent"), dock) or (managed ~= root and windows[managed]
                and windows[managed]:match("^ChatFrame%d+$")) then shared = true; break end
        end
        if not shared then Include(dock) end
    end
    Include(ChatFrameMenuButton)
    Include(ChatFrameChannelButton)
    Include(ChatFrameToggleVoiceMuteButton)
    Include(ChatFrameToggleVoiceDeafenButton)
    chat.Visit(function(window)
        if not access.CanRead(window) or window == root or Kong_Frames[window] then return end
        local docked, dock = window.isDocked, window.dock
        if secret(docked) or secret(dock) or not docked or (dock and dock ~= GeneralDockManager) then return end
        local key = Read(window, "GetName")
        if M.Option(key) == "linkChatParts" then
            Include(window)
            Controls(window, key)
        end
    end)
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

local function Attach(root, region, input)
    local entry = parts[region]
    if not entry then
        entry = pending[region] or {}
        pending[region] = nil
        entry.root = root
        parts[region], owners[root].members[region] = entry, entry
    elseif entry.root ~= root then return end
    entry.input = input
    WatchAlpha(region)
    EnsureHook(region, "show", region.HookScript, "OnShow", Reapply)
    if input then
        EnsureHook(region, "gained", region.HookScript, "OnEditFocusGained", Reapply)
        EnsureHook(region, "lost", region.HookScript, "OnEditFocusLost", Reapply)
    end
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

-- Compute the complete set of independent parts before changing ownership.
local function Rebuild()
    local desired = {}
    local chatNeeded
    for root, name in pairs(windows) do
        local option = M.Option(name)
        local record = Kong_Frames[root]
        if option and record and record[option] and A.FrameRuntime.ShouldManageAlpha(record, root)
            and access.CanRead(root) and rawequal(_G[name], root) then
            if option == "linkChatParts" then chatNeeded = true
            elseif name ~= "DamageMeter" then
                EnsureHook(root, "meter", root.HookScript, "OnShow", M.Queue)
                meter.WatchEmbed(EnsureHook, EmbedChanged)
            end
            local candidates = {}
            if name ~= "DamageMeter" then Collect(root, name, candidates) end
            local eligible = {}
            desired[root] = eligible
            for region, kind in pairs(candidates) do
                if Independent(region, candidates) then eligible[region] = kind end
            end
        end
    end
    -- Release stale links first. A part moving to another root must be free when Attach runs.
    for region, entry in pairs(parts) do
        if not desired[entry.root] or not desired[entry.root][region] then M.Release(region) end
    end
    for root in pairs(owners) do if not desired[root] then owners[root] = nil end end
    for root, candidates in pairs(desired) do
        owners[root] = owners[root] or {members = {}}
        if windows[root] == "DamageMeter" then owners[root].sessions = CollectSessions(root) end
        owners[root].override = ownership.OverrideEnabled(Kong_Frames[root])
        for region, kind in pairs(candidates) do
            Attach(root, region, kind == "input")
        end
        local alpha = Read(root, "GetAlpha")
        M.Apply(root, type(alpha) == "number" and alpha or nil)
    end
    local relink = chatNeeded and M.Queue or nil
    if chat.relink ~= relink then chat.relink = relink; chat.Watch() end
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
    if option and rawequal(_G[name], region) and (option == "linkChatParts" or record[option]) then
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
            if chat.relink and GeneralDockManager and rawequal(Read(edited, "GetParent"), GeneralDockManager) then Rebuild() end
            return
        end
        if not next(owners) and not Kong_Frames[edited].linkChatParts and not Kong_Frames[edited].linkMeterParts then return end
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
    for region in pairs(owners) do owners[region] = nil end
    for region in pairs(windows) do windows[region] = nil end
    for region in pairs(hover) do hover[region] = nil end
    if chat.relink then chat.relink = nil; chat.Watch() end
end

function M.PrepareHover(receives)
    for region in pairs(hover) do hover[region] = nil end
    for root, name in pairs(windows) do
        if A.FrameRuntime.Managed(root) and (owners[root] or name:match("^ChatFrame%d+$"))
            and (receives(root) or A.GroupRuntime.HasHoverReceiver(Kong_Frames[root].index, receives)) then
            hover[root] = true
        end
    end
    return next(hover) ~= nil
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
