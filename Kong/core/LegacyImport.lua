-- Translate shared 1.6a records on copies. The original expression follows
-- its trigger through sorting and fade edits, never a frame slot number.
local _, A = ...
local P, Conditions = A.ProfileData, A.Conditions
local Legacy = {}
A.LegacyImport = Legacy
local playerSpell, petSpell = "Convert Text to Spell", "Convert Text to Pet Spell"
local range, hover = "Unit in Range of Spell", "Frame has Mouse Focus"
local logical = {Condition = true, And = true, Or = true, Not = true}

local function Operand(node, index)
    return type(node) == "table" and type(node.Parameters) == "table" and node.Parameters[index] or nil
end

local function Literal(node, depth)
    if type(node) ~= "table" or depth > 64 then return end
    if node.name == "User-Entered Text" and type(node.value) == "string" then return node.value end
    if node.name == "Combine Text" then
        local a, b = Literal(Operand(node, 1), depth + 1), Literal(Operand(node, 2), depth + 1)
        if a and b then return a .. b end
    end
end

local function SingleSpell(node, info)
    local selector = Operand(node, 1)
    if not selector or (selector.name ~= playerSpell and selector.name ~= petSpell) then
        return "Unknown spell selector"
    end
    local name = Literal(Operand(selector, 1), 0)
    if not name or not name:find("%S") then return "Spell name is not constant" end
    node._legacySingle = true
    if selector.name == playerSpell then
        selector.Parameters = {}
        node.rangeSpells = A.SpellRange.SingleOptions(name)
        if node.rangeSpells.unassigned then info.pending = name end
    else
        local ok, slot = pcall(A.FindSpellSlot, name, true)
        if not ok or Conditions.IsSecretValue(slot) or not slot then info.pet = name end
    end
end

local function FixedThreshold(node)
    return node and node.name == "User-Entered Number" and type(node.value) == "number"
        and node.value >= 0 and node.value <= 100
end

-- Static limits are independent of whether the current character has a
-- particular pet or resource. A missing runtime value can recover on events.
local function Resource(node, info, booleanPath)
    local power = node.name ~= "Unit Health is Low"
    local unit = Operand(node, power and 2 or 1)
    local kind = power and Operand(node, 1)
    local def = kind and Conditions.Parameters[kind.name]
    if power and (not def or not A.Client.SupportsPower(def.value)) then
        return "Unsupported resource " .. tostring(kind and kind.name)
    end
    node._legacyRequired = true
    if not A.Client.isMainline then return end
    if not unit or (unit.name ~= "Player" and (power or unit.name ~= "Pet")) then
        return "Unsupported unit for " .. node.name
    end
    if def and Conditions.IsPublicSecondaryPowerType(def.value) then return end
    if node.name == "Unit Power" or node.name == "Unit Power (Percent)" then
        return "Numeric primary power is restricted"
    end
    local limit = Operand(node, power and 3 or 2)
    if not booleanPath or not FixedThreshold(limit) then
        return "Requires a fixed 0-100 threshold in a Boolean expression"
    end
    info.secrets = info.secrets + 1
end

local resources = {["Unit Health is Low"] = true, ["Unit Power is Low"] = true,
    ["Unit Power"] = true, ["Unit Power (Percent)"] = true}

local function Inspect(node, info, booleanPath)
    local name = node.name
    if name == playerSpell or name == petSpell then return "Spell slots cannot be compared or tracked" end
    if name == range then
        local reason = SingleSpell(node, info)
        if reason then return reason end
        if Conditions.IsVisualSpellRange(node) then
            if not booleanPath then return "Protected range outside Boolean logic" end
            info.secrets = info.secrets + 1
        end
    elseif resources[name] then
        return Resource(node, info, booleanPath)
    elseif A.Client.isMainline and (name == "Unit Health Maximum" or name == "Unit Power Maximum") then
        local unit = Operand(node, name == "Unit Health Maximum" and 1 or 2)
        if not unit or (unit.name ~= "Player" and not (unit.name == "Convert Text to Unit"
            and Literal(Operand(unit, 1), 0) == "player")) then return "Maximum values require Player" end
    elseif name == "Frame Is Visible" then
        info.approx = "Uses actual visibility and effective alpha"
    elseif name == "Division" then
        local divisor = Operand(node, 2)
        if divisor and divisor.name == "User-Entered Number" and divisor.value == 0 then return "Division by zero" end
    end
end

local function Matches(kind, actual)
    if kind == "Any" or kind == actual then return true end
    if type(kind) == "table" then
        for _, name in ipairs(kind) do if name == actual then return true end end
    end
