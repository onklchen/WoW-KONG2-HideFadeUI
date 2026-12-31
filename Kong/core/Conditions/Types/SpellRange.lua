-- Resolve spell choices and track range through events or polling.
local _, addon = ...
local Conditions, client = addon.Conditions, addon.Client
local IsSecret, PAUSED = Conditions.IsSecretValue, Conditions.PAUSED
local Range = {}
addon.SpellRange = Range

local ruleName, playerMode, petMode = "Unit in Range of Spell", "Convert Text to Spell", "Convert Text to Pet Spell"
local banks = Enum and Enum.SpellBookSpellBank
local spellBookRange = C_SpellBook and C_SpellBook.IsSpellBookItemInRange
local spellRange = C_Spell and C_Spell.IsSpellInRange
local enableRangeEvent = C_Spell and C_Spell.EnableSpellRangeCheck
local spellHasRange = C_Spell and C_Spell.SpellHasRange
local getBaseSpell = C_Spell and C_Spell.GetBaseSpell
local idForIdentifier = C_Spell and C_Spell.GetSpellIDForSpellIdentifier
local spellInfo = C_Spell and C_Spell.GetSpellInfo
local getName = C_Spell and C_Spell.GetSpellName or GetSpellInfo
local overrideSpell = C_Spell and C_Spell.GetOverrideSpell
local getSpec = C_SpecializationInfo and C_SpecializationInfo.GetSpecialization
local getSpecInfo = C_SpecializationInfo and C_SpecializationInfo.GetSpecializationInfo
local visualRange = client.isMainline and client.capabilities.secretValues and type(spellRange) == "function"
local modes = {["Auto"] = true, ["Auto: Melee"] = true, ["Auto: Ranged"] = true, [playerMode] = true}
local branches = {"harmful", "helpful"}

-- Ranked clients resolve families to the learned rank. Forever has additional
-- variants even where the spell's displayed name is the same as in Era.
local era = {
    WARRIOR = {melee = {1715}, ranged = {2480, 7918, 7919, 2764}},
    PALADIN = {ranged = {20473}, helpful = {635, 19750}},
    HUNTER = {melee = {2974, 2973}, ranged = {75, 3044}, preferRanged = true},
    ROGUE = {melee = {1752}, ranged = {2764}},
    PRIEST = {ranged = {585, 589}, helpful = {2050, 2061}, preferRanged = true},
    DRUID = {melee = {1082, 6807}, ranged = {5176, 8921}, helpful = {5185}, preferRanged = true},
    SHAMAN = {melee = {17364}, ranged = {403}, helpful = {331}, preferRanged = true},
    MAGE = {ranged = {133, 116}, helpful = {1459}, preferRanged = true},
    WARLOCK = {ranged = {686, 172, 348}, helpful = {5697}, preferRanged = true},
}
local forever = {
    HUNTER = {melee = {2974, 415335, 409691, 2973}, ranged = {75, 3044}, preferRanged = true},
    PALADIN = {melee = {679}, ranged = {1311606, 20473}, helpful = {635, 19750}},
    ROGUE = {melee = {1752}, ranged = {425012, 2764}},
}
local retail = {
    WARRIOR = {melee = {1715, 12294, 23881, 23922}, ranged = {57755}},
    PALADIN = {melee = {35395}, ranged = {20271}, helpful = {19750, 85673}},
    HUNTER = {melee = {195645}, ranged = {3044, 75}, preferRanged = true},
    ROGUE = {melee = {1752, 1329, 53}, ranged = {185763, 185565, 114014}},
    PRIEST = {ranged = {585, 589}, helpful = {2061, 21562}, preferRanged = true},
    DRUID = {melee = {5221, 33917}, ranged = {5176, 8921}, helpful = {8936}, preferRanged = true},
    SHAMAN = {melee = {17364}, ranged = {188196, 403}, helpful = {8004, 188070}, preferRanged = true},
    MAGE = {ranged = {116, 133, 30451}, helpful = {1459}, preferRanged = true},
    WARLOCK = {ranged = {686, 172, 348, 29722}, helpful = {5697}, preferRanged = true},
    MONK = {melee = {100780}, ranged = {117952}, helpful = {116670}},
    DEATHKNIGHT = {melee = {49998, 206930, 49143, 85948}, ranged = {47541, 49184, 49576}},
    DEMONHUNTER = {melee = {162243, 263642}, ranged = {185123, 204021, 473662}},
    EVOKER = {ranged = {361469, 362969}, helpful = {361469}, preferRanged = true},
}
local specs = {
    [253] = {ranged = {193455, 217200}},
    [254] = {ranged = {3044, 19434}},
    [255] = {melee = {186270, 259387}, ranged = {259495}, preferRanged = false},
    [250] = {melee = {206930}, ranged = {49576}},
    [251] = {melee = {49143, 49020}, ranged = {49184}},
    [252] = {melee = {85948, 55090}, ranged = {47541}},
    [62] = {ranged = {30451}}, [63] = {ranged = {133}}, [64] = {ranged = {116}},
    [265] = {ranged = {172}}, [266] = {ranged = {686}}, [267] = {ranged = {29722, 348}},
    [577] = {melee = {162243}},
    [581] = {melee = {263642}},
    [1480] = {ranged = {473662}, preferRanged = true},
    [65] = {preferRanged = true}, [105] = {preferRanged = true},
    [270] = {preferRanged = true}, [263] = {preferRanged = false},
}

