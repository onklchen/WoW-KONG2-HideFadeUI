-- Logic
do
    -- Define truth operators, comparisons and the condition root.
    local _, addon = ...
    local Conditions = addon.Conditions

    local CATEGORY = "Logic"
    local INACTIVE = Conditions.INACTIVE

    -- The hidden root parameter for all conditions
    Conditions:RegisterParameter("Condition", {
        version = 2,
        type = "Truth",
        isHidden = true,
        ParameterTypes = {
            "Truth",
        },

        Call = function(self)
            local value = self.Parameters[1]:GetValue()
            if value == INACTIVE then return INACTIVE end
            return value == true
        end,

        IsMet = function(self)
            return not self.paused and not self.inactive and self:GetValue() == true
        end,
    })

    Conditions:RegisterParameter("True", {
        version = 2,
        type = "Truth",
        category = CATEGORY,
        value = true,
    })

    Conditions:RegisterParameter("False", {
        version = 2,
        type = "Truth",
        category = CATEGORY,
        value = false,
    })
    Conditions:SetTypeDefault("Truth", "False")

    Conditions:RegisterParameter("And", {
        version = 2,
        type = "Truth",
        category = CATEGORY,
        ParameterTypes = {
            "Truth",
            "Truth",
        },

        Call = function(self)
            local a, b = self.Parameters[1]:GetValue(), self.Parameters[2]:GetValue()
            if a == INACTIVE then return b end
            if b == INACTIVE then return a end
            return a and b
        end,
    })

    Conditions:RegisterParameter("Or", {
        version = 2,
        type = "Truth",
        category = CATEGORY,
        ParameterTypes = {
            "Truth",
            "Truth",
        },

        Call = function(self)
            local a, b = self.Parameters[1]:GetValue(), self.Parameters[2]:GetValue()
            if a == INACTIVE then return b end
            if b == INACTIVE then return a end
            return a or b
        end,
    })

    Conditions:RegisterParameter("Not", {
        version = 2,
        type = "Truth",
        category = CATEGORY,
        ParameterTypes = {
            "Truth",
        },

        Call = function(self)
            local value = self.Parameters[1]:GetValue()
            if value == INACTIVE then return INACTIVE end
            return not value
        end,
    })

    Conditions:RegisterParameter("Equal", {
        version = 2,
        type = "Truth",
        category = CATEGORY,
        ParameterTypes = {
            "Any",
            "Any",
        },

        Call = function(self)
            return self.Parameters[1]:GetValue() == self.Parameters[2]:GetValue()
        end,

        IsValid = function(self)
            if self.Parameters[1]:GetType() ~= self.Parameters[2]:GetType() then
                return false, "Cannot compare type "..self.Parameters[1]:GetType().." to type "
                              ..self.Parameters[2]:GetType()..".  Both types must be the same."
            end
            return true
        end,
    })

    Conditions:RegisterParameter("Not Equal", {
        version = 2,
        type = "Truth",
        category = CATEGORY,
        ParameterTypes = {
            "Any",
            "Any",
        },

        Call = function(self)
            return self.Parameters[1]:GetValue() ~= self.Parameters[2]:GetValue()
        end,

        IsValid = function(self)
            if self.Parameters[1]:GetType() ~= self.Parameters[2]:GetType() then
                return false, "Cannot compare type "..self.Parameters[1]:GetType().." to type "
                              ..self.Parameters[2]:GetType()..".  Both types must be the same."
            end
            return true
        end,
    })

    local timedComparisons = setmetatable({}, {__mode = "k"})

    local function StopTimedComparison(node)
        local state = timedComparisons[node]
        if not state then return end
        timedComparisons[node] = nil
        Conditions:CancelScheduled(node)
        Conditions:SetPolling(state.source, true)
    end

    local function UsesSecondsExclusively(node, seconds)
        local callback, instances = next(seconds.ValueListeners)
        if callback ~= node.SetValue or next(seconds.ValueListeners, callback) then return false end
        local instance, params = next(instances)
        return params and params[1] == node and not next(instances, instance)
    end

    -- A strict comparison against a literal can wake at the threshold instead of
    -- polling elapsed time. Only take over an exclusive source.
    local function CompareTime(node, lessThan)
        if not addon.Client.capabilities.timers or not Conditions:IsActive(node) then return end
        local left, right = node.Parameters[1], node.Parameters[2]
        local seconds, number, before
        if left.name == "Seconds Since Event" and right.name == "User-Entered Number" then
            seconds, number, before = left, right, lessThan
        elseif right.name == "Seconds Since Event" and left.name == "User-Entered Number" then
            seconds, number, before = right, left, not lessThan
        end
        if not seconds or not Conditions:IsActive(seconds) or not UsesSecondsExclusively(node, seconds) then
            StopTimedComparison(node)
            return
        end

        local stamp, threshold = seconds.Parameters[1]:GetValue(), number:GetValue()
        if Conditions.IsSecretValue(stamp) or Conditions.IsSecretValue(threshold)
            or type(stamp) ~= "number" or stamp ~= stamp or stamp == math.huge
            or type(threshold) ~= "number" or threshold ~= threshold or math.abs(threshold) == math.huge then
            StopTimedComparison(node)
            return
        end
        local state = timedComparisons[node]
        if not state or state.source ~= seconds then
            StopTimedComparison(node)
            state = {source = seconds}
            timedComparisons[node] = state
        end
        local elapsed = GetTime() - stamp
        local delay = threshold - elapsed
        -- At equality, '<' has already changed but '>' still needs a wake-up.
        if delay < math.huge and (delay > 0 or (not before and delay == 0)) then
            local deadline = stamp + threshold
            if state.deadline ~= deadline or not Conditions:HasScheduledWithin(node, delay) then
                local ok, scheduled = pcall(Conditions.Schedule, Conditions, node, delay, function() node:SetValue() end)
                if not ok or not scheduled then
                    StopTimedComparison(node)
                    return
                end
                state.deadline = deadline
            end
        elseif state.deadline then
            Conditions:CancelScheduled(node)
            state.deadline = nil
        end
        -- Stop polling only after any required wake-up has been secured.
        Conditions:SetPolling(seconds, false)
        if before then return elapsed < threshold end
        return elapsed > threshold
    end

    Conditions:RegisterParameter("Less Than", {
        version = 2,
        type = "Truth",
        category = CATEGORY,
        ParameterTypes = {
            "Number",
            "Number",
        },
        OnDeactivate = StopTimedComparison,

        Call = function(self)
            local timed = CompareTime(self, true)
            if timed ~= nil then return timed end
            return self.Parameters[1]:GetValue() < self.Parameters[2]:GetValue()
        end,
    })

    Conditions:RegisterParameter("Greater Than", {
        version = 2,
        type = "Truth",
        category = CATEGORY,
        ParameterTypes = {
            "Number",
            "Number",
        },
        OnDeactivate = StopTimedComparison,

        Call = function(self)
            local timed = CompareTime(self, false)
            if timed ~= nil then return timed end
            return self.Parameters[1]:GetValue() > self.Parameters[2]:GetValue()
        end,
    })
end

-- Math
do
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
end
