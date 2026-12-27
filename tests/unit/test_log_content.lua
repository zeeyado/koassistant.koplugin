--[[
What the plugin writes into KOReader's crash.log (B381). Readers attach that
file to public bug reports, and warnings and notices reach it on every device,
with Console Debug off as well: no line may carry the reader's own things. The
rule is "log lengths, never content".

Here, read from the source: every call of the logger and every `print`, at
every level. One that hands over something named like content (a title, a name,
a word, a text, an answer, an address) fails, unless it hands over its length
(#text) or stands in EXCEPTIONS below with the reason why it may.

What single paths write when they run is with the tests of those paths: an
answer that cannot be read and a request's address (test_lost_connection), a
line of a stream that is no event (test_stream_ratelimit_marker), merges
(test_flow_xray_merges). The rename an update folds is here. They read what
was written through tests/lib/log_tap.lua, or a logger of their own.

Run: lua tests/unit/test_log_content.lua  (or lua tests/run_tests.lua --unit)
]]

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local plugin_dir = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  What the plugin writes into the log")
print(string.rep("=", 50))

-- ------------------------------------------------------------ the calls

--- The arguments of a call as they stand in the source: from its opening
--- bracket to the closing one, texts and comments kept apart.
--- @return string the arguments without the words of texts, without comments
--- @return string the first text among them (the line's own words)
local function arguments(src, from)
    local out, first, depth, i = {}, nil, 1, from
    while i <= #src and depth > 0 do
        local c = src:sub(i, i)
        if c == '"' or c == "'" then
            local j = i + 1
            while src:sub(j, j) ~= c do
                if src:sub(j, j) == "\\" then j = j + 1 end
                j = j + 1
            end
            first = first or src:sub(i + 1, j - 1)
            out[#out + 1] = '""'
            i = j + 1
        elseif src:sub(i, i + 1) == "--" then
            i = src:find("\n", i, true) or #src
        else
            if c == "(" then depth = depth + 1 elseif c == ")" then depth = depth - 1 end
            if depth > 0 then out[#out + 1] = c end
            i = i + 1
        end
    end
    return table.concat(out), first or ""
end

--- What of a call's arguments is handed over as it is: every name in them,
--- without the ones whose length or type alone is asked, and without the ones
--- that are only looked at (`x and #x`, `x ~= ""`). A piece of a text is that
--- text (`answer:sub(1, 200)`).
local function handedOver(args)
    args = args:gsub("#[%w_%.:]+%b()", " "):gsub("#%b()", " "):gsub("#[%w_%.:]+", " ")
    for _idx, measure in ipairs({ "type", "addressForLog", "kindOfBody" }) do
        args = args:gsub("%f[%w_]" .. measure .. "%b()", " ")
    end
    args = args:gsub("[%w_%.:]+%s*[=~]=%s*\"\"", " "):gsub("[%w_%.:]+%s+and%f[^%w_]", " ")
    local found = {}
    for path in args:gmatch("[%a_][%w_%.:]*") do
        found[#found + 1] = path:gsub(":g?sub$", ""):gsub(":g?match$", "")
    end
    return found
end

-- Names that hold the reader's things, wherever they stand
local CONTENT = { ["parsed.error"] = true }  -- (a model's own words for declining)
for word in ([[title doc_title book_title titles author authors doc_author name names keep_name drop_name
    item_name entity_name word clean_word words query text page_text prompt_text book_text selected_text
    highlighted_text content message answer response full_response result body err_body sentence passage
    description definition note quote aliases line book_str prompt partial_data raw url request_url address
    api_key key_value]]):gmatch("%S+") do
    CONTENT[word] = true
end

-- { the file, the level, the line's first words, what is handed over, why it may be }
local ERROR, DEBUG = "the error a failed pcall gave", "Console Debug writes requests and answers, and says so"
local EXCEPTIONS = {
    { "main.lua", "warn", "KOAssistant: could not follow a folder move:", "result", ERROR },
    { "koassistant/request/context_extractor.lua", "warn", "ContextExtractor: Failed", "text", ERROR },
    { "koassistant/storage/backup_manager.lua", "err", "BackupManager: stopped by an error:", "result", ERROR },
    { "koassistant/tools/book_tools.lua", "dbg", "BookTools diag empty page", "result", ERROR },
    { "koassistant/core/debug_utils.lua", "print", "", "text", DEBUG },
    { "koassistant/request/gpt_query.lua", "warn", "KOAssistant: non-200 raw body:", "body",
        "asked for by Console Debug: the line stands behind that switch" },
    { "koassistant/request/gpt_query.lua", "dbg", "Unparsed response:", "full_response", DEBUG },
    { "koassistant/request/stream_handler.lua", "dbg", "Stream ended with no content", "partial_data", DEBUG },
    { "koassistant/request/stream_handler.lua", "dbg", "Unrecognized line:", "line", DEBUG },
    { "koassistant/ui/dialogs.lua", "dbg", "KOAssistant: unparseable X-Ray response", "answer", DEBUG },
    { "koassistant/images/image_generator.lua", "dbg", "KOAssistant: image gen result:", "raw", DEBUG },
    { "koassistant/request/gpt_query.lua", "print", "Failed to load ", "name", "a provider's handler" },
    { "koassistant/prompts/action_service.lua", "warn", "ActionService: custom action ", "text",
        "the name of an action in the reader's own file that is left out: they have to find it" },
    { "koassistant/ui/dialogs.lua", "dbg", "Adding button for prompt: ", "text", "an action's name" },
    { "koassistant/ui/dialogs.lua", "dbg", "KOAssistant: Executing quick action - ", "text", "an action's name" },
    { "koassistant/request/stream_handler.lua", "dbg", "KOAssistant: text stream closed:", "line", "how the stream was drawn, in numbers" },
    { "koassistant/request/stream_markdown.lua", "dbg", "KOAssistant: Markdown stream closed:", "line", "how the stream was drawn, in numbers" },
    { "koassistant/ui/chatgptviewer.lua", "dbg", "KOAssistant: restorePlace txt", "line", "a line's number" },
}

local function files()
    local pipe = assert(io.popen('cd "' .. plugin_dir .. '" && ls main.lua && find koassistant -name "*.lua" | LC_ALL=C sort'))
    local list = {}
    for path in pipe:lines() do list[#list + 1] = path end
    pipe:close()
    return list
end

--- fn(path, line number, level, arguments, the line's own words) for every call
local function eachCall(fn)
    local n = 0
    for _idx, path in ipairs(files()) do
        local f = assert(io.open(plugin_dir .. "/" .. path, "r"))
        local src = "\n" .. f:read("*a")
        f:close()
        for _idx2, pattern in ipairs({ "logger%.(%l+)%s*()%(", "logger\"%)%.(%l+)%s*()%(", "[^%w_%.:\"](print)%s*()%(" }) do
            local at = 1
            while true do
                local a, b, level, open_at = src:find(pattern, at)
                if not a then break end
                at = b + 1
                local line_start = src:sub(1, a):match(".*()\n")
                if not src:sub(line_start, a):find("%-%-") and level ~= "setEnabled" then
                    local args, words = arguments(src, open_at + 1)
                    n = n + 1
                    fn(path, select(2, src:sub(1, a):gsub("\n", "")), level, args, words)
                end
            end
        end
    end
    return n
end

TestRunner:test("no call hands the log a title, a name, a text or an address", function()
    local used, wrong = {}, {}
    local n = eachCall(function(path, line, level, args, words)
        for _idx, name in ipairs(handedOver(args)) do
            local what = CONTENT[name] and name or name:match("([%w_]+)$")
            if CONTENT[what] then
                local allowed
                for i, e in ipairs(EXCEPTIONS) do
                    if e[1] == path and e[2] == level and e[4] == what and words:find(e[3], 1, true) == 1 then
                        allowed, used[i] = true, true
                    end
                end
                if not allowed then
                    wrong[#wrong + 1] = string.format("%s:%d %s: %s (%s)", path, line, level, what, words)
                end
            end
        end
    end)
    TestRunner:assertTrue(n > 800, "the calls were found (" .. n .. ")")
    TestRunner:assertTrue(#wrong == 0, #wrong .. " calls hand over content; log its length instead (#text):\n        "
        .. table.concat(wrong, "\n        "))
    for i, e in ipairs(EXCEPTIONS) do
        TestRunner:assertTrue(used[i], "an exception that no call needs any more: " .. e[1] .. ", " .. e[3])
    end
end)

TestRunner:test("what stands behind Console Debug is behind it", function()
    local f = assert(io.open(plugin_dir .. "/koassistant/request/gpt_query.lua", "r"))
    local src = f:read("*a")
    f:close()
    local raw_body = assert(src:find("KOAssistant: non-200 raw body:", 1, true), "the refusal's body")
    TestRunner:assertTrue(src:sub(raw_body - 120, raw_body):find("config.features.debug then", 1, true) ~= nil)
    -- each request and answer that a handler prints whole
    for _idx, path in ipairs(files()) do
        local g = assert(io.open(plugin_dir .. "/" .. path, "r"))
        local lines = {}
        for line in g:lines() do lines[#lines + 1] = line end
        g:close()
        for i, line in ipairs(lines) do
            if line:find("DebugUtils.print(", 1, true) and not line:find("^function") then
                local above = table.concat(lines, "\n", math.max(1, i - 8), i)
                TestRunner:assertTrue(above:find("features%.debug") ~= nil or (above:find("if debug_enabled then", 1, true) ~= nil
                    and table.concat(lines, "\n"):find("debug_enabled = config.features and config.features.debug", 1, true) ~= nil),
                    path .. ":" .. i)
            end
        end
    end
end)

TestRunner:test("a rename that an update folds: how long the names are, never the names", function()
    local XrayParser = require("koassistant.xray.xray_parser")
    local stored = { type = "fiction", characters = { { name = "The Lamp Man", description = "Keeps the lamp." } } }
    local update = { characters = { { name = "Elias Marsh", aliases = { "The Lamp Man" }, description = "Keeps the lamp, and his name is out." } } }
    local merged
    local log = require("log_tap").of(function() merged = XrayParser.merge(stored, update) end)
    TestRunner:assertEqual(#merged.characters, 1, "the fixture: a rename")
    TestRunner:assertTrue(log:find("folded a rename, a name of 12 bytes into one of 11", 1, true) ~= nil, log)
    for _idx, name in ipairs({ "Lamp", "Elias", "Marsh" }) do
        TestRunner:assertTrue(log:find(name, 1, true) == nil, name .. " in: " .. log)
    end
end)

return TestRunner:summary()
