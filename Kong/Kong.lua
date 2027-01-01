-- Bootstrap, profile lifecycle and dispatch of game events.
local _, A = ...
local Motion = A.FadeController
local ProfileData = A.ProfileData
local RegionAccess = A.RegionAccess
local GroupRuntime = A.GroupRuntime
local SecretAlpha = A.SecretAlpha
local BindingMode = A.BindingMode
local Relations = A.FrameRelationships
local Conditions = A.Conditions
local Registry = A.FrameRegistry
local Runtime = A.FrameRuntime
local VERSION = A.ProfileData.VERSION
local unloading, cleanupFailed

BINDING_HEADER_KONG = "Kong"
BINDING_NAME_KONG_ENABLE = "Enable UI Fading"
BINDING_NAME_KONG_DISABLE = "Disable UI Fading"
BINDING_NAME_KONG_TOGGLE = "Toggle UI Fading On/Off"
BINDING_NAME_KONG_CONFIG = "Open Config GUI"
-- Shared standard profile. This is an addon-wide convention, never a personal
-- or client-specific profile name. New characters use it until they select or
-- create an independent profile.
local DEFAULT_PROFILE = "default"
A.DEFAULT_PROFILE = DEFAULT_PROFILE

Kong_Frames = {}
Kong_Profiles = {}

local chatColors = {accent = "|cFF33FF99", title = "|cFFBBBBFF", warning = "|cFFFF9922", error = "|cFFFF2222"}
local function ColorChatText(text, tone)
    return chatColors[tone or "accent"] .. text .. "|r"
end
A.ColorChatText = ColorChatText

local PROFILE_RESET = "Current profile %q has been reset."
local WELCOME = "New character detected. Type " .. ColorChatText("/Kong") .. " to configure."

-- KongConfig may stay unloaded across sessions. Resolve copy chains against
-- the original sidebar keys before a later reset or deletion reuses a key.
function A.TrackSidebar(target, source)
    if Kong_SidebarChanges == nil then Kong_SidebarChanges = {} end
    local changes = Kong_SidebarChanges
    if type(changes) ~= "table" then return end
    local origin = source and changes[source]
    if origin == nil then origin = source or false end
    changes[target] = origin
end

---@param expectedKey? string
---@return boolean ok
---@return string|nil reason
function A.ResetProfile(expectedKey)
    if not ProfileData.IsCurrent(Kong_Settings.profile) then return false, ProfileData.blocked end
    local key = Kong_Settings.profile
    if expectedKey and expectedKey ~= key then
        return false, "The active profile changed. Open the reset confirmation again."
    end
    local ok, reason = Kong_Unload()
    if not ok then return false, reason end
    Kong_Profiles[key] = ProfileData.ResetRecord(key)
    A.TrackSidebar(key)
    A.LoadSettings()
    return true
end

StaticPopupDialogs["KONG_RESET"] = {
    text = "Are you sure you want to delete all settings from the Kong profile \"%s\"?",
    button1 = "Reset",
    button2 = CANCEL,
    OnAccept = function(_, key)
        local ok, reason = A.ResetProfile(key)
        if ok then A.Info(PROFILE_RESET, ProfileData.Display(key or Kong_Settings.profile))
        else Kong_Error("%s", reason) end
    end,
    showAlert = 1,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
}

function Kong_Error(str, ...)
    print(ColorChatText("Kong Error:", "error") .. " " .. string.format(str, ...))
end

function Kong_Warning(str, ...)
    print(ColorChatText("Kong Warning:", "warning") .. " " .. string.format(str, ...))
end

function A.Info(str, ...)
    print(ColorChatText("Kong:") .. " " .. string.format(str, ...))
end

