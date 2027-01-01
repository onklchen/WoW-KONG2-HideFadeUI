-- Bag Windows
do
    -- Named inventory roots and provider-specific discovery. The condition owns
    -- visibility hooks, event subscriptions and the lifetime of the observer.
    local _, addon = ...
    local secret, paused = addon.Conditions.IsSecretValue, addon.Conditions.PAUSED
    local windows = {}
    addon.BagWindows = windows
    local combined, inventory = "ContainerFrameCombinedBags", "BagnonInventory1"
    local inventoryWindows = {
        combined,
        "ElvUI_ContainerFrame",
        inventory,
    }
    windows.names = inventoryWindows
    local observer
    local fixed = #inventoryWindows
    local registry

    -- Optional addon namespaces expose plain fields. Avoid invoking metatables
    -- on partially initialized providers or examining a restricted return.
    local function Field(object, key)
        if secret(object) or type(object) ~= "table" then return nil end
        local value = rawget(object, key)
        if not secret(value) then return value end
    end

    function windows.WatchParent(name)
        return name == combined and Field(_G.Bagnon, "Overrides")
    end

    -- Called inside the condition's protected visibility read.
    function windows.Eligible(frame, name)
        if name == inventory and Field(_G.Bagnon, "Frames") then
            -- Bagnon opens this window once to prepare it before setting Ready.
            local ready = rawget(_G.Bagnon, "Ready")
            if secret(ready) then return paused end
            return ready == true
        end
        if name == combined then
            -- A parked combined bag can remain visible at a tiny scale. Individual
            -- native bags may still be in use, so exclude only this exact parent.
            local tiny = Field(Field(_G.Bagnon, "Overrides"), "Tiny")
            if tiny then
                local parent = frame:GetParent()
                if secret(parent) then return paused end
                return not rawequal(parent, tiny)
            end
        end
        return true
    end

    -- The first inventory may be constructed and shown inside Frames:Show.
    -- Once the root has its own hooks, the post-hook has no work left.
    local function InventoryShown(_, id)
        if observer and not secret(id) and id == "inventory" then
            observer.CheckBinding(_G[inventory])
        end
    end

    local function ClearViews()
        for i = #inventoryWindows, fixed + 1, -1 do inventoryWindows[i] = nil end
    end

    local function AddViews(skin, current)
        local single = "Baganator_SingleViewBackpackViewFrame" .. skin
        local category = "Baganator_CategoryViewBackpackViewFrame" .. skin
        local a, b = _G[single], _G[category]
        local exists = secret(a) or secret(b) or a ~= nil or b ~= nil
        -- Keep the current names even before construction so a bag event can
        -- recover from a missed callback. Cache only existing fallback pairs.
        if not current and not exists then return false end
        inventoryWindows[#inventoryWindows + 1] = single
        inventoryWindows[#inventoryWindows + 1] = category
        return exists
    end

    function windows.RefreshNames()
        ClearViews()
        if not registry and not Field(_G.Baganator, "API") then return end
        local current
        local skins = Field(Field(_G.Baganator, "API"), "Skins")
        local getSkin = Field(skins, "GetCurrentSkin")
        if type(getSkin) == "function" then
            local ok, skin = pcall(getSkin)
            if ok and not secret(skin) and type(skin) == "string" then
                current = skin
                if AddViews(skin, true) then return end
            end
        end
        -- Limit fallback discovery to the supplied skins. No global scan or
        -- skin lookups on ordinary visibility changes.
        for _, key in ipairs({"blizzard", "blizzard_black", "dark", "elvui", "gw2_ui", "ndui", "ellesmereui"}) do
            if key ~= current then AddViews(key) end
        end
    end

    local function Subscribe(candidate)
        if rawequal(candidate, registry) then return end
        if registry then
            pcall(registry.UnregisterCallback, registry, "FrameGroupSwapped", windows)
            registry = nil
        end
        local register = Field(candidate, "RegisterCallback")
        if type(register) ~= "function" or type(Field(candidate, "UnregisterCallback")) ~= "function" then return end
        local ok, result = pcall(register, candidate, "FrameGroupSwapped", observer.Defer, windows)
        if ok and (secret(result) or result ~= false) then registry = candidate end
    end

    function windows.Discover(source)
        observer = source
        local frames = Field(_G.Bagnon, "Frames")
        local root = _G[inventory]
        if hooksecurefunc and not secret(root) and not root and type(Field(frames, "Show")) == "function" then
            source.Attach(frames, "Show", InventoryShown)
        end
        Subscribe(Field(_G.Baganator, "CallbackRegistry"))
        windows.RefreshNames()
        return frames ~= nil
    end

    function windows.Release()
        observer = nil
        Subscribe(nil)
        ClearViews()
    end
end

-- Details
do
    -- Details! names and embed notifications. The window owner decides which
    -- parts need independent opacity and when to rebuild their links.
    local _, addon = ...
    local provider = {}
    addon.DetailsProvider = provider

    function provider.WindowID(name)
        return name:match("^DetailsBaseFrame(%d+)$")
    end

    function provider.VisitParts(id, include)
        include(_G["DetailsRowFrame" .. id])
        include(_G["Details_SwitchButtonFrame" .. id])
        include(_G["Details_WindowFrameAntiMenuOverlap" .. id])
    end

    function provider.WatchEmbed(ensureHook, changed)
        local details = _G.Details
        local embed = details and details.chat_embed
        if not embed then return end
        for _, key in ipairs({"DoEmbed", "ReleaseEmbed"}) do
            if type(embed[key]) == "function" then ensureHook(embed, key, hooksecurefunc, key, changed) end
        end
    end
end

-- Minimap
do
    -- Optional icon registry. Subscribe before taking a snapshot, so a late
    -- registration cannot fall between enumeration and subscription.
    local _, A = ...
    local secret = A.Conditions.IsSecretValue
    local provider = {}
    A.MinimapProvider = provider
    local event = "LibDBIcon_IconCreated"
    local library, receive

    local function Created(_, button, name)
        if not receive or secret(button) or type(button) ~= "table" then return end
        if secret(name) or type(name) ~= "string" then name = nil end
        receive(button, nil, name)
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
                if ok then Created(nil, button, name) end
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
end
