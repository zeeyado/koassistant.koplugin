-- KOReader's own functions for the tiles of a panel
-- (koassistant/ui/koreader_functions.lua, B501): what is read from the menu
-- KOReader makes of its list, the values one can have, where one can do
-- something, its name, and that KOReader is told only when it can hear it.
--
-- KOReader's list is tests/lib/koreader_list.lua's; which of the functions of its
-- file browser work there alone is asked of the installed KOReader's own files
-- where there are some.
--
-- Run: lua tests/unit/test_koreader_functions.lua  (or lua tests/run_tests.lua --unit)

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
local List = require("koreader_list")

print("  KOReader's own functions for a panel")

local kept_dispatcher, kept_module = package.loaded["dispatcher"], package.loaded["koassistant.ui.koreader_functions"]
package.loaded["koassistant.ui.koreader_functions"] = nil
local KOReaderFunctions = require("koassistant.ui.koreader_functions")
local UIManager = require("ui/uimanager")
local kept_stack = rawget(UIManager, "_window_stack")

local dispatcher
local function use(functions, opts)
    dispatcher = List.new(functions or List.FUNCTIONS, opts)
    package.loaded["dispatcher"] = dispatcher
end

local function idsOf(section)
    local ids = {}
    for i, one in ipairs(section.functions) do ids[i] = one.id end
    return table.concat(ids, " ")
end

