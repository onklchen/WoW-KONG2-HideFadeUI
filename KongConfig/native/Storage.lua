-- Store saved templates, clipboard data and sidebar preferences.
local _, UI = ...
local M = UI.Model
local S = {}
UI.Storage = S
local all = {conditions = true, fade = true, mouseover = true, groups = true, other = true}
S.all = all

function S.Initialize()
    if KongConfig_DB == nil then KongConfig_DB = {version = 1, templates = {}} end
    if type(KongConfig_DB) ~= "table" then return {version = 0, templates = {}} end
    -- Preserve malformed and future-version data rather than silently replacing it.
    if KongConfig_DB.version == 1 and KongConfig_DB.templates == nil then KongConfig_DB.templates = {} end
    return KongConfig_DB
end

function S.Templates()
    local db = S.Initialize()
    if db.version == 1 and type(db.templates) == "table" then return db.templates end
    return {}
end

-- Read all source layouts before clearing any target. A queued copy may
-- refer to the layout of a profile that was subsequently deleted.
local function ApplySidebarChanges(changes)
    local profiles = KongConfig_DB.sidebarProfiles
    if profiles == nil then return true end
    if type(profiles) ~= "table" then return false end
    local copies = {}
    for target, source in pairs(changes) do
        if type(target) == "string" and type(source) == "string" and type(profiles[source]) == "table" then
            copies[target] = M.Copy(profiles[source])
        end
    end
    for target, source in pairs(changes) do
        if type(target) == "string" and (source == false or type(source) == "string") then
            profiles[target] = copies[target]
        end
    end
    return true
end

---@param write? boolean
---@return table|nil state # Absent or incompatible storage yields no state.
function S.SidebarState(write)
    local db = S.Initialize()
    if db.version ~= 1 then return end
    M.api.ApplySidebarChanges(ApplySidebarChanges)
    if db.sidebarProfiles == nil and write then db.sidebarProfiles = {} end
    if type(db.sidebarProfiles) ~= "table" then return end
    local key = M.api.ProfileKey()
    if db.sidebarProfiles[key] == nil and write then db.sidebarProfiles[key] = {overrides = {}, collapsed = {}} end
    local state = db.sidebarProfiles[key]
    if type(state) == "table" and type(state.overrides) == "table" and type(state.collapsed) == "table" then return state end
end

function S.Copy(draft, scopes)
    S.clipboard = UI.Templates.Transfer(draft, scopes)
end

---@param name string
---@param draft KongDraft
---@param scopes table<string, boolean>
---@return boolean ok
---@return string|nil reason
function S.Save(name, draft, scopes)
    name = type(name) == "string" and name:match("^%s*(.-)%s*$") or ""
    if name == "" or #name > 80 then return false, "Use a preset name with 1-80 characters" end
    local db = S.Initialize()
    if db.version ~= 1 or type(db.templates) ~= "table" then
        return false, "Preset storage is unavailable or belongs to a newer Kong version"
    end
    db.templates[name] = UI.Templates.Transfer(draft, scopes)
    return true
end

-- A confirmation can outlive the menu and a replacement under the same name.
function S.Delete(name, expected)
    local templates = S.Templates()
    if templates[name] == nil or expected ~= nil and templates[name] ~= expected then return false end
    templates[name] = nil
    return true
end
