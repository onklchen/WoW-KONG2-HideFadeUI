-- Optional frame behavior follows committed ownership. Each feature chooses
-- at most one eligible owner without walking the entire frame registry.
local _, A = ...
local features, registered = {}, {}
A.FrameFeatures = features

function features.Register(key, applies, enable, disable)
    registered[key] = {applies = applies, enable = enable, disable = disable}
end

function features.Sync()
    for key, feature in pairs(registered) do
        local region = feature.applies(key)
        if region ~= feature.owner then
            if feature.owner then feature.disable(key) end
            feature.owner = region
            if region then feature.enable(region, key) end
        end
    end
end

function features.Reset()
    for key, feature in pairs(registered) do
        if feature.owner then
            feature.owner = nil
            feature.disable(key)
        end
    end
end