TestRunner:test("the list: KOReader's sections and what this device has in each, without ours", function()
    use()
    local list = KOReaderFunctions.list()
    local names, ids = {}, {}
    for i, section in ipairs(list.sections) do names[i], ids[i] = section.name, idsOf(section) end
    TestRunner:assertEqual(table.concat(names, " | "),
        "General | Device | Screen and lights | File browser | Reader | Reflowable documents | Fixed layout documents")
    TestRunner:assertEqual(table.concat(ids, " | "),
        "history profile_exec_evening load_dictionary_preset | suspend | night_mode set_night_mode set_frontlight"
        .. " | file_search folder_up | toc | h_page_margins | toggle_reflow")
    TestRunner:assertEqual(list.by_id.toc.name, "Table of contents")
    TestRunner:assertEqual(list.by_id.set_frontlight.name, "Set frontlight brightness")
    TestRunner:assertEqual(list.by_id.koassistant_settings, nil, "those have tiles of their own")
    TestRunner:assertEqual(list.by_id.toggle_wifi, nil, "not on this device")
    TestRunner:assertEqual(#dispatcher.executed, 0, "reading runs nothing")
end)

TestRunner:test("the values one can have: a list, of whatever type, or KOReader's own box for a number", function()
    for _idx, opts in ipairs({ {}, { built = true } }) do
        use(nil, opts)
        local by_id = KOReaderFunctions.list().by_id
        TestRunner:assertTrue(by_id.toc.values == nil and by_id.toc.askNumber == nil, "one that takes none")
        local values = by_id.set_night_mode.values()
        TestRunner:assertEqual(#values, 2)
        TestRunner:assertEqual(values[1].name .. " " .. tostring(values[1].value), "on true")
        TestRunner:assertEqual(values[2].name .. " " .. tostring(values[2].value), "off false")
        local margins = by_id.h_page_margins.values()
        TestRunner:assertEqual(margins[2].name .. " " .. table.concat(margins[2].value, ","), "10 10,10")
        TestRunner:assertEqual(#by_id.load_dictionary_preset.values(), 0, "the reader has saved none")
        -- a number: what is there now stands in the box, and only its OK tells
        local picked
        by_id.set_frontlight.askNumber(7, function(value) picked = value end)
        local box = dispatcher.boxes[1]
        TestRunner:assertEqual(box.title .. " " .. box.now, "Set frontlight brightness 7")
        TestRunner:assertTrue(box.profiles, "asked as for a profile: there is no gesture to measure")
        TestRunner:assertEqual(picked, nil)
        box.ok(12)
        TestRunner:assertEqual(picked, 12)
        by_id.set_frontlight.askNumber(nil, function() end)
        TestRunner:assertEqual(dispatcher.boxes[2].now, nil, "a new one starts where KOReader starts it")
    end
end)

TestRunner:test("a list of values KOReader cannot make now is an empty one, and a list it cannot make at all has nothing", function()
    use({ { "set_sort_by", 4, "Sort by", args = { "a" }, toggle = { "a" }, broken = true }, { "toc", 5, "Table of contents" } })
    local list = KOReaderFunctions.list()
    TestRunner:assertEqual(#list.by_id.set_sort_by.values(), 0)
    TestRunner:assertEqual(list.by_id.toc.id, "toc", "the others are there")
    dispatcher.addSubMenu = function() error("another shape") end
    list = KOReaderFunctions.list()
    TestRunner:assertEqual(#list.sections, 0)
    TestRunner:assertEqual(next(list.by_id), nil)
end)

TestRunner:test("where one can do something: with a book of its kind, over the files, anywhere", function()
    use()
    local by_id = KOReaderFunctions.list().by_id
    local EPUB, PDF = { document = {} }, { document = {}, paging = {} }
    local function where(id)
        local out = {}
        for i, ui in ipairs({ false, EPUB, PDF }) do out[i] = KOReaderFunctions.fits(by_id[id], ui or nil) and "yes" or "no" end
        return table.concat(out, " ")
    end
    -- (no book open, an EPUB, a PDF)
    TestRunner:assertEqual(where("night_mode"), "yes yes yes")
    TestRunner:assertEqual(where("history"), "yes yes yes")
    TestRunner:assertEqual(where("toc"), "no yes yes")
    TestRunner:assertEqual(where("h_page_margins"), "no yes no")
    TestRunner:assertEqual(where("toggle_reflow"), "no no yes")
    TestRunner:assertEqual(where("folder_up"), "yes no no", "it changes the list of files")
    TestRunner:assertEqual(where("file_search"), "yes yes yes", "KOReader has it in a book too")
    -- one that stands in two sections needs what the second one says
    use({ { "export_all", 4, "Export all" }, { "export_all", 5, "Export all" }, { "both", 1, "Both" }, { "both", 5, "Both" } })
    by_id = KOReaderFunctions.list().by_id
    TestRunner:assertEqual(where("export_all") .. " | " .. where("both"), "no yes yes | no yes yes", "as KOReader itself decides")
end)

TestRunner:test("its name: KOReader's words with the value; none for one that is gone", function()
    use()
    TestRunner:assertEqual(KOReaderFunctions.nameOf({ toc = true }), "Table of contents")
    TestRunner:assertEqual(KOReaderFunctions.nameOf({ set_night_mode = false }), "Set night mode: off")
    TestRunner:assertEqual(KOReaderFunctions.nameOf({ h_page_margins = { 10, 10 } }), "L/R Margins: 10 / 10", "read back from a file")
    TestRunner:assertEqual(KOReaderFunctions.nameOf({ profile_exec_gone = true }), nil)
    -- (a device without it: KOReader still knows its name, and the list says that it is not there)
    TestRunner:assertEqual(KOReaderFunctions.nameOf({ toggle_wifi = true }), "Toggle Wi-Fi")
    -- the words of a value that KOReader cannot find now
    local real = dispatcher.getNameFromItem
    dispatcher.getNameFromItem = function(self, id, record)
        if record then error("no file browser") end
        return real(self, id)
    end
    TestRunner:assertEqual(KOReaderFunctions.nameOf({ set_night_mode = true }), "Set night mode")
end)

TestRunner:test("KOReader is told only where the book or the file browser is on top", function()
    use()
    local reader, page = { name = "reader" }, { name = "a page of ours" }
    UIManager._window_stack = { { widget = reader } }
    TestRunner:assertEqual(KOReaderFunctions.run({ night_mode = true }, reader), true)
    TestRunner:assertEqual(#dispatcher.executed, 1)
    TestRunner:assertEqual(dispatcher.executed[1].night_mode, true)
    UIManager._window_stack = { { widget = reader }, { widget = { toast = true } } }
    TestRunner:assertEqual(KOReaderFunctions.run({ toc = true }, reader), true, "a short notice is no window")
    UIManager._window_stack = { { widget = reader }, { widget = page } }
    TestRunner:assertEqual(KOReaderFunctions.run({ toc = true }, reader), false)
    TestRunner:assertEqual(#dispatcher.executed, 2, "and nothing was run")
end)

TestRunner:test("which of the file browser's functions work there alone: as the installed KOReader has them", function()
    local function read(file)
        local f = io.open("/Applications/KOReader.app/Contents/koreader/frontend/" .. file, "r")
        local text = f and f:read("*a")
        if f then f:close() end
        return text
    end
    if not read("dispatcher.lua") then
        print("    (no KOReader app at /Applications/KOReader.app: not asked)")
        return
    end
    local files = read("apps/filemanager/filemanager.lua") .. read("ui/widget/filechooser.lua")
    -- (what a book has of it)
    local in_a_book = read("apps/filemanager/filemanagerfilesearcher.lua") .. read("apps/filemanager/filemanagershortcuts.lua")
        .. read("apps/reader/modules/readergoto.lua") .. read("apps/reader/modules/readerback.lua")
    local wrong, asked = {}, 0
    for id, rest in read("dispatcher.lua"):gmatch("\n    ([%w_]+) = (%b{})") do
        local event = rest:match('event="(%w+)"')
        if event and rest:find("filemanager=true", 1, true) then
            asked = asked + 1
            local handler = ":on" .. event .. "("
            local there = in_a_book:find(handler, 1, true) ~= nil
            if there == (KOReaderFunctions.ON_THE_FILES[id] == true) then
                wrong[#wrong + 1] = id .. (there and " works in a book" or " does not work in a book")
            end
            if not there and event ~= "RefreshContent" and not files:find(handler, 1, true) then wrong[#wrong + 1] = id .. ": no handler" end
        end
    end
    TestRunner:assertTrue(asked >= 10, "functions of the file browser: " .. asked)
    TestRunner:assertEqual(table.concat(wrong, ", "), "")
end)

package.loaded["dispatcher"] = kept_dispatcher
package.loaded["koassistant.ui.koreader_functions"] = kept_module
UIManager._window_stack = kept_stack

TestRunner:summary()
return TestRunner.failed == 0
