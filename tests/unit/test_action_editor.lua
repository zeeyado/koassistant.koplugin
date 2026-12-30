-- The page of an action, row by row and button by button (B571).
--
-- Four windows showed an action and three of them changed it, each with a copy
-- of every picker; walked button by button they lost what was picked in some
-- places, stored a change before a Save in others and left windows open behind
-- them. One page took their place, and every pick on it counts at once. The
-- rules below hold for every row and every window behind it, whichever setting
-- it is: a new setting, or a change to a picker, is looked at by the same walk
-- (tests/lib/editor_walk.lua).
--
-- What the rows say: test_action_details.lua. What a record looks like after a
-- pick, field by field: test_action_fields.lua, test_action_editors_roundtrip.lua.
--
-- Run: lua tests/unit/test_action_editor.lua  (or lua tests/run_tests.lua --unit)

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
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  The page of an action, row by row")
print(string.rep("=", 50))

local Walk = require("editor_walk")
local ui = Walk.start()
local ActionEditor = require("koassistant.ui.action_editor")

local WORLD = {
    custom = {
        -- every setting away from its default
        { text = "Margin Notes", context = "highlight", prompt = "Explain {highlighted_text}.",
            behavior_variant = "none", include_book_context = true, skip_language_instruction = true, skip_domain = true,
            skip_background = false, domain = "philosophy", api_params = { temperature = 0.3, max_tokens = 1234 },
            provider = "anthropic", model = "claude-sonnet-5-5", model_tier = "fast",
            use_book_text = true, use_highlights = true, use_annotations = true, use_notebook = true, use_library = true,
            use_advanced_stats = true, accept_quick_answer = true, compact_view = true, minimal_buttons = true,
            enable_web_search = false, enabled = true },
        -- a reasoning of its own for some providers
        { text = "Book Reads", context = "book", prompt = "About {title}. {book_text_section}", use_book_text = true,
            provider = "openai", reasoning_config = { anthropic = { effort = "high", budget = 4096 }, openai = { effort = "low" },
                gemini = { level = "high" }, deepseek = true }, enabled = true },
        -- two places in one action
        { text = "Two Worlds", context = "highlight+general", prompt = "Hm.", dictionary_view = true, minimal_buttons = true, enabled = true },
        { text = "Book Or Not", context = "book+general", prompt = "Hm.", enabled = true },
        -- the reasoning fields from before reasoning_config
        { text = "Old Thinking", context = "highlight", prompt = "Hm {highlighted_text}.", extended_thinking = "on",
            thinking_budget = 8000, enabled = true },
        { text = "Plain", context = "highlight", prompt = "Hm {highlighted_text}.", enabled = true },
    },
    overrides = { ["book:recap"] = { reasoning_config = { anthropic = { effort = "low" } }, use_notebook = true } },
    features = {
        custom_behaviors = { { id = "mine", name = "Mine", text = "Be mine." } },
        custom_domains = { { id = "own_domain", name = "Own Domain", context = "All of it." } },
        custom_providers = { { id = "custom_stub", name = "My Server", default_model = "m-one",
            base_url = "http://localhost", api_key_required = false } },
        custom_models = { custom_stub = { "m-one", "m-two" } },
        minimal_popup_actions = { "dictionary" },
        favorite_models = { { provider = "openai", model = "gpt-5.5" }, { provider = "custom_stub", model = "m-two" } },
    },
    keys = { anthropic = true, openai = true },
}
local function world() return Walk.new(ui, WORLD) end
local function same(got, want, what)
    TestRunner:assertEqual(got, want, what)
end
local EDITED = require("koassistant.core.constants").SIGNS.edited
-- What a row says at its right end, and in which of the two colors
local function says(w, row, want, color, what)
    local value, grey = w:value(row)
    TestRunner:assertEqual(tostring(value) .. ", " .. (grey and "in grey" or "in black"), want .. ", " .. color, what or row)
end

