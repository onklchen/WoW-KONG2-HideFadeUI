-- Expose core services to KongConfig. FrameChanges installs runtime edits.
local _, A = ...
local ProfileData = A.ProfileData
local FramePath = A.FramePath
local RegionAccess = A.RegionAccess
local GroupRuntime = A.GroupRuntime
local SecretAlpha = A.SecretAlpha
local Hidden = A.HideOwnership
local Relations = A.FrameRelationships
local Conditions = A.Conditions
local Registry = A.FrameRegistry
local Runtime = A.FrameRuntime

-- KongConfig edits detached records and uses this bridge for validation and commits.
local defaultsVersion, groupVersion = 0, 0
local function Profile() return Kong_Profiles[Kong_Settings.profile] end

-- List reads must not activate deferred rules. Only Export builds them.
local function FramePaths(_, previous)
    local region, settings = next(Kong_Frames, previous)
    if region then return region, settings.index end
end

---@class KongConfigAPI
local configAPI = {
    Profile = Profile,
    ImportDetails = A.LegacyImport.Details,
    ProfileLabel = function() return ProfileData.Display(Kong_Settings.profile) end,
    DefaultProfile = A.DEFAULT_PROFILE,
    CharacterProfile = function()
        local label = ProfileData.CharacterName()
        if label then return label, ProfileData.ResolveName(label) end
    end,
    EditRevision = function(editKey) return editKey and editKey.revision end,
    ProfileKey = function() return Kong_Settings.profile end,
    HasProfile = function(name) return Kong_Profiles[name] ~= nil end,
    Enabled = function() return Kong_Settings.enabled end,
    Registered = function(region) return Kong_Frames[region] ~= nil end,
    HasFrames = function() return next(Kong_Frames) ~= nil end,
    FramePathFor = function(region)
        local settings = Kong_Frames[region]
        return settings and settings.index
    end,
    MinimapRestricted = A.NativeVisibility.Restricted,
    FramePaths = FramePaths,
    SavedFrames = Registry.SavedFrames,
    EditTarget = Registry.Target,
    EditRegion = Registry.Region,
    CheckEdit = Registry.Valid,
    ObserveEdit = Registry.Observe,
    StaleEdit = Registry.Stale,
    DefaultsVersion = function() return defaultsVersion end,
    GroupVersion = function() return groupVersion end,
    IsDisabled = function(region)
        local settings = Kong_Frames[region]
        return settings and (settings.managementEnabled == false or settings._legacyBlocked == true)
    end,
    TriggerOnly = function(region)
        local settings = Kong_Frames[region]
        return settings and settings.managementEnabled ~= false and not settings._legacyBlocked and not settings.justHide
            and settings.mouseoverEnabled == false
    end,
    LiveRule = function(editKey, revision, index)
        local region = Registry.Region(editKey)
        if region and Registry.Valid(editKey, revision, region) then
            local trigger = Kong_Frames[region][index]
            return trigger and trigger.Condition
        end
    end,
    PreviewAll = function()
        for region in pairs(Kong_Frames) do A.Visibility.PreviewFrame(region) end
    end,
    Conditions = Conditions,
    IsConditionOnly = A.TriggerPolicy.IsConditionOnly,
    ValidateRuleMetadata = function(trigger)
        return pcall(A.RecordValidation.Rule, trigger)
    end,
    ListBookSpells = A.ListBookSpells,
    SpellRange = A.SpellRange,
    QuestActivity = A.QuestActivity,
    SecretPreview = SecretAlpha.Preview,
    Copy = ProfileData.Copy,
    Equal = ProfileData.Equal,
    ValidateProfileName = ProfileData.ValidateProfileName,
    ValidateGroupName = GroupRuntime.ValidateName,
    ValidateGroupNames = GroupRuntime.ValidateNames,
    PathKey = FramePath.Key,
    ResolvePath = FramePath.Resolve,
    IsFrameRegion = FramePath.IsRegion,
    CanReadRegion = RegionAccess.CanRead,
    IsReservedRegion = RegionAccess.IsReserved,
    RelationshipOption = Relations.Option,
    SameAlpha = A.AlphaOwnership.SameAlpha,
    OpacityState = A.AlphaOwnership.Inspect,
    IsPreview = A.IsConfigPreviewActive,
    HasSecretDisplay = SecretAlpha.IsActive,
    PartOwner = A.WindowParts.Owner,
    PartCount = A.WindowParts.Count,
    MinimapControlNames = A.MinimapButtons.ControlNames,
    MinimapFaded = A.MinimapButtons.Faded,
    MinimapButtonStatus = A.MinimapButtons.Status,
    WatchMinimapButtons = A.MinimapButtons.Watch,
    UsesNativeRangeFade = Relations.NativeRange,
    IsGroupFadeContainer = Relations.IsGroupContainer,
    UsesLinkedPartyFade = function(region)
        return region ~= nil and rawequal(region, Relations.compact) and Relations.blocked[region] == true
    end,
    CheckPath = Registry.CheckPath,
    GroupNames = GroupRuntime.Names,
    GroupAreas = GroupRuntime.Areas,
    GroupVisibility = GroupRuntime.Source,
    GroupVisibilityState = GroupRuntime.SourceState,
    RoundGroupArea = GroupRuntime.RoundGroupArea,
    MouseoverAreaSpace = GroupRuntime.AreaSpace,
    ValidateGroupDetails = GroupRuntime.ValidateDetails,
    CommitGroupDetails = function(validated, expected)
        if expected and expected ~= groupVersion then return false, "Groups changed. Revert and reload." end
        if not ProfileData.IsCurrent(Kong_Settings.profile) then return false, ProfileData.blocked end
        local ok, reason = GroupRuntime.CommitSources(validated, Profile(), A.FrameRuntime.ApplySource)
        if not ok then return false, reason end
        Profile().MouseoverGroupAreas = GroupRuntime.CommitDetails(validated)
        groupVersion = groupVersion + 1
        A.Mouseover.Invalidate()
        return true
    end,
    FrameForRecord = Registry.FrameForRecord,
    RecordForFrame = Registry.RecordForFrame,
    PendingIssue = Registry.PendingIssue,
    Defaults = function()
        local values = {}
        for key, value in pairs(Runtime.FactoryDefaults) do values[key] = Runtime.Defaults[key] or value end
        return values
    end,

    LoadSettings = A.LoadSettings, RefreshFrames = A.LoadFrames,
    ResetProfile = A.ResetProfile,
    ResolveHeld = ProfileData.ResolveHeld,
}

