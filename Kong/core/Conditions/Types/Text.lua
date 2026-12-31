-- Convert text to unit and spell inputs and visit spellbook slots.
local _, addon = ...
local Conditions = addon.Conditions

local CATEGORY = "Text"
local IsSecret = Conditions.IsSecretValue

local function VisitPlayerLines(bank, visit)
    local count = C_SpellBook.GetNumSpellBookSkillLines()
    if IsSecret(count) or type(count) ~= "number" then return nil, false end
    local complete = true
    for line = 1, count do
        local info = C_SpellBook.GetSpellBookSkillLineInfo(line)
        if not info then
            complete = false
        elseif not info.offSpecID or info.offSpecID == 0 then
            for slot = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
                local result = visit(slot, bank, true)
                if result then return result end
            end
        end
    end
    return nil, complete
end

local function LegacyPlayerSlots()
    if not GetNumSpellTabs or not GetSpellTabInfo then return 0, true end
    local tabs = GetNumSpellTabs()
    if tabs and tabs > 0 then
        local _, _, offset, count = GetSpellTabInfo(tabs)
        if IsSecret(offset) or IsSecret(count) then return nil, false end
        return (offset or 0) + (count or 0), type(offset) == "number" and type(count) == "number"
    end
    return 0, true
end

-- Pet banks and the legacy player book use a contiguous slot range.
local function VisitSlots(last, bank, modern, complete, visit)
    if IsSecret(last) or type(last) ~= "number" then return nil, false end
    for slot = 1, last do
        local result = visit(slot, bank, modern)
        if result then return result end
    end
    return nil, complete
end

-- A truthy visitor result ends the search. Only exhaustion returns scan completeness.
local function VisitSpellSlots(pet, visit)
    local banks = C_SpellBook and C_SpellBook.GetSpellBookItemName and Enum and Enum.SpellBookSpellBank
    if banks then
        local bank = pet and banks.Pet or banks.Player
        if not pet then return VisitPlayerLines(bank, visit) end
        -- A missing modern pet count leaves the scan incomplete. The legacy
        -- path below converts nil to zero and reports a complete empty scan.
        return VisitSlots(C_SpellBook.HasPetSpells(), bank, true, true, visit)
    end
    if not GetSpellBookItemInfo then return nil, false end
    if pet then return VisitSlots(HasPetSpells() or 0, "pet", false, true, visit) end
    local last, complete = LegacyPlayerSlots()
    return VisitSlots(last, "spell", false, complete, visit)
end

local function SpellIDs(slot, bank, modern)
    if modern then
        if type(C_SpellBook.GetSpellBookItemType) ~= "function" or not Enum.SpellBookItemType then return end
        local kind, base, override = C_SpellBook.GetSpellBookItemType(slot, bank)
        if IsSecret(kind) or IsSecret(base) or IsSecret(override) then return end
        if kind == Enum.SpellBookItemType.Spell or kind == Enum.SpellBookItemType.PetAction and type(override) == "number" then
            return kind == Enum.SpellBookItemType.Spell and base or override, override
        end
        return nil, nil, true, kind == nil
    end
    local kind, id = GetSpellBookItemInfo(slot, bank)
    if IsSecret(kind) or IsSecret(id) then return nil, nil, true, true end
    if kind == "SPELL" or kind == "PETACTION" then return id end
    return nil, nil, true, kind == nil
end

local function SpellName(slot, bank, modern, id)
    if modern then return C_SpellBook.GetSpellBookItemName(slot, bank) end
    if type(GetSpellBookItemName) == "function" then return GetSpellBookItemName(slot, bank) end
    if id and GetSpellInfo then return GetSpellInfo(id) end
end

local function FindSpellSlot(value, pet)
    if IsSecret(value) or type(value) ~= "string" or value == "" then return nil end
    local id = value:match("^%d+$") and tonumber(value)
    local find = C_SpellBook and C_SpellBook.FindSpellBookSlotForSpell
    if id and find and Enum and Enum.SpellBookSpellBank then
        local ok, slot, bank = pcall(find, id, false, false, false, false)
        local expected = pet and Enum.SpellBookSpellBank.Pet or Enum.SpellBookSpellBank.Player
        if ok and not IsSecret(slot) and not IsSecret(bank) and type(slot) == "number" and slot > 0 and bank == expected then
            return slot
        end
    end
    local slot = VisitSpellSlots(pet, function(slot, bank, modern)
        local base, override
        if id or not modern then base, override = SpellIDs(slot, bank, modern) end
        if id then return (id == base or id == override) and slot or nil end
        local name = SpellName(slot, bank, modern, base)
        return not IsSecret(name) and name == value and slot or nil
    end)
    return slot
