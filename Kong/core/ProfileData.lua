-- Copy serializable data without sharing tables or retaining live UI objects.
local _, addon = ...
local profiles = {}
addon.ProfileData = profiles
local IsSecretValue = addon.Conditions.IsSecretValue
local NAME_MAX_BYTES = 128
local SCHEMA = 2
local ORIGINAL = "1.6a"
profiles.VERSION = "2.0.0-alpha.1.21"

---@param displayName? string
---@return KongProfile profile
function profiles.New(displayName)
    -- Persist the starting values once. Existing profiles keep their own settings.
    return {schemaVersion = SCHEMA, Frames = {}, Groups = {}, displayName = displayName,
        VisibilityDefaults = {alphaIn = 1, alphaOut = .2, secondsIn = .1, secondsOut = .5, secondsTillOut = 0}}
end

function profiles.IsCurrent(key)
    local profile = Kong_Profiles[key]
    return type(profile) == "table" and profile.schemaVersion == SCHEMA and profile.KongExtras == nil
end

function profiles.CanDelete(key)
    local p = Kong_Profiles[key]
    return profiles.IsCurrent(key) or type(p) == "table" and p.version == ORIGINAL and p.schemaVersion == nil
        and (p.KongExtras == nil or type(p.KongExtras) == "table" and p.KongExtras.schemaVersion == SCHEMA)
end

profiles.blocked = "Unsupported Kong profile. Use /kong profile list and /kong profile load <name> or /kong profile create <name>."

local conditionFields = {
    ValueListeners = true, StructureListeners = true, structureCallback = true, paused = true, inactive = true,
    _errorReported = true, _eventErrorReported = true, _updateErrorReported = true,
}
local triggerFields = {refs = true, conditionActive = true, lastFadeTime = true}

local function copy(source, visited, excludeBackup)
    local kind = type(source)
    if kind ~= "table" then
        if kind == "function" or kind == "userdata" or kind == "thread" then return nil end
        return source
    end
    if type(source.GetObjectType) == "function" then return nil end
    if visited[source] then return visited[source] end
    local result = {}
    visited[source] = result
    local meta = getmetatable(source)
    local definition = addon.Conditions.Parameters[rawget(source, "name")]
    -- Imported operands may resolve to an adapter with its own metatable.
    -- Neither the adapter nor its direct parent link belongs in a snapshot.
    local condition = meta and definition and (meta.__index == definition
        or (definition.ResolveUnavailable and rawget(source, "ValueListeners") ~= nil))
    local trigger = meta and type(rawget(source, "Condition")) == "table"
    local defaults = rawget(source, "TriggerDefaults")
    local settings = type(defaults) == "table" and rawget(defaults, "Frame") ~= nil
    local frameDefaults = meta and rawget(source, "Frame") ~= nil
    for key, value in pairs(source) do
        local transient = condition and conditionFields[key] or trigger and triggerFields[key]
            or settings and key == "Mouseover" or frameDefaults and key == "Frame"
        if not transient and (not excludeBackup or key ~= "_legacyBackup") then
            local cleanKey = copy(key, visited, excludeBackup)
            local cleanValue = copy(value, visited, excludeBackup)
            if cleanKey ~= nil and cleanValue ~= nil then result[cleanKey] = cleanValue end
        end
    end
    return result
end

function profiles.Copy(source, excludeBackup)
    return copy(source, {}, excludeBackup)
end

-- Compare serialized trees, including unknown fields, without depending on key order.
function profiles.Equal(left, right, visited)
    if left == right then return true end
    if type(left) ~= "table" or type(right) ~= "table" then return false end
    visited = visited or {}
    if visited[left] then return visited[left] == right end
    visited[left] = right
    for key, value in pairs(left) do
        if not profiles.Equal(value, right[key], visited) then return false end
    end
    for key in pairs(right) do if left[key] == nil then return false end end
    return true
end

function profiles.ValidateNewName(name, kind)
    if not IsSecretValue(name) and type(name) == "string" and not name:find("%c") then
        local trimmed = name:match("^%s*(.-)%s*$")
        if #trimmed > 0 and #trimmed <= NAME_MAX_BYTES then return trimmed end
    end
    return nil, ("Use a %s name with 1-%d bytes and no control characters."):format(kind, NAME_MAX_BYTES)
end

function profiles.Label(profile)
    if type(profile) ~= "table" then return end
    if type(profile.displayName) == "string" then return profile.displayName end
    local x = profile.KongExtras
    if type(x) == "table" and type(x.displayName) == "string" then return x.displayName end
end

-- Slash commands in the Forever reader lowercase the entire input.
function profiles.Key(name)
    return (name:lower():gsub(" ", "_"))
end

function profiles.Display(key)
    if key == addon.DEFAULT_PROFILE then return "Default" end
    if type(key) ~= "string" then return "Unknown profile" end
    if key == "Default" and Kong_Profiles.default then return "Default (existing)" end
    return ((profiles.Label(Kong_Profiles[key]) or key):gsub("_", " "))
end

