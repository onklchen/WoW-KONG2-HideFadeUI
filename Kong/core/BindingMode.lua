-- Track quick keybinding mode and reconcile affected action bars.
local _, addon = ...
local mode = {}
addon.BindingMode = mode
local CanRead = addon.RegionAccess.CanRead

local parentOf, reconcile, boundFrame
local active = false
local affected, checked
local barNames = {}
for name in ([[
    MainMenuBar MainActionBar BonusActionBarFrame OverrideActionBar PetActionBarFrame PetActionBar
    StanceBarFrame StanceBar ShapeshiftBarFrame PossessBarFrame ExtraActionBarFrame ExtraAbilityContainer
    MultiBarBottomLeft MultiBarBottomRight MultiBarRight MultiBarLeft MultiBar5 MultiBar6 MultiBar7
]]):gmatch("%S+") do
    barNames[name] = true
end

local function RegionName(region)
    return region:GetName()
end

local function IsActionBarPart(region)
    while CanRead(region) and region ~= UIParent do
        local ok, name = pcall(RegionName, region)
        if ok and not addon.Conditions.IsSecretValue(name) and type(name) == "string" and rawequal(_G[name], region)
            and (barNames[name] or name:match("^ActionButton%d+$") or name:match("^MultiBar%w+Button%d+$")
                or name:match("^PetActionButton%d+$") or name:match("^StanceButton%d+$")
                or name:match("^ShapeshiftButton%d+$") or name:match("^ExtraActionButton%d+$")) then
            return true
        end
        region = parentOf(region)
    end
    return false
end

function mode.Configure(inspectParent, apply)
    parentOf, reconcile = inspectParent, apply
end

function mode.Reveals(region)
    if not active then return false end
    if checked[region] == nil then checked[region] = IsActionBarPart(region) end
    if checked[region] then affected[region] = true end
    return checked[region]
end

function mode.WasAffected(region)
    if active then return mode.Reveals(region) end
    return affected and affected[region]
end

local function SetActive(value)
    if active == value then return end
    active = value
    if value then
        affected = setmetatable({}, {__mode = "k"})
        checked = setmetatable({}, {__mode = "k"})
    end
    reconcile()
    if not value then affected, checked = nil, nil end
end

function mode.Attach()
    if boundFrame then return end
    local frame = QuickKeybindFrame
    if not CanRead(frame) or not frame.HookScript then return end
    boundFrame = frame
    frame:HookScript("OnShow", function() SetActive(true) end)
    frame:HookScript("OnHide", function() SetActive(false) end)
    local shown = frame:IsShown()
    if not addon.Conditions.IsSecretValue(shown) then SetActive(shown == true) end
end