function A.Enable()
    if not ProfileData.IsCurrent(Kong_Settings.profile) then return end
    if Kong_Settings.enabled then return end
    Kong_Settings.enabled = true
    Conditions.InvalidatePrimaryPower()
    A.LoadFrames()
    -- Bind the whole set before resolving links. A following child must never
    -- write its own idle alpha while its parent still appears inactive.
    for region, settings in pairs(Kong_Frames) do Runtime.BindOutput(region, settings) end
    Runtime.SyncRelationships(nil, true)
    for region in pairs(Kong_Frames) do
        A.RefreshManagement(region)
    end
    A.FrameFeatures.Sync()
    A.Mouseover.Invalidate()
end

function A.Disable()
    if not Kong_Settings.enabled then return end
    Kong_Settings.enabled = false
    Runtime.SyncRelationships()
    for region in pairs(Kong_Frames) do
        A.RefreshManagement(region)
    end
    Motion.ReleaseUnused()
    A.Mouseover.ResetFocus()
    A.Mouseover.Invalidate()
end

-- Create an independent character-specific copy of the currently loaded profile.
-- Unload first so all active frame settings are serialized into the profile.
---@param newName string
---@param displayName? string
---@return boolean ok
---@return string|nil reason
function A.CloneCurrentProfile(newName, displayName)
    if not ProfileData.IsCurrent(Kong_Settings.profile) then return false, ProfileData.blocked end
    local oldName = Kong_Settings.profile
    local ok, reason = Kong_Unload()
    if not ok then return false, reason end
    ProfileData.Store(newName, displayName, oldName)
    Kong_Settings.profile = newName
    A.LoadSettings()
    return true
end

local function EnsureDefaultProfile()
    -- Use a shared Default profile for characters without a valid selection.
    if type(Kong_Profiles) ~= "table" then
        local fallback = ProfileData.New()
        fallback._legacyBackup = {Kong_Profiles = Kong_Profiles}
        Kong_Profiles = {[DEFAULT_PROFILE] = fallback}
        Kong_Warning("Invalid profile list; the original value was kept in the Default profile backup.")
    end
    -- Keep both records if an account already contains both spellings.
    if Kong_Profiles[DEFAULT_PROFILE] == nil and type(Kong_Profiles.Default) == "table" then
        Kong_Profiles[DEFAULT_PROFILE], Kong_Profiles.Default = Kong_Profiles.Default, nil
        A.TrackSidebar(DEFAULT_PROFILE, "Default")
        A.TrackSidebar("Default")
    end
    if type(Kong_Profiles[DEFAULT_PROFILE]) ~= "table" then
        local damaged = Kong_Profiles[DEFAULT_PROFILE]
        local fallback = ProfileData.New()
        if damaged ~= nil then
            fallback._legacyBackup = {profile = damaged}
            Kong_Warning("Invalid Default profile; the original value was kept in its backup.")
        end
        Kong_Profiles[DEFAULT_PROFILE] = fallback
    end
end

local cleanedImports
local function CleanImports(selected)
    if cleanedImports then return end
    cleanedImports = true
    for key in pairs(Kong_Profiles) do ProfileData.PruneHistory(key) end
    for key in pairs(Kong_Profiles) do
        if key ~= selected and ProfileData.EmptyImport(key) then
            Kong_Profiles[key] = nil
            A.TrackSidebar(key)
        end
    end
end

local function OpenSelectedProfile()
    if type(Kong_Settings) ~= "table" then Kong_Settings = {} end
    local requested = rawget(Kong_Settings, "profile")
    local selected = ProfileData.Selection(requested)
    if type(Kong_Profiles[selected]) ~= "table" or ProfileData.EmptyImport(selected) then
        if requested ~= nil then Kong_Warning("The selected profile is empty or missing. Using Default.") end
        selected = DEFAULT_PROFILE
    end
    -- Never inherit frame data or switches from a previously loaded profile.
    setmetatable(Kong_Settings, nil)
    local profile = ProfileData.Open(selected)
    if not profile then return end
    Kong_Settings.profile = selected
    -- Do not remove even an empty selected import until the fallback opened.
    CleanImports(selected)
    if Kong_Settings.enabled == nil then
        Kong_Settings.enabled = true
    elseif type(Kong_Settings.enabled) ~= "boolean" then
        Kong_Settings.enabled = false
        Kong_Warning("Invalid global switch. Kong is disabled. Use /kong enable to resume.")
    end
    return profile
