-- Track which frames Kong hides so it can release them safely.
local _, addon = ...
local hide = {}
addon.HideOwnership = hide

local IsSecret = addon.Conditions.IsSecretValue
local Access = addon.RegionAccess
local records = setmetatable({}, {__mode = "k"})

-- A reservation spans the wait as well as the actual hide. A pending
-- release keeps its token in records even after the controller is gone.
local claims = setmetatable({}, {__mode = "k"})

function hide.Available(region, token)
    local record = records[region]
    return token ~= nil and (not claims[region] or claims[region] == token)
        and (not record or record.native == token)
end

function hide.Claim(region, token)
    if not hide.Available(region, token) then return false end
    claims[region] = token
    return true
end

local function ReadBoolean(method, region)
    if type(method) ~= "function" then return nil end
    local ok, value = pcall(method, region)
    if ok and not IsSecret(value) and type(value) == "boolean" then return value end
end

local function CanChangeVisibility()
    if type(InCombatLockdown) ~= "function" then return false end
    local locked = InCombatLockdown()
    return not IsSecret(locked) and not locked
end

-- HookScript persists across profile switches. Keep no reference to a
-- particular registration and remember the script identity after hooking.
local observed = setmetatable({}, {__mode = "k"})
local function OnShown(region)
    local record = records[region]
    if record and record.owned then
        record.owned, record.pending = false, nil
        if record.native then records[region] = nil end
    end
end

local function ObserveShow(region)
    if region.HookScript and region.GetScript and not observed[region] then
        local result = region:HookScript("OnShow", OnShown)
        if IsSecret(result) or result == false then return false end
        local installed = region:GetScript("OnShow")
        if IsSecret(installed) then return false end
        observed[region] = installed or true
    end
    return true
end

local function CanHide(region)
    if region.IsAnchoringRestricted and ReadBoolean(region.IsAnchoringRestricted, region) ~= false then return false end
    if type(region.Show) ~= "function" or type(region.Hide) ~= "function" then return false end

    -- Hard hiding a managed panel can desync the panel manager.
    local name = region:GetName()
    if IsSecret(name) or (name and UIPanelWindows and UIPanelWindows[name]) then return false end
    if region.GetAttribute then
        local panel = region:GetAttribute("UIPanelLayout-enabled")
        if IsSecret(panel) or panel then return false end
    end
    if region.GetScript then
        for _, script in ipairs({"OnShow", "OnHide", "OnEvent", "OnUpdate"}) do
            local handler = region:GetScript(script)
            if IsSecret(handler) then return false end
            if handler and (script ~= "OnShow" or handler ~= observed[region]) then return false end
        end
    end
    return ObserveShow(region)
end

-- Always Hidden keeps its independent alpha fallback. Never modify a
-- conditional claim, even when its native release is still blocked.
function hide.Apply(region)
    if Access.IsReserved(region) or claims[region] then return end
    local record = records[region]
    if record and record.native then return end
    local readable = Access.CanRead(region)
    if record and (record.owned or not record.pending) then
        record.pending = nil
        -- If the game showed the frame again, leave it to the alpha path.
        if record.owned and readable and ReadBoolean(region.IsShown, region) == true then record.owned = false end
        return
    end
    if not record then record = {}; records[region] = record end
    if not readable or not CanChangeVisibility() then record.pending = true; return end
    local protected = ReadBoolean(region.IsProtected, region)
    if protected == nil then record.pending = true; return end
    record.pending = nil
    if protected or ReadBoolean(region.IsShown, region) ~= true then return end
    local ok, eligible = pcall(CanHide, region)
    if ok and eligible then
        if pcall(region.Hide, region) then
            record.owned = Access.CanRead(region) and ReadBoolean(region.IsShown, region) == false
        else record.pending = true end
    end
end

