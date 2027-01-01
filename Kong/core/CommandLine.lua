-- Dispatch slash commands and manage profile selection and resets.
local pairs, print, table = pairs, print, table
local _, A = ...
local ColorChatText = A.ColorChatText
local Display = A.ProfileData.Display
local TITLE = ColorChatText("Kong", "title")
local PROFILE_HELP = ColorChatText("/kong profile")


local CANNOT_DELETE_CURRENT_PROFILE = "Cannot delete the current profile. Use " .. ColorChatText("/kong profile reset") .. " to reset it."
local PROFILE_ALREADY_LOADED = "Profile %q is already the current profile."
local PROFILE_DELETED = "Profile %q deleted."
local HELP_PROFILE_COMMANDS = TITLE .. " profile commands ( " .. PROFILE_HELP .. " ):"
local HELP_PROFILE_LOAD = ColorChatText("load <name>") .. ": loads the specified profile."
local HELP_PROFILE_CREATE = ColorChatText("create <name>") .. ": creates a new profile with the given name."
local HELP_PROFILE_DELETE = ColorChatText("delete <name>") .. ": deletes the specified profile."
local HELP_PROFILE_LIST = ColorChatText("list") .. ": lists all available profiles."
local HELP_PROFILE_CURRENT = ColorChatText("current") .. ": prints the current profile name."
local HELP_PROFILE_RESET = ColorChatText("reset") .. ": resets the current profile."
local HELP_PROFILE_DEFAULT = ColorChatText("default") .. ": switches to the shared Default profile used by new characters."
local HELP_PROFILE_COPY = ColorChatText("copy <name>") .. ": copies the current profile to a new, independent character profile."
local ENABLED = "Enabled."
local ALREADY_ENABLED = "Already enabled."
local DISABLED = "Disabled."
local ALREADY_DISABLED = "Already disabled."
local NO_KONG_CONFIG = "Kong Config is either disabled or not installed. Defaulting to command-line interface..."
local HELP_COMMANDS = TITLE .. " commands ( " .. ColorChatText("/kong") .. " ):"
local HELP_TOGGLE = ColorChatText("enable / disable / toggle") .. ": enables or disables fading of the user interface."
local HELP_PROFILE = ColorChatText("profile") .. ": manages saved Kong configurations and allows for configuration sharing between characters."
local PROFILE_LOADED = "Profile %q loaded."
local NOW_USING_PROFILE = "Now using profile %q."
local INVALID_COMMAND = " command unknown (Type " .. ColorChatText("/kong help") .. " for help)."
local UNKNOWN_OPTION = "Unknown option: %q (Type " .. ColorChatText("/kong %s") .. " for help)."
local PROFILE_NAME_REQUIRED = "Profile name required."
local NO_SUCH_PROFILE = "Profile %q does not exist. Use " .. ColorChatText("/kong profile list") .. " to see a list of available profiles."


local function CreateProfile(input, copy)
    local label, problem = A.ProfileData.ValidateProfileName(input)
    if not label then Kong_Error("%s", problem); return end
    local name = A.ProfileData.Key(label)
    if copy then
        if not A.ProfileData.IsCurrent(Kong_Settings.profile) then Kong_Warning(A.ProfileData.blocked); return end
        local ok, reason = A.CloneCurrentProfile(name, label)
        if not ok then Kong_Error("%s", reason); return false, reason end
        A.Info("Copied profile and switched to %q.", Display(name))
        return
    end
    local ok, reason = Kong_Unload()
    if not ok then Kong_Error("%s", reason); return false, reason end
    A.ProfileData.Store(name, label)
    Kong_Settings.profile = name
    A.LoadSettings()
    A.Info(NOW_USING_PROFILE, Display(name))
end

local function ExistingProfile(name)
    if type(name) ~= "string" then Kong_Error(PROFILE_NAME_REQUIRED); return end
    local trimmed = name:match("^%s*(.-)%s*$")
    -- A saved key may predate the current naming rules.
    name = A.ProfileData.ResolveName(name) or A.ProfileData.ResolveName(trimmed)
    if not name then
        if trimmed == "" then Kong_Error(PROFILE_NAME_REQUIRED)
        else Kong_Error(NO_SUCH_PROFILE, trimmed) end
        return
    end
    return name
end

local function SwitchProfile(name, shared)
    if shared then
        if name then
            Kong_Error("The shared Default profile is fixed. Use /kong profile default without a name.")
            return
        end
        name = A.DEFAULT_PROFILE
    else
        name = ExistingProfile(name)
        if not name then return end
    end
    if Kong_Initialized and name == Kong_Settings.profile then
        if shared then A.Info("Already using the shared Default profile.")
        else Kong_Error(PROFILE_ALREADY_LOADED, Display(name)) end
        return
    end
    -- Finish any first import before unloading the active profile.
    if not A.ProfileData.Open(name) then return end
    local ok, reason = Kong_Unload()
    if not ok then Kong_Error("%s", reason); return false, reason end
    Kong_Settings.profile = name
    A.LoadSettings()
    A.Info(PROFILE_LOADED, Display(name))
