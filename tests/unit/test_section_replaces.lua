--[[
Unit tests: a section picked for an action never costs a saved result (B1011).

The naming box asked "A Key Arguments for this page range already exists: "Up
to 42%". Replace it?" for a chapter that only lies INSIDE that result, and its
Replace deleted the saved one on the spot, before anything had run: closing the
popup that came next left the reader with neither.

What holds:
  - the question is about a result of exactly these pages; a longer one stays,
    and so does another section's on the same page (B956)
  - Replace deletes nothing: which result gives way rides the picked entry to
    the run, and the WRITE of the new result takes it out, when what stands
    there is still the one that was asked about
  - the question's Cancel, and a tap outside it, bring back the popup the
    section was picked from (a Section X-Ray's name too)

The hand-off is run, not grepped: the naming box and the section run are cut
from main.lua, the write from dialogs.lua, on the real cache in a scratch folder.

Run: lua tests/unit/test_section_replaces.lua  (auto-discovered by run_tests.lua --unit)
]]

local plugin_dir
local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()

local TMP_ROOT = "/tmp/koassistant_section_replaces_" .. tostring(os.time()) .. "_" .. tostring(math.random(100000))
local SIDECAR_DIR = TMP_ROOT .. "/book.sdr"
local BOOK = TMP_ROOT .. "/book.epub"
os.execute(string.format("mkdir -p %q", SIDECAR_DIR))

-- One Lua process runs every test file: what is replaced here goes back at the end
require("mock_koreader")
local saved_modules, saved_settings = {}, _G.G_reader_settings
local function stand_in(name, value)
    saved_modules[#saved_modules + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end
_G.G_reader_settings = {
    _store = {},
    readSetting = function(self, key, default)
        if key == "document_metadata_folder" then return "doc" end
        local v = self._store[key]
        if v == nil then return default end
        return v
    end,
    saveSetting = function(self, key, value) self._store[key] = value end,
    flush = function() end,
}
stand_in("docsettings", {
    getSidecarDir = function() return SIDECAR_DIR end,
    isHashLocationEnabled = function() return false end,
})
stand_in("util", { makePath = function(dir) os.execute(string.format("mkdir -p %q", dir)) end })
stand_in("luasettings", {
    open = function() return { readSetting = function() return nil end, close = function() end } end,
})
stand_in("koassistant.artifacts.action_cache", nil)

local ActionCache = require("koassistant.artifacts.action_cache")
local Recorder = require("ui_recorder")
local TestRunner = require("test_runner"):new()

print("Running: test_section_replaces")

local function source(rel)
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
end
local function cut(main, name)
    local from = assert(main:find("\nfunction AskGPT:" .. name .. "(", 1, true), name)
    local _start, to = main:find("\nend\n", from, true)
    return main:sub(from, to)
end

local PREFIX = ActionCache.getSectionPrefix("key_arguments")
local KEYS = { id = "key_arguments", text = "Key Arguments" }
-- a book of 144 pages: chapter 1 is its pages 1 to 14
local DOC = { file = BOOK, info = { number_of_pages = 144 } }
local CHAPTER = { title = "Chapter 1: The Lamp", start_page = 1, end_page = 14 }

local function save(label, first, last, timestamp, text)
    assert(ActionCache.set(BOOK, PREFIX .. label:gsub(":", "-"), text or ("text of " .. label), 1.0,
        { scope_label = label, scope_start_page = first, scope_end_page = last, timestamp = timestamp }))
end
local function fresh()
    ActionCache.clearAll(BOOK)
end
-- the saved sections' names, in one line
local function names()
    local out = {}
    for _idx, sec in ipairs(ActionCache.getSections(BOOK, PREFIX)) do out[#out + 1] = sec.label end
    table.sort(out)
    return table.concat(out, " | ")
end

print("")
print("  [Which saved section a range of pages means]")

TestRunner:test("the same pages, or for its older readers the tightest longer one", function()
    fresh()
    save("Up to 42%", 1, 60, 100)
    save("Chapters 1 and 2", 1, 28, 100)
    local function find(first, last, opts)
        local hit = ActionCache.findBestSectionForScope(BOOK, DOC, PREFIX, { start_page = first, end_page = last }, opts)
        return hit and hit.label
    end
    TestRunner:assertEqual(find(1, 14), "Chapters 1 and 2", "a summary that covers the pages will do")
    TestRunner:assertEqual(find(1, 14, { exact = true }), nil, "but it is not a result of these pages")
    TestRunner:assertEqual(find(1, 28, { exact = true }), "Chapters 1 and 2", "one of exactly these pages is")
    save("Chapter 1", 1, 14, 100)
    save("The opening", 1, 14, 200)
    TestRunner:assertEqual(find(1, 14, { exact = true }), "The opening", "of two, the newer")
    TestRunner:assertEqual(find(1, 14), "The opening", "the same without the option")
    TestRunner:assertEqual(find(90, 95, { exact = true }), nil, "pages nothing was made of")
end)

-- A paper: chapter 2 begins on page 5, and two of its three sections stand on that page whole
local PAPER = {
    { title = "1 Setting", page = 1, depth = 1 },
    { title = "2 Method", page = 5, depth = 1 },
    { title = "2.1 People", page = 5, depth = 2 },
    { title = "2.2 Tools", page = 5, depth = 2 },
    { title = "2.3 Steps", page = 5, depth = 2 },
    { title = "3 Results", page = 9, depth = 1 },
}
local ScopeResolver = require("koassistant.request.scope_resolver")
local function heading(index)
    local section = ScopeResolver.section(PAPER, index, 144)
    section.title = PAPER[index].title
    return section
end

TestRunner:test("of the sections on one page each has its own saved result", function()
    fresh()
    local function saved(index)
        local part = heading(index)
        assert(ActionCache.set(BOOK, PREFIX .. part.title, "text of " .. part.title, 1.0, { scope_label = part.title,
            scope_start_page = part.start_page, scope_end_page = part.end_page, scope_heading = part.starts_at.title,
            scope_next_heading = part.ends_at and part.ends_at.title, timestamp = 100 }))
    end
    local function find(index, exact)
        local hit = ActionCache.findBestSectionForScope(BOOK, DOC, PREFIX, heading(index), { exact = exact, contents = PAPER })
        return hit and hit.label
    end
    saved(3)
    TestRunner:assertEqual(find(3, true), "2.1 People", "itself")
    TestRunner:assertEqual(find(4, true), nil, "the next one stands on the same page and is another one")
    TestRunner:assertEqual(find(4), nil, "so its summary is not the first one's")
    saved(2)
    TestRunner:assertEqual(find(4), "2 Method", "but the chapter's, which has them both")
    TestRunner:assertEqual(find(3), "2.1 People", "one with a result of its own keeps to that")
    TestRunner:assertEqual(find(2, true), "2 Method")
    -- one saved before the headings were kept is known by its pages alone, as it was
    fresh()
    save("2.1 People", 5, 5, 100)
    TestRunner:assertEqual(find(4, true), "2.1 People", "an older result")
end)

print("")
print("  [What the write of the new result takes out]")

TestRunner:test("the older result asked about, and nothing else", function()
    fresh()
    save("Up to 42%", 1, 60, 100)
    save("Chapter 1", 1, 14, 100)
    save("My name", 1, 14, 200)
    local older = { key = PREFIX .. "Chapter 1", timestamp = 100 }
    TestRunner:assertFalse(ActionCache.clearReplaced(BOOK, { cache_key = PREFIX .. "My name" }), "nothing to replace")
    TestRunner:assertFalse(ActionCache.clearReplaced(BOOK, nil), "no scope at all")
    TestRunner:assertFalse(ActionCache.clearReplaced(BOOK, { cache_key = older.key, replaces = older }),
        "never the place the new result was just written to")
    TestRunner:assertFalse(ActionCache.clearReplaced(BOOK, { cache_key = PREFIX .. "My name",
        replaces = { key = older.key, timestamp = 99 } }), "made again since the question: a newer result stays")
    TestRunner:assertEqual(names(), "Chapter 1 | My name | Up to 42%", "all there")
    TestRunner:assertTrue(ActionCache.clearReplaced(BOOK, { cache_key = PREFIX .. "My name", replaces = older }),
        "the one that was asked about")
    TestRunner:assertEqual(names(), "My name | Up to 42%", "goes, and it alone")
    TestRunner:assertFalse(ActionCache.clearReplaced(BOOK, { cache_key = PREFIX .. "My name", replaces = older }),
        "gone already: nothing to do")
end)

print("")
print("  [The hand-off: the naming box, the run, the write]")

local main = source("main.lua")
local ui = Recorder.install()
local AskGPT = assert(load(table.concat({
    "local _, T, UIManager, InfoMessage, ButtonDialog = ...",
    "local AskGPT = {}",
    cut(main, "_showSectionNameInput"), cut(main, "_showSectionXrayNameInput"),
    cut(main, "_buildSectionScope"), cut(main, "_sectionRun"), cut(main, "_executeSectionAction"),
    "return AskGPT" }, "\n"), "=main.lua, a section's name and run"))(
    function(s) return s end, require("ffi/util").template, ui.UIManager, require("ui/widget/infomessage"),
    require("ui/widget/buttondialog"))

-- the write, as the action runner does it: its own lines
local write
do
    local dialogs = source("koassistant/ui/dialogs.lua")
    local from = assert(dialogs:find("local section_scope = config.features and (config.features._section_scope or config.features._section_xray)\n"
        .. "                if section_scope and cache_answer then", 1, true), "the section's write")
    local to = assert(dialogs:find("\n\n                if action.cache_as_analyze then", from, true), "its end")
    write = assert(load("local config, cache_answer, ActionCache, cache_file, temp_config, message_data, logger = ...\n"
        .. "local model_name, book_text_was_provided, reasoning, web_search_flag, source_mode, unavailable_text = 'm', true\n"
        .. dialogs:sub(from, to), "=dialogs.lua, the section's write"))
end

local started, generated, back
local reader = setmetatable({
    ui = { document = DOC },
    _executeBookLevelActionDirect = function(_self, _action, _id, opts) started = opts end,
    _generateSectionXray = function(_self, _action, _entry, label) generated = label end,
}, { __index = AskGPT })

-- the naming box for chapter 1, its name typed, Generate
local function pick(name, extra, entry)
    started, generated, back = nil, nil, 0
    while ui:top() do ui.UIManager:close(ui:top()) end
    local opts = { on_cancel = function() back = back + 1 end }
    for k, v in pairs(extra or {}) do opts[k] = v end
    reader:_showSectionNameInput(KEYS, "key_arguments", entry or CHAPTER, opts)
    if name then ui:type(name) end
    ui:tap(opts.on_confirm and "Confirm" or "Generate")
end
local function asked() return ui:top() and ui:top().title or nil end
-- the run's answer arrives and is saved
local function answer(text, set)
    local cache = setmetatable({ set = set }, { __index = ActionCache })
    write({ features = { _section_scope = started.section_scope } }, text, cache, BOOK, {}, {}, { dbg = function() end })
end

TestRunner:test("a chapter inside a longer result: nothing asked, both are kept", function()
    fresh()
    save("Up to 42%", 1, 60, 100)
    pick()
    TestRunner:assertEqual(asked(), nil, "no question")
    TestRunner:assertTrue(started ~= nil, "the run starts")
    TestRunner:assertEqual(started.section_scope.replaces, nil, "in nobody's place")
    answer("the lamp must stay lit")
    TestRunner:assertEqual(names(), "Chapter 1: The Lamp | Up to 42%", "both are saved")
end)

TestRunner:test("the same pages under another name: the older one stays until the new one is saved", function()
    fresh()
    save("Up to 42%", 1, 60, 100)
    save("Chapter 1: The Lamp", 1, 14, 100)
    pick("My name")
    TestRunner:assertEqual(asked(), 'A Key Arguments for this page range already exists: "Chapter 1: The Lamp". Replace it?',
        "the question names the older result")
    ui:tap("Replace")
    TestRunner:assertEqual(names(), "Chapter 1: The Lamp | Up to 42%", "Replace alone deletes nothing")
    TestRunner:assertEqual(back, 0, "and goes on")
    TestRunner:assertEqual(CHAPTER.replaces, nil, "the picked entry itself is not marked: a second pick starts clean")
    answer("the lamp must stay lit", function() return false end)
    TestRunner:assertEqual(names(), "Chapter 1: The Lamp | Up to 42%", "an answer that could not be saved costs nothing")
    answer("the lamp must stay lit")
    TestRunner:assertEqual(names(), "My name | Up to 42%", "saved: it stands in the older one's place, the longer one stays")
end)

TestRunner:test("two sections of one page: nothing asked, both are kept", function()
    fresh()
    reader.ui.toc = { toc = PAPER }
    pick(nil, nil, heading(3))
    TestRunner:assertEqual(started.section_scope.starts_at.title .. " > " .. started.section_scope.ends_at.title,
        "2.1 People > 2.2 Tools", "the run is told the headings its text stands between")
    answer("twelve of them")
    pick(nil, nil, heading(4))
    TestRunner:assertEqual(asked(), nil, "no question about the section beside it")
    answer("a lamp each")
    TestRunner:assertEqual(names(), "2.1 People | 2.2 Tools", "both are saved")
    pick("The people", nil, heading(3))
    TestRunner:assertEqual(asked(), 'A Key Arguments for this page range already exists: "2.1 People". Replace it?',
        "the same section under another name is asked about")
    ui:tap("Replace")
    answer("twelve again")
    TestRunner:assertEqual(names(), "2.2 Tools | The people", "and takes its own older one's place alone")
    reader.ui.toc = nil
end)

TestRunner:test("made again while the run was away in the background: the newer result stays", function()
    fresh()
    save("Chapter 1: The Lamp", 1, 14, 100)
    pick("My name")
    ui:tap("Replace")
    save("Chapter 1: The Lamp", 1, 14, 300, "made again meanwhile")
    answer("the lamp must stay lit")
    TestRunner:assertEqual(names(), "Chapter 1: The Lamp | My name", "both are there")
end)

TestRunner:test("the scope popup keeps the pick and says it to its Run", function()
    fresh()
    save("Chapter 1: The Lamp", 1, 14, 100)
    local label, entry
    pick("My name", { on_confirm = function(l, e) label, entry = l, e end })
    ui:tap("Replace")
    TestRunner:assertEqual(label, "My name", "its name")
    TestRunner:assertEqual(started, nil, "nothing runs before the popup's Run")
    TestRunner:assertEqual(names(), "Chapter 1: The Lamp", "nothing is gone")
    TestRunner:assertEqual(entry.start_page .. "-" .. entry.end_page, "1-14", "its pages")
    -- the popup's own lines: what it keeps, and what its Run hands on
    TestRunner:assertTrue(main:find("local function picked(label, picked_entry)\n                  state.scope = \"section\"\n"
        .. "                  state.section_entry = picked_entry\n", 1, true) ~= nil
        and main:find("\n                    on_confirm = picked,\n", 1, true) ~= nil, "the popup keeps the entry it is handed")
    TestRunner:assertTrue(main:find("return state.section_entry, state.section_label, {\n                  source_mode = ", 1, true) ~= nil,
        "and its Run starts that entry")
    reader:_executeSectionAction(KEYS, "key_arguments", entry, label, {})
    answer("the lamp must stay lit")
    TestRunner:assertEqual(names(), "My name", "the saved run takes the older one's place")
end)

TestRunner:test("a question's Cancel and a tap outside it bring the popup back and change nothing", function()
    fresh()
    save("Chapter 1: The Lamp", 1, 14, 100)
    for _idx, name in ipairs({ "My name", "Chapter 1: The Lamp" }) do
        pick(name)
        TestRunner:assertTrue(asked():find("Replace it?", 1, true) ~= nil, name .. ": the question")
        ui:tap("Cancel")
        TestRunner:assertEqual(back, 1, name .. ": Cancel comes back once")
        pick(name)
        ui:tapOutside()
        TestRunner:assertEqual(back, 1, name .. ": so does a tap outside")
        TestRunner:assertEqual(started, nil, name .. ": nothing runs")
    end
    TestRunner:assertEqual(names(), "Chapter 1: The Lamp", "the saved result is there")
    pick("Chapter 1: The Lamp")
    ui:tap("Replace")
    TestRunner:assertEqual(started.section_scope.replaces, nil, "the same name is written over: no other place to clear")
    answer("the lamp must stay lit")
    TestRunner:assertEqual(ActionCache.get(BOOK, PREFIX .. "Chapter 1- The Lamp").result, "the lamp must stay lit", "with the new text")
end)

TestRunner:test("a Section X-Ray's name already in use: the same ways back", function()
    fresh()
    ActionCache.set(BOOK, ActionCache.SECTION_XRAY_PREFIX .. "Chapter 1- The Lamp", "{}", 1.0, { scope_label = "Chapter 1: The Lamp" })
    local function name()
        while ui:top() do ui.UIManager:close(ui:top()) end
        generated, back = nil, 0
        reader:_showSectionXrayNameInput(KEYS, CHAPTER, nil, function() back = back + 1 end)
        ui:tap("Generate")
    end
    name()
    TestRunner:assertEqual(asked(), "A Section X-Ray named 'Chapter 1: The Lamp' already exists. Replace it?", "the question")
    ui:tap("Cancel")
    TestRunner:assertEqual(back, 1, "Cancel comes back once")
    name()
    ui:tapOutside()
    TestRunner:assertEqual(back, 1, "so does a tap outside")
    TestRunner:assertEqual(generated, nil, "nothing is built")
    name()
    ui:tap("Replace")
    TestRunner:assertEqual(generated, "Chapter 1: The Lamp", "Replace builds it")
    TestRunner:assertEqual(back, 0, "with no way back taken")
end)

-- ------------------------------------------------------------------ cleanup
ui:restore()
ActionCache.clearAll(BOOK)
os.remove(SIDECAR_DIR)
os.remove(TMP_ROOT)
_G.G_reader_settings = saved_settings
for i = #saved_modules, 1, -1 do package.loaded[saved_modules[i].name] = saved_modules[i].value end

TestRunner:summary()
return TestRunner.failed == 0
