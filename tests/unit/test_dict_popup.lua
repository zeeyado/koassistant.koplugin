-- KOReader's dictionaries in the Minimal Popup (B832; the maintainer,
-- 2026-12-04: "yes we should build this. clicking through brings the real
-- window then right, jsut like clikcin thorgh to our KOA answers brings their
-- window").
--
-- Here: which lookups the popup takes, the word's place handed along from a
-- window, what it shows of a result and the turning (pure); a lookup's flow
-- on stand-ins (shown, closed, opened in KOReader's window, kept and taken
-- out, a failed show handing everything back, a word looked up inside the
-- popup, a tapped link, the mark's menu); main.lua's wrapper of showDict, cut
-- from the source; the two doors of the switch. The popup's own foot line and
-- its staying in place are in test_minimal_popup.lua; the real widgets in the
-- real app's scenario.
--
-- Run: lua tests/unit/test_dict_popup.lua  (or lua tests/run_tests.lua --unit)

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
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  KOReader's dictionaries in the Minimal Popup")
print(string.rep("=", 50))

local DictPopup = require("koassistant.ui.dict_popup")
local UIManager = require("ui/uimanager")

local BOXES = { { x = 500, y = 40, w = 60, h = 20 } }
local function results(n)
    local list = {
        { dict = "First Dictionary", word = "sow", definition = "to plant seed\nto scatter" },
        { dict = "Second Dictionary", word = "sowed", definition = "<p>past of sow</p>", is_html = true },
        { dict = "Third Dictionary", word = "sow", definition = "a female pig" },
    }
    local out = {}
    for i = 1, n do out[i] = list[i] end
    return out
end

-- ── Pure ────────────────────────────────────────────────────────────────────

TestRunner:test("which lookups the popup takes: a held word with a place, answered, the switch on", function()
    local function l(over)
        local base = { on = true, boxes = BOXES, results = results(1), open_windows = 0 }
        for k, v in pairs(over or {}) do base[k] = v end
        return base
    end
    TestRunner:assertTrue(DictPopup.takes(l()), "a word held on the page")
    TestRunner:assertFalse(DictPopup.takes(l({ on = false })), "the switch off")
    TestRunner:assertFalse(DictPopup.takes(l({ on = "yes" })), "only a switch that is on")
    TestRunner:assertFalse(DictPopup.takes(l({ is_wiki = true })), "Wikipedia: KOReader's window")
    TestRunner:assertFalse(DictPopup.takes(l({ link = { a = 1 } })), "a word inside a link: that window offers to follow it")
    TestRunner:assertFalse(DictPopup.takes(l({ review = true })), "the word under the Vocabulary builder's review")
    TestRunner:assertFalse(DictPopup.takes(l({ open_windows = 1 })), "a lookup made inside KOReader's window")
    TestRunner:assertFalse(DictPopup.takes(l({ larger = true })), "KOReader's window made larger, which stands in its place")
    TestRunner:assertFalse(DictPopup.takes(l({ boxes = false })), "no place on the screen (the menu's search)")
    TestRunner:assertFalse(DictPopup.takes(l({ boxes = { { x = 1 } } })), "a rectangle that is not one")
    local cancelled = results(1)
    cancelled.lookup_cancelled = true
    TestRunner:assertFalse(DictPopup.takes(l({ results = cancelled })), "an interrupted lookup")
    TestRunner:assertFalse(DictPopup.takes(l({ results = { { dict = "x", no_result = true } } })),
        "no result: KOReader's window offers the next step")
    TestRunner:assertFalse(DictPopup.takes(l({ results = {} })))
    TestRunner:assertFalse(DictPopup.takes(nil))
end)

TestRunner:test("a word's place handed along from a window: this word's, a moment ago", function()
    local clean = function(text) return (text:gsub("%p", "")) end
    local spot = { boxes = BOXES, word = "lantern,", at = 100 }
    TestRunner:assertEqual(DictPopup.spotFor(spot, "lantern", 110, clean), BOXES, "the word as KOReader cleaned it")
    TestRunner:assertEqual(DictPopup.spotFor(spot, "lamp", 110, clean), nil, "another word's place is not this one's")
    TestRunner:assertEqual(DictPopup.spotFor(spot, "lantern", 100 + DictPopup.SPOT_SECONDS + 1, clean), nil, "too long ago")
    TestRunner:assertEqual(DictPopup.spotFor(spot, "lantern", 100 + DictPopup.SPOT_SECONDS, clean), BOXES)
    TestRunner:assertEqual(DictPopup.spotFor({ boxes = BOXES, at = 100 }, "lantern", 101), nil, "a place that names no word")
    TestRunner:assertEqual(DictPopup.spotFor({ boxes = {}, word = "lantern" }, "lantern", 101), nil, "no rectangle")
    TestRunner:assertEqual(DictPopup.spotFor(nil, "lantern", 101), nil)
end)

-- KOReader's sheet for dictionaries justifies unless the switch for its own
-- window is off: in the popup an entry came out stretched to both edges beside
-- answers that were not, and an Arabic one ended its last line at the left
-- (B1017, the maintainer, 2026-12-22: "should auto align left or right
-- depending on script").
TestRunner:test("an entry is aligned as an answer in the popup is: by its script, or as the reader picked", function()
    local HEAD = "\u{0628}\u{0627}\u{0628}"
    local AR = "\u{0643}\u{062A}\u{0628} \u{0643}\u{062A}\u{0628}"
    local how = { to_plain = function(h) return (h:gsub("<[^>]+>", "")) end, fold = string.lower }
    local function shown(result, align)
        how.text_align = align
        result.dict, result.word = "D", HEAD
        return (DictPopup.entryHtml({ result }, 1, "x", "always", how))
    end
    local HW = '<div class="koa-headword"'
    TestRunner:assertEqual(shown({ is_html = true, definition = "<p>" .. AR .. "</p>" }),
        HW .. ' dir="rtl">' .. HEAD .. '</div><div dir="rtl"><p>' .. AR .. "</p></div>", "an Arabic HTML entry, and its headword with it")
    TestRunner:assertEqual(shown({ definition = AR }), HW .. ' dir="rtl">' .. HEAD .. '</div><div class="koa-line" dir="rtl">' .. AR .. "</div>",
        "a plain one")
    TestRunner:assertEqual(shown({ definition = AR }, "left"),
        HW .. ' dir="rtl" style="text-align: right;">' .. HEAD .. '</div><div class="koa-line" dir="rtl" style="text-align: right;">' .. AR .. "</div>",
        "Alignment set to Left (the keyword is the other one in a right-to-left block)")
    TestRunner:assertEqual(shown({ is_html = true, definition = "<ol><li>" .. AR .. "</li></ol>" }),
        HW .. ">" .. HEAD .. "</div><ol><li>" .. AR .. "</li></ol>", "a list stays as it is: its numbers would be gone")
    TestRunner:assertEqual(shown({ is_html = true, definition = "<p>" .. AR .. " writing, a book, a letter</p>" }),
        HW .. ">" .. HEAD .. "</div><p>" .. AR .. " writing, a book, a letter</p>", "an Arabic word explained in English")

    -- the page's rule: after KOReader's own, before the dictionary's
    local MOD = "ui/widget/dictquicklookup"
    local saved = package.loaded[MOD]
    package.loaded[MOD] = { getHtmlDictionaryCss = function(self) return "body { text-align: justify; }" .. (self.css or "") end }
    local css = DictPopup._entryCss({ css = ".own { color: black; }" })
    local picked = DictPopup._entryCss({}, "justify")
    package.loaded[MOD] = saved
    local koreader, ours, own = css:find("text-align: justify", 1, true), css:find("body { text-align: left; }", 1, true),
        css:find(".own {", 1, true)
    TestRunner:assertTrue(koreader and ours and own and koreader < ours and ours < own, css)
    TestRunner:assertTrue(css:sub(-#DictPopup.OWN_CSS) == DictPopup.OWN_CSS, "the popup's rules last")
    TestRunner:assertTrue(picked:find("}body { text-align: justify; }", 1, true) ~= nil, "Alignment set to Justify: " .. picked)
end)

TestRunner:test("what a result shows: the entry as KOReader's window draws it, the headword on top", function()
    local how = { to_plain = function(h) return (h:gsub("<[^>]+>", "")) end, fold = string.lower }
    local HW, LINE = '<div class="koa-headword">', '<div class="koa-line">'
    -- a plain dictionary: every line kept, the headword in bold above it (Always, as shipped)
    local html, text, from = DictPopup.entryHtml(results(2), 1, "sowed", "always", how)
    TestRunner:assertEqual(html, HW .. "sow</div>" .. LINE .. "to plant seed</div>" .. LINE .. "to scatter</div>")
    TestRunner:assertEqual(text, "to plant seed\nto scatter", "the entry as text, as a note keeps it")
    TestRunner:assertEqual(from.dictionary, "First Dictionary")
    TestRunner:assertEqual(from.headword, "sow")
    -- an HTML dictionary: its own HTML, not through text
    TestRunner:assertEqual((DictPopup.entryHtml(results(2), 2, "sowed", "always", how)),
        HW .. "sowed</div><p>past of sow</p>", "Always: the headword even where it is the word")
    TestRunner:assertEqual((DictPopup.entryHtml(results(2), 2, "sowed", "differs", how)), "<p>past of sow</p>",
        "When it differs: none for the word itself")
    TestRunner:assertEqual((DictPopup.entryHtml(results(2), 1, "sowed", "differs", how)),
        HW .. "sow</div>" .. LINE .. "to plant seed</div>" .. LINE .. "to scatter</div>", "and one for another word")
    TestRunner:assertEqual((DictPopup.entryHtml(results(2), 1, "sowed", "never", how)),
        LINE .. "to plant seed</div>" .. LINE .. "to scatter</div>", "Never")
    -- never twice: an entry that starts with its headword
    local lantern = { { dict = "D", word = "lantern", definition = "lantern /lan-tern/\n1. a lamp" } }
    TestRunner:assertEqual((DictPopup.entryHtml(lantern, 1, "lantern", "always", how)),
        LINE .. "lantern /lan-tern/</div>" .. LINE .. "1. a lamp</div>")
    -- a plugin's marks in an HTML entry are not drawn; text is text in a plain one
    local marked = { { dict = "D", word = "w", is_html = true, definition = "<!-- ref:1:2:3 --><b>a</b> b" } }
    TestRunner:assertEqual((DictPopup.entryHtml(marked, 1, "w", "never", how)), "<b>a</b> b")
    local signs = { { dict = "D", word = "w", definition = "a < b & c > d" } }
    TestRunner:assertEqual((DictPopup.entryHtml(signs, 1, "w", "never", how)), LINE .. "a &lt; b &amp; c &gt; d</div>")
    -- each line in its own direction (KOReader's window finds each paragraph's), a blank line kept
    local mixed = { { dict = "D", word = "w", definition = "\u{0643}\u{062A}\u{0628} kataba\n\n  wrote" } }
    TestRunner:assertEqual((DictPopup.entryHtml(mixed, 1, "w", "never", how)),
        '<div class="koa-line" dir="rtl">\u{0643}\u{062A}\u{0628} kataba</div>' .. LINE .. "&#160;</div>"
        .. LINE .. "  wrote</div>", "the spaces of a line kept too")
    -- the headword's own signs as text
    local amp = { { dict = "D", word = "R&D", definition = "research" } }
    TestRunner:assertEqual((DictPopup.entryHtml(amp, 1, "x", "always", how)), HW .. "R&amp;D</div>" .. LINE .. "research</div>")
    -- nothing to show
    TestRunner:assertEqual(DictPopup.entryHtml({ { dict = "x", no_result = true, definition = "nothing" } }, 1, "w", "always", how), nil)
    TestRunner:assertEqual(DictPopup.entryHtml({ { dict = "x", word = "w", definition = "  " } }, 1, "w", "always", how), nil)
    TestRunner:assertEqual(DictPopup.entryHtml({ { dict = "x", word = "w", is_html = true, definition = "<p> </p>" } }, 1, "w",
        "always", how), nil, "an HTML entry with no text")
end)

TestRunner:test("the headword's choice: Always as shipped, the note's choice its own", function()
    TestRunner:assertEqual(DictPopup.headwordMode({}), "always")
    TestRunner:assertEqual(DictPopup.headwordMode(nil), "always")
    TestRunner:assertEqual(DictPopup.headwordMode({ dict_popup_headword = "differs" }), "differs")
    TestRunner:assertEqual(DictPopup.headwordMode({ dict_popup_headword = "never" }), "never")
    TestRunner:assertEqual(DictPopup.headwordMode({ dict_popup_headword = "sometimes" }), "always", "an unknown value")
    TestRunner:assertEqual(DictPopup.headwordMode({ dict_note_headword = "never" }), "always",
        "Headword in the Note is the note's")
    local Schema = require("koassistant.ui.settings_schema")
    TestRunner:assertEqual(Schema.getDefaults()["features.dict_popup_headword"], "always")
end)

TestRunner:test("the dictionary's name at the foot: with several entries as shipped, always, never (B921)", function()
    TestRunner:assertEqual(DictPopup.nameMode({}), "several")
    TestRunner:assertEqual(DictPopup.nameMode(nil), "several")
    TestRunner:assertEqual(DictPopup.nameMode({ dict_popup_name = "always" }), "always")
    TestRunner:assertEqual(DictPopup.nameMode({ dict_popup_name = "never" }), "never")
    TestRunner:assertEqual(DictPopup.nameMode({ dict_popup_name = "sometimes" }), "several", "an unknown value")
    local Schema = require("koassistant.ui.settings_schema")
    TestRunner:assertEqual(Schema.getDefaults()["features.dict_popup_name"], "several")
    -- the schema offers exactly the choices the reader of the setting knows
    local row = Schema:getItemById("dict_popup_name")
    local offered = {}
    for _i, option in ipairs(row.options) do offered[#offered + 1] = option.value end
    table.sort(offered)
    TestRunner:assertEqual(table.concat(offered, " "), "always never several")
    for _i, value in ipairs(offered) do TestRunner:assertTrue(DictPopup.NAME_MODES[value], value) end
    TestRunner:assertEqual(row.depends_on.id, "dictionary_in_popup", "greyed while the popup does not show the dictionary")
    -- the line itself
    TestRunner:assertEqual(DictPopup.footName("several", "First Dictionary", 3), "First Dictionary", "entries to tell apart")
    TestRunner:assertEqual(DictPopup.footName("several", "First Dictionary", 1), nil, "one entry: no line at all")
    TestRunner:assertEqual(DictPopup.footName("always", "First Dictionary", 1), "First Dictionary")
    TestRunner:assertEqual(DictPopup.footName("never", "First Dictionary", 3), nil)
    TestRunner:assertEqual(DictPopup.footName("always", "  ", 3), nil, "a dictionary with no name")
    TestRunner:assertEqual(DictPopup.footName("always", nil, 3), nil)
end)

TestRunner:test("a link of an entry: the word it leads to as KOReader's window reads one, its place on the screen (B921)", function()
    TestRunner:assertEqual(DictPopup.linkedWord("bword://lamp"), "lamp")
    TestRunner:assertEqual(DictPopup.linkedWord("bword://oil lamp"), "oil lamp", "the word as the link names it")
    TestRunner:assertEqual(DictPopup.linkedWord("lamp"), "lamp", "no protocol: the word alone")
    TestRunner:assertEqual(DictPopup.linkedWord("https://example.org/lamp"), nil, "a web page is no entry")
    TestRunner:assertEqual(DictPopup.linkedWord("bword://"), nil, "no word")
    TestRunner:assertEqual(DictPopup.linkedWord(""), nil)
    TestRunner:assertEqual(DictPopup.linkedWord(nil), nil)
    -- held against the installed app's own reading of a link, when there is one to read
    local f = io.open("/Applications/KOReader.app/Contents/koreader/frontend/apps/reader/modules/readerdictionary.lua", "r")
    if f then
        local src = f:read("*a")
        f:close()
        local body = src:match("function ReaderDictionary:onHtmlDictionaryLinkTapped%(dictionary, link%)(.-)\nend\n")
        TestRunner:assertTrue(body ~= nil, "KOReader still follows a dictionary's links in this function")
        TestRunner:assertTrue(body:find('local url_prefix = "bword://"', 1, true) ~= nil, "bword:// names an entry")
        TestRunner:assertTrue(body:find('link.uri:find("://")', 1, true) ~= nil, "any other address is left alone")
        TestRunner:assertTrue(body:find("x = link.x0", 1, true) ~= nil and body:find("{link_box}", 1, true) ~= nil,
            "the link's rectangle is handed on as the looked-up word's place")
    end
    -- the HTML widget gives a link's place in the entry's page, in fractions of a pixel
    local placed = DictPopup.linkOnScreen({ uri = "bword://lamp", x0 = 10.4, y0 = 30.2, x1 = 80.6, y1 = 52.9 }, { x = 100, y = 400 })
    TestRunner:assertEqual(placed.uri, "bword://lamp")
    TestRunner:assertEqual(placed.x0, 110)
    TestRunner:assertEqual(placed.y0, 430)
    TestRunner:assertEqual(placed.x1, 181, "whole pixels: the popup beside it is laid out by them")
    TestRunner:assertEqual(placed.y1, 453)
    TestRunner:assertEqual(DictPopup.linkOnScreen({ uri = "x", x0 = 1, y0 = 2, x1 = 3, y1 = 4 }, nil).x0, 1, "a widget not yet placed")
    TestRunner:assertEqual(DictPopup.linkOnScreen({ uri = "x" }, { x = 1, y = 1 }), nil, "a link with no rectangle")
    TestRunner:assertEqual(DictPopup.linkOnScreen(nil, { x = 1, y = 1 }), nil)
end)

TestRunner:test("turning: one step on or back, round the ends as KOReader's window turns", function()
    TestRunner:assertEqual(DictPopup.turned(1, 3, 1), 2)
    TestRunner:assertEqual(DictPopup.turned(3, 3, 1), 1, "on from the last: the first")
    TestRunner:assertEqual(DictPopup.turned(1, 3, -1), 3, "back from the first: the last")
    TestRunner:assertEqual(DictPopup.turned(2, 3, -1), 1)
    TestRunner:assertEqual(DictPopup.turned(1, 0, 1), 1)
end)

-- ── A lookup's flow, on stand-ins ────────────────────────────────────────────
-- The popup and the chat window that draws the text are stand-ins: what the
-- popup was asked to show is recorded, and the popup stand-in shows itself
-- again through the caller's `again` as the real one does.

local VIEWER, POPUP = "koassistant.ui.chatgptviewer", "koassistant.ui.minimal_popup"
local saved_viewer, saved_popup = package.loaded[VIEWER], package.loaded[POPUP]
local asked = {}           -- every showForResponse's options, in order
local viewers = {}         -- every chat window built
local fail_show = false

local Viewer = {}
function Viewer:new(o)
    o = setmetatable(o or {}, { __index = self })
    o.freed = false
    viewers[#viewers + 1] = o
    return o
end
function Viewer:free() self.freed = true end
function Viewer:vocabularyRow() return { text = "Add to vocabulary builder", callback = function() self.vocab_added = true end } end
function Viewer:dropNote(saved) self.dropped = saved; return true end
-- the entry's drawing: what it was asked to draw, at which size
function Viewer:entryWidget(html, w, h, dialog, opts)
    self.drawn = { html = html, w = w, h = h, dialog = dialog, opts = opts }
    return { drawn = self.drawn }
end

local function popupStandIn(opts)
    -- (where it stands on the screen: a number per popup, so each one's is its own)
    local p = { opts = opts, closed = 0, reopened = 0, place = { x = 71, top = 100 + #asked, bottom = 300, side = "above" } }
    function p:placed() return self.place end
    function p:onClose() self.closed = self.closed + 1; if opts.on_close then opts.on_close() end; return true end
    -- (closed by the reader with nothing after it: test_minimal_popup.lua says when)
    function p:onDismiss() self.dismissed = true; return self:onClose() end
    -- (its rectangle, and what a menu or a list hangs from; to one entry by its number, a long one from its end)
    function p:region() return { x = 71, y = 100, w = 930, h = 200 } end
    function p:keepAnchor() return function(dialog) return { hangs = dialog }, true end end
    function p:turnTo(index, at_end)
        if index == opts.turn.index then return false end
        opts.turn.go(index, self, at_end)
        return true
    end
    function p:toEnd() self.at_end = true end
    function p:reopen() self.reopened = self.reopened + 1; return opts.again and opts.again(self) end
    return p
end
-- What the lookup hands the popup's one menu (MinimalPopup:openMenu puts the
-- popup's shape, its font size and the doors to the settings around it:
-- test_minimal_popup.lua): the words of what is done once, and a tap on one
local function menuTexts(menu)
    local texts = {}
    for _i, row in ipairs(menu.rows) do texts[#texts + 1] = row.text end
    return table.concat(texts, " | ")
end
local function tapRow(menu, text)
    for _i, row in ipairs(menu.rows) do
        if row.text == text then return row.callback() end
    end
    error("no row '" .. text .. "' in: " .. menuTexts(menu), 2)
end
local MinimalPopupStandIn = {
    showForResponse = function(opts)
        asked[#asked + 1] = opts
        if fail_show == "error" then error("a stand-in's failure") end
        if fail_show then return false end
        local p = popupStandIn(opts)
        opts._popup = p
        return true, p
    end,
}

-- KOReader's HTML to text (the shared mock's answers nothing)
local util = require("util")
local saved_to_plain = util.htmlToPlainTextIfHtml
local function useStandIns()
    util.htmlToPlainTextIfHtml = function(h) return (h:gsub("<[^>]+>", "")) end
    package.loaded[VIEWER] = Viewer
    package.loaded[POPUP] = MinimalPopupStandIn
    for i = #asked, 1, -1 do asked[i] = nil end
    for i = #viewers, 1, -1 do viewers[i] = nil end
    fail_show = false
    for i = #DictPopup.open, 1, -1 do DictPopup.open[i] = nil end
end

-- A reader with a word held on the page, and the plugin
local function reader(features)
    local log = { closed = 0, cleared = 0, windows = {}, kept = {}, ran = {}, dismissed = 0, panels = {} }
    local highlight = {
        selected_text = { text = "sowed", pos0 = "p0", pos1 = "p1", sboxes = BOXES },
        clear = function() log.cleared = log.cleared + 1 end,
    }
    local dict = {
        highlight = highlight,
        cleanSelection = function(_self, word) return word end,
        dismissLookupInfo = function() log.dismissed = log.dismissed + 1 end,
    }
    local plugin = {
        ui = { document = { file = "/books/a.epub" }, dictionary = dict },
        -- (the Settings rows read and write the file's own table)
        settings = { data = { features = features }, readSetting = function() return features end, flush = function() end },
        updateConfigFromSettings = function() end,
        action_service = { getAction = function(_s, _ctx, id) return { id = id, text = "Quick Define" } end },
        keepDictionaryDefinition = function(_self, popup, part, opts)
            log.kept[#log.kept + 1] = { popup = popup, part = part, opts = opts }
            return true, { created = true, note = "x" }
        end,
        executeDictAction = function(_self, action, word, window, non_reader, book)
            log.ran[#log.ran + 1] = { action = action.id, word = word, window = window, non_reader = non_reader, book = book }
        end,
        -- (a feature's quick panel, as a hold on its Quick Settings tile shows it)
        showFeaturePanel = function(_self, screen_id, opts)
            log.panels[#log.panels + 1] = { id = screen_id, opts = opts }
        end,
    }
    local function window(d, word, res, boxes, link, close_callback)
        log.windows[#log.windows + 1] = { dict = d, word = word, results = res, boxes = boxes, link = link,
            close_callback = close_callback, flags = {
                non_reader = d._koassistant_non_reader_lookup, book = d._koassistant_lookup_book,
                keep = d._koassistant_keep_selection, window = d._koassistant_lookup_window,
            }, highlight = d.highlight }
        d.dict_window = { changeDictionary = function(_w, index) log.turned_to = index end }
    end
    local function close_callback() log.closed = log.closed + 1 end
    return plugin, dict, window, close_callback, log
end

local ON = { dictionary_in_popup = true }

TestRunner:test("the switch off: KOReader's window, and nothing the lookup carried is touched", function()
    useStandIns()
    local plugin, dict, window, close = reader({})
    dict._koassistant_lookup_book = "/books/b.epub"
    TestRunner:assertFalse(DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close))
    TestRunner:assertEqual(#asked, 0, "no popup")
    TestRunner:assertEqual(dict._koassistant_lookup_book, "/books/b.epub", "for KOReader's window")
end)

TestRunner:test("a word held on the page: the popup beside it, KOReader keeping the word selected", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    TestRunner:assertTrue(DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close))
    local o = asked[1]
    TestRunner:assertEqual(o.text, "to plant seed\nto scatter", "the first dictionary's entry, as text for the window behind")
    -- drawn as KOReader's window draws it, at the popup's size, on its stylesheet for dictionaries
    local drawn = o.content(300, 200, "the popup", 18).drawn
    TestRunner:assertEqual(drawn.html, '<div class="koa-headword">sow</div><div class="koa-line">to plant seed</div>'
        .. '<div class="koa-line">to scatter</div>', "the headword on top (Always, as shipped), every line kept")
    TestRunner:assertEqual(drawn.opts.font_size, 18, "at the popup's font size")
    TestRunner:assertEqual(drawn.dialog, "the popup")
    TestRunner:assertTrue(drawn.opts.css:sub(-#DictPopup.OWN_CSS) == DictPopup.OWN_CSS, "the popup's rules last")
    TestRunner:assertEqual(drawn.opts.folder, nil, "no folder of the dictionary's own")
    TestRunner:assertEqual(o.word_boxes, BOXES, "beside the word")
    TestRunner:assertEqual(o.selection_data.text, "sowed", "the word's passage")
    TestRunner:assertEqual(o.marked, true, "KOReader marks it: no mark of the popup's own over it")
    TestRunner:assertTrue(o.keep ~= nil, "the + to keep it")
    TestRunner:assertEqual(o.turn.index, 1)
    TestRunner:assertEqual(o.turn.count, 2, "two dictionaries to turn through")
    TestRunner:assertEqual(o.viewer.compact_view, true, "drawn by a dictionary window (Dictionary Settings' Plain Text)")
    TestRunner:assertEqual(o.viewer.configuration.features.minimal_buttons, true)
    TestRunner:assertEqual(log.dismissed, 0, "KOReader's showDict takes its 'Looking up' notice away (install)")
    TestRunner:assertEqual(log.cleared, 0, "the word stays selected")
    TestRunner:assertEqual(#DictPopup.open, 1)
    -- a run on words held in the definition is told it is an entry of the reader's dictionary
    local described = o.viewer.describe_window()
    TestRunner:assertEqual(described.kind, "dictionary")
    TestRunner:assertEqual(described.title, "First Dictionary")
    -- a tap outside: the selection comes off at once, the lookup's close callback runs
    o._popup:onClose()
    TestRunner:assertEqual(log.cleared, 1, "KOReader's selection of the word comes off")
    TestRunner:assertEqual(log.closed, 1, "the lookup's close callback")
    TestRunner:assertEqual(#DictPopup.open, 0)
    TestRunner:assertTrue(viewers[1].freed, "the drawing window is let go")
    TestRunner:assertEqual(#log.windows, 0, "KOReader's window never opened")
end)

TestRunner:test("turning: the next dictionary in a popup at the same place, kept or not as it is", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    DictPopup.take(plugin, dict, window, "sowed", results(3), BOXES, nil, close)
    asked[1].turn.go(2, asked[1]._popup)
    TestRunner:assertEqual(asked[1]._popup.reopened, 1, "the popup shows itself again")
    TestRunner:assertEqual(asked[2].text, "past of sow", "the second dictionary's entry")
    TestRunner:assertEqual(asked[2].turn.index, 2)
    TestRunner:assertEqual(asked[2].word_boxes, BOXES, "at the same place")
    TestRunner:assertTrue(viewers[1].freed, "the first entry's drawing window is let go")
    -- a font size change shows the same entry again the same way
    asked[2]._popup:reopen()
    TestRunner:assertEqual(asked[3].text, "past of sow")
    TestRunner:assertEqual(log.closed, 0, "turning ends nothing")
    TestRunner:assertEqual(log.cleared, 0)
    -- each one in the place of the one before (B921): where that popup stood, read at the turn
    TestRunner:assertEqual(asked[1].stay, nil, "the first look is placed by the word")
    TestRunner:assertEqual(asked[2].stay, asked[1]._popup.place, "the second where the first stood")
    TestRunner:assertEqual(asked[3].stay, asked[2]._popup.place, "and after a size change where the second stood")
    -- the dictionary's name beside the count
    TestRunner:assertEqual(asked[1].caption, "First Dictionary")
    TestRunner:assertEqual(asked[2].caption, "Second Dictionary", "the name of the entry shown")
end)

TestRunner:test("one entry: no name unless the reader asked for it always, and a size change places the box by its word again", function()
    useStandIns()
    local plugin, dict, window, close = reader(ON)
    DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
    TestRunner:assertEqual(asked[1].caption, nil, "nothing to tell apart: no line at the foot")
    TestRunner:assertEqual(asked[1].turn, nil)
    asked[1]._popup:reopen()
    TestRunner:assertEqual(asked[2].stay, nil, "a box as narrow as its text stands under its word's middle, at any size")
    useStandIns()
    plugin, dict, window, close = reader({ dictionary_in_popup = true, dict_popup_name = "always" })
    DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
    TestRunner:assertEqual(asked[1].caption, "First Dictionary")
    useStandIns()
    plugin, dict, window, close = reader({ dictionary_in_popup = true, dict_popup_name = "never" })
    DictPopup.take(plugin, dict, window, "sowed", results(3), BOXES, nil, close)
    TestRunner:assertEqual(asked[1].caption, nil, "Never: the count alone")
    TestRunner:assertEqual(asked[1].turn.count, 3)
end)

TestRunner:test("a tapped link to another entry: looked up by KOReader's own function, shown beside the link over the first (B921)", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    local followed = {}
    dict.onHtmlDictionaryLinkTapped = function(self, dictionary, link)
        followed[#followed + 1] = { self = self, dictionary = dictionary, link = link }
        -- (KOReader's function: only the first window keeps the selection)
        self.highlight = nil
    end
    DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
    asked[1].turn.go(2, asked[1]._popup)
    local on_link = asked[2].content(300, 200, "the popup", 18).drawn.opts.on_link
    TestRunner:assertTrue(type(on_link) == "function", "the entry's drawing is handed the popup's link handling")
    -- the HTML widget stands at 120, 400 on the screen; the link's place is in its page
    local box = { dimen = { x = 120, y = 400, w = 500, h = 200 } }
    TestRunner:assertEqual(on_link({ uri = "bword://lamp", x0 = 10.5, y0 = 20, x1 = 70, y1 = 44 }, box), true, "taken")
    TestRunner:assertEqual(#followed, 1)
    TestRunner:assertEqual(followed[1].self, dict, "KOReader's dictionary module's own function")
    TestRunner:assertEqual(followed[1].dictionary, "Second Dictionary", "in the dictionary of the entry shown, as KOReader's window asks")
    TestRunner:assertEqual(followed[1].link.uri, "bword://lamp")
    TestRunner:assertEqual(followed[1].link.x0, 130, "the link's place on the screen")
    TestRunner:assertEqual(followed[1].link.y1, 444)
    -- a web link is a link as in any answer; nothing is looked up
    TestRunner:assertEqual(on_link({ uri = "https://example.org", x0 = 1, y0 = 2, x1 = 3, y1 = 4 }, box), false)
    TestRunner:assertEqual(on_link({ x0 = 1, y0 = 2, x1 = 3, y1 = 4 }, box), false, "a link that names nothing")
    TestRunner:assertEqual(#followed, 1)
    -- KOReader's lookup comes back with the link's rectangle as the word's place: a popup of its own,
    -- over the first, and what is kept there goes on the first word's passage
    local link_boxes = { { x = 130, y = 420, w = 60, h = 24 } }
    TestRunner:assertTrue(DictPopup.take(plugin, dict, window, "lamp", results(1), link_boxes, nil, function() end))
    TestRunner:assertEqual(#DictPopup.open, 2, "the first popup stays under it")
    TestRunner:assertEqual(asked[3].word_boxes, link_boxes, "beside the link")
    TestRunner:assertEqual(asked[3].stay, nil, "placed by the link, not in the first popup's place")
    TestRunner:assertEqual(asked[3].selection_data, nil, "no passage of its own")
    TestRunner:assertTrue(asked[3].keep ~= nil, "it can be kept: on the first word's passage")
    -- the first word's selection is still the first popup's to clear
    asked[3]._popup:onClose()
    TestRunner:assertEqual(log.cleared, 0, "closing the link's popup leaves the first word selected")
    asked[2]._popup:onClose()
    TestRunner:assertEqual(log.cleared, 1, "the first popup's close takes it off, though KOReader's function dropped its own hold of it")
    -- a KOReader with no such function, or one that fails: the link is not the popup's, and nothing breaks
    useStandIns()
    plugin, dict, window, close = reader(ON)
    DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
    on_link = asked[1].content(300, 200, "the popup", 18).drawn.opts.on_link
    TestRunner:assertEqual(on_link({ uri = "bword://lamp", x0 = 1, y0 = 2, x1 = 3, y1 = 4 }, box), false,
        "no function to follow it: a link as in any answer")
    dict.onHtmlDictionaryLinkTapped = function() error("a failure of KOReader's") end
    TestRunner:assertEqual(on_link({ uri = "bword://lamp", x0 = 1, y0 = 2, x1 = 3, y1 = 4 }, box), true,
        "the link was the dictionary's: no External link box for it")
end)

TestRunner:test("a tap inside: KOReader's window for the same lookup, at the entry shown, with all it carried", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    dict._koassistant_non_reader_lookup = true
    dict._koassistant_lookup_book = "/books/b.epub"
    dict._koassistant_lookup_window = { kind = "chat", for_word = "sowed", at = os.time() }
    local highlight = dict.highlight
    DictPopup.take(plugin, dict, window, "sowed", results(3), BOXES, nil, close)
    TestRunner:assertEqual(dict._koassistant_lookup_book, nil, "the popup's while it shows")
    asked[1].turn.go(3, asked[1]._popup)
    dict.highlight = nil  -- (another lookup's, meanwhile)
    asked[2].on_expand()
    local w = log.windows[1]
    TestRunner:assertTrue(w ~= nil, "KOReader's window")
    TestRunner:assertEqual(w.word, "sowed")
    TestRunner:assertEqual(w.boxes, BOXES)
    TestRunner:assertEqual(w.close_callback, close, "the lookup's close callback is that window's now")
    TestRunner:assertEqual(w.highlight, highlight, "and KOReader's selection of the word")
    TestRunner:assertEqual(w.flags.non_reader, true)
    TestRunner:assertEqual(w.flags.book, "/books/b.epub")
    TestRunner:assertEqual(w.flags.window.kind, "chat", "the window the word stands in")
    TestRunner:assertEqual(log.turned_to, 3, "at the entry the popup showed")
    TestRunner:assertEqual(log.cleared, 0, "nothing cleared: that window's close does it")
    TestRunner:assertEqual(log.closed, 0)
    TestRunner:assertEqual(#DictPopup.open, 0)
end)

TestRunner:test("a popup closed by other code: its lookup leaves the open popups, nothing else is touched", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
    local first = asked[1]
    first.turn.go(2, first._popup)
    first.on_gone(first._popup)
    TestRunner:assertEqual(#DictPopup.open, 1, "a popup shown again for the same lookup: the lookup goes on")
    -- closed with no tap (the next tick after it went)
    asked[2].on_gone(asked[2]._popup)
    TestRunner:assertEqual(#DictPopup.open, 0, "out of the list of open popups")
    TestRunner:assertTrue(viewers[2].freed, "its drawing window let go")
    TestRunner:assertEqual(log.cleared, 0, "the selection stays with what closed it, as with KOReader's window")
    TestRunner:assertEqual(log.closed, 0, "and the close callback")
    -- a word held later is no onward lookup of the gone popup's word
    dict.highlight = nil
    DictPopup.take(plugin, dict, window, "plant", results(1), BOXES, nil, function() end)
    TestRunner:assertEqual(asked[3].keep, false, "no passage of the gone popup's to keep it on")
    -- a tap outside, then the tick after: nothing twice
    asked[3]._popup:onClose()
    asked[3].on_gone(asked[3]._popup)
    TestRunner:assertEqual(#DictPopup.open, 0)
end)

TestRunner:test("a turn to an entry with nothing to show: KOReader's window at it", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    local list = results(2)
    list[2] = { dict = "Second Dictionary", word = "sowed", definition = "" }
    DictPopup.take(plugin, dict, window, "sowed", list, BOXES, nil, close)
    asked[1].turn.go(2, asked[1]._popup)
    TestRunner:assertEqual(#asked, 1, "no second popup")
    TestRunner:assertTrue(log.windows[1] ~= nil, "KOReader's window")
    TestRunner:assertEqual(log.turned_to, 2, "at that entry")
    TestRunner:assertEqual(#DictPopup.open, 0)
end)

TestRunner:test("a popup that cannot be shown hands everything back to KOReader's window", function()
    useStandIns()
    local plugin, dict, window, close = reader(ON)
    dict._koassistant_non_reader_lookup = true
    dict._koassistant_lookup_book = "/books/b.epub"
    dict._koassistant_lookup_window = { kind = "chat", for_word = "sowed", at = os.time() }
    fail_show = true
    TestRunner:assertFalse(DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close))
    TestRunner:assertEqual(dict._koassistant_non_reader_lookup, true)
    TestRunner:assertEqual(dict._koassistant_lookup_book, "/books/b.epub")
    TestRunner:assertEqual(dict._koassistant_lookup_window and dict._koassistant_lookup_window.kind, "chat")
    TestRunner:assertEqual(#DictPopup.open, 0)
    TestRunner:assertTrue(viewers[1].freed)
end)

TestRunner:test("the + keeps the shown entry as the word's note, the tick takes it out again", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
    asked[1].turn.go(2, asked[1]._popup)
    local o = asked[2]
    local set
    o.keep.toggle(function(kept) set = kept end)
    local k = log.kept[1]
    TestRunner:assertTrue(k ~= nil, "through the one writer of a kept definition")
    TestRunner:assertEqual(k.opts.stay, true, "the popup stays and shows it kept")
    TestRunner:assertEqual(k.popup.dict_index, 2, "the entry shown")
    TestRunner:assertEqual(k.popup._koassistant_keep_selection.pos0, "p0", "on the word's passage")
    TestRunner:assertEqual(k.popup._koassistant_keep_onward, nil)
    TestRunner:assertEqual(set, true)
    TestRunner:assertEqual(log.cleared, 1, "the word is a highlight now: KOReader's selection of it goes")
    TestRunner:assertEqual(o.keep.current().note, "x")
    -- shown again (a font size): still kept
    o._popup:reopen()
    TestRunner:assertEqual(asked[3].keep.kept, true)
    TestRunner:assertEqual(asked[3].marked, false, "KOReader marks it no longer: the popup's own mark")
    asked[3].keep.toggle(function(kept) set = kept end)
    TestRunner:assertEqual(viewers[#viewers].dropped.note, "x", "taken out through the window's own")
    TestRunner:assertEqual(set, false)
    -- the close clears nothing more and runs the callback once
    asked[3]._popup:onClose()
    TestRunner:assertEqual(log.cleared, 1)
    TestRunner:assertEqual(log.closed, 1)
end)

TestRunner:test("a word held in the popup: its definition beside it, kept on the first word's passage", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
    -- the word held in the popup's text: KOReader holds no selection of it
    dict.highlight = nil
    local held = { { x = 520, y = 300, w = 40, h = 20 } }
    TestRunner:assertTrue(DictPopup.take(plugin, dict, window, "plant", results(1), held, nil, function() end))
    local o = asked[2]
    TestRunner:assertEqual(o.word_boxes, held, "beside the word held in the popup")
    TestRunner:assertEqual(o.selection_data, nil, "no passage of its own on the page")
    TestRunner:assertEqual(o.marked, false)
    TestRunner:assertTrue(o.keep ~= nil, "it can still be kept")
    o.keep.toggle(function() end)
    TestRunner:assertEqual(log.kept[1].popup._koassistant_keep_selection.pos0, "p0", "on the first word's passage")
    TestRunner:assertEqual(log.kept[1].popup._koassistant_keep_onward, true, "as an onward lookup")
    TestRunner:assertEqual(log.cleared, 0, "the first word's selection is the first popup's")
    TestRunner:assertEqual(#DictPopup.open, 2)
    o._popup:onClose()
    TestRunner:assertEqual(#DictPopup.open, 1, "closing it shows the first again")
end)

TestRunner:test("a word looked up from a window: the place handed along, this word's alone", function()
    useStandIns()
    local plugin, dict, window, close = reader(ON)
    dict.highlight = nil
    dict._koassistant_lookup_spot = { boxes = BOXES, word = "sowed", at = os.time() }
    TestRunner:assertTrue(DictPopup.take(plugin, dict, window, "sowed", results(1), nil, nil, close))
    TestRunner:assertEqual(asked[1].word_boxes, BOXES)
    TestRunner:assertEqual(dict._koassistant_lookup_spot, nil, "taken")
    TestRunner:assertEqual(asked[1].keep, false, "no passage to keep it on: no mark")
    -- its corner has the menu's sign, and the menu is the one a word of the page has (B1106)
    TestRunner:assertEqual(menuTexts(asked[1].menu(asked[1]._popup)),
        "Open KOReader's dictionary | Add to vocabulary builder | Quick Define")
    asked[1]._popup:onClose()
    dict._koassistant_lookup_spot = { boxes = BOXES, word = "lantern", at = os.time() }
    TestRunner:assertFalse(DictPopup.take(plugin, dict, window, "sowed", results(1), nil, nil, close),
        "another word's place: KOReader's window")
end)

TestRunner:test("a lookup made while KOReader's window is open stays in KOReader's windows", function()
    useStandIns()
    local DQL = "ui/widget/dictquicklookup"
    local had = package.loaded[DQL]
    package.loaded[DQL] = { window_list = { {} } }
    local plugin, dict, window, close = reader(ON)
    local ok, taken = pcall(DictPopup.take, plugin, dict, window, "sowed", results(1), BOXES, nil, close)
    package.loaded[DQL] = had
    TestRunner:assertTrue(ok)
    TestRunner:assertFalse(taken)
end)

TestRunner:test("the menu behind the +: KOReader's dictionary, the Vocabulary builder, the Bypass Action, titled by the dictionary", function()
    useStandIns()
    local features = { dictionary_in_popup = true }
    local plugin, dict, window, close, log = reader(features)
    dict._koassistant_non_reader_lookup = true
    dict._koassistant_lookup_book = "/books/b.epub"
    DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
    local o = asked[1]
    local real_close = UIManager.close
    UIManager.close = function() end
    o._popup.list_place = {}  -- (the dictionary's name is there to tap: no row for the list)
    local ok, err = pcall(function()
        local menu = o.menu(o._popup)
        TestRunner:assertEqual(menu.title, "First Dictionary", "titled by the dictionary shown")
        TestRunner:assertEqual(menuTexts(menu), "Open KOReader's dictionary | Add to vocabulary builder | Quick Define")
        -- the Bypass Action runs on the word, then the popup goes
        tapRow(menu, "Quick Define")
        TestRunner:assertEqual(log.ran[1].action, "quick_define")
        TestRunner:assertEqual(log.ran[1].word, "sowed")
        TestRunner:assertEqual(log.ran[1].non_reader, true)
        TestRunner:assertEqual(log.ran[1].book, "/books/b.epub", "the lookup's book")
        TestRunner:assertEqual(o._popup.closed, 1, "the popup closes after the run started")
        TestRunner:assertEqual(log.closed, 1)
    end)
    UIManager.close = real_close
    if not ok then error(err, 0) end

    -- after a change of the settings (the menu's own switches, a feature's panel): shown again by the
    -- lookup's own way while the popup is on (what asks for it: test_minimal_popup.lua)
    useStandIns()
    plugin, dict, window, close, log = reader(features)
    DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
    o = asked[1]
    TestRunner:assertEqual(o.viewer._plugin, plugin, "the window behind the popup knows the plugin: the settings are asked of it")
    TestRunner:assertEqual(o.viewer.configuration.features.minimal_buttons, true, "and is a dictionary's: Dictionary Settings… is its door")
    TestRunner:assertEqual(o.off(), false)
    local shown, popup = o.again(o._popup)
    TestRunner:assertEqual(shown, true)
    TestRunner:assertEqual(popup, asked[2]._popup, "the new popup is handed back: its menu opens over it")
    -- switched off there: this lookup in KOReader's own window (the popup's way out for a tap inside)
    features.dictionary_in_popup = false
    TestRunner:assertEqual(o.off(), true)
    o.on_expand()
    TestRunner:assertEqual(#log.windows, 1, "KOReader's window for the same lookup")
    TestRunner:assertEqual(log.windows[1].word, "sowed")
end)

-- ── Level with KOReader's window (B1009) ────────────────────────────────────
-- The windows shown and closed and the work put off to the next tick, recorded
local function recorded(fn)
    local real = { show = UIManager.show, close = UIManager.close, nextTick = UIManager.nextTick }
    local rec = { shown = {}, closed = {}, ticks = {} }
    UIManager.show = function(_self, w) rec.shown[#rec.shown + 1] = w end
    UIManager.close = function(_self, w) rec.closed[#rec.closed + 1] = w end
    UIManager.nextTick = function(_self, tick) rec.ticks[#rec.ticks + 1] = tick end
    local ok, err = pcall(fn, rec)
    UIManager.show, UIManager.close, UIManager.nextTick = real.show, real.close, real.nextTick
    if not ok then error(err, 0) end
end
local function rowTexts(dialog)
    local texts = {}
    for _i, row in ipairs(dialog.buttons) do texts[#texts + 1] = row[1] and row[1].text or "" end
    return table.concat(texts, " | ")
end

TestRunner:test("the list of the entries: the word and its dictionary on each row, the shown one bold, a tap goes to it (B1009)", function()
    useStandIns()
    local plugin, dict, window, close = reader(ON)
    local list = results(3)
    list[2].ifo_lang = { lang_in = "en", lang_out = "ja" }
    DictPopup.take(plugin, dict, window, "sowed", list, BOXES, nil, close)
    asked[1].turn.go(2, asked[1]._popup)
    recorded(function(rec)
        local popup = asked[2]._popup
        asked[2].turn.list(popup)
        local dialog = rec.shown[1]
        TestRunner:assertEqual(#dialog.buttons, 3, "a row each")
        TestRunner:assertEqual(dialog.width, 930, "as wide as the popup it hangs from")
        TestRunner:assertEqual(dialog.anchor().hangs, dialog)
        for i, row in ipairs(dialog.buttons) do
            TestRunner:assertEqual(row[1].text, list[i].word)
            TestRunner:assertEqual(row[2].text, list[i].dict)
            TestRunner:assertEqual(row[1].font_bold, i == 2, "bold: the one that is shown")
            TestRunner:assertEqual(row[2].font_bold, i == 2)
            TestRunner:assertEqual(row[2].width, 558, "the dictionary has the wider column")
            TestRunner:assertEqual(row[1].align .. row[2].align, "leftleft")
        end
        TestRunner:assertEqual(dialog.buttons[2][1].lang, "en", "the letters' forms the dictionary asks for")
        TestRunner:assertEqual(dialog.buttons[2][2].lang, "ja")
        TestRunner:assertEqual(dialog.buttons[1][1].lang, nil)
        -- to the third, from its start, in the place of this one
        dialog.buttons[3][2].callback()
        TestRunner:assertEqual(rec.closed[1], dialog, "the list closes first")
        TestRunner:assertEqual(asked[3].turn.index, 3)
        TestRunner:assertEqual(asked[3].text, "a female pig")
        TestRunner:assertEqual(asked[3].stay, popup.place)
        TestRunner:assertEqual(asked[3]._popup.at_end, nil)
        -- the one that is shown already: the list closes, nothing else
        asked[3].turn.list(asked[3]._popup)
        rec.shown[2].buttons[3][1].callback()
        TestRunner:assertEqual(#asked, 3)
        TestRunner:assertEqual(rec.closed[2], rec.shown[2])
    end)
    -- one entry: nothing to list
    useStandIns()
    plugin, dict, window, close = reader({ dictionary_in_popup = true, dict_popup_name = "always" })
    DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
    TestRunner:assertEqual(asked[1].turn, nil)
end)

TestRunner:test("back to the entry before with a page key: shown from its end, once (B1009)", function()
    useStandIns()
    local plugin, dict, window, close = reader(ON)
    DictPopup.take(plugin, dict, window, "sowed", results(3), BOXES, nil, close)
    asked[1].turn.go(3, asked[1]._popup, true)
    TestRunner:assertEqual(asked[2]._popup.at_end, true)
    asked[2]._popup:reopen()
    TestRunner:assertEqual(asked[3]._popup.at_end, nil, "another font size shows it as any entry")
    asked[3].turn.go(1, asked[3]._popup)
    TestRunner:assertEqual(asked[4]._popup.at_end, nil)
end)

TestRunner:test("the menu's rows for another word and, where no name is shown to tap, for the list (B1009)", function()
    useStandIns()
    local plugin, dict, window, close = reader({ dictionary_in_popup = true, dict_popup_name = "never" })
    dict.onShowDictionaryLookup = function() end
    DictPopup.take(plugin, dict, window, "sowed", results(3), BOXES, nil, close)
    recorded(function(rec)
        local o = asked[1]
        TestRunner:assertEqual(menuTexts(o.menu(o._popup)),
            "Open KOReader's dictionary | Look up another word… | Show all 3 entries… | Add to vocabulary builder | Quick Define")
        tapRow(o.menu(o._popup), "Show all 3 entries…")
        TestRunner:assertEqual(#rec.shown[1].buttons, 3, "the same list")
        -- the name is there: its tap opens the list
        o._popup.list_place = { x = 0 }
        TestRunner:assertTrue(menuTexts(o.menu(o._popup)):find("Show all", 1, true) == nil)
    end)
    -- one entry: no list
    useStandIns()
    plugin, dict, window, close = reader(ON)
    dict.onShowDictionaryLookup = function() end
    DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
    TestRunner:assertEqual(menuTexts(asked[1].menu(asked[1]._popup)),
        "Open KOReader's dictionary | Look up another word… | Add to vocabulary builder | Quick Define")
end)

-- KOReader's box for a word to look up: it closes right before the lookup it
-- asks for, in the same call. `newer`: a release that takes the word handed over
local function withBox(dict, newer, log)
    local class = { onLookupWord = function(self, word, is_sane, boxes, highlight, link, close_callback)
        log[#log + 1] = { self = self, word = word, is_sane = is_sane, boxes = boxes, highlight = highlight, link = link,
            close_callback = close_callback, by_name = self._koassistant_explicit_dictionary,
            wrapper = rawget(self, "onLookupWord") }
        return true
    end }
    setmetatable(dict, { __index = class })
    dict.onShowDictionaryLookup = function(module, selection)
        local box = { text = newer and selection or "", freed = 0 }
        function box:getInputText() return self.text end
        function box:setInputText(text) self.text = text end
        function box:onCloseWidget() self.freed = self.freed + 1 end
        module.dictionary_lookup_dialog = box
    end
end

TestRunner:test("another word: KOReader's own box with this word in it, the answer beside the same word over this popup (B1009)", function()
    for _i, newer in ipairs({ true, false }) do
        useStandIns()
        local plugin, dict, window, close = reader(ON)
        dict._koassistant_lookup_book = "/books/b.epub"
        local lookups = {}
        withBox(dict, newer, lookups)
        DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
        recorded(function(rec)
            tapRow(asked[1].menu(asked[1]._popup), "Look up another word…")
            local box = dict.dictionary_lookup_dialog
            TestRunner:assertEqual(box.text, "sowed", "the word to change, on every release")
            TestRunner:assertEqual(rawget(dict, "onLookupWord"), nil, "nothing is stood in for while the box is open")
            -- its Search button: the box closes, then the lookup, in one call
            box.text = "plant"
            box:onCloseWidget()
            TestRunner:assertEqual(box.freed, 1, "KOReader's own close runs")
            dict:onLookupWord(box:getInputText(), true)
            local l = lookups[1]
            TestRunner:assertEqual(l.word, "plant")
            TestRunner:assertEqual(l.is_sane, true, "as KOReader's box asks: typed words are not cleaned")
            TestRunner:assertEqual(l.boxes[1].x .. " " .. l.boxes[1].w, "500 60", "beside the word this popup stands at")
            TestRunner:assertTrue(l.boxes ~= BOXES and l.boxes[1] ~= BOXES[1], "on rectangles of its own")
            TestRunner:assertEqual(l.by_name, true, "KOReader's dictionary by name: no X-Ray card, no bypass")
            TestRunner:assertEqual(l.wrapper, nil, "KOReader's own function is back before the lookup runs")
            TestRunner:assertEqual(dict._koassistant_explicit_dictionary, nil, "the mark is that one call's")
            for _j, tick in ipairs(rec.ticks) do tick() end
            dict:onLookupWord("later", false, { { x = 1, y = 2, w = 3, h = 4 } }, "KOReader's highlight")
            TestRunner:assertEqual(lookups[2].highlight, "KOReader's highlight", "any later lookup is KOReader's as ever")
            TestRunner:assertEqual(lookups[2].by_name, nil)
        end)
        -- its results: a popup over the first, kept on the first word's passage, no sentence of the
        -- book's with a run on it, and the book the first lookup is for
        dict.highlight = nil
        DictPopup.madeInside(dict, "plant")   -- (as main.lua's wrapper of showDict asks: below)
        TestRunner:assertTrue(DictPopup.take(plugin, dict, window, "plant", results(1), lookups[1].boxes, nil, function() end))
        TestRunner:assertEqual(#DictPopup.open, 2)
        TestRunner:assertEqual(DictPopup.open[2].onward, true)
        TestRunner:assertEqual(DictPopup.open[2].flags.non_reader, true)
        TestRunner:assertEqual(DictPopup.open[2].flags.lookup_book, "/books/b.epub")
        TestRunner:assertEqual(DictPopup.open[1].flags.non_reader, nil, "the first word stands on the page")
    end
end)

TestRunner:test("another word with one of the reader's presets, and a box that is cancelled (B1009)", function()
    useStandIns()
    local plugin, dict, window, close = reader(ON)
    local lookups, wrapped = {}, {}
    withBox(dict, true, lookups)
    -- the plugin's own wrapper stands on the module (the dictionary bypass)
    local native = getmetatable(dict).__index.onLookupWord
    local wrapper = function(self, ...) wrapped[#wrapped + 1] = self._koassistant_explicit_dictionary return native(self, ...) end
    dict.onLookupWord = wrapper
    DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
    recorded(function(rec)
        local function ask()
            tapRow(asked[1].menu(asked[1]._popup), "Look up another word…")
            return dict.dictionary_lookup_dialog
        end
        -- a preset: KOReader hands on its selection of the first word and a callback that puts the
        -- reader's dictionaries back
        local restored = function() end
        ask():onCloseWidget()
        dict:onLookupWord("plant", true, nil, dict.highlight, nil, restored)
        TestRunner:assertEqual(lookups[1].highlight, nil, "the first word's selection stays the first popup's")
        TestRunner:assertEqual(lookups[1].close_callback, restored)
        TestRunner:assertEqual(#wrapped, 1, "through the wrapper that stood there")
        TestRunner:assertEqual(wrapped[1], true)
        TestRunner:assertEqual(rawget(dict, "onLookupWord"), wrapper, "put back as it was")
        -- cancelled: no lookup follows, and by the next tick nothing stands in for KOReader's function
        ask():onCloseWidget()
        TestRunner:assertTrue(rawget(dict, "onLookupWord") ~= wrapper)
        rec.ticks[#rec.ticks]()
        TestRunner:assertEqual(rawget(dict, "onLookupWord"), wrapper)
        TestRunner:assertEqual(#lookups, 1)
    end)
end)

TestRunner:test("a lookup of a linked word has no sentence of the book's either, and is of the first lookup's book (B1009)", function()
    useStandIns()
    local plugin, dict, window, close, log = reader(ON)
    DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
    dict.highlight = nil
    DictPopup.madeInside(dict, "lamp")
    DictPopup.take(plugin, dict, window, "lamp", results(1), BOXES, nil, function() end)
    recorded(function() tapRow(asked[2].menu(asked[2]._popup), "Quick Define") end)
    TestRunner:assertEqual(log.ran[1].word, "lamp")
    TestRunner:assertEqual(log.ran[1].non_reader, true, "the page's selection is the first word's: its sentence is not this word's")
    TestRunner:assertEqual(log.ran[1].book, nil, "the open book's")
    -- a window that says whose a word is keeps its say
    useStandIns()
    plugin, dict, window, close = reader(ON)
    dict._koassistant_lookup_book = "/books/b.epub"
    DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
    dict.highlight, dict._koassistant_non_reader_lookup, dict._koassistant_lookup_book = nil, true, "/books/c.epub"
    DictPopup.madeInside(dict, "lamp")
    DictPopup.take(plugin, dict, window, "lamp", results(1), BOXES, nil, function() end)
    TestRunner:assertEqual(DictPopup.open[2].flags.lookup_book, "/books/c.epub")
end)

-- The rule itself is DictButtons.madeInside's (test_dict_buttons.lua); here,
-- which windows are asked (B1161)
TestRunner:test("a lookup made inside a dictionary window: the small popup and KOReader's windows say what they know", function()
    local MOD = "ui/widget/dictquicklookup"
    local had = package.loaded[MOD]
    local class = { window_list = {} }
    package.loaded[MOD] = class
    local ok, err = pcall(function()
        useStandIns()
        local plugin, dict, window, close = reader(ON)
        local function after(word)
            dict._koassistant_non_reader_lookup, dict._koassistant_lookup_book, dict._koassistant_lookup_window = nil, nil, nil
            DictPopup.madeInside(dict, word)
            return tostring(dict._koassistant_non_reader_lookup) .. " " .. tostring(dict._koassistant_lookup_book)
                .. " " .. tostring(dict._koassistant_lookup_window and dict._koassistant_lookup_window.kind)
        end
        TestRunner:assertEqual(after("plant"), "nil nil nil", "no window is open: the menu's search, the page")
        -- a word of a chat of another book, in the small popup
        dict._koassistant_non_reader_lookup, dict._koassistant_lookup_book = true, "/books/b.epub"
        dict._koassistant_lookup_window = { kind = "chat", for_word = "sowed", at = os.time() }
        TestRunner:assertTrue(DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close))
        dict.highlight = nil
        TestRunner:assertEqual(after("sowed"), "true /books/b.epub chat", "the same word, looked up again there")
        TestRunner:assertEqual(after("\u{201C}Sowed,"), "true /books/b.epub chat", "whatever its marks and capitals")
        TestRunner:assertEqual(after("plant"), "true /books/b.epub nil", "another word: of that book, in no sentence of its chat")
        -- KOReader's windows alone (the popup gone), one over the other: a word of the page, a link's word over it
        DictPopup.open[1] = nil
        class.window_list = { { word = "lantern" }, { word = "table", _koassistant_non_reader = true } }
        TestRunner:assertEqual(after("lantern"), "nil nil nil", "the page's word again: its sentence is the page's")
        TestRunner:assertEqual(after("table"), "true nil nil")
        TestRunner:assertEqual(after("brass"), "true nil nil")
        -- KOReader's Wikipedia window has the same box, with Search dictionary in it
        class.window_list = { { word = "lantern", is_wiki = true } }
        TestRunner:assertEqual(after("table"), "true nil nil", "opened from the page: another word is another word")
        TestRunner:assertEqual(after("lantern"), "nil nil nil")
        table.insert(class.window_list, 1, { word = "lantern", _koassistant_non_reader = true, _koassistant_lookup_book = "/books/b.epub" })
        TestRunner:assertEqual(after("lantern"), "true /books/b.epub nil", "over a dictionary window: what that one knows")
    end)
    package.loaded[MOD] = had
    for i = #DictPopup.open, 1, -1 do DictPopup.open[i] = nil end
    if not ok then error(err, 0) end
end)

-- KOReader makes its window larger by looking the word up again: the window is
-- off its list of open ones by then, and the small popup took the lookup, so
-- that two fingers on KOReader's window brought the popup back over it (B1161)
TestRunner:test("KOReader's window made larger stays KOReader's window", function()
    local MOD = "ui/widget/dictquicklookup"
    local had = package.loaded[MOD]
    local class = { window_list = {}, temp_large_window_request = { dict_index = 2, is_large_window = true } }
    package.loaded[MOD] = class
    local ok, err = pcall(function()
        useStandIns()
        local plugin, dict, window, close = reader(ON)
        dict._koassistant_lookup_book = "/books/b.epub"
        TestRunner:assertFalse(DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close))
        TestRunner:assertEqual(#asked, 0, "no popup")
        TestRunner:assertEqual(dict._koassistant_lookup_book, "/books/b.epub", "what goes along is that window's")
        -- a request that names no entry is none (KOReader's text viewer asks for a size that way)
        class.temp_large_window_request = {}
        TestRunner:assertTrue(DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close))
    end)
    package.loaded[MOD] = had
    if not ok then error(err, 0) end
end)

TestRunner:test("KOReader's larger window is as the popup and the marks take it", function()
    local f = io.open("/Applications/KOReader.app/Contents/koreader/frontend/ui/widget/dictquicklookup.lua", "r")
    if not f then print("    (skipped: no installed KOReader)") return end
    local src = f:read("*a")
    f:close()
    local s = assert(src:find("function DictQuickLookup:setTemporaryLargeWindowMode()", 1, true), "the function that is wrapped")
    local body = src:sub(s, (assert(src:find("\nend\n", s, true))))
    TestRunner:assertTrue(body:find("return false", 1, true) ~= nil, "false where the window is large already")
    TestRunner:assertTrue(body:find("DictQuickLookup.temp_large_window_request = {", 1, true) ~= nil
        and body:find("dict_index = ", 1, true) ~= nil, "it leaves word of the entry to show")
    TestRunner:assertTrue(body:find("table.remove(DictQuickLookup.window_list", 1, true) ~= nil, "this window is off the list first")
    TestRunner:assertTrue(body:find('Event:new("LookupWord", self.word, true, self.word_boxes, self.highlight, nil, function()', 1, true) ~= nil,
        "and the word is looked up again: a word that needs no cleaning, something to do at the end")
end)

TestRunner:test("the word stays marked a moment after a popup the reader closed, as after KOReader's window (B1009)", function()
    local MARK = "koassistant.ui.selection_mark"
    local had = package.loaded[MARK]
    local marked = {}
    package.loaded[MARK] = { linger = function(ui, selection) marked[#marked + 1] = { ui = ui, selection = selection } return true end }
    local ok, err = pcall(function()
        useStandIns()
        local plugin, dict, window, close, log = reader(ON)
        DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
        asked[1]._popup:onDismiss()
        TestRunner:assertEqual(log.cleared, 1, "KOReader's selection goes at once: a tap is a tap")
        TestRunner:assertEqual(#marked, 1, "the plugin's own mark stays for that moment")
        TestRunner:assertEqual(marked[1].ui, plugin.ui)
        TestRunner:assertEqual(marked[1].selection.pos0, "p0")
        -- a row that leads somewhere else (the Bypass Action): nothing to look back at
        useStandIns()
        plugin, dict, window, close, log = reader(ON)
        DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
        asked[1]._popup:onClose()
        TestRunner:assertEqual(log.cleared, 1)
        TestRunner:assertEqual(#marked, 1)
        -- a kept definition's word is a highlight; a word looked up in the popup is not on the page
        useStandIns()
        plugin, dict, window, close = reader(ON)
        DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
        dict.highlight = nil
        DictPopup.take(plugin, dict, window, "plant", results(1), BOXES, nil, function() end)
        asked[2]._popup:onDismiss()
        TestRunner:assertEqual(#marked, 1, "closing the second popup: the first still shows, its word selected")
        asked[1].keep.toggle(function() end)
        asked[1]._popup:onDismiss()
        TestRunner:assertEqual(#marked, 1, "kept: a highlight stands there")
    end)
    package.loaded[MARK] = had
    if not ok then error(err, 0) end
end)

-- ── The row of buttons under an entry (Buttons in the Popup, B1009) ─────────
-- The engine that lays the buttons out is test_window_buttons.lua's, the
-- popup that shows them test_minimal_popup.lua's: here, which buttons a
-- lookup has and what each does.

-- Everything a reader's KOReader and this plugin can have for the row, on the
-- reader's word: `did` says in which order things happened
local function rowReader(more)
    local features = { dictionary_in_popup = true, dict_popup_row = true }
    for k, v in pairs(more or {}) do features[k] = v end
    local plugin, dict, window, close, log = reader(features)
    log.did = {}
    local function did(what) log.did[#log.did + 1] = what end
    local ui = plugin.ui
    ui.highlight = dict.highlight
    ui.annotation, ui.vocabbuilder = {}, {}
    ui.wikipedia = {}
    ui.handleEvent = function(_u, event) did("event") log.event = event end
    ui.search = { searchText = function(_s, text) did("search " .. text) end }
    dict.onShowDictionaryLookup = function() did("box") end
    local actions = {
        quick_define = { id = "quick_define", text = "Quick Define" },
        dictionary = { id = "dictionary", text = "Dictionary" },
        translate = { id = "translate", text = "Translate" },
        look_up_xray = { id = "look_up_xray", text = "Look up in X-Ray", requires_xray_cache = true },
    }
    log.actions = actions
    log.list = { actions.dictionary, { id = "chat", text = "Chat", menu_button = true }, actions.translate }
    plugin.action_service = {
        getAction = function(_s, _ctx, id) return actions[id] end,
        getDictionaryPopupActionObjects = function(_s, has_open, path)
            log.asked_list = { has_open = has_open, path = path }
            return log.list
        end,
    }
    plugin._translateAction = function() return actions.translate end
    plugin.chatAboutLookup = function(_p, lookup) did("chat") log.chat = lookup end
    plugin.showDictionaryPopupManager = function() did("choose") end
    local run = plugin.executeDictAction
    plugin.executeDictAction = function(p, action, word, handed, non_reader, book, variant)
        did("run " .. action.id)
        log.place = ui.highlight and ui.highlight.selected_text
        run(p, action, word, handed, non_reader, book)
        log.ran[#log.ran].variant = variant
        if log.fails then error("a stand-in's failure", 0) end
    end
    return plugin, dict, window, close, log, features
end

-- A lookup taken, with its popup's buttons as the engine would build them:
-- each a table by its id, and the shown ones in a stand-in of KOReader's
-- table of buttons
local function rowOf(o)
    local popup, defs, order = o._popup, {}, {}
    popup.setKept = function(p, kept) p.said_kept = kept end
    popup.setHighlighted = function(p, yes) p.said_highlighted = yes end
    popup.expand = function(p) p.expanded = true end
    local shown = {}
    popup.button_table = { getButtonById = function(_t, id) return shown[id] end }
    popup.width, popup.button_padding = 600, 0
    popup._plugin, popup.configuration = o.viewer._plugin, o.viewer.configuration
    for _i, def in ipairs(o.buttons.defs(popup)) do
        TestRunner:assertEqual(defs[def.id], nil, "twice: " .. def.id)
        defs[def.id], order[#order + 1] = def, def.id
        local button = { text = def.text_func and def.text_func() or def.text, width = 100, frame = {}, dimen = { of = def.id } }
        button.setText = function(b, text) b.text = text end
        button.disable = function(b) b.disabled = true end
        shown[def.id] = button
    end
    return defs, order, shown, popup
end
-- (what the row's code asks for that the shared mock has not)
local RealPanel = require("koassistant.ui.quick_panel")
local function withRowParts(fn)
    local names = { note = "koassistant.chat.highlight_note", hold = "koassistant.ui.action_hold",
        panel = "koassistant.ui.quick_panel" }
    local saved, parts = {}, { held = {}, panel = {}, note = { deleted = {} } }
    for key, name in pairs(names) do saved[key] = package.loaded[name] end
    package.loaded[names.note] = {
        mark = function(ui, selection)
            parts.note.asked = { ui = ui, selection = selection }
            return parts.note.answer
        end,
        deleteHighlight = function(ui, annotation) parts.note.deleted[#parts.note.deleted + 1] = { ui = ui, annotation = annotation } end,
    }
    package.loaded[names.hold] = { show = function(plugin, action, opts)
        parts.held[#parts.held + 1] = { plugin = plugin, action = action, opts = opts }
    end }
    package.loaded[names.panel] = setmetatable({ row = function(plugin, id)
        parts.panel.asked = { plugin = plugin, id = id }
        return { value = "Quick Define", pick = function(done, anchor) parts.panel.done, parts.panel.anchor = done, anchor end }
    end }, { __index = RealPanel })
    local Device = require("device")
    local had = { has = rawget(Device, "hasClipboard"), input = rawget(Device, "input") }
    Device.hasClipboard = function() return true end
    Device.input = { setClipboardText = function(text) parts.copied = text end }
    local ok, err = pcall(fn, parts)
    Device.hasClipboard, Device.input = had.has, had.input
    for key, name in pairs(names) do package.loaded[name] = saved[key] end
    if not ok then error(err, 0) end
end

TestRunner:test("the row is the reader's to turn on; every button of its list is one a held word has (B1009)", function()
    TestRunner:assertEqual(DictPopup.hasRow(nil), false)
    TestRunner:assertEqual(DictPopup.hasRow({}), false, "off as shipped")
    TestRunner:assertEqual(DictPopup.hasRow({ dict_popup_row = true }), true)
    withRowParts(function()
        useStandIns()
        local plugin, dict, window, close = rowReader({ dict_popup_row = false })
        DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
        TestRunner:assertEqual(asked[1].buttons, nil, "off: the popup as it was")
        useStandIns()
        plugin, dict, window, close = rowReader()
        DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
        TestRunner:assertEqual(asked[1].buttons.name, "dictionary")
        local defs, order = rowOf(asked[1])
        TestRunner:assertEqual(table.concat(order, " "), "wikipedia search translate ai_action ai_actions highlight"
            .. " copy_definition vocab_add look_up lookup_chat koreader_window")
        for _i, id in ipairs(require("koassistant.ui.window_buttons").listIds("dictionary")) do
            TestRunner:assertTrue(id == "more" or defs[id] ~= nil, "the list names a button no lookup has: " .. id)
        end
        for _i, id in ipairs(order) do
            TestRunner:assertTrue((defs[id].text or defs[id].text_func()) ~= "", id)
        end
        TestRunner:assertEqual(defs.ai_action.text, "Quick Define", "the AI button says what it runs")
    end)
end)

TestRunner:test("a button that has nothing to do for this word is not there (B1009)", function()
    withRowParts(function()
        local function ids(o)
            local _defs, order = rowOf(o)
            return " " .. table.concat(order, " ") .. " "
        end
        -- a word that does not stand on the page (held in this popup, a link, typed): nothing to
        -- search or mark in the book
        useStandIns()
        local plugin, dict, window, close = rowReader()
        DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
        dict.highlight = nil
        DictPopup.take(plugin, dict, window, "plant", results(1), BOXES, nil, function() end)
        local line = ids(asked[2])
        TestRunner:assertTrue(not line:find(" search ", 1, true) and not line:find(" highlight ", 1, true), line)
        TestRunner:assertTrue(line:find(" wikipedia translate ai_action ", 1, true) ~= nil, line)
        -- the AI action is Translate: one button for it, the AI's (it holds the choice)
        useStandIns()
        plugin, dict, window, close = rowReader({ dictionary_bypass_action = "translate" })
        DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
        line = ids(asked[1])
        TestRunner:assertTrue(line:find(" search ai_action ai_actions ", 1, true) ~= nil, line)
        -- an X-Ray lookup in a book without one: the list of actions still, no button that answers nothing
        useStandIns()
        plugin, dict, window, close = rowReader({ dictionary_bypass_action = "look_up_xray" })
        local CACHE = "koassistant.artifacts.action_cache"
        local had, has_xray, asked_for = package.loaded[CACHE], false, nil
        package.loaded[CACHE] = { hasAnyXray = function(path) asked_for = path return has_xray end }
        local ok, err = pcall(function()
            DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
            line = ids(asked[1])
            TestRunner:assertTrue(line:find(" search translate ai_actions ", 1, true) ~= nil, line)
            TestRunner:assertEqual(asked_for, "/books/a.epub", "the book the word is of")
            has_xray = true
            line = ids(asked[1])
            TestRunner:assertTrue(line:find(" translate ai_action ai_actions ", 1, true) ~= nil, line)
        end)
        package.loaded[CACHE] = had
        if not ok then error(err, 0) end
        -- a KOReader without its Vocabulary builder, its Wikipedia, its search
        useStandIns()
        plugin, dict, window, close = rowReader()
        plugin.ui.wikipedia, plugin.ui.search, plugin.ui.annotation = nil, nil, nil
        local real_row = Viewer.vocabularyRow
        Viewer.vocabularyRow = function() return nil end
        plugin.ui.vocabbuilder = nil
        DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
        line = ids(asked[1])
        Viewer.vocabularyRow = real_row
        TestRunner:assertEqual(line, " translate ai_action ai_actions copy_definition look_up lookup_chat koreader_window ")
    end)
end)

TestRunner:test("what the buttons do: over the popup, or after it (B1009)", function()
    withRowParts(function(parts)
        useStandIns()
        local plugin, dict, window, close, log = rowReader()
        dict._koassistant_lookup_book = "/books/b.epub"
        DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
        local o = asked[1]
        local defs, _order, _shown, popup = rowOf(o)
        recorded(function(rec)
            -- KOReader's article for the word, over the popup as over its own window
            local real_event = package.loaded["ui/event"]
            package.loaded["ui/event"] = { new = function(_e, name, ...) return { name = name, args = { ... } } end }
            local ok, err = pcall(defs.wikipedia.callback)
            package.loaded["ui/event"] = real_event
            if not ok then error(err, 0) end
            TestRunner:assertEqual(log.event.name, "LookupWikipedia")
            TestRunner:assertEqual(log.event.args[1], "sowed")
            TestRunner:assertEqual(log.event.args[2], false)
            TestRunner:assertTrue(log.event.args[3] ~= BOXES and log.event.args[3][1].x == 500, "beside the word, on rectangles of its own")
            defs.copy_definition.callback()
            TestRunner:assertEqual(parts.copied, "to plant seed\nto scatter")
            TestRunner:assertEqual(rec.shown[1].text, "Copied")
            defs.lookup_chat.callback()
            TestRunner:assertEqual(log.chat.word, "sowed")
            TestRunner:assertEqual(log.chat.dict_index, 1)
            TestRunner:assertEqual(log.chat.results[1].dict, "First Dictionary")
            TestRunner:assertEqual(log.chat._koassistant_lookup_book, "/books/b.epub", "about the lookup's book")
            defs.look_up.callback()
            TestRunner:assertEqual(log.did[#log.did], "box", "KOReader's box for another word")
            TestRunner:assertEqual(popup.closed, 0, "the popup stays under each of these")
            defs.koreader_window.callback()
            TestRunner:assertEqual(popup.expanded, true, "as a tap on the text")
            -- Search: the popup first (the word's selection goes with it, never a hit's mark)
            local real_close = popup.onClose
            popup.onClose = function(p) log.did[#log.did + 1] = "closed" return real_close(p) end
            log.did = {}
            defs.search.callback()
            TestRunner:assertEqual(table.concat(log.did, ", "), "closed, search sowed")
        end)
        -- an action: it reads the word's place off KOReader's selection, then the popup goes
        useStandIns()
        plugin, dict, window, close, log = rowReader()
        DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
        defs, _order, _shown, popup = rowOf(asked[1])
        defs.translate.callback()
        TestRunner:assertEqual(log.ran[1].action, "translate")
        TestRunner:assertEqual(log.ran[1].word, "sowed")
        TestRunner:assertEqual(log.place.pos0, "p0", "the word is still selected while the run starts")
        TestRunner:assertEqual(popup.closed, 1)
        defs.translate.hold_callback()
        TestRunner:assertEqual(parts.held[1].action.id, "translate", "a hold: that action's own long-press menu")
        TestRunner:assertEqual(parts.held[1].opts.surface, "dictionary")
        parts.held[1].opts.run("its variant")
        TestRunner:assertEqual(log.ran[2].variant, "its variant")
    end)
end)

TestRunner:test("the AI button: a tap runs it, a hold lists the reader's other actions and what it runs from now on (B1009)", function()
    withRowParts(function(parts)
        useStandIns()
        local plugin, dict, window, close, log = rowReader()
        DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
        local defs, _order, _shown, popup = rowOf(asked[1])
        recorded(function(rec)
            defs.ai_action.hold_callback()
            local dialog = rec.shown[1]
            TestRunner:assertEqual(rowTexts(dialog), "Quick Define | Dictionary | Translate |  | Always: Quick Define | Choose Actions…",
                "its own first, where the reader's list lacks it; a button that is no action is not here")
            TestRunner:assertEqual(log.asked_list.path, "/books/a.epub")
            TestRunner:assertEqual(dialog.anchor().of, "ai_action", "it hangs from the button")
            -- a tap runs one once, for this word
            dialog.buttons[2][1].callback()
            TestRunner:assertEqual(rec.closed[1], dialog)
            TestRunner:assertEqual(log.ran[1].action, "dictionary")
            TestRunner:assertEqual(popup.closed, 1)
            -- a hold on one: its own window. Something was changed there: the popup and
            -- the list it was held in, as they are by then
            dialog.buttons[3][1].hold_callback()
            TestRunner:assertEqual(parts.held[1].action.id, "translate")
            parts.held[1].opts.on_change()
            TestRunner:assertEqual(popup.reopened, 1)
            TestRunner:assertEqual(rowTexts(rec.shown[2]), rowTexts(dialog))
            popup.reopened = 0
            -- what the button runs from now on: the setting's own picker, then the popup again
            dialog.buttons[5][1].callback()
            TestRunner:assertEqual(parts.panel.asked.id, "dictionary_bypass_action", "one setting: the bypass runs it too")
            TestRunner:assertEqual(parts.panel.anchor().of, "ai_action", "hanging from the same button")
            TestRunner:assertEqual(popup.reopened, 0)
            parts.panel.done()
            TestRunner:assertEqual(popup.reopened, 1, "the button says the new action")
            dialog.buttons[6][1].callback()
            TestRunner:assertEqual(log.did[#log.did], "choose")
            -- the reader's list has it already: it stands where they put it, once
            log.list = { log.actions.dictionary, log.actions.quick_define }
            defs.ai_actions.callback()
            TestRunner:assertEqual(rowTexts(rec.shown[3]), "Dictionary | Quick Define |  | Always: Quick Define | Choose Actions…")
            TestRunner:assertEqual(rec.shown[3].anchor().of, "ai_actions", "from the button that opened it")
        end)
    end)
end)

TestRunner:test("a run after the definition was kept: the word's place is lent for that one call, a failed run's too (B1009)", function()
    withRowParts(function()
        local function kept()
            useStandIns()
            local plugin, dict, window, close, log = rowReader()
            local hl = dict.highlight
            hl.clear = function() log.cleared = log.cleared + 1 hl.selected_text = nil end
            DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
            asked[1].keep.toggle(function() end)
            TestRunner:assertEqual(hl.selected_text, nil, "a highlight now: KOReader's selection is gone")
            return rowOf(asked[1]), hl, log, asked[1]._popup
        end
        local defs, hl, log, popup = kept()
        defs.ai_action.callback()
        TestRunner:assertEqual(log.place.pos0 .. " " .. log.place.text, "p0 sowed", "the run finds the passage, so its sentence too")
        TestRunner:assertEqual(hl.selected_text, nil, "and gives it back")
        TestRunner:assertEqual(popup.closed, 1)
        defs, hl, log, popup = kept()
        log.fails = true
        local ok, err = pcall(defs.ai_action.callback)
        TestRunner:assertTrue(not ok and tostring(err):find("a stand-in's failure", 1, true) ~= nil, "a failure is not hidden")
        TestRunner:assertEqual(hl.selected_text, nil, "nothing is left selected after it")
        TestRunner:assertEqual(popup.closed, 0, "the popup stays")
        -- a word that stands in a popup has no place on the page to lend
        useStandIns()
        local plugin, dict, window, close, log2 = rowReader()
        DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
        dict.highlight = nil
        plugin.ui.highlight = {}
        DictPopup.madeInside(dict, "plant")
        DictPopup.take(plugin, dict, window, "plant", results(1), BOXES, nil, function() end)
        rowOf(asked[2]).ai_action.callback()
        TestRunner:assertEqual(log2.ran[1].word, "plant")
        TestRunner:assertEqual(log2.place, nil, "the first word's passage is not this word's")
        TestRunner:assertEqual(log2.ran[1].non_reader, true)
    end)
end)

TestRunner:test("what the popup hands an action as its window is none, and main.lua keeps only a window to close later (B1009)", function()
    withRowParts(function()
        useStandIns()
        local plugin, dict, window, close, log = rowReader()
        DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
        rowOf(asked[1]).ai_action.callback()
        local handed = log.ran[1].window
        TestRunner:assertEqual(handed.word, "sowed")
        -- (main.lua's own test of what the X-Ray's browser may close, cut from its source: a table
        -- with no handleEvent reached UIManager:close, and KOReader ended there)
        local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
        local main = f:read("*a")
        f:close()
        local test = main:match("if ([^\n]+) then%s+local_config%.features%._source_widget = dict_popup%s+end")
        TestRunner:assertTrue(test ~= nil, "main.lua asks before it keeps the window")
        local isWindow = assert(load("local dict_popup = ... return " .. test))
        TestRunner:assertTrue(not isWindow(handed), "the popup's table is not kept")
        TestRunner:assertTrue(isWindow({ word = "sowed", handleEvent = function() end }), "KOReader's own window is")
        TestRunner:assertTrue(not isWindow(nil))
    end)
end)

TestRunner:test("Highlight marks the word alone and takes the mark off again, with what was kept on it meanwhile (B1009)", function()
    withRowParts(function(parts)
        useStandIns()
        local plugin, dict, window, close, log = rowReader()
        DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
        local o = asked[1]
        local defs, _order, shown, popup = rowOf(o)
        parts.note.answer = { annotation = "the mark", created = true }
        recorded(function(rec)
            defs.highlight.callback()
            TestRunner:assertEqual(parts.note.asked.selection.pos0, "p0")
            TestRunner:assertEqual(log.cleared, 1, "a highlight now: KOReader's selection comes off")
            TestRunner:assertEqual(popup.said_highlighted, true, "and the popup's own mark")
            TestRunner:assertEqual(shown.highlight.text, "Unhighlight")
            TestRunner:assertEqual(defs.highlight.text_func(), "Unhighlight", "under More… too")
            defs.highlight.callback()
            TestRunner:assertEqual(parts.note.deleted[1].annotation, "the mark")
            TestRunner:assertEqual(popup.said_highlighted, false)
            TestRunner:assertEqual(shown.highlight.text, "Highlight")
            -- kept with the + meanwhile: the mark's note goes with it, and the tick
            defs.highlight.callback()
            o.keep.toggle(function() end)
            defs.highlight.callback()
            TestRunner:assertEqual(popup.said_kept, false)
            TestRunner:assertEqual(o.keep.current(), nil, "nothing is kept any more")
            TestRunner:assertEqual(#parts.note.deleted, 2)
            -- a word the reader highlighted before stays as it is
            parts.note.answer = { annotation = "theirs", created = false }
            popup.said_highlighted = nil
            defs.highlight.callback()
            TestRunner:assertEqual(rec.shown[#rec.shown].text, "This word is highlighted already")
            TestRunner:assertEqual(popup.said_highlighted, nil)
            TestRunner:assertEqual(shown.highlight.text, "Highlight")
            parts.note.answer = nil
            defs.highlight.callback()
            TestRunner:assertEqual(rec.shown[#rec.shown].text, "Could not highlight the word")
            TestRunner:assertEqual(#parts.note.deleted, 2, "nothing of theirs is taken away")
            -- a button that shows its icon keeps it: the mark says it (Button Icons)
            popup._row_buttons = { icons = true }
            shown.highlight.text = "the icon"
            parts.note.answer = { annotation = "another", created = true }
            defs.highlight.callback()
            TestRunner:assertEqual(popup.said_highlighted, true)
            TestRunner:assertEqual(shown.highlight.text, "the icon")
            TestRunner:assertEqual(defs.highlight.text_func(), "Unhighlight", "its row of More… says it in words")
        end)
        -- the closer look: KOReader's window and the next entry find the mark as it stands
        TestRunner:assertEqual(popup.closed, 0)
    end)
end)

TestRunner:test("+Vocab adds once: the button says so, More… has no row for it, the next entry knows it (B1009)", function()
    withRowParts(function()
        useStandIns()
        local plugin, dict, window, close = rowReader()
        local real_row = Viewer.vocabularyRow
        Viewer.vocabularyRow = function(self)
            if self._vocab_word_added then return nil end
            return { text = "Add to vocabulary builder", callback = function() self._vocab_word_added = true end }
        end
        local ok, err = pcall(function()
            DictPopup.take(plugin, dict, window, "sowed", results(2), BOXES, nil, close)
            local defs, _order, shown = rowOf(asked[1])
            TestRunner:assertEqual(defs.vocab_add.menu_when(), true)
            defs.vocab_add.callback()
            TestRunner:assertEqual(shown.vocab_add.text, "Added")
            TestRunner:assertEqual(shown.vocab_add.disabled, true)
            TestRunner:assertEqual(defs.vocab_add.menu_when(), false)
            asked[1].turn.go(2, asked[1]._popup)
            defs = rowOf(asked[2])
            TestRunner:assertEqual(defs.vocab_add.text, "Added")
            TestRunner:assertEqual(defs.vocab_add.enabled, false)
            TestRunner:assertEqual(defs.vocab_add.menu_when(), false)
        end)
        Viewer.vocabularyRow = real_row
        if not ok then error(err, 0) end
    end)
end)

TestRunner:test("the menu behind the + has the row of buttons as one switch, on and off in the same place, its list beside it (B1067)", function()
    withRowParts(function()
        useStandIns()
        local plugin, dict, window, close, _log, features = rowReader({ dict_popup_row = false })
        DictPopup.take(plugin, dict, window, "sowed", results(1), BOXES, nil, close)
        local o = asked[1]
        local again, closed = 0, 0
        local function switches(popup)
            local rows = o.menu(popup).settings(function() again = again + 1 end,
                function() error("a change of what the popup shows, not of the menu's words alone", 0) end,
                function() closed = closed + 1 end)
            TestRunner:assertEqual(#rows, 1, "one row")
            local texts = {}
            for _i, button in ipairs(rows[1]) do texts[#texts + 1] = button.text end
            return rows[1], table.concat(texts, " + ")
        end
        local row, words = switches(o._popup)
        TestRunner:assertEqual(words, "Buttons in the Popup: Off")
        TestRunner:assertEqual(menuTexts(o.menu(o._popup)),
            "Open KOReader's dictionary | Look up another word… | Add to vocabulary builder | Quick Define")
        row[1].callback()
        TestRunner:assertEqual(features.dict_popup_row, true, "the Settings row's own switch")
        TestRunner:assertEqual(again, 1, "the same entry again, with its row, the menu over it")
        -- with the row there: what it and its More… hold is not here a second time, the switch is
        -- where it was, and beside it the way to its list
        o.again(o._popup)
        o = asked[2]
        local _defs, _order, _shown, popup = rowOf(o)
        popup.list_place = {}
        TestRunner:assertEqual(menuTexts(o.menu(popup)), "")
        row, words = switches(popup)
        TestRunner:assertEqual(words, "Buttons in the Popup: On + Choose Buttons…")
        local WindowButtons = require("koassistant.ui.window_buttons")
        local real_arrange, arranged = WindowButtons.arrange, nil
        WindowButtons.arrange = function(w) arranged = w end
        row[2].callback()
        WindowButtons.arrange = real_arrange
        TestRunner:assertEqual(closed, 1, "the menu closes first")
        TestRunner:assertEqual(arranged, popup, "the row's list, for this popup")
        row[1].callback()
        TestRunner:assertEqual(features.dict_popup_row, false, "off again with one tap, where it was turned on")
        TestRunner:assertEqual(again, 2)
        -- where no name is shown to tap, the list of several entries has no other way in
        useStandIns()
        plugin, dict, window, close = rowReader()
        DictPopup.take(plugin, dict, window, "sowed", results(3), BOXES, nil, close)
        o = asked[1]
        _defs, _order, _shown, popup = rowOf(o)
        popup.list_place = nil
        TestRunner:assertEqual(menuTexts(o.menu(popup)), "Show all 3 entries…")
    end)
end)

-- ── Where KOReader builds its window (install, around) ──────────────────────
-- A stand-in of KOReader's window class and of its showDict (which builds the
-- window with DictQuickLookup:new{...}, takes its notice away and shows the
-- window), and another plugin's patch on showDict around it: a Quran
-- plugin's, which picks the entry of the place the word was held at, or
-- answers the lookup with a view of its own and no window.

local DQL_ID = "ui/widget/dictquicklookup"
local function koreader()
    local k = { built = {}, shown = {}, patch_runs = 0 }
    local DQL = { window_list = {} }
    DQL.__index = DQL
    function DQL.new(class, o)  -- (KOReader's own: Widget.new through the class chain)
        o = setmetatable(o or {}, class)
        k.built[#k.built + 1] = o
        return o
    end
    function DQL:getHtmlDictionaryCss() return "body { margin: 0; }" .. (self.css or "") end
    function DQL:changeDictionary(i) self.at = i end
    k.DQL = DQL
    local function native(dict, word, results, boxes, link, close_callback)
        if results and results[1] then
            dict.dict_window = DQL:new{ ui = dict.ui, highlight = dict.highlight, word = word, selected_link = link,
                results = results, word_boxes = boxes, is_wiki = dict.is_wiki, dict_close_callback = close_callback }
        end
        dict:dismissLookupInfo()
        if results and results[1] then k.shown[#k.shown + 1] = dict.dict_window end
    end
    k.show = function(dict, word, results, ...)
        k.patch_runs = k.patch_runs + 1
        if k.swallow then return dict:dismissLookupInfo() end
        if k.pick then results = { results[k.pick] } end
        return native(dict, word, results, ...)
    end
    k.hooks = { runs = { before = 0, after = 0 } }
    k.hooks.before = function() k.hooks.runs.before = k.hooks.runs.before + 1 end
    k.hooks.after = function() k.hooks.runs.after = k.hooks.runs.after + 1 end
    return k
end
local function withKOReader(k, fn)
    local had = package.loaded[DQL_ID]
    package.loaded[DQL_ID] = k.DQL
    local ok, err = pcall(fn)
    package.loaded[DQL_ID] = had
    if not ok then error(err, 0) end
end

TestRunner:test("the popup is built where KOReader builds its window, after another plugin's patch, shown by KOReader", function()
    useStandIns()
    local k = koreader()
    withKOReader(k, function()
        local plugin, dict, _window, close, log = reader(ON)
        dict.ui = plugin.ui
        k.pick = 2
        local _result, popup = DictPopup.around(plugin, dict, k.show, k.hooks, "sowed", results(2), BOXES, nil, close)
        TestRunner:assertTrue(popup ~= nil and popup == asked[1]._popup, "the popup")
        TestRunner:assertEqual(asked[1].text, "past of sow", "the entry the other plugin picked")
        TestRunner:assertEqual(asked[1].turn, nil, "one entry left: nothing to turn")
        TestRunner:assertEqual(asked[1].unshown, true, "built, not shown by itself")
        TestRunner:assertEqual(#k.built, 0, "no window of KOReader's built")
        TestRunner:assertEqual(k.shown[1], popup, "KOReader shows the popup in its window's place")
        TestRunner:assertEqual(dict.dict_window, popup)
        TestRunner:assertEqual(log.dismissed, 1, "and takes its 'Looking up' notice away")
        TestRunner:assertEqual(DictPopup.capturing, nil, "the watch ends with the lookup")
        TestRunner:assertEqual(#DictPopup.open, 1)
        -- a tap inside: KOReader's window from the same arguments; the patch does not run again
        local shown = {}
        local real_show = UIManager.show
        UIManager.show = function(_self, w) shown[#shown + 1] = w end
        local ok, err = pcall(asked[1].on_expand)
        UIManager.show = real_show
        if not ok then error(err, 0) end
        local w = k.built[1]
        TestRunner:assertTrue(w ~= nil and shown[1] == w and dict.dict_window == w, "KOReader's window, shown")
        TestRunner:assertEqual(#w.results, 1, "with the results the other plugin left")
        TestRunner:assertEqual(w.results[1].dict, "Second Dictionary")
        TestRunner:assertEqual(w.word, "sowed")
        TestRunner:assertEqual(w.word_boxes, BOXES)
        TestRunner:assertEqual(w.dict_close_callback, close, "the lookup's close callback is that window's now")
        TestRunner:assertEqual(w.ui, plugin.ui)
        TestRunner:assertEqual(k.patch_runs, 1, "another plugin's patch runs once a lookup")
        TestRunner:assertEqual(k.hooks.runs.before, 1, "the plugin's buttons before that window is built")
        TestRunner:assertEqual(k.hooks.runs.after, 1, "its passage once it is")
        TestRunner:assertEqual(#DictPopup.open, 0)
    end)
end)

TestRunner:test("a lookup another plugin answers with no window: no popup either", function()
    useStandIns()
    local k = koreader()
    withKOReader(k, function()
        local plugin, dict, _window, close = reader(ON)
        dict.ui = plugin.ui
        k.swallow = true
        local _result, popup = DictPopup.around(plugin, dict, k.show, k.hooks, "sowed", results(2), BOXES, nil, close)
        TestRunner:assertEqual(popup, nil)
        TestRunner:assertEqual(#asked, 0, "nothing shown")
        TestRunner:assertEqual(#k.built, 0)
        -- and the next lookup is not taken for it
        k.swallow = false
        local _r2, next_popup = DictPopup.around(plugin, dict, k.show, k.hooks, "sowed", results(1), BOXES, nil, close)
        TestRunner:assertTrue(next_popup ~= nil, "the next lookup's own popup")
        TestRunner:assertEqual(asked[1].text, "to plant seed\nto scatter")
    end)
end)

TestRunner:test("a lookup another plugin marked for a window of its own stays that window", function()
    useStandIns()
    local k = koreader()
    withKOReader(k, function()
        local plugin, dict, _window, close = reader(ON)
        dict.ui = plugin.ui
        TestRunner:assertTrue(#DictPopup.OWN_WINDOW_MARKS >= 1, "the marks are listed")
        -- the Quran plugin's ayah long-press: its window with turning from ayah to ayah
        k.DQL._quran_next_lookup = true
        local _r, popup = DictPopup.around(plugin, dict, k.show, k.hooks, "2:255", results(2), BOXES, nil, close)
        TestRunner:assertEqual(popup, nil, "no popup")
        TestRunner:assertEqual(#asked, 0)
        TestRunner:assertEqual(#k.built, 1, "KOReader's window, for the plugin to make its own")
        TestRunner:assertEqual(k.shown[1], k.built[1])
        -- the plugin takes its mark down as it sets its window up; the next held word is the popup's
        k.DQL._quran_next_lookup = nil
        local _r2, next_popup = DictPopup.around(plugin, dict, k.show, k.hooks, "sowed", results(2), BOXES, nil, close)
        TestRunner:assertTrue(next_popup ~= nil, "an ordinary held word: the popup")
    end)
end)

TestRunner:test("a lookup the popup does not take, the switch off, a popup that fails: KOReader's window as before", function()
    useStandIns()
    local k = koreader()
    withKOReader(k, function()
        local plugin, dict, _window, close = reader(ON)
        dict.ui = plugin.ui
        -- a word inside a link of the book: KOReader's window offers to follow it
        local _r, popup = DictPopup.around(plugin, dict, k.show, k.hooks, "sowed", results(2), BOXES, { a = 1 }, close)
        TestRunner:assertEqual(popup, nil)
        TestRunner:assertEqual(#k.built, 1, "KOReader's window")
        TestRunner:assertEqual(k.shown[1], k.built[1])
        -- a popup that fails
        fail_show = "error"
        local _r2, popup2 = DictPopup.around(plugin, dict, k.show, k.hooks, "sowed", results(2), BOXES, nil, close)
        fail_show = false
        TestRunner:assertEqual(popup2, nil)
        TestRunner:assertEqual(#k.built, 2, "KOReader's window")
        TestRunner:assertEqual(#DictPopup.open, 0)
        -- a window of another reader's built meanwhile (another dictionary module's): not the popup's
        local other = { ui = {} }
        local c = { plugin = plugin, dict = dict }
        DictPopup.capturing = c
        local w = k.DQL:new{ ui = other.ui, results = results(1), word = "sowed", word_boxes = BOXES }
        DictPopup.capturing = nil
        TestRunner:assertEqual(w, k.built[3], "built as KOReader builds it")
        TestRunner:assertEqual(c.done, nil)
    end)
    local plugin, dict, _window, close = reader({})
    local k2 = koreader()
    withKOReader(k2, function()
        dict.ui = plugin.ui
        local _r, popup = DictPopup.around(plugin, dict, k2.show, k2.hooks, "sowed", results(2), BOXES, nil, close)
        TestRunner:assertEqual(popup, nil, "the switch off")
        TestRunner:assertEqual(#k2.built, 1)
        TestRunner:assertEqual(rawget(k2.DQL, "_koassistant_new"), nil, "nothing put on KOReader's class")
    end)
    -- the class's function is wrapped once
    local k3 = koreader()
    DictPopup.install(k3.DQL)
    local wrapped = k3.DQL.new
    DictPopup.install(k3.DQL)
    TestRunner:assertEqual(k3.DQL.new, wrapped, "once per app run")
end)

package.loaded[VIEWER], package.loaded[POPUP] = saved_viewer, saved_popup
util.htmlToPlainTextIfHtml = saved_to_plain
for i = #DictPopup.open, 1, -1 do DictPopup.open[i] = nil end

-- ── main.lua's wrapper of showDict ───────────────────────────────────────────

local main_src
do
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    main_src = f:read("*a")
    f:close()
end
local function cutFn(head)
    local s = assert(main_src:find("\n" .. head, 1, true), "main.lua has no " .. head)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end

TestRunner:test("main.lua: every lookup goes through the popup's watch, on every KOReader version", function()
    local DP = "koassistant.ui.dict_popup"
    local had, had_dql = package.loaded[DP], package.loaded[DQL_ID]
    local decide, seen, inside = false, {}, {}
    package.loaded[DP] = { around = function(_plugin, dict, show, hooks, word, ...)
        seen[#seen + 1] = { word = word, hooks = hooks, show = show }
        if decide then return nil, { a_popup = true } end
        return show(dict, word, ...)
    end, madeInside = function(_dict, word) inside[#inside + 1] = word end }
    local logger = { warn = function() end }
    local chunk = table.concat({
        "local logger = ...",
        "local AskGPT = {}",
        cutFn("function AskGPT.nativeMethod("),
        cutFn("function AskGPT:installDictButtonRegistration("),
        "return AskGPT",
    }, "\n")
    local AskGPT = assert(load(chunk, "=main.lua (cut)"))(logger)
    local ok, err = pcall(function()
        for _i, new_api in ipairs({ false, true }) do
            local natives = 0
            -- (a KOReader class: the instance's metatable is the class)
            local Class = { showDict = function() natives = natives + 1 end }
            Class.__index = Class
            local dictionary = setmetatable({ addToDictButtons = new_api and function() end or nil }, Class)
            local synced = 0
            local plugin = setmetatable({ ui = { dictionary = dictionary },
                syncDictButtons = function() synced = synced + 1 end }, { __index = AskGPT })
            plugin:installDictButtonRegistration()
            synced = 0
            TestRunner:assertTrue(rawget(dictionary, "showDict") ~= nil,
                new_api and "wrapped where the buttons' API is" or "wrapped on an older KOReader too")
            -- taken: the popup has the lookup's flags, nothing is settled after
            decide = true
            dictionary._koassistant_lookup_spot = { word = "x" }
            dictionary:showDict("sowed", {}, BOXES)
            TestRunner:assertEqual(natives, 0, "taken: KOReader's window does not open")
            TestRunner:assertEqual(seen[#seen].word, "sowed")
            TestRunner:assertEqual(seen[#seen].show, Class.showDict, "handed the class's showDict (other plugins' patches on it)")
            TestRunner:assertTrue(dictionary._koassistant_lookup_spot ~= nil, "the lookup's flags are the popup's")
            TestRunner:assertEqual(synced, new_api and 1 or 0, "the buttons synced first where the API is")
            -- not taken: KOReader's window, then what it needs settled
            decide = false
            dictionary:showDict("sowed", {}, BOXES)
            TestRunner:assertEqual(natives, 1, "not taken: KOReader's window")
            TestRunner:assertEqual(dictionary._koassistant_lookup_spot, nil, "and the handed-along place goes with it")
            -- a lookup with no selection of KOReader's may be one made in a dictionary window (a link comes
            -- this way alone); one with it is the page's, and nothing that lies there is its own (B1161)
            TestRunner:assertEqual(table.concat(inside, " "), "sowed sowed", "asked for both, before the window is built")
            dictionary.highlight, dictionary._koassistant_lookup_book = {}, "/books/b.epub"
            decide = true
            dictionary:showDict("lantern", {}, BOXES)
            TestRunner:assertEqual(#inside, 2, "not for a word held on the page")
            TestRunner:assertEqual(dictionary._koassistant_lookup_book, nil)
            dictionary.highlight, inside = nil, {}
            synced = synced - (new_api and 1 or 0)
            -- the window a tap inside builds gets the same: the buttons before, the settling after
            local hooks = seen[#seen].hooks
            hooks.before(dictionary)
            TestRunner:assertEqual(synced, new_api and 3 or 0)
            dictionary._koassistant_lookup_book = "/books/b.epub"
            hooks.after(dictionary)
            TestRunner:assertEqual(dictionary._koassistant_lookup_book, nil)
            -- with the dictionary buttons turned off no button of ours has asked the window what it knows:
            -- made larger, it has it to hand on all the same (B1161; an older KOReader's window asks at its own hook)
            if new_api then
                package.loaded[DQL_ID] = { window_list = {} }
                dictionary.dict_window, dictionary._koassistant_lookup_book = { word = "sowed" }, "/books/b.epub"
                hooks.after(dictionary)
                TestRunner:assertEqual(dictionary.dict_window._koassistant_lookup_book, "/books/b.epub")
                TestRunner:assertEqual(dictionary._koassistant_lookup_book, nil)
            end
        end
    end)
    package.loaded[DP], package.loaded[DQL_ID] = had, had_dql
    if not ok then error(err, 0) end
end)

TestRunner:test("a lookup from a window hands the word's place along, for that word, and drops it when a run takes it", function()
    local Viewer = require("koassistant.ui.chatgptviewer")
    local dict = {}
    local selection = { boxes = BOXES, clear = function() end }
    local spot_seen
    Viewer.lookupFromWindow(dict, selection, function() spot_seen = dict._koassistant_lookup_spot end,
        { kind = "chat", for_word = "sowed" })
    TestRunner:assertEqual(spot_seen.word, "sowed", "the word of the window's description")
    TestRunner:assertEqual(spot_seen.boxes, BOXES)
    TestRunner:assertEqual(dict._koassistant_lookup_spot, spot_seen, "waits for the results (KOReader shows them later)")
    -- a window with no description says the word itself
    Viewer.lookupFromWindow(dict, selection, function() end, nil, "lantern")
    TestRunner:assertEqual(dict._koassistant_lookup_spot.word, "lantern")
    -- the bypass takes the lookup: no place waits
    Viewer.lookupFromWindow(dict, selection, function() dict._koassistant_lookup_place = nil end, nil, "lantern")
    TestRunner:assertEqual(dict._koassistant_lookup_spot, nil)
    -- no word known, no selection: none
    Viewer.lookupFromWindow(dict, selection, function() end)
    TestRunner:assertEqual(dict._koassistant_lookup_spot, nil)
    Viewer.lookupFromWindow(dict, nil, function() end, nil, "lantern")
    TestRunner:assertEqual(dict._koassistant_lookup_spot, nil)
    -- a lookup that fails takes it away
    pcall(Viewer.lookupFromWindow, dict, selection, function() error("no dictionary", 0) end, nil, "lantern")
    TestRunner:assertEqual(dict._koassistant_lookup_spot, nil)
    -- every caller says the word
    local quiz = io.open(PLUGIN_DIR .. "/koassistant/quiz/quiz_viewer.lua"):read("*a")
    TestRunner:assertTrue(quiz:find("onLookupWord(text) end, nil, text, book)", 1, true) ~= nil, "the quiz window, which has no description")
end)

TestRunner:test("the switch: off as shipped, with KOReader's dictionary and with the Minimal Popup, one row", function()
    local Schema = require("koassistant.ui.settings_schema")
    local on = {}
    local function walk(items, page)
        for _i, item in ipairs(items or {}) do
            if item.id == "dictionary_in_popup" then on[#on + 1] = page end
            walk(item.items, item.id)
        end
    end
    walk(Schema.items)
    TestRunner:assertEqual(table.concat(on, " "), "dictionary_koreader minimal_popup_settings")
    local row = Schema:getItemById("dictionary_in_popup")
    TestRunner:assertEqual(row.path, "features.dictionary_in_popup")
    TestRunner:assertEqual(row.default, false, "off as shipped")
    TestRunner:assertTrue(not row.help_text:find("\u{2014}", 1, true), "no em dash")
end)

package.loaded["koassistant.ui.dict_popup"] = nil

return TestRunner:summary()
