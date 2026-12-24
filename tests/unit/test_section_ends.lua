-- Where a section ends (ScopeResolver.sectionLastPage, B956). Five places took "the page before the
-- next heading" for themselves, and two headings on one page gave a section that ends before it
-- begins: "pp 5–4" in the section picker and in the saved X-Ray, which the reader on page 5 was
-- then never inside, and an entry the AI's list of the contents did not have.
--
-- Run: lua tests/unit/test_section_ends.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")

local TestRunner = require("test_runner"):new()
local ScopeResolver = require("koassistant.request.scope_resolver")
local BookTools = require("koassistant.tools.book_tools")
-- (the cache's store loads with KOReader's docsettings; nothing here reads a file, and the suite's
-- later files get back what they had: one Lua process)
local had_ds, had_ac = package.loaded["docsettings"], package.loaded["koassistant.artifacts.action_cache"]
package.loaded["docsettings"] = had_ds or { getSidecarDir = function() return "/nonexistent.sdr" end }
local ActionCache = require("koassistant.artifacts.action_cache")
package.loaded["docsettings"], package.loaded["koassistant.artifacts.action_cache"] = had_ds, had_ac

print("")
print(string.rep("=", 50))
print("  Unit Tests: where a section ends")
print(string.rep("=", 50))

local function source(name)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. name, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

-- A paper: three headings of the second level on page 5, one of the first level above them
local PAPER = {
    { title = "Method", page = 3, depth = 1 },
    { title = "Setting", page = 3, depth = 2 },
    { title = "People", page = 5, depth = 2 },
    { title = "Tools", page = 5, depth = 2 },
    { title = "Steps", page = 5, depth = 2 },
    { title = "Results", page = 9, depth = 1 },
    { title = "Closing", page = 12, depth = 1 },
}

TestRunner:test("the page before the next heading of the same level or above", function()
    local function range(i, last) return PAPER[i].page .. "-" .. ScopeResolver.sectionLastPage(PAPER, i, last or 14) end
    TestRunner:assertEqual(range(1), "3-8", "a chapter runs over its own sections")
    TestRunner:assertEqual(range(2), "3-4")
    TestRunner:assertEqual(range(5), "5-8", "the last section of a chapter ends with it")
    TestRunner:assertEqual(range(7), "12-14", "the last heading ends with the book")
    TestRunner:assertEqual(range(1, 6), "3-6", "and nothing goes past the page that is asked for")
end)

TestRunner:test("two headings on one page: the first one's section is that page", function()
    TestRunner:assertEqual(ScopeResolver.sectionLastPage(PAPER, 3, 14), 5)
    TestRunner:assertEqual(ScopeResolver.sectionLastPage(PAPER, 4, 14), 5)
    local _last, next_page = ScopeResolver.sectionLastPage(PAPER, 3, 14)
    TestRunner:assertEqual(next_page, 5, "the page of the heading that ends it")
    _last, next_page = ScopeResolver.sectionLastPage(PAPER, 7, 14)
    TestRunner:assertEqual(next_page, nil, "none after the last")
end)

TestRunner:test("a heading without a page or a level does no harm", function()
    TestRunner:assertEqual(ScopeResolver.sectionLastPage({ { page = 2 }, { title = "x" }, { page = 6 } }, 1, 9), 5)
    TestRunner:assertEqual(ScopeResolver.sectionLastPage({ { title = "x" }, { page = 6 } }, 1, 9), 5)
end)

TestRunner:test("the chapter a quiz is about", function()
    local main = source("main.lua")
    local from = assert(main:find("\nfunction AskGPT:_chapterContentRange(", 1, true))
    local _s, to = main:find("\nend\n", from, true)
    local AskGPT = {}
    assert((loadstring or load)("local AskGPT = ...\n" .. main:sub(from, to)))(AskGPT)
    local plugin = setmetatable({ ui = { toc = { toc = PAPER }, document = { getPageCount = function() return 14 end } } },
        { __index = AskGPT })
    local first, last = plugin:_chapterContentRange(3)
    TestRunner:assertEqual(first .. "-" .. last, "5-5")
    first, last = plugin:_chapterContentRange(7)
    TestRunner:assertEqual(first .. "-" .. last, "12-14")
    TestRunner:assertEqual(plugin:_chapterContentRange(99), nil)
end)