end

local function DeleteProfile(name)
    name = ExistingProfile(name)
    if not name then return end
    if not A.ProfileData.CanDelete(name) then Kong_Warning(A.ProfileData.blocked); return end
    if name == A.DEFAULT_PROFILE then
        Kong_Error("The shared Default profile cannot be deleted. Use /kong profile reset to clear it while it is active.")
        return
    end
    if ( name == Kong_Settings.profile ) then Kong_Error(CANNOT_DELETE_CURRENT_PROFILE) return end
    local label = Display(name)
    Kong_Profiles[name] = nil
    A.TrackSidebar(name)
    A.Info(PROFILE_DELETED, label)
end

-- Validation errors return no values. Propagate false and the reason on teardown failure.
function A.ProfileCommandHandler(command, name)
    if command == nil then
        print(HELP_PROFILE_COMMANDS)
        print(HELP_PROFILE_LOAD)
        print(HELP_PROFILE_CREATE)
        print(HELP_PROFILE_DELETE)
        print(HELP_PROFILE_LIST)
        print(HELP_PROFILE_CURRENT)
        print(HELP_PROFILE_RESET)
        print(HELP_PROFILE_DEFAULT)
        print(HELP_PROFILE_COPY)
    elseif command == "create" or command == "copy" then
        return CreateProfile(name, command == "copy")
    elseif command == "load" or command == "default" then
        return SwitchProfile(name, command == "default")
    elseif command == "delete" then
        DeleteProfile(name)
    elseif ( command == "list" ) then
        local names = {}
        for name, profile in pairs(Kong_Profiles) do
            if type(name) == "string" and type(profile) == "table" then table.insert(names, Display(name)) end
        end
        table.sort(names)
        for _, name in ipairs(names) do
            A.Info("%s", name)
        end
        A.Info(#names .. " profile(s)")

    elseif ( command == "reset" ) then
        A.ResetCommandHandler()

    elseif ( command == "current" ) then
        A.Info("Current profile is: %s", Display(Kong_Settings.profile))

    else
        Kong_Error(UNKNOWN_OPTION, command, "profile")
    end
end


function A.ResetCommandHandler()
    if not A.ProfileData.IsCurrent(Kong_Settings.profile) then Kong_Warning(A.ProfileData.blocked); return end
    local key = Kong_Settings.profile
    StaticPopup_Show("KONG_RESET", Display(key), nil, key)
end


function Kong_EnableCommandHandler()
    if not A.ProfileData.IsCurrent(Kong_Settings.profile) then Kong_Warning(A.ProfileData.blocked); return end
    if not Kong_Settings.enabled then
        A.Enable()
        A.Info(ENABLED)
    else
        Kong_Error(ALREADY_ENABLED)
    end
end


function Kong_DisableCommandHandler()
    if not A.ProfileData.IsCurrent(Kong_Settings.profile) then Kong_Warning(A.ProfileData.blocked); return end
    if Kong_Settings.enabled then
        A.Disable()
        A.Info(DISABLED)
    else
        Kong_Error(ALREADY_DISABLED)
    end
end


function Kong_ToggleCommandHandler()
    if Kong_Settings.enabled then
        Kong_DisableCommandHandler()
    else
        Kong_EnableCommandHandler()
    end
end


function A.CommandHandler(args)
    local text = args or ""
    local words = {}
    for word in text:gmatch("%S+") do words[#words + 1] = word end
    local args = words
    local command = args[1] and args[1]:lower()
    if args[2] then args[2] = args[2]:lower() end

    if ( command == nil or command == "" ) then
        if ( (C_AddOns and C_AddOns.LoadAddOn or LoadAddOn)("KongConfig") ) then
            KongConfig_Show()
        else
            Kong_Warning(NO_KONG_CONFIG)
            print(HELP_COMMANDS)
            print(HELP_TOGGLE)
            print(HELP_PROFILE)
        end
    elseif A.IsConfigPreviewActive() then
        Kong_Error("The config screen must be closed to issue /kong commands.")
    elseif ( command == "enable" ) then
        Kong_EnableCommandHandler()
    elseif ( command == "disable" ) then
        Kong_DisableCommandHandler()
    elseif ( command == "toggle" ) then
        Kong_ToggleCommandHandler()
    elseif ( command == "profile" ) then
        -- Consume one separator so the validator sees any leading control characters in the name.
        local name = text:match("^%s*%S+%s+%S+%s(.*)$")
        if name == "" or (args[2] == "default" and #args == 2) then name = nil end
        A.ProfileCommandHandler(args[2], name)
    elseif ( command == "reset" ) then
        A.ResetCommandHandler()
    elseif ( command == "help" ) then
        print(HELP_COMMANDS)
        print(HELP_TOGGLE)
        print(HELP_PROFILE)
    else
        Kong_Error('"' .. command .. '"' .. INVALID_COMMAND)
    end
end


SLASH_KONG1 = "/kong"
SlashCmdList["KONG"] = A.CommandHandler
