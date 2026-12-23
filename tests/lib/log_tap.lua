--[[
What reaches KOReader's crash.log on every device, with Console Debug off: the
plugin's notices, warnings and errors, and every `print` (KOReader's start
script sends the program's output to the same file). The plugin's debug lines
are not among them: they are switched on by Console Debug.
]]

local LogTap = {}

--- Run something and hand back what it wrote into the log.
--- @param run function
--- @return string one line each, the values joined as KOReader's logger joins them
function LogTap.of(run)
    local logger = require("koassistant.core.logger")
    local lines, saved = {}, {}
    local function take(...)
        local line = {}
        for i = 1, select("#", ...) do line[i] = tostring((select(i, ...))) end
        lines[#lines + 1] = table.concat(line, " ")
    end
    for _idx, level in ipairs({ "info", "warn", "err" }) do
        saved[level] = rawget(logger, level)
        rawset(logger, level, take)
    end
    local saved_print = print
    rawset(_G, "print", take)
    local ok, err = pcall(run)
    rawset(_G, "print", saved_print)
    for _idx, level in ipairs({ "info", "warn", "err" }) do rawset(logger, level, saved[level]) end
    if not ok then error(err, 0) end
    return table.concat(lines, "\n")
end

return LogTap
