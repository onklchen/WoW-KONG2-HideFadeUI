-- One local opacity factor for addon buttons and Blizzard controls.
-- The map never takes part in the fade.
local _, A = ...
local provider, motion = A.MinimapProvider, A.FadeController
local secret, readable = A.Conditions.IsSecretValue, A.RegionAccess.CanRead
local buttons = {}
A.MinimapButtons = buttons
local owner, entries, inside, factor, dirty, listener
local icons, controls, paths, external

local Applies = A.MinimapVisibility.Select

local function Reason(button, entry)
    local record = Kong_Frames[button]
    if record and record.managementEnabled ~= false then return "managed" end
    if not readable(button) or A.RegionAccess.IsReserved(button) then return "blocked" end
    local protected = button:IsProtected()
    if secret(protected) or protected ~= false then return "protected" end
    if entry.control then return end
    if provider.OwnFade(button) then return "fading" end
    local parent = button:GetParent()
    if secret(parent) or secret(_G.Minimap) then return "blocked" end
    if not rawequal(parent, _G.Minimap) then return "moved" end
    if not readable(parent) then return "blocked" end
end

local function LocalAlpha(button)
    local value = button:GetAlpha()
    if not secret(value) and type(value) == "number" and value >= 0 and value <= 1 then return value end
end

-- Never restore over a newer external write or through a new owner's fader.
-- A plain reparent can leave our zero behind, so give back its old value.
local function Release(button, entry, reason)
    if entry.last and (not reason or reason == "moved") then
        local alpha = LocalAlpha(button)
        if alpha and A.AlphaOwnership.SameAlpha(alpha, entry.last) and alpha ~= entry.base then
            button:SetAlpha(entry.base)
        end
    end
    entry.last, entry.base = nil, nil
end

local function Update(button, entry)
    local reason = Reason(button, entry)
    if reason then
        Release(button, entry, reason)
        return reason
    end
    local alpha = LocalAlpha(button)
    if not alpha then return "blocked" end
    if not entry.last or not A.AlphaOwnership.SameAlpha(alpha, entry.last) then entry.base = alpha end
    local target = entry.base * factor
    if not A.AlphaOwnership.SameAlpha(alpha, target) then button:SetAlpha(target) end
    entry.last = target
end

local function Paint(moving, value)
    if not owner then return false end
    factor = value
    local changed = dirty
    for button, entry in pairs(entries) do
        -- Reconsider skipped icons at group boundaries, never on every
        -- animation step. A linked icon can still move during the fade.
        if not moving or not entry.reason then
            local ok, reason = pcall(Update, button, entry)
            if not ok then reason = "blocked" end
            if reason ~= entry.reason then changed = true end
            entry.reason = reason
        end
    end
    if changed and listener then pcall(listener) end
    return true
end

local function Remember(button, control)
    if entries and not entries[button] then
        entries[button] = {control = control}
        -- Other listeners can collect the same button during registration.
        -- Check its final parent at the next shared mouse sample.
        if not dirty then A.Mouseover.Invalidate() end
        dirty = true
    end
end

-- The picker can read the same path list without starting the fader.
function buttons.ControlNames()
    local specific
    if A.Client.isClassicEra then
        specific = "MiniMapTracking MinimapZoneTextButton MinimapToggleButton MinimapZoomIn MinimapZoomOut "
            .. "MinimapCluster.BorderTop MiniMapBattlefieldFrame MiniMapMailFrame"
    else
        specific = "MinimapCluster.ZoneTextButton MinimapCluster.Tracking MinimapCluster.MinimapContainer.PlayerCoords "
            .. "MinimapCluster.DielFrame AddonCompartmentFrame MinimapCluster.IndicatorFrame.MailFrame QueueStatusButton"
    end
    return "GameTimeFrame TimeManagerClockButton " .. specific
end

local function ControlPaths()
    local result = {}
    for name in buttons.ControlNames():gmatch("%S+") do
        result[name] = {resolve = A.FramePath.SavedResolver(name)}
    end
    return result
end