end

-- Walk the complete expression. An unsupported operand invalidates its
-- enclosing rule, including under Not and inside arithmetic or events.
local function Visit(node, info, kind, booleanPath, depth)
    if type(node) ~= "table" or depth > 64 then return "Missing or too deeply nested operand" end
    local def = Conditions:DefinitionFor(node)
    if not def or def.unavailable or def.unavailableOnClient or not Matches(kind, def.type) then
        return "Unavailable or incompatible operand " .. tostring(node.name)
    end
    -- Mirror the engine's serialized shape without changing the source.
    node.Parameters = node.Parameters or {}
    if not def.isUserEntered then node.value = nil end
    if def.isUserEntered and type(node.value) ~= (def.type == "Number" and "number" or "string") then
        return "Invalid literal in " .. node.name
    end
    if node.name == "Unit is Mounted" then node._check = nil end
    local reason = Inspect(node, info, booleanPath)
    if reason then return reason end
    for i, expected in ipairs(def.ParameterTypes or {}) do
        if node.name ~= range or i ~= 1 then
            reason = Visit(Operand(node, i), info, expected, booleanPath and logical[node.name], depth + 1)
            if reason then return reason end
        end
    end
end

local function Map(trigger, source)
    local root = P.Copy(source)
    local info = {source = source, secrets = 0}
    if root.name == "Condition" then info.reason = Visit(root, info, "Truth", true, 0)
    else info.reason = "Expected a Condition root" end
    trigger.Condition, trigger._legacy = root, info
end

local function IsHover(trigger)
    local first = Operand(trigger.Condition, 1)
    return first and first.name == hover
end

-- Count potential protected inputs before activating any rule. Imported
-- combinations cannot use the native fallback that omits competing leaves.
local function Classify(frame)
    local secrets, usable, blocked = 0, false, false
    for _, t in ipairs(frame) do
        local info = t._legacy
        if info and not info.reason then secrets = secrets + info.secrets end
    end
    for _, t in ipairs(frame) do
        local info = t._legacy
        if info then
            local reason = info.reason
            if not reason and secrets > 1 and info.secrets > 0 then reason = "Multiple protected inputs on this frame" end
            info.blocked = reason
            t.Condition._legacyPause = reason and true or nil
            info.expected = not P.Equal(t.Condition, info.source) and P.Copy(t.Condition) or nil
        end
        if not IsHover(t) then
            if info and info.blocked then blocked = true else usable = true end
        end
    end
    -- A generated mouseover must not turn a rejected frame into hover-only.
    frame._legacyBlocked = blocked and not usable or nil
end

-- Only fresh 1.6a records acquire these defaults. The original public
-- overrideAlpha survives separately, even after the private switch changes.
local function WindowOption(frame)
    local path = A.FramePath.Key(frame.index)
    local name = path and path:match('^%["(%w+)"%]$')
    if not name then return end
    return A.WindowParts.Option(name), A.DetailsProvider.WindowID(name)
end

function Legacy.WindowDefaults(frame)
    local option = WindowOption(frame)
    if option and frame[option] == nil then frame[option] = true end
    local flags = frame._legacyFlags
    if flags and type(flags.overrideAlpha) == "boolean" and frame.detailsOverrideAlpha == nil then
        frame.detailsOverrideAlpha = flags.overrideAlpha
    end
end

function Legacy.Import(frame, fresh)
    for _, t in ipairs(frame) do
        if fresh then Map(t, t.Condition)
        elseif t._legacy then Map(t, t._legacy.source) end
    end
    Classify(frame)
end

local function Strip(node)
    node._legacySingle, node._legacyRequired, node._legacyPause = nil, nil, nil
    for _, child in ipairs(node.Parameters or {}) do Strip(child) end
end

-- Only an assignment made by the range watcher may advance this baseline.
-- The book may already be restricted or empty again at checkpoint time.
local function UpdateResolved(live, expected)
    if not expected then return end
    local options = A.SpellRange.ResolvedOptions(live)
    if options then expected.rangeSpells = P.Copy(options) end
    for i, child in ipairs(live.Parameters or {}) do UpdateResolved(child, Operand(expected, i)) end
end

function Legacy.Snapshot(live, saved)
    local info = saved._legacy
    if info and info.pending then UpdateResolved(live.Condition, info.expected) end
end

local function Unchanged(t)
    local info = t._legacy
    return t.visibilityAction ~= "hide" and not t.KongConfigTree and P.Equal(t.Condition, info.expected or info.source)