end

local function LoadVisibilityDefaults(profile)
    for key in pairs(Runtime.Defaults) do Runtime.Defaults[key] = nil end
    for key, factory in pairs(Runtime.FactoryDefaults) do
        Runtime.Defaults[key] = ProfileData.VisibilityDefault(profile, key, factory)
    end
end

local function WarnMultipleSecrets(profile)
    local validRecords = {}
    for _, record in ipairs(profile.Frames) do
        if type(record) == "table" then
            local issue = Registry.PendingIssue(record)
            if not issue or issue.kind ~= "settings" then validRecords[#validRecords + 1] = record end
        end
    end
    local multiSecretFrames = SecretAlpha.CountMultipleInProfile(validRecords)
    if multiSecretFrames > 0 then
        Kong_Warning("%d frame(s) contain multiple applicable Secret Conditions; only the first applicable one is applied per frame.", multiSecretFrames)
    end
end

function A.LoadSettings()
    if Kong_Initialized or unloading or cleanupFailed then return end
    EnsureDefaultProfile()
    local profile = OpenSelectedProfile()
    if not profile then return end

    -- Bind only a prepared profile. The registry needs defaults and groups
    -- before activation, and its pending issues determine which records to inspect.
    ProfileData.Prepare(profile, Kong_Warning)
    LoadVisibilityDefaults(profile)
    setmetatable(Kong_Settings, {__index = profile})
    profile.version = VERSION
    local invalidGroups = GroupRuntime.Load(profile.Groups, profile.MouseoverGroupAreas, profile.GroupVisibility)
    if invalidGroups > 0 then
        Kong_Warning("%d invalid mouseover group(s) were kept in the profile and skipped.", invalidGroups)
    end
    A.Mouseover.Invalidate()

    Registry.LoadProfile(profile)

    if Kong_Settings.enabled then
        WarnMultipleSecrets(profile)
    else
        Kong_Warning("Kong is currently disabled. Use %s to enable it.", ColorChatText("/kong toggle"))
    end
    -- An original profile import can resolve spells without activating a rule.
    A.SpellRange.ReleaseUnused()
    Kong_Initialized = true
end

-- Legacy stack traces, chat escapes and arbitrary Lua errors are untrusted.
local function Short(value, limit)
    if Conditions.IsSecretValue(value) or type(value) ~= "string" or value == "" then return "operation failed" end
    if #value > limit then
        -- Reserve the suffix and avoid cutting a UTF-8 code point.
        limit = limit - 3
        while limit > 0 and value:byte(limit + 1) >= 128 and value:byte(limit + 1) < 192 do
            limit = limit - 1
        end
        value = value:sub(1, limit) .. "..."
    end
    return (value:gsub("[%c|]", " "))
end

local function Problem(phase, detail, settings)
    local path = not Conditions.IsSecretValue(settings) and type(settings) == "table" and rawget(settings, "index")
    if not Conditions.IsSecretValue(path) and type(path) == "string" then
        phase = phase .. " [" .. Short(path, 96) .. "]"
    end
    return phase .. ": " .. Short(detail, 160)
end

local function ReportPreviousSession()
    if type(Kong_Settings) ~= "table" then return end
    local previous = rawget(Kong_Settings, "error")
    if not Conditions.IsSecretValue(previous) and previous == nil then return end
    Kong_Warning("Previous session: %s", Short(previous, 720))
    rawset(Kong_Settings, "error", nil)
end

local reloadHint = ". Reload the UI before switching profiles."

---@param loggingOut? boolean # Continue teardown after snapshot errors only at logout.
---@return boolean ok
---@return string|nil reason
function Kong_Unload(loggingOut)
    if unloading or Runtime.IsApplying() then return false, "Frame change in progress" end
    if cleanupFailed then return false, loggingOut and cleanupFailed or cleanupFailed .. reloadHint end
    unloading = true
    local problem
    local function Attempt(phase, fn, ...)
        local called, ok, reason = pcall(fn, ...)
        if not called or ok == false then
            if not problem then
                local settings = select(2, ...)
                if called then problem = Problem(phase, reason, settings)
                else problem = Problem(phase, ok, settings) end
            end
        end
    end

    -- Public trigger edits and legacy callers can bypass the editor transaction.
    -- Capture all live state before *any* cleanup, even WindowParts.Reset.
    for region, settings in pairs(Kong_Frames) do
        Attempt("Frame snapshot", Runtime.Checkpoint, region, settings)
    end
    if problem and not loggingOut then
        unloading = nil
        return false, problem
    end

    Attempt("Frame features", A.FrameFeatures.Reset)
    Attempt("Window parts", A.WindowParts.Reset)
    for region, settings in pairs(Kong_Frames) do
        Attempt("Frame cleanup", Runtime.Unload, region, settings)
        Attempt("Frame detach", Runtime.Detach, region, settings)
    end
    Attempt("Group cleanup", GroupRuntime.Unload)
    Attempt("Relationships", Relations.Reset)
    Attempt("Motion cleanup", Motion.ReleaseUnused)
    Attempt("Runtime reset", Runtime.Reset)
    Attempt("Registry reset", Registry.Reset)
    Attempt("Mouseover reset", A.Mouseover.Reset)
    Kong_Initialized, unloading = false, nil
    if problem then
        -- Never load a second profile on top of partially detached observers.
        cleanupFailed = problem
        return false, loggingOut and problem or problem .. reloadHint
    end
    return true
end

local function Logout()
    local called, ok, reason = pcall(Kong_Unload, true)
    -- Always attempt exchange, even after an unexpected teardown exception.
    local exported, failures = pcall(ProfileData.SaveAll)
    if type(Kong_Settings) ~= "table" then Kong_Settings = {} end
    if called and ok and exported and not failures then return end

    local active = rawget(Kong_Settings, "profile")
    local messages = {}
    local function Add(key, message)
        messages[#messages + 1] = "[" .. Short(key, 48) .. "] " .. message
    end
    if not called then Add(active, Problem("Unload", ok))
    elseif not ok then Add(active, Short(reason, 285)) end
    if not exported then Add(active, Problem("Export", failures))
    elseif failures then
        for _, failure in ipairs(failures) do
            Add(failure.profile, "Export failed, native data kept: " .. Short(failure.detail, 64))
        end
        if failures.count > #failures then
            messages[#messages + 1] = "Other failed exports: " .. (failures.count - #failures)
        end
    end
    rawset(Kong_Settings, "error", Short(table.concat(messages, " / "), 720))
end

local function AddonLoaded(name)
    BindingMode.Attach()
    if Kong_Initialized and next(Kong_Frames) then
        A.FrameFeatures.Discover(true)
        -- A late addon can replace a target or reparent its surface while
        -- the selected owner stays the same and no layout event fires.
        A.NativeVisibility.RefreshAll()
    end
    A.FrameFeatures.DiscoverMembers()
    if A.WindowParts.Active() then A.WindowParts.Queue() end
    if name == "Kong" and not Kong_Settings then
        A.Info(WELCOME)
    end
end

local function EnterCombat()
    if not Kong_Settings or not Kong_Settings.enabled then return end
    for region in pairs(Kong_Frames) do
        if A.Visibility.IsUnsafeRegion(region) then
            Motion.Cancel(region)
            SecretAlpha.Suspend(region)
        end
    end
end

-- Route lifecycle events to the owners of live frames. Cursor changes invalidate
-- focus alone, while layout changes can also invalidate frame relationships.
function A.OnEvent(self, event, arg1, ...)
    if event == "ADDON_LOADED" then
        AddonLoaded(arg1)
    elseif event == "PLAYER_REGEN_DISABLED" then
        EnterCombat()
    elseif event == "PLAYER_REGEN_ENABLED" then
        -- Retry parts and paths before rebuilding relationships so visibility sees the new bindings.
        A.WindowParts.Retry()
        Registry.RetryRestrictedPaths()
        Runtime.SyncRelationships(nil, true)
        A.Visibility.RetryAfterCombat()
    elseif event == "PLAYER_LOGIN" then
        A.loadingWorld = true
        ReportPreviousSession()
        A.LoadSettings()
        BindingMode.Attach()
    elseif event == "DISPLAY_SIZE_CHANGED" or event == "UI_SCALE_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
        if event == "PLAYER_ENTERING_WORLD" then
            A.loadingWorld = nil
            A.FrameFeatures.DiscoverMembers(true)
            Registry.RetryRestrictedPaths()
            Runtime.ScheduleRelationshipRefresh(true)
            A.WindowParts.Queue()
        end
        A.Mouseover.InvalidateLayout()
    elseif event == "GROUP_ROSTER_UPDATE" or event == "EDIT_MODE_LAYOUTS_UPDATED" then
        A.Mouseover.InvalidateLayout()
        Runtime.ScheduleRelationshipRefresh()
        if event == "EDIT_MODE_LAYOUTS_UPDATED" then
            A.FrameFeatures.DiscoverMembers(true)
            A.WindowParts.Queue()
        end
    elseif event == "UNIT_PET" and not Conditions.IsSecretValue(arg1) and arg1 == "player" then
        A.Mouseover.InvalidateLayout()
        Runtime.ScheduleRelationshipRefresh(true)
    elseif event == "ENCOUNTER_END" then
        Registry.RetryRestrictedPaths()
    elseif event == "CURSOR_CHANGED" or event == "GAME_PAD_ACTIVE_CHANGED" then
        A.Mouseover.InvalidateFocus()
        if event == "GAME_PAD_ACTIVE_CHANGED" then Runtime.ScheduleRelationshipRefresh() end
    elseif event == "PLAYER_LOGOUT" then
        Logout()
    end
end

KongUIFader = CreateFrame("Frame")
KongUIFader:SetScript("OnEvent", A.OnEvent)

KongUIFader:RegisterEvent("ADDON_LOADED")
KongUIFader:RegisterEvent("PLAYER_LOGIN")
KongUIFader:RegisterEvent("PLAYER_REGEN_DISABLED")
KongUIFader:RegisterEvent("PLAYER_REGEN_ENABLED")
KongUIFader:RegisterEvent("PLAYER_LOGOUT")
KongUIFader:RegisterEvent("PLAYER_ENTERING_WORLD")
KongUIFader:RegisterEvent("GROUP_ROSTER_UPDATE")
KongUIFader:RegisterEvent("UNIT_PET")
pcall(KongUIFader.RegisterEvent, KongUIFader, "EDIT_MODE_LAYOUTS_UPDATED")
pcall(KongUIFader.RegisterEvent, KongUIFader, "DISPLAY_SIZE_CHANGED")
pcall(KongUIFader.RegisterEvent, KongUIFader, "UI_SCALE_CHANGED")
pcall(KongUIFader.RegisterEvent, KongUIFader, "CURSOR_CHANGED")
pcall(KongUIFader.RegisterEvent, KongUIFader, "GAME_PAD_ACTIVE_CHANGED")
pcall(KongUIFader.RegisterEvent, KongUIFader, "ENCOUNTER_END")
if RegionAccess.CanRead(UIParent) and UIParent.HookScript then
    UIParent:HookScript("OnSizeChanged", A.Mouseover.InvalidateLayout)
end