-- A conditional native hide belongs to its feature, even if the same
-- parent is also registered as an ordinary frame.
local function AccessibleChain(region)
    for _ = 1, 48 do
        if not Access.CanRead(region) then return false end
        if rawequal(region, UIParent) or rawequal(region, WorldFrame) then return true end
        local ok, parent = pcall(region.GetParent, region)
        if not ok or IsSecret(parent) or not parent or rawequal(parent, region) then return false end
        region = parent
    end
    return false
end

local function Writable(region)
    local protected = ReadBoolean(region.IsProtected, region)
    return protected == false or (protected == true and CanChangeVisibility())
end

-- A new immediate request can retain our own blocked hide without a
-- Show/Hide flash. Replace the record to invalidate the old retry closure.
function hide.Retain(region, token)
    local record = records[region]
    if claims[region] or not record or not record.native or not record.pending or not record.owned then return end
    if not AccessibleChain(region) or ReadBoolean(region.IsShown, region) ~= false then return end
    if records[region] ~= record or claims[region] then return end
    addon.Conditions:CancelScheduled(record)
    claims[region], records[region] = token, {native=token, owned=true}
    return true
end

-- Only a transient native Show failure needs a timed retry. Protected
-- targets wait for the existing combat recovery event, even after unload.
local function RetryRelease(region, record)
    record.pending = true
    if not record.native or record.retried then return end
    record.retried = true
    addon.Conditions:Schedule(record, .1, function()
        if records[region] == record and record.pending then hide.Release(region, record.native) end
    end)
end

-- Only the matching claim may release a hide. Recheck after guarded
-- reads because a callback can install a different claim in between.
function hide.Release(region, native)
    local record = records[region]
    if native and claims[region] == native then claims[region] = nil end
    if not record or record.native ~= native then return end
    if not record.owned or Access.IsReserved(region) then
        records[region] = nil
        return
    end
    if not Access.CanRead(region) then return RetryRelease(region, record) end
    local shown = ReadBoolean(region.IsShown, region)
    if shown == true then
        records[region] = nil
    elseif shown == nil then
        RetryRelease(region, record)
    elseif record.native and not AccessibleChain(region) then
        RetryRelease(region, record)
    elseif not Writable(region) or not record.native and not CanChangeVisibility() then
        record.pending = true
    elseif records[region] ~= record or not record.owned or claims[region] then
        return
    elseif pcall(region.Show, region) and ReadBoolean(region.IsShown, region) == true then
        if records[region] == record then records[region] = nil end
    else
        RetryRelease(region, record)
    end
end

-- Only reviewed feature targets may use native hiding. Their Blizzard
-- scripts stay installed. A failed Hide can still have changed IsShown.
function hide.Native(region, token, current)
    if not token or claims[region] ~= token or Access.IsReserved(region) then return false end
    -- Registering a hook is a separate mutation and can re-enter Kong.
    -- Once installed, only the Hide itself needs the full ancestry walk.
    if not observed[region] then
        if not AccessibleChain(region) or not Writable(region) then return end
        if ReadBoolean(region.IsShown, region) ~= true or not ObserveShow(region) then return end
    elseif not Access.CanRead(region) or not Writable(region) then return end
    if not current() or claims[region] ~= token or not AccessibleChain(region)
        or not Writable(region) or ReadBoolean(region.IsShown, region) ~= true then return false end
    local record = {native = token, owned = true}
    records[region] = record
    local ok = pcall(region.Hide, region)
    if records[region] ~= record then return false end
    local shown = ReadBoolean(region.IsShown, region)
    if not ok or shown ~= false then
        hide.Release(region, record.native)
        return false
    end
    return true
end

function hide.Retry(wantsHidden)
    for region, record in pairs(records) do
        if record.pending then
            if record.native then hide.Release(region, record.native)
            elseif wantsHidden(region) then hide.Apply(region) else hide.Release(region) end
        end
    end
end

function hide.State(region, token)
    local record = records[region]
    if not record or (token and record.native ~= token) then return end
    if record.pending then return "pending" end
    if record.owned and Access.CanRead(region) and ReadBoolean(region.IsShown, region) == false then return "hidden" end
    return "alpha"
end