-- ------------------------------------------------------------------ the walk
-- Every path through a page's windows, and what is wrong at its end.
local function walkOf(which, door)
    local walk, faults, screens, seen = world(), {}, {}, 0
    walk:open(which, door)
    local at_first = walk:shown()
    local function fault(what, key, more)
        faults[#faults + 1] = what .. ": " .. key .. (more and " (" .. more .. ")" or "")
    end
    walk:each(which, door, function(path, w)
        seen = seen + 1
        local key, last = table.concat(path, " > "), path[#path]
        screens[key] = w:screen()
        if Walk.LEAVES[last] and #w.last_step > 0 then
            fault("a way out stored something", key, table.concat(w.last_step, "; "))
        end
        local touched = w:touched()
        if #touched > 0 then fault("changed in place", key, table.concat(touched, "; ")) end
        if #path == 0 then return end
        if w:atPage() then
            if #ui.stack > 1 then fault("a window is left under the page", key, tostring(#ui.stack)) end
            local shown = w:shown()
            -- (a pick that was not the picked one shows)
            if #path == 2 and (last:find("tap:○", 1, true) or last:find("tap:☐", 1, true)) and shown == at_first then
                fault("the pick does not show", key)
            end
            -- what the page shows is what is there: opened again it is the same
            local id, door_again = w.opened and w.opened.id or w.id, door == "new" and "list" or door
            if path[1] ~= "menu" then
                w:act("close")
                if #ui.stack > 0 then fault("a window is left when it is closed", key, tostring(ui:top().title)) end
                w:open(id, door_again)
                if w:shown() ~= shown then fault("not there when opened again", key, shown .. "\n      -> " .. w:shown()) end
            end
        elseif not w:top() and last ~= "close" and path[1] ~= "menu" then
            fault("the page is gone", key)
        end
    end)
    -- A tap outside a window (KOReader's Back key too) is its last row, Cancel
    -- or Close
    for key, screen in pairs(screens) do
        local before = key:match("^(.*)outside$")
        if before then
            local other = screens[before .. "tap:Cancel"] or screens[before .. "tap:Close"]
            if other and other ~= screen then fault("a tap outside is not its last row", key) end
        end
    end
    return faults, seen
end

for _idx, job in ipairs({
    { "Margin Notes", "list" }, { "Book Reads", "hold" }, { "Two Worlds", "list" }, { "Old Thinking", "hold" },
    { "Library (several books)", "new" }, { "dictionary", "hold" }, { "recap", "list" }, { "analyze_library", "list" },
    { "read_as_text", "hold" }, { "image_gen", "hold" },
}) do
    local which, door = job[1], job[2]
    TestRunner:test(string.format("%s (%s): every row, every window and every pick", which, door), function()
        local faults, seen = walkOf(which, door)
        TestRunner:assertTrue(seen > (which == "image_gen" and 8 or 150), "the windows were walked (" .. seen .. " paths)")
        same(#faults, 0, table.concat(faults, "\n    ", 1, math.min(#faults, 5)))
    end)
end

-- ------------------------------------------------------------------ there and back
TestRunner:test("a built-in's setting changed and set back leaves nothing stored, whatever was picked between", function()
    local w, tried = world(), 0
    for _idx, id in ipairs({ "explain", "translate", "fact_check", "suggest_from_library", "xray", "read_as_text" }) do
        -- (The book's text asks for a place in the prompt first: below)
        for _j, row in ipairs({ "model", "reasoning", "web", "behavior", "domain", "background", "language", "spoiler", "window", "around" }) do
            w:reset()
            w:open(id, "hold")
            if w:row(row) and not (row == "around" and id == "translate") then
                w:act("row:" .. row)
                local was, others = assert(w:picked(), id .. ", " .. row .. ": one of them is picked"), {}
                for _k, b in ipairs(Walk.buttons(w:top())) do
                    if b.text:find("^○") and not b.text:find("…$") then others[#others + 1] = b.text end
                end
                w:act("outside")
                for _k, other in ipairs(others) do
                    w:go("row:" .. row, "tap:" .. other)
                    TestRunner:assertTrue(#w:storedDiff() > 0, id .. ", " .. row .. ", " .. other .. ": it is stored")
                    TestRunner:assertTrue(select(2, w:row(row)).text:find(EDITED, 1, true) ~= nil, id .. ", " .. row .. ": and marked")
                    w:act("row:" .. row)
                    local back = w:button(was) or w:button((was:gsub(" %(.-%)$", "")))
                    TestRunner:assertTrue(back ~= nil, id .. ", " .. row .. ": the way back, " .. was .. ", is in: " .. w:rows())
                    TestRunner:assertTrue(row == "window" or back.text:find("default)", 1, true) ~= nil, id .. ", " .. row .. ": and says so: " .. back.text)
                    w:act("tap:" .. back.text)
                    same(table.concat(w:storedDiff(), "; "), "", id .. ", " .. row .. ": there (" .. other .. ") and back")
                    TestRunner:assertTrue(select(2, w:row(row)).text:find(EDITED, 1, true) == nil, id .. ", " .. row .. ": and the mark is gone")
                    -- and by the list's last row, whatever was picked
                    w:go("row:" .. row, "tap:" .. other, "row:" .. row)
                    TestRunner:assertTrue(w:rows():find("Reset to Default | [^|]+$") ~= nil, id .. ", " .. row .. ": the last but the way out: " .. w:rows())
                    w:act("tap:Reset to Default")
                    TestRunner:assertTrue(w:atPage(), id .. ", " .. row .. ": back on the page")
                    same(table.concat(w:storedDiff(), "; "), "", id .. ", " .. row .. ": there (" .. other .. ") and reset")
                    w:act("row:" .. row)
                    same(w:picked(), was, id .. ", " .. row .. ": what it was before")
                    TestRunner:assertTrue(w:button("Reset to Default") == nil, id .. ", " .. row .. ": nothing to reset any more")
                    w:act("outside")
                    tried = tried + 1
                end
            end
        end
    end
    TestRunner:assertTrue(tried > 150, "the picks were tried (" .. tried .. ")")
end)

TestRunner:test("the picker says which one is the default, once another is picked", function()
    local w = world()
    w:open("explain", "hold"):go("row:web")
    same(w:rows(), "○ Follow global (Off) | ○ Always | ● Never | Cancel")
    w:go("tap:Always", "row:web")
    same(w:rows(), "○ Follow global (Off) | ● Always | ○ Never (default) | Reset to Default | Cancel")
end)

TestRunner:test("an action of the reader's own has no default to go back to: no mark, no such row", function()
    local w = world()
    w:open("Plain"):go("row:web", "tap:Always")
    TestRunner:assertTrue(select(2, w:row("web")).text:find(EDITED, 1, true) == nil, "nothing was edited: it is all theirs")
    w:act("row:web")
    same(w:rows(), "○ Follow global (Off) | ● Always | ○ Never | Cancel")
end)

-- B1198: an action that said "Never" and searched all the same, in a paper or without
-- the book's text. Its default says so, and a Never the reader picks is one
TestRunner:test("Web search: Automatic is explained where an action has it, and a Never is a Never", function()
    local w = world()
    for id, says_more in pairs({
        thematic_connection = "Automatic: never, but a paper, and an answer made without the book's text, follow global.",
        explain_in_context = "Automatic: never, but an answer made without the book's text follows global.",
    }) do
        w:open(id, "hold")
        same(w:value("web"), "Automatic", id)
        w:act("row:web")
        TestRunner:assertTrue(ui:top().title:find(says_more, 1, true) ~= nil, id .. ": " .. ui:top().title)
        same(w:rows(), "○ Follow global (Off) | ○ Always | ● Automatic | ○ Never | Cancel", id)
        w:act("tap:Never")
        same(w:value("web"), "Never", id)
        same(w:action(id, "hold").enable_web_search, false, id)
        w:act("row:web")
        same(w:rows(), "○ Follow global (Off) | ○ Always | ○ Automatic (default) | ● Never | Reset to Default | Cancel", id)
        w:act("tap:Reset to Default")
        same(w:value("web") .. " / " .. table.concat(w:storedDiff(), "; "), "Automatic / ", id)
    end
    w:open("explain", "hold"):act("row:web")
    TestRunner:assertTrue(ui:top().title:find("Automatic", 1, true) == nil and w:button("Automatic") == nil, "not where there is no exception")
end)

-- ------------------------------------------------------------------ which rows
TestRunner:test("the rows go by what an action works on, the same for a built-in and one of the reader's own", function()
    local w = world()
    local how = " answers model reasoning web behavior domain background language spoiler quick"
    local of_text = " may_use book_info around book_text highlights annotations notebook"
    local function rows(which)
        w:reset()
        return w:open(which, "hold"):ids()
    end
    same(rows("explain"), "on prompt menus window dictionary" .. how .. of_text .. " attach")
    same(rows("Plain"), "on name description context prompt menus window dictionary" .. how .. of_text .. " attach")
    same(rows("Old Thinking"), rows("Plain"))
    -- a temperature only where the reader gave one; what is ticked shows wherever the action works
    same(rows("Margin Notes"), "on name description context prompt menus window dictionary" .. how .. " temperature length" .. of_text
        .. " library habits attach")
    -- (a translation is no word looked up: it has settings of its own)
    same(rows("translate"), "on prompt menus window" .. how .. of_text .. " attach")
    -- a book's: its text where the book is open when it runs, or where it may be
    same(rows("Book Reads"), "on name description context prompt menus" .. how .. " may_use book_text highlights annotations notebook attach")
    same(rows("recap"), "on prompt menus" .. how .. " may_use book_text highlights annotations notebook attach")
    -- (an X-Ray keeps to the reader's place in a way of its own)
    same(rows("xray"), "on prompt menus" .. how:gsub(" spoiler", "") .. " length may_use book_text highlights annotations notebook attach")
    same(rows("related_thinkers"), "on prompt menus" .. how .. " may_use highlights annotations notebook attach")
    -- one whose prompt has a place for what is saved with the book
    same(rows("analyze_highlights"), "on prompt menus" .. how .. " may_use highlights annotations notebook saved attach")
    -- no menu of its own to stand in, no words around it, nothing beside it
    same(rows("read_as_text"), "on prompt window" .. how .. of_text:gsub(" around", ""))
    -- several books, or none
    how = how:gsub(" background", ""):gsub(" spoiler", "")
    same(rows("compare_books"), "on prompt menus" .. how .. " may_use library attach")
    same(rows("analyze_library"), "on prompt menus" .. how .. " may_use library habits attach")
    same(rows("news_update"), "on prompt menus" .. how .. " may_use attach")
    -- no request of its own to set
    same(rows("image_gen"), "on prompt menus")
    same(rows("xray_lookup"), "on menus")
end)

TestRunner:test("Takes Quick Answer: a tick, and none for an action whose result the book keeps", function()
    local w = world()
    TestRunner:assertTrue(w:open("explain"):row("quick").tick, "Explain ships with it")
    for _idx, which in ipairs({ "recap", "xray" }) do
        TestRunner:assertTrue(w:open(which):row("quick").tick == nil, which)
        says(w, "quick", "Never (it saves a result)", "in black", which)
        w:act("row:quick")
    end
    same(table.concat(w:storedDiff(), "; "), "", "a tap there says why and stores nothing")
end)

TestRunner:test("your habits come with your library: the row shows under it, and goes off with it", function()
    local w = world()
    w:open("compare_books")
    TestRunner:assertTrue(w:row("library").tick == false and w:row("habits") == nil)
    w:go("row:library", "tap:Add it")
    TestRunner:assertTrue(w:row("library").tick and w:row("habits").tick == false)
    w:act("row:habits")
    TestRunner:assertTrue(ui:top().text:find("Add {deep_reads_section}, {recently_finished_section}, {stalled_section}, "
        .. "{briefly_started_section} at its end?", 1, true) ~= nil, ui:top().text)
    w:go("tap:Add it", "row:library")
    TestRunner:assertTrue(not w:row("library").tick and not w:row("habits").tick)
    w:open("analyze_library"):act("row:library")
    local stored = w.data.builtin_action_overrides["library:analyze_library"]
    TestRunner:assertTrue(stored.use_library == false and stored.use_advanced_stats == false, "off where it ships on")
    TestRunner:assertTrue(w:row("library") ~= nil and w:row("habits") ~= nil, "what it ships with stays on the page")
end)

TestRunner:test("notes come with the passages they are about: that tick is held while the notes are on", function()
    local w = world()
    w:open("Plain"):go("row:annotations", "tap:Add it")
    TestRunner:assertTrue(w:row("highlights").tick and w:row("annotations").tick)
    w:act("row:highlights")
    TestRunner:assertTrue(w:row("highlights").tick, "a tap says why and changes nothing")
    TestRunner:assertTrue(w.said[#w.said]:find("Take the tick off Notes first", 1, true) ~= nil)
    w:act("row:annotations")
    TestRunner:assertTrue(w:row("highlights").tick and not w:row("annotations").tick, "the passages stay by themselves")
    w:act("row:highlights")
    same(table.concat(w:storedDiff(), "; "):gsub("^[%d.]*", ""), "prompt: Hm {highlighted_text}. -> Hm {highlighted_text}.\n\n{annotations_section}")
end)

-- A tick the prompt has no place for sent nothing, behind a grey "not in its
-- prompt" (B577): the place is offered with the tick
TestRunner:test("a tick for what the prompt has no place for: the place is offered first, and nothing is done without a yes", function()
    local w = world()
    w:open("Plain"):act("row:notebook")
    same(ui:top().text, "Notebook: the prompt has no place for this yet, so it would not be sent.\n\nAdd {notebook_section} at its end?")
    w:act("tap:Cancel")
    TestRunner:assertTrue(w:atPage() and not w:row("notebook").tick and #w:storedDiff() == 0, "Cancel leaves all as it was")
    w:go("row:notebook", "tap:Add it")
    TestRunner:assertTrue(w:row("notebook").tick and w:value("notebook") == nil, "ticked, and nothing more to say")
    same(w:value("prompt"), "Hm {highlighted_text}. {notebook_section}")
    -- with its place there the tick is a tick
    w:go("row:notebook", "row:notebook")
    TestRunner:assertTrue(w:atPage() and w:row("notebook").tick)
    -- a built-in's prompt is the reader's from then on, and the question says so
    w:open("explain"):act("row:highlights")
    TestRunner:assertTrue(ui:top().text:find("Add {highlights_section} at its end? The prompt is then edited.", 1, true) ~= nil, ui:top().text)
    w:act("tap:Add it")
    says(w, "prompt", "Edited", "in black")
    w:act("row:notebook")
    TestRunner:assertTrue(ui:top().text:find("then edited", 1, true) == nil, "said once: it is edited already")
end)

-- ------------------------------------------------------------------ the book's text
local function storedOf(w, key)
    local out = {}
    for k, v in pairs(w.data.builtin_action_overrides[key] or {}) do
        if k ~= "prompt" and k ~= "prompt_from" then out[#out + 1] = k .. "=" .. tostring(v) end
    end
    table.sort(out)
    return table.concat(out, " ")
end

TestRunner:test("the book's text, for an action that ships without it: a place in the prompt first, then yes or a pick each time", function()
    local w = world()
    w:open("explain"):act("row:book_text")
    same(ui:top().title, "Explain: may it use the book's text?\nAsk every time: a popup asks what of the text it takes, and how.")
    same(w:rows(), "● No | ○ Yes | ○ Ask every time | Cancel")
    w:act("tap:Yes")
    same(ui:top().text, "Book text: the prompt has no place for this yet, so it would not be sent.\n\n"
        .. "Add {document_context_section} at its end? The prompt is then edited.")
    w:act("tap:Cancel")
    same(w:rows(), "● No | ○ Yes | ○ Ask every time | Cancel", "back where it was asked")
    TestRunner:assertTrue(#w:storedDiff() == 0)
    w:go("tap:Yes", "tap:Add it")
    same(w:value("book_text"), "Yes")
    says(w, "prompt", "Edited", "in black")
    same(storedOf(w, "highlight:explain"), "use_book_text=true")
    TestRunner:assertTrue(w.data.builtin_action_overrides["highlight:explain"].prompt:find("\n\n{document_context_section}$") ~= nil)
    -- the place takes whatever is picked: no more question
    w:go("row:book_text", "tap:Ask every time")
    same(w:value("book_text"), "Ask every time", "the row says what was picked")
    same(storedOf(w, "highlight:explain"), "smart_retrieval=true source_selection=true use_book_text=true use_summary_cache=true")
    local explain = w:action("explain", "hold")
    TestRunner:assertTrue(w.Service.picksSource(explain) and w.Service.offersBookSearch(explain), "a tap on it asks, the search among the picks")
    -- what a tap takes without asking stands under the pick
    w:act("row:book_text")
    same(w:rows(), "○ No (default) | ○ Yes | ● Ask every time | Source: Ask every time ▾ | Reset to Default | Cancel")
    -- and once one is kept, the row says that
    w:act("tap:Cancel")
    w.data.features.action_sources = { explain = "smart_retrieval" }
    w:open("explain")
    same(w:value("book_text"), "Search the text")
    w.data.features.action_sources = nil
    w:open("explain"):act("row:book_text")
    w:act("tap:No")
    same(w:value("book_text"), "No, but its prompt asks for it")
    same(storedOf(w, "highlight:explain"), "", "the text's switches are gone, the prompt stays theirs")
end)

-- B1072: "No" is the action's own half. What the reader set to go along with every
-- request goes with it all the same, and the row does not say otherwise
TestRunner:test("the book's text, where a part of it goes along with every request: the row of an action that takes it says so", function()
    local w = Walk.new(ui, { features = { text_along = "chapter" } })
    w:open("explain")
    says(w, "book_text", "No (goes along: Current chapter)", "in black")
    w:go("row:book_text", "tap:Yes", "tap:Add it")
    same(w:value("book_text"), "Yes", "with a text of its own it takes none along")
    for _idx, id in ipairs({ "translate", "dictionary" }) do
        w:open(id)
        same(w:value("book_text"), "No", id .. " takes none")
    end
    w = Walk.new(ui, { features = { text_along = "none" } })
    w:open("explain")
    same(w:value("book_text"), "No")
end)

TestRunner:test("the book's text, for an action that ships with its popup: no leaves nothing of it, and back is the default", function()
    local w = world()
    w:open("explain_in_context"):act("row:book_text")
    same(w:rows(), "○ No | ○ Yes | ● Ask every time | Source: Ask every time ▾ | Cancel")
    w:act("tap:No")
    same(w:value("book_text"), "No, but its prompt asks for it")
    same(storedOf(w, "highlight:explain_in_context"),
        "smart_retrieval=false source_selection=false use_book_text=false use_summary_cache=false")
    local action = w:action("explain_in_context", "hold")
    TestRunner:assertTrue(not w.Service.picksSource(action), "a tap asks nothing: it runs without the text")
    w:go("row:book_text", "tap:Ask every time (default)")
    same(#w:storedDiff(), 0, "the default again")
    w:go("row:book_text", "tap:Yes")
    same(storedOf(w, "highlight:explain_in_context"), "smart_retrieval=false source_selection=false use_summary_cache=false")
    same(w:value("book_text"), "Yes")
    -- one whose answer is saved picks the part of the book in the popup: it keeps that
    w:open("key_arguments"):act("row:book_text")
    same(w:rows(), "○ No | ● Ask every time | Cancel")
    w:act("tap:No")
    same(storedOf(w, "book:key_arguments"), "use_book_text=false use_summary_cache=false")
    TestRunner:assertTrue(w.Service.picksSource(w:action("key_arguments", "hold")), "the part is still picked there")
    w:go("row:book_text", "tap:Ask every time")
    same(#w:storedDiff(), 0)
end)

TestRunner:test("the book's text, for an action made from it: said, not asked; a copy can do without", function()
    local w = world()
    w:open("summarize_full_document"):act("row:book_text")
    same(w.said[#w.said]:match("text = (.*)$"), "Document Summary is made from the book's text and cannot do without it.")
    TestRunner:assertTrue(w:atPage() and #w:storedDiff() == 0)
    w:go("menu", "tap:Duplicate", "row:book_text")
    local copy = w.data.custom_actions[#w.data.custom_actions]
    same(copy.requires[1], "book_text", "a copy starts with all of it")
    w:act("tap:No")
    same(copy.id, w.data.custom_actions[#w.data.custom_actions].id)
    same(w.data.custom_actions[#w.data.custom_actions].requires, nil, "and is not refused for what it no longer takes")
    -- switched off by a release that offered it: it can be given back
    local off = Walk.new(ui, { overrides = { ["book:summarize_full_document"] = { use_book_text = false } } })
    off:open("summarize_full_document"):go("row:book_text", "tap:Ask every time")
    same(off.data.builtin_action_overrides["book:summarize_full_document"], nil)
end)

TestRunner:test("a pick each time with a place for the text alone: the popup's other picks are offered, the prompt is the reader's to keep", function()
    local w = world()
    w:open("Book Reads"):go("row:book_text", "tap:Ask every time")
    same(ui:top().title, "The popup can also offer a search of the text or a saved summary, once the prompt has "
        .. "{document_context_section} in the place of {book_text_section}.")
    w:act("tap:Cancel")
    same(w:rows(), "○ No | ● Yes | ○ Ask every time | Cancel")
    w:go("tap:Ask every time", "tap:Leave the prompt as it is")
    local record = w.data.custom_actions[2]
    TestRunner:assertTrue(record.source_selection and record.prompt == "About {title}. {book_text_section}")
    same(w:value("book_text"), "Ask every time")
    w:go("row:book_text", "tap:Yes", "row:book_text", "tap:Ask every time", "tap:Change the prompt")
    record = w.data.custom_actions[2]
    TestRunner:assertTrue(record.source_selection and record.use_summary_cache and record.smart_retrieval == nil,
        "a run on the book itself has no search")
    same(record.prompt, "About {title}. {document_context_section}")
    -- taken out of the prompt later, the row says so
    w:go("row:prompt", "type:About {title}.", "tap:Save")
    says(w, "book_text", "not in its prompt", "in grey")
end)

-- ------------------------------------------------------------------ the rows beside it
TestRunner:test("Surrounding Context: the setting, always or never, and what the setting comes to for this action", function()
    local w = world()
    w:open("explain")
    says(w, "around", "Follow global (Sentence)", "in grey")
    w:act("row:around")
    same(ui:top().title, "Surrounding Context for Explain\n"
        .. "Follow global: your setting for all books, unless this book or the window's Ctx button says otherwise.")
    same(w:rows(), "● Follow global (Sentence) | ○ Always | ○ Never | Cancel")
    w:act("tap:Never")
    says(w, "around", "Never", "in black")
    same(storedOf(w, "highlight:explain"), "use_surrounding_context=false")
    same(w.Actions.effectiveSurroundingContextMode(w:action("explain", "hold"), {}, "sentence"), nil, "a request takes none")
    -- beside the book's text it stays out by itself, unless the reader wants it
    w:open("explain_in_context"):act("row:around")
    same(w:rows(), "● Follow global (not beside the book's text) | ○ Always | ○ Never | Cancel")
    w:act("tap:Always")
    same(w.Actions.effectiveSurroundingContextMode(w:action("explain_in_context", "hold"), {}, "sentence"), "sentence")
    -- a prompt that names it is reason enough
    w:open("Plain"):go("row:prompt", "type:Hm {highlighted_text} in {surrounding_context_section}", "tap:Save")
    says(w, "around", "Always", "in black")
    w:act("row:around")
    same(w:rows(), "● Always | ○ Never | Cancel")
    w:act("tap:Never")
    says(w, "around", "Never, but its prompt asks for it", "in black")
    w:go("row:around", "tap:Always")
    local function kept() return w.data.custom_actions[#w.data.custom_actions].use_surrounding_context end
    same(kept(), nil, "nothing is stored for what the prompt says")
    w:go("row:prompt", "type:Hm {highlighted_text}", "tap:Save")
    says(w, "around", "Follow global (Sentence)", "in grey")
    -- (what an earlier version stored for the placeholder goes with it; Always without one stays)
    w:go("row:around", "tap:Always", "row:prompt", "type:Hm {highlighted_text}!", "tap:Save")
    same(kept(), true)
    w:go("row:prompt", "type:Hm {surrounding_context}", "tap:Save", "row:prompt", "type:Hm {highlighted_text}", "tap:Save")
    same(kept(), nil)
    -- a Never of theirs gives way to a place they write
    w:go("row:around", "tap:Never", "row:prompt", "type:Hm {surrounding_context_section}", "tap:Save")
    says(w, "around", "Always", "in black")
    TestRunner:assertTrue(w.said[#w.said]:find("Switched on, since the prompt asks for it: Surrounding Context.", 1, true) ~= nil, w.said[#w.said])
end)

TestRunner:test("Surrounding Context: a translation and a looked-up word have their own setting, and the row leads there", function()
    local w = world()
    for _idx, case in ipairs({ { "translate", "Follow Translate Settings", "translate_settings" },
            { "dictionary", "Follow Dictionary Settings (Sentence)", "dictionary_settings" } }) do
        w:open(case[1], "hold")
        says(w, "around", case[2], "in grey")
        w:act("row:around")
        same(w.said[#w.said], "the panel of " .. case[3] .. " opens")
    end
    -- on Never the text around what is tapped goes nowhere, whatever the action says
    local never = Walk.new(ui, { features = { enable_nearby_text = "never" },
        custom = { { text = "Mine", context = "highlight", prompt = "x", use_surrounding_context = true, enabled = true } } })
    local kinds = require("koassistant.request.privacy_gates").summary({ features = never.data.features })
    if kinds.nearby_text.state == "never" then
        never:open("Mine")
        says(never, "around", "Never (Privacy & Data)", "in grey")
    end
end)

TestRunner:test("Spoiler Protection: the setting's line, or what the prompt says", function()
    local w = world()
    w:open("explain")
    says(w, "spoiler", "Follow global (On)", "in grey")
    w:act("row:spoiler")
    same(w:rows(), "● Follow global (On) | ○ Left to the prompt | Cancel")
    w:act("tap:Left to the prompt")
    same(storedOf(w, "highlight:explain"), "skip_spoiler=true")
    TestRunner:assertTrue(w:action("explain", "hold").skip_spoiler)
    w:go("row:spoiler", "tap:Follow global (On)")
    same(#w:storedDiff(), 0)
    -- what ships with rules of its own for it can be given the setting's line
    w:open("key_arguments")
    says(w, "spoiler", "Left to the prompt", "in black")
    w:go("row:spoiler", "tap:Follow global (On)")
    same(storedOf(w, "book:key_arguments"), "skip_spoiler=false")
    TestRunner:assertTrue(not w:action("key_arguments", "hold").skip_spoiler)
end)

TestRunner:test("Saved results: one tick for those the prompt has a place for, by the names of the actions that make them", function()
    local w = world()
    w:open("analyze_highlights")
    TestRunner:assertTrue(w:row("saved").tick)
    same(w:value("saved"), "Document Summary")
    w:act("row:saved")
    same(storedOf(w, "book:analyze_highlights"), "use_summary_cache=false")
    w:act("row:saved")
    same(#w:storedDiff(), 0)
    -- one of the reader's own: written into the prompt it goes along (it stayed empty)
    w:open("Plain"):go("row:prompt", "type:Who is {highlighted_text}? {xray_cache_section}{analyze_cache_section}", "tap:Save")
    TestRunner:assertTrue(w.said[#w.said]:find("Switched on, since the prompt asks for it: Saved results.", 1, true) ~= nil, w.said[#w.said])
    TestRunner:assertTrue(w:row("saved").tick)
    same(w:value("saved"), "X-Ray, Document Analysis")
    local record = w.data.custom_actions[#w.data.custom_actions]
    TestRunner:assertTrue(record.use_xray_cache and record.use_analyze_cache and not record.use_book_text and not record.use_highlights,
        "and nothing else is switched on for it")
    w:go("row:prompt", "type:Who is {highlighted_text}?", "tap:Save")
    record = w.data.custom_actions[#w.data.custom_actions]
    TestRunner:assertTrue(w:row("saved") == nil and record.use_xray_cache == nil and record.use_analyze_cache == nil, "gone with its place")
end)

TestRunner:test("What you attach: whether it goes along, and why not", function()
    local w = world()
    for _idx, case in ipairs({ { "explain", "Sent along", "goes along with this action" },
            { "recap", "Left out", "kept with the book" }, { "translate", "Left out", "opens in the translate window" },
            { "dictionary", "Left out", "It is about one word" }, { "news_update", "Sent along", "goes along with this action" } }) do
        w:open(case[1], "hold")
        same(w:value("attach"), case[2], case[1])
        same(w:value("attach") == "Left out", require("koassistant.request.attachments").skippedBy(w:action(case[1], "hold")), "as a request does")
        w:act("row:attach")
        TestRunner:assertTrue(w.said[#w.said]:find(case[3], 1, true) ~= nil, w.said[#w.said])
    end
    -- (not the window: Explain in the small dictionary window takes what is attached)
    w:open("explain"):go("row:window", "tap:Small dictionary window")
    same(w:value("attach"), "Sent along")
end)

-- ------------------------------------------------------------------ an action about a word (B687)
TestRunner:test("Dictionary action: a tick that says once what follows, whatever window the answer opens in", function()
    local w = world()
    w:open("explain")
    TestRunner:assertTrue(w:row("dictionary").tick == false, "Explain ships without it")
    w:act("row:dictionary")
    TestRunner:assertTrue(w:row("dictionary").tick)
    same(storedOf(w, "highlight:explain"), "dictionary_action=true")
    TestRunner:assertTrue(w.said[#w.said]:find("about one word", 1, true) ~= nil and w.said[#w.said]:find("Dictionary Settings", 1, true) ~= nil,
        w.said[#w.said])
    TestRunner:assertTrue(w.said[#w.said]:find("its answers are not saved as chats", 1, true) ~= nil, "as Dictionary Settings ship")
    -- what follows shows on the page, and the window is as it was
    same(w:value("window"), "Chat window")
    says(w, "around", "Follow Dictionary Settings (Sentence)", "in grey")
    same(w:value("attach"), "Left out")
    w:go("row:window", "tap:Dictionary window")
    TestRunner:assertTrue(w:row("dictionary").tick, "another window changes nothing of it")
    w:go("row:window", "tap:Chat window")
    -- taken away again it leaves nothing, and nothing is said
    local said = #w.said
    w:act("row:dictionary")
    same(table.concat(w:storedDiff(), "; ") .. " / " .. (#w.said - said), " / 0")
    says(w, "around", "Follow global (Sentence)", "in grey")
    -- one that ships with it can be without, and with it again
    w:open("quick_define", "hold")
    TestRunner:assertTrue(w:row("dictionary").tick)
    w:act("row:dictionary")
    same(storedOf(w, "highlight:quick_define"), "dictionary_action=false")
    TestRunner:assertTrue(not w:action("quick_define", "hold").dictionary_action)
    w:act("row:dictionary")
    same(#w:storedDiff(), 0)
    -- the reader's own, and the sentence about saving only where it is true
    w.data.features.dictionary_disable_auto_save = false
    w:open("Plain"):act("row:dictionary")
    same(w.data.custom_actions[#w.data.custom_actions].dictionary_action, true)
    TestRunner:assertTrue(w.said[#w.said]:find("saved as chats.", 1, true) ~= nil and w.said[#w.said]:find("not saved", 1, true) == nil, w.said[#w.said])
end)

TestRunner:test("a dictionary action's own words around it: Dictionary Settings', or always, or never", function()
    local w = world()
    w:open("explain"):go("row:dictionary", "row:around")
    same(ui:top().title, "Surrounding Context for Explain\n"
        .. "Follow Dictionary Settings: as much as Surrounding Context says there, with the word marked in it.")
    same(w:rows(), "● Follow Dictionary Settings (Sentence) | ○ Always | ○ Never | Dictionary Settings… | Cancel")
    w:act("tap:Dictionary Settings…")
    same(w.said[#w.said], "the panel of dictionary_settings opens")
    same(#ui.stack, 1, "and the list is gone")
    w:go("row:around", "tap:Never")
    says(w, "around", "Never", "in black")
    TestRunner:assertTrue(not w.Actions.takesWordContext(w:action("explain", "hold")), "no sentence of the word's in a request")
    w:go("row:around", "tap:Always")
    says(w, "around", "Always", "in black")
    TestRunner:assertTrue(not w.Actions.takesWordContext(w:action("explain", "hold")), "the text around it, and not twice")
    same(w.Actions.effectiveSurroundingContextMode(w:action("explain", "hold"), {}, "none"), "sentence")
    w:go("row:around", "tap:Follow Dictionary Settings (Sentence)")
    same(storedOf(w, "highlight:explain"), "dictionary_action=true", "back to what the tick alone says")
end)

-- ------------------------------------------------------------------ its gesture (B501)
TestRunner:test("Gesture: the one window for it, from the page; no row for what no gesture can run, or without a touch screen", function()
    local w = world()
    TestRunner:assertTrue(w:open("recap"):row("gesture") == nil, "(this machine has no touch screen)")
    local GestureTargets = require("koassistant.ui.gesture_targets")
    local shown, words = {}, nil
    Walk.replace(GestureTargets, "offered", function() return true end)
    Walk.replace(GestureTargets, "words", function() return words end)
    Walk.replace(GestureTargets, "show", function(_plugin, target, back)
        shown[#shown + 1] = target.id
        words = "Swipe up (while reading)"
        back()
    end)
    w:open("recap")
    says(w, "gesture", "None", "in black")
    w:act("row:gesture")
    says(w, "gesture", "Swipe up (while reading)", "in black", "and the row says what it has now")
    same(shown[1], "koassistant_action_book_recap", "under the name KOReader's list has it by")
    w:open("news_update"):act("row:gesture")
    same(shown[2], "koassistant_action_general_news_update")
    -- a selected passage, or books that are picked first
    for _idx, which in ipairs({ "explain", "compare_books", "Plain" }) do
        TestRunner:assertTrue(w:open(which):row("gesture") == nil, which)
    end
    -- (one of two places has one where it can run)
    TestRunner:assertTrue(w:open("Book Or Not"):row("gesture") ~= nil)
    GestureTargets.offered = function() return false end
end)

-- ------------------------------------------------------------------ the menus
TestRunner:test("In menus: a tick counts at once, in the menu's own list; the row names them all", function()
    local w = world()
    w:open("explain", "list")
    same(w:value("menus"), "Highlight menu, Chat/Action, X-Ray Chat")
    w:act("row:menus")
    same(w:rows(), "☑ Highlight menu | ☐ Dictionary window | ☐ Selection menu | ☑ Chat/Action | ☑ X-Ray Chat | Close")
    w:go("tap:Highlight menu", "tap:Dictionary window")
    same(w:rows(), "☐ Highlight menu | ☑ Dictionary window | ☐ Selection menu | ☑ Chat/Action | ☑ X-Ray Chat | Close", "the ticks turn in place")
    TestRunner:assertTrue(not w.service:isInHighlightMenu("explain") and w.service:isInDictionaryPopup("explain"))
    w:act("tap:Close")
    same(w:value("menus"), "Dictionary window, Chat/Action, X-Ray Chat")
    w:act("close")
    same(w.said[#w.said], "the list is drawn again")
    -- each kind of action has its own; a book's gesture waits for a restart
    local function menus(which)
        w:reset()
        w:open(which, "hold"):act("row:menus")
        return w:names()
    end
    same(menus("recap"), "Book Chat/Action | Quick Settings | Quick Actions | KOReader's gesture list (after a restart) | Close", "its text needs the open book")
    same(menus("book_info"), "Book Chat/Action | Book Chat/Action, book not open | Quick Settings | Quick Actions | File browser | "
        .. "KOReader's gesture list (after a restart) | Close")
    same(menus("compare_books"), "Library Chat/Action | Close")
    same(menus("news_update"), "General Chat/Action | Quick Settings | Quick Actions | KOReader's gesture list (after a restart) | Close")
    same(menus("explain_in_context"), "Highlight menu | Dictionary window | Selection menu | Chat/Action | Close", "no X-Ray entry has a text to search")
    same(menus("xray_lookup"), "Highlight menu | Dictionary window | Chat/Action | X-Ray Chat | Close", "no request, so none of the selection menu")
end)

TestRunner:test("turned off, an action stands in no menu, and its page says so; turned on again it is where it was", function()
    local w = world()
    w:open("explain"):act("row:on")
    TestRunner:assertTrue(w:row("on").tick == false and w.service:getAction(nil, "explain").enabled == false)
    says(w, "menus", "none while it is off", "in grey")
    w:act("row:menus")
    TestRunner:assertTrue(w:atPage() and w.said[#w.said]:find("Turn the action on first", 1, true) ~= nil, "no list to tick in vain")
    w:act("row:on")
    same(w:value("menus"), "Highlight menu, Chat/Action, X-Ray Chat")
end)

TestRunner:test("Answer opens in: one window, and the Minimal Popup before it by a tick kept for all its doors", function()
    local w = world()
    w:open("explain"):act("row:window")
    w:act("tap:Translate window")
    same(w:value("window"), "Translate window")
    w:go("row:window", "tap:Minimal Popup first")
    same(w:picked(), "Translate window", "the list stays, for the window behind the popup")
    TestRunner:assertTrue(w:button("☑ Minimal Popup first") ~= nil)
    w:act("tap:Close")
    same(w:value("window"), "Minimal Popup")
    same(table.concat(w.data.features.minimal_popup_actions, " "), "dictionary explain", "the reader's own list")
    w:go("row:window", "tap:Chat window", "row:window", "tap:Minimal Popup first", "tap:Close")
    same(w:value("window"), "Chat window")
    same(table.concat(w:storedDiff(), "; "), "")
    -- (a picture's answers have a list of their own)
    w:open("explain_figure", "hold"):go("row:window", "tap:Minimal Popup first")
    TestRunner:assertTrue(table.concat(w.data.features.picture_popup_actions, " "):find("explain_figure", 1, true) ~= nil)
end)

-- ------------------------------------------------------------------ the model
TestRunner:test("Model: one list, the favorites on it, every provider behind it", function()
    local w = world()
    w:open("Plain"):act("row:model")
    same(w:rows(), "● Follow global (claude-sonnet-5-6) | ○ Ultrafast (claude-haiku-5-5) | ○ Fast (claude-haiku-5-5) | "
        .. "○ Standard (claude-sonnet-5-6) | ○ Flagship (claude-opus-5-6) | ○ Frontier (claude-fable-5-2) | "
        .. "○ ♥ gpt-5.5 · <openai> | ○ ♥ m-two · My Server | Another Model… | Cancel")
    w:act("tap:♥ m-two · My Server")
    same(w:value("model"), "m-two")
    local record = w.data.custom_actions[6]
    same(record.provider .. " " .. record.model, "custom_stub m-two")
    -- a speed and a model are two answers to one question: the one takes the other's place
    w:go("row:model", "tap:Fast (claude-haiku-5-5)")
    same(w:value("model"), "Fast (claude-haiku-5-5)")
    record = w.data.custom_actions[6]
    TestRunner:assertTrue(record.model_tier == "fast" and record.provider == nil and record.model == nil)
    w:go("row:model", "tap:Another Model…")
    same(w:rows(), "<anthropic> | <openai> | ★ My Server | Cancel")
    w:go("tap:★ My Server")
    same(w:rows(), "○ Default model (m-one) | ○ ★ m-one (default) | ○ ♥ ★ m-two | Type a model's name… | Cancel",
        "its models, a row each as in every list of them")
    w:go("tap:Default model (m-one)")
    same(w:value("model"), "My Server: default model (m-one)")
    w:act("row:model")
    same(w:picked(), "My Server: default model (m-one)", "what it has stands on the list, whatever it is")
    w:go("tap:Another Model…", "tap:<openai>", "tap:Type a model's name…", "type: gpt-9 ", "tap:Save")
    same(w:value("model"), "gpt-9")
    w:act("row:model")
    same(w:picked(), "gpt-9 · <openai>")
    w:act("tap:Follow global (claude-sonnet-5-6)")
    same(table.concat(w:storedDiff(), "; "), "")
    -- a way out of the longer list leads to the shorter one
    w:go("row:model", "tap:Another Model…", "outside")
    TestRunner:assertTrue(w:button("Another Model…") ~= nil)
    -- a long press on a model opens the model's own window; closed, the list is made again
    w:act("hold:♥ gpt-5.5 · <openai>")
    TestRunner:assertTrue(ui:top().title:find("gpt-5.5", 1, true) == 1 and w:button("Remove from Favorites") ~= nil, w:rows())
    w:go("tap:Remove from Favorites", "tap:Close")
    TestRunner:assertTrue(w:button("♥ gpt-5.5 · <openai>") == nil and w:button("♥ m-two · My Server") ~= nil, w:rows())
end)

TestRunner:test("Reasoning: one level for every provider, or one provider's own beside it", function()
    local w = world()
    w:open("Plain"):go("row:reasoning", "tap:Low")
    same(w:value("reasoning"), "Low")
    same(Walk.diff({ default = { effort = "low" } }, w.data.custom_actions[6].reasoning_config)[1], nil)
    w:go("row:reasoning", "tap:By provider…")
    TestRunner:assertTrue(w:button("OpenAI: Low") ~= nil, "every provider has it until one is given its own")
    w:go("tap:OpenAI: Low", "tap:High effort")
    TestRunner:assertTrue(w:button("OpenAI: ON (high)") ~= nil and w:button("Gemini: Low") ~= nil, w:rows())
    w:act("tap:Close")
    same(w:value("reasoning"), "By provider")
    same(#Walk.diff({ default = { effort = "low" }, openai = { effort = "high" } }, w.data.custom_actions[6].reasoning_config), 0,
        "what holds for the others stays")
    w:go("row:reasoning", "tap:By provider…", "tap:OpenAI: ON (high)", "tap:As for the others: Low", "tap:Close")
    same(w:value("reasoning"), "Low", "taken back, the one level is what is left")
    -- the same through the fields of an earlier release
    w:open("Old Thinking"):act("row:reasoning")
    same(w:picked(), "On (8000 tokens)")
    w:go("tap:By provider…", "tap:DeepSeek: On (8000 tokens)", "tap:OFF", "tap:Close")
    local record = w.data.custom_actions[5]
    same(record.reasoning_config.deepseek, false)
    same(record.reasoning_config.default.budget, 8000)
    TestRunner:assertTrue(record.extended_thinking == nil and record.thinking_budget == nil, "said once, in the new field")
end)

-- ------------------------------------------------------------------ an own action
TestRunner:test("an own action's name, its line and its prompt, each in a box of its own", function()
    local w = world()
    w:open("Plain"):go("row:name", "type:Plainer", "tap:Save")
    same(w:page().title, "Plainer")
    w:go("row:name", "type:", "tap:Save")
    same(ui:top().title, "Name", "an action has a name: an empty one is not taken")
    w:act("tap:Cancel")
    w:go("row:description", "type:Says it plainly.", "tap:Save")
    same(w:page().described, "Says it plainly.")
    same(w:value("description"), "Says it plainly.")
    w:go("row:prompt", "type:Say {highlighted_text} again.", "tap:Save")
    same(w:value("prompt"), "Say {highlighted_text} again.")
    same(table.concat(w:storedDiff(), "; "), "1.6.description: nil -> Says it plainly.; "
        .. "1.6.prompt: Hm {highlighted_text}. -> Say {highlighted_text} again.; 1.6.text: Plain -> Plainer")
    w:go("row:description", "type:", "tap:Save")
    same(w.data.custom_actions[6].description, nil, "a line can be taken away again")
end)

TestRunner:test("the prompt's box: an empty prompt is not taken, and what was typed is not dropped without a word", function()
    local w = world()
    w:open("Plain"):go("row:prompt", "type:  ", "tap:Save")
    same(ui:top().title, "Plain: prompt")
    w:go("type:Half a thought", "tap:Cancel")
    same(ui:top().text, "Leave without saving what you changed?")
    w:act("tap:Cancel")
    same(ui:top().title, "Plain: prompt", "still there, with what was typed")
    same(ui:top():getInputText(), "Half a thought")
    w:go("tap:Cancel", "tap:Leave")
    TestRunner:assertTrue(w:atPage() and #w:storedDiff() == 0)
    -- nothing changed: Cancel is Cancel, and a Save stores nothing
    w:go("row:prompt", "tap:Cancel")
    TestRunner:assertTrue(w:atPage())
    w:go("row:prompt", "tap:Save")
    TestRunner:assertTrue(w:atPage() and #w:storedDiff() == 0)
end)

TestRunner:test("a placeholder put into the prompt goes in at the cursor and ticks what it needs, by the rows' names", function()
    local w = world()
    w:open("Plain"):go("row:prompt")
    local box, put = ui:top(), nil
    box.addTextToInput = function(_w, text) put = text; ui:type("Hm {highlighted_text}. " .. text, box) end
    w:act("tap:Insert...")
    TestRunner:assertTrue(w:rows():find("{surrounding_context_section}", 1, true) ~= nil and w:rows():find("{books_list}", 1, true) == nil,
        "those a selection fills in: " .. w:rows())
    w:act("tap:Annotations (with label)  →  {annotations_section}")
    same(put, "{annotations_section}")
    w:act("tap:Save")
    TestRunner:assertTrue(w:row("annotations").tick and w:row("highlights").tick, "ticked")
    TestRunner:assertTrue(w.said[#w.said]:find("Switched on, since the prompt asks for it: Highlights, Notes.", 1, true) ~= nil, w.said[#w.said])
    -- taken off again it stays off, and the row says that the prompt misses it
    w:act("row:annotations")
    same(w:value("annotations"), "its prompt asks for it")
    w:go("row:prompt", "type:Hm {highlighted_text}. {annotations_section} Now.", "tap:Save")
    TestRunner:assertTrue(not w:row("annotations").tick, "a prompt that asked for it before ticks nothing")
    -- a tick whose place is taken out of the prompt says that too
    w:go("row:notebook", "tap:Add it", "row:prompt", "type:Hm {highlighted_text}.", "tap:Save")
    says(w, "notebook", "not in its prompt", "in grey")
end)

TestRunner:test("a new place takes along whether the action is on, and its gesture", function()
    local w = world()
    local id = w:action("Book Reads").id
    w:open("Book Reads"):go("row:menus", "tap:KOReader's gesture list (after a restart)", "tap:Close", "row:on", "row:context")
    same(w:picked(), "A book")
    w:act("tap:General chat")
    same(w:value("context"), "General chat")
    TestRunner:assertTrue(w:row("on").tick == false and w.service:getAction("general", id).enabled == false, "off in the new place too")
    same(w.service:getAction("book", id), nil)
    local gestures = {}
    for key, on in pairs(w.data.features.gesture_actions) do if on then gestures[#gestures + 1] = key end end
    same(table.concat(gestures, " "), "general:" .. id)
    w:act("row:on")
    same(w:value("menus"), "KOReader's gesture list", "and no other menu by itself")
    -- the places an action has already stand on the list, two of them as one row
    w:open("Two Worlds"):act("row:context")
    same(w:picked(), "Selected text or a general chat")
end)

TestRunner:test("one that is gone when something is picked: the page closes and says so, nothing is stored", function()
    local w = world()
    w:open("Plain", "hold"):act("row:web")
    w.service:deleteUserAction(w.id)
    w:act("tap:Always")
    same(#ui.stack, 0)
    TestRunner:assertTrue(table.concat(w.said, "\n"):find("no longer exists, so nothing was saved", 1, true) ~= nil)
    same(#w.data.custom_actions, 5)
end)

-- ------------------------------------------------------------------ a built-in's prompt
local ActionFields = require("koassistant.prompts.action_fields")
local Actions = require("koassistant.prompts.actions")
local function shippedText(id) return ActionFields.promptText(Actions.getById(id)) end

TestRunner:test("an action's own behavior text is typed in a long text's box: from its first line, and it scrolls (B1180)", function()
    local w = world()
    w:open("explain")
    w:act("row:behavior")
    local own
    for _idx, name in ipairs({ "○ Custom…", "Custom…" }) do
        if w:button(name) then own = name end
    end
    TestRunner:assertTrue(own ~= nil, "the choice is there: " .. w:rows())
    w:act("tap:" .. own)
    same(ui:top().title, "Explain: how it answers")
    same(ui:top().fullscreen, true)
    same(ui:top().cursor_at_end, false, "KOReader's full-screen box would open at the text's end")
    same(ui:top().add_nav_bar, true)
    same(ui:top().scroll_by_pan, true)
    same(ui:top().allow_newline, true)
    w:act("tap:Cancel")
end)

TestRunner:test("a built-in's prompt can be written anew: theirs counts everywhere, the shipped one is a tap away", function()
    local w = world()
    local MINE = "Say {highlighted_text} as a captain would."
    w:open("explain")
    says(w, "prompt", "Default", "in black")
    w:act("row:prompt")
    same(ui:top().title, "Explain: prompt")
    same(ui:top():getInputText(), shippedText("explain"), "it opens with the text as it ships")
    -- (B1180: a prompt of many lines opened at its end, with nothing to scroll it by)
    same(ui:top().cursor_at_end, false, "from its first line")
    same(ui:top().add_nav_bar, true, "with KOReader's row for scrolling")
    same(ui:top().scroll_by_pan, true)
    same(ui:top().fullscreen, true)
    same(w:rows(), "Cancel | Default Prompt | Insert... | Save")
    w:go("type:" .. MINE, "tap:Save")
    says(w, "prompt", "Edited", "in black")
    TestRunner:assertTrue(select(2, w:row("prompt")).text:find(EDITED, 1, true) ~= nil, "and marked, like every row the reader changed")
    same(table.concat(Walk.diff({ prompt = MINE, prompt_from = ActionFields.digest(shippedText("explain")) },
        w.data.builtin_action_overrides["highlight:explain"]), "; "), "", "the text and where it came from")
    local action = w.service:getAction("highlight", "explain")
    TestRunner:assertTrue(action.prompt == MINE and action.template == nil and action.has_override, "what every door runs")
    -- opened again, their text stands in it; looked at, the original changes nothing by itself
    w:act("row:prompt")
    same(ui:top():getInputText(), MINE)
    w:act("tap:Default Prompt")
    same(ui:top().title, "Explain: default prompt")
    same(ui:top().text, shippedText("explain"))
    same(w:rows(), "Close | Use Default Prompt")
    w:act("tap:Close")
    same(ui:top():getInputText(), MINE)
    w:go("tap:Default Prompt", "tap:Use Default Prompt")
    same(ui:top().title, "Explain: prompt", "back in the box, where a Save makes it count")
    same(ui:top():getInputText(), shippedText("explain"))
    same(w.data.builtin_action_overrides["highlight:explain"].prompt, MINE, "not before")
    w:act("tap:Save")
    says(w, "prompt", "Default", "in black")
    same(w.data.builtin_action_overrides["highlight:explain"], nil, "the shipped text is no edit: it follows releases again")
end)

TestRunner:test("the original in place of what was typed and not saved: only after a question", function()
    local w = world()
    w:open("explain"):go("row:prompt", "tap:Default Prompt")
    same(w:rows(), "Close | Use Default Prompt")
    TestRunner:assertTrue(w:button("Use Default Prompt").enabled == false, "it is what stands in the box: gray, not gone")
    w:go("tap:Close", "type:Half a thought", "tap:Default Prompt", "tap:Use Default Prompt")
    same(ui:top().text, "Put the default prompt in place of what you typed? What you typed has not been saved.")
    w:go("tap:Cancel", "tap:Close")
    same(ui:top():getInputText(), "Half a thought")
    w:go("tap:Default Prompt", "tap:Use Default Prompt", "tap:Use Default Prompt")
    same(ui:top():getInputText(), shippedText("explain"))
    w:act("tap:Cancel")
    TestRunner:assertTrue(w:atPage() and #w:storedDiff() == 0, "nothing was changed in the end, so Cancel asks nothing")
end)

TestRunner:test("the original has changed with an update: the row says so until the reader has looked at it", function()
    local w = Walk.new(ui, { overrides = { ["highlight:eli5"] = { prompt = "Mine: {highlighted_text}", prompt_from = "12:3456" } } })
    w:open("eli5")
    says(w, "prompt", "Edited (new default available)", "in black")
    same(w.service:getAction("highlight", "eli5").prompt, "Mine: {highlighted_text}", "theirs goes on being sent")
    -- another row changed in between says nothing about it
    w:go("row:web", "tap:Always")
    says(w, "prompt", "Edited (new default available)", "in black")
    w:go("row:prompt", "tap:Cancel")
    says(w, "prompt", "Edited (new default available)", "in black", "their own text was looked at, the original was not")
    w:go("row:prompt", "tap:Default Prompt", "tap:Close", "tap:Cancel")
    says(w, "prompt", "Edited", "in black")
    same(w.data.builtin_action_overrides["highlight:eli5"].prompt_from, ActionFields.digest(shippedText("eli5")))
    -- written again it is made from the present one too
    w:reset()
    w:open("eli5"):go("row:prompt", "type:Mine anew: {highlighted_text}", "tap:Save")
    says(w, "prompt", "Edited", "in black")
end)

TestRunner:test("Insert... begins with what only the original has, once it is gone from the text", function()
    local w = world()
    w:open("book_info"):go("row:prompt", "tap:Insert...")
    TestRunner:assertTrue(w:rows():find("From the default prompt", 1, true) == nil, "all of it is still there")
    w:go("tap:Cancel", "type:Three lines on {title}.", "tap:Insert...")
    local of_original = {}
    for text in w:rows():gmatch("From the default prompt  →  ({[%w_]+})") do of_original[#of_original + 1] = text end
    TestRunner:assertTrue(#of_original > 0 and w:rows():find("From the default prompt", 1, true) == 1, "they come first: " .. w:rows())
    for _idx, placeholder in ipairs(of_original) do
        TestRunner:assertTrue(shippedText("book_info"):find(placeholder, 1, true) ~= nil, placeholder)
    end
    TestRunner:assertTrue(w:rows():find("From the default prompt  →  {title}", 1, true) == nil, "one that has a name of its own keeps it")
    w:act("tap:From the default prompt  →  " .. of_original[1])
    same(ui:top():getInputText(), "Three lines on {title}." .. of_original[1])
end)

TestRunner:test("what a second shipped text was for is said over the original: papers, a result brought up to date", function()
    local w = world()
    local function original(id)
        w:open(id):go("row:prompt", "tap:Default Prompt")
        return ui:top().text
    end
    TestRunner:assertTrue(original("book_info"):find("^For a paper it sends another text%. An edited prompt is used for both%.\n\n") ~= nil)
    TestRunner:assertTrue(original("recap"):find("^Once you have read on, another text brings the saved result up to date%. An edited prompt is used for both%.\n\n") ~= nil)
    same(original("explain"), shippedText("explain"))
end)

TestRunner:test("the quiz is asked one question at a time, so its prompt keeps the words that say how to write them down", function()
    local w = world()
    w:open("quiz"):go("row:prompt", "type:Ten hard questions about {title}.", "tap:Save")
    TestRunner:assertTrue(w.said[#w.said]:find("The quiz needs {quiz_instructions} in its prompt", 1, true) ~= nil, w.said[#w.said])
    same(ui:top().title, "Quiz: prompt", "the box stays, with what was typed")
    w:go("tap:Insert...", "tap:From the default prompt  →  {quiz_instructions}", "tap:Save")
    says(w, "prompt", "Edited", "in black")
end)

TestRunner:test("what a prompt of theirs asks for is ticked, and what it has no place for says so", function()
    local w = world()
    w:open("explain")
    TestRunner:assertTrue(not w:row("notebook").tick, "Explain takes no notebook")
    w:go("row:prompt", "type:{highlighted_text}: what do my notes say? {notebook_section}", "tap:Save")
    TestRunner:assertTrue(w:row("notebook").tick, "ticked, or the place would stay empty")
    TestRunner:assertTrue(w.said[#w.said]:find("Switched on, since the prompt asks for it: Notebook.", 1, true) ~= nil, w.said[#w.said])
    w:open("recap")
    TestRunner:assertTrue(w:row("highlights").tick and w:value("highlights") == nil, "as it ships it has a place for them")
    w:go("row:prompt", "type:Where did I stop in {title}? {book_text_section}", "tap:Save")
    says(w, "highlights", "not in its prompt", "in grey")
    says(w, "book_text", "Ask every time", "in black", "and what it asks for goes on being sent")
end)

TestRunner:test("Duplicate takes the prompt as the reader wrote it, and the copy is theirs whole", function()
    local w = world()
    w:open("explain"):go("row:prompt", "type:Mine: {highlighted_text}", "tap:Save", "menu", "tap:Duplicate")
    same(w:page().subtitle, "Your own, for selected text")
    same(w:value("prompt"), "Mine: {highlighted_text}")
    local record = w.data.custom_actions[#w.data.custom_actions]
    TestRunner:assertTrue(record.prompt == "Mine: {highlighted_text}" and record.prompt_from == nil and record.template == nil)
    w:act("row:prompt")
    same(w:rows(), "Cancel | Insert... | Save", "it has no original")
end)

-- ------------------------------------------------------------------ a new action
TestRunner:test("a new action: its name and what it works on in one box, its prompt in the next, then its page", function()
    local w = world()
    w:addAction()
    w:act("tap:Prompt →")
    same(ui:top().title, "New action", "it needs a name first")
    w:go("type:Fresh", "tap:Works on: Selected text ▾", "tap:A book")
    same(ui:top():getInputText(), "Fresh", "what was typed before stays")
    TestRunner:assertTrue(w:button("Works on: A book ▾") ~= nil, w:rows())
    w:go("tap:Prompt →")
    same(ui:top().title, "Fresh: prompt")
    w:go("type:About {title}", "tap:← Back")
    same(ui:top().input, "Fresh", "back, with all of it still there")
    w:go("type:Fresher", "tap:Prompt →")
    same(ui:top().input, "About {title}")
    w:go("type:About {title}. {notebook_section}", "tap:Create")
    same(w:page().title, "Fresher")
    same(#ui.stack, 1)
    TestRunner:assertTrue(w:row("notebook").tick, "what its prompt asks for is ticked")
    says(w, "menus", "None", "in black", "in no menu by itself: its page puts it there")
    local record = w.data.custom_actions[#w.data.custom_actions]
    same(record.text .. ", " .. record.context .. ", " .. tostring(record.use_notebook), "Fresher, book, true")
    -- left on the way, there is no action
    w:reset()
    ActionEditor.create(w.pm)
    w:go("type:Nothing", "tap:Prompt →", "type:Of it", "tap:← Back", "tap:Cancel")
    TestRunner:assertTrue(#ui.stack == 0 and #w.data.custom_actions == 6)
end)

TestRunner:test("New Action… from a menu's own list: it works on what that menu is for, and stands there at once", function()
    local w = world()
    local closed
    local function make(place, ...)
        w:reset()
        closed = nil
        ActionEditor.create(w.pm, { place = place, on_close = function() closed = true end })
        w:go("type:Fresh", ...)
        w:go("tap:Prompt →", "type:Say {highlighted_text}{title}.", "tap:Create")
        same(w:page().title, "Fresh", place)
        return w.data.custom_actions[#w.data.custom_actions]
    end
    for _idx, case in ipairs({
        { "highlight", "highlight", "Highlight menu" }, { "selection", "highlight", "Selection menu" },
        { "dictionary", "highlight", "Dictionary window" }, { "input_highlight", "highlight", "Chat/Action" },
        { "input_xray_chat", "highlight", "X-Ray Chat" }, { "input_book", "book", "Book Chat/Action" },
        { "input_book_filebrowser", "book", "Book Chat/Action, book not open" }, { "file_browser", "book", "File browser" },
        { "input_library", "library", "Library Chat/Action" }, { "general", "general", "General Chat/Action" },
    }) do
        local record = make(case[1])
        same(record.context .. " / " .. w:value("menus"), case[2] .. " / " .. case[3], case[1])
        same(record.dictionary_action, case[1] == "dictionary" or nil, case[1] .. ": about a word only from the dictionary popup's list")
        same(closed, nil)
        w:act("close")
        same(closed, true, "the list it was made from is drawn again")
    end
    -- given something else to work on, it stands where that can stand, and is about no word
    local record = make("dictionary", "tap:Works on: Selected text ▾", "tap:A book")
    same(record.context .. " / " .. w:value("menus") .. " / " .. tostring(record.dictionary_action), "book / None / nil")
end)

TestRunner:test("New Action… stands in the ☰ of every list of actions, and the list shows the new one once its page is closed", function()
    local w = world()
    for _idx, case in ipairs({
        { "highlight_menu_manager", function() w.pm:showHighlightMenuManager() end, "Highlight menu" },
        { "selection_menu_manager", function() w.pm:showSelectionMenuManager() end, "Selection menu" },
        { "dictionary_popup_menu", function() w.pm:showDictionaryPopupManager() end, "Dictionary window" },
        { "file_browser_menu", function() w.pm:showFileBrowserActionsManager() end, "File browser" },
        { "input_actions_menu", function() w.pm:showInputActionsManager("highlight") end, "Chat/Action" },
        { "input_actions_menu", function() w.pm:showInputActionsManager("xray_chat") end, "X-Ray Chat" },
        { "input_actions_menu", function() w.pm:showInputActionsManager("book") end, "Book Chat/Action" },
        { "input_actions_menu", function() w.pm:showInputActionsManager("book_filebrowser") end, "Book Chat/Action, book not open" },
        { "input_actions_menu", function() w.pm:showInputActionsManager("library") end, "Library Chat/Action" },
        { "input_actions_menu", function() w.pm:showInputActionsManager("general") end, "General Chat/Action" },
    }) do
        w:reset()
        case[2]()
        local list = w.pm[case[1]]
        local function shows()
            for _i, item in ipairs(list.item_table) do
                if tostring(item.text):find("^✓ .*Fresh") then return true end
            end
            return false
        end
        list.onLeftButtonTap()
        w:go("tap:New Action…", "type:Fresh", "tap:Prompt →", "type:Say {highlighted_text}{title}.", "tap:Create")
        same(w:page().title .. " / " .. w:value("menus"), "Fresh / " .. case[3])
        TestRunner:assertTrue(not shows(), case[3] .. ": (the list is under the page)")
        w:act("close")
        TestRunner:assertTrue(shows(), case[3] .. ": the list shows it")
        TestRunner:assertTrue(ui:top() == list, case[3] .. ": and is on top again")
    end
end)

-- ------------------------------------------------------------------ the page's own menu
TestRunner:test("☰: Duplicate opens the copy's page in this one's place", function()
    local w = world()
    w:open("explain", "hold"):act("menu")
    same(w:rows(), "Duplicate | Reset All to Default… | Quick Settings")
    TestRunner:assertTrue(w:button("Reset All to Default…").enabled == false, "nothing to reset")
    w:act("tap:Duplicate")
    same(#ui.stack, 1)
    same(w:page().subtitle, "Your own, for selected text")
    same(w:value("menus"), "None")
    w:act("close")
    same(w.said[#w.said], "the menu below is built again", "whoever opened the first page is told at the end, once")
    -- one that saves a result of its own has no copy; a button's menu is the settings alone
    w:open("xray", "hold"):act("menu")
    same(w:rows(), "Reset All to Default… | Quick Settings")
    w:go("outside", "close")
    w:open("xray_lookup", "hold"):act("menu")
    same(w:rows(), "Quick Settings")
end)

TestRunner:test("☰: Reset takes the page's changes back and leaves the menus alone", function()
    local w = world()
    w:open("explain"):go("row:web", "tap:Always", "row:menus", "tap:Dictionary window", "tap:Close", "menu", "tap:Reset All to Default…")
    TestRunner:assertTrue(ui:top().text:find("The menus it stands in, and whether it is turned on, stay as they are.", 1, true) ~= nil)
    w:act("tap:Cancel")
    same(w:value("web"), "Always")
    w:go("menu", "tap:Reset All to Default…", "tap:Reset")
    same(w:value("web"), "Never")
    TestRunner:assertTrue(w.data.builtin_action_overrides["highlight:explain"] == nil and w.service:isInDictionaryPopup("explain"))
end)

TestRunner:test("Reset asks, and names a prompt of the reader's: nothing brings that back", function()
    local w = world()
    local NAMES = "This includes the prompt: the one you wrote is deleted."
    w:open("explain"):go("row:web", "tap:Always", "menu", "tap:Reset All to Default…")
    TestRunner:assertTrue(not ui:top().text:find(NAMES, 1, true), "there is none")
    w:go("tap:Cancel", "row:prompt", "type:Mine: {highlighted_text}", "tap:Save", "menu", "tap:Reset All to Default…")
    TestRunner:assertTrue(ui:top().text:find(NAMES, 1, true) ~= nil, ui:top().text)
    w:act("tap:Cancel")
    says(w, "prompt", "Edited", "in black")
    TestRunner:assertTrue(w.data.builtin_action_overrides["highlight:explain"] ~= nil)
    w:go("menu", "tap:Reset All to Default…", "tap:Reset")
    same(w.data.builtin_action_overrides["highlight:explain"], nil)
    same(w:value("prompt"), "Default")
end)

TestRunner:test("☰: Delete asks, then the page is gone with the action", function()
    local w = world()
    w:open("Plain", "hold"):act("menu")
    same(w:rows(), "Duplicate | Delete… | Quick Settings")
    w:go("tap:Delete…", "tap:Cancel")
    TestRunner:assertTrue(w:atPage() and #w.data.custom_actions == 6)
    w:go("menu", "tap:Delete…", "tap:Delete")
    TestRunner:assertTrue(#ui.stack == 0 and #w.data.custom_actions == 5)
    same(w.said[#w.said], "the menu below is built again")
end)

-- ------------------------------------------------------------------ one from custom_actions.lua
TestRunner:test("an action from custom_actions.lua: its page shows it, changes what is not the file's, and offers a copy", function()
    local w = world()
    -- (a file of this test's own, never the reader's)
    local path = os.tmpname()
    local f = assert(io.open(path, "w"))
    f:write('return { { text = "From File", context = "highlight", prompt = "Say {highlighted_text}.", provider = "openai", id = "from_file" },\n'
        .. '{ text = "It Asks", context = "highlight", prompt = "Say {highlighted_text}. {document_context_section}", '
        .. 'use_book_text = true, source_selection = true, id = "asks" } }')
    f:close()
    local ok, err = pcall(function()
        w.service.getCustomActionsPath = function() return path end
        w.service:loadActions()
        local found = w.service:getAction("highlight", "config_from_file")
        same((found or {}).source, "config", "the file is read")
        ActionEditor.open(w.pm, found)
        same(w:page().subtitle, "From custom_actions.lua, for selected text")
        same(w:value("model"), "<openai>: default model (" .. require("koassistant.request.model_lists").openai[1] .. ")")
        for _idx, id in ipairs({ "model", "web", "quick", "highlights", "book_text", "dictionary", "around" }) do
            w:act("row:" .. id)
            TestRunner:assertTrue(ui:top().text:find("is changed there. A copy of it can be changed here", 1, true) ~= nil, id)
            w:act("tap:Cancel")
        end
        -- where it stands and whether the popup comes first are the reader's settings, not the file's
        w:go("row:menus", "tap:Dictionary window", "tap:Close", "row:window")
        same(w:rows(), "☐ Minimal Popup first | Close")
        w:go("tap:Minimal Popup first", "tap:Close", "row:web", "tap:Duplicate")
        same(w:page().subtitle, "Your own, for selected text")
        -- what a tap takes of the text is the reader's too: its row opens that window, and has its words
        ActionEditor.open(w.pm, w.service:getAction("highlight", "config_asks"))
        same(w:value("book_text"), "Ask every time")
        w:act("row:book_text")
        TestRunner:assertTrue(w:rows():find("● Ask every time", 1, true) ~= nil, w:rows())
    end)
    os.remove(path)
    if not ok then error(err, 0) end
end)

-- ------------------------------------------------------------------ the doors
TestRunner:test("closing the page leads back to where it was opened, and says whether anything changed", function()
    local w = world()
    w:open("explain", "list"):act("close")
    same(#w.said, 0, "nothing changed: nothing is drawn again")
    w:open("explain", "hold"):act("close")
    same(#w.said, 0)
    w:open("explain", "hold"):go("row:web", "tap:Always", "close")
    same(table.concat(w.said, "; "), "the menu below is built again")
    -- closed twice by one touch (KOReader's X, then Back), it tells once
    w:open("explain", "hold"):go("row:web", "tap:Never")
    local page = w:page()
    w:act("close")
    page.close_callback()
    same(#w.said, 2)
end)

-- ------------------------------------------------------------------ an action of two places
TestRunner:test("an action of two places: one row, off and on in both, the same action from every door", function()
    local w = world()
    w.pm:loadPrompts()
    local rows = 0
    for _idx, item in ipairs(w.pm:_buildActionManagerItems()) do
        if item.prompt and item.prompt.text == "Book Or Not" then rows = rows + 1 end
    end
    same(rows, 1, "one row in Manage Actions")
    local action = w:action("Book Or Not", "list")
    local id = action.id
    same(action.context, "book+general", "with both its places")
    w:open("Book Or Not"):act("row:on")
    for _idx, context in ipairs({ "book", "general" }) do
        for _j, a in ipairs(w.service:getAllPrompts(context, true)) do
            if a.id == id then same(a.enabled, false, "off in " .. context) end
        end
    end
    w:act("row:on")
    same(w.service:getAction("general", id).enabled, true)
    same((w.service:getAction("book+general", id) or {}).id, id, "found by the context it names itself")
    same(w:page().subtitle, "Your own, for a book or a general chat")
    -- it can stand in the menus of both, and "Insert…" offers what both of them fill in
    w:act("row:menus")
    same(w:names(), "Book Chat/Action | Book Chat/Action, book not open | General Chat/Action | Quick Settings | Quick Actions | "
        .. "File browser | KOReader's gesture list (after a restart) | Close")
    w:go("tap:Close", "row:prompt", "tap:Insert...")
    local offered = w:rows()
    TestRunner:assertTrue(offered:find("{title}", 1, true) ~= nil and offered:find("{previous_results}", 1, true) ~= nil, offered)
    w:go("tap:Cancel", "tap:Cancel", "menu", "tap:Duplicate")
    same(w.data.custom_actions[#w.data.custom_actions].context, "book+general", "its copy works in both")
end)

TestRunner:test("its gesture is found again, under its own context, and taken away wherever it stands", function()
    local w = world()
    local action = w:action("Book Or Not", "list")
    local function stored() return (w.data.features.gesture_actions or {}) end
    same(w.pm:isGestureEnabled(action), false)
    w.pm:setGestureEnabled(action, true)
    same(stored()["book+general:" .. action.id], true)
    same(w.pm:isGestureEnabled(w:action(action.id, "hold")), true, "from the long press too")
    w.pm:setGestureEnabled(action, false)
    same(next(stored()), nil)
    -- one added from the list by an earlier release stands under one place
    w.data.features.gesture_actions = { ["book:" .. action.id] = true }
    same(w.pm:isGestureEnabled(action), true)
    w.pm:setGestureEnabled(action, false)
    same(next(stored()), nil, "taken away there")
    -- an action of one place, as before
    local plain = w:action("Book Reads", "list")
    w.pm:setGestureEnabled(plain, true)
    same(stored()["book:" .. plain.id], true)
end)

-- everything replaced goes back: one Lua process runs the whole suite
Walk.done()

return TestRunner:summary()