-- This is only a suggested destination for Copy. Never infer ownership of
-- an existing Forever profile from a first name or a historical realm suffix.
function profiles.CharacterName()
    if not UnitNameUnmodified then return end
    local name, second = UnitNameUnmodified("player")
    if IsSecretValue(name) or type(name) ~= "string" or name == "" then return end
    if addon.Client.isForever then
        if IsSecretValue(second) or type(second) ~= "string" or second == "" then return end
        return name .. " " .. second
    end
    local realm = GetRealmName and GetRealmName()
    if IsSecretValue(realm) or type(realm) ~= "string" or realm == "" then return end
    return name .. " of " .. realm
end

-- History belongs to the destination profile. Read the exchange envelope
-- directly so an inactive profile never needs to be imported for a lookup.
local function History(key)
    local p = Kong_Profiles[key]
    if type(p) ~= "table" then return end
    local x
    if profiles.IsCurrent(key) then x = p._exchange
    elseif p.KongExtras and profiles.CanDelete(key) then x = p.KongExtras end
    if type(x) == "table" and type(x.previousNames) == "table" then return x.previousNames end
end

-- A foreign writer may have reused a name since the previous session.
-- Retire that alias before cleanup can remove a newly created empty shell.
function profiles.PruneHistory(key)
    local history = History(key)
    if not history then return end
    for old in pairs(history) do
        if Kong_Profiles[old] ~= nil then history[old] = nil end
    end
end

local function ForgetName(name)
    for key in pairs(Kong_Profiles) do
        local history = History(key)
        if history then history[name] = nil end
    end
end

-- Only a saved character selection may follow an old name. Commands such
-- as delete must never act on an alias. An ambiguous history has no winner.
function profiles.Selection(name)
    if type(name) ~= "string" then return end
    if Kong_Profiles[name] ~= nil then return name end
    local normalized = name:gsub(" ", "_")
    if Kong_Profiles[normalized] ~= nil then return normalized end
    local match
    for key in pairs(Kong_Profiles) do
        local history = History(key)
        if type(key) == "string" and history and (history[name] == true or history[normalized] == true) then
            if match then return end
            match = key
        end
    end
    return match or profiles.ResolveName(name)
end

-- Publish only after validation and a successful checkpoint by the caller.
-- Copies keep all rule extensions, but cannot inherit the source's aliases.
function profiles.Store(key, label, source)
    local p = source and profiles.Copy(Kong_Profiles[source], true) or profiles.New()
    if type(p._exchange) == "table" then p._exchange.previousNames = nil end
    p.displayName = label ~= key and label or nil
    ForgetName(key)
    Kong_Profiles[key] = p
    addon.TrackSidebar(key, source)
end

-- Keep the active table, its bindings and any pending editor drafts intact.
function profiles.Rename(key, name)
    if not profiles.IsCurrent(key) then return false, profiles.blocked end
    if key == addon.DEFAULT_PROFILE then return false, "The shared Default profile keeps its name" end
    local label, reason = profiles.ValidateProfileName(name, key)
    if not label then return false, reason end
    local target = profiles.Key(label)
    local p = Kong_Profiles[key]
    if target ~= key then
        local x = p._exchange or {}
        if type(x) ~= "table" or (x.previousNames ~= nil and type(x.previousNames) ~= "table") then
            return false, "Invalid profile name history"
        end
        ForgetName(target)
        x.previousNames = x.previousNames or {}
        x.previousNames[key] = true
        p._exchange = x
        Kong_Profiles[target], Kong_Profiles[key] = p, nil
        if Kong_Settings.profile == key then Kong_Settings.profile = target end
        addon.TrackSidebar(target, key)
        addon.TrackSidebar(key)
    end
    p.displayName = label ~= target and label or nil
    return true
end

function profiles.ResetRecord(key)
    local p = profiles.New(Kong_Profiles[key].displayName)
    local history = History(key)
    if history then p._exchange = {previousNames = history} end
    return p
end

-- Only a plain, structurally intact 1.6a shell is disposable. Even an
-- unrecognized field could contain data from a different writer.
function profiles.EmptyImport(key)
    if type(key) ~= "string" or key:lower() == addon.DEFAULT_PROFILE then return false end
    local p = Kong_Profiles[key]
    if type(p) ~= "table" or p.version ~= ORIGINAL or type(p.Frames) ~= "table"
        or next(p.Frames) or type(p.Groups) ~= "table" or next(p.Groups) then return false end
    for field in pairs(p) do
        if field ~= "Frames" and field ~= "Groups" and field ~= "version" then return false end
    end
    return true
end

function profiles.ValidateProfileName(name, exceptKey)
    local trimmed, reason = profiles.ValidateNewName(name, "profile")
    if not trimmed then return nil, reason end
    local slug = profiles.Key(trimmed)
    for key, profile in pairs(Kong_Profiles) do
        if type(key) == "string" and key ~= exceptKey then
            local keyName = profiles.Key(key)
            local label = profiles.Label(profile)
            if keyName == slug or (label and profiles.Key(label) == slug) then
                return nil, "That profile name already exists."
            end
        end
    end
    return trimmed
end

