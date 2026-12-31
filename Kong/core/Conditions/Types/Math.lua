-- Define numeric inputs, percentages and arithmetic expressions.
local _, addon = ...
local Conditions = addon.Conditions

local CATEGORY = "Math"

Conditions:RegisterParameter("User-Entered Number", {
    version = 2,
    type = "Number",
    category = "User-Entered",
    isUserEntered = true,
    value = 0,
    GetConfigString = function(self)
        return tostring(self:GetValue())
    end,

    Call = function(self)
        return self:GetValue() or 0
    end,
})
Conditions:SetTypeDefault("Number", "User-Entered Number")

Conditions:RegisterParameter("Percent", {
    version = 2,
    type = "Number",
    category = CATEGORY,
    ParameterTypes = {
        "Number",
    },

    Call = function(self)
        return self.Parameters[1]:GetValue()/100
    end,
})

Conditions:RegisterParameter("Addition", {
    version = 2,
    type = "Number",
    category = CATEGORY,
    ParameterTypes = {
        "Number",
        "Number",
    },

    Call = function(self)
        return self.Parameters[1]:GetValue() + self.Parameters[2]:GetValue()
    end,
})

Conditions:RegisterParameter("Subtraction", {
    version = 2,
    type = "Number",
    category = CATEGORY,
    ParameterTypes = {
        "Number",
        "Number",
    },

    Call = function(self)
        return self.Parameters[1]:GetValue() - self.Parameters[2]:GetValue()
    end,
})

Conditions:RegisterParameter("Multiplication", {
    version = 2,
    type = "Number",
    category = CATEGORY,
    ParameterTypes = {
        "Number",
        "Number",
    },

    Call = function(self)
        return self.Parameters[1]:GetValue() * self.Parameters[2]:GetValue()
    end,
})

Conditions:RegisterParameter("Division", {
    version = 2,
    type = "Number",
    category = CATEGORY,
    ParameterTypes = {
        "Number",
        "Number",
    },

    Call = function(self)
        local divisor = self.Parameters[2]:GetValue()
        if divisor == 0 then return Conditions.PAUSED end
        local value = self.Parameters[1]:GetValue() / divisor
        if value ~= value or math.abs(value) == math.huge then return Conditions.PAUSED end
        return value
    end,
})