-- Rejected records keep no reason on disk. Derive it again for review.
function configAPI.RecordProblem(record)
    local ok, reason = pcall(A.RecordValidation.Record, record)
    if not ok then return (tostring(reason):gsub("^.-:%d+: ", "")) end
    if not FramePath.Key(record.index) then return "Invalid frame path" end
end

-- Optional profile extension: existing explicit frame values are never reclassified.
function configAPI.ValidateDefaults(values)
    if type(values) ~= "table" then return false, "Invalid visibility defaults" end
    for key in pairs(Runtime.FactoryDefaults) do
        local value = values[key]
        if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge or value < 0
            or (key:match("^alpha") and value > 1) then return false, "Invalid value: " .. key end
    end
    if values.alphaOut > values.alphaIn then return false, "Hidden alpha must not exceed shown alpha" end
    return true
end

---@param values KongFadeSettings
---@param expected? integer
---@return boolean ok
---@return string|nil reason
function configAPI.ApplyDefaults(values, expected)
    if expected and expected ~= defaultsVersion then return false, "Defaults changed. Revert and reload." end
    if not ProfileData.IsCurrent(Kong_Settings.profile) then return false, ProfileData.blocked end
    local valid, problem = configAPI.ValidateDefaults(values)
    if not valid then return false, problem end
    local profile = Kong_Profiles[Kong_Settings.profile]
    local copy = type(profile.VisibilityDefaults) == "table" and ProfileData.Copy(profile.VisibilityDefaults) or {}
    for key in pairs(Runtime.FactoryDefaults) do copy[key] = values[key] end
    local previous = configAPI.Defaults()
    local function Refresh(region, settings)
        -- A bound gate has already applied the new defaults in Sync.
        if SecretAlpha.Sync(region, settings) then return end
        if not A.IsConfigPreviewActive() and Kong_Settings.enabled then
            A.CalculateFadeIn(region)
            A.CalculateFadeOut(region)
        end
    end
    for key in pairs(Runtime.FactoryDefaults) do Runtime.Defaults[key] = copy[key] end
    local ok, reason = pcall(function()
        for region, settings in pairs(Kong_Frames) do Refresh(region, settings) end
    end)
    if not ok then
        for key in pairs(Runtime.FactoryDefaults) do Runtime.Defaults[key] = previous[key] end
        for region, settings in pairs(Kong_Frames) do pcall(Refresh, region, settings) end
        return false, tostring(reason)
    end
    profile.VisibilityDefaults = copy
    defaultsVersion = defaultsVersion + 1
    return true
end

configAPI.Export = Runtime.Export
configAPI.Persist = Runtime.Persist
configAPI.ApplyPersists = true

function configAPI.Groups(region)
    local settings = Kong_Frames[region]
    return settings and GroupRuntime.Names(settings.index) or {}
end

function configAPI.HideStatus(region)
    local settings = Kong_Frames[region]
    if not settings or not settings.justHide or not Runtime.ShouldManageAlpha(settings, region) then return end
    local state = Hidden.State(region)
    if state == "hidden" then return "Hidden - this frame no longer intercepts mouse input." end
    if state == "pending" or A.Visibility.Pending(region) then return "Hiding is restricted; Kong will retry after combat." end
    if state == "alpha" then return "Alpha-only mode - this frame can still intercept mouse input." end
end

function configAPI.Profiles()
    local entries = {}
    for key, profile in pairs(Kong_Profiles) do
        if type(key) == "string" and type(profile) == "table" then
            entries[#entries + 1] = {name = key,
                label = ProfileData.Display(key),
                current = key == Kong_Settings.profile}
        end
    end
    return entries
end

function configAPI.RenameProfile(name)
    return ProfileData.Rename(Kong_Settings.profile, name)
end

configAPI.BeginPreview = A.Visibility.BeginPreview
configAPI.Preview = A.Visibility.PreviewFrame
configAPI.Resume = A.Visibility.Resume

function configAPI.Rename(region, path)
    return Registry.RenameChecked(region, path)
end

---@return KongConfigAPI api
function Kong_GetConfigAPI()
    return configAPI
end

-- Storage consumes the batch after its own SavedVariables have loaded.
function configAPI.ApplySidebarChanges(apply)
    local changes = Kong_SidebarChanges
    if type(changes) == "table" and apply(changes) then Kong_SidebarChanges = nil end
end

function configAPI.ProfileCommand(command, name)
    return A.ProfileCommandHandler(command, name)
end

---@param region KongRegion
---@param editKey? KongEditKey
---@param revision? integer
---@return boolean ok
---@return string|nil reason
function configAPI.Remove(region, editKey, revision)
    if editKey and not Registry.Valid(editKey, revision, region) then return false, Registry.Stale end
    if not Kong_Frames[region] then return false, "Frame is no longer managed" end
    Runtime.UnregisterFrame(region, true)
    return true
end

configAPI.RemovePending = Registry.RemovePending
configAPI.RenamePending = Registry.RenamePending
