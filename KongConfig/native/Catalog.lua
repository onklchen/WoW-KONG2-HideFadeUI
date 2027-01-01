-- Presentation
do
    -- Presentation metadata is installed once, when the editor loads.
    -- Names, value types, validation limits and executable logic belong to Kong.
    local _, UI = ...
    local Conditions = UI.Model.lib
    local function Describe(name, help, format, options, caption)
        local def = Conditions.Parameters[name]
        if not def or def.category == "Unavailable" then return end
        if def.indexLimit then
            options = {index = {min = 1, max = def.indexLimit, integer = true, default = 1, label = "Index"}}
        end
        def.description, def.configString = help, format
        def.ui, def.menuOverrideString = options, caption
    end

    Describe("In Group", "Includes instance groups and groups with one remaining member.", "In {1}")
    Describe("Party Group", "A party outside a raid.", "Party", {label = "Party"})
    Describe("Raid Group", "A raid group.", "Raid", {label = "Raid"})
    Describe("Any Group", "A party or raid, including instance groups.")
    Describe("Target Changed", "Choose whether losing your target counts.", "Target changed ({1})", {duration = 3})
    Describe("Focus Changed", "Choose whether clearing your focus counts.", "Focus changed ({1})", {duration = 3})
    Describe("Skip Loss", "Only count acquiring or switching units.")
    Describe("Include Loss", "Also count clearing the unit.")
    Describe("Status Bar Changed", "Tracks changes to the displayed value, level or bar type.", "{1} status bar changed", {duration = 5})
    Describe("Main", "Track the main progress bar.")
    Describe("Secondary", "Track the secondary progress bar.")
    Describe("Zone Changed", "Entering a different zone.", "Zone changed ({1})")
    Describe("Zone Only", "Ignore subzone changes.")
    Describe("Include Subzones", "Also count changes within a zone.")
    Describe("Reputation Changed", "Counts reputation notifications for any faction, including losses.")
    Describe("Chat Activity", "Counts messages even if your chat window filters them out.", "Chat Activity ({1})", {duration = 8})
    Describe("All Chat", "All Social plus joined channels, including General, Trade and Services.", "All", {label = "All"})
    Describe("Social Chat", "Whispers, say, yell, party, raid, instance, guild and officer messages.", "All Social", {label = "All Social"})
    Describe("Say or Yell", "Local player messages in Say and Yell.")
    Describe("Channels", "Messages in joined channels, including General, Trade, Services and custom channels.")
    Describe("Whispers", "Incoming character and Battle.net whispers.")
    Describe("Party or Raid", "Includes instance chat, leaders and raid warnings.")
    Describe("Guild Chat", "Guild and officer messages.", "Guild or Officer", {label = "Guild or Officer"})
    Describe("Bags Open", "Checks player bag windows, including combined bags. A bank window alone does not count.")
    Describe("Equipment Damaged", "Checks equipped items.", "Equipment ({1})")
    Describe("Broken", "Only count broken items.")
    Describe("Damaged or Broken", "Include Blizzard's low durability warnings.")
    Describe("Honor Update", "Uses the player's honor XP update on Retail and honor gain notifications on Classic Era and Forever.")
    Describe("Addition", "The sum of two numbers", "{1} + {2}")
    Describe("Alternate Power", "Power type used in boss encounters")
    Describe("And", "True when two values are both true", "{1} And {2}")
    Describe("Any", "Any instance")
    Describe("Any Power", "Accept an update for any power type on the selected unit.")
    Describe("Arcane Charges", "Power type used by mages")
    Describe("Auto", "Chooses a spell based on your class, specialization and form. Rogues usually check melee range and hunters check ranged attacks.\n\nKong switches distances only if you have no suitable spell for the preferred range.", "Auto (Class & Spec)", {label = "Auto (Class & Spec)"})
    Describe("Auto (Class)", "Your character's primary power. Druids use Mana. Resolved at runtime for shared profiles.")
    Describe("Auto (Mana/Energy)", "Class primary Mana or Energy. Druids use Mana. Inactive when the primary resource is neither Mana nor Energy.")
    Describe("Auto: Melee", "Checks melee range against enemies only. Never switches to a ranged attack.", "Auto (Melee)", {label = "Auto (Melee)"})
    local rangedHelp = "Uses a ranged attack against enemies or a helpful spell on allies. Never switches to melee."
    if not Conditions.Client.isRetail then
        rangedHelp = rangedHelp .. "\n\nPaladins may have no suitable ranged attack. In that case, this option cannot check enemy range."
    end
    Describe("Auto: Ranged", rangedHelp, "Auto (Ranged)", {label = "Auto (Ranged)"})
    Describe("Battleground", "A 10+ player PvP instance")
    Describe("Change in Value", "Occurs when the given value changes", "Change in {1}")
    Describe("Message Received in Chat", "Includes whispers, system and addon lines sent to any chat window. Excludes the combat log.", "Any Chat Line within {1} seconds", {label = "Any Chat Line"})
    Describe("Player is Typing in Chat", "Matches while a chat input has keyboard focus, even if it is empty.", "Typing in Chat", {label = "Typing in Chat"})
    Describe("Chat Message Received", "A line delivered to any chat window except the combat log.", "Any Chat Line", {label = "Any Chat Line"})
    Describe("Chi", "Power type used by monks")
    Describe("Combine Text", "Merges two texts together", "Combine {1} and {2}")
    Describe("Combo Points", "Power type used by rogues and druids in cat form")
    Describe("Condition", nil, "{1}")
    Describe("Convert Text to Frame", "Resolves a frame name or path to a UI region", "Frame: {1}")
    Describe("Convert Text to Pet Spell", "Choose a learned pet spell by name or Spell ID.", "Pet Spell: {1}", {label = "Pet Spell"})
    Describe("Convert Text to Spell", "Choose separate spells for enemies and allies. Enable 'Use Auto if unavailable' to let Kong choose a replacement if a spell is missing from your spellbook.", "Specific Spell", {label = "Specific Spell"})
    Describe("Convert Text to Unit", "Converts text (e.g. 'player' or 'Bobthedk') into the corresponding unit", "Unit: {1}")
    Describe("Cursor Is Holding Something", "True when the cursor is holding something (e.g. spell, item)", "Cursor is Holding Something")
    Describe("Division", "The quotient of two numbers", "{1} ÷ {2}")
    Describe("Dungeon", "A five player PvE instance")
    Describe("Energy", "Power type used by rogues and druids in cat form")
    Describe("Equal", "True when two values are the same", "{1} = {2}")
    Describe("Essence", "Secondary Power type used by evokers")
    Describe("Event Occurred Recently", "True when an event has occurred within a specific time range", "{1} Within the Last {2} Seconds")
    Describe("False", "Always False")
    Describe("Focus", "Power type used by hunters")
    Describe("Frame Is Visible", "Checks whether the frame is shown and its effective alpha is above zero. Parent frames can affect both.", "{1} is visible")
    Describe("Frame has Mouse Focus", "Mouse focus of this frame (inside a Secret Low condition only)")
    Describe("Friendly Reaction", nil, nil, nil, "Friendly (5-8)")
    Describe("Fury", "Power type used by demon hunters")
    Describe("Greater Than", "True when the left-side number is greater than the right", "{1} > {2}")
    Describe("Holy Power", "Power type used by paladins")
    Describe("Hostile Reaction", nil, nil, nil, "Hostile (1-3)")
    Describe("Insanity", "Power type used by priests")
    Describe("Less Than", "True when the left-side number is less than the right", "{1} < {2}")
    Describe("Macro", "True when the given macro condition is true (square brackets [] are required)", "Macro Condition: {1}")
    Describe("Maelstrom", "Power type used by shamans")
    Describe("Mana", "Power type used by most casters")
    Describe("Minimap Ping", "Occurs when the player or a teammate clicks on the minimap", "Minimap Ping")
    Describe("Mouseover Unit", "The unit currently under the mouse cursor")
    Describe("Multiplication", "The product of two numbers", "{1} x {2}")
    Describe("Neutral Reaction", nil, nil, nil, "Neutral (4)")
    Describe("Not", "True when the given value is false", "Not {1}")
    Describe("Not Equal", "True when two values are not the same", "{1} =/= {2}")
    Describe("Or", "True when either of two values is true", "{1} Or {2}")
    Describe("Pain", "Power type used by demon hunters")
    Describe("Party Member", "The party member at the given index (1-4)", "Party Member: {1}")
    Describe("Percent", "Converts a given number to a percent (equivalent to dividing by 100)", "{1}%")
    Describe("Pet", "The pet of the player-controlled character")
    Describe("Pet of Party Member", "The pet of the party member at the given index (1-4)", "Pet of Party Member: {1}")
    Describe("Pet of Raid Member", "The pet of the raid member at the given index (1-40)", "Pet of Raid Member: {1}")
    Describe("Player", "The player-controlled character")
    Describe("Player Gained Level", "Occurs when you gain a level", "Player gained a level")
    Describe("Player Gained XP", "Occurs when you gain XP", "Player gained XP")
    Describe("Player Is On Taxi", "True while the player is on a taxi flight", "Player Is On Taxi")
    Describe("Player is Interacting with NPC", "True when the player interacts with a NPC", "Player is interacting with a NPC")
    Describe("Quest Acceptance", "Occurs when the player accepts a quest", "Quest Acceptance")
    Describe("Quest Activity", "Match any selected quest trigger. Events start the timer. Ready to turn in stays active while a quest is ready.")
    Describe("Quest Is Complete", "True when a quest in the quest log is ready to turn in. Quest ID 0 observes all quests in the quest log.", "Quest Is Complete (Quest ID {1}; 0 = any)")
    Describe("Quest Objective Completed", "Occurs when an objective changes from unfinished to finished. Watches all quests.", "Quest Objective Completed")
    Describe("Quest Progress Changed", "Occurs when objective progress increases. Watches all quests.", "Quest Progress Changed")
    Describe("Quest Turned In", "Occurs when a quest is turned in. Watches all quests.", "Quest Turned In")
    Describe("Quest Update", "Occurs when quest status changes", "Quest Update")
    Describe("Rage", "Power type used by warriors and druids in bear form")
    Describe("Raid", "A 10+ player PvE instance")
    Describe("Raid Member", "The raid member at the given index (1-40)", "Raid Member: {1}")
    Describe("Runes", "Power type used by death knights")
    Describe("Runic Power", "Power type used by death knights")
    Describe("Scenario", "A short PvE instance such as Delves")
    Describe("Seconds Since Event", "The amount of time that has passed since the given event occurred", "Seconds since {1}")
    Describe("Soul Shards", "Power type used by warlocks")
    Describe("Subtraction", "The difference of two numbers", "{1} - {2}")
    Describe("Target", "The currently targeted unit")
    Describe("Target of Unit", "The target of the given unit", "Target of {1}")
    Describe("Taxi Map Is Open", "True while the taxi route map is open", "Taxi Map Is Open")
    Describe("Text Contains Text", "Matches if the source contains the exact text you enter. Capitalization matters.", "{1} contains {2}")
    Describe("True", "Always True")
    Describe("Unit Exists", "True when the given unit exists", "{1} Exists")
    Describe("Unit Health", "The current health of a given unit", "Health of {1}")
    Describe("Unit Health (Percent)", "Current health divided by maximum health. Use 0.5 to compare against 50% health.", "Percent Health of {1}")
    Describe("Unit Health Maximum", "The maximum health of a given unit", "Maximum Health of {1}")
    Describe("Unit Health Update", "Occurs when WoW reports a health update for the selected unit.", "{1} Health Update", {parameterLabels = {"Unit"}})
    Describe("Unit Name", "The name of the given unit", "Name of {1}")
    Describe("Unit Power", "Current power; on Retail/Forever supports readable Player secondary resources", "{1} of {2}")
    Describe("Unit Power Maximum", "The maximum power level (mana, rage, etc.) of a given unit", "Maximum {1} of {2}")
    Describe("Unit Power Update", "Occurs when WoW reports a resource update for the selected unit. Any Power also matches updates with a protected power type.", "{1} Power Update ({2})", {parameterLabels = {"Unit", "Power type"}})
    Describe("Unit Reaction to Player", "Tests faction reaction to the player: hostile (1-3), neutral (4), or friendly (5-8). Does not indicate attack/assist permission.", "{1} Reaction to Player is {2}")
    Describe("Unit Speed", "The current speed of the given unit in yards per second", "Speed of {1}")
    Describe("Unit Speed (Percent)", "Speed relative to normal running speed. A value of 1 means normal speed and 0.5 means half speed.", "Speed of {1}")
    Describe("Unit in Combat", "True when the player-controlled character is in combat", "Player is in Combat")
    Describe("Unit in Instance", "True when the player is in the given type of instance", "Player in {1}")
    Describe("Unit in Range of Spell", "Check whether the selected unit is in spell range. If no check is possible, the rule pauses.", "{2} is in Range of {1}")
    Describe("Unit is Casting", "Matches while the selected unit is casting or channeling. On Retail and Forever, choose Player or Pet.", "{1} is Casting")
    Describe("Unit is Dead", "True when the given unit is dead", "{1} is Dead")
    Describe("Unit is Dead or Ghost", "True when the given unit is dead or a ghost", "{1} is Dead or a Ghost")
    Describe("Unit is Ghost", "True when the given unit is a ghost", "{1} is a Ghost")
    Describe("Unit is Mounted", "True when the player-controlled character is mounted", "Player is Mounted")
    Describe("Unit is Moving", "True when the given unit is in motion", "{1} is Moving")
    Describe("Unit is Resting", "True when the player-controlled character is resting", "Player is Resting")
    Describe("Unit is Unit", "True when two unit tokens refer to the same unit; restricted comparisons pause on Retail/Forever", "{1} is the same unit as {2}")
    Describe("User-Entered Number", "A number that is input by the user")
    Describe("User-Entered Text", "Custom text that is input by the user")

    if Conditions.Client.isRetail then
        Describe("Eclipse", "Power type used by balance druids", "Lunar Power", {label = "Lunar Power"})
    else
        Describe("Eclipse", "Power type used by balance druids")
    end

    if Conditions.Client.isMainline then
        Describe("Arena", "A 2 to 5 player PvP instance")
        Describe("Arena Opponent", "The arena opponent at the given index (1-5)", "Arena Opponent: {1}")
        Describe("Boss", "The boss of the current encounter at the given index (1-4)", "Boss: {1}")
        Describe("Focus Unit", "The currently focus-targeted unit")
        Describe("Player Health below 35%", "Requires Blizzard's Low Health Warning. Uses the warning at 35% HP or less when no fullscreen panel is open. Leaves Kong's visual Secret slot free for another rule.", "Player Health at 35% or Less")
        Describe("Player Is Moving", "Matches while the client reports player movement. An unreadable starting speed leaves the state unknown until a movement event.", "Player is Moving", {category = "Combat & player states"})
        Describe("Soft Enemy", "The enemy currently selected by WoW's Action Targeting")
        Describe("Unit Has a Cast Bar", "Matches when the target has a cast bar for a spell, channel or empowered cast. Experimental on Retail/Forever.", "Target has a cast bar", {category = "Combat & player states", label = "Target Has a Cast Bar (Experimental)"})
        Describe("Unit Health is Low", "True when the current health of a given unit is below a specified threshold. Retail/Forever: Player or Pet, with a fixed threshold. Pet Health is experimental.", "Health of {1} below {2}%")
        Describe("Unit Power (Percent)", "Current power divided by maximum power. Half a bar gives 0.5.\n\nChoose a secondary resource WoW lets Kong read for your character.", "Percent {1} of {2}")
        Describe("Unit Power is Low", "True when the selected unit's power is below the specified threshold. Retail/Forever: Player only. Readable secondary Power uses normal logic. Secret Power uses a fixed threshold and can be combined with ordinary conditions.", "{1} of {2} below {3}%")
        Describe("Unit in Vehicle", "True when the given unit is riding in a vehicle", "{1} is in a Vehicle")
        Describe("Vehicle", "The vehicle in which the player-controlled character is currently riding")

        -- The modern adapter inherits the Player implementation, but renders
        -- the original unit operand in imported rules.
        local movement = Conditions.Parameters["Unit is Moving"]
        if movement and movement.ResolveUnavailable then
            local player = movement.ResolveUnavailable({Parameters = {{name = "Player"}}})
            if player then player.configString = movement.configString end
        end
    else
        Describe("Unit Health is Low", "True when the current health of a given unit is below a specified threshold", "Health of {1} below {2}%")
        Describe("Unit Power (Percent)", "Current power divided by maximum power. Use 0.5 to compare against 50% power.", "Percent {1} of {2}")
        Describe("Unit Power is Low", "True when the selected unit's power is below the specified threshold", "{1} of {2} below {3}%")
    end

    local questHelp = {
        accept = "Start the timer when you accept a quest.",
        objective = "Start the timer when you finish a quest objective.",
        progress = "Start the timer when a quest objective advances.",
        ready = "Match while any quest is ready to turn in.",
        turnin = "Start the timer when you turn in a quest.",
    }
    for _, trigger in ipairs(UI.Model.api.QuestActivity.triggers) do
        trigger.help = questHelp[trigger.key]
    end