local book, presets
-- Membership also counts consecutive unavailable Attack-only probes. Zero is active.
local consumers = setmetatable({}, {__mode = "k"})
-- Determine this on membership changes. A lone check needs neither batch
-- storage nor the extra lookups for the target and its spell.
local shareTarget = false
local function UpdateSharing()
    local first = next(consumers)
    shareTarget = first ~= nil and next(consumers, first) ~= nil
end

local pendingBook, nextBookRefresh = {}, 0
local BOOK_WINDOW = 0.1

-- One bounded recovery sequence for the shared index. Only an external
-- invalidation starts a new budget. Never keep a timer per frame or spell.
local recovery = {receivesUpdates = true, attempts = 0}
local retryDelays = {.3, 1, 2.5}
local observer
local function CancelRecovery()
    if recovery.armed then
        Conditions:CancelScheduled(recovery)
        if Conditions.UpdateListeners[recovery] then Conditions:SetSourcePolling(recovery, false) end
    end
    recovery.attempts, recovery.armed, recovery.book = 0, nil, nil
end

function Range.ObserveBook(callback)
    observer = callback
    if not observer and not next(consumers) then CancelRecovery() end
end

local function RequestRecovery(needsBook)
    if not (observer or next(consumers)) or (InCombatLockdown and InCombatLockdown()) then return end
    if needsBook then recovery.book = true end
    local delay = retryDelays[recovery.attempts + 1]
    if recovery.armed or not delay then return end
    recovery.armed, recovery.updatePeriod = true, delay
    if not Conditions:Schedule(recovery, delay, recovery.OnUpdate, true) then
        Conditions:SetSourcePolling(recovery, true)
    end
end

function Range.ReleaseUnused()
    if not next(consumers) then
        Conditions:CancelScheduled(pendingBook)
        nextBookRefresh = 0
        if not observer then CancelRecovery() end
    end
    if not next(consumers) and not addon.IsConfigPreviewActive() then
        book, presets = nil, nil
    end
end
local REFERENCE_CACHE_LIMIT = 64
local samples = setmetatable({}, {__mode = "k"})
local defaults = {harmfulEnabled = true, helpfulEnabled = false}

