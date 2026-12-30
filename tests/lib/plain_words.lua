--- Settings for a test that reads the words of a window: KOAssistant's emojis are on by
--- default (B1196), so its three switches are off here unless the test sets them.
--- @param features table|nil the test's own settings; the switches are written into it
--- @return table features
local SWITCHES = { "enable_emoji_icons", "enable_emoji_panel_icons", "enable_data_access_indicators" }

return function(features)
    features = features or {}
    for _idx, key in ipairs(SWITCHES) do
        if features[key] == nil then features[key] = false end
    end
    return features
end
