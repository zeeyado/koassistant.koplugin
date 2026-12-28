-- The line at the end of an answer that leads to what came with it (B1055;
-- koassistant/ui/answer_links.lua): "Reasoning · Sources (4)", each a link to
-- that answer's own. Its place in a chat's text is test_message_history.lua's;
-- here are the line itself, what the real Markdown pipeline makes of it, the
-- views in which nothing can be tapped, and the windows a tap opens. The
-- places of the links on a real page and a finger on them:
-- tests/scenarios/s50_answer_links.lua.
--
-- Run: lua tests/unit/test_answer_links.lua  (or lua tests/run_tests.lua --unit)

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
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  The line at an answer's end: its thinking and its sources, a tap away")
print(string.rep("=", 50))

local AnswerLinks = require("koassistant.ui.answer_links")
local ALL = { reasoning = true, web = true, text = true }
local function eq(got, want, msg) TestRunner:assertEqual(got, want, msg) end
local function sources(n)
    local out = {}
    for i = 1, n do out[i] = { url = "https://example.org/" .. i } end
    return out
end

TestRunner:test("the line names what the answer came with, in one order, each with its answer's place", function()
    eq(AnswerLinks.line({ content = "x" }, 3, ALL), nil, "an answer that came with nothing")
    eq(AnswerLinks.line({ reasoning = "deep" }, 3, ALL), "*[Reasoning](koashow://reasoning/3)*")
    eq(AnswerLinks.line({ reasoning = "deep", web_search_used = true, web_search_sources = sources(4),
        book_tools_used = true, book_lookups = 3 }, 7, ALL),
        "*[Reasoning](koashow://reasoning/7) · [Sources (4)](koashow://web/7) · [Text search (3)](koashow://text/7)*")
    -- what there is to say where there is nothing to count
    eq(AnswerLinks.line({ web_search_used = true }, 3, ALL), "*[Web search](koashow://web/3)*", "no source was reported")
    eq(AnswerLinks.line({ book_tools_used = true, book_lookups = 0 }, 3, ALL), "*[Whole text](koashow://text/3)*",
        "a short text that was sent whole")
    -- a provider that keeps the thinking to itself, and a chat from before it was kept
    eq(AnswerLinks.line({ reasoning = { _requested = true, effort = "high" } }, 3, ALL), "*[Reasoning (high)](koashow://reasoning/3)*")
    eq(AnswerLinks.line({ reasoning = { _requested = true } }, 3, ALL), "*[Reasoning](koashow://reasoning/3)*")
    eq(AnswerLinks.line({ reasoning = true }, 3, ALL), "*[Reasoning](koashow://reasoning/3)*")
    eq(AnswerLinks.line({ reasoning = "deep" }, 3, { web = true, text = true }), nil, "the reader's switch")
end)

local LINE = "*[Reasoning](koashow://reasoning/3) · [Sources (2)](koashow://web/3)*"

TestRunner:test("under an answer: a paragraph of its own, also under one that was cut inside a block of code", function()
    eq(AnswerLinks.under("An answer.", LINE), "An answer.\n\n" .. LINE)
    eq(AnswerLinks.under("Code:\n\n```lua\nlocal a = 1\n```", LINE), "Code:\n\n```lua\nlocal a = 1\n```\n\n" .. LINE, "a closed block")
    eq(AnswerLinks.under("Code:\n\n```lua\nlocal a = 1", LINE), "Code:\n\n```lua\nlocal a = 1\n```\n\n" .. LINE, "a cut one")
    eq(AnswerLinks.under("1. Run:\n   ```\n   make", LINE), "1. Run:\n   ```\n   make\n   ```\n\n" .. LINE, "closed at its own depth")
end)

