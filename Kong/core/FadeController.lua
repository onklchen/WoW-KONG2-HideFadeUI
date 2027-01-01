-- One transition per UI region. A small pool reuses completed transition records.
local _, addon = ...
local controller = {}
addon.FadeController = controller

local Conditions = addon.Conditions
local IsSecret = Conditions.IsSecretValue
local transitions = setmetatable({}, { __mode = "k" })
local active = setmetatable({}, { __mode = "k" })
local freeMotions = {}
local nextGeneration = 0
local MAX_FREE_MOTIONS = 8
local clock = GetTime
local updateFrame = CreateFrame("Frame")
local updating = false

local function RefreshUpdates()
    local required = next(active) ~= nil
    if required == updating then return end
    updating = required
    updateFrame:SetScript("OnUpdate", required and controller.Update or nil)
end

-- The caller supplies the Blizzard combat/secret-value guards.
function controller.Configure(writeAlpha)
    controller.writeAlpha = writeAlpha
end

function controller.Cancel(region)
    local motion = transitions[region]
    if not motion then return end
    transitions[region], active[region] = nil, nil
    Conditions:CancelScheduled(motion)
    motion.generation, motion.writer = nil, nil
    motion.from, motion.target, motion.begin, motion.span, motion.delay, motion.speed = nil, nil, nil, nil, nil, nil
    if #freeMotions < MAX_FREE_MOTIONS then freeMotions[#freeMotions + 1] = motion end
    RefreshUpdates()
end

function controller.ReleaseUnused()
    freeMotions = {}
end

local function Advance(region, motion, now)
    local generation = motion.generation
    local position = motion.span == 0 and 1 or math.min(1, (now - motion.begin) / motion.span)
    local alpha = motion.from + (motion.target - motion.from) * position
    -- A SetAlpha hook can replace this transition while the write is in progress.
    local ok = (motion.writer or controller.writeAlpha)(region, alpha, position)
    if motion.generation == generation and transitions[region] == motion and (not ok or position == 1) then
        controller.Cancel(region)
    end
end

local function WaitForStart(region, motion)
    local generation = motion.generation
    local ok, scheduled = pcall(Conditions.Schedule, Conditions, motion, motion.begin - clock(), function()
        if motion.generation ~= generation or transitions[region] ~= motion then return end
        local now = clock()
        if now < motion.begin then
            WaitForStart(region, motion)
        elseif motion.span == 0 or now - motion.begin >= motion.span then
            Advance(region, motion, now)
        else
            active[region] = motion
            RefreshUpdates()
        end
    end)
    if not ok or not scheduled then
        -- Older clients without usable native timers retain the time-based driver.
        Conditions:CancelScheduled(motion)
        active[region] = motion
        RefreshUpdates()
    end
end

function controller.IsRunning(region)
    return transitions[region] ~= nil
end

-- Only the waiting phase can be retimed. An active fade keeps its progress.
function controller.PendingDelay(region)
    local current = transitions[region]
    if current and current.begin > clock() then return current.delay end
end

local function Finite(value)
    return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

-- A transient group may supply one writer for all members. It never owns a
-- frame record, a saved transition or a separate delayed-start timer.
function controller.Start(region, initial, target, seconds, delay, speed, writer)
    if speed == nil then controller.Cancel(region) end
    if IsSecret(initial) or IsSecret(target) or IsSecret(seconds) or IsSecret(delay)
        or type(initial) ~= "number" or type(target) ~= "number" then return false end
    local write = writer or controller.writeAlpha
    if not write then return false end

    if not Finite(initial) or not Finite(target)
        or (seconds ~= nil and not Finite(seconds)) or (delay ~= nil and not Finite(delay)) then return false end
    local wait, span = math.max(0, delay or 0), math.max(0, seconds or 0)
    initial, target = math.max(0, math.min(1, initial)), math.max(0, math.min(1, target))
    local previous = transitions[region]
    -- Rule requests carry their speed independently of the remaining distance.
    if speed ~= nil and previous and previous.target == target
        and previous.delay == wait and previous.speed == speed then return true end
    local previousTarget = previous and previous.target
    if previous then controller.Cancel(region) end
    if previousTarget ~= nil and previousTarget ~= target and initial == target then return true end
    if wait == 0 and (span == 0 or initial == target) then return write(region, target) end
    local begin = clock() + wait
    if begin == math.huge then return false end
    local motion = table.remove(freeMotions) or {}
    nextGeneration = nextGeneration + 1
    motion.generation = nextGeneration
    motion.from, motion.target, motion.begin, motion.span, motion.delay, motion.speed = initial, target, begin, span, wait, speed
    motion.writer = writer
    transitions[region] = motion
    -- Group writers share the same cancellable deadline as individual fades.
    if wait > 0 then
        WaitForStart(region, motion)
    else
        active[region] = motion
        RefreshUpdates()
    end
    return true
end

-- Store values rather than a pooled motion or timer handle.
function controller.Capture(region)
    local current = transitions[region]
    if not current then return end
    return {from = current.from, target = current.target, begin = current.begin,
        span = current.span, delay = current.delay, speed = current.speed}
end

function controller.Restore(region, saved)
    controller.Cancel(region)
    nextGeneration = nextGeneration + 1
    saved.generation = nextGeneration
    transitions[region] = saved
    local now = clock()
    if now < saved.begin then
        WaitForStart(region, saved)
        controller.writeAlpha(region, saved.from)
    else
        active[region] = saved
        RefreshUpdates()
        Advance(region, saved, now)
    end
end

function controller.Update()
    local now = clock()
    for region, motion in pairs(active) do
        if now >= motion.begin then Advance(region, motion, now) end
    end
end