function profiles.ResolveName(name)
    if type(name) ~= "string" then return nil end
    if Kong_Profiles[name] ~= nil then return name end
    local slug = profiles.Key(name)
    local match
    for candidate in pairs(Kong_Profiles) do
        local profile = Kong_Profiles[candidate]
        local display = profiles.Label(profile)
        if type(candidate) == "string" and (profiles.Key(candidate) == slug
            or (type(display) == "string" and profiles.Key(display) == slug)) then
            if match then return nil end
            match = candidate
        end
    end
    return match
end

-- A shared Default that was created but never selected can be an
-- unversioned pair of empty containers. No data needs converting.
local function EmptyDefault(source)
    if type(source.Frames) ~= "table" or next(source.Frames)
        or type(source.Groups) ~= "table" or next(source.Groups) then return false end
    for field in pairs(source) do
        if field ~= "Frames" and field ~= "Groups" then return false end
    end
    return true
end

-- The Kong_0.29 distribution writes version "1.6a" and has no schema.
-- Translate legacy spell operands only on the way into the working model.
local function ImportSpell(node, selector)
    local old = type(selector.Parameters) == "table" and selector.Parameters[1]
    local name = type(old) == "table" and old.name == "User-Entered Text" and old.value
    if type(name) ~= "string" or not name:find("%S") then
        -- Keep dynamic expressions dormant. Never evaluate saved text as Lua.
        node.rangeSpells = {unassigned = "", harmfulEnabled = false, helpfulEnabled = false}
        return 1
    end
    local harmful, helpful = addon.SpellRange.SpellSides(name)
    local options = {harmfulEnabled = harmful == true, helpfulEnabled = helpful == true}
    node.rangeSpells = options
    if options.harmfulEnabled then options.harmful = name end
    if options.helpfulEnabled then options.helpful = name end
    -- Only discard a fully represented literal with no custom fields.
    local plain = old.Parameters == nil or (type(old.Parameters) == "table" and not next(old.Parameters))
    for field in pairs(old) do
        if field ~= "name" and field ~= "value" and field ~= "Parameters" then plain = false end
    end
    if plain and next(selector.Parameters) == 1 and not next(selector.Parameters, 1) then
        selector.Parameters[1] = nil
    end
    if not options.harmfulEnabled and not options.helpfulEnabled then
        options.unassigned = name
        return 1
    end
    return 0
end

local function ImportRule(node, depth, seen)
    if type(node) ~= "table" or seen[node] or depth > 64 then return 0 end
    seen[node] = true
    if node.name == "Unit is Mounted" then node._check = nil end
    local args = node.Parameters
    if type(args) ~= "table" then return 0 end
    if node.name == "Unit in Range of Spell" and node.rangeSpells == nil then
        local selector = args[1]
        if type(selector) == "table" and selector.name == "Convert Text to Spell" then
            return ImportSpell(node, selector)
        end
    end
    local pending = 0
    for _, child in ipairs(args) do pending = pending + ImportRule(child, depth + 1, seen) end
    return pending
end

local function ImportFrameRules(frame)
    local pending, seen = 0, {}
    for _, trigger in ipairs(frame) do
        if type(trigger) == "table" then
            pending = pending + ImportRule(trigger.Condition, 0, seen)
        end
    end
    frame.version = profiles.VERSION
    return pending
end

local function ReportPending(pending)
    if pending > 0 then Kong_Warning("Choose a spell for %d imported range rule(s) in /kong.", pending) end
end

-- Only project expressions whose entire tree has a common public meaning.
-- Keep this set stable within a format version: it also identifies foreign edits.
local hover = "Frame has Mouse Focus"
local common = "|Condition|Frame has Mouse Focus|True|False|And|Or|Not|Player|Pet|Target|Target of Unit|" ..
    "Party Member|Raid Member|Pet of Party Member|Pet of Raid Member|Mouseover Unit|Unit Exists|" ..
    "Unit in Combat|Unit is Resting|Unit is Mounted|Unit is Dead|Unit is Ghost|Unit is Dead or Ghost|" ..
    "Unit is Unit|Unit in Instance|Any|Dungeon|Raid|Battleground|Scenario|Cursor Is Holding Something|" ..
    "User-Entered Number|User-Entered Text|Quest Update|Quest Acceptance|Player Gained Level|" ..
    "Player Gained XP|Minimap Ping|Event Occurred Recently|Seconds Since Event|Change in Value|" ..
    "Equal|Not Equal|Less Than|Greater Than|Addition|Subtraction|Multiplication|Division|Percent|" ..
    "Combine Text|Text Contains Text|Convert Text to Unit|"

-- Only original records may use these additional names. The receiving
-- readers have smaller registries than Kong, including on the same client.
-- Never infer support from placeholders created while loading a profile.
local legacyNames = common ..
    "Chat Message Received|Combo Points|Convert Text to Frame|Convert Text to Pet Spell|" ..
    "Convert Text to Spell|Energy|Frame Is Visible|Macro|Mana|Player is Interacting with NPC|" ..
    "Rage|Unit Health|Unit Health (Percent)|Unit Health Maximum|Unit Health is Low|Unit Name|" ..
    "Unit Power|Unit Power (Percent)|Unit Power Maximum|Unit Power is Low|Unit Speed|" ..
    "Unit Speed (Percent)|Unit in Range of Spell|Unit is Casting|Unit is Moving|"