-- QueueStatusButton is normally a UIParent child. An Edit Mode layout
-- may already put it under the cluster, where the normal walk suffices.
local function OutsideCluster(region)
    for _ = 1, 24 do
        if not readable(region) then return false end
        if A.RegionAccess.IsReserved(region) then return region == UIParent end
        if A.MinimapVisibility.IsMap(region) then return false end
        region = region:GetParent()
    end
    return false
end

local function DiscoverControls()
    for _, slot in pairs(paths) do
        local region = slot.resolve()
        if not A.FramePath.IsManageable(region) or A.MinimapVisibility.IsMap(region) then region = nil end
        if slot.region ~= region then
            if slot.region then
                buttons.Release(slot.region)
                entries[slot.region] = nil
                A.Mouseover.Invalidate()
            end
            slot.region = region
            if region then Remember(region, true) end
        end
    end
    local queue = paths.QueueStatusButton
    external = nil
    if queue and queue.region then
        local ok, outside = pcall(OutsideCluster, queue.region)
        if ok and outside then external = queue.region end
    end
end

function buttons.Discover(layoutOnly)
    if icons and not layoutOnly then provider.Start(Remember) end
    if controls then DiscoverControls() end
end

-- Hand off the original opacity before a separate record captures its base.
function buttons.Release(button)
    local entry = entries and entries[button]
    if entry then
        pcall(function() Release(button, entry, Reason(button, entry)) end)
        entry.reason = "managed"
    end
end

local function Enable(region, key)
    if not entries then entries, inside, factor, dirty = {}, false, 0, false end
    if key == "minimapControls" then
        controls, paths = region, ControlPaths()
        DiscoverControls()
    else
        icons = region
        provider.Start(Remember)
    end
    -- Either source can be configured on either record. Prefer map timing.
    if not owner or region == _G.Minimap then owner = region end
    A.Mouseover.Invalidate()
end

local function Disable(key)
    local dropControls = key == "minimapControls"
    if dropControls then
        controls, paths, external = nil, nil, nil
    else
        provider.Stop()
        icons = nil
    end
    for button, entry in pairs(entries) do
        if (entry.control == true) == dropControls then
            buttons.Release(button)
            entries[button] = nil
        end
    end
    owner = icons or controls
    if not owner then
        listener = nil
        motion.Cancel(buttons)
        entries, inside, factor, dirty = nil, nil, nil, nil
    end
    A.Mouseover.Invalidate()
end

function buttons.HoverTarget(region)
    return rawequal(region, _G.Minimap) or (controls and (rawequal(region, _G.MinimapCluster) or region == external))
end

function buttons.Active() return entries ~= nil and next(entries) ~= nil end

-- Consume the existing focus walk. A managed map can sit between an icon
-- and a managed cluster. Both records still share only one button set.
function buttons.Sample(hit, forced)
    if not owner or not (forced or dirty or hit ~= inside) then return end
    Paint(nil, factor)
    dirty = nil
    if hit == inside then return end
    inside = hit
    local settings = Kong_Frames[owner]
    local timing = settings.Mouseover or settings.TriggerDefaults
    local target = hit and 1 or 0
    local duration = hit and timing.secondsIn or timing.secondsOut
    motion.Start(buttons, factor, target, math.abs(target - factor) * duration,
        hit and 0 or timing.secondsTillOut, nil, Paint)
end

-- A single open inspector can request a refresh until the row is hidden.
function buttons.Watch(callback)
    if owner then listener = callback end
end

-- Only expose zeros applied to a previously visible local alpha.
function buttons.Faded(region)
    local entry = entries and entries[region]
    return entry ~= nil and not entry.reason and entry.last == 0 and entry.base > 0
end

function buttons.Status(region)
    if not owner or (region ~= icons and region ~= controls) then return end
    local linked, skipped, reasons = 0, 0, {}
    for _, entry in pairs(entries) do
        if entry.reason then
            skipped = skipped + 1
            reasons[entry.reason] = (reasons[entry.reason] or 0) + 1
        else
            linked = linked + 1
        end
    end
    return linked, skipped, reasons
end

A.FrameFeatures.Register("minimapButtons", Applies, Enable, Disable)
A.FrameFeatures.Register("minimapControls", Applies, Enable, Disable)