end

-- Catalog
do
    -- Organize available condition definitions for editor selection.
    local _, UI = ...
    local M = UI.Model
    local Conditions = M.lib
    local C = {}
    UI.Catalog = C
    local taxi, mounted = "Player Is On Taxi", "Unit is Mounted"
    local labels = {
        ["Unit in Combat"] = "Player in Combat",
        ["Unit is Resting"] = "Player is Resting",
        ["Unit in Instance"] = "Player in Instance",
    }
    local comparisons = {
        {name = "Equal", label = "Equals (=)"},
        {name = "Not Equal", label = "Does not equal (!=)"},
        {name = "Less Than", label = "Less than (<)", numeric = true},
        {name = "Greater Than", label = "Greater than (>)", numeric = true},
    }
    local calculations = {
        ["Addition"] = true, ["Subtraction"] = true, ["Multiplication"] = true,
        ["Division"] = true, ["Percent"] = true,
    }
    local advanced = {["Macro"] = true, ["Text Contains Text"] = true}
    local percent = {min = 0, max = 100, default = 100, suffix = "%"}
    local seconds = {min = 0, default = 5, suffix = "s"}
    local questID = {min = 0, default = 0, integer = true}
    -- Quick edits bind the same operand as the inspector. A chat duration
    -- can be an expression, so the slot alone does not force literal input.
    local numeric = {
        ["Unit Health is Low"] = {slot = 2, fixed = percent},
        ["Unit Power is Low"] = {slot = 3, fixed = percent},
        ["Event Occurred Recently"] = {slot = 2, fixed = seconds},
        ["Quest Activity"] = {slot = 1, fixed = seconds, all = true},
        ["Message Received in Chat"] = {slot = 1},
    }
    function C.NumberSlot(name)
        local spec = numeric[name]
        return spec and spec.slot
    end
    local mainlineUnits = {
        ["Unit Health is Low"] = {Player = true, Pet = true},
        ["Unit Power is Low"] = {Player = true},
        ["Unit is Casting"] = {Player = true, Pet = true},
        ["Unit Name"] = {Player = true, Pet = true},
        ["Unit Health Maximum"] = {Player = true},
        ["Unit Power"] = {Player = true},
        ["Unit Power (Percent)"] = {Player = true},
        ["Unit Power Maximum"] = {Player = true},
    }
    local secondaryPower = {["Unit Power"] = true, ["Unit Power (Percent)"] = true}
    local rulePresentation = {}
    for order, group in ipairs({
        {"Combat & Units", {
            {"In Group", "In Group", "Choose any group, a party or a raid. Invert Any Group for solo play.", "party raid group solo instance gruppe"},
            {"Unit in Combat", "In Combat", "Matches while you are in combat.", "fighting combat lockdown kampf"},
            {"Unit is Casting", "Unit Is Casting a Spell", "Matches while the selected unit is casting or channeling a spell.", "spell cast casting"},
            {"Unit Has a Cast Bar", "Target Has a Cast Bar", "Matches while your target has a cast or channel bar. Experimental.", "castbar interrupt kick channel"},
            {"Target Changed", "Target Changed", "Matches after you acquire or switch targets. You can include losing your target.", "unit change switch target loss"},
            {"Focus Changed", "Focus Changed", "Matches after you set or switch focus. You can include clearing it.", "unit change switch focus loss"},
            {"Unit Exists", "Unit Exists", "Checks whether a unit is present, such as your target or pet.", "target pet focus exists vorhanden"},
            {"Unit is Unit", "Same Unit", "Checks whether two selections refer to the same unit.", "same target focus identity"},
            {"Unit Reaction to Player", "Unit Reaction", "Checks whether the selected unit is friendly, neutral or hostile toward you.", "faction hostile enemy neutral friendly friend feind"},
            {"Unit in Range of Spell", "In Spell Range", "Checks range using an automatic preset or a spell you choose.", "out of range distance melee ranged harmful helpful spell entfernung reichweite"},
            {"Unit is Dead", "Unit Is Dead", "Matches while the selected unit is dead.", "death corpse tot"},
            {"Unit is Ghost", "Unit Is a Ghost", "Matches after the selected unit releases its spirit.", "dead release spirit ghost geist"},
            {"Unit is Dead or Ghost", "Unit Is Dead or a Ghost", "Matches when the selected unit is dead or a ghost.", "death corpse spirit geist"},
        }},
        {"Health & Resources", {
            {"Unit Health is Low", "Health Below %", "Matches when the selected unit's health is below your threshold.", "hp low health percent threshold pet leben"},
            {"Unit Power is Low", "Resource Below %", "Matches when the selected resource is below your threshold.", "power mana energy rage focus combo points resource ressourcen"},
            {"Primary Power", "Primary Resource Below %", "Checks a primary resource such as Mana, Rage or Energy against your threshold.", "power mana rage energy focus primary resource percent"},
            {"Secondary Power", "Secondary Resource Below %", "Checks a secondary resource such as Combo Points against your threshold.", "power combo points holy power soul shards runes secondary resource percent"},
            {"Player Health below 35%", "Blizzard Low Health Warning (35% or Less)", "Matches when Blizzard shows its low health warning and no full-screen panel is open.", "low health hp flash red screen 35 warning"},
            {"Unit Health Update", "After a Health Update", "Matches briefly after a health update, such as damage or healing.", "hp heal damage hit hurt pet health update"},
            {"Unit Power Update", "After a Resource Update", "Matches briefly after an update to the selected resource.", "power mana energy rage focus combo points resource update pet power"},
        }},
        {"Travel & Location", {
            {"Zone Changed", "Zone Changed", "Matches after you enter another zone. You can include subzones.", "location area zone subzone"},
            {"Player Is Moving", "Moving", "Matches while you are moving.", "player run walk running speed movement bewegen"},
            {"Unit is Moving", "Unit Is Moving", "Matches while the selected unit is moving.", "run walk running speed movement bewegen"},
            {"Unit is Resting", "In a Rest Area", "Matches in a rest area, such as an inn or capital city.", "player resting rested inn city town tavern gasthaus"},
            {"Unit is Mounted", "Mounted", "Matches while you are on a mount.", "mount riding flying riding reittier"},
            {"Player Is On Taxi", "On a Taxi Flight", "Matches while a flight path is carrying you.", "taxi flight path flightpath flight master gryphon wyvern flugpunkt"},
            {"Mounted or Taxi", "Mounted or on a Taxi Flight", "Matches while you are on a mount or using a flight path.", "either mount flying taxi flight path flightpath gryphon reittier flugpunkt"},
            {"Taxi Map Is Open", "Flight Map Open", "Matches while the flight master's route map is open.", "taxi flight path flightpath flight master gryphon map flugpunkt"},
            {"Unit in Vehicle", "Unit in a Vehicle", "Matches while the selected unit is riding in a vehicle.", "vehicle passenger passenger seat fahrzeug"},
            {"Unit in Instance", "In an Instance", "Matches in the selected instance type, such as a dungeon or raid.", "player instance raid dungeon battleground arena pvp instanz"},
        }},
        {"Interface & Activity", {
            {"Bags Open", "Bags Open", "Matches while a player bag is open. The bank alone does not count.", "backpack containers bags inventory taschen"},
            {"Equipment Damaged", "Equipment Damaged", "Matches broken equipment. You can include Blizzard's low durability warnings.", "broken repair durability gear inventory"},
            {"Frame Is Visible", "Frame Is Visible", "Matches when the selected frame is shown and isn't fully transparent. A hidden parent can also hide the frame.", "ui panel window frame auction bank bags fenster"},
            {"Cursor Is Holding Something", "Cursor Holds an Item or Spell", "Matches while you are dragging something on the cursor.", "mouse cursor drag drop item spell maus"},
            {"Player is Interacting with NPC", "Interacting with an NPC", "Matches while interacting with an NPC, such as a vendor or quest giver.", "npc merchant vendor banker bank trainer gossip quest giver h\195\164ndler"},
            {"Minimap Ping", "After a Minimap Ping", "Matches briefly after you or a teammate pings the minimap.", "map minimap ping group alert"},
            {"Message Received in Chat", "Any Chat Line", "Matches after a chat window receives a line, including whispers, loot and system text. Excludes the combat log.", "chat message whisper text loot system chat line seconds"},
            {"Player is Typing in Chat", "Typing in Chat", "Matches while a chat input has keyboard focus, even before you type.", "chat typing edit input focus whisper"},
            {"Honor Update", "Honor Update", "Matches a player honor XP update on Retail or an honor gain notification on Classic Era and Forever.", "pvp honor honour gain ehre"},
            {"Reputation Changed", "Reputation Changed", "Matches reputation gain and loss notifications for any faction.", "reputation faction rep standing ruf"},
            {"Chat Activity", "Chat Activity", "Choose social messages or joined channels. Counts messages even when hidden by chat filters.", "whisper guild officer party raid instance say yell social channel general trade services"},
            {"Status Bar Changed", "Status Bar Changed", "Matches changes to the selected progress bar.", "experience xp reputation honor progress bar"},
            {"Player Gained XP", "After an XP Update", "Matches briefly after your experience updates.", "xp exp experience leveling erfahrung"},
            {"Player Gained Level", "After Leveling Up", "Matches briefly when you gain a level.", "level up levelup ding leveling"},
            {"Quest Activity", "Quest Activity", "Matches selected quest events or while a quest is ready to turn in.",
                "quest tracker objective tracker quest progress quest objective completed quest acceptance quest accepted quest turned in quest is complete quest ready to turn in questfortschritt"},
        }},
        {"Advanced", {
            {"Greater Than", "Compare Values", "Compares numbers or text, such as Combo Points against 3.", "equal greater less than comparison calculation thresholds"},
            {"Macro", "Macro Condition", "Uses WoW macro syntax. For example, [mod:shift] matches while Shift is held.", "macro modifier shift ctrl alt key hotkey"},
            {"Text Contains Text", "Text Contains", "Matches if the source contains the exact text you enter. Capitalization matters.", "text string contains substring name"},
            {"Change in Value", "After a Value Changes", "Matches briefly when a selected value changes.", "change in value after update"},
            {"Event Occurred Recently", "After a Custom Event", "Lets you choose an event and how long the rule matches afterward.", "event occurred recently time window seconds timer"},
            {"True", "Always Matches", "Matches every time the rule is evaluated.", "true always constant unconditional"},
            {"False", "Never Matches", "Provides a condition that always evaluates to false.", "false never constant disabled"},
        }},
    }) do
        for _, item in ipairs(group[2]) do
            rulePresentation[item[1]] = {label = item[2], description = item[3], keywords = item[4], category = group[1], order = order}
        end
    end

    function C.Operators(kind)
        local items = {}
        for _, item in ipairs(comparisons) do
            if not item.numeric or kind == "Number" then items[#items + 1] = item end
        end
        return items
    end

    function C.Comparison(name)
        for _, item in ipairs(comparisons) do
            if item.name == name then return item end
        end
    end

    function C.Caption(name)
        local def = Conditions.Parameters[name]
        return M.Label(labels[name] or def and (def.ui and def.ui.label or def.menuOverrideString) or name)
    end
    local travelModes = {
        {name = taxi, label = "Player Is On Taxi"},
        {name = mounted, label = "Player Is Mounted"},
        {name = "Or", label = "Either: On Taxi or Mounted", travelEither = true},
    }

    local function Available(name)
        local definition = Conditions.Parameters[name]
        return definition and (not definition.isHidden or definition.ui and definition.ui.expose)
            and not definition.unavailable and not definition.unavailableOnClient
    end

    function C.TravelChoices()
        local choices = {}
        for _, item in ipairs(travelModes) do
            if item.travelEither and Available(taxi) and Available(mounted)
                or not item.travelEither and Available(item.name) then
                choices[#choices + 1] = item
            end
        end
        return choices
    end

    function C.TravelMode(node)
        if not node then return end
        if node.name == taxi then return travelModes[1] end
        if node.name == mounted then return travelModes[2] end
        local children = node.Parameters
        if node.name ~= "Or" or not children or #children ~= 2 then return end
        local left, right = children[1].name, children[2].name
        if (left == taxi and right == mounted) or (left == mounted and right == taxi) then return travelModes[3] end
    end

    function C.IsRuleChoice(item)
        local name = item.name
        return item.travelEither or (name ~= "And" and name ~= "Or" and name ~= "Not" and name ~= "Condition")
    end
    local names = {
        ["Event Occurred Recently"] = {"Event", "Duration (seconds)"},
        ["Status Bar Changed"] = {"Bar"},
        ["Message Received in Chat"] = {"Duration (seconds)"},
        ["Seconds Since Event"] = {"Event"},
        ["Unit Health is Low"] = {"Unit", "Health below"},
        ["Unit Power is Low"] = {"Power type", "Unit", "Power below"},
        ["Unit in Range of Spell"] = {"Spell / range preset", "Unit"},
        ["Quest Is Complete"] = {"Quest ID (0 = any)"},
        ["Quest Activity"] = {"For"},
        ["Macro"] = {"Macro condition (e.g. [mod:shift])"},
        ["Text Contains Text"] = {"Text source", "Search text"},
        ["Frame Is Visible"] = {"Reference frame"},
    }

    function C.Accepts(expected, actual)
        if expected == "Any" then return true end
        if type(expected) == "table" then
            for _, kind in ipairs(expected) do if actual == kind then return true end end
            return false
        end
        return expected == actual
    end

    function C.IsSecret(node)
        if not node then return false end
        if node.name == "Unit Health is Low" and Conditions.Client.isMainline then return true end
        if node.name == "Unit Power is Low" and Conditions.Client.isMainline then
            local args = node.Parameters or {}
            local powerNode = args[1]
            local definition = powerNode and Conditions.Parameters[powerNode.name]
            if definition and definition.automaticPower then return true end
            local power = powerNode and (powerNode.value or (definition or {}).value)
            local unit = args[2] and (args[2].value or (Conditions.Parameters[args[2].name] or {}).value)
            return not (unit == "player" and Conditions.IsPublicSecondaryPowerType(power))
        end
        return false
    end

    function C.ContainsSecret(node)
        if C.IsSecret(node) then return true end
        for _, child in ipairs(node and node.Parameters or {}) do
            if C.ContainsSecret(child) then return true end
        end
        return false
    end

    -- Choose a condition category for the chooser. Explicit UI metadata wins over
    -- name and type heuristics, which in turn precede the engine category aliases.
    local function Category(name, definition)
        if definition.ui and definition.ui.category then return M.Label(definition.ui.category) end
        if name:find("Quest", 1, true) then return "Quests" end
        if name:find("Event", 1, true) or definition.type == "Event" then
            if definition.category ~= "Travel" then return "Events" end
        end
        if definition.type == "Frame" or name:find("Frame", 1, true) then return "Frames" end
        if name:find("Health", 1, true) or name:find("Power", 1, true) or definition.type == "Power" then return "Health & Power" end
        if name:find("Range", 1, true) or name:find("range", 1, true) then return "Range & spells" end
        if name:find("Combat", 1, true) or name:find("Casting", 1, true) or name:find("Resting", 1, true)
            or name:find("Dead", 1, true) or name:find("Ghost", 1, true) then return "Combat & player states" end
        local aliases = {Unit = "Units & targets", Quest = "Quests", Travel = "Travel", Math = "Numbers & comparisons",
            Logic = "Logic & groups", Text = "Text", ["User-Entered"] = "Custom values", Misc = "Other", Kong = "Frames"}
        return aliases[definition.category] or M.Label(definition.category or "Other")
    end

    -- Build the chooser for an expected type. A Truth slot also accepts events via
    -- a time window. Omit client-excluded definitions but label unavailable entries.
    function C.Items(expected, context)
        local items = {}
        for name, definition in pairs(Conditions.Parameters) do
            local exposed = not definition.isHidden or (definition.ui and definition.ui.expose)
                or (name == "Frame has Mouse Focus" and Conditions.Client.isMainline and C.ContainsSecret(context))
            local eventWindow = expected == "Truth" and definition.type == "Event"
            if name ~= "Quest Update" and exposed and not definition.unavailableOnClient
                and (C.Accepts(expected, definition.type) or eventWindow) then
                local category = advanced[name] and "Advanced" or Category(name, definition)
                local label = C.Caption(name)
                local help = UI.Compatibility.ConditionHelp(name, M.Label(definition.description))
                if eventWindow then
                    category, label = (category == "Quests" or category == "Travel") and category or "Events", label .. " within a time window"
                elseif definition.isVisualSecretGate or definition.type == "Power" then
                    category = "Health & Power"
                end
                if definition.unavailable then label = label .. " [unavailable]" end
                items[#items + 1] = {name = name, label = label, category = category,
                    help = help, eventWindow = eventWindow, unavailable = definition.unavailable,
                    secret = definition.isVisualSecretGate or (definition.type == "Power" and Conditions.Client.isMainline and not Conditions.IsPublicSecondaryPowerType(definition.value))}
                if name == "Unit Power is Low" and Conditions.Client.isMainline then
                    items[#items].label = label .. " (primary power)"
                    items[#items].power = "Mana"
                    items[#items + 1] = {name = name, label = "Power is low (secondary resource)",
                        category = "Health & Power", help = help, power = "Combo Points"}
                end
            end
        end
        if expected == "Truth" and Available(taxi) and Available(mounted) then
            local item = M.Copy(travelModes[3])
            item.category = "Travel"
            item.help = "Matches when you are on a taxi flight or mounted."
            items[#items + 1] = item
        end
        if expected == "Truth" then
            items[#items + 1] = {name = "Greater Than", label = "Compare values", category = "Advanced", comparison = true,
                help = "Compare numbers or text. Use Unit is Unit to compare unit identities."}
        end
        if M.MapSelection() and Conditions.Client.isMainline then
            for i = #items, 1, -1 do
                local item = items[i]
                if item.secret or item.name == "Unit in Range of Spell" then table.remove(items, i) end
            end
        end
        table.sort(items, function(a, b)
            if a.name == "Auto" or b.name == "Auto" then return a.name == "Auto" and b.name ~= "Auto" end
            if a.category == b.category then return a.label:lower() < b.label:lower() end
            return a.category < b.category
        end)
        return items
    end

    function C.EventSeconds(name)
        local definition = Conditions.Parameters[name]
        local ui = definition and definition.ui
        return ui and ui.duration or seconds.default
    end

    function C.Create(item)
        if item.travelEither then return M.Node("Or", M.Default(taxi), M.Default(mounted)) end
        if item.literal then
            return item.name == "User-Entered Number" and M.Number(item.value)
                or {name = item.name, value = item.value}
        end
        local node = M.Default(item.name)
        if item.power and Conditions.Parameters[item.power] then node.Parameters[1] = M.Default(item.power) end
        if item.eventWindow then
            node = M.Node("Event Occurred Recently", node, M.Number(C.EventSeconds(item.name)))
        end
        return node
    end

    function C.RuleItems(context)
        local items = {}
        for _, item in ipairs(C.Items("Truth", context)) do
            if C.IsRuleChoice(item) and (item.comparison or not C.Comparison(item.name)) then
                local key = item.travelEither and "Mounted or Taxi"
                    or item.power == "Mana" and "Primary Power"
                    or item.power == "Combo Points" and "Secondary Power" or item.name
                local presentation = rulePresentation[key]
                if presentation then
                    item.keywords = presentation.keywords .. " " .. item.label
                    item.label = presentation.label
                    item.description = UI.Compatibility.ConditionHelp(item.name, presentation.description)
                    item.category, item.categoryOrder = presentation.category, presentation.order
                    if item.unavailable then item.label = item.label .. " [unavailable]" end
                elseif item.name == "Frame has Mouse Focus" then
                    item.label, item.description = "Mouse Over This Frame", "Matches while the pointer is over this frame."
                    item.category, item.categoryOrder, item.keywords = "Interface & Activity", 4, "mouseover hover cursor"
                end
                items[#items + 1] = item
            end
        end
        return items
    end

    -- Only expression operands can consume computed text or elapsed time.
    local function AllowedChoice(item, field)
        local name = item.name
        local def = Conditions.Parameters[name]
        if not def or calculations[name] or C.Comparison(name) then return false end
        if name == "Seconds Since Event" or name == "Combine Text" then
            if not field or not field.expression then return false end
        end
        if not field then return true end
        if field.units and not field.units[name] then return false end
        if field.power and not Conditions.IsPublicSecondaryPowerType(def.value) then return false end
        if field.expression and (item.unavailable or def.type == "Event") then return false end
        return true
    end

    -- Narrow the catalog to valid choices for this field. Fixed inputs expose only
    -- their literal, even if the underlying type also accepts expressions.
    function C.ParameterItems(binding, context)
        local field = binding.parameter
        if field and field.fixed then
            local name = field.fixed.text and "User-Entered Text" or "User-Entered Number"
            return {{name = name, label = field.fixed.text and "Use fixed text" or "Use fixed number",
                literal = true, value = field.fixed.default}}
        end
        local items = {}
        local expression = field and field.expression
        for _, item in ipairs(C.Items(binding.expected, context)) do
            if AllowedChoice(item, field) then
                if expression and item.name == "User-Entered Number" then item.label = "Fixed number" end
                if expression and item.name == "User-Entered Text" then item.label = "Fixed text" end
                if Conditions.Client.isMainline and secondaryPower[item.name] then item.power = "Combo Points" end
                items[#items + 1] = item
            end
        end
        return items
    end

    function C.Calculations()
        local items = {}
        for name in pairs(calculations) do
            items[#items + 1] = {name = name, label = name, category = "Calculation"}
        end
        return items
    end

    local function SetLiteral(field, name, ui)
        local index, spec = field.index, numeric[name]
        if spec and spec.fixed == percent and spec.slot == index then field.fixed = percent
        elseif ui and ui.index and index == 1 then
            field.fixed, field.label = ui.index, ui.index.label
        elseif spec and (spec.all or spec.slot == index) then field.fixed = spec.fixed
        elseif name == "Quest Is Complete" and index == 1 then field.fixed = questID
        elseif name == "Macro" or (name == "Text Contains Text" and index == 2) then
            field.fixed = {text = true, default = name == "Macro" and "[mod:shift]" or ""}
        end
    end

    -- Keep the original kind for unit and power restrictions. Only then narrow
    -- a comparison's right side to the type of its left operand.
    local function SetExpression(field, node, comparison)
        local name, index = node.name, field.index
        if comparison then
            local left, kind = M.Type(node.Parameters[1]), field.expected
            local selectable = kind == "Number" or left == "Number" or left == "Text" or left == "Truth"
            field.expected = index == 1 and selectable and {"Number", "Text"} or left or kind
            field.label = index == 1 and "Value source" or "Compare with"
            field.expression = true
        elseif calculations[name] then
            field.label = index == 1 and "First value" or "Second value"
            field.expression = true
        elseif (name == "Text Contains Text" and index == 1) or name == "Combine Text" then
            field.expression = true
        end
    end

    function C.Parameters(node)
        local result = {}
        local name = node.name
        local definition = Conditions.Parameters[name]
        local types = definition and definition.ParameterTypes or {}
        if definition and not definition.unavailable and #types == 0 then return result end
        local ui = definition and definition.ui
        local labels = (ui and ui.parameterLabels) or names[name]
        local comparison = C.Comparison(name)
        for index, child in ipairs(node.Parameters or {}) do
            local kind = types[index] or "Any"
            local label = labels and labels[index] or (type(kind) == "string" and kind or table.concat(kind, " / "))
            local field = {node = child, expected = kind, label = M.Label(label), index = index}
            SetLiteral(field, name, ui)
            if Conditions.Client.isMainline then
                if kind == "Unit" then field.units = mainlineUnits[name] end
                if kind == "Power" then field.power = secondaryPower[name] end
            end
            SetExpression(field, node, comparison)
            result[#result + 1] = field
        end
        return result
    end

    function C.RuleStatus(trigger)
        local preview = UI.secretPreview or {}
        if preview.invalidRules and preview.invalidRules[trigger] then
            local node = preview.invalidRules[trigger]
            local unit = node.name == "Unit Health is Low" and "Player or Pet" or "Player"
            return "Unsupported Secret rule", true, M.Summary(node) .. " needs " .. unit
                .. ", a fixed threshold and supported AND/OR/NOT logic. The entire rule is skipped."
        end
        local inactive = preview.inactiveRules and preview.inactiveRules[trigger]
        if inactive == "unavailable_pet" then
            return "No Pet - rule inactive", true, "The entire rule is inactive while your pet is absent."
        end
        if inactive == "unavailable_power" then
            return "Unavailable resource - rule inactive", true, "The entire rule is inactive while the selected resource is unavailable."
        end
        if inactive == "unsupported_power" then
            return "Unavailable on this client - rule inactive", true, "This client does not support the saved resource. The rule and its parameters are preserved."
        end
        local reason, first = nil, false
        local function Visit(node)
            if not node then return end
            if preview.first == node then first = true end
            local value = (preview.reasons or {})[node]
            local definition = Conditions.Parameters[node.name]
            if definition and definition.unavailableOnClient then
                value = definition.type == "Power" and "unsupported_power" or "unsupported_condition"
            end
            if value and (not reason or value == "unsupported_power" or reason == "extra") then reason = value end
            for index in ipairs(definition and definition.ParameterTypes or {}) do Visit(node.Parameters and node.Parameters[index]) end
        end
        Visit(trigger.Condition)
        if reason == "unsupported_condition" then return "Unavailable on this client", true,
            "This condition is unavailable here. Its settings are preserved." end
        if reason == "unsupported_power" then return "Unavailable on this client", true,
            "This saved resource is not supported by this client. Its selection and parameters are preserved." end
        if reason == "unavailable_power" then
            local explanation = "This character has no usable resource for this Power condition. The condition is inactive."
            if preview.supported then explanation = explanation .. " It leaves the Secret slot available." end
            return "Unavailable resource", not first, explanation .. " Other conditions in this rule can still apply."
        end
        if reason == "extra" then return first and "Additional Secret input ignored" or "Ignored: another Secret rule takes priority", not first,
            "Only the first applicable Secret input, in rule and nested parameter order, drives Secret rendering. Later Secret inputs are omitted. Ordinary inputs can still apply. This preview uses the current draft." end
        return nil, false
    end

    function C.Status(node)
        local definition = Conditions:DefinitionFor(node)
        if definition and definition.unavailableOnClient then return "Unavailable on this client - saved selection retained" end
        local reason = UI.secretPreview and UI.secretPreview.reasons[node]
        if reason == "unavailable_pet" then return "No Pet - this Secret rule is inactive until your pet is available" end
        if reason == "unavailable_power" then return "Unavailable resource - inactive on this character; editable and preserved" end
        if reason == "unsupported_power" then return "Unavailable on this client - editable and preserved" end
        if reason == "invalid_secret" then return "Unsupported Secret expression - the entire rule is skipped" end
        if reason == "extra" then return "Ignored: another Secret rule takes priority - current draft preview" end
        if not definition or definition.unavailable then
            return "Unavailable on this client. Stored data remains editable and is preserved."
        elseif C.ContainsSecret(node) then
            return "Visual Secret rule: only the first applicable Secret source per frame drives alpha. "
                .. "Use a fixed threshold and AND / OR / NOT. Health supports Player or Pet (experimental). Power supports Player."
        end
        return UI.Compatibility.ConditionHelp(node.name, M.Label(definition.description))
    end
end
