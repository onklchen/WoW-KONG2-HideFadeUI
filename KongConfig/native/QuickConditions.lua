-- Presets and Behavior both create ordinary rule cards through the same builders.
local _, UI = ...
local M, T = UI.Model, UI.RuleLinks
local api, N, modern = M.api, M.Node, M.lib.Client.isMainline
local Q = {}
UI.QuickConditions = Q
local function Available(name)
    local def = M.lib.Parameters[name]
    return def and not def.unavailable and not def.unavailableOnClient
end
local soft = modern and Available("Soft Enemy")
Q.soft = soft
local moving = modern and "Player Is Moving" or "Unit is Moving"
local templates = {}
for _, item in ipairs(UI.Templates.Builtins()) do templates[item.id] = item end
local C = UI.Catalog
local definitions, direct, recent = {}, {}, {}
local general, health, power, specific = {"General"}, {"Health"}, {"Power"}, {"Frame Specific"}
Q.sections = {specific, general, health, power}

-- Registration fixes display order and builds the two reverse lookups once.
-- Compound expressions still need Match to inspect their operands.
local function Add(section, key, spec)
    section[#section + 1] = key
    definitions[key] = spec
    if spec.eventWindow then
        recent[spec.name] = key
        spec.help = spec.help:format(C.EventSeconds(spec.name))
    elseif spec.name then
        direct[spec.name] = key
    end
end

local function IsChat(path) return path:match("^ChatFrame%d+$") end
local function TargetRange() return N("Unit in Range of Spell", N("Auto"), N("Target")) end
local function Recent(event, seconds)
    return N("Event Occurred Recently", event, M.Number(seconds))
end

local function QuestActivity()
    local node = N("Quest Activity", M.Number(5))
    node.questActivity = {}
    for _, trigger in ipairs(api.QuestActivity.triggers) do
        if trigger.key ~= "ready" and api.QuestActivity.Available(trigger) then node.questActivity[trigger.key] = true end
    end
    return node
end

-- Preset-only actions do not add Behavior rows.
definitions.mounted = {name = "Unit is Mounted"}
definitions.taxi = {name = "Player Is On Taxi"}
definitions.peace = {create = function() return N("Not", N("Unit in Combat")) end}
definitions.hideTaxi = {create = function() return N("Player Is On Taxi"), "hide" end}
definitions.range = {create = function() return N("Not", TargetRange()), "hide" end}

Add(general, "combat", {
    label = "In Combat", phrase = {"", "In", "Out of", "Combat"},
    help = "While you are in combat.",
    name = "Unit in Combat", builtin = "player_in_combat",
})
Add(general, "target", {
    label = "Target Exists", phrase = {"Target", "Exists", "Doesn't Exist"},
    help = "While you have a target.",
    builtin = soft and "target_or_soft_enemy" or nil,
    create = function() return N("Unit Exists", N("Target")) end,
})
Add(general, "inRange", {
    label = "Target in Range", phrase = {"Target", "in", "not in", "Range"},
    help = "While your target is within spell range. Auto chooses a spell for your character.",
    available = function() return Available("Unit in Range of Spell") and Available("Auto") end,
    create = TargetRange,
})
Add(general, "group", {
    label = "In Group", phrase = {"", "In", "Not in", "Any Group"},
    help = "While in a party or raid. Right-click an active rule to choose the group type.",
    name = "In Group",
    variants = {
        ["Party Group"] = {"", "In", "Not in", "Party"},
        ["Raid Group"] = {"", "In", "Not in", "Raid"},
    },
})
Add(general, "instance", {
    label = "In Instance", phrase = {"", "In", "Outside", "Instance"},
    help = "While you are in a dungeon or raid.",
    builtin = "instance",
})
Add(general, "travel", {
    label = "Flying or Mounted", phrase = {"", "While", "Unless", "Flying or Mounted"},
    help = "While mounted or on a taxi flight.",
    builtin = "flying_or_mounted",
})
Add(general, "rest", {
    label = "Resting", phrase = {"", "Resting", "Not Resting"},
    help = "While in a rest area, such as an inn or a capital.",
    name = "Unit is Resting",
})

Add(health, "health", {
    label = "Player Health Changing", phrase = {"Player Health", "Changed in", "Unchanged for"},
    help = "For 3 seconds after each health update.",
    builtin = "recent_health_update", requires = "Unit Health Update", resource = true,
})
Add(health, "warning", {
    label = "Low Health Warning", phrase = {"Low Health Warning", "Active", "Inactive"},
    help = "While Blizzard's low health warning is active.",
    name = "Player Health below 35%", builtin = modern and "low_health_warning" or "low_health",
    hideUnavailable = true, available = function() return modern and Available("Player Health below 35%") end,
})
Add(health, "low", {
    label = "Low Player Health", phrase = {"Player Health", "Below", "At or Above"},
    help = "While your health is below the selected percentage. The default is 80%.",
    builtin = "low_health", checkSecret = true,
})

Add(power, "power", {
    label = "Player Power Changing", phrase = {"Player Power", "Changed in", "Unchanged for"},
    help = "For 3 seconds after each resource update.",
    builtin = "recent_power_update", requires = "Unit Power Update", resource = true,
})
Add(power, "mana", {
    label = "Low Player Power", phrase = {"Player Power", "Below", "At or Above"},
    help = "While your Mana or Energy is below 50%.",
    builtin = "low_primary_power", checkSecret = true,
})

Add(specific, "pet", {
    label = "Pet Health Changing", phrase = {"Pet Health", "Changed in", "Unchanged for"},
    help = "For 3 seconds after your pet's health changes.",
    requires = "Unit Health Update", resource = true,
    create = function() return Recent(N("Unit Health Update", N("Pet")), 3) end,
})
Add(specific, "petPower", {
    label = "Pet Power Changing", phrase = {"Pet Power", "Changed in", "Unchanged for"},
    help = "For 3 seconds after a pet resource update.",
    requires = "Unit Power Update", resource = true,
    create = function() return Recent(N("Unit Power Update", N("Pet"), N("Any Power")), 3) end,
    suggest = function(path) return path == "PetFrame" or path == "PetActionBar" end,
})
Add(specific, "bags", {
    label = "Bags Open", phrase = {"Bags", "Open", "Closed"},
    help = "While any player bag is open, including combined bags.",
    name = "Bags Open",
})
Add(specific, "equipment", {
    label = "Equipment Damaged", phrase = {"Equipment", "Broken", "Not Broken"},
    help = "While an equipped item is broken. Right-click the active rule to include durability warnings.",
    name = "Equipment Damaged",
    suggest = function(path) return path == "DurabilityFrame" or path == "CharacterFrame" end,
    variants = {["Damaged or Broken"] = {"Equipment", "Damaged or Broken", "Without Warnings"}},
})
Add(specific, "cursor", {
    label = "Holding an Item or Spell", phrase = {"", "Holding", "Not Holding", "an Item or Spell"},
    help = "While dragging an item or spell.",
    name = "Cursor Is Holding Something",
    suggest = function(path) return UI.Sidebar.Auto({index = path}) == "Action Bars" end,
})
Add(specific, "typing", {
    label = "Typing in Chat", phrase = {"", "Typing", "Not Typing", "in Chat"},
    help = "While the chat input is open.",
    name = "Player is Typing in Chat", suggest = IsChat,
})
Add(specific, "social", {
    label = "Chat Activity", phrase = {"", "Chat Activity", "No Chat Activity", "in Last"},
    help = "For %d seconds after a social or channel message, even if filtered. Right-click the active rule to choose channels.",
    name = "Chat Activity", eventWindow = true, suggest = IsChat,
})
Add(specific, "chat", {
    label = "Any Chat Line", phrase = {"", "Any Chat Line", "No Chat Line", "in Last"},
    help = "For 8 seconds after any chat line, including loot, system and addon text. Excludes the combat log.",
    name = "Message Received in Chat", suggest = IsChat,
})
-- Old saved event windows use the same delivery hook and duration editor.
recent["Chat Message Received"] = "chat"
Add(specific, "moving", {
    label = "Moving", phrase = {"", "Moving", "Not Moving"},
    help = "While you are moving.",
    name = moving, create = function() return modern and N(moving) or N(moving, N("Player")) end,
})
Add(specific, "ping", {
    label = "Minimap Ping", phrase = {"", "Minimap Ping", "No Minimap Ping", "in Last"},
    help = "For %d seconds after a minimap ping.",
    name = "Minimap Ping", eventWindow = true,
})
local function ProgressShortcut(side)
    Add(specific, "status" .. side, {
        label = side .. " Bar Changed", phrase = {side .. " Bar", "Changed", "Unchanged", "in Last"},
        help = "For 5 seconds after the displayed progress bar changes.",
        create = function() return Recent(N("Status Bar Changed", N(side)), C.EventSeconds("Status Bar Changed")) end,
    })
end
ProgressShortcut("Main")
ProgressShortcut("Secondary")
local function MainProgress(path) return path == "MainStatusTrackingBarContainer" end
Add(specific, "xp", {
    label = "XP Gained", phrase = {"XP", "Gained", "Not Gained", "in Last"},
    help = "For %d seconds after gaining XP.",
    name = "Player Gained XP", suggest = MainProgress, eventWindow = true,
})
Add(specific, "level", {
    label = "Level Gained", phrase = {"Level", "Gained", "Not Gained", "in Last"},
    help = "For %d seconds after gaining a level.",
    name = "Player Gained Level", suggest = MainProgress, eventWindow = true,
})
Add(specific, "quest", {
    label = "Quest Activity", phrase = {"", "Quest Activity", "No Quest Activity", "in Last"},
    help = "For 5 seconds after quest activity.",
    name = "Quest Activity",
    available = function() return api.QuestActivity and Available("Quest Activity") end,
    create = QuestActivity,
})
Add(specific, "npc", {
    label = "Interacting with NPC", phrase = {"", "Interacting", "Not Interacting", "with NPC"},
    help = "While interacting with an NPC.",
    name = "Player is Interacting with NPC",
})
Add(specific, "zone", {
    label = "Zone Changed", phrase = {"Zone", "Changed", "Unchanged", "in Last"},
    help = "For %d seconds after entering another zone. Right-click the active rule to include subzones.",
    name = "Zone Changed", eventWindow = true,
    suggest = function(path) return path == "Minimap" or path == "MinimapCluster" or path == "MinimapCluster.MinimapContainer" or path:find("ZoneText") end,
})
Add(specific, "targetChange", {
    label = "Target Changed", phrase = {"Target", "Changed", "Unchanged", "in Last"},
    help = "For %d seconds after acquiring or switching targets.",
    name = "Target Changed", eventWindow = true,
    suggest = function(path) return path:match("^TargetFrame") end,
})
Add(specific, "focusChange", {
    label = "Focus Changed", phrase = {"Focus", "Changed", "Unchanged", "in Last"},
    help = "For %d seconds after setting or switching focus.",
    name = "Focus Changed", eventWindow = true,
    suggest = function(path) return path:match("^FocusFrame") and Available("Focus Changed") end,
})
Add(specific, "reputation", {
    label = "Reputation Changed", phrase = {"Reputation", "Changed", "Unchanged", "in Last"},
    help = "For %d seconds after a reputation gain or loss notification for any faction.",
    name = "Reputation Changed", eventWindow = true,
    suggest = function(path) return path:find("StatusTracking") or path:find("Reputation") end,
})
Add(specific, "honor", {
    label = "Honor Update", phrase = {"", "Honor Update", "No Honor Update", "in Last"},
    help = "For %d seconds after an honor update. This does not measure the amount gained.",
    name = "Honor Update", eventWindow = true,
    suggest = function(path) return path:find("StatusTracking") or path:find("Honor") end,
})

local function Supported(spec)
    if spec.available then return spec.available() end
    if spec.requires then return Available(spec.requires) end
    if spec.name and not spec.builtin then return Available(spec.name) end
    return true
end

function Q.Append(record, key, options, inspect)
    local spec = definitions[key]
    if not spec then return false, "This condition is unavailable." end
    local item = templates[spec.builtin]
    if item then return UI.Templates.AppendBuiltin({record = record}, item, options, inspect) end
    local node, action
    if spec.create then node, action = spec.create()
    elseif spec.name and not spec.builtin then node = C.Create(spec) end
    if not node then return false, "This condition is unavailable." end
    local card = {Condition = M.Root(node), visibilityAction = options and options.action or action or "show"}
    return T.Append(record, {card}, inspect)
end

local function Child(node, i)
    return node and node.Parameters and node.Parameters[i]
end
local function Name(node, i)
    local part = Child(node, i)
    return part and part.name
end
local function Pair(a, b, first, second)
    return a == first and b == second or a == second and b == first
end
-- Match the effective expression, including templates compiled from linked cards.
-- Durations, spell choice, percentages and fade overrides do not change the kind.
local function Match(node)
    local name, a, b = node.name, Name(node, 1), Name(node, 2)
    if name == "Or" then
        local left, right = Name(Child(node, 1), 1), Name(Child(node, 2), 1)
        if a == "Unit in Instance" and b == a and Pair(left, right, "Dungeon", "Raid") then return "instance" end
        if a == "Unit Exists" and b == a and Pair(left, right, "Target", "Soft Enemy") then return "target" end
        if Pair(a, b, definitions.mounted.name, definitions.taxi.name) then return "travel" end
    elseif name == "Unit in Instance" then return "instance", true
    elseif name == "Unit Exists" and a == "Target" then return "target"
    elseif name == "Unit in Range of Spell" and b == "Target" then return "inRange"
    elseif name == "Unit Health is Low" and a == "Player" then return "low"
    elseif name == "Unit Power is Low" and b == "Player" then return "mana"
    elseif name == "Event Occurred Recently" then
        local unit = Name(Child(node, 1), 1)
        if a == "Status Bar Changed" and (unit == "Main" or unit == "Secondary") then return "status" .. unit end
        if a == "Unit Health Update" then
            if unit == "Player" then return "health" elseif unit == "Pet" then return "pet" end
        elseif a == "Unit Power Update" then
            if unit == "Player" then return "power" elseif unit == "Pet" then return "petPower" end
        end
        return recent[a]
    elseif name == moving and not modern and a ~= "Player" then return end
    return direct[name]
end

local function Unwrap(node)
    if M.IsNegated(node) then return Child(node, 1), true end
    return node, false
end

-- Keep the selector visible after inversion and expose only a literal value for editing.
local function Describe(item)
    local node, key = item.node, item.key
    local spec = definitions[key]
    local phrase, variants = spec.phrase, spec.variants
    if variants then phrase = variants[Name(node, 1)] or phrase end
    if not phrase then return end
    local slot = C.NumberSlot(node.name)
    if slot and Name(node, slot) == "User-Entered Number" then
        item.threshold, item.slot = Child(node, slot).value, slot
        item.unit = (key == "low" or key == "mana") and "%" or "s"
    end
    -- Do not turn a computed value into a literal or imply an editable cutoff.
    if slot and not item.threshold then
        item.label = M.Summary(item.card.Condition)
        return
    end
    item.prefix, item.tail = phrase[1], phrase[4] or ""
    if spec.resource and not item.negated then item.tail = "Last" end
    item.predicate = phrase[item.negated and 3 or 2]
    item.alternate = phrase[item.negated and 2 or 3]
    local pieces = {}
    if item.prefix ~= "" then pieces[#pieces + 1] = item.prefix end
    pieces[#pieces + 1] = item.predicate
    if item.tail ~= "" then pieces[#pieces + 1] = item.tail end
    item.label = table.concat(pieces, " ")
    if item.threshold then
        item.valueTitle = item.label
        item.label = item.label .. " " .. tostring(item.threshold) .. item.unit
    end
end

-- Share the same literal value binding with the Conditions editor.
function Q.CardValue(record, card)
    local node = M.Expression(card)
    if not node then return end
    local base = Unwrap(node)
    local key = base and Match(base)
    if not key or not C.NumberSlot(base.name) or not M.RuleAction(card) then return end
    local item = {key = key, node = base, card = card, record = record}
    Describe(item)
    if not item.slot then return end
    return item, item.valueTitle
end


-- Read a legacy positive rule without assigning a priority action to its draft.
local function EffectiveAction(record, card, nested)
    local action = M.RuleAction(card)
    if action ~= nil or nested then return action end
    local _, mode = M.Expression(card)
    local defaults, fallback = record.TriggerDefaults or {}, M.api.Defaults()
    local active = card.alphaIn or defaults.alphaIn or fallback.alphaIn
    if mode == "Show when" and active > (defaults.alphaOut or fallback.alphaOut) then return "show" end
end

local function Bind(item, card, base, negated, partial, nested)
    if not item or nested and item.independent then return end
    if not nested then item.independent = true end
    if item.card ~= card then item.cards[#item.cards + 1] = card end
    item.card = card
    local action = EffectiveAction(item.record, card, nested)
    item.custom = nested or partial or #item.cards > 1 or (action ~= "show" and action ~= "hide")
    item.mode = item.custom and "custom" or action
    item.secret = item.secret or C.ContainsSecret(base)
    item.node, item.negated = base, negated
end

-- Queue combined cards on the first pass. Their operands must never take
-- ownership of a shortcut already backed by a standalone card.
local function Collect(items, card, node, depth, pending)
    if not node or depth > 64 then return end
    local base, negated = Unwrap(node)
    local key, partial = Match(base)
    if key then
        Bind(items[key], card, base, negated, partial, depth > 0)
    elseif node.name == "And" or node.name == "Or" or node.name == "Not" then
        if pending then
            pending[#pending + 1] = card
        else
            for _, part in ipairs(node.Parameters or {}) do Collect(items, card, part, depth + 1) end
        end
    end
end

-- Context suggestions do not change the rules installed by a preset.
local function Shortcuts(record, path)
    local items, context = {}, {}
    for key in UI.Presets.ConditionKeys(path):gmatch("%S+") do context[key] = true end
    for _, section in ipairs(Q.sections) do
        for i = 2, #section do
            local key = section[i]
            local spec = definitions[key]
            local visible = path == "__Group" or section ~= specific or context[key] or spec.suggest and spec.suggest(path)
            if visible and (not spec.hideUnavailable or Supported(spec)) then
                items[key] = {key = key, label = spec.label, cards = {}, record = record}
            end
        end
    end
    return items
end

local function DescribeShortcut(item, spec)
    local key, node = item.key, item.node
    item.help = spec.help
    if item.custom then
        local lines = {}
        for _, card in ipairs(item.cards) do
            local action = M.RuleAction(card)
            local prefix = action == "hide" and "Hide when " or action == "show" and "Show when " or ""
            lines[#lines + 1] = prefix .. M.Summary(card.Condition)
        end
        item.help = table.concat(lines, "\n")
    elseif node then
        Describe(item)
        item.help = M.Summary(item.card.Condition)
        if key == "inRange" then
            item.help = (item.negated and "Outside" or "Within") .. " spell range. The check uses "
                .. M.Summary(Child(node, 1)) .. "."
        elseif key == "target" and node.name == "Or" then
            item.help = item.negated and "When you have neither a target nor a soft enemy."
                or "When you have a target or Action Targeting has selected an enemy."
        end
    elseif key == "target" and soft then
        item.help = "While you have a target or Action Targeting has selected an enemy."
    end
end

local function CheckShortcut(item, spec, record)
    if not item.card then
        if not Supported(spec) then
            item.unavailable = true
            item.disabled = "Unavailable on this client."
        elseif modern and spec.checkSecret then
            item.secret = true
            local ok, reason = Q.Append(record, item.key, nil, true)
            if not ok then item.disabled = reason end
        end
    end
    if record.justHide and not M.MapSelection() then item.disabled = "Turn off Always Hidden to use conditions." end
end

function Q.Items(record, path)
    local items, pending = Shortcuts(record, path), {}
    for _, card in ipairs(record) do
        if not T.ConditionOnly(card) then Collect(items, card, Child(card.Condition, 1), 0, pending) end
    end
    for _, card in ipairs(pending) do
        local node = Child(card.Condition, 1)
        for _, part in ipairs(node.Parameters or {}) do Collect(items, card, part, 1) end
    end
    for key, item in pairs(items) do
        local spec = definitions[key]
        DescribeShortcut(item, spec)
        if key == "chat" then item.help = UI.Compatibility.ConditionHelp(spec.name, item.help) end
        CheckShortcut(item, spec, record)
    end
    return items
end

function Q.Cycle(item)
    if item.disabled then return false, item.disabled end
    if not item.mode then return Q.Append(item.record, item.key, {action = "show"}) end
    if item.mode == "show" then
        return T.Edit(item.record, item.card, function() M.SetRuleAction(item.card, "hide") end)
    end
    return T.RemoveActions(item.record, item.cards)
end

-- Linked templates need NOT around the entire expression. For a single
-- card, use the same NOT editor as Conditions, retaining its spell and fades.
function Q.Invert(item)
    if item.disabled or not item.predicate or item.custom then return false, item.disabled end
    local card, record = item.card, item.record
    local tree = card.KongConfigTree
    if tree and (tree.expression or tree.negated) then
        return T.ToggleNegation(record, card)
    end
    return T.Edit(record, card, function() return M.ToggleRuleNot(card) end)
end

function Q.SetThreshold(item, value)
    local percent = item.unit == "%"
    if not item.slot or item.disabled or type(value) ~= "number"
        or not (value >= 0 and value < math.huge) or percent and value > 100 then
        return false, percent and "Enter a percentage from 0 to 100." or "Enter a duration of zero or more seconds."
    end
    return T.Edit(item.record, item.card, function()
        local node = Unwrap(Child(M.RuleCondition(item.card), 1))
        if not node or node.name ~= item.node.name or Name(node, item.slot) ~= "User-Entered Number" then
            return false, "The condition has changed."
        end
        node.Parameters[item.slot] = M.Number(value)
    end)
end
