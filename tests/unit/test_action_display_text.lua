-- Unit tests for ActionService.getActionDisplayText (audit quick win): pure,
-- static, high-branch, previously untested. A lying badge is a trust bug.

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")

local ActionService = require("koassistant.prompts.action_service")
local DT = ActionService.getActionDisplayText

local TestRunner = { passed = 0, failed = 0 }
function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then self.passed = self.passed + 1; print("    ✓ " .. name)
    else self.failed = self.failed + 1; print("    ✗ " .. name); print("      Error: " .. tostring(err)) end
end
function TestRunner:eq(a, b, msg)
    if a ~= b then error(string.format("%s: expected %s, got %s",
        msg or "eq", tostring(b), tostring(a)), 2) end
end
function TestRunner:has(s, sub, msg)
    if not s:find(sub, 1, true) then error((msg or "missing") .. ": " .. sub .. " in " .. s, 2) end
end
function TestRunner:hasnt(s, sub, msg)
    if s:find(sub, 1, true) then error((msg or "unexpected") .. ": " .. sub .. " in " .. s, 2) end
end

local IND = { enable_data_access_indicators = true }

print("")
print(string.rep("=", 50))
print("  Unit Tests: Action Display Text")
print(string.rep("=", 50))

TestRunner:test("indicators off: bare text, whatever the flags", function()
    TestRunner:eq(DT({ text = "Explain", use_book_text = true, use_annotations = true }, {}), "Explain")
    TestRunner:eq(DT({ text = "Explain", use_book_text = true },
        { enable_data_access_indicators = false }), "Explain")
end)

TestRunner:test("annotations show one icon, never the highlights icon too", function()
    local s = DT({ text = "A", use_highlights = true, use_annotations = true }, IND)
    TestRunner:has(s, "📝", "annotations icon")
    TestRunner:hasnt(s, "🔖", "highlights icon suppressed when annotations shown")
    local h = DT({ text = "A", use_highlights = true }, IND)
    TestRunner:has(h, "🔖", "highlights-only icon")
end)

TestRunner:test("forced web: solid globe regardless of opts", function()
    local s = DT({ text = "A", enable_web_search = true }, IND,
        { effective_web_search = false, quick_web_strip = true })
    TestRunner:has(s, "🌐", "solid globe")
    TestRunner:hasnt(s, "(🌐)", "not the parenthesized form")
end)

TestRunner:test("nil flag + effective on: parenthesized follows-default badge", function()
    local s = DT({ text = "A" }, IND, { effective_web_search = true })
    TestRunner:has(s, "(🌐)")
end)

TestRunner:test("quick_web_strip hides the badge ONLY for accepting actions", function()
    local accepting = DT({ text = "A", accept_quick_answer = true }, IND,
        { effective_web_search = true, quick_web_strip = true })
    TestRunner:hasnt(accepting, "🌐", "accepting action's send has web stripped at bake")
    local non_accepting = DT({ text = "A" }, IND,
        { effective_web_search = true, quick_web_strip = true })
    TestRunner:has(non_accepting, "(🌐)", "non-accepting actions ignore Quick and keep the badge")
end)

TestRunner:test("local-handler actions never carry a web badge (B340)", function()
    -- Generate Image and the X-Ray lookup send no search, whatever the global says
    local img = DT({ text = "Generate Image", local_handler = "image_gen" }, IND,
        { effective_web_search = true })
    TestRunner:hasnt(img, "🌐", "no follows-default badge on a local handler")
    TestRunner:eq(img, "Generate Image")
end)

TestRunner:test("smart retrieval badge only when tools could actually run", function()
    local off = DT({ text = "A", smart_retrieval = true }, IND, { tools_allowed = false })
    TestRunner:hasnt(off, "🔍")
    local on = DT({ text = "A", smart_retrieval = true }, IND, { tools_allowed = true })
    TestRunner:has(on, "(🔍)")
end)

TestRunner:test("the Quick mark and the smart retrieval badge under Quick (2026-10-20)", function()
    local takes = { text = "A", accept_quick_answer = true, smart_retrieval = true }
    local plain = { text = "B", smart_retrieval = true }
    TestRunner:has(DT(takes, IND, { quick_on = true }), "⚡")
    TestRunner:hasnt(DT(plain, IND, { quick_on = true }), "⚡")
    TestRunner:hasnt(DT(takes, IND, { quick_on = false }), "⚡")
    TestRunner:hasnt(DT(takes, IND, { quick_on = true, tools_allowed = true, quick_tools_strip = true }), "🔍")
    TestRunner:has(DT(plain, IND, { quick_on = true, tools_allowed = true, quick_tools_strip = true }), "(🔍)")
end)

