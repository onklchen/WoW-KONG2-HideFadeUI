-- Guard reads of UI regions and their properties.
local _, addon = ...
local IsSecret = addon.Conditions.IsSecretValue
local access = {}
addon.RegionAccess = access

local function Forbidden(object, allowTable)
    local method = object.IsForbidden
    if type(method) == "function" then return method(object) end
    if allowTable and type(object) == "table" and type(object.IsObjectType) ~= "function" then
        return false
    end
end

function access.CanRead(object, allowTable)
    if IsSecret(object) then return false end
    local kind = type(object)
    if kind ~= "table" and kind ~= "userdata" then return false end
    local ok, forbidden = pcall(Forbidden, object, allowTable)
    return ok and not IsSecret(forbidden) and forbidden == false
end

function access.IsReserved(object)
    return not IsSecret(object) and object ~= nil
        and (rawequal(object, UIParent) or rawequal(object, WorldFrame) or rawequal(object, GameTooltip))
end
