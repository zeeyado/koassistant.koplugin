-- A part of a document picked by its page numbers, where it has no table of contents to pick a
-- section from (B956): a PDF, a DjVu or an EPUB without one. Until then the rows that start with a
-- section were missing there, or said "This book has no table of contents."
--
--   * ContextExtractor.contents: whether there is one. KOReader builds its list on first use and
--     forgets it when the pages are laid out anew: read by its bare field, a book with chapters
--     could pass for one without. A list of one part is none to pick from (`headings` keeps it).
--   * koassistant/ui/page_range.lua: the numbers the window opens with, what a pick hands on, and
--     every way out of the window (KOReader's own, for two numbers or for one)
--   * AskGPT:_showSectionPicker and _showPagePicker: every door of the section picker gets the
--     window, with its words and where the last saved part ended
--
-- The window itself, on KOReader's real widget: tests/scenarios/s44_pages_without_contents.lua.
-- Run: lua tests/unit/test_page_range.lua  (or lua tests/run_tests.lua --unit)

local PLUGIN_DIR
local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    PLUGIN_DIR = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        PLUGIN_DIR .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end
if not package.loaded["docsettings"] then
    package.loaded["docsettings"] = { getSidecarDir = function() return "/nonexistent.sdr" end }
end
local ContextExtractor = require("koassistant.request.context_extractor")
local ActionCache = require("koassistant.artifacts.action_cache")
local PageRange = require("koassistant.ui.page_range")
local UIManager = require("ui/uimanager")

print("")
print(string.rep("=", 50))
print("  Unit Tests: a part picked by its page numbers")
print(string.rep("=", 50))

-- ── Stand-ins ───────────────────────────────────────────────────────────────

-- A document of `count` pages; `hidden` = the raw pages of a hidden flow; an EPUB unless `pdf`
local function document(count, o)
    o = o or {}
    local hidden = {}
    for _idx, page in ipairs(o.hidden or {}) do hidden[page] = true end
    local doc = { file = "/b/ferry_tolls.pdf", info = { number_of_pages = count, has_pages = o.pdf or false } }
    function doc:hasHiddenFlows() return next(hidden) ~= nil end
    function doc:getPageFlow(page) return hidden[page] and 1 or 0 end
    function doc:getTotalPagesInFlow()
        local n = 0
        for page = 1, count do if not hidden[page] then n = n + 1 end end
        return n
    end
    function doc:getPageNumberInFlow(page)
        local n = 0
        for p = 1, page do if not hidden[p] then n = n + 1 end end
        return n
    end
    return doc
end
local function reader(doc, page, toc)
    return { document = doc, view = { state = { page = page } }, toc = toc or { toc = {} } }
end

-- KOReader's two number windows, as far as the module uses them: the buttons, laid out anew at
-- every change of a number, close_callback at every way out, after the window is gone. The rows go
-- through mergeLayoutInVertical, into the window's `layout` on a device with a D-pad alone (`keys`)
local shown = {}
local keys = false
local function top() return shown[#shown] end
local Spin = {}
Spin.__index = Spin
function Spin:extend(o) return setmetatable(o or {}, { __index = self }) end
function Spin:new(o)
    o = self:extend(o)
    o:update()
    return o
end
function Spin:onClose()
    UIManager:close(self)
    if self.close_callback then self.close_callback() end
    return true
end
function Spin:mergeLayoutInVertical(rows)
    for _idx, row in ipairs(rows.layout or {}) do self.layout[#self.layout + 1] = row end
end
function Spin:build(rows)
    self.layout, self.buttons = {}, rows
    self:mergeLayoutInVertical({ buttons_layout = rows, layout = keys and rows or nil })
end
function Spin:press(text)
    for _idx, row in ipairs(self.buttons) do
        for _j, button in ipairs(row) do
            if button.text == text then return button.callback() end
        end
    end
    error("no button " .. text, 2)
end
function Spin:rows()
    local out = {}
    for _idx, row in ipairs(self.buttons) do
        for _j, button in ipairs(row) do out[#out + 1] = button.text end
    end
    return table.concat(out, " | ")
end
local Double = Spin:extend{}
function Double:update(left, right)
    self.left, self.right = left or self.left_value, right or self.right_value
    local rows = {}
    if self.left_default and self.right_default then
        rows[#rows + 1] = { { text = self.default_text,
            callback = function() self:update(self.left_default, self.right_default) end } }
    end
    if self.extra_text then
        rows[#rows + 1] = { { text = self.extra_text, callback = function()
            self.extra_callback(self.left, self.right)
            self:onClose()
        end } }
    end
    rows[#rows + 1] = {
        { text = self.cancel_text, callback = function() self:onClose() end },
        { text = self.ok_text, callback = function()
            self.callback(self.left, self.right)
            self:onClose()
        end },
    }
    self:build(rows)
end
local Single = Spin:extend{}
function Single:update(value)
    self.value = value or self.value
    self:build({ {
        { text = self.cancel_text, callback = function() self:onClose() end },
        { text = self.ok_text, callback = function() self.callback(self) self:onClose() end },
    } })
end
local DOUBLE, SINGLE = "ui/widget/doublespinwidget", "ui/widget/spinwidget"
local had = { [DOUBLE] = package.loaded[DOUBLE], [SINGLE] = package.loaded[SINGLE],
    show = rawget(UIManager, "show"), close = rawget(UIManager, "close") }
package.loaded[DOUBLE], package.loaded[SINGLE] = Double, Single
UIManager.show = function(_um, w) shown[#shown + 1] = w end
UIManager.close = function(_um, w)
    for i = #shown, 1, -1 do if shown[i] == w then table.remove(shown, i) end end
end

-- Opens the window; what it handed on is in the table returned: { picked, cancelled }
local function open(ui, o)
    local got = { cancelled = 0, picks = 0 }
    o = o or {}
    PageRange.show({ ui = ui, title = "Which pages?", done = o.done, end_only = o.end_only, ok_text = o.ok_text,
        on_select = function(entry)
            got.picks, got.entry = got.picks + 1, entry
            got.still_open = #shown
        end,
        on_cancel = not o.no_cancel and function() got.cancelled = got.cancelled + 1 end or nil })
    return top(), got
end
local function said(entry)
    return string.format("%s [%s-%s]", tostring(entry.title), tostring(entry.start_page), tostring(entry.end_page))
end

-- ── Whether there is a table of contents ────────────────────────────────────
print("")
print("  [whether a book has a table of contents]")

TestRunner:test("KOReader's list is asked for where it is not built yet", function()
    local asked = 0
    local toc = { toc = nil }
    function toc:fillToc() asked = asked + 1; self.toc = { { title = "One", page = 1 }, { title = "Two", page = 5 } } end
    TestRunner:assertEqual(#ContextExtractor.contents(reader(document(9), 1, toc)), 2,
        "a book nobody has asked for its contents yet, or laid out anew, has chapters")
    ContextExtractor.contents(reader(document(9), 1, toc))
    TestRunner:assertEqual(asked, 1, "and is not asked twice")
end)

TestRunner:test("none, one KOReader cannot build, and no book at all", function()
    TestRunner:assertEqual(#ContextExtractor.contents(reader(document(9), 1)), 0)
    TestRunner:assertEqual(#ContextExtractor.contents(reader(document(9), 1,
        { fillToc = function() error("the document is gone") end })), 0)
    TestRunner:assertEqual(#ContextExtractor.contents({}), 0)
    TestRunner:assertEqual(#ContextExtractor.contents(nil), 0)
end)

TestRunner:test("a heading on a hidden page is none to pick", function()
    local toc = { toc = { { title = "One", page = 1 }, { title = "Two", page = 4 }, { title = "Notes", page = 8 } } }
    local function told(...)
        local ui = reader(document(9, { hidden = { ... } }), 2, toc)
        local entries, hidden = ContextExtractor.headings(ui)
        return string.format("%d, %d hidden; to pick: %d", #entries, hidden, #ContextExtractor.contents(ui))
    end
    TestRunner:assertEqual(told(8, 9), "2, 1 hidden; to pick: 2")
    TestRunner:assertEqual(told(4, 5, 8, 9), "1, 2 hidden; to pick: 0", "one that is left names all that is shown")
    TestRunner:assertEqual(told(1, 4, 8, 9), "0, 3 hidden; to pick: 0", "a book whose every heading is hidden")
end)

TestRunner:test("contents that put it all into one part are none", function()
    local function count(doc, ...)
        local toc = {}
        for i, page in ipairs({ ... }) do toc[i] = { title = "part" .. i, page = page } end
        return #ContextExtractor.contents(reader(doc, 1, { toc = toc }))
    end
    TestRunner:assertEqual(count(document(48), 1), 0, "KOReader's own entry for an EPUB of one file")
    TestRunner:assertEqual(count(document(48, { pdf = true }), 1, 1), 0, "a PDF's title, and its file's name under it")
    TestRunner:assertEqual(count(document(48), 1, 1, 30), 3, "with one that begins later there is something to pick")
    TestRunner:assertEqual(count(document(48), 30), 1, "that one alone too")
    local front = document(48, { hidden = { 1, 2, 3 } })
    TestRunner:assertEqual(count(front, 1, 4), 0, "the first page is the first one shown")
    TestRunner:assertEqual(count(front, 1, 5), 1)
end)

TestRunner:test("a part can be picked where there are headings, or pages to count", function()
    TestRunner:assertEqual(ContextExtractor.hasParts(reader(document(2), 1)), true)
    TestRunner:assertEqual(ContextExtractor.hasParts(reader(document(1, { pdf = true }), 1)), false, "a letter has one page")
    TestRunner:assertEqual(ContextExtractor.hasParts({}), false)
    TestRunner:assertEqual(ContextExtractor.hasParts(nil), false)
end)

-- ── The numbers ─────────────────────────────────────────────────────────────
print("")
print("  [the numbers]")

TestRunner:test("the window opens with nothing unread picked", function()
    local function first(...) return table.concat({ PageRange.first(...) }, "-") end
    TestRunner:assertEqual(first(60, 24), "1-24", "up to the reader's page")
    TestRunner:assertEqual(first(60, 24, 15), "16-24", "on from the part saved last")
    TestRunner:assertEqual(first(60, 24, 24), "1-24", "a part that reaches the reader's page is no start")
    TestRunner:assertEqual(first(60, 24, 40), "1-24", "nor one that goes past it")
    TestRunner:assertEqual(first(60, 1), "1-60", "on the first page: all pages")
    TestRunner:assertEqual(first(60, 60), "1-60")
end)

TestRunner:test("a hidden flow's pages are not among them", function()
    local pages = PageRange.pages(document(10, { hidden = { 3, 4, 9, 10 } }))
    local raw = {}
    for n = 1, pages.count do raw[n] = pages.raw(n) end
    TestRunner:assertEqual(table.concat(raw, " "), "1 2 5 6 7 8")
    TestRunner:assertEqual(pages.number(5), 3)
    TestRunner:assertEqual(pages.number(4), 2, "a reader in the hidden part counts as before it")
    TestRunner:assertEqual(pages.number(10), 6)
    pages = PageRange.pages(document(10))
    TestRunner:assertEqual(pages.count .. " " .. pages.raw(7) .. " " .. pages.number(7), "10 7 7")
end)

TestRunner:test("a pick has the shape of a section, in either order", function()
    local doc = document(60, { pdf = true })
    local pages = PageRange.pages(doc)
    local entry = PageRange.entry(doc, pages, 24, 40)
    TestRunner:assertEqual(said(entry), "Pages 24–40 [24-40]")
    TestRunner:assertEqual(entry.depth, 1)
    TestRunner:assertEqual(entry.by_page, true, "nobody takes its name for a heading of the book")
    TestRunner:assertEqual(said(PageRange.entry(doc, pages, 40, 24)), "Pages 24–40 [24-40]", "the later page typed first")
    TestRunner:assertEqual(said(PageRange.entry(doc, pages, 7, 7)), "Page 7 [7-7]")
    TestRunner:assertEqual(said(PageRange.entry(doc, pages, 7.5, 9)), "Pages 7–9 [7-9]", "a number with a fraction, as one can be typed")
    TestRunner:assertEqual(said(PageRange.entry(doc, pages, 1, 24, "Page 24")), "Page 24 [1-24]")
end)

TestRunner:test("where page numbers change with the font, a part is named by its share", function()
    local doc = document(200)
    local pages = PageRange.pages(doc)
    TestRunner:assertEqual(said(PageRange.entry(doc, pages, 1, 50)), "0%–25% [1-50]")
    TestRunner:assertEqual(said(PageRange.entry(doc, pages, 51, 100)), "25%–50% [51-100]", "and goes on where the one before ends")
    TestRunner:assertEqual(said(PageRange.entry(doc, pages, 50, 50)), "25% [50-50]")
    doc = document(10, { hidden = { 1, 2, 9, 10 } })
    pages = PageRange.pages(doc)
    TestRunner:assertEqual(said(PageRange.entry(doc, pages, 1, 3)), "0%–50% [3-5]", "of the pages that show")
end)

-- ── The window ──────────────────────────────────────────────────────────────
print("")
print("  [the window]")

TestRunner:test("its rows and its numbers", function()
    local w = open(reader(document(60, { pdf = true }), 24))
    TestRunner:assertEqual(w:rows(), "Up to my page (1–24) | From my page on (24–60) | Cancel | Next…")
    TestRunner:assertEqual(w.left .. " " .. w.right, "1 24")
    TestRunner:assertEqual(table.concat({ w.left_min, w.left_max, w.right_min, w.right_max }, " "), "1 60 1 60")
    TestRunner:assertEqual(string.format(w.left_precision, 7), "7", "7, not 07")
    TestRunner:assertEqual(w.ok_always_enabled, true, "the first numbers are a pick too")
    w:onClose()
    TestRunner:assertEqual(open(reader(document(60, { pdf = true }), 24), { ok_text = "OK" }):rows():match("[^|]+$"), " OK")
    top():onClose()
    -- on the first page and on the last a row would say all pages, or that page alone
    for _idx, page in ipairs({ 1, 60 }) do
        TestRunner:assertEqual(open(reader(document(60, { pdf = true }), page)):rows(), "Cancel | Next…")
        top():onClose()
    end
end)

for _idx, with_keys in ipairs({ false, true }) do
TestRunner:test("each of the two rows picks in one tap, also after a number was changed, on a device "
        .. (with_keys and "with keys" or "with touch alone"), function()
    keys = with_keys
    local ui = reader(document(60, { pdf = true }), 24)
    local w, got = open(ui)
    w:press("Up to my page (1–24)")
    TestRunner:assertEqual(said(got.entry), "Pages 1–24 [1-24]")
    TestRunner:assertEqual(got.still_open .. " " .. #shown, "0 0", "the window is gone when the next one opens")
    w, got = open(ui)
    w:press("From my page on (24–60)")
    TestRunner:assertEqual(said(got.entry), "Pages 24–60 [24-60]")
    w, got = open(ui)
    w:update(3, 9)
    w:press("Up to my page (1–24)")
    TestRunner:assertEqual(said(got.entry), "Pages 1–24 [1-24]")
    TestRunner:assertEqual(got.picks .. " " .. got.cancelled, "1 0", "a pick is no way back")
end)
end
keys = false

TestRunner:test("the button takes the numbers as they stand", function()
    local w, got = open(reader(document(60, { pdf = true }), 24), { done = 15 })
    w:press("Next…")
    TestRunner:assertEqual(said(got.entry), "Pages 16–24 [16-24]")
    w, got = open(reader(document(60, { pdf = true }), 24))
    w:update(40, 30)
    w:press("Next…")
    TestRunner:assertEqual(said(got.entry), "Pages 30–40 [30-40]")
end)

TestRunner:test("Cancel, a tap outside and Back lead back, once", function()
    local ui = reader(document(60, { pdf = true }), 24)
    local w, got = open(ui)
    w:press("Cancel")
    TestRunner:assertEqual(got.picks .. " " .. got.cancelled, "0 1")
    w, got = open(ui)
    w:onClose()
    TestRunner:assertEqual(got.picks .. " " .. got.cancelled, "0 1")
    w = open(ui, { no_cancel = true })
    w:onClose()
    TestRunner:assertEqual(#shown, 0, "a door with no way back: it closes")
end)

TestRunner:test("one number where only the end counts", function()
    local w, got = open(reader(document(200), 24), { end_only = true })
    TestRunner:assertEqual(w.value .. " " .. w.value_min .. " " .. w.value_max, "24 1 200")
    w:update(160)
    w:press("OK")
    TestRunner:assertEqual(said(got.entry), "Page 160 [1-160]", "from the start, and named by the page in any book")
    w, got = open(reader(document(200), 24), { end_only = true })
    w:onClose()
    TestRunner:assertEqual(got.picks .. " " .. got.cancelled, "0 1")
end)

-- ── The doors ───────────────────────────────────────────────────────────────
print("")
print("  [the doors]")

-- main.lua's own two functions, cut from the source
local function cut(name)
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    local src = f:read("*a")
    f:close()
    local a = assert(src:find("function AskGPT:" .. name .. "(", 1, true), "no " .. name .. " in main.lua")
    local b = assert(src:find("\nend\n", a, true))
    return src:sub(a, b + 4)
end
local AskGPT = {}
do
    -- (the picker as far as the contents: the tree behind it is KOReader's widgets)
    local picker = cut("_showSectionPicker")
    local stop = assert(picker:find("  local raw_total_pages", 1, true))
    picker = picker:sub(1, stop - 1) .. "  self.tree = true\nend\n"
    local env = setmetatable({ AskGPT = AskGPT, T = require("ffi/util").template, _ = function(s) return s end,
        UIManager = UIManager }, { __index = _G })
    local code = picker .. cut("_showPagePicker")
    local chunk = assert(load(code, "=main.lua", "t", env))
    chunk()
end
local saved_sections = {}
local real_get, real_range = ActionCache.getSections, ActionCache.getSectionPageRange
ActionCache.getSections = function(file, prefix)
    return file == "/b/ferry_tolls.pdf" and saved_sections[prefix] or {}
end
ActionCache.getSectionPageRange = function(data) return data.from, data.to end

local function door(ui, action, opts)
    local self = setmetatable({ ui = ui }, { __index = AskGPT })
    function self:_showSectionXrayNameInput(_action, entry, run_variant, on_cancel, from_window)
        self.named = { entry = entry, run_variant = run_variant, on_cancel = on_cancel, from_window = from_window }
    end
    self:_showSectionPicker(action, opts)
    return self
end
local XRAY = { id = "xray", text = "X-Ray" }

TestRunner:test("a book with contents shows them, one without asks for pages", function()
    local ui = reader(document(60, { pdf = true }), 24, { toc = { { title = "One", page = 1 }, { title = "Two", page = 9 } } })
    TestRunner:assertEqual(door(ui, XRAY).tree, true)
    TestRunner:assertEqual(#shown, 0)
    door(reader(document(60, { pdf = true }), 24), XRAY)
    TestRunner:assertEqual(top().title_text, "Section X-Ray: which pages?")
    top():onClose()
    TestRunner:assertEqual(#shown, 0)
end)

TestRunner:test("the X-Ray goes on to its name box with what the start came with", function()
    local back = function() end
    local variant, window = { quick = true }, { state = {} }
    local d = door(reader(document(60, { pdf = true }), 24), XRAY,
        { on_cancel = back, run_variant = variant, from_window = window })
    top():press("Next…")
    TestRunner:assertEqual(said(d.named.entry), "Pages 1–24 [1-24]")
    TestRunner:assertTrue(d.named.run_variant == variant and d.named.from_window == window and d.named.on_cancel == back)
end)

TestRunner:test("every other door gets its own pick, under its own words", function()
    local ui, got = reader(document(60, { pdf = true }), 24), nil
    local function select_(entry) got = entry end
    door(ui, { id = "key_arguments", text = "Key Arguments" }, { on_select = select_, title = "Select Section" })
    TestRunner:assertEqual(top().title_text, "Key Arguments: which pages?")
    top():press("Next…")
    TestRunner:assertEqual(said(got), "Pages 1–24 [1-24]")
    door(ui, {}, { on_select = select_, title = "Which section?", ok_text = "OK" })
    TestRunner:assertEqual(top().title_text, "Which pages?", "a door with no action: the Scope chip")
    top():press("OK")
    door(ui, nil, { on_select = select_, end_only = true })
    TestRunner:assertEqual(top().title_text, "Up to which page?")
    top():press("OK")
    TestRunner:assertEqual(said(got), "Page 24 [1-24]")
end)

TestRunner:test("the numbers go on from the part of the same action saved last before the reader", function()
    saved_sections = {
        [ActionCache.SECTION_PREFIXES.xray] = {
            { data = { from = 1, to = 10 } }, { data = { from = 11, to = 18 } }, { data = { from = 20, to = 50 } } },
        [ActionCache.SECTION_PREFIXES.summary] = { { data = { from = 1, to = 5 } } },
    }
    door(reader(document(60, { pdf = true }), 24), XRAY)
    TestRunner:assertEqual(top().left .. " " .. top().right, "19 24", "one that goes past the reader's page is no start")
    top():onClose()
    door(reader(document(60, { pdf = true }), 24), { id = "summarize_full_document", text = "Document Summary" },
        { on_select = function() end })
    TestRunner:assertEqual(top().left .. " " .. top().right, "6 24", "a summary's parts, not the X-Ray's")
    top():onClose()
    door(reader(document(60, { pdf = true }), 24), { id = "explain_in_context", text = "Explain in Context" },
        { on_select = function() end })
    TestRunner:assertEqual(top().left .. " " .. top().right, "1 24", "an action that saves none")
    top():onClose()
    saved_sections = {}
end)

TestRunner:test("nobody asks KOReader's bare list whether there is something to pick", function()
    local function source(name)
        local f = assert(io.open(PLUGIN_DIR .. "/" .. name, "r"))
        local s = f:read("*a")
        f:close()
        return s
    end
    for _idx, name in ipairs({ "koassistant/ui/dialogs.lua", "koassistant/xray/xray_rows.lua",
            "koassistant/xray/xray_browser.lua", "koassistant/tools/book_tools.lua",
            "koassistant/books/book_settings.lua" }) do
        TestRunner:assertTrue(not source(name):find("toc.toc", 1, true), name .. " reads ui.toc.toc by itself")
    end
    for _idx, name in ipairs({ "showCacheActionPopup", "_showUnifiedActionPopup", "_showXrayScopePopup", "_showSectionPicker" }) do
        TestRunner:assertTrue(not cut(name):find("toc.toc", 1, true), name .. " reads ui.toc.toc by itself")
    end
    -- the chapter quiz, the chapter the reader is in and the ends checkpoints are moved to read
    -- KOReader's own list, and have it built first
    for _idx, name in ipairs({ "_quizOnPageUpdate", "_maybeOfferLastChapterQuiz", "_currentChapterInfo",
            "_ladderChapterBoundaries" }) do
        TestRunner:assertTrue(cut(name):find("self:_filledToc()", 1, true) ~= nil, name .. " may find it empty")
    end
end)

-- ── Everything back ─────────────────────────────────────────────────────────
ActionCache.getSections, ActionCache.getSectionPageRange = real_get, real_range
package.loaded[DOUBLE], package.loaded[SINGLE] = had[DOUBLE], had[SINGLE]
UIManager.show, UIManager.close = had.show, had.close
for name in pairs(package.loaded) do
    if not loaded_before[name] then package.loaded[name] = nil end
end

local ok = TestRunner:summary()
return ok