local function Read(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, value = pcall(fn, ...)
    if ok and not IsSecret(value) then return value end
end

local function Rank(spell)
    return spell.rank and tonumber(spell.rank:match("%d+")) or 0
end

local function SpellBook()
    if book then return book end
    book = {ids = {}, names = {}, references = {}, referenceSlots = {}, nextReferenceSlot = 1}
    local ok, entries, complete = pcall(addon.ListBookSpells, false, true)
    if not ok or IsSecret(entries) or type(entries) ~= "table" then return book end
    book.complete = complete == true and #entries > 0 and not (InCombatLockdown and InCombatLockdown())
    for _, entry in ipairs(entries) do
        if entry.id then book.ids[entry.id] = entry end
        if entry.override then book.ids[entry.override] = entry end
        if entry.name then
            local previous = book.names[entry.name]
            if not previous or Rank(entry) >= Rank(previous) then book.names[entry.name] = entry end
        end
    end
    return book
end

local function ActiveID(entry)
    local id = type(entry.override) == "number" and entry.override > 0 and entry.override or entry.id
    if not id then return end
    local active = Read(overrideSpell, id)
    return type(active) == "number" and active > 0 and active or id
end

-- Resolve a spellbook reference to its active ID and slot. Non-Retail family
-- lookups may follow a shared name, so keep them out of the exact lookup cache.
local function Resolve(value, family)
    if IsSecret(value) or (type(value) ~= "string" and type(value) ~= "number") or value == "" then return end
    local id = tonumber(value)
    local list = SpellBook()
    local cache = list.references
    if not family and cache[value] ~= nil then return cache[value] or nil end
    local entry = id and list.ids[id] or list.names[value]
    if not entry and id then
        local active = Read(overrideSpell, id)
        if active then entry = list.ids[active] end
    end
    if id and family and not client.isRetail then
        local name = entry and entry.name or Read(getName, id)
        if name then entry = list.names[name] or entry end
    end
    local resolved = entry and {id = ActiveID(entry), slot = entry.slot}
    if not family then
        local slot = list.nextReferenceSlot
        local previous = list.referenceSlots[slot]
        if previous ~= nil then cache[previous] = nil end
        list.referenceSlots[slot], cache[value] = value, resolved or false
        list.nextReferenceSlot = slot % REFERENCE_CACHE_LIMIT + 1
    end
    return resolved
end

local function SpellSides(value)
    local resolved = Resolve(value, false)
    local spell = resolved and resolved.id or tonumber(value) or value
    local harmful = Read(C_Spell and C_Spell.IsSpellHarmful, spell)
    local helpful = Read(C_Spell and C_Spell.IsSpellHelpful, spell)
    if resolved and banks and C_SpellBook then
        if harmful == nil then harmful = Read(C_SpellBook.IsSpellBookItemHarmful, resolved.slot, banks.Player) end
        if helpful == nil then helpful = Read(C_SpellBook.IsSpellBookItemHelpful, resolved.slot, banks.Player) end
    end
    if resolved then
        if harmful == nil then harmful = Read(IsHarmfulSpell, resolved.slot, "spell") end
        if helpful == nil then helpful = Read(IsHelpfulSpell, resolved.slot, "spell") end
    end
    return harmful, helpful
end
Range.SpellSides = SpellSides

-- A disabled branch on a new two-spell rule means "no restriction". A
-- single imported spell instead requires a known, applicable target side.
function Range.SingleOptions(name)
    local harmful, helpful = SpellSides(name)
    local options = {harmfulEnabled = harmful == true, helpfulEnabled = helpful == true}
    if harmful == true then options.harmful = name end
    if helpful == true then options.helpful = name end
    if not Resolve(name, false) or (not options.harmful and not options.helpful)
        or type(harmful) ~= "boolean" or type(helpful) ~= "boolean" then
        options.unassigned = name
    end
    return options
end

function Range.Options(node)
    local values = node.rangeSpells
    return type(values) == "table" and values or defaults
end

-- Missing flags enable fallback on native rules. A strict imported spell
-- must keep its original meaning even in a negated expression.
function Range.AutoEnabled(node, side)
    return not node._legacySingle and Range.Options(node)[side .. "Auto"] ~= false
end

-- Both the inspector and the runtime use the same exact lookup. A known
-- spell stays authoritative even if its range API later returns nil or false.
function Range.Selection(node, side)
    local options = Range.Options(node)
    if options.unassigned then return "unassigned" end
    if options[side .. "Enabled"] ~= true then return "disabled" end
    local value = options[side]
    if IsSecret(value) then return "unknown" end
    if not value or value == "" then return "empty" end
    local spell = Resolve(value, false)
    if spell then return "available", spell end
    if not SpellBook().complete then RequestRecovery(true); return "unknown" end
    return Range.AutoEnabled(node, side) and "auto" or "missing"
end

function Range.ValidateOptions(node)
    local values = node.rangeSpells
    if IsSecret(values) then return false, "Invalid spell range settings" end
    if values == nil then return true end
    if type(values) ~= "table" then return false, "Invalid spell range settings" end
    for _, side in ipairs(branches) do
        local auto = values[side .. "Auto"]
        if IsSecret(auto) or (auto ~= nil and type(auto) ~= "boolean") then
            return false, "Invalid " .. side .. " range fallback"
        end
        local enabled, value = values[side .. "Enabled"], values[side]
        if IsSecret(enabled) or IsSecret(value) or (enabled ~= nil and type(enabled) ~= "boolean")
            or (value ~= nil and type(value) ~= "string") then
            return false, "Invalid " .. side .. " spell range settings"
        end
    end
    local unassigned = values.unassigned
    return not IsSecret(unassigned) and (unassigned == nil or type(unassigned) == "string"),
        "Invalid legacy spell selection"
end

local function ClassSpells(class)
    if client.isRetail then return retail[class] end
    return client.isForever and forever[class] or era[class]
end

local function FormMelee()
    local form = Read(GetShapeshiftFormID)
    local forms = Enum and Enum.ShapeshiftForm
    if form == (forms and forms.Cat or 1) then return client.isRetail and {5221, 1822} or {1082} end
    if form == (forms and forms.Bear or 5) then return client.isRetail and {33917, 6807} or {6807} end
end

local function AppendProbes(spells, seen, kind, candidates)
    if not candidates then return end
    for _, seed in ipairs(candidates) do
        local spell = Resolve(seed, true)
        local key = spell and (spell.id or spell.slot)
        if key and not seen[key] then
            seen[key] = true
            local passive = Read(C_Spell and C_Spell.IsSpellPassive, spell.id)
            local info = Read(spellInfo, spell.id)
            local maximum = type(info) == "table" and info.maxRange
            local publicRange = not IsSecret(maximum) and type(maximum) == "number"
            -- Only a readable maximum can disqualify a spell on distance alone.
            if passive ~= true and not (kind == "melee" and publicRange and maximum > 8) then
                spells[#spells + 1] = spell
            end
        end
    end
end

local function ProbeList(kind, specific, general)
    local spells, seen = {}, {}
    AppendProbes(spells, seen, kind, specific)
    AppendProbes(spells, seen, kind, general)
    if kind == "melee" and not seen[6603] then
        local attack = Resolve(6603, true)
        if attack or spellRange then spells[#spells + 1] = attack or {id = 6603} end
    end
    return spells
end

-- Cache probe order until invalidation. Try spec spells first, then class spells.
-- Cat and bear replace the class melee list and override ranged preference.
local function CurrentPreset()
    if presets then return presets end
    local _, class = UnitClass("player")
    if IsSecret(class) or type(class) ~= "string" then return {}, false end
    local index = client.isRetail and Read(getSpec)
    local spec = index and Read(getSpecInfo, index)
    if client.isRetail and getSpec and getSpecInfo and (type(spec) ~= "number" or spec <= 0) then
        RequestRecovery(false)
    end
    local specific = specs[spec] or {}
    local abilities = ClassSpells(class) or {}
    local preferRanged = specific.preferRanged
    if preferRanged == nil then preferRanged = abilities.preferRanged end
    local formMelee = class == "DRUID" and FormMelee()
    if formMelee then preferRanged = false end
    presets = {preferRanged = preferRanged}
    presets.melee = ProbeList("melee", specific.melee, formMelee or abilities.melee)
    -- Stormstrike is the only classic shaman melee preset. The generic
    -- Attack fallback alone must not change the default distance.
    if class == "SHAMAN" and not client.isRetail and presets.melee[1] and presets.melee[1].id ~= 6603 then
        presets.preferRanged = false
    end
    presets.ranged = ProbeList("ranged", specific.ranged, abilities.ranged)
    presets.helpful = ProbeList("helpful", specific.helpful, abilities.helpful)
    if book and not book.complete and (C_SpellBook or GetSpellBookItemInfo) then RequestRecovery(true) end
    return presets
end

local function BooleanRange(result)
    if IsSecret(result) or type(result) == "boolean" then return result end
    if result == 1 then return true end
    if result == 0 then return false end
end

local function SlotRange(slot, pet, unit)
    local ok, result
    if spellBookRange and banks then
        ok, result = pcall(spellBookRange, slot, pet and banks.Pet or banks.Player, unit)
    elseif IsSpellInRange then
        ok, result = pcall(IsSpellInRange, slot, pet and "pet" or "spell", unit)
    end
    if ok then return BooleanRange(result) end
end

-- Numeric batch keys are the actual player spell IDs for "target". A
-- common base ID only identifies an event subscription, not a range check.
-- Normalize before sharing so nil, errors and restricted values never stick.
local function TargetSpell(id)
    return BooleanRange(spellRange(id, "target"))
end

local function Probe(spell, unit, fallbackOnNil)
    if spell.id and spellRange then
        local ok, range
        if shareTarget and unit == "target" then
            ok, range = pcall(Conditions.ReadOnce, spell.id, TargetSpell, spell.id)
        else
            ok, range = pcall(spellRange, spell.id, unit)
            if ok then range = BooleanRange(range) end
        end
        if ok and (IsSecret(range) or range ~= nil or not fallbackOnNil) then return range, spell.id end
    end
    if spell.slot then return SlotRange(spell.slot, false, unit) end
end

local function ProbePreset(spells, unit)
    if not spells then return end
    for index, spell in ipairs(spells) do
        local result, id = Probe(spell, unit)
        -- Only the first probe can drive a range watch. An event for a later spell
        -- cannot report when a higher-priority probe becomes usable again.
        -- Returning no ID keeps ReadAndTrack on its normal polling cadence.
        if IsSecret(result) or result ~= nil then
            return result, index == 1 and id or nil
        end
        -- A successful ID probe returned no answer for the sole fallback.
        -- Never slow a learned alternative, an API error or a Secret result.
        if id == 6603 and #spells == 1 and unit == "target" and book and book.complete then
            return nil, nil, true
        end
    end
end

local function TargetSide(unit)
    local attack = Read(UnitCanAttack, "player", unit)
    if attack == true then return "harmful" end
    if attack == false and Read(UnitCanAssist, "player", unit) == true then return "helpful" end
end

local function GroupRange(unit)
    if type(UnitInRange) ~= "function" then return end
    if Read(UnitInParty, unit) ~= true and not Read(UnitInRaid, unit) then return end
    local ok, result, checked = pcall(UnitInRange, unit)
    if ok and not IsSecret(checked) and checked == true then return BooleanRange(result) end
end

local function PetRange(selector, unit)
    local slot = selector:GetValue()
    if selector.paused or IsSecret(slot) then return PAUSED end
    if slot == nil or slot == Conditions.INACTIVE then return Conditions.INACTIVE end
    if type(slot) == "number" then return SlotRange(slot, true, unit) end
    return PAUSED
end

-- Only a fixed Target has the required identity and reaction notifications.
-- Losing the spellbook listener also removes the guarantee of a fresh index.
local bookWatcher = {handlesSecretEventArguments = true}
local function CanWaitForSpell(node, isTarget)
    if not isTarget then return false end
    local events = Conditions.EventListeners
    return events.SPELLS_CHANGED and events.SPELLS_CHANGED[bookWatcher]
        and events.PLAYER_TARGET_CHANGED and events.PLAYER_TARGET_CHANGED[node.Parameters[2]]
        and events.UNIT_FACTION and events.UNIT_FACTION[node]
end

local function SelectedRange(node, unit, isTarget, selection, spell)
    if selection == "disabled" then return not node._legacySingle end
    -- The cached book cannot improve during ordinary range polls. Recovery
    -- refreshes all subscribers, even those sleeping between retries.
    local waiting = selection == "unknown" and book and not book.complete
    if waiting or selection == "missing" or selection == "empty" then
        if CanWaitForSpell(node, isTarget) then return PAUSED, nil, true end
    end
    if not spell then return PAUSED end
    local result, id = Probe(spell, unit, true)
    return result, isTarget and id or nil
end

local function HelpfulRange(mode, spells, unit, isTarget)
    if mode == "Auto: Melee" then return PAUSED end
    local result, id = ProbePreset(spells, unit)
    if IsSecret(result) or result ~= nil then return result, isTarget and id or nil end
    if mode == "Auto" then return GroupRange(unit) end
    return PAUSED
end

local function HostileRange(mode, available, unit, isTarget)
    local first, second
    if mode == "Auto: Melee" then first = available.melee
    elseif mode == "Auto: Ranged" then first = available.ranged
    elseif mode == "Auto" then
        first, second = available.melee, available.ranged
        if available.preferRanged then first, second = second, first end
    else return PAUSED end
    -- Only an empty preset permits Auto to select the other distance.
    local spells = first and #first > 0 and first or second
    local result, id, attackMissing = ProbePreset(spells, unit)
    if isTarget and attackMissing then return nil, nil, false, true end
    return result, isTarget and id or nil
end

-- Missing spells must pause even under Not, including with no target.
-- Existing pet and book events wake these nodes without continuous polling.
local function SingleReady(node, selector)
    if selector.paused or selector.unavailable then return false end
    if selector.name == petMode then
        local slot = selector:GetValue()
        return not IsSecret(slot) and type(slot) == "number"
    end
    local options = Range.Options(node)
    return not options.unassigned and Resolve(options.harmful or options.helpful, false)
end

-- ReadAndTrack uses the optional spell ID to watch the target and the third
-- return to suspend polling while registered events cover all changes.
local function ReadRange(node)
    local selector, operand = node.Parameters[1], node.Parameters[2]
    local unit = operand:GetValue()
    local validUnit = not operand.paused and not IsSecret(unit) and type(unit) == "string"
    local isTarget = validUnit and operand.name == "Target" and unit == "target"
    local exists
    if isTarget then exists = Read(Conditions.ReadUnitExists, unit) end
    if node._legacySingle then
        if not validUnit or not SingleReady(node, selector) then return PAUSED, nil, true end
        if not isTarget then exists = Read(Conditions.ReadUnitExists, unit) end
        if exists == false then return false, nil, isTarget end
        if exists ~= true then return PAUSED end
    elseif isTarget and exists == false then
        local listeners = Conditions.EventListeners.PLAYER_TARGET_CHANGED
        return PAUSED, nil, listeners and listeners[operand]
    end
    if selector.paused or selector.unavailable or not validUnit then
        return PAUSED
    end
    -- Pet slots use the spellbook directly, before the player spell side checks.
    if selector.name == petMode then return PetRange(selector, unit) end

    if not isTarget and not node._legacySingle then exists = Read(Conditions.ReadUnitExists, unit) end
    if exists ~= true then return PAUSED end
    local side
    if shareTarget and isTarget then side = Conditions.ReadOnce(TargetSide, TargetSide, unit)
    else side = TargetSide(unit) end
    if not side then return PAUSED end
    local mode = selector.name
    if mode == playerMode then
        local selection, spell = Range.Selection(node, side)
        if selection ~= "auto" then return SelectedRange(node, unit, isTarget, selection, spell) end
        -- Reuse the complete Auto path without ever changing the saved selector.
        mode = "Auto"
    end
    local available = CurrentPreset()
    if side == "helpful" then return HelpfulRange(mode, available.helpful, unit, isTarget) end
    return HostileRange(mode, available, unit, isTarget)
end

local subscriptions, watched = {}, {}
local eventFrame, eventRegistered, eventUnavailable
local eventScratch = {}
local EVENT_CHECK_PERIOD = 1
local RANGE_EVENT = "SPELL_RANGE_CHECK_UPDATE"

local function BaseSpellID(id)
    local base = Read(getBaseSpell, id)
    if type(base) == "number" and base > 0 then return base end
    return id
end

local function Unwatch(node)
    local state = watched[node]
    if not state then return end
    local subscription = state.subscription
    local proofs = subscription.proofs
    if proofs and proofs[state.spell] == state then proofs[state.spell] = false end
    watched[node], subscription.nodes[node] = nil, nil
    if next(subscription.nodes) then return end
    subscriptions[subscription.id] = nil
    pcall(enableRangeEvent, subscription.id, false)
    if not next(subscriptions) and eventRegistered then
        eventFrame:UnregisterEvent(RANGE_EVENT)
        eventRegistered = false
    end
end

-- One native timer per cadence. Keep the engine driver as a fallback on
-- clients without cancellable tickers. Never store a protected range value.
local pools, polling = {}, {}
local tickerUnavailable
local function LeavePool(node)
    local pool = polling[node]
    if not pool then return end
    pool.nodes[node], polling[node] = nil, nil
    if not next(pool.nodes) then
        -- Keep the two small scratch buffers across target churn, never
        -- the cancelled timer or any rule. Late callbacks check identity.
        local timer = pool.timer
        pool.timer = nil
        timer:Cancel()
    end
end

local function PollNode(node)
    local ok, err = pcall(node.SetValue, node)
    if not ok then
        LeavePool(node)
        Conditions:SetPolling(node, true)
        if not IsSecret(err) then geterrorhandler()(err) end
    end
end

-- A callback can remove the next member. Snapshot only when multiple
-- rules are active and recheck ownership before touching each one.
local function PollRange(pool)
    local list = pool.list
    local n = 0
    for node in pairs(pool.nodes) do n = n + 1; list[n] = node end
    for i = 1, n do
        local node = list[i]
        list[i] = nil
        if polling[node] == pool then PollNode(node) end
    end
end

local function SetCadence(node, enabled, period)
    local current = polling[node]
    local interval = period or node.updatePeriod
    if enabled and current and current.period == interval then return end
    LeavePool(node)
    if enabled and not tickerUnavailable and C_Timer and type(C_Timer.NewTicker) == "function" then
        local pool = pools[interval]
        if not pool then
            pool = {period = interval, nodes = {}, list = {}}
            pools[interval] = pool
        end
        if not pool.timer then
            local ok, timer
            ok, timer = pcall(C_Timer.NewTicker, interval, function()
                if not timer or pool.timer ~= timer then return end
                if shareTarget then Conditions.WithReadBatch(PollRange, pool)
                else PollNode(next(pool.nodes)) end
            end)
            if ok and timer and timer.Cancel then pool.timer = timer
            else tickerUnavailable = true end
        end
        if pool.timer then
            pool.nodes[node], polling[node] = true, pool
            enabled = false
        end
    end
    Conditions:SetPolling(node, enabled, period)
end

-- Recheck subscribed nodes against the range event. ReadAndTrack compares the
-- public event value with a fresh probe before relaxing the polling interval.
local function OnRangeEvent(_, _, identifier, inRange, checksRange)
    if IsSecret(identifier) then return end
    local id
    if type(identifier) == "number" then id = identifier
    elseif type(identifier) == "string" then id = tonumber(identifier) or Read(idForIdentifier, identifier) end
    if type(id) ~= "number" or id <= 0 or id ~= id then return end
    local subscription = subscriptions[id] or subscriptions[BaseSpellID(id)]
    if not subscription or subscription.enabling then return end

    -- Snapshot membership before SetValue can change it. Keep this scratch array
    -- out of nested dispatches and recheck each subscription before use.
    local nodes = eventScratch or {}
    eventScratch = nil
    for node in pairs(subscription.nodes) do nodes[#nodes + 1] = node end
    local valid = not IsSecret(checksRange) and checksRange == true
        and not IsSecret(inRange) and type(inRange) == "boolean"
    for index, node in ipairs(nodes) do
        local state = watched[node]
        if state and state.subscription == subscription then
            state.inEvent = true
            state.eventValue = nil
            if valid then state.eventValue = inRange end
            local ok, problem = pcall(node.SetValue, node)
            state.inEvent, state.eventValue = nil, nil
            if not ok then
                Unwatch(node)
                SetCadence(node, true)
                if type(geterrorhandler) == "function" then geterrorhandler()(problem) end
            end
        end
    end
    for index = #nodes, 1, -1 do nodes[index] = nil end
    eventScratch = nodes
end

local function Watch(node, id)
    local state = watched[node]
    if state and state.spell == id then return state end
    Unwatch(node)
    if eventUnavailable or type(enableRangeEvent) ~= "function" or type(id) ~= "number" or id <= 0 or id ~= id
        or not Conditions:IsActive(node) or Read(spellHasRange, id) ~= true then return end
    local base = BaseSpellID(id)
    local subscription = subscriptions[base]
    if not subscription then
        if not eventFrame then
            eventFrame = CreateFrame("Frame")
            eventFrame:SetScript("OnEvent", function(...)
                Conditions.WithReadBatch(OnRangeEvent, ...)
            end)
        end
        if not eventRegistered then
            local ok, result = pcall(eventFrame.RegisterEvent, eventFrame, RANGE_EVENT)
            if not ok or result == false then
                eventUnavailable = true
                return
            end
            eventRegistered = true
        end
        subscription = {id = base, nodes = {}, enabling = true}
        subscriptions[base] = subscription
        local ok = pcall(enableRangeEvent, base, true)
        subscription.enabling = nil
        if not ok then
            subscriptions[base] = nil
            if not next(subscriptions) then eventFrame:UnregisterEvent(RANGE_EVENT); eventRegistered = false end
            return
        end
    end
    state = {subscription = subscription, spell = id}
    subscription.nodes[node], watched[node] = true, state
    return state
end

-- Only the original event recipient can vouch for a late join. Keep one
-- live witness per actual spell, never a cache of range answers.
local function CanInherit(node)
    local listeners = Conditions.EventListeners
    local spec = listeners.PLAYER_SPECIALIZATION_CHANGED
    return CanWaitForSpell(node, node.Parameters[2].name == "Target")
        and listeners.PLAYER_TARGET_CHANGED[node]
        and (not client.isMainline or spec and spec[node])
end

-- Revoke all direct witnesses together, including potential replacements.
local function Revoke(sub)
    sub.proofs = nil
    sub.generation = (sub.generation or 0) + 1
end

-- Search only on the next join after a donor leaves. Bulk teardown stays linear.
local function Witness(sub, spell)
    local proofs = sub.proofs
    if not proofs then return end
    -- False marks a departed witness. An unrelated override cannot consume it.
    if proofs[spell] == false then
        proofs[spell] = nil
        for other in pairs(sub.nodes) do
            local candidate = watched[other]
            if candidate.direct and candidate.direct == sub.generation and candidate.spell == spell
                and candidate.confirmed and CanInherit(other) then
                proofs[spell] = candidate
                break
            end
        end
    end
    return proofs[spell]
end

local function ResetConfirmation(state)
    Revoke(state.subscription)
    state.confirmed = false
end

local function ConfirmRange(node, state, result)
    local sub = state.subscription
    if state.inEvent then
        if state.eventValue == result then
            state.confirmed = true
            if CanInherit(node) then
                sub.generation = sub.generation or 1
                state.direct = sub.generation
                sub.proofs = sub.proofs or {}
                if not sub.proofs[state.spell] then sub.proofs[state.spell] = state end
            end
        else
            ResetConfirmation(state)
        end
    elseif state.lastResult == nil then
        -- A shared base ID can cover different overrides. Compare actual IDs
        -- and the new rule's own public sample before changing its cadence.
        local proof = Witness(sub, state.spell)
        if proof and proof.spell == state.spell and not proof.inEvent then
            if proof.lastResult ~= result then
                Revoke(sub)
            elseif proof.confirmed and CanInherit(node) then
                state.confirmed = true
            end
        end
    elseif state.lastResult ~= result then
        ResetConfirmation(state)
    end
    state.lastResult = result
end

-- If the client refused SPELLS_CHANGED, ordinary probes must also
-- refresh the shared index. Keep this recovery bounded across all frames.
local refreshWithoutEvent
local function ReadAndTrack(node)
    if refreshWithoutEvent and GetTime() >= refreshWithoutEvent then
        book, presets = nil, nil
        refreshWithoutEvent = GetTime() + EVENT_CHECK_PERIOD
    end
    pendingBook[node] = nil
    local result, id, waitForEvent, attackMissing = ReadRange(node)
    if not Conditions:IsActive(node) then return result end
    local state, secret = nil, IsSecret(result)
    if not secret and type(result) == "boolean" and id then state = Watch(node, id)
    else Unwatch(node) end
    if state then ConfirmRange(node, state, result) end
    -- Missing range support has no reliable wake event. Keep a slow retry
    -- after three misses. Any usable answer resumes the normal watch policy.
    local misses = attackMissing and math.min(3, (consumers[node] or 0) + 1) or 0
    consumers[node] = misses
    local slow = misses == 3 or (state and state.confirmed)
    SetCadence(node, not waitForEvent and (secret or result ~= Conditions.INACTIVE), slow and EVENT_CHECK_PERIOD or nil)
    return result
end

function Conditions.IsVisualSpellRange(node)
    if not visualRange or not node or node.name ~= ruleName then return false end
    local args = node.Parameters or {}
    return args[1] and modes[args[1].name] == true and args[2] and args[2].name == "Target"
end

function Conditions.SpellRangeMode(node)
    local sample = samples[node]
    return sample and sample.mode
end

function Conditions.ReadVisualSpellRange(node)
    if samples[node] and Conditions.IsVisualSpellRange(node) then
        local result = ReadRange(node)
        return result
    end
end

local function Call(node)
    local result = ReadAndTrack(node)
    if IsSecret(result) or result == nil then return PAUSED end
    return result
end

local function SetValue(node, value)
    local base, sample = Conditions.BaseParameter.SetValue, samples[node]
    if not sample or not Conditions.IsVisualSpellRange(node) then return base(node, value) end
    if node.Parameters[2].paused or node.Parameters[2].unavailable then value = PAUSED end
    local result = value
    local suppliedSecret = IsSecret(value)
    if not suppliedSecret and value == nil then
        local ok, outcome = pcall(ReadAndTrack, node)
        if ok then result = outcome end
    elseif not suppliedSecret and value == PAUSED then
        Unwatch(node)
    end
    local previous, ordinary = sample.mode, PAUSED
    if IsSecret(result) then sample.mode = "secret"
    elseif type(result) == "boolean" then sample.mode, ordinary = nil, result
    else sample.mode = "invalid" end
    local applied = base(node, ordinary)
    if previous ~= sample.mode or sample.mode == "secret" then
        addon.SecretAlpha.OnRangeSample(node, previous, sample.mode, result)
    end
    return applied
end

local events = {"PLAYER_ENTERING_WORLD", "UPDATE_SHAPESHIFT_FORM",
    "UNIT_FACTION", "UNIT_PET", "PLAYER_REGEN_ENABLED", "PLAYER_TARGET_CHANGED", "PLAYER_EQUIPMENT_CHANGED"}
if client.isMainline then
    events[#events + 1] = "PLAYER_SPECIALIZATION_CHANGED"
    events[#events + 1] = "UPDATE_OVERRIDE_ACTIONBAR"
end

-- One sample per dispatch, shared by every active range rule. A nil ID is
-- normal outside a form. Failed or restricted reads break the comparison.
local lastSlot, lastForm
local function FormChanged()
    local slot = Read(GetShapeshiftForm)
    local ok, id = pcall(GetShapeshiftFormID)
    if type(slot) ~= "number" or not ok or IsSecret(id)
        or (type(id) ~= "number" and not (slot == 0 and id == nil)) then
        lastSlot, lastForm = nil, nil
        return true
    end
    if slot == lastSlot and id == lastForm then
        return false
    end
    lastSlot, lastForm = slot, id
    return true
end

local function Invalidate(event)
    if event == "activate" or event == "PLAYER_ENTERING_WORLD" then lastSlot, lastForm = nil, nil end
    -- Active subscriptions own their index. Opening the editor in combat
    -- must not discard a complete book and interrupt an existing fallback.
    if event == "editor" and next(consumers) then return end
    CancelRecovery()
    presets = nil
    if event == "PLAYER_REGEN_ENABLED" and book and book.complete then
        -- Recheck overrides after combat while keeping a readable pre-combat index.
        for value in pairs(book.references) do book.references[value] = nil end
        for slot in pairs(book.referenceSlots) do book.referenceSlots[slot] = nil end
        book.nextReferenceSlot = 1
    else
        book = nil
    end
    return true
end
Range.Invalidate = Invalidate

local retried = setmetatable({}, {__mode = "k"})

-- Do not spend the one retry on an empty or restricted book. Reuse the
-- active range subscription and never poll just to resolve an import.
local function RetrySingle(node)
    local options = node.rangeSpells
    if not node._legacySingle or not options or not options.unassigned or retried[node] then return end
    if not SpellBook().complete then return end
    node.rangeSpells = Range.SingleOptions(options.unassigned)
    retried[node] = addon.ProfileData.Copy(node.rangeSpells)
end

function Range.ResolvedOptions(node)
    return retried[node]
end
local function FlushBook()
    nextBookRefresh = GetTime() + BOOK_WINDOW
    for node in pairs(pendingBook) do
        pendingBook[node] = nil
        if consumers[node] then
            local ok, err = pcall(node.SetValue, node)
            if not ok and not IsSecret(err) then geterrorhandler()(err) end
        end
    end
end

local function FlushDeferredBook()
    Conditions.WithReadBatch(FlushBook)
end

-- A retry and an event both refresh subscribers, but only a real event
-- may reset the retry budget. Preserve a complete book for spec-only retries.
local function RefreshConsumers()
    for node in pairs(consumers) do
        RetrySingle(node)
        local state = watched[node]
        if state then ResetConfirmation(state) end
        pendingBook[node] = true
    end
    local delay = nextBookRefresh - GetTime()
    if delay > 0 and Conditions:Schedule(pendingBook, delay, FlushDeferredBook, true) then return end
    Conditions:CancelScheduled(pendingBook)
    FlushBook()
end

function bookWatcher:OnEvent()
    Invalidate("SPELLS_CHANGED")
    RefreshConsumers()
end

local function RetryInputs()
    if recovery.book then book = nil end
    recovery.book, presets = nil, nil
    if next(consumers) then RefreshConsumers() end
    if observer then observer() end
end

function recovery.OnUpdate()
    if not recovery.armed then return end
    if Conditions.UpdateListeners[recovery] then Conditions:SetSourcePolling(recovery, false) end
    recovery.armed = nil
    if InCombatLockdown and InCombatLockdown() then return end
    recovery.attempts = recovery.attempts + 1
    Conditions.WithReadBatch(RetryInputs)
end

Conditions:RegisterParameter(ruleName, {
    version = 3, combatSensitive = false, type = "Truth", category = "Unit",
    receivesUpdates = true,
    Events = events, recheckOnSecretEvent = true, ParameterTypes = {{"Spell", "Pet Spell"}, "Unit"},
    SetValue = visualRange and SetValue or nil,
    SetInactive = function(node)
        LeavePool(node)
        return Conditions.BaseParameter.SetInactive(node)
    end,
    OnActivate = function(node)
        if not next(consumers) then
            Invalidate("activate")
            if not Conditions:RegisterEvent("SPELLS_CHANGED", bookWatcher) then
                refreshWithoutEvent = GetTime() + EVENT_CHECK_PERIOD
            end
        end
        consumers[node] = 0
        UpdateSharing()
        if visualRange then samples[node] = {} end
    end,
    OnDeactivate = function(node)
        samples[node], consumers[node], pendingBook[node] = nil, nil, nil
        UpdateSharing()
        if not next(consumers) then
            Conditions:UnregisterEvent("SPELLS_CHANGED", bookWatcher)
            refreshWithoutEvent = nil
        end
        LeavePool(node)
        Unwatch(node)
        Range.ReleaseUnused()
    end,
    Init = function(node, create) node:SetParameter(2, create("Target")) end,
    Call = Call,
    IsValid = Range.ValidateOptions,
    OnEvent = function(node, event, unit)
        if event == "PLAYER_TARGET_CHANGED" then
            -- The Target operand fires even when the token is unchanged.
            -- Reset the cadence independently of listener dispatch order.
            local operand = node.Parameters[2]
            if operand.name ~= "Target" then return end
            local listeners = Conditions.EventListeners[event]
            if listeners and listeners[operand] then
                local state = watched[node]
                if state and state.confirmed then
                    ResetConfirmation(state)
                    SetCadence(node, true)
                end
                return
            end
        elseif event == "UNIT_FACTION" then
            local wanted = node.Parameters[2]:GetValue()
            if IsSecret(unit) or IsSecret(wanted) or unit ~= wanted then return end
        elseif event == "UNIT_PET" then
            if node.Parameters[1].name ~= petMode or IsSecret(unit) or unit ~= "player" then return end
        else
            if event == "PLAYER_SPECIALIZATION_CHANGED" and (IsSecret(unit) or unit ~= "player") then return end
            if event == "UPDATE_SHAPESHIFT_FORM" and not Conditions.ReadOnce(FormChanged, FormChanged) then return end
            -- Invalidate once per dispatch. Two specialization events can
            -- have the same timestamp and still describe different spells.
            Conditions.ReadOnce(Invalidate, Invalidate, event)
        end
        local state = watched[node]
        if state then ResetConfirmation(state) end
        -- RefreshAll evaluates this node after the combat event.
        if event ~= "PLAYER_REGEN_ENABLED" then node:SetValue() end
    end,
})