end

function Legacy.Reconcile(frame)
    local found = frame._legacyBlocked
    for _, t in ipairs(frame) do
        if t._legacy then
            found = true
            if not Unchanged(t) then
                Strip(t.Condition)
                t._legacy = nil
            end
        end
    end
    if found then Classify(frame) end
end

function Legacy.Public(t)
    local result = {Condition = P.Copy(t._legacy.source)}
    for k, v in pairs(t) do
        if k ~= "Condition" and k ~= "_legacy" and k ~= "KongConfigRuleID" and k ~= "KongConfigLegacyShow" then
            result[k] = P.Copy(v)
        end
    end
    return result
end

local function RejectInvalid(profile, x)
    for i, f in pairs(profile.Frames) do
        if type(i) ~= "number" or i < 1 or i % 1 ~= 0 or not pcall(A.RecordValidation.Record, f)
            or not A.FramePath.Key(f.index) then
            x.rejected = x.rejected or {}
            table.insert(x.rejected, f)
            profile.Frames[i] = nil
        end
    end
end

-- Compare aliases by parsed path. Keep extra copies outside the public
-- list so a later deletion can never resurrect an archived variant.
function Legacy.Isolate(profile, x)
    RejectInvalid(profile, x)
    local first, duplicates, original = {}, {}, {}
    for i, f in pairs(profile.Frames) do
        local path = type(f) == "table" and A.FramePath.Key(f.index)
        if path then
            original[f], f.index = f.index, path
            if first[path] then
                local entry = duplicates[path] or {copies = {}}
                duplicates[path] = entry
                local base = profile.Frames[first[path]]
                if not P.Equal(base, f) then entry.conflict = true end
                table.insert(entry.copies, f)
                profile.Frames[i] = nil
            else first[path] = i end
        end
    end
    for path, entry in pairs(duplicates) do
        if entry.conflict then
            table.insert(entry.copies, profile.Frames[first[path]])
            profile.Frames[first[path]] = nil
        end
        for _, archived in ipairs(entry.copies) do archived.index = original[archived] end
        x.legacyDuplicates = x.legacyDuplicates or {}
        entry.previous = x.legacyDuplicates[path]
        x.legacyDuplicates[path] = entry
    end
    for name, members in pairs(profile.Groups) do
        if type(members) == "table" then
            local canonical = {}
            for key, value in pairs(members) do canonical[A.FramePath.Key(key) or key] = value end
            profile.Groups[name] = canonical
        end
    end
end

function Legacy.Details(profile)
    local list = {}
    local function Add(path, index, kind, reason)
        list[#list + 1] = {label = tostring(path) .. (index and (" / rule " .. index) or ""),
            category = kind, detail = reason, help = reason}
    end
    local x = profile._exchange
    for path, entry in pairs(x and x.legacyDuplicates or {}) do
        Add(path, nil, "Duplicates", entry.conflict and "Conflicting versions archived" or "Identical copies archived")
    end
    for _, f in pairs(profile.Frames or {}) do
        if type(f) == "table" and f._legacyFrame then
            local option, details = WindowOption(f)
            if option and f[option] ~= nil then
                local label = option == "linkChatParts" and "Link Chat Parts" or details and "Link Details! Parts" or "Link Meter Windows"
                Add(f.index, nil, "Window parts", label .. " defaults to on for imported windows. Explicit choices are kept.")
            end
            local flags = f._legacyFlags
            if flags and flags.overrideAlpha ~= nil then
                local note = "Legacy overrideAlpha is preserved only."
                if type(flags.overrideAlpha) == "boolean" and f.detailsOverrideAlpha ~= nil then
                    note = "Imported overrideAlpha as Override Alpha Control. When enabled, Kong wins rather than taking the lower of both values as Legacy Kong did. The original flag is retained for exchange."
                end
                Add(f.index, nil, "Legacy alpha", note)
            end
            if flags and flags.hideAtZeroAlpha ~= nil then
                Add(f.index, nil, "Legacy flags", "Forced hiding is preserved only.")
            end
            for i, t in ipairs(f) do
                local info = type(t) == "table" and t._legacy
                if info then
                    if info.blocked then Add(f.index, i, "Paused", info.blocked)
                    elseif info.approx then Add(f.index, i, "Approximate", info.approx)
                    elseif info.pending or info.pet then Add(f.index, i, "Spell check", "Unavailable at import: " .. (info.pending or info.pet)) end
                end
            end
        end
    end
    return list
end
