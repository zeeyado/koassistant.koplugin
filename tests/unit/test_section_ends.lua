-- Where a section ends (ScopeResolver.sectionLastPage, B956). Five places took "the page before the
-- next heading" for themselves, and two headings on one page gave a section that ends before it
-- begins: "pp 5–4" in the section picker and in the saved X-Ray, which the reader on page 5 was
-- then never inside, and an entry the AI's list of the contents did not have.
-- What a section hands on for its text to begin and end at its headings, how two of them make a
-- range, and when a saved one speaks for a picked one (ScopeResolver.section, span, holds): below.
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

-- a part as one line: its pages, the heading its text begins with, the one it ends before
local function words(part)
    if not part then return "none" end
    return string.format("%d-%d %s > %s", part.start_page, part.end_page,
        part.starts_at and part.starts_at.title or "the page", part.ends_at and part.ends_at.title or "the end")
end
local function section(i) return ScopeResolver.section(PAPER, i, 14) end

TestRunner:test("a section's text stands between two headings, wherever on a page", function()
    TestRunner:assertEqual(words(section(1)), "3-8 Method > Results", "a chapter runs over its own sections")
    TestRunner:assertEqual(words(section(2)), "3-4 Setting > People")
    TestRunner:assertEqual(words(section(3)), "5-5 People > Tools", "two of them on one page")
    TestRunner:assertEqual(words(section(4)), "5-5 Tools > Steps")
    TestRunner:assertEqual(words(section(5)), "5-8 Steps > Results")
    TestRunner:assertEqual(words(section(7)), "12-14 Closing > the end")
    local people = section(3)
    TestRunner:assertEqual(people.depth, 2)
    TestRunner:assertEqual(people.starts_at.index .. ", " .. people.ends_at.index, "3, 4", "their places in the contents")
    TestRunner:assertEqual(people.starts_at.page .. ", " .. people.ends_at.page, "5, 5", "and their pages")
    TestRunner:assertEqual(ScopeResolver.section({ { page = 2 } }, 1, 9).starts_at.title, "", "a heading without words")
end)

TestRunner:test("in a flowing book a heading is a place; one KOReader has moved has its page alone", function()
    -- (contents whose pages do not go up: KOReader writes a neighbour's page into such an entry,
    -- keeps the real one in orig_page and leaves the place, which can be hundreds of pages away)
    local toc = {
        { title = "One", page = 3, depth = 1, xpointer = "/one" },
        { title = "Two", page = 5, orig_page = 90, depth = 1, xpointer = "/two" },
        { title = "Three", page = 8, depth = 1, xpointer = "/three" },
    }
    local one, two = ScopeResolver.section(toc, 1, 20), ScopeResolver.section(toc, 2, 20)
    TestRunner:assertEqual(one.starts_at.xpointer, "/one")
    TestRunner:assertEqual(one.ends_at.xpointer, nil)
    TestRunner:assertEqual(two.starts_at.xpointer, nil)
    TestRunner:assertEqual(two.ends_at.xpointer, "/three")
    TestRunner:assertEqual(words(two), "5-7 Two > Three")
end)

TestRunner:test("from one section to another", function()
    local function span(a, b, whole) return words(ScopeResolver.span(section(a), section(b), whole)) end
    TestRunner:assertEqual(span(2, 6), "3-11 Setting > Closing")
    TestRunner:assertEqual(span(2, 4), "3-5 Setting > Steps")
    TestRunner:assertEqual(span(3, 4), "5-5 People > Steps", "two on one page")
    TestRunner:assertEqual(span(4, 4), "5-5 Tools > Steps", "one twice")
    TestRunner:assertEqual(span(6, 2), "none", "the second begins before the first")
    TestRunner:assertEqual(span(4, 3), "none", "on one page the contents' order tells")
    TestRunner:assertEqual(span(1, 3), "3-5 Method > Tools", "a chapter and one of its own sections: to where that ends")
    TestRunner:assertEqual(span(1, 3, true), "3-8 Method > Results", "or with the chapter whole")
    TestRunner:assertEqual(span(1, 6, true), "3-11 Method > Closing", "which changes nothing for two that follow")
    TestRunner:assertEqual(span(6, 7, true), "9-14 Results > the end")
    -- the last chapter with a section of it: neither has a heading after it
    local last = { { title = "End", page = 9, depth = 1 }, { title = "Notes", page = 10, depth = 2 } }
    local whole = ScopeResolver.span(ScopeResolver.section(last, 1, 14), ScopeResolver.section(last, 2, 14), true)
    TestRunner:assertEqual(words(whole), "9-14 End > the end")
    -- picked by their pages
    TestRunner:assertEqual(words(ScopeResolver.span({ start_page = 2, end_page = 4 }, { start_page = 6, end_page = 9 })),
        "2-9 the page > the end")
end)

TestRunner:test("whether a saved part speaks for a picked one", function()
    local function saved(i)
        local part = section(i)
        return { start_page = part.start_page, end_page = part.end_page, heading = part.starts_at.title,
            next_heading = part.ends_at and part.ends_at.title }
    end
    local function how(a, b, toc) return ScopeResolver.holds(a, b, toc) or "no" end
    TestRunner:assertEqual(how(saved(3), section(3), PAPER), "same")
    TestRunner:assertEqual(how(saved(3), section(4), PAPER), "no", "its neighbour on the same page")
    TestRunner:assertEqual(how(saved(4), section(3), PAPER), "no", "and the other way round")
    TestRunner:assertEqual(how(saved(1), section(4), PAPER), "holds", "a chapter has its sections")
    TestRunner:assertEqual(how(saved(4), section(1), PAPER), "no", "never the other way round")
    TestRunner:assertEqual(how(saved(7), section(7), PAPER), "same", "the last one, with nothing after it")
    TestRunner:assertEqual(how(saved(6), section(2), PAPER), "no", "other pages")
    -- what one of the two does not know is asked of the pages alone, as it was before
    TestRunner:assertEqual(how({ start_page = 5, end_page = 5 }, section(4), PAPER), "same", "saved before this was kept")
    TestRunner:assertEqual(how(saved(4), { start_page = 5, end_page = 5 }, PAPER), "same", "picked by its pages")
    TestRunner:assertEqual(how(saved(3), section(4)), "same", "no contents at hand")
    local renamed = saved(3)
    renamed.heading = "Persons"
    TestRunner:assertEqual(how(renamed, section(4), PAPER), "same", "a heading the contents do not have any more")
    -- a chapter up to the reader's page has no heading after it
    local so_far = saved(1)
    so_far.next_heading = nil
    TestRunner:assertEqual(how(so_far, section(1), PAPER), "holds", "not the chapter's own result, whose last lines it lacks")
    -- two chapters of one name are told apart by their pages
    local twins = { { title = "Notes", page = 2, depth = 1 }, { title = "Notes", page = 6, depth = 1 } }
    TestRunner:assertEqual(how({ start_page = 6, end_page = 9, heading = "Notes" }, ScopeResolver.section(twins, 2, 9), twins), "same")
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
    TestRunner:assertEqual(words(select(3, plugin:_chapterContentRange(3))), "5-5 People > Tools", "with the headings of its text")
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