TestRunner:test("where nothing can be tapped: words, and where the same things are", function()
    local text = "One.\n\n" .. LINE .. "\n\n---\n\nTwo.\n\n*[Text search (3)](koashow://text/5)*\n\n"
    eq(AnswerLinks.asWords(text, false), "One.\n\n[Reasoning · Sources (2): under More…]\n\n---\n\nTwo.\n\n"
        .. "[Text search (3): under More…]\n\n")
    eq(AnswerLinks.asWords("One.\n\n" .. LINE, true), "One.\n\n[Reasoning · Sources (2): in the gear's menu]")
    eq(AnswerLinks.asWords("One.\n\n" .. LINE, false, true), "One.\n\n*[Reasoning · Sources (2): under More…]*", "the Markdown view")
    eq(AnswerLinks.without(text), "One.\n\n---\n\nTwo.\n\n", "and none of it in what a request takes from a window")
    for _idx, same in ipairs({ "*An answer* with [a link](https://example.org/a)*.", "", "koashow:// in a sentence" }) do
        eq(AnswerLinks.asWords(same, false), same)
        eq(AnswerLinks.without(same), same)
        eq(tostring(AnswerLinks.has(same)), "false")
    end
    eq(tostring(AnswerLinks.has(text)), "true")
    eq(tostring(AnswerLinks.has(nil)), "false")
end)

TestRunner:test("in a chat of more than one model the line starts with the one that wrote the answer: a name, no link", function()
    local show = { reasoning = true, web = true, text = true, model = "claude-opus-5-6" }
    local alone, with = "*[claude-opus-5-6](koashow://model/3)*",
        "*[claude-opus-5-6](koashow://model/3) · [Reasoning](koashow://reasoning/3)*"
    eq(AnswerLinks.line({ content = "x" }, 3, show), alone, "an answer that came with nothing else")
    eq(AnswerLinks.line({ reasoning = "deep" }, 3, show), with)
    eq(AnswerLinks.line({ reasoning = "deep" }, 3, { model = "claude-opus-5-6" }), alone, "the reader's switches are for the rest")
    -- the name is nowhere else to be found, so no "under More…" beside it
    eq(AnswerLinks.asWords("One.\n\n" .. alone, false), "One.\n\nclaude-opus-5-6")
    eq(AnswerLinks.asWords("One.\n\n" .. with, false), "One.\n\nclaude-opus-5-6 · [Reasoning: under More…]")
    eq(AnswerLinks.asWords("One.\n\n" .. with, true, true), "One.\n\n*claude-opus-5-6 · [Reasoning: in the gear's menu]*",
        "the Markdown view")
    eq(AnswerLinks.without("One.\n\n" .. with .. "\n\nTwo."), "One.\n\nTwo.")
    -- an id with characters that Markdown or the line would take for its own
    local odd = AnswerLinks.line({}, 3, { model = "my_own_model[v2]*new*" })
    eq(odd, "*[my_own_model(v2)new](koashow://model/3)*")
    eq(AnswerLinks.asWords(odd, false), "my_own_model(v2)new")
end)