if addon.Client.isMainline then
    legacyNames = legacyNames ..
        "Alternate Power|Arcane Charges|Arena|Arena Opponent|Boss|Chi|Eclipse|Focus|Focus Unit|" ..
        "Fury|Holy Power|Insanity|Maelstrom|Pain|Runes|Runic Power|Soul Shards|Unit in Vehicle|Vehicle|"
end
if addon.Client.isForever then
    legacyNames = legacyNames .. "Message Received in Chat|Player is Typing in Chat|"
end

local function accepts(expected, actual)
    if expected == "Any" or expected == actual then return true end
    if type(expected) == "table" then
        for _, kind in ipairs(expected) do if kind == actual then return true end end
    end
end

local function portableDefinition(node, expected, original)
    if type(node) ~= "table" or type(node.name) ~= "string" or node.name:find("|", 1, true) then return end
    local names = original and legacyNames or common
    if not names:find("|" .. node.name .. "|", 1, true) then return end
    local def = addon.Conditions.Parameters[node.name]
    if not def or not accepts(expected, def.type) then return end
    if def.isUserEntered and type(node.value) ~= (def.type == "Number" and "number" or "string") then return end
    if not original then
        for key in pairs(node) do
            if key ~= "name" and key ~= "Parameters" and not (key == "value" and def.isUserEntered) then return end
        end
    end
    return def
end

-- Original spell selectors take a text argument. The native selector has
-- no active children. Validate the original tree, including dormant slots.
local originalSpell = {"Text"}
local function portable(node, expected, depth, original)
    if depth > 64 then return end
    local def = portableDefinition(node, expected, original)
    if not def then return end
    local args = node.Parameters or {}
    local types = original and node.name == "Convert Text to Spell" and originalSpell or def.ParameterTypes or {}
    if type(args) ~= "table" or #args ~= #types then return end
    for i in pairs(args) do if not types[i] then return end end
    for i, kind in ipairs(types) do
        if not portable(args[i], kind, depth + 1, original) then return end
    end
    return true
end

-- Keep the entire frame private when losing an imported trigger would
-- change its priorities or leave just an automatic mouseover trigger.
local function safeOriginals(frame)
    for _, trigger in ipairs(frame) do
        if trigger._legacy then
            local root = trigger._legacy.source
            if type(root) ~= "table" or root.name ~= "Condition" or not portable(root, "Truth", 1, true) then return false end
        end
    end
    return true
end

local function child(node, i)
    return type(node) == "table" and type(node.Parameters) == "table" and node.Parameters[i]
end

local function expression(name, ...)
    return {name = name, Parameters = {...}}
end

local function projectedRule(trigger)
    if trigger._legacy then return addon.LegacyImport.Public(trigger) end
    local root = trigger.Condition
    if type(root) ~= "table" or root.name ~= "Condition" then return end
    local node = child(root, 1)
    if not node or (trigger.KongConfigTree and trigger.KongConfigTree.conditionOnly) then return end
    local result = {}
    for key in pairs(addon.FrameRuntime.FactoryDefaults) do result[key] = trigger[key] end
    if trigger.visibilityAction == "hide" then
        local range = child(node, 1)
        if node.name ~= "Not" or not range or range.name ~= "Unit in Range of Spell"
            or not child(range, 2) or child(range, 2).name ~= "Target" then return end
        result.Condition = expression("Condition", expression("Unit Exists", expression("Target")))
    elseif node.name == "Event Occurred Recently" and child(node, 1)
        and child(node, 1).name == "Quest Progress Changed" and portable(child(node, 2), "Number", 1) then
        result.Condition = expression("Condition", expression(node.name, expression("Quest Update"), child(node, 2)))
    elseif portable(root, "Truth", 1) then
        result.Condition = root
    else
        return
    end
    return result
end

local function rulesOf(frame)
    local rules = {}
    for i, trigger in ipairs(frame) do rules[i] = trigger end
    return rules
end

