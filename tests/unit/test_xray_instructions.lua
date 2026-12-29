-- Unit and flow tests for the reader's own instructions for a book's X-Ray
-- (B979): the words around them and where they stand in each request, the value
-- and its limit, the box with its line about small models, and what an X-Ray
-- keeps of them.
--
-- Run: lua tests/unit/test_xray_instructions.lua  (or lua tests/run_tests.lua --unit)

local plugin_dir
local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")

local Actions = require("koassistant.prompts.actions")
local BookSettings = require("koassistant.books.book_settings")
local ModelLists = require("koassistant.request.model_lists")
local XrayEntry = require("koassistant.xray.xray_entry")
local XrayParser = require("koassistant.xray.xray_parser")
local XrayUpdate = require("koassistant.xray.xray_update")
local Recorder = require("ui_recorder")
local TestRunner = require("test_runner"):new()
local eq = function(...) return TestRunner:assertEqual(...) end
local ok = function(...) return TestRunner:assertTrue(...) end

print("Running: test_xray_instructions")

local KEY = BookSettings.KEY_XRAY_INSTRUCTIONS
local NOTE = "Names as {title} has them, 100%1; Q's own."

-- ------------------------------------------------------------- the requests
print("\n  [the words, and where they stand in a request]")

-- (that of test_xray_update.lua: the measured words are kept by such sums)
local function sum(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
    return #text .. ":" .. string.format("%.0f", h)
end

TestRunner:test("the words are the measured ones", function()
    -- A test that fails here says: a word has changed. That changes what the
    -- models make of a note, so it is measured first
    eq(sum(Actions.withXrayInstructions("", "", "create"):sub(3)), "284:4135008973", "a first build")
    eq(sum(Actions.withXrayInstructions("", "", "step"):sub(3)), "657:1483554530", "an update entry by entry")
    eq(sum(Actions.withXrayInstructions("", "", "update"):sub(3)), "284:4135008973",
        "an update the older way: no word about listed entries, whose keys its answer does not have")
end)

-- Every shape a create prompt has, and how the paragraphs around the note begin
local REFERENCE = "people,places,ideas,terms"
local function shapes()
    local x = Actions.book.xray
    local reference = Actions.buildXrayCategoryPrompt(REFERENCE, "partial")
    return {
        { "up to a position", x.prompt, "CRITICAL: ", "Base the X-Ray on ", 2 },
        { "a whole work", x.complete_prompt, "Output ONLY valid JSON", "Base the X-Ray on ", 2 },
        { "a paper up to a position", x.doi_prompt, "CRITICAL: ", "If web search is ", 0 },
        { "a whole paper", x.doi_complete_prompt, "Output ONLY valid JSON", "If web search is ", 0 },
        { "some categories", reference, "CRITICAL: ", "Base the X-Ray on ", 2 },
        { "some categories, a whole work", Actions.buildXrayCategoryPrompt(REFERENCE, "complete"),
            "Output ONLY valid JSON", "Base the X-Ray on ", 2 },
        { "no places", Actions.buildXrayCategoryPrompt("people", "partial"), "CRITICAL: ", "Base the X-Ray on ", 0 },
        { "a section", Actions.buildSectionXrayPrompt("Part 1", "pp 1-20"), "Output ONLY valid JSON", "Base the X-Ray on ", 2 },
        { "a paper's section", Actions.buildSectionXrayPrompt("Part 1", "pp 1-20", true),
            "Output ONLY valid JSON", "If web search is ", 0 },
        { "asking for opening sentences", Actions.xrayPromptWithOpenings(reference), "CRITICAL: ", "Base the X-Ray on ", 2 },
        { "with an introduction", Actions.xrayPromptWithOpenings(reference) .. Actions.XRAY_INTRO_CLAUSE,
            "CRITICAL: ", "Base the X-Ray on ", 2 },
        { "at the work's end", Actions.xrayPromptAtEnd(reference), "CRITICAL: ", "Base the X-Ray on ", 2 },
    }
end
local PARAGRAPH = "\n\nThe reader's note for this X-Ray."

TestRunner:test("in a first build it follows the closing rules, whatever shape the build has", function()
    for _idx, s in ipairs(shapes()) do
        local label, prompt, before, after, places = s[1], s[2], s[3], s[4], s[5]
        local message = Actions.withXrayInstructions(Actions.xrayActionForInstructions({ prompt = prompt }).prompt, NOTE, "create")
        local from = message:find(PARAGRAPH, 1, true)
        ok(from ~= nil and not message:find(PARAGRAPH, from + 2, true), label .. ": once")
        local head = message:sub(1, from - 1):match("\n\n([^\n].-)$")
        while head:find("\n\n", 1, true) do head = head:match("\n\n(.*)$") end
        eq(head:sub(1, #before), before, label .. ": the paragraph before it")
        local to = message:find("\n\n", from + 2, true)
        eq(message:sub(to + 2, to + 1 + #after), after, label .. ": the paragraph behind it")
        eq(message:sub(1, to - 1):sub(-#NOTE - 11), "\nThe note: " .. NOTE, label .. ": a brace and a percent sign stay as typed")
        -- a place is shown with a field for another name; nothing else of the prompt changes
        local rest, n = (message:sub(1, from - 1) .. message:sub(to))
            :gsub('("name": "Place Name",\n)      "aliases": %["Alternate Name"%],\n', "%1")
        eq(n, places, label .. ": places with a field for another name")
        eq(rest, prompt, label .. ": and all the rest is the prompt as it was")
    end
end)

TestRunner:test("a create prompt of the reader's own has it as its last paragraph", function()
    local own = Actions.xrayActionForInstructions({ prompt = "Tell me who is in {title}.\n\nBe short.", id = "xray" })
    eq(Actions.withXrayInstructions(own.prompt, NOTE, "create"),
        "Tell me who is in {title}.\n\nBe short." .. Actions.withXrayInstructions("", NOTE, "create"))
    eq(own.id, "xray", "the action's own fields go along")
end)

TestRunner:test("the action itself is never written to", function()
    local x = Actions.book.xray
    local before = x.prompt
    local copy = Actions.xrayActionForInstructions(x)
    ok(copy ~= x and x.prompt == before and copy.prompt ~= before)
    eq(copy.update_prompt, x.update_prompt)
end)

TestRunner:test("a book whose text holds the place's sign does not get the note", function()
    local sign = Actions.xrayActionForInstructions({ prompt = "" }).prompt:match("@@.-@@")
    local message = Actions.withXrayInstructions("The text:\n\n" .. sign .. "\n\nEnd.\n\n" .. sign .. "\n\nLast.", "N", "create")
    ok(message:find("^The text:\n\n" .. sign .. "\n\nEnd%.\n\nThe reader's note") ~= nil, message)
    ok(message:find("The note: N\n\nLast%.$") ~= nil, message)
end)

TestRunner:test("an update has it as its very last paragraph", function()
    for _idx, kind in ipairs({ "step", "update" }) do
        local message = Actions.withXrayInstructions("ALL OF IT", NOTE, kind)
        ok(message:sub(1, 9 + #PARAGRAPH) == "ALL OF IT" .. PARAGRAPH and message:sub(-#NOTE - 11) == "\nThe note: " .. NOTE, kind)
        eq(message:find("A listed entry that does not have it yet", 1, true) ~= nil, kind == "step", kind .. ": listed entries")
    end
end)

-- What the request's assembly does with them: dialogs.lua's own lines
TestRunner:test("a request without instructions is the one of before, byte for byte; with some, each kind gets its own", function()
    local f = assert(io.open(plugin_dir .. "/koassistant/ui/dialogs.lua", "r"))
    local src = f:read("*a")
    f:close()
    local from = assert(src:find("    if xray_dials then\n        message_data._xray_instructions = ", 1, true), "where they are read")
    local last = 'or message_data._xray_step and "step" or "update")\n    end\n'
    local _s, to = src:find(last, from, true)
    ok(to ~= nil, "where they enter the message")
    local run = assert((loadstring or load)("local xray_dials, message_data, per_book_ds, prompt, context, using_cache, "
        .. "BookSettings, PromptsActions, buildConsolidatedMessage = ...\n" .. src:sub(from, to)
        .. "\nreturn consolidated_message"))
    local function made(o)
        local given
        local data = { _xray_step = o.step }
        local message = run(o.dials ~= false, data, { readSetting = function(_ds, key) return key == KEY and o.text or nil end },
            o.prompt, "book", o.update == true, BookSettings, Actions, function(p)
                given = p
                return "BOOK\n\n" .. p.prompt
            end)
        return message, given, data._xray_instructions
    end
    local x = { prompt = Actions.book.xray.prompt }
    local message, given, kept = made({ prompt = x })
    ok(given == x and message == "BOOK\n\n" .. x.prompt and kept == nil, "without: the action itself and its message")
    message, given = made({ prompt = x, text = " \n " })
    ok(given == x and message == "BOOK\n\n" .. x.prompt, "an empty text is none")
    message, given = made({ prompt = x, text = NOTE, dials = false })
    ok(given == x and message == "BOOK\n\n" .. x.prompt, "another action of the book never gets them")
    message, given, kept = made({ prompt = x, text = "  " .. NOTE .. "\n" })
    ok(given ~= x and message == "BOOK\n\n" .. Actions.withXrayInstructions(
        Actions.xrayActionForInstructions(x).prompt, NOTE, "create"), "a first build")
    eq(kept, NOTE, "and what it read goes with what is saved")
    local step = { prompt = "THE STEP" }
    message, given = made({ prompt = step, text = NOTE, update = true, step = {} })
    ok(given == step and message == "BOOK\n\n" .. Actions.withXrayInstructions("THE STEP", NOTE, "step"), "an update entry by entry")
    message, given = made({ prompt = step, text = NOTE, update = true })
    ok(given == step and message == "BOOK\n\n" .. Actions.withXrayInstructions("THE STEP", NOTE, "update"), "one the older way")
end)

-- ---------------------------------------------------------------- the value
print("\n  [the value]")

local MAX = BookSettings.BACKGROUND_MAX_CHARS
local function book(value)
    local ds = { data = { doc_path = "/b.epub" }, _data = { [KEY] = value }, flushes = 0 }
    function ds:readSetting(key, default)
        local v = self._data[key]
        if v == nil then return default end
        return v
    end
    function ds:saveSetting(key, v) self._data[key] = v end
    function ds:delSetting(key) self._data[key] = nil end
    function ds:flush() self.flushes = self.flushes + 1 end
    return ds
end

TestRunner:test("trimmed, none when blank, and no more of it than the Background's limit", function()
    local get = BookSettings.getXrayInstructions
    eq(get(nil), nil)
    eq(get(book(nil)), nil)
    eq(get(book(" \n ")), nil)
    eq(get(book(true)), nil)
    eq(get(book("  Two lines\nof it. ")), "Two lines\nof it.")
    eq(get(book(("ш"):rep(MAX + 5))), ("ш"):rep(MAX), "characters, not bytes")
    eq(get(book(("ш"):rep(MAX))), ("ш"):rep(MAX))
end)

TestRunner:test("its row says the start of it, or that there is none", function()
    eq(BookSettings.xrayInstructionsRowLabel(book(nil)), "not set")
    eq(BookSettings.xrayInstructionsRowLabel(book("Two\nlines")), "Two lines")
    ok(#BookSettings.xrayInstructionsRowLabel(book(("x"):rep(100))) < 40, "a long one is not dumped into the row")
end)

TestRunner:test("a group and a folder can hold them, beside the X-Ray's other settings", function()
    local GroupSettings = require("koassistant.books.group_settings")
    local there = false
    for _idx, key in ipairs(GroupSettings.keys()) do there = there or key == KEY end
    ok(there, "among the keys a group holds")
    eq(GroupSettings.keyLabel(KEY), "X-Ray instructions")
    eq(GroupSettings.valueLabel(KEY, "Leave out titles.", {}, book("Leave out titles.")), "Leave out titles.")
end)

TestRunner:test("a small model: what a provider's fast or ultrafast step names, and no higher one does", function()
    local small, large, T = 0, 0, ModelLists._tiers
    for _idx, tier in ipairs({ "ultrafast", "fast", "standard", "flagship", "frontier" }) do
        for provider, id in pairs(T[tier]) do
            local higher = T.standard[provider] == id or T.flagship[provider] == id or T.frontier[provider] == id
            eq(ModelLists.isSmallModel(provider, id), not higher, provider .. " " .. tier .. " " .. id)
            if higher then large = large + 1 else small = small + 1 end
        end
    end
    ok(small > 5 and large > 5, small .. " small, " .. large .. " larger")
    eq(ModelLists.isSmallModel("anthropic", "a-model-no-step-names"), false)
    eq(ModelLists.isSmallModel("custom_mine", "any"), false)
end)

-- ------------------------------------------------------------------ the box
print("\n  [the box]")

-- A box opened for `ds`; `model` = what the X-Ray would run on
local function open(ds, o)
    o = o or {}
    local plugin = o.model and {
        getCurrentProvider = function() return "anthropic" end,
        getCurrentModel = function() return o.model end,
        settings = { readSetting = function() return {} end },
        action_service = { getAction = function(_s, context, id)
            eq(context .. "/" .. id, "book/xray", "judged by the X-Ray's own action")
            return { id = "xray", asked = true }
        end },
    } or nil
    local closes = 0
    BookSettings.showXrayInstructions({ doc_settings = ds, document_path = "/b.epub", scope = o.scope, plugin = plugin,
        on_close = function() closes = closes + 1 end })
    return function() return closes end
end
local function withUi(fn)
    local ui = Recorder.install()
    -- (how wide a line under the text can be: KOReader's own dialog knows it)
    local InputDialog = package.loaded["ui/widget/inputdialog"]
    InputDialog.getAddedWidgetAvailableWidth = function() return 600 end
    local saved_tap, saved_run = package.loaded["koassistant.ui.tap_line"], package.loaded["koassistant.request.run_options"]
    package.loaded["koassistant.ui.tap_line"] = { new = function(o) return o end }
    package.loaded["koassistant.request.run_options"] = { stateFor = function(plugin, action)
        ok(action.asked, "the action is handed on")
        return { base = { provider = plugin.getCurrentProvider(), model = plugin.getCurrentModel() } }
    end }
    local good, err = pcall(fn, ui)
    InputDialog.getAddedWidgetAvailableWidth = nil
    ui:restore()
    package.loaded["koassistant.ui.tap_line"], package.loaded["koassistant.request.run_options"] = saved_tap, saved_run
    if not good then error(err, 0) end
end

TestRunner:test("what it says, for a book, a group and a folder", function()
    withUi(function(ui)
        open(book(nil))
        local box = ui:top()
        eq(box.title, "Instructions for the X-Ray (this book)")
        eq(box.description, "What this book's X-Ray should do your way: names, spelling, who gets an entry. "
            .. "The AI reads this at every build and every update, so a change counts from the next one.")
        local _s, examples = box.input_hint:gsub("e%.g%.", "")
        eq(examples, 3, "three examples in the empty field")
        eq(table.concat(ui:texts(), " | "), "Cancel | Save")
        eq(box._added, nil, "no line about a model nobody knows")
        open(book(nil), { scope = "group" })
        eq(ui:top().title, "Instructions for the X-Ray (this group)")
        ok(ui:top().description:find("this group's books", 1, true) ~= nil)
        open(book(nil), { scope = "folder" })
        eq(ui:top().title, "Instructions for the X-Ray (this folder)")
        ok(ui:top().description:find("books in this folder", 1, true) ~= nil)
    end)
end)

TestRunner:test("Save keeps the text and goes back; Cancel keeps what there was; an empty box takes it away", function()
    withUi(function(ui)
        local ds = book(nil)
        local closes = open(ds)
        ui:type("Leave out titles.")
        ui:tap("Save")
        eq(ds._data[KEY], "Leave out titles.")
        eq(closes(), 1)
        eq(ui:top(), nil, "and nothing more is said")
        closes = open(ds)
        eq(ui:top().input, "Leave out titles.", "it opens with what there is")
        ui:type("Something else.")
        ui:tap("Cancel")
        eq(ds._data[KEY], "Leave out titles.")
        eq(closes(), 1)
        open(ds)
        ui:type("  ")
        ui:tap("Save")
        eq(ds._data[KEY], nil)
    end)
end)

TestRunner:test("its limit is said when a text goes past it, then and at the next opening, never before", function()
    withUi(function(ui)
        local ds = book(nil)
        open(ds)
        ok(not ui:top().description:find("characters", 1, true))
        ui:type(("ш"):rep(MAX + 7))
        ui:tap("Save")
        local said = "Only the first " .. MAX .. " characters are sent, and this text has " .. (MAX + 7) .. "."
        eq(ui:top().text, said)
        ui.UIManager:close(ui:top())
        eq(ds._data[KEY], ("ш"):rep(MAX + 7), "the whole text stays, to be made shorter")
        open(ds)
        eq(ui:top().description:sub(-#said), said)
        ui:type(("ш"):rep(MAX))
        ui:tap("Save")
        eq(ui:top(), nil, "within the limit nothing is said")
        -- the Background says its limit at every opening already, and once is enough
        BookSettings.showBackgroundEditor({ doc_settings = {
            readSetting = function() return ("x"):rep(MAX + 1) end, saveSetting = function() end, flush = function() end } })
        local _s, n = ui:top().description:gsub("Only the first", "")
        eq(n, 1)
    end)
end)

TestRunner:test("one grey line where the X-Ray would run on a small model; a tap says what that means", function()
    withUi(function(ui)
        open(book(nil), { model = ModelLists.getModelForTier("anthropic", "standard") })
        eq(ui:top()._added, nil, "a middle model: no line")
        open(book(nil), { model = "claude-nobody-knows" })
        eq(ui:top()._added, nil, "a model no step names: no line")
        open(book(nil), { model = ModelLists.getModelForTier("anthropic", "fast") })
        local box = ui:top()
        eq(#box._added, 1)
        eq(box._added[1].text, "⚠ A small model follows this only in part. Tap for more.")
        local keyboard = true
        box.onCloseKeyboard = function() keyboard = false end
        box._added[1].on_tap()
        ok(not keyboard, "the keyboard goes: it would lie over the words")
        eq(ui:top().text, "The fastest, cheapest models follow these instructions for some entries and skip others, "
            .. "and they rarely change a name that is there already. A middle or a large model follows them for every entry.")
        ui.UIManager:close(ui:top())
        eq(ui:top(), box, "and the box is still there")
        ui:type("Leave out titles.")
        ui:tap("Save")
        eq(ui:top() ~= box, true, "nothing is refused")
    end)
end)

-- ---------------------------------------------------- what an X-Ray keeps
print("\n  [what an X-Ray keeps of them]")

TestRunner:test("what is merged into it leaves them with its other stamps", function()
    -- (Info shows them: test_xray_browser_carried.lua; an update writes what it read)
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local meta = WriteBack.reconcileXrayMeta({ xray_depth = "deep", xray_instructions = "Leave out titles." }, { model = "m" })
    eq(meta.xray_depth .. "/" .. tostring(meta.xray_instructions), "deep/Leave out titles.")
end)

-- A note asks a first build for names in another script, and a small model
-- writes them behind the name: "Yusuf (يوسف)"
local FIRST = [=[{"type": "nonfiction", "key_figures": [
    {"name": "Yusuf Marrow (يوسف)", "aliases": ["Marrow"], "identity": "A judge of the upper town.",
     "description": "He knows Tobin well.", "connections": ["Tobin (Тобин) (his clerk)"]},
    {"name": "Tobin (Тобин)", "identity": "The clerk of Yusuf Marrow.", "description": "Writes all day.", "connections": []},
    {"name": "Ada Roe (the surveyor)", "identity": "She measures the hills.", "description": "A cousin.", "connections": []}]}]=]

TestRunner:test("a first X-Ray's names in another script join the other names, and every tie holds", function()
    local data = XrayUpdate.begin(XrayParser.parse(FIRST), 10, true)
    local people = data.key_figures
    eq(people[1].name .. " / " .. table.concat(people[1].aliases, ", "), "Yusuf Marrow / Marrow, يوسف")
    eq(people[2].name .. " / " .. table.concat(people[2].aliases, ", "), "Tobin / Тобин")
    eq(people[3].name, "Ada Roe (the surveyor)", "a remark in brackets is no name in another script")
    ok(table.concat(people[1].connections, "|"):find("^Tobin %(his clerk%)") ~= nil,
        "the tie says the name as it is now: " .. table.concat(people[1].connections, "|"))
    -- and it is stored as an X-Ray that is updated entry by entry is
    local X = XrayEntry.open(data)
    eq(X.by_id[X.entries[1].ties[1].id].item.name, "Tobin", "the tie knows whom it means")
end)

TestRunner:test("an older X-Ray that joins that way keeps the names its reader knows", function()
    local data = XrayUpdate.begin(XrayParser.parse(FIRST), 10)
    eq(data.key_figures[1].name, "Yusuf Marrow (يوسف)")
    eq(data.key_figures[2].name, "Tobin (Тобин)")
end)

local success = TestRunner:summary()
return success
