local LibUSC = LibStub and LibStub("LibUserSpecifiedConditions", true)
if not LibUSC then return end

local CATEGORY = "Text"
local function FindSpellSlot(name, pet)
    if type(name) ~= "string" or name == "" then return nil end
    if C_SpellBook and C_SpellBook.GetSpellBookItemName then
        local bank = pet and Enum.SpellBookSpellBank.Pet or Enum.SpellBookSpellBank.Player
        if pet then
            local total = C_SpellBook.HasPetSpells() or 0
            for i = 1, total do
                if C_SpellBook.GetSpellBookItemName(i, bank) == name then return i end
            end
        else
            local numLines = C_SpellBook.GetNumSpellBookSkillLines()
            for i = 1, numLines do
                local line = C_SpellBook.GetSpellBookSkillLineInfo(i)
                if line then
                    for slot = line.itemIndexOffset + 1, line.itemIndexOffset + line.numSpellBookItems do
                        if C_SpellBook.GetSpellBookItemName(slot, bank) == name then return slot end
                    end
                end
            end
        end
    elseif GetSpellBookItemInfo then
        if pet then
            for i = 1, (HasPetSpells() or 0) do
                local spellType, id = GetSpellBookItemInfo(i, "pet")
                if spellType == "SPELL" and GetSpellInfo(id) == name then return i end
            end
        elseif GetNumSpellTabs and GetSpellTabInfo then
            local tabs = GetNumSpellTabs()
            if tabs and tabs > 0 then
                local _, _, offset, count = GetSpellTabInfo(tabs)
                for i = 1, (offset or 0) + (count or 0) do
                    local spellType, id = GetSpellBookItemInfo(i, "spell")
                    if spellType == "SPELL" and GetSpellInfo(id) == name then return i end
                end
            end
        end
    end
end


LibUSC:RegisterParameter("User-Entered Text", { 
    version = 2,
    type = "Text",
    category = "User-Entered",
    description = "Custom text that is input by the user",
    isUserEntered = true,
    GetConfigString = function(self)
        return self:GetValue()
    end,
    
    Call = function(self)
        return self:GetValue() or ""
    end,
})
LibUSC:SetTypeDefault("Text", "User-Entered Text")

LibUSC:RegisterParameter("Text Contains Text", { 
    version = 2,
    type = "Truth",
    category = CATEGORY,
    description = "True if a given text is found within the another text",
    ParameterTypes = {
        "Text",
        "Text",
    },
    GetConfigString = function(self)
        return "{1} contains {2}"
    end,
    
    Call = function(self)
        return string.find(self.Parameters[1]:GetValue(), self.Parameters[2]:GetValue(), 1, true) ~= nil
    end,
})

LibUSC:RegisterParameter("Combine Text", { 
    version = 2,
    type = "Text",
    category = CATEGORY,
    description = "Merges two texts together",
    ParameterTypes = {
        "Text",
        "Text",
    },
    GetConfigString = function(self)
        return "Combine {1} and {2}"
    end,
    
    Call = function(self)
        return self.Parameters[1]:GetValue()..self.Parameters[2]:GetValue()
    end,
})

LibUSC:RegisterParameter("Convert Text to Unit", { 
    version = 2,
    type = "Unit",
    category = CATEGORY,
    description = "Converts text (e.g. 'player' or 'Bobthedk') into the corresponding unit",
    ParameterTypes = {
        "Text",
    },
    configString = "Unit: {1}",
    
    Call = function(self)
        return self.Parameters[1]:GetValue()
    end,
})

LibUSC:RegisterParameter("Convert Text to Spell", {
    combatSensitive = true, 
    type = "Spell",
    category = CATEGORY,
    configString = "Spell: {1}",
    description = "Converts text (e.g. 'Moonfire' or 'Greater Heal') into the corresponding spell",
    ParameterTypes = {
        "Text",
    },
    Events = {
        "SPELLS_CHANGED"
    },
    
    Call = function(self)
        return FindSpellSlot(self:GetParameter(1):GetValue(), false)
    end,
})

LibUSC:RegisterParameter("Convert Text to Pet Spell", {
    combatSensitive = true, 
    type = "Pet Spell",
    category = CATEGORY,
    configString = "Pet Spell: {1}",
    description = "Converts text (e.g. 'Leap' or 'Fire Breath') into the corresponding pet spell",
    ParameterTypes = {
        "Text",
    },
    Events = {
        "SPELLS_CHANGED"
    },
    
    Call = function(self)
        return FindSpellSlot(self:GetParameter(1):GetValue(), true)
    end,
})

LibUSC:RegisterParameter("Convert Text to Frame", {
	version = 1,
	type = "Frame",
	category = CATEGORY,
	description = "Converts text (e.g. 'PlayerFrame' or 'ChatFrame1') into the corresponding frame",
	configString = "Frame: {1}",
	
	ParameterTypes = {
		"Text",
	},
	
	Call = function(self)
		local gValue = _G[self.Parameters[1]:GetValue()]
		return gValue ~= nil and type(gValue.IsObjectType) == "function" and gValue:IsObjectType("Region") and gValue or nil
	end,
})