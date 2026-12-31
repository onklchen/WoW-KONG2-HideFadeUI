-- Optional icon registry. Subscribe before taking a snapshot, so a late
-- registration cannot fall between enumeration and subscription.
local _, A = ...
local secret = A.Conditions.IsSecretValue
local provider = {}
A.MinimapProvider = provider
local event = "LibDBIcon_IconCreated"
local library, receive

local function Created(_, button)
    if receive and not secret(button) and type(button) == "table" then receive(button) end
end

local function Connect()
    local lib = LibStub("LibDBIcon-1.0", true)
    if secret(lib) or type(lib) ~= "table" or type(lib.GetButtonList) ~= "function"
        or type(lib.GetMinimapButton) ~= "function" or type(lib.RegisterCallback) ~= "function"
        or type(lib.UnregisterCallback) ~= "function" then return end
    local result = lib.RegisterCallback(provider, event, Created)
    if not secret(result) and result == false then return end
    library = lib
    local names = lib:GetButtonList()
    if secret(names) or type(names) ~= "table" then return end
    for _, name in ipairs(names) do
        if not secret(name) and type(name) == "string" then
            local ok, button = pcall(lib.GetMinimapButton, lib, name)
            if ok then Created(nil, button) end
        end
    end
end

function provider.Start(callback)
    if library or secret(LibStub) or not LibStub then return end
    receive = callback
    pcall(Connect)
end

function provider.Stop()
    receive = nil
    if library then pcall(library.UnregisterCallback, provider, event) end
    library = nil
end

-- Some icons use native alpha animations that bypass SetAlpha.
function provider.OwnFade(button)
    local flag = button.showOnMouseover
    return secret(flag) or flag == true
end
