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
Describe("Chat Activity", "Counts messages even if your chat window filters them out.", "Chat activity ({1})", {duration = 8})
Describe("Social Chat", "Whispers, party, raid, instance, guild and officer messages.")
Describe("Whispers", "Incoming character and Battle.net whispers.")
Describe("Party or Raid", "Includes instance chat, leaders and raid warnings.")
Describe("Guild Chat", "Guild and officer messages.")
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
Describe("Message Received in Chat", "Includes whispers, system and addon lines sent to any chat window. Excludes the combat log.", "Chat line within {1} seconds", {label = "Recent Chat Line"})
Describe("Player is Typing in Chat", "Matches while a chat input has keyboard focus, even if it is empty.", "Chat input focused", {label = "Chat Input Focused"})
Describe("Chat Message Received", "Occurs when a chat message is received", "Chat message received")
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