-- The window itself, on KOReader's own Markdown library where the app is installed
local MD_PATH = "/Applications/KOReader.app/Contents/koreader/frontend/apps/filemanager/lib/md.lua"
local function withPipeline(fn)
    local probe = io.open(MD_PATH, "r")
    if not probe then
        print("    (skipped: KOReader's Markdown library is not at " .. MD_PATH .. ")")
        return
    end
    probe:close()
    local keys = { "apps/filemanager/lib/md", "koassistant.ui.chatgptviewer", "ffi/util" }
    local before = {}
    for _idx, k in ipairs(keys) do before[k] = package.loaded[k] end
    local util = package.loaded["ffi/util"] or {}
    local ordered = util.orderedPairs
    util.orderedPairs = util.orderedPairs or function(t)
        local names = {}
        for k in pairs(t) do names[#names + 1] = k end
        table.sort(names)
        local i = 0
        return function() i = i + 1; if names[i] ~= nil then return names[i], t[names[i]] end end
    end
    package.loaded["ffi/util"] = util
    package.loaded["apps/filemanager/lib/md"] = dofile(MD_PATH)
    package.loaded["koassistant.ui.chatgptviewer"] = nil
    local saved_settings = rawget(_G, "G_reader_settings")
    local settings = { off = {} }
    rawset(_G, "G_reader_settings", {
        isFalse = function(_s, k) return settings.off[k] == true end,
        isTrue = function() return false end,
        readSetting = function() return nil end,
    })
    local Device = require("device")
    local saved_touch = rawget(Device, "isTouchDevice")
    Device.isTouchDevice = function() return settings.keys ~= true end
    local ok, err = pcall(function() fn(require("koassistant.ui.chatgptviewer"), settings) end)
    Device.isTouchDevice = saved_touch
    rawset(_G, "G_reader_settings", saved_settings)
    util.orderedPairs = ordered
    for _idx, k in ipairs(keys) do package.loaded[k] = before[k] end
    if not ok then error(err, 0) end
end
local MessageHistory = require("koassistant.request.message_history")
local function chat()
    local h = MessageHistory:new("system")
    h:addUserMessage("the request", true)
    h:addAssistantMessage("The clock.\n\n- an hour\n- a gun", "m", "First thoughts.", nil,
        { web_search = true, sources = { { url = "https://one.example", title = "One" }, { url = "https://two.example", title = "Two" } } })
    h:addUserMessage("And the log?")
    h:addAssistantMessage("The log.", "m", "Second thoughts.", nil, { web_search = true,
        sources = { { url = "https://three.example", title = "Three" } }, queries = { "harbour log" },
        book_tools = { lookups = 2, trace = { "search_text: 1 query" } } })
    return h
end
local function windowOf(Viewer, history, more)
    local w = { original_history = history, configuration = { features = {} }, text_align = "auto", ownerPath = function() end }
    for k, v in pairs(more or {}) do w[k] = v end
    return setmetatable(w, { __index = Viewer })
end

-- (B645) A dictionary window of a right-to-left language puts invisible marks around a
-- pronunciation, which hold its slashes in place. An address has slashes too: with a mark in it
-- the web link was dead, and so was every link of ours under the answer
TestRunner:test("in a right-to-left dictionary window the marks of a pronunciation stay out of every link", function()
    local LRM = "\u{200E}"
    withPipeline(function(Viewer)
        local fix = Viewer.fixIPABidi
        eq(fix("**lamp** /læmp/ اسم"), "**lamp** " .. LRM .. "/læmp/" .. LRM .. " اسم", "a pronunciation has its marks")
        eq(fix("\u{FFF2}lamp\u{FFF3} /læmp/ اسم"), LRM .. "/læmp/" .. LRM .. " \u{FFF2}lamp\u{FFF3} اسم",
            "and goes before a Latin headword, in plain text")
        for _idx, same in ipairs({
            "انظر https://en.wiktionary.org/wiki/lamp للمزيد.",
            "انظر [ويكاموس](https://en.wiktionary.org/wiki/lamp_(light)) للمزيد.",
            "انظر www.example.org/wiki/lamp/ للمزيد.",
            'x<sub>2</sub> <a href="koaentry://1.1">Sources</a> · <a href="koaentry://2.1">Text</a>',
            "[one in the other](<https://example.org/a/b>)",
        }) do
            eq(fix(same), same, "as it was: " .. same)
        end
        eq(fix("[lamp](https://example.org/a/b) /læmp/, www.example.org/c/d /lamp/"), "[lamp](https://example.org/a/b) "
            .. LRM .. "/læmp/" .. LRM .. ", www.example.org/c/d " .. LRM .. "/lamp/" .. LRM, "beside links")
        -- the window: the same links in Arabic as in English
        local function html(language)
            local w = windowOf(Viewer, chat(), { dictionary_view = true,
                configuration = { features = { dictionary_language = language } } })
            return (w:_markdownHtml("**lamp** /læmp/ اسم. انظر [ويكاموس](https://en.wiktionary.org/wiki/lamp) أو "
                .. "https://ar.wikipedia.org/wiki/lamp للمزيد.\n\n*[Sources (4)](koashow://web/3)*"))
        end
        local arabic = html("Arabic")
        eq(arabic:gsub(LRM, ""), html("English"), "the marks alone tell the two apart")
        eq(select(2, arabic:gsub(LRM, "")), 2, "two of them, around the one pronunciation")
        TestRunner:assertTrue(arabic:find(LRM .. "/læmp/" .. LRM, 1, true) ~= nil, arabic)
    end)
end)

TestRunner:test("in the Markdown view they are links of ours, in italics, a paragraph after a list too", function()
    withPipeline(function(Viewer)
        local h = chat()
        local w = windowOf(Viewer, h)
        local html = w:_markdownHtml(h:createResultText("a passage", { features = {} }))
        local list = assert(html:find("</ul>", 1, true), html)
        local first = html:sub(list + 5):match("^%s*(<p.-</p>)")
        TestRunner:assertTrue(first ~= nil and first:find("<em>", 1, true) ~= nil, "a paragraph of its own under the list: " .. html)
        eq(first:gsub("<[^>]*>", ""):gsub("%s+", " "), "Reasoning · Sources (2)")
        eq(first:gsub('<a href="(koaentry://[%d.]+)"[^>]*>(.-)</a>', "{%1 %2}"):gsub("</?p[^>]*>", ""):gsub("</?em>", ""),
            "{koaentry://1.1 Reasoning} · {koaentry://2.1 Sources} {koaentry://2.2 (2)}")
        eq(#w._own_links.names, 5, "two and three")
        eq(html:find("koashow", 1, true), nil, "nothing of the text's own addresses is left")
        eq(w._own_links.names[4].what .. " " .. w._own_links.names[4].index, "web 5", "the second answer's")
        -- an answer cut inside a block of code: the line is not code
        local cut = MessageHistory:new("system")
        cut:addUserMessage("the request", true)
        cut:addAssistantMessage("Code:\n\n```\nlocal a = 1", "m", "Thoughts.")
        html = windowOf(Viewer, cut):_markdownHtml(cut:createResultText("", { features = {} }))
        TestRunner:assertTrue(html:find("</pre>.*<em><a href=\"koaentry://1.1\"") ~= nil, html)
    end)
end)

TestRunner:test("a chat of two models: each answer's own name in the window, its underscores left alone, and nothing to tap on it", function()
    withPipeline(function(Viewer)
        local h = MessageHistory:new("system")
        h:addUserMessage("the request", true)
        h:addAssistantMessage("The clock.", "my_own_model", "First thoughts.", { provider = "a", model = "my_own_model" })
        h:addUserMessage("And the log?")
        h:addAssistantMessage("The log.", "another-model", nil, { provider = "b", model = "another-model" })
        local w = windowOf(Viewer, h)
        local text = h:createResultText("a passage", { features = {} })
        local html = w:_markdownHtml(text)
        local lines = {}
        for p in html:gmatch("<p.-</p>") do
            if p:find("<em>", 1, true) then
                lines[#lines + 1] = p:gsub('<a href="koaentry://[%d.]+"[^>]*>(.-)</a>', "{%1}"):gsub("</?p[^>]*>", ""):gsub("</?em>", "")
                    :gsub("&#95;", "_")
            end
        end
        eq(table.concat(lines, " | "), "my_own_model · {Reasoning} | another-model")
        eq(#w._own_links.names, 1, "one link: the thinking of the first")
        w.strip_markdown_in_text_mode = true
        local plain = w:_plainText(text)
        TestRunner:assertTrue(plain:find("\nmy_own_model · [Reasoning: under More…]\n", 1, true) ~= nil, plain)
        TestRunner:assertTrue(plain:find("\nanother-model", 1, true) ~= nil, plain)
        eq(plain:find("koashow", 1, true), nil)
    end)
end)

TestRunner:test("under spoiler protection the thinking's link says what it may do", function()
    withPipeline(function(Viewer)
        local Runner = require("koassistant.tools.book_tool_runner")
        local saved = Runner.hidesThinking
        Runner.hidesThinking = function() return true end
        local h = chat()
        local ok, err = pcall(function()
            local text = windowOf(Viewer, h):_linkOwn(h:createResultText("a passage", { features = {} }))
            eq((text:match("%*(<a.-)%*"):gsub("<[^>]*>", "")), "Reasoning (may contain spoilers) · Sources (2)")
        end)
        Runner.hidesThinking = saved
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("no touch screen, or KOReader's Tap to follow links off: words, in both views", function()
    withPipeline(function(Viewer, settings)
        local h = chat()
        local text = h:createResultText("a passage", { features = {} })
        for _idx, off in ipairs({ { keys = true }, { off = { tap_to_follow_links = true } } }) do
            settings.keys, settings.off = off.keys, off.off or {}
            local w = windowOf(Viewer, h)
            local html = w:_markdownHtml(text)
            TestRunner:assertTrue(html:find("<em>&#91;Reasoning · Sources (2): under More…&#93;</em>", 1, true) ~= nil, html)
            eq(w._own_links, nil)
        end
        settings.keys, settings.off = nil, {}
        local w = windowOf(Viewer, h, { strip_markdown_in_text_mode = true })
        TestRunner:assertTrue(w:_plainText(text):find("\n[Reasoning · Sources (2): under More…]\n", 1, true) ~= nil, w:_plainText(text))
        w.minimal_buttons = true
        TestRunner:assertTrue(w:_plainText(text):find("[Reasoning · Sources (2): in the gear's menu]", 1, true) ~= nil,
            "a dictionary window has them in its gear")
        w.strip_markdown_in_text_mode = false
        TestRunner:assertTrue(w:_plainText(text):find("koashow", 1, true) == nil, "nor in a view that keeps the Markdown marks")
    end)
end)

TestRunner:test("what a request takes of the window's text has none of these lines", function()
    withPipeline(function(Viewer)
        local h = chat()
        local text = h:createResultText("a passage", { features = {} })
        local w = windowOf(Viewer, h, { text = text, strip_markdown_in_text_mode = true })
        local words = w:windowText()
        TestRunner:assertTrue(words:find("The clock", 1, true) ~= nil and words:find("The log.", 1, true) ~= nil, words)
        eq(words:find("Reasoning", 1, true), nil, words)
        -- the Plain Text view's own
        w.scroll_text_w = { text_widget = { text = w:_plainText(text) } }
        words = w:windowText()
        TestRunner:assertTrue(words:find("The clock", 1, true) ~= nil and words:find("The log.", 1, true) ~= nil, words)
        eq(words:find("under More", 1, true), nil, words)
    end)
end)

TestRunner:test("a tap opens that answer's own; More… keeps every answer's", function()
    withPipeline(function(Viewer)
        local h = chat()
        local opened
        local w = windowOf(Viewer, h, { showToolTextViewer = function(_self, title, text, _name, mode)
            opened = title .. " (" .. tostring(mode) .. "): " .. text:gsub("%s+", " "):gsub(" $", "")
        end })
        w:_openOwnLink({ what = "reasoning", index = 5 })
        eq(opened, "AI Reasoning (thinking): Second thoughts.")
        w:showReasoningViewer()
        eq(opened, "AI Reasoning (thinking): ## Response #1 First thoughts. ## Response #2 Second thoughts.")
        w:_openOwnLink({ what = "web", index = 5 })
        eq(opened, "Sources (markdown): **Web search queries:** - harbour log **Web sources:** 1. [Three](https://three.example)")
        w:_openOwnLink({ what = "text", index = 5 })
        eq(opened, "Text Search (markdown): **Lookups in the text: 2** - search_text: 1 query")
        w:showProvenanceViewer()
        TestRunner:assertTrue(opened:find("^Sources & Lookups .*Response #1.*%[One%].*Response #2.*%[Three%].*Lookups in the text: 2") ~= nil, opened)
        -- a text that was sent whole: no "0 lookups"
        local whole = MessageHistory:new("system")
        whole:addUserMessage("the request", true)
        whole:addAssistantMessage("The clock.", "m", nil, nil, { book_tools = { lookups = 0, trace = { "read the readable text in full: pp. 1-9" } } })
        w.original_history = whole
        w:_openOwnLink({ what = "text", index = 3 })
        eq(opened, "Text Search (markdown): **The text was sent whole:** - read the readable text in full: pp. 1-9")
    end)
end)

print("")
print(string.format("Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