TestRunner:test("the input dialog's (🔍) counts book text on Ask: offer = true (2026-10-20)", function()
    local info = debug.getinfo(1, "S")
    local unit_dir = info.source:match("@?(.*)"):match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    local f = assert(io.open(plugin_dir .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a"); f:close()
    local block = src:match("local indicator_opts = {(.-)\n        }")
    assert(block, "the input dialog's indicator_opts block is found")
    TestRunner:has(block, "smartRetrievalAllowed(configuration, ui_instance, { offer = true })",
        "the mark asks the offer gate (Ask counts, only Never hides it), like the popup's row")
    TestRunner:hasnt(block, "session_book_tools",
        "the Tools chip does not gate the mark: the popup offers the row either way (B479)")
end)

-- ── The marks' state where an action is tapped outside the input window ─────
-- (B920's first step: the highlight menu, KOReader's lookup windows, the
-- dictionary popup, Quick Actions and the file browser showed the global web
-- switch alone and never the Quick mark; a tap there runs with the book's own
-- values over the defaults)

local OPTS = ActionService.tapIndicatorOpts
-- what this part loads first is unloaded at its end: the suite runs every file
-- in one process, and a later file expects to load these under its own stand-ins
local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end
local SDS = require("koassistant.storage.doc_settings")
local BookToolRunner = require("koassistant.tools.book_tool_runner")
local OPEN = "/books/open.epub"
local OTHER = "/books/other.epub"

-- the books' own values by file, in place of the per-book settings (taken off
-- again below: the suite runs every file in one process)
local BOOKS, resolves = {}, 0
local saved_resolve, saved_same = SDS.resolve, SDS.samePath
SDS.resolve = function(path, ui)
    resolves = resolves + 1
    path = path or (ui and ui.document and ui.document.file)
    local values = path and BOOKS[path]
    if not values then return nil end
    return { data = {}, readSetting = function(_self, key) return values[key] end }
end
SDS.samePath = function(a, b) return a ~= nil and a == b end
-- whether a direct tap would search the book: asked of the tool runner, whose
-- answer is given here; what it was asked with is kept
local tools_answer, tools_asked = false, nil
local saved_allowed = BookToolRunner.smartRetrievalAllowed
BookToolRunner.smartRetrievalAllowed = function(config, ui, opts)
    tools_asked = { config = config, ui = ui, opts = opts }
    return tools_answer
end

-- (the shared configuration names a provider of its own on purpose: the marks
-- read the reader's provider from the settings, as every entry does)
local function plugin(file)
    return { ui = { document = file and { file = file } or nil },
        configuration = { provider = "perplexity", provider_settings = {}, features = { stale = true } } }
end
local function on(extra)
    local f = { enable_data_access_indicators = true, provider = "anthropic" }
    for k, v in pairs(extra or {}) do f[k] = v end
    return f
end

TestRunner:test("marks off: nothing is handed in and nothing is read", function()
    resolves, tools_asked = 0, nil
    TestRunner:eq(OPTS(plugin(OPEN), {}), nil)
    TestRunner:eq(OPTS(plugin(OPEN), { enable_data_access_indicators = false }), nil)
    TestRunner:eq(OPTS(plugin(OPEN), nil), nil)
    TestRunner:eq(resolves, 0, "no book settings read")
    TestRunner:eq(tools_asked, nil, "the tool runner not asked")
end)

TestRunner:test("web search: the book's own value over the switch for all books", function()
    local follows = { text = "Connect" }
    BOOKS = { [OPEN] = { koassistant_book_web_search = true } }
    local o = OPTS(plugin(OPEN), on())
    TestRunner:eq(o.effective_web_search, true, "the book on, the switch off")
    TestRunner:has(DT(follows, on(), o), "(🌐)", "and the button says so")
    BOOKS = { [OPEN] = { koassistant_book_web_search = false } }
    o = OPTS(plugin(OPEN), on({ enable_web_search = true }))
    TestRunner:eq(o.effective_web_search, false, "the book off, the switch on")
    TestRunner:hasnt(DT(follows, on({ enable_web_search = true }), o), "🌐", "no mark, though the switch is on")
    BOOKS = { [OPEN] = {} }
    TestRunner:eq(OPTS(plugin(OPEN), on({ enable_web_search = true })).effective_web_search, true,
        "a book that follows: the switch")
    TestRunner:eq(OPTS(plugin(OPEN), on()).effective_web_search, false, "and off as shipped")
    BOOKS = {}
end)

TestRunner:test("web search: only where the reader's provider can search, and Perplexity's own", function()
    TestRunner:eq(OPTS(plugin(OPEN), on({ provider = "mistral", enable_web_search = true })).effective_web_search, false,
        "a provider without web search: no button says it follows the switch")
    TestRunner:eq(OPTS(plugin(OPEN), on({ provider = "perplexity" })).effective_web_search, true,
        "Perplexity searches unless told not to")
    TestRunner:eq(OPTS(plugin(OPEN), on({ provider = "perplexity", enable_web_search = false })).effective_web_search, false,
        "and not when it is turned off")
    TestRunner:eq(OPTS(plugin(OPEN), on()).effective_web_search, false,
        "the provider is the settings' own: the shared configuration, a switch behind, decides nothing")
    -- an action's own flag is the action's, whatever the provider (the mark for
    -- "wanted and not possible" is B920's)
    TestRunner:has(DT({ text = "Fact Check", enable_web_search = true }, on(),
        OPTS(plugin(OPEN), on({ provider = "mistral" }))), "🌐")
end)

TestRunner:test("Quick Answer On by Default: the mark, and what the preset turns off", function()
    local takes = { text = "Explain", accept_quick_answer = true }
    local o = OPTS(plugin(OPEN), on({ quick_answer_default = true, enable_web_search = true }))
    TestRunner:eq(o.quick_on, true)
    TestRunner:eq(o.quick_web_strip, true, "the preset takes web search off")
    TestRunner:eq(o.quick_tools_strip, true, "and book tools")
    TestRunner:has(DT(takes, on(), o), "⚡", "an action that takes the preset carries the mark")
    TestRunner:hasnt(DT({ text = "Connect" }, on(), o), "⚡", "one that does not carries none")
    TestRunner:hasnt(DT(takes, on(), o), "🌐", "and does not say it follows web search")
    TestRunner:has(DT({ text = "Connect" }, on(), o), "(🌐)", "which the other one still does")
    o = OPTS(plugin(OPEN), on({ quick_answer_default = true, quick_preset_web_off = false,
        quick_preset_tools_off = false }))
    TestRunner:eq(o.quick_web_strip, false, "a preset that leaves web search alone")
    TestRunner:eq(o.quick_tools_strip, false, "and book tools")
    -- a window's touch marks are a window's: a direct entry drops them first
    o = OPTS(plugin(OPEN), on({ quick_answer_default = true,
        _session_web_touched = true, _session_tools_touched = true }))
    TestRunner:eq(o.quick_web_strip, true, "a leftover touch mark does not keep web search on the button")
    TestRunner:eq(o.quick_tools_strip, true)
    TestRunner:eq(OPTS(plugin(OPEN), on()).quick_on, false, "off as shipped")
    BOOKS = { [OPEN] = { koassistant_book_quick_answer = true } }
    TestRunner:eq(OPTS(plugin(OPEN), on()).quick_on, true, "the book's own default")
    BOOKS = {}
end)

TestRunner:test("book search: what a direct tap does, for the open book alone", function()
    local features = on()
    local p = plugin(OPEN)
    tools_answer, tools_asked = true, nil
    local o = OPTS(p, features)
    TestRunner:eq(o.tools_allowed, true)
    TestRunner:eq(tools_asked.opts, nil, "the strict gate: a direct tap gathers only with the book's text on Allow")
    TestRunner:eq(tools_asked.ui, p.ui)
    TestRunner:eq(tools_asked.config.provider, "anthropic", "judged for the run's provider")
    TestRunner:eq(tools_asked.config.features, features, "with the settings' own features, never the shared run copy")
    TestRunner:has(DT({ text = "Explain in Context", smart_retrieval = true }, features, o), "(🔍)")
    tools_answer = false
    TestRunner:eq(OPTS(p, features).tools_allowed, false, "book text on Ask or Never, or a model without tools")
    tools_answer, tools_asked = true, nil
    TestRunner:eq(OPTS(plugin(nil), features, OTHER).tools_allowed, false,
        "the file browser: no open book to search")
    TestRunner:eq(OPTS(plugin(OPEN), features, OTHER).tools_allowed, false,
        "buttons about another book than the open one")
    TestRunner:eq(tools_asked, nil, "and the tool runner is not asked for them")
    TestRunner:eq(OPTS(plugin(OPEN), features, OPEN).tools_allowed, true, "the open book, named")
end)

TestRunner:test("the file browser's buttons read the book they are about", function()
    BOOKS = { [OTHER] = { koassistant_book_web_search = true, koassistant_book_quick_answer = true },
        [OPEN] = { koassistant_book_web_search = false } }
    local o = OPTS(plugin(OPEN), on(), OTHER)
    TestRunner:eq(o.effective_web_search, true, "that book's web search value")
    TestRunner:eq(o.quick_on, true, "and its Quick default")
    BOOKS = {}
end)

SDS.resolve, SDS.samePath = saved_resolve, saved_same
BookToolRunner.smartRetrievalAllowed = saved_allowed
for name in pairs(package.loaded) do
    if not loaded_before[name] and name:match("^koassistant%.") then package.loaded[name] = nil end
end

-- Every place a tap RUNS an action hands the marks their state; a list that
-- only names actions says so on the line above
TestRunner:test("every call of getActionDisplayText hands in the state, or says why not", function()
    local info = debug.getinfo(1, "S")
    local unit_dir = info.source:match("@?(.*)"):match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    local list = assert(io.popen('cd "' .. plugin_dir .. '" && ls main.lua && find koassistant -name "*.lua" | LC_ALL=C sort'))
    local with_state, static, bad = 0, 0, {}
    for file in list:lines() do
        -- the function's own file; the action manager's lists name actions and run none
        if file ~= "koassistant/prompts/action_service.lua" and file ~= "koassistant/ui/prompts_manager.lua" then
            local f = assert(io.open(plugin_dir .. "/" .. file, "r"))
            local src = f:read("*a")
            f:close()
            local from = 1
            while true do
                local s, e = src:find("getActionDisplayText%s*%b()", from)
                if not s then break end
                local args = src:sub(s, e):match("%((.*)%)$")
                -- the commas of the call itself, not of a call inside it
                local depth, commas = 0, 0
                for ch in args:gmatch("[%(%),{}]") do
                    if ch == "(" or ch == "{" then depth = depth + 1
                    elseif ch == ")" or ch == "}" then depth = depth - 1
                    elseif depth == 0 then commas = commas + 1 end
                end
                -- (a mention in a comment has no arguments to count)
                local line_start = src:sub(1, s):match(".*\n()") or 1
                local before = src:sub(line_start, s - 1)
                if not before:find("%-%-") then
                    if commas >= 2 then
                        with_state = with_state + 1
                    else
                        -- the line above the statement must say why
                        local above = src:sub(math.max(1, line_start - 400), line_start - 1)
                        local last_line = above:match("([^\n]*)\n$") or ""
                        if last_line:find("static-marks:", 1, true) then
                            static = static + 1
                        else
                            bad[#bad + 1] = file .. ": " .. src:sub(s, e):gsub("%s+", " ")
                        end
                    end
                end
                from = e + 1
            end
        end
    end
    list:close()
    TestRunner:eq(#bad, 0, "a call with no state and no reason: " .. table.concat(bad, " | "))
    TestRunner:eq(with_state, 8, "the places a tap runs an action (the input window's two, the highlight menu, "
        .. "the lookup window on both KOReader APIs, Quick Actions, the file browser, the dictionary popup); "
        .. "a new one changes this count")
    TestRunner:eq(static, 4, "the lists that only name actions (the lookup-chat button twice, the two bypass pickers)")
end)

TestRunner:test("the input window's follows-mark needs a provider that can search, as its Web chip does", function()
    local info = debug.getinfo(1, "S")
    local unit_dir = info.source:match("@?(.*)"):match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    local f = assert(io.open(plugin_dir .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a"); f:close()
    local block = src:match("local indicator_opts = {(.-)\n        }")
    assert(block, "the input dialog's indicator_opts block is found")
    TestRunner:has(block, "effective_web_search = session_web_search == true\n"
        .. "                and ConfigHelper:supportsWebSearch(configuration) == true,")
end)

print("")
print(string.rep("-", 50))
print(string.format("  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
print(string.rep("-", 50))
return TestRunner.failed == 0
