-- Share window discovery between chat rules and optional frame links.
local _, A = ...
local readable, secret = A.RegionAccess.CanRead, A.Conditions.IsSecretValue
local chat = {}
A.ChatWindows = chat

function chat.Visit(visit)
    local native = type(FCF_IterateActiveChatWindows) == "function" and pcall(FCF_IterateActiveChatWindows, visit)
    if not native then
        for i = 1, NUM_CHAT_WINDOWS or 10 do
            local window = _G["ChatFrame" .. i]
            if readable(window) then visit(window, i) end
        end
    end
    -- Temporary whispers can have indices beyond the permanent window limit.
    if type(CHAT_FRAMES) == "table" then
        for _, name in ipairs(CHAT_FRAMES) do
            if not secret(name) and type(name) == "string" then
                local window = _G[name]
                if readable(window) and (not native or (not secret(window.isTemporary) and window.isTemporary)) then
                    visit(window)
                end
            end
        end
    end
end

function chat.Input(window, name)
    local box = window.editBox
    if readable(box) then return box end
    if not secret(name) and type(name) == "string" then
        box = _G[name .. "EditBox"]
        if readable(box) then return box end
    end
end

local watching, installed
local function Changed()
    if not watching then return end
    if chat.observe then chat.observe() end
    if chat.relink then chat.relink() end
end

function chat.Watch()
    watching = chat.observe or chat.relink
    if not watching then
        if chat.events then chat.events:UnregisterAllEvents() end
        return
    end
    if not chat.events then
        chat.events = CreateFrame("Frame")
        chat.events:SetScript("OnEvent", Changed)
    end
    pcall(chat.events.RegisterEvent, chat.events, "PLAYER_ENTERING_WORLD")
    local ok, result = pcall(chat.events.RegisterEvent, chat.events, "UPDATE_CHAT_WINDOWS")
    if not ok or result == false then pcall(chat.events.RegisterEvent, chat.events, "UPDATE_FLOATING_CHAT_WINDOWS") end
    if type(hooksecurefunc) == "function" then
        installed = installed or {}
        for _, name in ipairs({"FCF_OpenTemporaryWindow", "FCF_OpenNewWindow", "FCF_Close",
                                "FCF_DockFrame", "FCF_UnDockFrame"}) do
            if not installed[name] and type(_G[name]) == "function" then
                local success, done = pcall(hooksecurefunc, name, Changed)
                if success and done ~= false then installed[name] = true end
            end
        end
    end
end