end
addon.FindSpellSlot = FindSpellSlot

function addon.ListBookSpells(pet, skipIcons)
    local spells = {}
    local known = true
    local _, complete = VisitSpellSlots(pet, function(slot, bank, modern)
        local id, override, excluded, unavailable = SpellIDs(slot, bank, modern)
        if unavailable then known = false end
        if excluded then return end
        local name, rank = SpellName(slot, bank, modern, id)
        if not id or IsSecret(rank) then known = false end
        if IsSecret(name) or type(name) ~= "string" or name == "" then known = false; return end
        if IsSecret(rank) or type(rank) ~= "string" or rank == "" or rank == name then rank = nil end
        local icon
        if not skipIcons then
            local getIcon = modern and C_SpellBook.GetSpellBookItemTexture or GetSpellBookItemTexture
            icon = getIcon and getIcon(slot, bank)
            if IsSecret(icon) then icon = nil end
        end
        spells[#spells + 1] = {name = name, rank = rank, id = id, override = override, icon = icon, slot = slot}
    end)
    return spells, complete and known
end

Conditions:RegisterParameter("User-Entered Text", {
    version = 2,
    type = "Text",
    category = "User-Entered",
    isUserEntered = true,
    value = "",
    GetConfigString = function(self)
        return self:GetValue()
    end,

    Call = function(self)
        return self:GetValue() or ""
    end,
})
Conditions:SetTypeDefault("Text", "User-Entered Text")

Conditions:RegisterParameter("Text Contains Text", {
    version = 2,
    type = "Truth",
    category = CATEGORY,
    ParameterTypes = {
        "Text",
        "Text",
    },
    Call = function(self)
        return string.find(self.Parameters[1]:GetValue(), self.Parameters[2]:GetValue(), 1, true) ~= nil
    end,
})

Conditions:RegisterParameter("Combine Text", {
    version = 2,
    type = "Text",
    category = CATEGORY,
    ParameterTypes = {
        "Text",
        "Text",
    },
    Call = function(self)
        return self.Parameters[1]:GetValue()..self.Parameters[2]:GetValue()
    end,
})

Conditions:RegisterParameter("Convert Text to Unit", {
    version = 2,
    type = "Unit",
    category = CATEGORY,
    ParameterTypes = {
        "Text",
    },

    Call = function(self)
        return self.Parameters[1]:GetValue()
    end,
})

-- Keep the saved selector identity. The two branches live on the range rule,
-- so changing this selector cannot replace their settings.
Conditions:RegisterParameter("Convert Text to Spell", {
    version = 2, type = "Spell", category = CATEGORY, value = "PLAYER_SPELL",
    -- Preserve old, unconvertible operands as dormant serialized children.
    ParameterTypes = {},
})

Conditions:RegisterParameter("Convert Text to Pet Spell", {
    combatSensitive = false,
    type = "Pet Spell",
    category = CATEGORY,
    ParameterTypes = {
        "Text",
    },
    Events = {"SPELLS_CHANGED", "UNIT_PET"},
    recheckOnSecretEvent = true,
    OnEvent = function(self, event, unit)
        if event ~= "UNIT_PET" or unit == "player" then self:SetValue() end
    end,

    Call = function(self)
        return FindSpellSlot(self:GetParameter(1):GetValue(), true)
    end,
})


-- These choices live under the existing Spell parameter menu and only store
-- a preset identifier. They neither scan the spellbook nor add an event driver.
Conditions:RegisterParameter("Auto: Melee", {
    version = 1, type = "Spell", category = "Range Presets",
    value = "AUTO_MELEE",
})
Conditions:RegisterParameter("Auto: Ranged", {
    version = 1, type = "Spell", category = "Range Presets",
    value = "AUTO_RANGED",
})

Conditions:RegisterParameter("Auto", {
    version = 1, type = "Spell", category = "Range Presets", value = "AUTO",
})
Conditions:SetTypeDefault("Spell", "Auto")
