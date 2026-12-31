-- Only player inventory windows count. Bag buttons and bank windows can
-- remain visible independently of the containers they control.
local _, addon = ...
local C, readable = addon.Conditions, addon.RegionAccess.CanRead
local secret, paused = C.IsSecretValue, C.PAUSED
local readers = {}
local hooks = setmetatable({}, {__mode = "k"})
local source = {eventOnly = true, handlesSecretEventArguments = true}
local events = {"PLAYER_ENTERING_WORLD", "ADDON_LOADED", "BAG_OPEN", "BAG_CLOSED"}
local windows = addon.BagWindows
local inventoryWindows = windows.names

local function Open(frame, name, last)
    local visible = frame:IsVisible()
    if secret(visible) then return paused end
    if not visible then return false end
    if name then return windows.Eligible(frame, name) end
    local id = frame:GetID()
    if secret(id) or type(id) ~= "number" then return paused end
    return id >= 0 and id <= last
end

local function Refresh()
    if not next(readers) then return end
    local state = source:Read()
    for node in pairs(readers) do node:SetValue(state) end
end

-- Permanent hooks share weak keys. Reserve before registration to prevent
-- duplicate hooks on reentry. Only an error or explicit failure allows retry.
local function Attach(object, key, callback)
    local bound = hooks[object]
    if not bound then bound = {}; hooks[object] = bound end
    if bound[key] then return end
    bound[key] = true
    local ok, result
    if callback then
        ok, result = pcall(hooksecurefunc, object, key, callback)
    else
        ok, result = pcall(object.HookScript, object, key, Refresh)
    end
    if not ok or (not secret(result) and result == false) then bound[key] = nil end
end

source.Attach = Attach

local function Inspect(frame, name, last)
    if not readable(frame) then return paused end
    Attach(frame, "OnShow")
    Attach(frame, "OnHide")
    if windows.WatchParent(name) and hooksecurefunc then
        -- Switching between two visible parents need not fire OnShow/OnHide.
        Attach(frame, "SetParent", Refresh)
    end
    local ok, visible = pcall(Open, frame, name, last)
    if not ok or secret(visible) then return paused end
    return visible
end

function source.CheckBinding(frame)
    local frame = _G[inventory]
    if secret(frame) then return Refresh() end
    local bound = hooks[frame]
    if not bound or not bound.OnShow or not bound.OnHide then Refresh() end
end

local function Recheck()
    if not next(readers) then return end
    windows.RefreshNames()
    Refresh()
end

-- FrameGroupSwapped precedes window creation. Share one next-frame sample
-- with world entry and catch a new view that has already opened.
local function Defer()
    if next(readers) and not C:Schedule(source, 0, Recheck, true) then Recheck() end
end

source.Defer = Defer

function source:Read()
    local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS
    if type(last) ~= "number" or type(NUM_CONTAINER_FRAMES) ~= "number" then return paused end
    local found, unknown, shown = false, false, false
    -- Continue after a hit so closing one bag cannot lose a second window.
    for i = 1, #inventoryWindows + NUM_CONTAINER_FRAMES do
        local name = inventoryWindows[i]
        local frame = _G[name or ("ContainerFrame" .. (i - #inventoryWindows))]
        if secret(frame) then unknown = true
        elseif frame then
            found = true
            local state = Inspect(frame, name, last)
            if state == paused then unknown = true elseif state then shown = true end
        end
    end
    if shown then return true end
    if unknown or not found then return paused end
    return false
end

-- Bag events also catch reassigned IDs and late/replaced frames. Window
-- hooks supply the final state regardless of Blizzard's event ordering.
function source:OnEvent(event)
    if event == "ADDON_LOADED" or event == "PLAYER_ENTERING_WORLD" then
        local recheck = windows.Discover(source)
        if recheck and event == "PLAYER_ENTERING_WORLD" then Defer() end
    end
    Refresh()
end

C:RegisterParameter("Bags Open", {
    type = "Truth", category = "Misc", eventOnly = true,
    OnActivate = function(self)
        if not next(readers) then
            for _, event in ipairs(events) do C:RegisterEvent(event, source) end
            windows.Discover(source)
        end
        readers[self] = true
    end,
    OnDeactivate = function(self)
        readers[self] = nil
        if not next(readers) then
            for _, event in ipairs(events) do C:UnregisterEvent(event, source) end
            C:CancelScheduled(source)
            windows.Release()
        end
    end,
    Call = function() return source:Read() end,
})