-- the AI's list of the contents
local function tools(at, scope)
    local pages = {}
    for p = 1, 14 do pages[p] = "Text of page " .. p .. "." end
    return BookTools:new({
        document = { info = { has_pages = true, number_of_pages = 14 },
            getPageText = function(_self, p) return pages[p] end },
        view = { state = { page = at } },
        toc = { toc = PAPER },
    }, { enable_book_text_extraction = true, reading_scope = scope })
end
local function listed(items)
    local out = {}
    for i, item in ipairs(items) do
        out[i] = string.format("%s %d-%d%s", item.title, item.start_page, item.end_page,
            item.continues_past_position and " +" or "")
    end
    return table.concat(out, ", ")
end

TestRunner:test("the contents the AI is handed have every heading", function()
    TestRunner:assertEqual(listed(tools(14, "full"):toc().entries),
        "Method 3-8, Setting 3-4, People 5-5, Tools 5-5, Steps 5-8, Results 9-11, Closing 12-14")
end)

TestRunner:test("a short section on the reader's page does not go on past it; the one that does says so", function()
    TestRunner:assertEqual(listed(tools(5):toc().entries), "Method 3-5 +, Setting 3-4, People 5-5, Tools 5-5, Steps 5-5 +")
    -- (what ends with the reader's page was marked before, and still is)
    TestRunner:assertEqual(listed(tools(4):toc().entries), "Method 3-4 +, Setting 3-4 +")
end)

TestRunner:test("a saved section never ends before it begins", function()
    local first, last = ActionCache.getSectionPageRange({ scope_start_page = 5, scope_end_page = 4 }, { info = { has_pages = true } })
    TestRunner:assertEqual(first .. "-" .. last, "5-5", "one saved with the old rule")
    first, last = ActionCache.getSectionPageRange({ scope_start_page = 5, scope_end_page = 8 }, nil)
    TestRunner:assertEqual(first .. "-" .. last, "5-8")
    -- a reflowable book in a small font: the section and the heading after it on one page
    local doc = { info = { number_of_pages = 200 }, isXPointerInDocument = function() return true end,
        getPageFromXPointer = function(_self, xp) return xp == "/start" and 40 or 40 end }
    first, last = ActionCache.getSectionPageRange({ scope_start_xpointer = "/start", scope_end_xpointer = "/end" }, doc)
    TestRunner:assertEqual(first .. "-" .. last, "40-40")
    first, last = ActionCache.getSectionPageRange({}, nil)
    TestRunner:assertEqual(first, nil)
    TestRunner:assertEqual(last, nil)
end)

TestRunner:test("one rule: no place takes the page before a heading for itself", function()
    local found = {}
    local list = assert(io.popen("cd '" .. PLUGIN_DIR .. "' && ls *.lua koassistant/*/*.lua"))
    for name in list:lines() do
        if name ~= "koassistant/request/scope_resolver.lua" then
            local n = 0
            for line in (source(name) .. "\n"):gmatch("([^\n]*)\n") do
                n = n + 1
                -- toc[i].page - 1, next_entry.page - 1 (a page less one from a list of headings)
                if line:find("toc%[[^%]]+%]%.page%s*%-%s*1") or line:find("[nN]ext[%w_]*%.page%s*%-%s*1") then
                    found[#found + 1] = name .. ":" .. n
                end
            end
        end
    end
    list:close()
    TestRunner:assertEqual(table.concat(found, ", "), "", "ScopeResolver.sectionLastPage says where a section ends")
end)

return TestRunner:summary()