-- Original Kong always dereferences Mouseover. Equal alpha endpoints produce
-- invalid fade durations there. Never approximate those states with dummy rules.
local function project(rules)
    local output, mouse, changed, hidden, shown = {}, false, false, false, false
    for _, trigger in ipairs(rules) do
        local item = projectedRule(trigger)
        if trigger.visibilityAction == "hide" then hidden = true end
        if item then
            local first = child(item.Condition, 1)
            if not first then return end
            if first.name == hover then
                if mouse then return end
                mouse = true
            else
                shown = true
            end
            output[#output + 1] = item
        end
        if item and trigger.visibilityAction == "show" then item.visibilityAction = "show" end
        if not item or not profiles.Equal(trigger, item) then changed = true end
        if item then item.visibilityAction = nil end
    end
    if mouse and (not hidden or shown) then return output, changed end
end

local function keyOf(frame)
    return type(frame) == "table" and addon.FramePath.Key(frame.index)
end

-- Runtime loading and profile exchange must agree on inherited values, including zero.
function profiles.VisibilityDefault(profile, field, factory)
    local v = type(profile.VisibilityDefaults) == "table" and profile.VisibilityDefaults[field]
    return type(v) == "number" and v >= 0 and v < math.huge
        and (not field:match("^alpha") or v <= 1) and v or factory
end

local fadeFields = {"alphaIn", "alphaOut", "secondsIn", "secondsOut", "secondsTillOut"}

-- Keep the public expression as the sole disk copy for unedited imports.
-- Mixed frames need Rules to distinguish native edits from legacy operands.
local function LegacyOnly(f)
    if not f._legacyFrame then return false end
    for _, t in ipairs(f) do
        if not t._legacy or t.KongConfigRuleID or t.KongConfigLegacyShow then return false end
    end
    return true
end

local function SaveOptions(f, extra)
    for k, v in pairs(f) do
        if type(k) ~= "number" and k ~= "_extraFields" and k ~= "TriggerDefaults" and k ~= "index" and k ~= "version"
            and k ~= "_legacyBlocked" and k ~= "_legacyFrame"
            and not (f._legacyFrame and (k == "_legacyFlags" or f._legacyFrame[k]))
            and not (k == "managementEnabled" and v == true or k == "mouseoverEnabled" and v == true
                or k == "justHide" and v == false) then
            extra.options = extra.options or {}
            extra.options[k] = v
        end
    end
end

-- Only a valid public frame may carry through its legacy fields. Private
-- frames retain the entire record so they can be enabled again later.
local function encodeFrame(profile, f, path)
    local extra = profiles.Copy(f._extraFields or {})
    local base, changed
    if f.managementEnabled ~= false and not f.justHide and f.mouseoverEnabled ~= false and safeOriginals(f) then
        base, changed = project(f)
    end
    if not base then return nil end
    local defaults = profiles.Copy(f.TriggerDefaults)
    for _, field in ipairs(fadeFields) do
        local factory = addon.FrameRuntime.FactoryDefaults[field]
        local v = profiles.VisibilityDefault(profile, field, factory)
        if defaults[field] == nil and v ~= factory then
            defaults[field] = v
            extra.inherited = (extra.inherited or "") .. field .. ","
        end
    end
    for _, trigger in ipairs(base) do
        if (trigger.alphaIn or defaults.alphaIn or 1) == (trigger.alphaOut or defaults.alphaOut or 0) then
            return nil
        end
    end
    base.index, base.version, base.TriggerDefaults = path, ORIGINAL, defaults
    if f._legacyFrame then
        extra.legacy = true
        for key in pairs(f._legacyFrame) do base[key] = profiles.Copy(f[key]) end
        for key, value in pairs(f._legacyFlags or {}) do base[key] = value end
    end
    if changed and not LegacyOnly(f) then
        extra.Rules = rulesOf(f)
        -- The two versions must be independent even before serialization.
        for i, trigger in ipairs(base) do base[i] = profiles.Copy(trigger) end
    end
    SaveOptions(f, extra)
    return base, next(extra) and extra
end

local function put(t, field, key, value)
    t[field] = t[field] or {}
    t[field][key] = value
end

local function groupsFor(profile, extras, private)
    local groups = {}
    for name, members in pairs(profile.Groups) do
        local target = {}
        if type(name) == "string" and type(members) == "table" then
            for frameKey in pairs(members) do
                local path = addon.FramePath.Key(frameKey)
                if path and not private[path] then target[path] = 0
                else
                    extras.privateGroups = extras.privateGroups or {}
                    put(extras.privateGroups, name, frameKey, 0)
                end
            end
            groups[name] = target
        else
            put(extras, "invalidGroups", name, members)
        end
    end
    return groups
end

local function storedAt(profile, path)
    if type(profile.StoredSettings) == "table" then return profile.StoredSettings[path] end
    return nil
end

-- The native list contains committed records only. A matching foreign
-- snapshot was already present when Kong saved this active private frame.
-- A later, different snapshot still parks it. Older exports have no proof.
local function privateEntry(profile, path, frame)
    return {private = frame, storedAtSave = profiles.Copy(storedAt(profile, path))}
end

-- Split a profile into the external format and KongExtras. Check the slot
-- sequence before ipairs can stop at a hole.
local function pack(profile)
    local out, extras = {}, profiles.Copy(profile._exchange or {})
    local count = 0
    for i in pairs(profile.Frames) do
        assert(type(i) == "number" and i > 0 and i % 1 == 0, "Invalid frame slot")
        count = count + 1
    end
    assert(count == #profile.Frames, "Missing frame slot")
    for k, v in pairs(profile) do
        if k ~= "Frames" and k ~= "Groups" and k ~= "schemaVersion" and k ~= "version" and k ~= "_exchange" then
            if k == "VisibilityDefaults" or k == "GroupVisibility" or k == "MouseoverGroupAreas" or k == "displayName" or k == "_legacyBackup" then
                extras[k] = v
            else
                out[k] = v -- foreign profile fields such as Forever's StoredSettings
            end
        end
    end
    out.version, out.Frames = ORIGINAL, {}
    local seen, private, parked = {}, {}, 0
    for _, f in ipairs(profile.Frames) do
        local path = keyOf(f)
        if not path or seen[path] or not pcall(addon.RecordValidation.Record, f) then
            extras.rejected = extras.rejected or {}
            table.insert(extras.rejected, f)
            parked = parked + 1
        else
            seen[path] = true
            local record = f
            if f._legacyFrame then
                record = profiles.Copy(f)
                addon.LegacyImport.Reconcile(record)
            end
            local base, extra = encodeFrame(profile, record, path)
            if base then
                table.insert(out.Frames, base)
            else
                private[path], parked = true, parked + 1
                extra = privateEntry(profile, path, record)
            end
            if extra then put(extras, "Frames", path, extra) end
        end
    end
    -- Every input frame must be exported once or accounted for as private or rejected.
    assert(count == #out.Frames + parked, "Missing frame record")
    out.Groups = groupsFor(profile, extras, private)
    extras.schemaVersion = SCHEMA
    out.KongExtras = extras
    return out
end

-- Active profiles remain ordinary native records until logout. Never feed an
-- unselected foreign profile through the encoder or mutate it on a failed save.
---@return table|nil failures # On failure, count and up to two profile diagnostics.
function profiles.SaveAll()
    local failures
    for key, profile in pairs(Kong_Profiles) do
        if profiles.IsCurrent(key) then
            local ok, result = pcall(pack, profile)
            if ok then Kong_Profiles[key] = result
            else
                -- Finish all other profiles before formatting any error object.
                failures = failures or {count = 0}
                failures.count = failures.count + 1
                if #failures < 2 then failures[#failures + 1] = {profile = key, detail = result} end
            end
        end
    end
    return failures
end

local function restoreRules(frame, rules)
    for i = #frame, 1, -1 do frame[i] = nil end
    for i, trigger in ipairs(rules) do frame[i] = trigger end
end

local function applyOptions(frame, e)
    for k, v in pairs(e.options or {}) do
        assert(type(k) == "string" and k ~= "index" and k ~= "version" and k ~= "TriggerDefaults", "Invalid frame option")
        frame[k] = v
    end
end

local function decodeFrame(profile, frame, e)
    local defaults = frame.TriggerDefaults
    if type(defaults) == "table" then
        for field, factory in pairs(addon.FrameRuntime.FactoryDefaults) do
            local v = profiles.VisibilityDefault(profile, field, factory)
            if e and e.inherited and e.inherited:find(field .. ",", 1, true) and defaults[field] == v then
                defaults[field] = nil
            elseif defaults[field] == nil and v ~= factory then
                -- A new frame or a reset in the foreign editor inherits 1.6a defaults.
                defaults[field] = factory
            end
        end
    end
    if not e then return end
    if e.private then return false end
    for key, value in pairs(e) do
        if key ~= "options" and key ~= "Rules" and key ~= "inherited" and key ~= "legacy" then
            frame._extraFields = frame._extraFields or {}
            frame._extraFields[key] = value
        end
    end
    applyOptions(frame, e)
    if e.Rules then
        local expected = project(e.Rules)
        if not expected or not profiles.Equal(expected, rulesOf(frame)) then return false end
        restoreRules(frame, e.Rules)
    end
    return true
end

-- Check one extension without touching it. Raise on anything that would
-- stop the import, so a single bad entry cannot block the whole profile.
local function CheckEntry(path, e)
    assert(addon.FramePath.Key(path) == path, "Invalid extension path")
    assert(type(e) == "table", "Invalid extension entry")
    assert(e.legacy == nil or type(e.legacy) == "boolean", "Invalid legacy flag")
    if e.private ~= nil then
        assert(keyOf(e.private) == path, "Mismatched private frame")
        addon.RecordValidation.Record(e.private)
        if e.private._legacyFrame then addon.LegacyImport.Import(profiles.Copy(e.private), false) end
        return
    end
    assert(e.inherited == nil or type(e.inherited) == "string", "Invalid inherited fields")
    assert(e.options == nil or type(e.options) == "table", "Invalid frame options")
    local record = {TriggerDefaults = {}}
    applyOptions(record, e)
    if e.Rules ~= nil then
        assert(type(e.Rules) == "table", "Invalid rule list")
        for i, rule in pairs(e.Rules) do
            assert(type(i) == "number", "Invalid rule index")
            record[i] = rule
        end
    end
    addon.RecordValidation.Record(record)
    if e.Rules then project(profiles.Copy(e.Rules)) end
end

-- Keep defective data for recovery. Nothing reads it back automatically.
local function quarantine(x, path, entry, reason)
    put(x, "invalidEntries", #(x.invalidEntries or {}) + 1,
        {path = tostring(path), entry = entry, reason = (tostring(reason):gsub("^.-:%d+: ", ""))})
end

local function hold(x, path, entry)
    if x.held and x.held[path] then entry.previous = x.held[path] end
    put(x, "held", path, entry)
end

-- Capture foreign field names before applying Kong-only options. External
-- changes to the public rules take precedence over a conflicting extension.
local function ImportPublic(result, frame, e, path, x, fresh, damaged)
    local legacy = fresh or e and e.legacy or damaged
    local public, skipped = {}, 0
    if legacy then
        for k in pairs(frame) do
            if type(k) == "string" and k ~= "version" and k ~= "index" and k ~= "TriggerDefaults"
                and k ~= "hideAtZeroAlpha" and k ~= "overrideAlpha" and k ~= "detailsOverrideAlpha" then public[k] = true end
        end
    end
    local restored = decodeFrame(result, frame, e)
    if restored == false then hold(x, path, e) end
    if frame.overrideAlpha ~= nil or frame.hideAtZeroAlpha ~= nil then
        frame._legacyFlags = {overrideAlpha = frame.overrideAlpha, hideAtZeroAlpha = frame.hideAtZeroAlpha}
        frame.overrideAlpha, frame.hideAtZeroAlpha = nil, nil
        skipped = 1
    end
    if legacy then
        if fresh then addon.LegacyImport.WindowDefaults(frame) end
        frame._legacyFrame = public
        addon.LegacyImport.Import(frame, not (restored and e.Rules))
    elseif not (restored and e.Rules) then
        return skipped, ImportFrameRules(frame)
    end
    frame.version = profiles.VERSION
    return skipped, 0
end

-- Reconcile a copy of the external profile with its extensions by frame path.
-- Consume each match once so leftover private frames can be handled separately.
---@param source KongImportProfile
local function import(source)
    ---@type KongImportProfile
    local result = profiles.Copy(source)
    local x = result.KongExtras or {}
    assert(result._exchange == nil, "Reserved profile field")
    for _, k in ipairs({"Frames", "held", "privateGroups", "rejected", "missingAreas", "missingGroups", "invalidEntries"}) do
        assert(x[k] == nil or type(x[k]) == "table", "Invalid extension field " .. k)
    end
    result.KongExtras, result.schemaVersion = nil, SCHEMA
    -- Another writer may omit an empty group list.
    result.Groups = result.Groups or {}
    -- Validate older settings before a new conflict can bury them under previous.
    for path in pairs(x.held or {}) do
        local owner, key, visited = x.held, path, {}
        while owner[key] ~= nil do
            local entry = owner[key]
            if visited[entry] then
                owner[key] = nil
                quarantine(x, path, entry, "Circular inactive settings")
                break
            end
            local ok, reason = pcall(CheckEntry, path, entry)
            if ok then
                visited[entry] = true
                owner, key = entry, "previous"
            else
                owner[key] = nil
                if type(entry) == "table" then
                    owner[key], entry.previous = entry.previous, nil
                end
                quarantine(x, path, entry, reason)
            end
        end
    end
    if x.held and not next(x.held) then x.held = nil end
    local entries, broken = x.Frames or {}, {}
    for path, e in pairs(entries) do
        local ok, reason = pcall(CheckEntry, path, e)
        if not ok then
            -- A damaged entry of an imported frame keeps the legacy checks.
            broken[path] = x.legacy == true or type(e) == "table" and e.legacy == true
            quarantine(x, path, e, reason)
            entries[path] = nil
        end
    end
    x.Frames, x.schemaVersion = nil, nil
    for _, field in ipairs({"VisibilityDefaults", "GroupVisibility", "MouseoverGroupAreas", "displayName", "_legacyBackup"}) do
        if x[field] ~= nil then result[field], x[field] = x[field], nil end
    end
    local fresh = source.KongExtras == nil
    if fresh or x.legacy then
        addon.LegacyImport.Isolate(result, x)
        x.legacy = true
    end
    local seen, skipped, pending = {}, 0, 0
    for _, frame in pairs(result.Frames) do
        local path = keyOf(frame)
        if path then
            assert(not seen[path], "Duplicate frame path " .. path)
            seen[path] = true
            local e = entries[path]
            entries[path] = nil
            local flags, open = ImportPublic(result, frame, e, path, x, fresh, broken[path])
            skipped, pending = skipped + flags, pending + open
        end
    end
    for path, e in pairs(entries) do
        local stored = storedAt(result, path)
        if e.private and (not stored or profiles.Equal(stored, e.storedAtSave)) then
            if e.private._legacyFrame then addon.LegacyImport.Import(e.private, false) end
            table.insert(result.Frames, e.private)
        else
            hold(x, path, e)
        end
    end
    -- Keep orphaned members and areas in exchange data so deleted groups stay deleted.
    for name, members in pairs(x.privateGroups or {}) do
        if result.Groups[name] then
            for path in pairs(members) do result.Groups[name][path] = 0 end
        else
            put(x, "missingGroups", name, members)
        end
    end
    x.privateGroups = nil
    for name, area in pairs(result.MouseoverGroupAreas or {}) do
        if not result.Groups[name] then
            put(x, "missingAreas", name, area)
            result.MouseoverGroupAreas[name] = nil
        end
    end
    result._exchange = next(x) and x or nil
    return result, skipped, pending
end

-- Only the first opening of a plain legacy profile produces an import
-- summary. Review remains accessible across subsequent sessions.
local function ReportImport(source, key, result, skipped, pending)
    if not source.KongExtras then
        -- Window part defaults stay listed for review but are not a problem.
        local count = #(result._exchange.rejected or {})
        for _, entry in ipairs(addon.LegacyImport.Details(result)) do
            if entry.category ~= "Window parts" then count = count + 1 end
        end
        if count > 0 then
            Kong_Warning("Imported profile %q with %d issue(s). In /kong open Profiles > Review inactive settings.", key, count)
        end
        return
    end
    local x = result._exchange
    if skipped > 0 and not (x and x.legacy) then
        Kong_Warning("%d frame(s) use legacy flags. Only transparency is managed.", skipped)
    end
    if x and (x.held or x.rejected and not x.legacy or x.missingAreas or x.missingGroups or x.invalidEntries) then
        Kong_Warning("Some settings are inactive. Check the profile menu in /kong.")
    end
    ReportPending(pending)
end

---@param key string
---@return KongProfile|nil profile # Unsupported or rejected data stays untouched.
function profiles.Open(key)
    local source = Kong_Profiles[key]
    if profiles.IsCurrent(key) then return source end
    if key == addon.DEFAULT_PROFILE and type(source) == "table" and EmptyDefault(source) then
        source.schemaVersion = SCHEMA
        return source
    end
    if type(source) ~= "table" or source.schemaVersion ~= nil or source.version ~= ORIGINAL
        or type(source.Frames) ~= "table" or source.Groups ~= nil and type(source.Groups) ~= "table"
        or source.KongExtras ~= nil and (type(source.KongExtras) ~= "table" or source.KongExtras.schemaVersion ~= SCHEMA) then
        Kong_Warning(profiles.blocked)
        return
    end
    local ok, result, skipped, pending = pcall(import, source)
    if not ok then
        Kong_Warning("Could not open profile %q. Original data retained. %s", key, tostring(result))
        return
    end
    Kong_Profiles[key] = result
    ReportImport(source, key, result, skipped, pending)
    return result
end

-- Called only from the editor, after the user chose between two saved variants.
function profiles.ResolveHeld(profile, path, expected, restore)
    local x = profile and profile._exchange
    local held = x and x.held
    if profile ~= Kong_Profiles[Kong_Settings.profile] or not held or not expected or held[path] ~= expected then
        return false, "Profile changed. Open the profile menu again."
    end
    local function find()
        for i, record in ipairs(profile.Frames) do
            if keyOf(record) == path then return i, record end
        end
    end
    local function rebuild(current)
        local f = profiles.Copy(expected.private or current)
        if not expected.private then
            applyOptions(f, expected)
            if expected.Rules then restoreRules(f, profiles.Copy(expected.Rules)) end
        end
        assert(keyOf(f) == path)
        addon.RecordValidation.Record(f)
        return f
    end
    if restore then
        local _, current = find()
        if not current or not pcall(rebuild, current) then return false, "Re-add or repair this frame first." end
        local unloaded, reason = Kong_Unload()
        if not unloaded then return false, reason end
        local index, record = find()
        local ok, replacement = pcall(rebuild, record)
        if not index or not ok then
            addon.LoadSettings()
            return false, "Could not restore these settings."
        end
        profile.Frames[index] = replacement
    end
    held[path] = expected.previous
    if not next(held) then x.held = nil end
    if not next(x) then profile._exchange = nil end
    if restore then addon.LoadSettings() end
    return true
end

-- Repair damaged current containers separately from format conversion.
--- Repair supported native containers before binding the registry.
---@param profile KongProfile
---@param warn function
function profiles.Prepare(profile, warn)
    for _, field in ipairs({"Frames", "Groups", "MouseoverGroupAreas"}) do
        if type(profile[field]) ~= "table" and (field ~= "MouseoverGroupAreas" or profile[field] ~= nil) then
            if profile[field] ~= nil then
                if type(profile._legacyBackup) ~= "table" then
                    profile._legacyBackup = {previousBackup = profile._legacyBackup}
                end
                local backup = profile._legacyBackup
                local key = "invalid" .. field
                -- Preserve an earlier backup of the same field if it exists.
                backup[key] = {value = profile[field], previous = backup[key]}
                warn("Invalid profile %s; the original value was kept in the profile backup.", field)
            end
            profile[field] = {}
        end
    end

    local frames, slots, last, pending = profile.Frames, {}, 0, 0
    for key, frame in pairs(frames) do
        if type(key) == "number" and key >= 1 and key < math.huge and key == math.floor(key) then
            slots[#slots + 1], last = key, math.max(last, key)
            -- A previous import could skip a frame whose addon was absent.
            -- Complete just the original record, preserving the existing backup.
            if type(frame) == "table" and frame.version == ORIGINAL then
                local updated = profiles.Copy(frame)
                local ok, count = pcall(ImportFrameRules, updated)
                if ok then
                    frames[key], pending = updated, pending + count
                else
                    warn("Could not import rules for original frame %d. Its data was kept.", key)
                end
            end
        end
    end
    ReportPending(pending)
    if last ~= #slots then
        table.sort(slots)
        for position, slot in ipairs(slots) do
            if position ~= slot then frames[position], frames[slot] = frames[slot], nil end
        end
    end
end
