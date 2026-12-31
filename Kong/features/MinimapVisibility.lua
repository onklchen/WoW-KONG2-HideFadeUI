-- Map, container and cluster share a single visibility controller. Only
-- the two stock parents may be hidden. The map always owns its local state.
local _, A = ...
local Map = {}
A.MinimapVisibility = Map
local Native, Runtime = A.NativeVisibility, A.FrameRuntime
local readable, secret = A.RegionAccess.CanRead, A.Conditions.IsSecretValue
local owner
-- Keep the hot alpha guard to identity comparisons. Refresh the stock
-- child on relationship sync and validate live parents before each hide.
local knownCluster, knownContainer
local function Container()
    local cluster = _G.MinimapCluster
    knownCluster, knownContainer = cluster, nil
    if readable(cluster) then
        local child = cluster.MinimapContainer
        if not secret(child) then knownContainer = child end
    end
    return knownContainer
end

function Map.IsMap(region)
    if not region then return false end
    if not rawequal(knownCluster, _G.MinimapCluster) then Container() end
    return rawequal(region, _G.Minimap) or rawequal(region, _G.MinimapCluster)
        or rawequal(region, knownContainer)
end

local function Candidate(region, key)
    if secret(region) or not region then return end
    local record = Kong_Frames[region]
    if record and record[key] and readable(region) and Runtime.Enabled(record, region) then return region end
end

function Map.Select(key)
    local container = Container()
    return Candidate(_G.Minimap, key) or Candidate(_G.MinimapCluster, key) or Candidate(container, key)
end

local function Read(frame, method)
    if not readable(frame) then return end
    local ok, value = pcall(frame[method], frame)
    if ok and not secret(value) then return value end
end

-- Revalidate the two stock links on layout changes and visibility decisions.
-- Hover only needs the resolved surface and the remaining visible links.
local function Resolve(_, settings)
    local cluster, container, map = _G.MinimapCluster, Container(), _G.Minimap
    if not readable(cluster) or not readable(container) or not readable(map) then return end
    if map == container or map == cluster or container == cluster then return end
    if Read(map, "GetParent") == container and Read(container, "GetParent") == cluster then
        return settings.minimapHide == "cluster" and cluster or container, map
    end
end

local function CanReveal(target, map)
    if Read(map, "IsShown") ~= true then return false end
    if target == knownContainer then return Read(knownCluster, "IsVisible") == true end
    return target == knownCluster and Read(knownContainer, "IsShown") == true
        and Read(Read(knownCluster, "GetParent"), "IsVisible") == true
end

function Map.Owner() return owner end

local function Enable(region)
    owner = region
    Native.Enable(region, Resolve, CanReveal)
end

local function Disable()
    local old = owner
    owner = nil
    Native.Disable(old)
end

A.FrameFeatures.Register("minimapHide", Map.Select, Enable, Disable)
