-- Details! names and embed notifications. The window owner decides which
-- parts need independent opacity and when to rebuild their links.
local _, addon = ...
local provider = {}
addon.DetailsProvider = provider

function provider.WindowID(name)
    return name:match("^DetailsBaseFrame(%d+)$")
end

function provider.VisitParts(id, include)
    include(_G["DetailsRowFrame" .. id])
    include(_G["Details_SwitchButtonFrame" .. id])
    include(_G["Details_WindowFrameAntiMenuOverlap" .. id])
end

function provider.WatchEmbed(ensureHook, changed)
    local details = _G.Details
    local embed = details and details.chat_embed
    if not embed then return end
    for _, key in ipairs({"DoEmbed", "ReleaseEmbed"}) do
        if type(embed[key]) == "function" then ensureHook(embed, key, hooksecurefunc, key, changed) end
    end
end
