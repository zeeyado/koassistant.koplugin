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

-- what this file loads first is unloaded below, before the source scan: the suite
-- runs every file in one process, and a later file expects to load these under
-- its own stand-ins
local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end

local ActionService = require("koassistant.prompts.action_service")
local DT = ActionService.getActionDisplayText
-- The crossed-out marks (B920) are drawn by a font of our own: here KOReader
-- can always draw them (put back at the file's end; the font's own rules are
-- tests/unit/test_mark_font.lua's)
local MarkFont = require("koassistant.ui.mark_font")
local kept_ensure = MarkFont.ensure
MarkFont.ensure = function() return true end
local X = MarkFont.CROSSED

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

TestRunner:test("web search: the action's own flag, whatever the reader's value; one look", function()
    local s = DT({ text = "A", enable_web_search = true }, IND,
        { effective_web_search = false, quick_web_strip = true })
    TestRunner:eq(s, "A 🌐")
    -- and where nothing can search (the Web chip reads "N/A") it is crossed out:
    -- the action wants a search and gets none
    TestRunner:eq(DT({ text = "A", enable_web_search = true }, IND,
        { effective_web_search = false, web_supported = false }), "A " .. X.web)
    -- but an action that names a provider, a model or a tier of its own is not
    -- judged by the reader's: its request goes elsewhere, and its mark follows
    -- its flag as it always did (the resolver per action is B920's next step)
    for _idx, own in ipairs({ { provider = "perplexity" }, { model = "m" }, { model_tier = "fast" } }) do
        local action = { text = "A", enable_web_search = true }
        for k, v in pairs(own) do action[k] = v end
        TestRunner:eq(DT(action, IND, { effective_web_search = false, web_supported = false }), "A 🌐",
            "an action with its own " .. next(own))
    end
    TestRunner:eq(DT({ text = "A", enable_web_search = false }, IND, { effective_web_search = true }), "A",
        "an action that never searches")
end)

TestRunner:test("web search: an action that follows the reader's value shows the same mark, no parentheses", function()
    TestRunner:eq(DT({ text = "A" }, IND, { effective_web_search = true }), "A 🌐")
    TestRunner:eq(DT({ text = "A" }, IND, { effective_web_search = false }), "A")
    -- no state handed in: the setting for all books
    TestRunner:eq(DT({ text = "A" }, { enable_data_access_indicators = true, enable_web_search = true }), "A 🌐")
    TestRunner:eq(DT({ text = "A" }, IND), "A")
end)

TestRunner:test("quick_web_strip hides the mark ONLY for accepting actions", function()
    local accepting = DT({ text = "A", accept_quick_answer = true }, IND,
        { effective_web_search = true, quick_web_strip = true })
    TestRunner:hasnt(accepting, "🌐", "accepting action's send has web stripped at bake")
    local non_accepting = DT({ text = "A" }, IND,
        { effective_web_search = true, quick_web_strip = true })
    TestRunner:eq(non_accepting, "A 🌐", "non-accepting actions ignore Quick and keep the mark")
end)

TestRunner:test("local-handler actions never carry a web badge (B340)", function()
    -- Generate Image and the X-Ray lookup send no search, whatever the global says
    local img = DT({ text = "Generate Image", local_handler = "image_gen" }, IND,
        { effective_web_search = true })
    TestRunner:hasnt(img, "🌐", "no follows-default badge on a local handler")
    TestRunner:eq(img, "Generate Image")
end)

-- The book: both marks where the tap's popup offers both ways, else the one a
-- tap takes (the maintainer, 2026-12-24: "any action that can both text extract
-- and search text, should show both icons when both are active. only ones that
-- will default to one should show just the one"; from 2026-12-21 until then the
-- one the popup starts on, before that the search's in parentheses).
TestRunner:test("the book: both marks where the popup offers both, else the one a tap takes", function()
    local in_context = { text = "Explain in Context", context = "highlight", use_book_text = true,
        use_summary_cache = true, source_selection = true, smart_retrieval = true }
    TestRunner:eq(DT(in_context, IND, { book_search = true, can_pick_source = true }), "Explain in Context 📄🔍")
    TestRunner:eq(DT(in_context, IND, { book_search = false, can_pick_source = true }), "Explain in Context 📄",
        "nothing here can search (a model without tools): the text alone")
    TestRunner:eq(DT(in_context, IND), "Explain in Context 📄", "no state handed in")
    -- its search is the run's default, with a question first where the text
    -- is on Ask (B974): the silent gather's fact decides nothing for it
    TestRunner:eq(DT(in_context, IND, { book_search = false, book_gather = true, can_pick_source = true }),
        "Explain in Context 📄")
    -- a tap that runs without asking takes the search: nothing to pick here
    TestRunner:eq(DT(in_context, IND, { book_search = true, can_pick_source = false }), "Explain in Context 🔍")
    -- or what the reader keeps for the action ("Always run like this"), whatever
    -- the popup would have started on; nil from the place = the popup asks
    local function keeping(source, extra)
        local o = { book_search = true, can_pick_source = true, effective_web_search = true,
            kept_source = function(action) return action == in_context and source or nil end }
        for k, v in pairs(extra or {}) do o[k] = v end
        return o
    end
    local no_web = {}
    for k, v in pairs(in_context) do no_web[k] = v end
    in_context.enable_web_search = "automatic"
    TestRunner:eq(DT(in_context, IND, keeping("smart_retrieval")), "Explain in Context 🔍")
    TestRunner:eq(DT(in_context, IND, keeping("full_text")), "Explain in Context 📄")
    TestRunner:eq(DT(in_context, IND, keeping("summary")), "Explain in Context 📄")
    TestRunner:eq(DT(in_context, IND, keeping("ai_knowledge")), "Explain in Context 🌐",
        "nothing of the book, and such a run follows the web search value")
    TestRunner:eq(DT(in_context, IND, keeping("ai_knowledge", { effective_web_search = false })), "Explain in Context")
    in_context.enable_web_search = false
    TestRunner:eq(DT(in_context, IND, keeping("ai_knowledge")), "Explain in Context", "a Never of the reader's holds there too")
    TestRunner:eq(DT(in_context, IND, keeping(nil)), "Explain in Context 📄🔍")
    TestRunner:eq(DT(no_web, IND, keeping("smart_retrieval")), "Explain in Context 📄🔍🌐", "another action asks")
    TestRunner:eq(DT(in_context, IND, keeping("full_text", { usable = { book_text = true } })), "Explain in Context 📄")
    -- Quick turns the search off in what the popup starts on, never one that is kept
    in_context.accept_quick_answer = true
    TestRunner:eq(DT(in_context, IND, keeping("smart_retrieval", { quick_on = true, quick_tools_strip = true })),
        "Explain in Context 🔍⚡")
    -- an action that cannot search shows the text's mark whatever the place says
    TestRunner:eq(DT({ text = "Key Arguments", context = "book", use_book_text = true, source_selection = true },
        IND, { book_search = true, book_gather = true, can_pick_source = true }), "Key Arguments 📄")
    -- Any other action flagged for the search (one of custom_actions.lua) has
    -- no row to pick it in: a direct tap gathers silently where the book's
    -- text is on Allow (book_gather), and the input window never does (it
    -- hands book_search alone)
    local book_action = { text = "B", context = "book", use_book_text = true, smart_retrieval = true }
    TestRunner:eq(DT(book_action, IND, { book_search = true }), "B 📄", "the input window, or the text on Ask")
    TestRunner:eq(DT(book_action, IND, { book_search = true, book_gather = true }), "B 🔍", "a direct tap gathers")
    local needs = { text = "N", context = "highlight", use_book_text = true, smart_retrieval = true,
        requires = { "book_text" } }
    TestRunner:eq(DT(needs, IND, { book_search = true }), "N 📄")
    TestRunner:eq(DT(needs, IND, { book_search = true, book_gather = true }), "N 🔍", "a direct tap gathers")
    -- with a popup the pick stands: a passage's action that requires the whole
    -- text has no search row in it, and a book action's popup has none at all
    local needs_popup = { text = "P", context = "highlight", use_book_text = true, smart_retrieval = true,
        source_selection = true, requires = { "book_text" } }
    TestRunner:eq(DT(needs_popup, IND, { book_search = true, book_gather = true, can_pick_source = true }), "P 📄")
    local book_popup = { text = "Q", context = "book", use_book_text = true, smart_retrieval = true,
        source_selection = true }
    TestRunner:eq(DT(book_popup, IND, { book_search = true, book_gather = true, can_pick_source = true }), "Q 📄")
    -- a saved summary, analysis or X-Ray of the book counts as its text
    TestRunner:eq(DT({ text = "S", use_summary_cache = true }, IND), "S 📄")
    TestRunner:eq(DT({ text = "X", use_xray_cache = true }, IND), "X 📄")
end)

-- The action's half of "does this run search" (B974): one function for the
-- popup's row, the default of a run nobody picked for, the marks and the hold
-- menu's line.
TestRunner:test("offersBookSearch: a passage's action with the popup, flagged, that does not require the text", function()
    local O = ActionService.offersBookSearch
    local function searching(fields)
        local action = { context = "highlight", use_book_text = true, source_selection = true, smart_retrieval = true }
        for key, value in pairs(fields or {}) do action[key] = value end
        return action
    end
    TestRunner:eq(O(searching()), true)
    TestRunner:eq(O(searching({ context = "both" })), true)
    TestRunner:eq(O(searching({ context = "highlight+general" })), true, "for selected text and typed questions")
    TestRunner:eq(O(searching({ context = "general", original_context = "highlight" })), true,
        "the context the action was written for")
    TestRunner:eq(O(searching({ smart_retrieval = false })), false, "not flagged")
    TestRunner:eq(O(searching({ source_selection = false })), false, "no popup to pick it in")
    TestRunner:eq(O(searching({ context = "book" })), false, "a book action's popup has no search row")
    TestRunner:eq(O(searching({ requires = { "book_text" } })), false, "it requires the whole text")
    TestRunner:eq(O(searching({ use_book_text = false })), false, "the text is switched off on the action")
    TestRunner:eq(O(searching({ prompt = "Explain {highlighted_text}. {document_context_section}" })), true)
    TestRunner:eq(O(searching({ prompt = "Explain {highlighted_text}. {book_text_section}" })), false,
        "a prompt with no place for what a search finds")
    TestRunner:eq(O(nil), false)
    -- the two built-ins that offer it, and the third passage action that does not
    local Actions = require("koassistant.prompts.actions")
    TestRunner:eq(O(Actions.getById("explain_in_context")), true)
    TestRunner:eq(O(Actions.getById("analyze_in_context")), true)
    TestRunner:eq(O(Actions.getById("thematic_connection")), false)
    -- and no shipped action is in the silent family (a flag without the popup)
    for _idx, list in pairs({ Actions.highlight or {}, Actions.book or {}, Actions.library or {},
            Actions.general or {}, Actions.special or {} }) do
        for _id, action in pairs(list) do
            if type(action) == "table" and action.smart_retrieval == true then
                TestRunner:eq(O(action), true, tostring(action.id) .. " is flagged and offers the search")
            end
        end
    end
end)

TestRunner:test("the Quick mark, and the book's mark under Quick (2026-10-20)", function()
    local takes = { text = "A", context = "highlight", use_book_text = true, accept_quick_answer = true,
        source_selection = true, smart_retrieval = true }
    local plain = { text = "B", context = "highlight", use_book_text = true, source_selection = true,
        smart_retrieval = true }
    TestRunner:has(DT(takes, IND, { quick_on = true }), "⚡")
    TestRunner:hasnt(DT(plain, IND, { quick_on = true }), "⚡")
    TestRunner:hasnt(DT(takes, IND, { quick_on = false }), "⚡")
    -- the preset turns the search off for an action that takes it (its popup
    -- opens with the text picked): the text's mark alone
    local on = { quick_on = true, book_search = true, quick_tools_strip = true, can_pick_source = true }
    TestRunner:eq(DT(takes, IND, on), "A 📄⚡")
    TestRunner:eq(DT(plain, IND, on), "B 📄🔍")
    -- and the silent gather of an action without the popup follows the preset too
    local silent = { text = "C", context = "book", use_book_text = true, accept_quick_answer = true,
        smart_retrieval = true }
    TestRunner:eq(DT(silent, IND, { quick_on = true, book_gather = true, quick_tools_strip = true }), "C 📄⚡")
    TestRunner:eq(DT(silent, IND, { quick_on = true, book_gather = true, quick_tools_strip = false }), "C 🔍⚡")
end)

-- The six marks for the reader's own data follow Privacy & Data at a place
-- where a tap runs the action: a kind set to Never goes into no request, so
-- it carries no mark (on Ask the run asks first: the mark stays).
TestRunner:test("a kind Privacy & Data holds back carries no mark", function()
    local all = { text = "A", use_book_text = true, use_highlights = true, use_annotations = true,
        use_notebook = true, use_library = true, use_advanced_stats = true }
    TestRunner:eq(DT(all, IND), "A 📄📝📓📚📊", "no state handed in: what the action is built to use")
    local every = { book_text = true, highlights = true, annotations = true, notebook = true,
        book_list = true, habits = true }
    TestRunner:eq(DT(all, IND, { usable = every }), "A 📄📝📓📚📊")
    local function without(kind)
        local u = {}
        for k, v in pairs(every) do u[k] = v end
        u[kind] = false
        return DT(all, IND, { usable = u })
    end
    TestRunner:eq(without("book_text"), "A 📝📓📚📊")
    TestRunner:eq(without("annotations"), "A 📄🔖📓📚📊", "notes held back: the highlights go without them")
    TestRunner:eq(without("notebook"), "A 📄📝📚📊")
    TestRunner:eq(without("book_list"), "A 📄📝📓📊")
    TestRunner:eq(without("habits"), "A 📄📝📓📚")
    TestRunner:eq(DT(all, IND, { usable = { book_text = false, highlights = false, annotations = false,
        notebook = false, book_list = false, habits = false } }), "A")
    -- the search of the book needs the text too: the place says so (book_search is false there)
    TestRunner:eq(DT({ text = "E", context = "highlight", use_book_text = true, smart_retrieval = true }, IND,
        { book_search = false, usable = { book_text = false } }), "E")
end)

TestRunner:test("usableKinds: everything but Never, by the gates' own answer", function()
    local U = ActionService.usableKinds
    local u = U({}, "anthropic", nil)
    for _idx, kind in ipairs({ "book_text", "highlights", "annotations", "notebook", "book_list", "habits" }) do
        TestRunner:eq(u[kind], true, kind .. " on Ask, as shipped: the run asks, the mark stays")
    end
    u = U({ enable_book_text_extraction = "never", enable_library_scanning = "never" }, "anthropic", nil)
    TestRunner:eq(u.book_text, false)
    TestRunner:eq(u.book_list, false)
    TestRunner:eq(u.highlights, true)
    -- Never for highlights is Never for notes (the gates' pairing)
    u = U({ enable_highlights_sharing = "never", enable_annotations_sharing = true }, "anthropic", nil)
    TestRunner:eq(u.highlights, false)
    TestRunner:eq(u.annotations, false)
    -- a book's own Never beats an Allow for all books; its Allow beats a Never for all books
    u = U({ enable_book_text_extraction = true }, "anthropic", { book = { book_text = false } })
    TestRunner:eq(u.book_text, false)
    u = U({ enable_notebook_sharing = "never" }, "anthropic", { book = { notebook = true } })
    TestRunner:eq(u.notebook, true)
    -- the trusted column is the provider's
    u = U({ enable_book_text_extraction = "never", trusted_providers = { "ollama" } }, "ollama", nil)
    TestRunner:eq(u.book_text, true, "a trusted provider's column (Allow as shipped)")
    u = U({ enable_book_text_extraction = "never", trusted_providers = { "ollama" } }, "anthropic", nil)
    TestRunner:eq(u.book_text, false)
end)

-- The input window: a tap on an action that can search the book opens the
-- scope and source popup, which offers the text and the search and opens with
-- the search, as at every other door. The window's Text chip has no say in
-- either (B974, the maintainer's yes of 2026-12-24). The ends are pinned here
-- and run together in the real app.
TestRunner:test("the input window's marks for the book are what its source popup offers", function()
    local info = debug.getinfo(1, "S")
    local unit_dir = info.source:match("@?(.*)"):match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    local f = assert(io.open(plugin_dir .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a"); f:close()
    local block = src:match("local indicator_opts = {(.-)\n        }")
    assert(block, "the input dialog's indicator_opts block is found")
    TestRunner:has(block,
        "book_search = BookToolRunner.smartRetrievalAllowed(configuration, ui_instance, { offer = true }) == true,",
        "the row is offered (Ask counts, only Never hides it)")
    TestRunner:hasnt(block, "session_book_tools", "the Text chip is for what is typed")
    TestRunner:hasnt(block, "book_gather", "this window gathers for no action without a pick")
    TestRunner:hasnt(src, "source_popup = true", "the marks' old option for this window is gone")
    -- the popup is opened by ONE helper of this window, which asks the default
    -- with the window's Quick and Spoiler chips; nothing hands it the Text chip
    TestRunner:eq(select(2, src:gsub("\n        local function showSourcePopup%(is_hl, kept%)\n", "")), 1)
    TestRunner:eq(select(2, src:gsub("showSourcePopup%(", "")), 4, "its definition and the window's three calls")
    TestRunner:eq(select(2, src:gsub("[ {]tools = session_book_tools", "")), 0)
    TestRunner:hasnt(src, "opts.tools", "and the default reads none")
    TestRunner:has(src, "search_default = default ~= nil and default.search == true,")
    -- the default itself: the action's half, the place's half, Quick
    TestRunner:has(src, "    if opts.config and not on_book\n"
        .. "            and ActionServiceModule.offersBookSearch(action)\n"
        .. "            and BookToolRunner.smartRetrievalAllowed(opts.config, ui, { offer = true }) == true\n"
        .. "            and not quickToolsOff(action, features, opts.quick_on == true) then\n"
        .. "        search = true\n")
    -- and the popup preselects the search by exactly that
    local m = assert(io.open(plugin_dir .. "/main.lua", "r"))
    local main_src = m:read("*a"); m:close()
    TestRunner:has(main_src, 'or (smart_row_shown and smart_eligible and opts.search_default == true and "smart_retrieval")')
    TestRunner:eq(main_src:find("opts.session_tools", 1, true), nil,
        "the popup takes the default's answer, never a chip of its own")
    TestRunner:has(main_src, "local smart_row_shown = opts.for_highlight == true\n"
        .. '      and require("koassistant.prompts.action_service").offersBookSearch(action)')
    TestRunner:has(main_src,
        'require("koassistant.tools.book_tool_runner").smartRetrievalAllowed(target.config, self.ui, { offer = true })')
end)

-- What goes along with an action on a passage (Send with Every Request, or what
-- stands on the window's Scope button: B1072) is text of the book that the tap sends
TestRunner:test("a part of the text that goes along is marked as text", function()
    local explain = { text = "Explain", context = "highlight", prompt = "Explain {highlighted_text}" }
    local asked
    local function goes(answer) return function(action) asked = action; return answer end end
    TestRunner:eq(DT(explain, IND, {}), "Explain")
    TestRunner:eq(DT(explain, IND, { text_along = goes(true) }), "Explain 📄")
    TestRunner:eq(asked, explain, "asked of the action itself")
    TestRunner:eq(DT(explain, IND, { text_along = goes(false) }), "Explain")
    TestRunner:eq(DT(explain, IND, { text_along = goes(true), usable = { book_text = false } }), "Explain",
        "never beside a Never, and never crossed out: the action does without")
    -- one mark for all the text there is
    local recap = { text = "Recap", context = "book", use_book_text = true }
    TestRunner:eq(DT(recap, IND, { text_along = goes(true) }), "Recap 📄")
end)

-- The input window hands in what its Scope button has, for the actions a run of
-- which takes it (BookPart.takes: test_book_part.lua). The end is pinned here.
TestRunner:test("the input window's mark for it is its Scope button's", function()
    local info = debug.getinfo(1, "S")
    local unit_dir = info.source:match("@?(.*)"):match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    local f = assert(io.open(plugin_dir .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a"); f:close()
    local block = src:match("indicator_opts%.text_along = function%(action%)(.-)\n        end")
    assert(block, "the input window's own text_along is found")
    TestRunner:has(block, "_session_scope")
    TestRunner:has(block, 'require("koassistant.ui.book_part").takes(action)')
    TestRunner:has(block, "BookSettings.passageOfOpenBook(cf, ui_instance)", "words of another book's window have none")
end)

-- ── The crossed-out marks (B920) ────────────────────────────────────────────
-- A mark crossed out says: the action needs this and cannot have it here. Two
-- cases, a refused tap and a web search nothing here can do; nothing else is
-- crossed out, whatever is switched on. Never an empty box where the glyphs
-- cannot be drawn.

TestRunner:test("crossed out: refused, because the data it needs is on Never", function()
    local xray = { text = "X-Ray", context = "book", use_book_text = true, use_highlights = true,
        requires = { "book_text" }, accept_quick_answer = true }
    local never = { usable = { book_text = false }, effective_web_search = true, quick_on = true }
    TestRunner:eq(DT(xray, IND, never), "X-Ray " .. X.book_text, "that kind alone: nothing is sent, so nothing else is said")
    TestRunner:eq(DT(xray, IND, { usable = { book_text = true } }), "X-Ray 📄🔖", "on Ask or Allow the run goes")
    TestRunner:eq(DT(xray, IND), "X-Ray 📄🔖", "no state handed in: what it is built to use")
    TestRunner:eq(DT({ text = "N", requires = { "highlights" }, use_annotations = true }, IND,
        { usable = { highlights = false, annotations = false } }), "N " .. X.highlights)
    TestRunner:eq(DT({ text = "L", requires = { "library" }, use_library = true }, IND,
        { usable = { book_list = false } }), "L " .. X.library)
    -- the action's own switch for the data it needs, taken off: refused too
    TestRunner:eq(DT({ text = "X", requires = { "book_text" }, use_book_text = false }, IND, { usable = {} }),
        "X " .. X.book_text)
    -- a kind the action merely uses, on Never: the run goes without it, and no mark says so
    TestRunner:eq(DT({ text = "R", use_book_text = true, use_highlights = true }, IND,
        { usable = { book_text = false } }), "R 🔖")
end)

-- Until 2026-12-24 a chip of the chat window that was on and that an action
-- does not take was crossed out on its button, and so was what the Quick
-- preset turns off: with Web and Text on, the window's ten buttons carried
-- twenty marks, fifteen of them crossed out (the maintainer that day: "a glut
-- of icons", "maybe it should be mostly positive, and negative when something
-- the action wants is not available").
TestRunner:test("not crossed out: whatever is switched on and the action does not take", function()
    local all_on = { quick_on = true, book_search = true, effective_web_search = true }
    local plain = { text = "Explain", context = "highlight", enable_web_search = false }
    TestRunner:eq(DT(plain, IND, all_on), "Explain", "it takes none of the three: no mark")
    TestRunner:eq(DT({ text = "Connect", context = "highlight" }, IND, all_on), "Connect 🌐")
    TestRunner:eq(DT({ text = "T", accept_quick_answer = true, enable_web_search = false }, IND, all_on), "T ⚡")
    TestRunner:eq(DT({ text = "S", accept_quick_answer = true, use_response_caching = true, enable_web_search = false },
        IND, all_on), "S", "one that saves a result does not take the preset")
    TestRunner:eq(DT({ text = "K", context = "book", use_book_text = true, enable_web_search = false }, IND, all_on), "K 📄")
    -- a button that sends no request of its own
    TestRunner:eq(DT({ text = "Generate Image", local_handler = "image_gen" }, IND, all_on), "Generate Image")
    TestRunner:eq(DT({ text = "Model", menu_button = true, enable_web_search = false }, IND, all_on), "Model")
end)

TestRunner:test("not crossed out: what the Quick preset turns off for an action that takes it", function()
    local follows = { text = "A", accept_quick_answer = true }
    TestRunner:eq(DT(follows, IND, { quick_on = true, quick_web_strip = true, effective_web_search = true }), "A ⚡",
        "the preset's mark says it")
    TestRunner:eq(DT(follows, IND, { quick_on = true, quick_web_strip = false, effective_web_search = true }), "A 🌐⚡",
        "a preset that leaves web search alone")
    -- the search of the book: the text goes in its place
    local searches = { text = "E", context = "highlight", use_book_text = true, source_selection = true,
        smart_retrieval = true, accept_quick_answer = true }
    TestRunner:eq(DT(searches, IND, { quick_on = true, quick_tools_strip = true, book_search = true,
        can_pick_source = true }), "E 📄⚡")
    TestRunner:eq(DT(searches, IND, { quick_on = true, quick_tools_strip = false, book_search = true,
        can_pick_source = true }), "E 📄🔍⚡")
end)

TestRunner:test("where KOReader cannot draw them, no crossed-out mark and no empty box", function()
    MarkFont.ensure = function() return false end
    TestRunner:eq(DT({ text = "X-Ray", use_book_text = true, requires = { "book_text" } }, IND,
        { usable = { book_text = false } }), "X-Ray")
    TestRunner:eq(DT({ text = "Reviews", enable_web_search = true, use_highlights = true }, IND,
        { web_supported = false }), "Reviews 🔖", "the other marks stay")
    MarkFont.ensure = function() return true end
    -- and with the marks off the font is not asked for at all
    local asked = 0
    MarkFont.ensure = function() asked = asked + 1 return true end
    TestRunner:eq(DT({ text = "Reviews", enable_web_search = true }, {}, { web_supported = false }), "Reviews")
    TestRunner:eq(DT({ text = "Explain" }, IND, { effective_web_search = true }), "Explain 🌐")
    TestRunner:eq(asked, 0, "the font is touched by a crossed-out mark alone")
    MarkFont.ensure = function() return true end
end)

-- ── What an action does about the web, as a run really goes (one rule with the request) ──
-- An action that ships as Automatic never searches, but where a run is handled as research
-- (an action that says so) and when it answers from AI knowledge: the marks ask the same
-- rule. A Never holds in every run (B1198).

TestRunner:test("webRule and runsInResearch: the two rules", function()
    local W, R = ActionService.webRule, ActionService.runsInResearch
    TestRunner:eq(W({ enable_web_search = true }), "always")
    TestRunner:eq(W({}), "follows")
    TestRunner:eq(W({ enable_web_search = false }), "never")
    local AUTO = require("koassistant.prompts.action_fields").WEB_AUTOMATIC
    local paper = { enable_web_search = AUTO, doi_web_override = true }
    TestRunner:eq(W(paper), "never")
    TestRunner:eq(W(paper, { research = false }), "never")
    TestRunner:eq(W(paper, { research = true }), "follows")
    TestRunner:eq(W({ enable_web_search = AUTO }, { research = true }), "never", "one that does not say so")
    TestRunner:eq(W({ enable_web_search = AUTO }, { source = "ai_knowledge" }), "follows")
    for _idx, source in ipairs({ "full_text", "summary", "smart_retrieval" }) do
        TestRunner:eq(W({ enable_web_search = AUTO }, { source = source }), "never", source)
    end
    TestRunner:eq(W({ enable_web_search = false, doi_web_override = true }, { research = true, source = "ai_knowledge" }),
        "never", "a Never is one in every run")
    -- (for the words of its page)
    local E = ActionService.webExceptions
    local function exceptions(id)
        local e = E(require("koassistant.prompts.actions").getById(id))
        return tostring(e.paper) .. " " .. tostring(e.no_text)
    end
    TestRunner:eq(exceptions("thematic_connection"), "true true")
    TestRunner:eq(exceptions("explain_in_context"), "false true")
    TestRunner:eq(exceptions("xray"), "true false", "it is made from the text: no run without it")
    TestRunner:eq(W({ enable_web_search = true }, { research = true, source = "ai_knowledge" }), "always")
    -- Research: the shape set for an X-Ray, then the action's own value, then the text's
    TestRunner:eq(R({}, { research = true }), true)
    TestRunner:eq(R({}, { research = false }), false)
    TestRunner:eq(R({}, {}), false)
    TestRunner:eq(R(nil, { research = true }), true)
    TestRunner:eq(R({ research_mode = false }, { research = true }), false)
    TestRunner:eq(R({ research_mode = true }, { research = false }), true)
    TestRunner:eq(R({}, { research = false, xray_type = "academic" }), true)
    TestRunner:eq(R({ research_mode = true }, { research = true, xray_type = "fiction" }), false)
    -- an X-Ray nobody set the shape of is never a paper's, whatever a sign in the file says
    TestRunner:eq(R({}, { research = true, builds_xray = true }), false)
    TestRunner:eq(R({}, { research = true, builds_xray = true, xray_type = "academic" }), true)
end)

TestRunner:test("research: an action that searches there is marked", function()
    local paper = { text = "Key Arguments", context = "book", enable_web_search = "automatic", doi_web_override = true,
        use_book_text = true }
    local on_paper = { effective_web_search = true, research = { on = true } }
    TestRunner:eq(DT(paper, IND, on_paper), "Key Arguments 📄🌐")
    TestRunner:eq(DT(paper, IND, { effective_web_search = true, research = { on = false } }), "Key Arguments 📄")
    TestRunner:eq(DT(paper, IND, { effective_web_search = false, research = { on = true } }),
        "Key Arguments 📄", "it follows the reader's value: off")
    local passage = { text = "Theme", context = "highlight", enable_web_search = "automatic", doi_web_override = true }
    TestRunner:eq(DT(passage, IND, on_paper), "Theme 🌐", "a passage of a paper is a paper's too")
    passage.enable_web_search = false
    TestRunner:eq(DT(passage, IND, on_paper), "Theme", "a Never says nothing there: it does not search")
    -- the shape set for the X-Ray decides for the X-Ray, and for it alone
    local xray = { id = "xray", cache_as_xray = true, text = "X-Ray", context = "book", use_book_text = true,
        enable_web_search = "automatic", doi_web_override = true }
    local typed = function(t, on) return { effective_web_search = true, research = { on = on, xray_type = t } } end
    TestRunner:eq(DT(xray, IND, typed("academic", false)), "X-Ray 📄🌐")
    TestRunner:eq(DT(xray, IND, typed("fiction", true)), "X-Ray 📄")
    TestRunner:eq(DT(xray, IND, typed(nil, true)), "X-Ray 📄", "a DOI alone makes no paper's X-Ray")
    TestRunner:eq(DT(paper, IND, typed("academic", false)), "Key Arguments 📄")
end)

TestRunner:test("the book's text on Never: the source popup opens with AI knowledge, and that run may search", function()
    local ideas = { text = "Ideas", context = "book", enable_web_search = "automatic", use_book_text = true, source_selection = true }
    local function at(extra)
        local o = { effective_web_search = true, usable = { book_text = false }, can_pick_source = true }
        for k, v in pairs(extra or {}) do o[k] = v end
        return o
    end
    TestRunner:eq(DT(ideas, IND, at()), "Ideas 🌐")
    TestRunner:eq(DT(ideas, IND, at({ effective_web_search = false })), "Ideas")
    TestRunner:eq(DT(ideas, IND, at({ usable = { book_text = true } })), "Ideas 📄", "with the text it never searches")
    local passage = { text = "P", context = "highlight", enable_web_search = "automatic", use_book_text = true, source_selection = true }
    TestRunner:eq(DT(passage, IND, at()), "P 🌐")
    TestRunner:eq(DT(passage, IND, at({ can_pick_source = false })), "P", "words of another book: no popup, no source")
    ideas.requires = { "book_text" }
    TestRunner:eq(DT(ideas, IND, at()), "Ideas " .. X.book_text, "it needs the text: refused")
end)

-- The request's own lines, cut from dialogs.lua and run against what the
-- marks say, for every shipped action: the same word in every case
TestRunner:test("every shipped action: the web mark is what the request then does", function()
    local info = debug.getinfo(1, "S")
    local unit_dir = info.source:match("@?(.*)"):match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    local f = assert(io.open(plugin_dir .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a"); f:close()
    local function cut(from_text, to_text, pos)
        local a = assert(src:find(from_text, pos, true), "not found: " .. from_text)
        local b = assert(src:find(to_text, a, true), "not found: " .. to_text)
        return src:sub(a, b + #to_text - 1)
    end
    local hpp = assert(src:find("\nhandlePredefinedPrompt = function(", 1, true))
    local mode = cut('    local research_mode_active = require("koassistant.prompts.action_service").runsInResearch(prompt, {\n',
        "\n    })\n", hpp)
    local lift = cut("    if prompt.enable_web_search ~= nil\n", "\n        prompt.enable_web_search = nil\n    end\n", hpp)
    local request = assert((loadstring or load)(
        "return function(prompt, context, per_book_ds, config, xray_dials, xray_type, source_mode)\n"
        .. mode .. lift .. "    return prompt.enable_web_search\nend"))()
    local Actions = require("koassistant.prompts.actions")
    local checked, lifted, never = 0, 0, 0
    for _ctx, list in pairs({ Actions.highlight, Actions.book, Actions.library, Actions.general, Actions.special }) do
        for _id, action in pairs(list or {}) do
            if type(action) == "table" and not action.local_handler and not action.menu_button then
                for _i, research in ipairs({ false, true }) do
                    for _j, text in ipairs({ true, false }) do
                        local needs_text = false
                        for _k, r in ipairs(action.requires or {}) do needs_text = needs_text or r == "book_text" end
                        if text or not needs_text then
                            -- what the source popup opens with (AskGPT:_showUnifiedActionPopup)
                            local source = action.source_selection and (text and "full_text" or "ai_knowledge") or nil
                            local flag = request(action, action.context, nil,
                                { features = { work_type = research and "paper" or nil } },
                                action.id == "xray" and action.cache_as_xray, nil, source)
                            local searches = flag == true or flag == nil
                            local label = DT(action, IND, { effective_web_search = true,
                                usable = { book_text = text }, can_pick_source = true,
                                research = { on = research } })
                            local name = tostring(action.id) .. " research=" .. tostring(research) .. " text=" .. tostring(text)
                                .. ": " .. label
                            -- (research is about a book: the request drops it elsewhere, and no such action asks for it)
                            TestRunner:eq(label:find("🌐", 1, true) ~= nil, searches, name)
                            checked = checked + 1
                            if action.enable_web_search == "automatic" and searches then lifted = lifted + 1 end
                            -- a Never the reader picks for it holds in the same run, and shows
                            local mine = {}
                            for k, v in pairs(action) do mine[k] = v end
                            mine.enable_web_search = false
                            TestRunner:eq(request(mine, action.context, nil,
                                { features = { work_type = research and "paper" or nil } },
                                action.id == "xray" and action.cache_as_xray, nil, source), false, name .. ", on Never")
                            TestRunner:eq(DT(mine, IND, { effective_web_search = true,
                                usable = { book_text = text }, can_pick_source = true,
                                research = { on = research } }):find("🌐", 1, true), nil, name .. ", on Never")
                            never = never + 1
                        end
                    end
                end
            end
        end
    end
    TestRunner:eq(checked > 150, true, "every action in every case (" .. checked .. ")")
    TestRunner:eq(lifted > 15, true, "the lifted cases are among them (" .. lifted .. ")")
    TestRunner:eq(never, checked)
end)

TestRunner:test("every shipped action: a crossed-out mark is a need the place cannot meet, and nothing else", function()
    local Actions = require("koassistant.prompts.actions")
    local function crossedIn(label)
        local names = {}
        for name, glyph in pairs(X) do
            if label:find(glyph, 1, true) then names[#names + 1] = name end
        end
        table.sort(names)
        return table.concat(names, ",")
    end
    local NEEDS = { book_text = "book_text", highlights = "highlights", library = "library" }
    local everything = { effective_web_search = true, quick_on = true, quick_web_strip = true, quick_tools_strip = true,
        book_search = true, book_gather = true, can_pick_source = true, research = { book = true, passage = true } }
    local nothing = { effective_web_search = false, web_supported = false, usable = { book_text = false, highlights = false,
        annotations = false, notebook = false, book_list = false, habits = false } }
    local refused, no_web, bare = 0, 0, 0
    for _ctx, list in pairs({ Actions.highlight, Actions.book, Actions.library, Actions.general, Actions.special }) do
        for _id, action in pairs(list or {}) do
            if type(action) == "table" then
                local id = tostring(action.id)
                TestRunner:eq(crossedIn(DT(action, IND, everything)), "", id .. ": all switched on, nothing on Never")
                local needs = {}
                for _i, r in ipairs(action.requires or {}) do
                    if NEEDS[r] then needs[#needs + 1] = NEEDS[r] end
                end
                table.sort(needs)
                local own = action.provider ~= nil or action.model ~= nil or action.model_tier ~= nil
                local want = table.concat(needs, ",")
                if #needs > 0 then refused = refused + 1
                elseif action.enable_web_search == true and not own and not action.local_handler then
                    want = "web"
                    no_web = no_web + 1
                else
                    bare = bare + 1
                end
                TestRunner:eq(crossedIn(DT(action, IND, nothing)), want, id .. ": all on Never, no web search here")
            end
        end
    end
    TestRunner:eq(refused > 5 and no_web > 2 and bare > 20, true,
        string.format("each case is among them (%d refused, %d without web, %d with no mark)", refused, no_web, bare))
end)

-- ── The marks' state where an action is tapped outside the input window ─────
-- (B920's first step: the highlight menu, KOReader's lookup windows, the
-- dictionary popup, Quick Actions and the file browser showed the global web
-- switch alone and never the Quick mark; a tap there runs with the book's own
-- values over the defaults)

local OPTS = ActionService.tapIndicatorOpts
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
    TestRunner:eq(DT(follows, on(), o), "Connect 🌐", "and the button says so")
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
    -- an action that always searches: crossed out where nothing can search
    local o = OPTS(plugin(OPEN), on({ provider = "mistral" }))
    TestRunner:eq(o.web_supported, false)
    TestRunner:eq(DT({ text = "Fact Check", enable_web_search = true }, on(), o), "Fact Check " .. X.web)
    TestRunner:eq(DT({ text = "Connect" }, on({ enable_web_search = true }), o), "Connect",
        "one that follows the setting asked for nothing here")
    o = OPTS(plugin(OPEN), on())
    TestRunner:eq(o.web_supported, true)
    TestRunner:eq(DT({ text = "Fact Check", enable_web_search = true }, on(), o), "Fact Check 🌐")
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
    TestRunner:eq(DT({ text = "Connect" }, on(), o), "Connect 🌐", "which the other one still does")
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
    -- the tool runner is asked twice: whether a run can search (everything
    -- but Never: on Ask the run asks first, then searches; B974), and whether
    -- a tap gathers with no question (the book's text on Allow)
    local asked = {}
    local offer_answer, standing_answer = true, true
    BookToolRunner.smartRetrievalAllowed = function(config, ui, opts)
        asked[#asked + 1] = { config = config, ui = ui, opts = opts }
        tools_asked = asked[#asked]
        if opts and opts.offer then return offer_answer end
        return standing_answer
    end
    local o = OPTS(p, features)
    TestRunner:eq(o.book_search, true)
    TestRunner:eq(o.book_gather, true)
    TestRunner:eq(#asked, 2)
    TestRunner:eq(asked[1].opts and asked[1].opts.offer, true, "the search: offered, the question comes at the run")
    TestRunner:eq(asked[2].opts, nil, "the silent gather: the strict gate")
    for _idx, a in ipairs(asked) do
        TestRunner:eq(a.ui, p.ui)
        TestRunner:eq(a.config.provider, "anthropic", "judged for the run's provider")
        TestRunner:eq(a.config.features, features, "with the settings' own features, never the shared run copy")
    end
    local in_context = { text = "Explain in Context", context = "highlight", use_book_text = true,
        source_selection = true, smart_retrieval = true }
    local own_book_action = { text = "My Search", context = "book", use_book_text = true, smart_retrieval = true }
    TestRunner:eq(DT(in_context, features, o), "Explain in Context 📄🔍", "the tap's popup offers both")
    TestRunner:eq(DT(own_book_action, features, o), "My Search 🔍", "and a flagged action with no popup gathers")
    -- the book's text on Ask: the run asks, then searches; nothing gathers unasked
    standing_answer = false
    o = OPTS(p, features)
    TestRunner:eq(o.book_search, true)
    TestRunner:eq(o.book_gather, false)
    TestRunner:eq(DT(in_context, features, o), "Explain in Context 📄🔍",
        "on Ask the run asks first, whichever is picked")
    TestRunner:eq(DT(own_book_action, features, o), "My Search 📄", "no silent gather on Ask: its text, after the question")
    -- the text on Never, or a model without tools
    offer_answer = false
    o = OPTS(p, features)
    TestRunner:eq(o.book_search, false)
    TestRunner:eq(DT(in_context, features, o), "Explain in Context 📄")
    offer_answer, standing_answer, asked, tools_asked = true, true, {}, nil
    TestRunner:eq(OPTS(plugin(nil), features, OTHER).book_search, false,
        "the file browser: no open book to search")
    local other = OPTS(plugin(OPEN), features, OTHER)
    TestRunner:eq(other.book_search, false, "buttons about another book than the open one")
    TestRunner:eq(other.book_gather, false)
    TestRunner:eq(tools_asked, nil, "and the tool runner is not asked for them")
    TestRunner:eq(OPTS(plugin(OPEN), features, OPEN).book_search, true, "the open book, named")
    -- (the file's stand-in again, for the tests below)
    BookToolRunner.smartRetrievalAllowed = function(config, ui, opts)
        tools_asked = { config = config, ui = ui, opts = opts }
        return tools_answer
    end
end)

TestRunner:test("the menus' marks follow Privacy & Data: a kind set to Never is not marked", function()
    local recap = { text = "Recap", context = "book", use_book_text = true, use_highlights = true }
    local o = OPTS(plugin(OPEN), on())
    TestRunner:eq(o.usable.book_text, true, "Ask, as shipped")
    TestRunner:eq(DT(recap, on(), o), "Recap 📄🔖")
    local never = on({ enable_book_text_extraction = "never" })
    o = OPTS(plugin(OPEN), never)
    TestRunner:eq(o.usable.book_text, false)
    TestRunner:eq(DT(recap, never, o), "Recap 🔖")
    never = on({ enable_book_text_extraction = "never", enable_highlights_sharing = "never" })
    TestRunner:eq(DT(recap, never, OPTS(plugin(OPEN), never)), "Recap")
end)

TestRunner:test("research, an X-Ray's shape and the source popup, as a tap in a menu finds them", function()
    local paper = { text = "Key Arguments", context = "book", enable_web_search = "automatic", doi_web_override = true }
    local features = on({ enable_web_search = true })
    BOOKS = { [OPEN] = {} }
    local o = OPTS(plugin(OPEN), features)
    TestRunner:eq(o.research.on, false)
    TestRunner:eq(o.can_pick_source, true, "buttons about the open book")
    TestRunner:eq(DT(paper, features, o), "Key Arguments")
    for _idx, book in ipairs({ { koassistant_book_type = "paper" }, { koassistant_book_research_mode = true } }) do
        BOOKS = { [OPEN] = book }
        o = OPTS(plugin(OPEN), features)
        TestRunner:eq(o.research.on, true)
        TestRunner:eq(o.research.xray_type, "academic", "Research Mode set before texts had a Type is a paper")
        TestRunner:eq(DT(paper, features, o), "Key Arguments 🌐", "a paper: it searches, and says so")
    end
    -- a DOI an earlier run found: research, but no paper's X-Ray
    BOOKS = { [OPEN] = { koassistant_doi = "10.1000/182" } }
    o = OPTS(plugin(OPEN), features)
    TestRunner:eq(o.research.on, true)
    TestRunner:eq(o.research.xray_type, nil)
    BOOKS = { [OPEN] = { koassistant_doi = false } }
    TestRunner:eq(OPTS(plugin(OPEN), features).research.on, false, "looked for and not found")
    for _idx, value in ipairs({ { "koassistant_book_research_mode", false }, { "koassistant_book_type", "book" } }) do
        BOOKS = { [OPEN] = { koassistant_doi = "10.1000/182", [value[1]] = value[2] } }
        TestRunner:eq(OPTS(plugin(OPEN), features).research.on, false, "the book's own value beats its DOI: " .. value[1])
    end
    BOOKS = {}
    TestRunner:eq(OPTS(plugin(OPEN), on({ work_type = "paper" })).research.on, true, "for all books")
    TestRunner:eq(OPTS(plugin(OPEN), on({ research_mode = true })).research.on, true, "for all books, set before")
    TestRunner:eq(OPTS(plugin(OPEN), on({ xray_default_type = "academic" })).research.xray_type, "academic")
    TestRunner:eq(OPTS(plugin(OPEN), features, OTHER).can_pick_source, false, "another book: no source popup")
    TestRunner:eq(OPTS(plugin(nil), features).can_pick_source, false, "no book open")
    BOOKS = {}
end)

TestRunner:test("Send with Every Request in the menus: on the actions about a passage, in the book it is set for", function()
    local explain = { text = "Explain", context = "highlight", prompt = "Explain {highlighted_text}" }
    local overview = { text = "Overview", context = "book", prompt = "On {title}" }
    local searching = { text = "In Context", context = "highlight", use_book_text = true, source_selection = true }
    local word = { text = "Define", context = "highlight", dictionary_action = true, prompt = "Define {highlighted_text}" }
    local function open(value)
        local p = plugin(OPEN)
        p.ui.document.info = { number_of_pages = 100 }
        p.ui.document.getXPointer = function() return "xp" end
        p.ui.document.getPageFromXPointer = function() return 40 end
        p.ui.document.getCurrentPage = function() return 40 end
        p.ui.view = { view_mode = "page", state = { page = 40 } }
        p.ui.doc_settings = value and { readSetting = function(_self, key)
            return key == "koassistant_book_text_along" and value or nil
        end } or nil
        return p
    end
    local function has_it(o, action) return o.text_along and o.text_along(action) == true end
    local o = OPTS(open(), on())
    TestRunner:eq(has_it(o, explain), false, "as shipped: nothing goes along")
    local features = on({ text_along = "to_position" })
    o = OPTS(open(), features)
    TestRunner:eq(has_it(o, explain), true)
    TestRunner:eq(DT(explain, features, o), "Explain 📄")
    TestRunner:eq(has_it(o, overview), false, "an action on the book itself takes none")
    TestRunner:eq(has_it(o, searching), false, "one with a source of its own takes that")
    TestRunner:eq(has_it(o, word), false, "a word's lookup takes none")
    -- a book's own value over the one for all books
    TestRunner:eq(has_it(OPTS(open("none"), features), explain), false)
    TestRunner:eq(has_it(OPTS(open("to_position"), on()), explain), true)
    TestRunner:eq(has_it(OPTS(open("to_position"), on({ enable_book_text_extraction = "never" })), explain), false,
        "the text on Never")
    -- another book's buttons, and no book open
    TestRunner:eq(has_it(OPTS(open(), features, OTHER), explain), false)
    TestRunner:eq(has_it(OPTS(plugin(nil), features), explain), false)
    -- a list of actions with no book open: as in one, by the setting for all books
    local LIST = ActionService.listIndicatorOpts
    TestRunner:eq(has_it(LIST(plugin(nil), features), explain), true)
    TestRunner:eq(has_it(LIST(plugin(nil), on()), explain), false)
    TestRunner:eq(has_it(LIST(plugin(nil), features), overview), false)
end)

-- A list that names actions and runs none (Manage Actions, a menu's editor, a
-- bypass picker) had a rule of its own until 2026-12-24: what the action is
-- built to use. Explain in Context was 📄 there and 🔍 in the menu itself.
TestRunner:test("a list that only names actions: the menus' own state, with no book open as in one", function()
    local LIST = ActionService.listIndicatorOpts
    TestRunner:eq(LIST(plugin(OPEN), {}), nil, "marks off: nothing is read")
    local features = on({ enable_web_search = true, enable_highlights_sharing = "never" })
    BOOKS = { [OPEN] = { koassistant_book_web_search = false, koassistant_book_quick_answer = true } }
    tools_answer = true
    local function same(a, b, path)
        for k, v in pairs(a) do
            if type(v) == "table" then same(v, b[k], path .. k .. ".")
            elseif type(v) == "function" then TestRunner:eq(type(b[k]), "function", path .. tostring(k))
            else TestRunner:eq(b[k], v, path .. tostring(k)) end
        end
    end
    local menu, list = OPTS(plugin(OPEN), features), LIST(plugin(OPEN), features)
    same(menu, list, "a book open: ")
    same(list, menu, "and the other way round: ")
    TestRunner:eq(list.effective_web_search, false, "the open book's own value")
    -- no book open: the settings for all books, and the search as in an open book
    local answer, why = false, "no_book"
    BookToolRunner.smartRetrievalAllowed = function() return answer, why end
    local in_context = { text = "Explain in Context", context = "highlight", use_book_text = true,
        source_selection = true, smart_retrieval = true }
    local o = LIST(plugin(nil), features)
    TestRunner:eq(o.effective_web_search, true)
    TestRunner:eq(o.book_search, true, "all that is missing is the open book")
    TestRunner:eq(o.can_pick_source, true)
    TestRunner:eq(DT(in_context, features, o), "Explain in Context 📄🔍🌐", "as the highlight menu shows it in a book")
    TestRunner:eq(OPTS(plugin(nil), features).book_search, false, "a tap with no book open searches nothing")
    -- a source kept for the action in all books: what a tap takes in one
    in_context.id = "explain_in_context"
    local function kept(source) return on({ enable_web_search = false, action_sources = { explain_in_context = source } }) end
    TestRunner:eq(DT(in_context, on(), LIST(plugin(nil), kept("smart_retrieval"))), "Explain in Context 🔍")
    TestRunner:eq(DT(in_context, on(), LIST(plugin(nil), kept("full_text/full"))), "Explain in Context 📄")
    TestRunner:eq(DT(in_context, on(), LIST(plugin(nil), kept(nil))), "Explain in Context 📄🔍")
    why = "provider"
    TestRunner:eq(DT(in_context, on(), LIST(plugin(nil), kept("smart_retrieval"))), "Explain in Context 📄",
        "a search the reader's model cannot make: the popup would open")
    why = "no_book"
    for _idx, reason in ipairs({ "provider", "consent" }) do
        why = reason
        TestRunner:eq(LIST(plugin(nil), features).book_search, false, "it could not search in a book either: " .. reason)
    end
    BookToolRunner.smartRetrievalAllowed = function(config, ui, opts)
        tools_asked = { config = config, ui = ui, opts = opts }
        return tools_answer
    end
    tools_answer = false
    BOOKS = {}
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

-- Every place hands the marks their state, the lists that only name actions
-- too; one that hands none says why on the line above
TestRunner:test("every call of getActionDisplayText hands in the state, or says why not", function()
    local info = debug.getinfo(1, "S")
    local unit_dir = info.source:match("@?(.*)"):match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    local list = assert(io.popen('cd "' .. plugin_dir .. '" && ls main.lua && find koassistant -name "*.lua" | LC_ALL=C sort'))
    local with_state, static, bad = 0, 0, {}
    for file in list:lines() do
        -- (not the function's own file)
        if file ~= "koassistant/prompts/action_service.lua" then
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
    TestRunner:eq(with_state, 16, "nine places a tap runs an action (the input window's two, the highlight menu and the "
        .. "menu on a picture of the page in one, action_buttons.lua, the lookup window on both KOReader APIs and once a "
        .. "model is picked in it, an action's tile on a panel, the file browser, the dictionary popup) and seven lists that "
        .. "name them (the action manager's six, the one both bypasses pick from); a new one changes this count")
    TestRunner:eq(static, 2, "the lookup window's chat button, on both KOReader APIs: no request of its own")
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
    TestRunner:has(block, "effective_web_search = session_web_search == true and can_search,")
    TestRunner:has(block, "web_supported = can_search,")
    TestRunner:has(src, "local can_search = ConfigHelper:supportsWebSearch(configuration) == true\n"
        .. "        local indicator_opts = {")
end)

MarkFont.ensure = kept_ensure

print("")
print(string.rep("-", 50))
print(string.format("  Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
print(string.rep("-", 50))
return TestRunner.failed == 0
