-- Chats and runs about text selected inside a window (B824 steps 2 and 3;
-- koassistant/ui/window_chat.lua).
--
-- A selection made in a footnote popup, a dictionary or Wikipedia window, a
-- chat window, a saved result, an X-Ray entry's page or a text viewer is not
-- a passage of the book. A request about it says where the words were
-- selected and can take some of the window's own text along; the chat is
-- marked with the window's kind. Here: the pure parts (where the selection
-- stands in the window's text, the text that goes along per choice, the note,
-- the mark and its labels, the rule that text made from the reader's data
-- needs their yes) and the wiring in the input dialog and the request.
--
-- The real-app run opens the input window from each kind of window.
--
-- Run: lua tests/unit/test_window_chat.lua  (or lua tests/run_tests.lua --unit)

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
print("  Text selected in a window: the chat about it")
print(string.rep("=", 50))

local WindowChat = require("koassistant.ui.window_chat")
local ScopeResolver = require("koassistant.request.scope_resolver")

local function read(path)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. path, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

local FOOTNOTE = "A lantern still burns on the table, so the night was a long one. Nobody in the house has slept.\n\nThe door was left open."

TestRunner:test("where the selection stands in the window's text", function()
    local prev, nxt = WindowChat.locate(FOOTNOTE, "night was a long")
    TestRunner:assertEqual(prev, "A lantern still burns on the table, so the ")
    TestRunner:assertEqual(nxt:sub(1, 5), " one.")
    -- a line the widget wrapped: any white space for each run of it
    prev = WindowChat.locate("one two\nthree four", "two three")
    TestRunner:assertEqual(prev, "one ")
    -- marks that mean something to a pattern are plain text
    prev = WindowChat.locate("cost (about 5%) more", "(about 5%)")
    TestRunner:assertEqual(prev, "cost ")
    -- not there, nothing selected, no text
    TestRunner:assertEqual(WindowChat.locate(FOOTNOTE, "harbour"), nil)
    TestRunner:assertEqual(WindowChat.locate(FOOTNOTE, ""), nil)
    TestRunner:assertEqual(WindowChat.locate(nil, "x"), nil)
    -- its two ends in the text come back too
    local _p, _n, s, e = WindowChat.locate(FOOTNOTE, "night was a long")
    TestRunner:assertEqual(FOOTNOTE:sub(s, e), "night was a long")
end)

-- A REAL footnote's text and the words selected in it are two renderings.
-- KOReader asks the page engine for a footnote's HTML "with added
-- soft-hyphens where hyphenation is allowed", so every longer word of the
-- text holds invisible hyphens the selected words do not; its HTML widget
-- ends a word after a typographic quote or dash, so a selection has a space
-- there; a word broken at a line's end has a hyphen. Found by the maintainer
-- in a book of their own (2026-12-05: "paragraph is selected, but it (and
-- sentence) is grayed out ... and thus no context is provided").
TestRunner:test("the selected words are found in a real footnote's text, whatever the two renderings differ in", function()
    local SHY = "\u{00AD}"
    local text = "The Throne ex" .. SHY .. "tends over the heav" .. SHY .. "ens and the earth, and their pres" .. SHY
        .. "er" .. SHY .. "va" .. SHY .. "tion does not weary Him."
    local prev, nxt, s, e = WindowChat.locate(text, "extends over the heavens")
    TestRunner:assertEqual(prev, "The Throne ", "soft hyphens inside the words")
    TestRunner:assertEqual(text:sub(s, e), "ex" .. SHY .. "tends over the heav" .. SHY .. "ens")
    TestRunner:assertEqual(nxt:sub(1, 8), " and the")
    -- a description drops them from the text it keeps: nothing invisible goes to a model
    local wc = WindowChat.describe({ kind = "footnote", text = text }, "extends over the heavens")
    TestRunner:assertTrue(wc.text:find(SHY, 1, true) == nil)
    TestRunner:assertEqual(WindowChat.contextText(wc),
        "The Throne >>>extends over the heavens<<< and the earth, and their preservation does not weary Him.")
    TestRunner:assertTrue(WindowChat.placed(wc))
    -- a word the widget ended after a typographic apostrophe or dash
    prev, nxt, s, e = WindowChat.locate("It is the master\u{2019}s ledger\u{2014}kept daily.", "master\u{2019} s ledger\u{2014} kept")
    TestRunner:assertEqual(prev, "It is the ")
    TestRunner:assertEqual(nxt, " daily.")
    -- a word broken at a line's end, shown with a hyphen
    prev = WindowChat.locate("their preservation does not weary Him", "preser- vation does")
    TestRunner:assertEqual(prev, "their ")
    -- two blocks with nothing between them in the text, a space in the selection
    prev = WindowChat.locate("ends here.Next starts", "here. Next")
    TestRunner:assertEqual(prev, "ends ")
    -- a no-break space in the text
    prev = WindowChat.locate("page\u{00A0}12 of the ledger", "page 12 of")
    TestRunner:assertEqual(prev, "")
    -- Arabic with its marks: found as selected
    local ar = "\u{0642}\u{0627}\u{0644} (\u{0645}\u{0636}\u{0627}\u{0641} \u{0625}\u{0644}\u{064A}\u{0647}, genitive) here"
    prev, nxt, s, e = WindowChat.locate(ar, "\u{0645}\u{0636}\u{0627}\u{0641} \u{0625}\u{0644}\u{064A}\u{0647}")
    TestRunner:assertEqual(ar:sub(s, e), "\u{0645}\u{0636}\u{0627}\u{0641} \u{0625}\u{0644}\u{064A}\u{0647}")
    -- whole words where the same letters stand inside another word first
    prev = WindowChat.locate("Lisa said this is a ledger", "is a")
    TestRunner:assertEqual(prev, "Lisa said this ", "not the letters inside Lisa")
    prev = WindowChat.locate("the restart, then the art itself", "art")
    TestRunner:assertEqual(prev, "the restart, then the ")
    -- letters that differ somewhere inside (a note's number the widget shows apart): the first and last words place it
    local long_sel = "the harbour master keeps a ledger of every lantern that leaves the quay before the tide"
    local shown = "Every night the harbour master keeps a ledger [7] of every lantern that leaves the quay before the tide turns."
    prev, nxt, s, e = WindowChat.locate(shown, long_sel)
    TestRunner:assertEqual(prev, "Every night ")
    TestRunner:assertEqual(nxt, " turns.")
    -- THE SELECTION ITSELF is handed on as the window's text writes it: the
    -- widget's words joined by spaces are no text to copy, translate or ask about
    local quay = { kind = "footnote", text = "It is the harbour master\u{2019}s ledger\u{2014}kept daily.\nA second para" .. SHY .. "graph of the em" .. SHY .. "bankment." }
    TestRunner:assertEqual(WindowChat.asWritten(quay, "master\u{2019} s ledger\u{2014} kept"), "master\u{2019}s ledger\u{2014}kept")
    TestRunner:assertEqual(WindowChat.asWritten(quay, "of the em" .. SHY .. " bankment."), "of the embankment.", "a word broken at a line's end, whole")
    TestRunner:assertEqual(WindowChat.asWritten(quay, "daily. A second"), "daily.\nA second", "the text's own line break between two paragraphs")
    TestRunner:assertEqual(WindowChat.asWritten(quay, "kept daily"), "kept daily", "found as it is: as it is")
    TestRunner:assertEqual(WindowChat.asWritten(quay, "words not in it"), "words not in it", "not found: the words as handed over")
    TestRunner:assertEqual(WindowChat.asWritten({ kind = "viewer" }, "no text handed over"), "no text handed over")
    TestRunner:assertEqual(WindowChat.asWritten(nil, "x"), "x")
    -- placed by its two ends alone (its letters differ inside): the words as handed over
    TestRunner:assertEqual(WindowChat.asWritten({ kind = "footnote", text = shown }, long_sel), long_sel)
    -- the menu does it for every row, where the window handed its text over
    local viewer = read("koassistant/ui/chatgptviewer.lua")
    local b0 = assert(viewer:find("function ChatGPTViewer.buildTextSelectionPopup(text, opts)", 1, true))
    TestRunner:assertTrue(viewer:sub(b0, b0 + 1600):find('text = require("koassistant.ui.window_chat").asWritten(opts.window, text)', 1, true) ~= nil)
    -- only marks selected, or words that are not there: not found
    TestRunner:assertEqual(WindowChat.locate(shown, "..."), nil)
    TestRunner:assertEqual(WindowChat.locate(shown, "a different passage altogether that is nowhere in this text at all"), nil)
end)

-- A chat window's Markdown view draws a heading, a quote, a rule between two
-- messages and the messages' labels as styles; the window's plain text (what
-- a selection is looked for in) writes them as signs. A selection that ran
-- over one of them was not found, and the context chip greyed Paragraph and
-- Sentence out with Nothing marked (B859; the maintainer, 2026-12-08: "still
-- in some cases grayed out paragraph and sentence"). Found in the real app
-- by trying every run of words of a formatted answer.
TestRunner:test("a selection that runs over a heading, a quote or a message's label is found (signs are no letters)", function()
    local RULE = string.rep("\u{2500}", 15)
    local text = "\u{25B6} User:\n\nTell me about the ledger.\n\n" .. RULE .. "\n\u{25C9} KOAssistant:\n\n"
        .. "\u{25E4} The ledger and the quay\n\nThe harbour master keeps a toll ledger.\n\n"
        .. "\u{2022} A bullet, with a link inside it.\n\n\u{2502} A quoted line: the tide waits.\n\n"
        .. "\u{25E3} A second heading\n\nA last paragraph ends here. \u{2192} See the note. \u{2610} a task \u{2611} done"
    local function found(sel)
        local prev, _nxt, s, e = WindowChat.locate(text, sel)
        return prev ~= nil and text:sub(s, e) or nil
    end
    -- as the Markdown view hands them over: the words it drew, joined by spaces
    TestRunner:assertTrue(found("the ledger. \u{25C9} KOAssistant: The ledger") ~= nil, "from the question over the label into the heading")
    TestRunner:assertTrue(found("KOAssistant: The ledger and") ~= nil, "from the label into a heading (its corner mark is not drawn)")
    TestRunner:assertTrue(found("inside it. A quoted line") ~= nil, "from a list item into a quote (its bar is not drawn)")
    TestRunner:assertTrue(found("the tide waits. A second heading") ~= nil, "from a quote into the next heading")
    TestRunner:assertTrue(found("ends here. See the note") ~= nil, "over an arrow")
    TestRunner:assertTrue(found("a task done") ~= nil, "over a task's boxes")
    TestRunner:assertEqual(found("toll ledger"), "toll ledger", "and plain words as before")
    -- the context for such a selection is there again
    local wc = WindowChat.describe({ kind = "chat", text = text }, "KOAssistant: The ledger and", "paragraph")
    TestRunner:assertTrue(WindowChat.placed(wc), "placed: Paragraph and Sentence are offered")
    -- letters of other scripts and letter-like signs stay letters
    TestRunner:assertEqual(found("\u{2190}"), nil, "a sign the text does not hold is not found")
    local prev = WindowChat.locate("caf\u{00E9} \u{2103} 20 \u{4E2D}\u{6587} here", "\u{4E2D}\u{6587} here")
    TestRunner:assertEqual(prev, "caf\u{00E9} \u{2103} 20 ")
    TestRunner:assertEqual(WindowChat.locate("caf\u{00E9} \u{2103} 20", "cafe"), nil, "an accent still counts")
end)

-- A word the window's text holds more than once (B857): the selection is the
-- words alone, and the first place they stand was taken for it. A held word
-- stands twice in most notes worth a lookup (a commentary's entry repeats its
-- term), and its "sentence" was then another sentence's. The widget knows
-- what stands around the selection; the description carries those words.
TestRunner:test("words the text holds more than once are found where the finger was, by what stands around them", function()
    local note = "A lantern hung by the door. Nobody slept that night. The second lantern stood on the table, and a third lantern was lost."
    -- no neighbours known: the first place, as before
    local prev = WindowChat.locate(note, "lantern")
    TestRunner:assertEqual(prev, "A ")
    -- the second place, by the words before and after it
    prev = WindowChat.locate(note, "lantern", { before = "that night. The second", after = "stood on the table" })
    TestRunner:assertEqual(prev, "A lantern hung by the door. Nobody slept that night. The second ")
    -- the third, by what stands before it alone (a selection that ends its page)
    local _p, nxt = WindowChat.locate(note, "lantern", { before = "the table, and a third", after = "" })
    TestRunner:assertEqual(nxt, " was lost.")
    -- by what stands after it alone (a selection that starts its page)
    prev = WindowChat.locate(note, "lantern", { before = "", after = "was lost." })
    TestRunner:assertEqual(prev, note:sub(1, #note - #"lantern was lost."))
    -- the neighbours as a widget hands them over: soft hyphens, a word broken at a line's end, typographic marks
    prev = WindowChat.locate(note, "lantern", { before = "slept that night. The sec\u{00AD}ond", after = "stood on the ta- ble" })
    TestRunner:assertEqual(prev, "A lantern hung by the door. Nobody slept that night. The second ")
    -- neighbours that are nowhere beside the words (another rendering): the first place, as before
    prev = WindowChat.locate(note, "lantern", { before = "words that are", after = "not in this note" })
    TestRunner:assertEqual(prev, "A ")
    -- a neighbour of a letter or two decides nothing
    prev = WindowChat.locate(note, "lantern", { before = "xd", after = "" })
    TestRunner:assertEqual(prev, "A ")
    -- words that stand once: found the usual way, whatever the neighbours say
    prev = WindowChat.locate(note, "Nobody slept", { before = "wrong", after = "words here" })
    TestRunner:assertEqual(prev, "A lantern hung by the door. ")
    -- the selection's own marks are still part of it
    local _a, _b, s, e = WindowChat.locate("He said \u{201C}lantern\u{201D} once. Then \u{201C}lantern\u{201D} again.", "\u{201C}lantern\u{201D}",
        { before = "once. Then", after = "again." })
    TestRunner:assertEqual(("He said \u{201C}lantern\u{201D} once. Then \u{201C}lantern\u{201D} again."):sub(s, e), "\u{201C}lantern\u{201D}")
    TestRunner:assertTrue(s > 30, "the second one")

    -- the description carries them: the context is the touched place's
    local wc = WindowChat.describe({ kind = "footnote", text = note,
        around = { before = "that night. The second", after = "stood on the table" } }, "lantern", "sentence")
    TestRunner:assertEqual(WindowChat.contextText(wc), "The second >>>lantern<<< stood on the table, and a third lantern was lost.")
    TestRunner:assertTrue(WindowChat.dictionaryContext(wc, "sentence", 100):find(">>>lantern<<<  stood on the table", 1, true) ~= nil)
    -- and the selected words as the text writes them are that place's
    TestRunner:assertEqual(WindowChat.asWritten({ text = "The Lantern, first. Then the lantern again.",
        around = { before = "first. Then the", after = "again." } }, "lantern"), "lantern")
end)

-- One helper tells a run what window its words stand in: the selection
-- menu's rows, the dictionary bypass on a held word and the buttons of
-- KOReader's dictionary window on a word looked up from a window (B857).
TestRunner:test("a run on words of a window is told what the window is, the same way from every door", function()
    local window = { kind = "footnote", kinds = { "nearby_text" },
        text = "A lantern hung by the door. Nobody slept that night." }
    local define = { id = "quick_define", dictionary_action = true, prompt = "Define {highlighted_text}. {context_section}" }
    local explain = { id = "quick_explain", prompt = "Explain {highlighted_text}" }
    local cfg = { features = { window_selection_context = "paragraph", dictionary_context_mode = "sentence" } }
    local wc = WindowChat.attachToRun(cfg, window, "lantern", define, nil, nil)
    TestRunner:assertTrue(cfg.features._window_chat == wc, "the description is on the run's own features")
    TestRunner:assertEqual(wc.sel, "lantern")
    TestRunner:assertEqual(wc.mode, "paragraph", "the reader's setting for windows")
    TestRunner:assertEqual(wc.dict_mode, "sentence", "the dictionary's own setting")
    TestRunner:assertEqual(cfg.features._xray_context_prefix, nil, "a dictionary answer takes no note")
    TestRunner:assertTrue(WindowChat.hasDictionaryContext(wc, 100), "it has a sentence around the word")
    -- an action that answers about the words: the note that says where they stand
    cfg = { features = {} }
    WindowChat.attachToRun(cfg, window, "lantern", explain, "/books/a.epub", nil)
    TestRunner:assertTrue(cfg.features._xray_context_prefix:find("a footnote or note popup of this work", 1, true) ~= nil)
    -- a window of no book says so
    cfg = { features = { _xray_entry_book = false } }
    WindowChat.attachToRun(cfg, { kind = "chat", text = "An answer about a lantern." }, "lantern", explain, nil, nil)
    TestRunner:assertTrue(cfg.features._xray_context_prefix:find("of this work", 1, true) == nil
        and cfg.features._xray_context_prefix:find("about this work", 1, true) == nil, "no book named")
    -- the dictionary's setting on None: nothing is sent, and the answer's own switch still has a sentence to turn on
    cfg = { features = { dictionary_context_mode = "none" } }
    wc = WindowChat.attachToRun(cfg, window, "lantern", define, nil, nil)
    TestRunner:assertEqual(wc.dict_mode, "none")
    TestRunner:assertEqual(WindowChat.dictionaryContext(wc, wc.dict_mode, 100), "")
    TestRunner:assertTrue(WindowChat.hasDictionaryContext(wc, 100))
    -- a window that holds the word and nothing else: no context to switch on
    cfg = { features = {} }
    wc = WindowChat.attachToRun(cfg, { kind = "viewer", text = "lantern" }, "lantern", define, nil, nil)
    TestRunner:assertFalse(WindowChat.hasDictionaryContext(wc, 100))
    -- nothing known of the window: nothing done
    cfg = { features = {} }
    TestRunner:assertEqual(WindowChat.attachToRun(cfg, nil, "lantern", define, nil, nil), nil)
    TestRunner:assertEqual(cfg.features._window_chat, nil)
    TestRunner:assertFalse(WindowChat.hasDictionaryContext(nil, 100))
    -- the three doors use it (the menu's rows, the bypass, the dictionary window's buttons)
    local viewer = read("koassistant/ui/chatgptviewer.lua")
    TestRunner:assertTrue(viewer:find("WindowChat.attachToRun(cfg, opts.window, text, action, book_path, run_ui)", 1, true) ~= nil)
    local main = read("main.lua")
    local _n, calls = main:gsub("_attachLookupWindow%(dict_config, lookup_window, word, ", "")
    TestRunner:assertEqual(calls, 2, "the bypass's run and the dictionary window's buttons")
    TestRunner:assertTrue(main:find("local wc = WindowChat.attachToRun(dict_config, window, word, action, book, self.ui)", 1, true) ~= nil)
end)

TestRunner:test("a window's HTML as the text a reader sees: a line per block, the source's own line breaks as spaces", function()
    local html = '<aside epub:type="footnote" id="fn-7">\n    <p class="endnote" dir="ltr"><sup>7</sup> The Throne ex\u{00AD}tends\n over the heavens.</p>\n'
        .. '    <p>A second para&shy;graph &amp; more&nbsp;here.</p>\n  </aside>'
    local text = WindowChat.htmlText(html)
    TestRunner:assertEqual(text, "7 The Throne extends over the heavens.\nA second paragraph & more here.")
    -- blocks that are not paragraphs end a line too; a line break is a line break
    TestRunner:assertEqual(WindowChat.htmlText("<div>One</div><div>Two<br/>Three</div><ul><li>a</li><li>b</li></ul>"), "One\nTwo\nThree\na\nb")
    -- inline tags are no break; a table's cells stand apart
    TestRunner:assertEqual(WindowChat.htmlText("<p>An <i>old</i> <b>lamp</b>.</p>"), "An old lamp.")
    TestRunner:assertEqual(WindowChat.htmlText("<table><tr><td>one</td><td>two</td></tr></table>"), "one two")
    -- what is no text: comments, styles, scripts, a doctype
    TestRunner:assertEqual(WindowChat.htmlText("<!DOCTYPE html><style>p { color: red }</style><!-- note --><p>Shown</p><script>x()</script>"), "Shown")
    -- numbered entities; a sign that is no tag stays
    TestRunner:assertEqual(WindowChat.htmlText("<p>a &#60; b &#x2014; c, 3 < 4</p>"), "a < b \u{2014} c, 3 < 4")
    TestRunner:assertEqual(WindowChat.htmlText(nil), "")
    -- the two KOReader windows whose text is HTML read it this way
    local main = read("main.lua")
    TestRunner:assertTrue(main:find('require("koassistant.ui.window_chat").htmlText(popup.html)', 1, true) ~= nil, "the footnote popup")
    TestRunner:assertTrue(main:find('window = require("koassistant.ui.dict_buttons").windowOf(dql_self,\n'
        .. '            require("koassistant.ui.window_chat").htmlText),', 1, true) ~= nil, "the lookup window")
end)

-- A long footnote that is ONE paragraph (the maintainer's: 2,400 characters,
-- no line break): the default is its paragraph, which is longer than the cap
-- on text around a selection. It is cut around the selection, at sentence
-- ends, never dropped. (A footnote is the book's own text, "the text around
-- what you tap": `NEARBY`, as main.lua's footnote window hands it over.)
local NEARBY = { "nearby_text" }
TestRunner:test("a long paragraph and a long sentence are cut around the selection, never dropped", function()
    local parts = {}
    for i = 1, 60 do parts[i] = "Sentence number " .. i .. " of a note that is one long paragraph." end
    local text = table.concat(parts, " ")
    TestRunner:assertTrue(#text > ScopeResolver.MAX_CONTEXT_CHARS and not text:find("\n"))
    local wc = WindowChat.describe({ kind = "footnote", kinds = NEARBY, text = text }, "number 30 of a note")
    TestRunner:assertEqual(WindowChat.effectiveMode(wc), "paragraph")
    local ctx = WindowChat.contextText(wc)
    TestRunner:assertTrue(ctx ~= "", "something goes along")
    TestRunner:assertEqual(WindowChat.sentMode(wc), "paragraph")
    TestRunner:assertTrue(#ctx <= ScopeResolver.MAX_CONTEXT_CHARS + 12, "within the cap (and the marks)")
    TestRunner:assertTrue(ctx:find("Sentence >>>number 30 of a note<<< that is one long paragraph.", 1, true) ~= nil)
    TestRunner:assertTrue(ctx:find("^\u{2026}Sentence number %d+ of a note") ~= nil, "it starts with a whole sentence: " .. ctx:sub(1, 60))
    TestRunner:assertTrue(ctx:find("one long paragraph%.\u{2026}$") ~= nil, "and ends with one: " .. ctx:sub(-60))
    TestRunner:assertTrue(ctx:find("number 1 of", 1, true) == nil and ctx:find("number 60 of", 1, true) == nil, "its far ends are left out")
    -- the selection near the start: nothing cut before it, and the room the
    -- short side leaves goes to the other (most of the cap is used)
    local early = WindowChat.describe({ kind = "footnote", kinds = NEARBY, text = text }, "number 2 of a note")
    local ec = WindowChat.contextText(early)
    TestRunner:assertTrue(ec:find("^Sentence number 1 of") ~= nil)
    TestRunner:assertTrue(#ec > ScopeResolver.MAX_CONTEXT_CHARS * 0.9 and #ec <= ScopeResolver.MAX_CONTEXT_CHARS + 12, "bytes: " .. #ec)
    local late = WindowChat.describe({ kind = "footnote", kinds = NEARBY, text = text }, "number 59 of a note")
    local lc = WindowChat.contextText(late)
    TestRunner:assertTrue(lc:find("number 60 of a note that is one long paragraph.", 1, true) ~= nil
        and lc:sub(-1) == "." and #lc > ScopeResolver.MAX_CONTEXT_CHARS * 0.9, "near the end the same")
    -- one sentence longer than the cap (no sentence end to cut at): whole words
    local words = {}
    for i = 1, 500 do words[i] = "word" .. i end
    local run = table.concat(words, " ")
    local ws = WindowChat.describe({ kind = "viewer", text = run }, "word250 word251")
    local sc = WindowChat.contextText(ws, "sentence")
    TestRunner:assertTrue(sc:find(">>>word250 word251<<<", 1, true) ~= nil and #sc <= ScopeResolver.MAX_CONTEXT_CHARS + 12)
    TestRunner:assertTrue(sc:find("^\u{2026}word%d+ ") ~= nil and sc:find(" word%d+\u{2026}$") ~= nil, "cut between words")
    -- a selection that cannot be placed in a long text: nothing goes, and the
    -- chip marks what really goes (never a greyed-out row shown as picked)
    local lost = WindowChat.describe({ kind = "footnote", kinds = NEARBY, text = text }, "words that are nowhere in it at all")
    TestRunner:assertFalse(WindowChat.placed(lost))
    TestRunner:assertEqual(WindowChat.effectiveMode(lost), "paragraph")
    TestRunner:assertEqual(WindowChat.sentMode(lost), "none")
    TestRunner:assertEqual(WindowChat.sentMode(lost, "whole"), "whole", "the whole text needs no place")
    local src = read("koassistant/ui/window_chat.lua")
    TestRunner:assertTrue(src:find("local current = WindowChat.sentMode(wc)", 1, true) ~= nil, "the picker marks what is sent")
end)

-- What "short" is (B860; the maintainer, 2026-12-08: "should we just always do
-- the whole text or what should long threshold be? Would an action really be
-- slower if we included all the content from a window?"). Measured that day:
-- the first word of an answer comes as fast with 30,000 characters along as
-- with 2,000. So a text that is not the book's own goes along whole up to
-- 8,000 characters; a footnote, which is the book's text and goes out as "the
-- text around what you tap" (a page at most unasked), keeps the page's measure.
TestRunner:test("short is 8,000 characters for a window's text, a page's worth for a footnote, counted as it reads", function()
    TestRunner:assertEqual(WindowChat.SHORT_CHARS, 8000)
    local parts = {}
    for i = 1, 90 do parts[i] = "A sentence of an entry that explains the word at length, number " .. i .. "." end
    local entry = table.concat(parts, " ")
    TestRunner:assertTrue(#entry > 5000 and #entry < WindowChat.SHORT_CHARS, "about 6,000 characters: " .. #entry)
    -- a looked-up entry, an article, an answer, a text viewer: whole
    for _i, kind in ipairs({ "dictionary", "wikipedia", "chat", "viewer" }) do
        local wc = WindowChat.describe({ kind = kind, text = entry }, "number 45")
        TestRunner:assertEqual(WindowChat.isShort(wc), true, kind)
        TestRunner:assertEqual(WindowChat.effectiveMode(wc), "whole", kind .. ": all of it by default")
        local ctx = WindowChat.contextText(wc)
        TestRunner:assertEqual(#ctx, #entry + 6, kind .. ": nothing left out")
        TestRunner:assertTrue(ctx:find(">>>number 45<<<", 1, true) ~= nil and ctx:find("number 1.", 1, true) ~= nil
            and ctx:sub(-10) == "number 90.", kind .. ": from its first sentence to its last")
        TestRunner:assertEqual(WindowChat.wholeRow(wc), WindowChat.wholeLabel(kind), kind .. ": its row names no length")
    end
    -- an X-Ray entry and a saved result follow what they were built from (asked
    -- for by those kinds): the longer measure too
    local xray = WindowChat.describe({ kind = "xray", kinds = { "book_text" }, text = entry }, "number 45")
    TestRunner:assertEqual(WindowChat.effectiveMode(xray), "whole")
    -- the same text as a FOOTNOTE: the paragraph by default, the whole one pick away
    local note = WindowChat.describe({ kind = "footnote", kinds = NEARBY, text = entry }, "number 45")
    TestRunner:assertEqual(WindowChat.isShort(note), false)
    TestRunner:assertEqual(WindowChat.effectiveMode(note), "paragraph", "a footnote keeps the page's measure")
    TestRunner:assertTrue(#WindowChat.contextText(note) <= ScopeResolver.MAX_CONTEXT_CHARS + 12)
    TestRunner:assertEqual(WindowChat.effectiveMode(note, "whole"), "whole", "picked, it is whole")
    TestRunner:assertEqual(#WindowChat.contextText(note, "whole"), #entry + 6)
    TestRunner:assertTrue(WindowChat.wholeRow(note):find("^Whole footnote %(%d,%d%d%d characters%)$") ~= nil, WindowChat.wholeRow(note))
    -- past the measure: the paragraph, for every kind
    local long = entry .. "\n\nThe harbour master keeps a ledger of every lantern.\n\n" .. entry
    TestRunner:assertTrue(#long > WindowChat.SHORT_CHARS)
    local wl = WindowChat.describe({ kind = "dictionary", text = long }, "keeps a ledger")
    TestRunner:assertEqual(WindowChat.effectiveMode(wl), "paragraph")
    TestRunner:assertEqual(WindowChat.contextText(wl), "The harbour master >>>keeps a ledger<<< of every lantern.")
    -- as it reads, not as its bytes: 1,500 Arabic letters and spaces are 2,700
    -- bytes, and a footnote of that length is a page's worth (it read as long)
    local arabic = string.rep("\u{0645}\u{0636}\u{0627}\u{0641} ", 300)
    local an = WindowChat.describe({ kind = "footnote", kinds = NEARBY, text = arabic }, "x")
    TestRunner:assertEqual(WindowChat.size(an), 1500)
    TestRunner:assertTrue(#arabic > ScopeResolver.MAX_CONTEXT_CHARS, "more bytes than the page's cap: " .. #arabic)
    TestRunner:assertEqual(WindowChat.isShort(an), true)
    TestRunner:assertEqual(WindowChat.effectiveMode(an), "whole")
    -- and an entry in Arabic letters of 6,000 characters (10,800 bytes) is short
    local ae = WindowChat.describe({ kind = "dictionary", text = string.rep("\u{0645}\u{0636}\u{0627}\u{0641} ", 1200) }, "x")
    TestRunner:assertEqual(WindowChat.size(ae), 6000)
    TestRunner:assertEqual(WindowChat.effectiveMode(ae), "whole")
    -- an empty text is nothing to send, whatever the mode says
    local none = WindowChat.describe({ kind = "viewer", text = "" }, "x")
    TestRunner:assertEqual(WindowChat.isShort(none), false)
    TestRunner:assertEqual(WindowChat.contextText(none), "")
end)

TestRunner:test("the text that goes along: the whole text of a short window, else the paragraph; a pick is a pick", function()
    local wc = WindowChat.describe({ kind = "footnote", text = FOOTNOTE }, "night was a long")
    TestRunner:assertEqual(wc.mode, "auto", "the default")
    TestRunner:assertEqual(WindowChat.effectiveMode(wc), "whole", "a short window: all of it")
    local whole = WindowChat.contextText(wc)
    TestRunner:assertTrue(whole:find("so the >>>night was a long<<< one.", 1, true) ~= nil, "the selection marked in it")
    TestRunner:assertTrue(whole:find("The door was left open.", 1, true) ~= nil, "to the end")
    -- the paragraph, the sentence, nothing
    TestRunner:assertEqual(WindowChat.contextText(wc, "paragraph"),
        "A lantern still burns on the table, so the >>>night was a long<<< one. Nobody in the house has slept.",
        "the paragraph it stands in, from line break to line break, as written")
    TestRunner:assertEqual(WindowChat.contextText(wc, "sentence"),
        "A lantern still burns on the table, so the >>>night was a long<<< one.", "its sentence")
    -- a sentence in the middle of a paragraph: from the sentence end before it to the one after
    local mid = WindowChat.describe({ kind = "chat", text = "First one. The second holds the word here. And a third." }, "the word")
    TestRunner:assertEqual(WindowChat.contextText(mid, "sentence"), "The second holds >>>the word<<< here.")
    -- a number with a point in it is no sentence end
    local num = WindowChat.describe({ kind = "chat", text = "It cost 3.50 for the ledger and more. Next." }, "the ledger")
    TestRunner:assertEqual(WindowChat.contextText(num, "sentence"), "It cost 3.50 for >>>the ledger<<< and more.")
    -- nor is the stop of a title, nor an ellipsis before a lowercase letter (B1075)
    local titled = WindowChat.describe({ kind = "chat", text = "It rained. Mr. Marrow took the ledger… and left with Dr. Venn. Next." }, "the ledger")
    TestRunner:assertEqual(WindowChat.contextText(titled, "sentence"), "Mr. Marrow took >>>the ledger<<<… and left with Dr. Venn.")
    TestRunner:assertEqual(WindowChat.contextText(wc, "none"), "")
    -- a long window: the default is the paragraph; the whole text is still a
    -- choice, all of it, and its row says how long it is (the maintainer,
    -- 2026-12-05: "why should it be unselectable? I thought we limited it to
    -- paragraph for long text by default, not permanently disabling the whole text")
    local long = {}
    for i = 1, 80 do long[i] = "A line of an answer that goes on for a while, number " .. i .. "." end
    local long_text = table.concat(long, " ") .. "\n\nThe harbour master keeps a ledger of every lantern.\n\n" .. table.concat(long, " ")
    local wl = WindowChat.describe({ kind = "chat", text = long_text }, "keeps a ledger")
    TestRunner:assertTrue(#long_text > WindowChat.SHORT_CHARS)
    TestRunner:assertEqual(WindowChat.effectiveMode(wl), "paragraph")
    TestRunner:assertEqual(WindowChat.isShort(wl), false)
    TestRunner:assertEqual(WindowChat.isShort(wc), true)
    local lp = WindowChat.contextText(wl)
    TestRunner:assertTrue(lp:find(">>>keeps a ledger<<<", 1, true) ~= nil and #lp <= ScopeResolver.MAX_CONTEXT_CHARS, "within the cap on text around a selection")
    TestRunner:assertEqual(WindowChat.effectiveMode(wl, "whole"), "whole", "a pick of the whole text is the whole text, whatever its length")
    local all = WindowChat.contextText(wl, "whole")
    TestRunner:assertTrue(all:find("number 1.", 1, true) ~= nil and all:find(">>>keeps a ledger<<<", 1, true) ~= nil
        and all:sub(-10) == "number 80.", "from its first line to its last, the selection marked")
    TestRunner:assertEqual(#all, #long_text + 6, "nothing left out")
    -- the reader's default set to the whole text: a long window's too
    wl.mode = "whole"
    TestRunner:assertEqual(WindowChat.contextText(wl), all)
    -- the row that sends it: a long text says how long it is, a short one does not
    TestRunner:assertEqual(WindowChat.wholeRow(wc), "Whole footnote")
    local n = WindowChat.size(wl)
    TestRunner:assertEqual(n, #long_text, "plain letters: a character each")
    local row = WindowChat.wholeRow(wl)
    TestRunner:assertTrue(row:find("^Whole text %(%d,%d%d%d characters%)$") ~= nil, row)
    TestRunner:assertEqual(row, "Whole text (" .. tostring(n):gsub("^(%d)(%d%d%d)$", "%1,%2") .. " characters)")
    -- characters, not bytes: Arabic letters are two bytes each
    local arabic = WindowChat.describe({ kind = "footnote", kinds = NEARBY, text = string.rep("\u{0645}\u{0636}\u{0627}\u{0641} ", 600) }, "x")
    TestRunner:assertEqual(WindowChat.size(arabic), 3000)
    TestRunner:assertEqual(WindowChat.wholeRow(arabic), "Whole footnote (3,000 characters)")
    -- the selection is the whole text: nothing to add
    TestRunner:assertEqual(WindowChat.contextText(WindowChat.describe({ kind = "viewer", text = "only this" }, "only this")), "")
    -- a selection that cannot be found: the whole text all the same, no paragraph to cut
    local lost = WindowChat.describe({ kind = "viewer", text = "Some text of a window." }, "words not in it")
    TestRunner:assertEqual(WindowChat.contextText(lost), "Some text of a window.")
    TestRunner:assertEqual(WindowChat.contextText(lost, "paragraph"), "")
    -- the text handed over as a function is read once, when the run is described
    local calls = 0
    local wf = WindowChat.describe({ kind = "chat", text = function() calls = calls + 1 return "An answer." end }, "answer")
    TestRunner:assertEqual(wf.text, "An answer.")
    WindowChat.contextText(wf)
    TestRunner:assertEqual(calls, 1, "the description outlives the window")
    -- a window that hands over nothing
    TestRunner:assertEqual(WindowChat.contextText(WindowChat.describe(nil, "x")), "")
end)

TestRunner:test("the note says where the words were selected, in the model's language", function()
    local function where(window, no_book) return WindowChat.where(WindowChat.describe(window, "x"), no_book) end
    TestRunner:assertEqual(where({ kind = "footnote" }), "a footnote or note popup of this work")
    -- KOReader's lookup window in general terms (it shows a dictionary, and
    -- just as well a commentary or a translation installed as one: the
    -- maintainer, 2026-12-05); the source's own title says what the entry is
    TestRunner:assertEqual(where({ kind = "dictionary", word = "lantern" }), 'a lookup popup: the entry for "lantern"')
    TestRunner:assertEqual(where({ kind = "dictionary", word = "lantern", title = "Harbour Glossary" }),
        'a lookup popup: the entry for "lantern" in "Harbour Glossary"')
    TestRunner:assertEqual(where({ kind = "dictionary", title = "Harbour Glossary" }), 'a lookup popup: an entry in "Harbour Glossary"')
    local dict_note = WindowChat.prefix(WindowChat.describe({ kind = "dictionary", word = "verse 12", title = "A Commentary" }, "x"))
    TestRunner:assertTrue(dict_note:find("dictionary entry", 1, true) == nil, "never called a dictionary entry")
    TestRunner:assertTrue(dict_note:find("It is reference material the reader looked up (a dictionary, a commentary, a translation or the like, as its title says), not the page being read.", 1, true) ~= nil, dict_note)
    TestRunner:assertEqual(where({ kind = "wikipedia", word = "Lantern" }), 'the Wikipedia article "Lantern"')
    TestRunner:assertEqual(where({ kind = "chat" }), "a chat with an AI assistant about this work")
    TestRunner:assertEqual(where({ kind = "chat" }, true), "a chat with an AI assistant", "a general chat's window: no book")
    TestRunner:assertEqual(where({ kind = "saved_result", title = "Summary" }), 'a saved AI-generated result ("Summary") about this work')
    TestRunner:assertEqual(where({ kind = "xray", entry = { name = "The Toll House", category = "World" } }),
        'the X-Ray entry for "The Toll House" (World) of this work')
    TestRunner:assertEqual(where({ kind = "xray", entry = { name = "Orrin Blackwood", category = "Cast", elsewhere = true } }),
        'the X-Ray entry for "Orrin Blackwood" (Cast), carried from another book\'s X-Ray',
        "an entry carried from another book is not this book's")
    TestRunner:assertEqual(where({ kind = "xray", entry = { name = "Orrin Blackwood", category = "Cast", several = true } }),
        'a page with what the X-Rays of several works say about "Orrin Blackwood" (Cast)', "a series' or a project's X-Ray")
    TestRunner:assertEqual(where({ kind = "xray", entry = { name = "Current State", status = true, several = true } }),
        'a page with the "Current State" sections of the X-Rays of several works')
    TestRunner:assertEqual(where({ kind = "viewer", title = "Harbour rules" }), 'a text window ("Harbour rules")')
    TestRunner:assertEqual(where({ kind = "something new" }), "a text window", "an unknown kind is a text window")
    -- the note alone, and with the window's text
    local wc = WindowChat.describe({ kind = "xray", entry = { name = "The Toll House", category = "World" } }, "stone house")
    TestRunner:assertEqual(WindowChat.prefix(wc),
        '(Note: The reader selected the text below in the X-Ray entry for "The Toll House" (World) of this work. '
        .. "An X-Ray here is a reader's guide to a work, written by an AI from the work's own text: an entry is analysis, not text from the work itself. "
        .. "This note is background only: answer what the reader asks about the text below, and do not mention this note or where the text comes from unless the reader asks.)")
    -- every note ends with the rule, and the X-Ray chat's own framing ends the same way
    for _i, kind in ipairs({ "footnote", "dictionary", "wikipedia", "chat", "saved_result", "xray", "viewer" }) do
        local note = WindowChat.prefix(WindowChat.describe({ kind = kind }, "x"))
        TestRunner:assertTrue(note:sub(-(#WindowChat.NOTE_RULE + 1)) == WindowChat.NOTE_RULE .. ")", kind)
    end
    local browser = read("koassistant/xray/xray_browser.lua")
    TestRunner:assertTrue(browser:find('local closing = " " .. WindowChat.XRAY_IS .. " " .. WindowChat.NOTE_RULE .. ")"', 1, true) ~= nil)
    local _c, ends = browser:gsub("%.%. closing\n", "")
    TestRunner:assertEqual(ends, 3, "the X-Ray chat's three framings")
    local with = WindowChat.prefix(WindowChat.describe({ kind = "footnote" }, "night"), "the >>>night<<< was long")
    TestRunner:assertTrue(with:find("\n\nThe text it stands in, for context (the selection is marked >>>like this<<<):\nthe >>>night<<< was long", 1, true) ~= nil, with)
    TestRunner:assertTrue(WindowChat.prefix(WindowChat.describe({ kind = "viewer" }, "x"), "all of it"):find("for context:\nall of it", 1, true) ~= nil,
        "no marks in the text: none promised")
end)

TestRunner:test("the mark on the chat's record, and the labels made from it", function()
    TestRunner:assertEqual(WindowChat.launchedFrom({ kind = "footnote" }), "window:footnote")
    TestRunner:assertEqual(WindowChat.launchedFrom({ kind = "dictionary" }), "window:dictionary")
    TestRunner:assertEqual(WindowChat.launchedFrom({ kind = "xray" }), "xray_chat", "an X-Ray entry's chat keeps the X-Ray browser's mark")
    TestRunner:assertEqual(WindowChat.launchedFrom(nil), "xray_chat")
    TestRunner:assertEqual(WindowChat.kindOf("window:footnote"), "footnote")
    TestRunner:assertEqual(WindowChat.kindOf("xray_chat"), nil)
    TestRunner:assertEqual(WindowChat.kindOf("artifact"), nil)
    TestRunner:assertEqual(WindowChat.kindOf("window:nonsense"), nil)
    TestRunner:assertEqual(WindowChat.listLabel("window:footnote"), "Footnote")
    TestRunner:assertEqual(WindowChat.listLabel("window:dictionary"), "Lookup", "KOReader's lookup window in general terms")
    TestRunner:assertEqual(WindowChat.dialogTitle({ kind = "dictionary" }), "KOAssistant: Lookup")
    TestRunner:assertEqual(WindowChat.listLabel("window:saved_result"), "Saved result")
    TestRunner:assertEqual(WindowChat.listLabel("xray_chat"), "X-Ray", "an X-Ray chat is labelled in the chat lists too")
    TestRunner:assertEqual(WindowChat.listLabel(nil), nil)
    TestRunner:assertEqual(WindowChat.dialogTitle({ kind = "footnote" }), "KOAssistant: Footnote")
    TestRunner:assertEqual(WindowChat.dialogTitle({ kind = "xray" }), "KOAssistant: X-Ray Chat")
    TestRunner:assertEqual(WindowChat.wholeLabel("footnote"), "Whole footnote")
    TestRunner:assertEqual(WindowChat.wholeLabel("xray"), "Whole entry")
    -- every chat list words a chat through the one row (test_chat_list.lua)
    local ChatList = require("koassistant.chat.chat_list")
    TestRunner:assertEqual(ChatList.title({ title = "Why?", launched_from = "window:footnote" }), "Footnote \u{00B7} Why?")
    TestRunner:assertEqual(ChatList.title({ title = "Why?" }), "Why?")
    -- the X-Ray browser's own list of X-Ray chats shows no label: its title says it
    TestRunner:assertEqual(ChatList.title({ title = "Why?", launched_from = "xray_chat" }), "X-Ray \u{00B7} Why?")
    TestRunner:assertEqual(ChatList.title({ title = "Why?", launched_from = "xray_chat" }, "xray_chat"), "Why?")
end)

TestRunner:test("which runs take the note, and the reader's default", function()
    TestRunner:assertTrue(WindowChat.takesNote({ id = "quick_explain" }))
    TestRunner:assertTrue(WindowChat.takesNote({ id = "explain" }))
    TestRunner:assertFalse(WindowChat.takesNote({ id = "translate", translate_view = true }), "a translation is about the words alone")
    TestRunner:assertFalse(WindowChat.takesNote({ id = "my_translate", translate_view = true }))
    TestRunner:assertFalse(WindowChat.takesNote({ id = "quick_define", dictionary_action = true }))
    TestRunner:assertTrue(WindowChat.takesNote({ id = "mine", compact_view = true, minimal_buttons = true }),
        "the window an answer opens in says nothing about it (B687)")
    TestRunner:assertFalse(WindowChat.takesNote({ id = "xray_lookup", local_handler = "xray_lookup" }))
    TestRunner:assertFalse(WindowChat.takesNote(nil))
    TestRunner:assertEqual(WindowChat.defaultMode({}), "auto")
    TestRunner:assertEqual(WindowChat.defaultMode({ window_selection_context = "sentence" }), "sentence")
    TestRunner:assertEqual(WindowChat.defaultMode({ window_selection_context = "whole" }), "whole")
    TestRunner:assertEqual(WindowChat.defaultMode({ window_selection_context = "nonsense" }), "auto")
    -- the setting: its row, its default, its values
    local Schema = require("koassistant.ui.settings_schema")
    local row
    local function find(items)
        for _i, item in ipairs(items or {}) do
            if item.id == "window_selection_context" then row = item end
            if item.items then find(item.items) end
        end
    end
    find(Schema.items)
    TestRunner:assertTrue(row ~= nil, "the settings row")
    TestRunner:assertEqual(row.path, "features.window_selection_context")
    TestRunner:assertEqual(row.default, WindowChat.DEFAULT_MODE)
    local values = {}
    for _i, o in ipairs(row.options) do values[#values + 1] = o.value end
    TestRunner:assertEqual(table.concat(values, " "), "auto whole paragraph sentence none")
end)

-- A window's text made from the reader's data (an X-Ray entry built from the
-- book's text, a footnote of the book) goes to a provider only where that
-- kind is allowed for it. Nothing is asked to OPEN the input window, nor at
-- a pick in its chip: text on Ask is asked for where it is sent (the Send,
-- an action's run), as the text around a selection on a page is, and the
-- Send goes on without it on a no (the maintainer, 2026-12-05, of the chip
-- that stood on Nothing for an X-Ray entry: "we need consistency for these
-- modes").
-- B846 (the maintainer, 2026-12-06: "the action should behave the same as it
-- does in the book"): an action run on words selected in a window takes of
-- the window's text what it takes of the text around a selection in the book.
TestRunner:test("what ONE action takes of the window's text is what it takes of the text around a selection in the book (B846)", function()
    local Actions = require("koassistant.prompts.actions")
    local f = {}
    -- a typed message: the chat's own mode
    TestRunner:assertEqual(WindowChat.actionMode(nil, f, "paragraph"), "paragraph")
    TestRunner:assertEqual(WindowChat.actionMode(nil, f, nil), "auto")
    -- an action that follows the reader's setting for the text around a selection: the window's setting here
    local explain = Actions.getById("quick_explain")
    TestRunner:assertTrue(explain ~= nil)
    TestRunner:assertEqual(WindowChat.actionMode(explain, f, "auto"), "auto", "Quick Explain: as the reader set it for windows")
    TestRunner:assertEqual(WindowChat.actionMode(explain, f, "sentence"), "sentence")
    TestRunner:assertEqual(WindowChat.actionMode(explain, f, "none"), "none", "Nothing is nothing")
    TestRunner:assertEqual(WindowChat.actionMode(Actions.getById("explain"), f, "whole"), "whole")
    -- a translation takes nothing unless its own context switch is on (B877: then what
    -- the reader set for windows, the sentence at least, as in the book); the dictionary
    -- family never (its prompts have a place of their own for context)
    TestRunner:assertEqual(WindowChat.actionMode(Actions.getById("translate"), f, "auto"), "none")
    TestRunner:assertEqual(WindowChat.actionMode(Actions.getById("translate"), { translate_use_context = true }, "auto"), "auto")
    TestRunner:assertEqual(WindowChat.actionMode(Actions.getById("translate"), { translate_use_context = true }, "paragraph"), "paragraph")
    TestRunner:assertEqual(WindowChat.actionMode(Actions.getById("translate"), { translate_use_context = true }, "none"), "sentence",
        "its own switch is on: the sentence at least, as in the book with Surrounding Context on None")
    TestRunner:assertEqual(WindowChat.actionMode(Actions.getById("translate"),
        { translate_use_context = true, is_full_page_translate = true }, "auto"), "none", "never for a whole page")
    TestRunner:assertEqual(WindowChat.actionMode(Actions.getById("quick_define"), f, "auto"), "none")
    TestRunner:assertEqual(WindowChat.actionMode(Actions.getById("dictionary"), f, "whole"), "none")
    TestRunner:assertEqual(WindowChat.actionMode({ id = "x", local_handler = "x" }, f, "auto"), "none")
    -- an action set never to take the text around a selection, one with a scope picker, one with a context place of its own
    TestRunner:assertEqual(WindowChat.actionMode({ id = "mine", prompt = "Do {highlighted_text}", use_surrounding_context = false }, f, "auto"), "none")
    TestRunner:assertEqual(WindowChat.actionMode({ id = "mine", prompt = "Do {highlighted_text}", source_selection = {} }, f, "auto"), "none")
    TestRunner:assertEqual(WindowChat.actionMode({ id = "mine", prompt = "Do {highlighted_text}\n{context_section}" }, f, "auto"), "none")
    -- an action set to take it: as much as the reader's setting says, and off is off (B1197)
    local wiki = Actions.getById("wiki")
    TestRunner:assertEqual(wiki.use_surrounding_context, true)
    TestRunner:assertEqual(WindowChat.actionMode(wiki, f, "auto"), "auto")
    TestRunner:assertEqual(WindowChat.actionMode(wiki, f, "none"), "none")
    TestRunner:assertEqual(WindowChat.actionMode({ id = "mine", prompt = "Do", use_surrounding_context = true, context_mode = "paragraph" }, f, "none"), "none")
    -- (beside a scope picker of its own as well, which takes none by itself: above)
    TestRunner:assertEqual(WindowChat.actionMode({ id = "mine", prompt = "Do", use_surrounding_context = true, source_selection = {} }, f, "auto"), "auto")
    -- one of the reader's own that is a dictionary action: the word's sentence, and nothing beside it
    TestRunner:assertEqual(WindowChat.actionMode({ id = "mine", prompt = "Roots of {highlighted_text}", dictionary_action = true }, f, "whole"), "none")
end)

TestRunner:test("a dictionary action gets the words' sentence from the window, by the dictionary's own setting (B846)", function()
    local Actions = require("koassistant.prompts.actions")
    local text = "The first sentence is about the weather. A lantern still burns on the table, so the night was a long one. "
        .. "Nobody in the house has slept.\nThe door was left open."
    local wc = WindowChat.describe({ kind = "footnote", text = text, kinds = { "nearby_text" } }, "lantern", "auto")
    -- the sentence: the book's own cut (one whole sentence before the word's own, the word marked)
    local ctx = WindowChat.dictionaryContext(wc, "sentence", 100)
    TestRunner:assertEqual(ctx, ScopeResolver.trimContext("The first sentence is about the weather. A ",
        " still burns on the table, so the night was a long one. Nobody in the house has slept.\nThe door was left open.",
        "lantern", "sentence", { char_count = 100 }), "the same function a word of the book is cut by")
    TestRunner:assertTrue(ctx:find(">>>lantern<<<", 1, true) ~= nil)
    TestRunner:assertTrue(ctx:find("still burns on the table, so the night was a long one.", 1, true) ~= nil)
    TestRunner:assertTrue(ctx:find("The door was left open", 1, true) == nil, "not the whole footnote")
    -- the other modes of Dictionary Settings
    TestRunner:assertEqual(WindowChat.dictionaryContext(wc, "none", 100), "")
    TestRunner:assertEqual(WindowChat.dictionaryContext(wc, nil, 100), "")
    local chars = WindowChat.dictionaryContext(wc, "characters", 10)
    TestRunner:assertTrue(chars:find(">>>lantern<<<", 1, true) ~= nil and #chars < 60, chars)
    TestRunner:assertTrue(WindowChat.dictionaryContext(wc, "paragraph", 100):find("The first sentence is about the weather.", 1, true) ~= nil)
    -- words that are not in the window's text, a window with nothing but the words, a chat about the whole window
    TestRunner:assertEqual(WindowChat.dictionaryContext(WindowChat.describe({ kind = "footnote", text = text }, "elsewhere", "auto"), "sentence"), "")
    TestRunner:assertEqual(WindowChat.dictionaryContext(WindowChat.describe({ kind = "footnote", text = "lantern" }, "lantern", "auto"), "sentence"), "")
    local whole = WindowChat.describe({ kind = "dictionary", text = text }, text, "auto")
    whole.whole = true
    TestRunner:assertEqual(WindowChat.dictionaryContext(whole, "sentence"), "")

    -- a chat's text as its window shows it: the lines between two messages are the window's own, and a word of a
    -- message's first sentence went out with "KOAssistant:" before it (B1161)
    local function inChat(chat, sel, mode)
        return WindowChat.dictionaryContext(WindowChat.describe({ kind = "chat", text = chat }, sel, "auto"), mode or "sentence", 100)
    end
    for _i, rule in ipairs({ "\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}", "---" }) do
        local chat = "Highlighted text: \"the storm\"\n\n\u{25C9} KOAssistant:\n\nA lantern still burned on the long table there. It was late\n\n"
            .. rule .. "\n\n\u{25B6} User:\n\nWho had left the door open that night?\n\n" .. rule
            .. "\n\n\u{25C9} KOAssistant:\n\nNobody in the whole house has ever said who it was. They slept."
        TestRunner:assertEqual(inChat(chat, "lantern"), "A  >>>lantern<<<  still burned on the long table there....", "an answer's first words")
        TestRunner:assertEqual(inChat(chat, "door"), "Who had left the  >>>door<<<  open that night?", "a question's")
        TestRunner:assertEqual(inChat(chat, "late"), "A lantern still burned on the long table there. It was  >>>late<<< ", "its last, with no full stop")
        TestRunner:assertEqual(inChat(chat, "Nobody"), " >>>Nobody<<<  in the whole house has ever said who it was....")
        TestRunner:assertEqual(inChat(chat, "slept"), "Nobody in the whole house has ever said who it was. They  >>>slept<<< .",
            "within a message as ever: one whole sentence before the word's own")
        TestRunner:assertTrue(inChat(chat, "door", "characters"):find("KOAssistant", 1, true) == nil, "nor in a count of characters")
        TestRunner:assertTrue(inChat(chat, "storm"):find("KOAssistant", 1, true) == nil, "nor after the quoted passage")
    end
    -- (in a window that is no chat such lines are words like any other)
    TestRunner:assertTrue(WindowChat.dictionaryContext(WindowChat.describe({ kind = "footnote",
        text = "He wrote:\n---\nThe lantern burned on until the morning came at last." }, "lantern", "auto"), "sentence"):find("He wrote", 1, true) ~= nil)

    -- what the run asks for first: the window's kinds, where the dictionary's context would be sent
    local define = Actions.getById("quick_define")
    local features = { _window_chat = wc }
    wc.dict_mode = "sentence"
    local kinds = WindowChat.neededKinds(features, define)
    TestRunner:assertEqual(#kinds, 1)
    TestRunner:assertEqual(kinds[1].kind, "nearby_text")
    TestRunner:assertEqual(kinds[1].required, false)
    -- Dictionary Settings on no context, for this book or for all: nothing to ask for
    wc.dict_mode = "none"
    TestRunner:assertEqual(WindowChat.neededKinds(features, define), nil)
    -- the dictionary window's own switch for a re-run wins
    wc.dict_mode = "sentence"
    features._dictionary_context_explicit, features.dictionary_context_mode = true, "none"
    TestRunner:assertEqual(WindowChat.neededKinds(features, define), nil, "Ctx: OFF in the answer's window")
    features._dictionary_context_explicit, features.dictionary_context_mode = nil, nil
    -- one of the reader's own with no place for it in its prompt: a dictionary action all the same (B687)
    TestRunner:assertEqual(WindowChat.neededKinds(features, { id = "mine", prompt = "Roots of {highlighted_text}",
        dictionary_action = true })[1].kind, "nearby_text")
    -- a translation: never
    TestRunner:assertEqual(WindowChat.neededKinds(features, Actions.getById("translate")), nil)
    -- an action that answers about the words: by the chat's mode, through the note
    TestRunner:assertEqual(WindowChat.neededKinds(features, Actions.getById("quick_explain"))[1].kind, "nearby_text")
    wc.mode = "none"
    TestRunner:assertEqual(WindowChat.neededKinds(features, Actions.getById("quick_explain")), nil)
    TestRunner:assertEqual(WindowChat.neededKinds(features, define)[1].kind, "nearby_text", "the dictionary family goes by its own setting, as in the book")
    wc.mode = "auto"
    -- a window whose text was made from none of the reader's data: nothing to ask
    local ref = WindowChat.describe({ kind = "dictionary", text = text }, "lantern", "auto")
    ref.dict_mode = "sentence"
    TestRunner:assertEqual(WindowChat.neededKinds({ _window_chat = ref }, define), nil)

    -- the note of an action: with the window's text only where the action takes it
    local note = WindowChat.requestPrefix(features, "p", nil, nil, Actions.getById("quick_explain"))
    TestRunner:assertTrue(note:find("The text it stands in, for context", 1, true) ~= nil)
    note = WindowChat.requestPrefix(features, "p", nil, nil, { id = "mine", prompt = "Do", use_surrounding_context = false })
    TestRunner:assertTrue(note:find("The text it stands in", 1, true) == nil, "an action set never to take it: the note alone")
    TestRunner:assertTrue(note:find("(Note: The reader selected the text below in a footnote", 1, true) ~= nil)

    -- the dispatch: the dictionary's place is filled from the window, and gated by what the window's text was made from
    local dialogs = read("koassistant/ui/dialogs.lua")
    local a = assert(dialogs:find("if takes_word_context and window_chat\n", 1, true))
    local fill = dialogs:sub(a, a + 420)
    TestRunner:assertTrue(fill:find('message_data.context = require("koassistant.ui.window_chat").dictionaryContext(window_chat,\n'
        .. "                message_data.dictionary_context_mode, config.features.dictionary_context_chars or 100)", 1, true) ~= nil,
        "by the mode the dispatch resolved: the book's own, or the answer window's switch")
    local g = assert(dialogs:find('if window_chat and ((message_data.context and message_data.context ~= "")', 1, true))
    local gate = dialogs:sub(g, g + 1700)
    TestRunner:assertTrue(gate:find("if WC.contextAllowed(window_chat, temp_config.features or {}, effective_provider,", 1, true) ~= nil,
        "for the provider the request goes to, with the run's own allowance")
    TestRunner:assertTrue(gate:find("message_data.context = nil", 1, true) ~= nil, "left out where it may not go")
    TestRunner:assertTrue(gate:find("message_data._window_kinds = wc_kinds", 1, true) ~= nil, "on the chat's record where it went")
    TestRunner:assertTrue(gate:find('elseif (message_data.surrounding_context and message_data.surrounding_context ~= "")', 1, true) ~= nil,
        "the book's own gate stays for everything else")
    TestRunner:assertTrue(g > assert(dialogs:find("local asked = DataAccess.askForDispatch(", 1, true)), "after the question")
    -- the action's own mode reaches the note at the dispatch
    TestRunner:assertTrue(dialogs:find("BookSettings.highlightRunBook(temp_config.features or {}, ui), ui, prompt)", 1, true) ~= nil)
end)

-- A chat's own text going back to the provider that answered it is nothing
-- new to that provider: the rule of a reply in an open chat. Without it every
-- quick action on a word of an answer would ask, in a chat that was given the
-- book's text once.
TestRunner:test("a chat window's text is not asked for again when it goes to the provider that answered the chat", function()
    local Actions = require("koassistant.prompts.actions")
    local text = "The ferry ran until the flood. A lantern still burns on the table, so the night was a long one."
    local function chat(provider)
        local wc = WindowChat.describe({ kind = "chat", text = text, kinds = { "book_text" }, provider = provider }, "lantern", "auto")
        wc.dict_mode = "sentence"
        return { _window_chat = wc }
    end
    local f = chat("anthropic")
    TestRunner:assertTrue(WindowChat.knownTo(f._window_chat, "anthropic"))
    TestRunner:assertFalse(WindowChat.knownTo(f._window_chat, "openai"))
    TestRunner:assertFalse(WindowChat.knownTo(f._window_chat, nil))
    -- the same provider: nothing to ask, for a typed message, a quick action and a dictionary action
    TestRunner:assertEqual(WindowChat.neededKinds(f, nil, "anthropic"), nil)
    TestRunner:assertEqual(WindowChat.neededKinds(f, Actions.getById("quick_explain"), "anthropic"), nil)
    TestRunner:assertEqual(WindowChat.neededKinds(f, Actions.getById("quick_define"), "anthropic"), nil)
    TestRunner:assertEqual(WindowChat.contextState(f._window_chat, {}, "anthropic"), "allow", "and it goes along")
    local note, kinds = WindowChat.requestPrefix(f, "anthropic", nil, nil, Actions.getById("quick_explain"))
    TestRunner:assertTrue(note:find("The text it stands in", 1, true) ~= nil)
    TestRunner:assertEqual(kinds[1], "book_text", "still on the new chat's record: what it carries")
    -- another provider: asked, as a reply that goes elsewhere is
    TestRunner:assertEqual(WindowChat.neededKinds(f, Actions.getById("quick_explain"), "openai")[1].kind, "book_text")
    TestRunner:assertEqual(WindowChat.neededKinds(f, Actions.getById("quick_define"), "openai")[1].kind, "book_text")
    TestRunner:assertEqual(WindowChat.neededKinds(f, nil, nil)[1].kind, "book_text", "a provider not known: asked")
    -- a chat with no provider on record, an X-Ray entry and a saved result: what they were made from decides
    TestRunner:assertEqual(WindowChat.neededKinds(chat(nil), nil, "anthropic")[1].kind, "book_text")
    local entry = { _window_chat = WindowChat.describe({ kind = "xray", text = text, kinds = { "book_text" }, provider = "anthropic" }, "lantern", "auto") }
    TestRunner:assertFalse(WindowChat.knownTo(entry._window_chat, "anthropic"))
    TestRunner:assertEqual(WindowChat.neededKinds(entry, nil, "anthropic")[1].kind, "book_text")
    -- the window says who answered, and both askers hand the provider over
    local viewer = read("koassistant/ui/chatgptviewer.lua")
    TestRunner:assertTrue(viewer:find('window.provider = type(history) == "table" and history.provider or nil', 1, true) ~= nil)
    local da = read("koassistant/ui/data_access.lua")
    TestRunner:assertTrue(da:find('return require("koassistant.ui.window_chat").neededKinds(f, action, provider)', 1, true) ~= nil)
    local dialogs = read("koassistant/ui/dialogs.lua")
    local s0 = assert(dialogs:find("_xray_chat_highlights = configuration.features._xray_chat_highlights,\n                            } or nil, nil, send_rv and send_rv.provider", 1, true),
        "the typed Send's question names the provider it goes to")
    TestRunner:assertTrue(s0 > 0)
end)

TestRunner:test("the context chip: a tap is this chat's pick, a hold the reader's standing choice", function()
    local Recorder = require("ui_recorder")
    local ui = Recorder.install()
    local ok, err = pcall(function()
        local stored = { window_selection_context = nil }
        local pushed = 0
        local plugin = {
            settings = {
                readSetting = function(_s, key) return key == "features" and stored or nil end,
                saveSetting = function(_s, key, value) if key == "features" then stored = value end end,
                flush = function() end,
            },
            updateConfigFromSettings = function() pushed = pushed + 1 end,
        }
        local function chat()
            local features = {}
            features._window_chat = WindowChat.describe({ kind = "footnote", text = FOOTNOTE, kinds = { "nearby_text" } },
                "lantern", WindowChat.defaultMode(features))
            return { provider = "p", features = features }
        end
        local cfg = chat()
        local refreshed = 0
        local o = { plugin = plugin, refresh = function() refreshed = refreshed + 1 end }
        local chip = WindowChat.chip(cfg, o)
        TestRunner:assertTrue(chip.callback ~= chip.hold_callback, "two doors")
        -- a hold: the five standing choices, the one in use marked
        chip.hold_callback()
        local texts = ui:texts()
        TestRunner:assertEqual(table.concat(texts, " | "),
            "\u{25CF} Whole text when short, else the paragraph | \u{25CB} Whole text | \u{25CB} Paragraph | \u{25CB} Sentence | \u{25CB} Nothing | All Settings… | Close")
        ui:tap("\u{25CB} Sentence")
        TestRunner:assertEqual(stored.window_selection_context, "sentence", "the setting itself")
        TestRunner:assertEqual(pushed, 1, "pushed to the running plugin")
        TestRunner:assertEqual(cfg.features._window_chat.mode, "sentence", "a chat with no pick of its own takes it at once")
        -- the window stays, the pick marked; the button says it once the window is closed
        TestRunner:assertEqual(ui:texts()[4], "\u{25CF} Sentence")
        TestRunner:assertEqual(refreshed, 0)
        ui:tap("Close")
        TestRunner:assertEqual(refreshed, 1)
        TestRunner:assertEqual(WindowChat.defaultMode(cfg.features), "sentence")
        -- a tap: this chat alone
        chip.callback()
        ui:tap("\u{25CB} Paragraph")
        TestRunner:assertEqual(cfg.features._window_chat.mode, "paragraph")
        TestRunner:assertEqual(stored.window_selection_context, "sentence", "the setting is untouched by a chat's pick")
        -- and a later change of the standing choice no longer moves a chat the reader picked for
        chip.hold_callback()
        TestRunner:assertEqual(ui:texts()[4], "\u{25CF} Sentence", "the standing choice is marked, not the chat's")
        ui:tap("\u{25CB} Nothing")
        TestRunner:assertEqual(stored.window_selection_context, "none")
        TestRunner:assertEqual(cfg.features._window_chat.mode, "paragraph")
    end)
    ui:restore()
    if not ok then error(err, 0) end
end)

-- B877 (found 2026-12-08 while answering "is that needed for anything else or
-- are we good?"; the maintainer's yes of the same day): Translate with its own
-- context switch on took the text around a selection in the book and nothing
-- in a window. The window's text travels in the note, and a note before the
-- text is one more thing to translate; so for an action that takes no note it
-- goes where the book's text around a selection goes, after the request.
TestRunner:test("a translation with its own context switch on takes the window's text after its request, never in a note (B877)", function()
    local Actions = require("koassistant.prompts.actions")
    local translate = Actions.getById("translate")
    local text = "The toll was first levied in the ninth year. It fell on carts and on cattle alike.\nA second paragraph about the ledger."
    local function run(extra, mode, window)
        local f = { _window_chat = WindowChat.describe(window or { kind = "footnote", text = text, kinds = { "nearby_text" } },
            "carts", mode or "auto") }
        for k, v in pairs(extra or {}) do f[k] = v end
        return f
    end
    -- the switch off, as shipped: nothing, and nothing to ask
    local off = run()
    local got, label = WindowChat.sectionContext(off._window_chat, translate, off, false)
    TestRunner:assertEqual(got, "")
    TestRunner:assertEqual(label, nil)
    TestRunner:assertEqual(WindowChat.neededKinds(off, translate), nil)
    -- the switch on: the window's text as the reader set it for windows, the words marked
    local on = run({ translate_use_context = true })
    got, label = WindowChat.sectionContext(on._window_chat, translate, on, false)
    TestRunner:assertEqual(got, "The toll was first levied in the ninth year. It fell on >>>carts<<< and on cattle alike.\nA second paragraph about the ledger.",
        "a short text goes whole, the default for windows")
    TestRunner:assertEqual(label, "Surrounding context from a footnote or note popup of this work (the highlighted passage is marked with >>> <<<). "
        .. "Use it only to inform your response; respond about the highlighted passage:", "the book's own label, the window in the document's place")
    on = run({ translate_use_context = true }, "sentence")
    TestRunner:assertEqual((WindowChat.sectionContext(on._window_chat, translate, on, false)),
        "It fell on >>>carts<<< and on cattle alike.", "the reader's Sentence for windows")
    on = run({ translate_use_context = true }, "none")
    TestRunner:assertEqual((WindowChat.sectionContext(on._window_chat, translate, on, false)),
        "It fell on >>>carts<<< and on cattle alike.", "its own switch: the sentence at least, as in the book")
    -- a window of no book says so
    on = run({ translate_use_context = true }, "auto", { kind = "chat", text = text })
    got, label = WindowChat.sectionContext(on._window_chat, translate, on, true)
    TestRunner:assertTrue(label:find("Surrounding context from a chat with an AI assistant (the highlighted", 1, true) ~= nil, label)
    -- it is asked for as the note's text is: an optional kind, by what the window's text was made from
    on = run({ translate_use_context = true })
    local kinds, amounts = WindowChat.neededKinds(on, translate)
    TestRunner:assertEqual(kinds and #kinds, 1)
    TestRunner:assertEqual(kinds[1].kind, "nearby_text")
    TestRunner:assertEqual(kinds[1].required, false, "the translation goes on without it")
    TestRunner:assertEqual(amounts.nearby_text, "the text of this footnote")
    local DataAccess = require("koassistant.ui.data_access")
    TestRunner:assertEqual((DataAccess.xrayChatKinds(on, translate))[1].kind, "nearby_text", "the data question's own function hands it on")
    -- a reference entry is nobody's data: it goes, nothing asked
    local ref = run({ translate_use_context = true }, "auto", { kind = "dictionary", word = "toll", text = text })
    TestRunner:assertEqual(WindowChat.neededKinds(ref, translate), nil)
    TestRunner:assertTrue((WindowChat.sectionContext(ref._window_chat, translate, ref, false)) ~= "")
    -- the note of such a run never holds the window's text: not twice, and no note to translate
    local note = WindowChat.requestPrefix(on, "p", "/b/x.epub", nil, translate)
    TestRunner:assertTrue(note:find("The text it stands in", 1, true) == nil, "nothing of the window's text in a note")
    -- an action that takes a note has the text there, and nothing after its request
    local explain = Actions.getById("quick_explain")
    TestRunner:assertEqual((WindowChat.sectionContext(on._window_chat, explain, on, false)), "")
    -- the dictionary family: its own place for context, neither note nor section
    TestRunner:assertEqual((WindowChat.sectionContext(on._window_chat, Actions.getById("quick_define"), on, false)), "")
    -- a reader's own action shown as a translation, which follows the setting in the book: the same way
    local mine = { id = "config_1", translate_view = true, prompt = "Render {highlighted_text} in plain words." }
    local plain = run()
    TestRunner:assertTrue((WindowChat.sectionContext(plain._window_chat, mine, plain, false)):find(">>>carts<<<", 1, true) ~= nil)
    plain = run(nil, "none")
    TestRunner:assertEqual((WindowChat.sectionContext(plain._window_chat, mine, plain, false)), "", "Nothing is nothing for an action that follows the setting")
    -- a chat about everything a window shows (the lookup window's Chat button): the text
    -- IS what is translated, there is nothing around it
    local whole = { _window_chat = WindowChat.describe({ kind = "dictionary", word = "toll", text = text, whole = true }, text, "auto"),
        translate_use_context = true }
    TestRunner:assertEqual((WindowChat.sectionContext(whole._window_chat, translate, whole, false)), "")
    TestRunner:assertEqual(WindowChat.neededKinds(whole, translate), nil)

    -- the dispatch: the section is filled from the window for a run with no note, never for a
    -- machine translation, and judged by what the window's text was made from
    local dialogs = read("koassistant/ui/dialogs.lua")
    local a = assert(dialogs:find("elseif window_chat and not xray_prefix then\n", 1, true), "the window's branch of the context block")
    local b = assert(dialogs:find("elseif sc_mode and not xray_prefix then", a, true), "before the book's own")
    local fill = dialogs:sub(a, b)
    TestRunner:assertTrue(fill:find("if not machine_run then", 1, true) ~= nil, "Google is given the selection alone")
    TestRunner:assertTrue(fill:find('require("koassistant.ui.window_chat").sectionContext(\n'
        .. "                    window_chat, prompt, config.features, per_book_file == nil)", 1, true) ~= nil, "the action's own rule")
    TestRunner:assertTrue(fill:find("message_data.surrounding_context = wc_text", 1, true) ~= nil
        and fill:find("message_data.surrounding_context_label = wc_label", 1, true) ~= nil, "the text and its label")
    local g = assert(dialogs:find('if window_chat and ((message_data.context and message_data.context ~= "")\n'
        .. "            or message_data.surrounding_context_label ~= nil) then", 1, true), "the gate knows the section by its label")
    local gate = dialogs:sub(g, g + 1700)
    TestRunner:assertTrue(gate:find("message_data.surrounding_context = nil\n                message_data.surrounding_context_label = nil", 1, true) ~= nil,
        "left out where it may not go")
    -- the request's builder takes the label, in both of its builders
    local builder = read("koassistant/request/message_builder.lua")
    local _n, uses = builder:gsub("local sc_label = data%.surrounding_context_label\n", "")
    TestRunner:assertEqual(uses, 2, "both places that build the section read the run's own label first")
    local MessageBuilder = require("koassistant.request.message_builder")
    local built = MessageBuilder.build({
        prompt = { prompt = "Translate this to French: {highlighted_text}" },
        context = "highlight",
        data = { highlighted_text = "carts", surrounding_context = "It fell on >>>carts<<< and on cattle alike.",
            surrounding_context_label = label },
    })
    TestRunner:assertTrue(type(built) == "string" and built:find("Translate this to French: carts", 1, true) ~= nil, tostring(built))
    local at_label = built:find("Surrounding context from a chat with an AI assistant", 1, true)
    TestRunner:assertTrue(at_label ~= nil and at_label > built:find("Translate this to French", 1, true), "the section stands after the request")
    TestRunner:assertTrue(built:find("Surrounding context from the document", 1, true) == nil, "under the window's label, not the document's")
end)

TestRunner:test("the window's text goes along only where it may; the note always does", function()
    local entry = "A stone house on the east road. Travellers pay their toll there."
    local function features(window, extra)
        local f = { _window_chat = WindowChat.describe(window, "stone house") }
        for k, v in pairs(extra or {}) do f[k] = v end
        return f
    end
    local xray = { kind = "xray", text = entry, entry = { name = "The Toll House", category = "World" }, kinds = { "book_text" } }
    -- the book's text on Ask (the default): the note alone
    local prefix, sent = WindowChat.requestPrefix(features(xray), "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find('the X-Ray entry for "The Toll House"', 1, true) ~= nil)
    TestRunner:assertTrue(prefix:find("Travellers pay their toll", 1, true) == nil, "the entry's text stays out")
    TestRunner:assertEqual(#sent, 0)
    TestRunner:assertFalse((WindowChat.contextAllowed(features(xray)._window_chat, {}, "anthropic", "/b/x.epub", nil)))
    -- on Ask it is asked for at the Send, optional, in the entry's own words
    local fx = features(xray)
    TestRunner:assertEqual((WindowChat.contextState(fx._window_chat, fx, "anthropic", "/b/x.epub", nil)), "ask")
    local kinds, amounts = WindowChat.neededKinds(fx)
    TestRunner:assertEqual(#kinds, 1)
    TestRunner:assertEqual(kinds[1].kind, "book_text")
    TestRunner:assertEqual(kinds[1].required, false, "the Send goes on without it")
    TestRunner:assertEqual(amounts.book_text, "this X-Ray entry, built from the book's text")
    -- an action that answers about the words takes it; a translation takes none (its own
    -- context switch is off as shipped), nor does an action set never to take the text around a selection
    TestRunner:assertEqual(#(WindowChat.neededKinds(fx, { id = "explain" })), 1)
    TestRunner:assertEqual(WindowChat.neededKinds(fx, { id = "translate", translate_view = true }), nil)
    TestRunner:assertEqual(WindowChat.neededKinds(fx, { id = "mine", compact_view = true, use_surrounding_context = false }), nil)
    -- a run that takes nothing of the window's text along (a quick row, the chip on Nothing) asks nothing
    local fq = features(xray)
    fq._window_chat.mode = "none"
    TestRunner:assertEqual(WindowChat.neededKinds(fq), nil)
    -- the data question's own function hands them on, for the typed Send and for an action
    local DataAccess = require("koassistant.ui.data_access")
    local dk = DataAccess.xrayChatKinds(fx)
    TestRunner:assertEqual(dk and dk[1].kind, "book_text")
    TestRunner:assertEqual(DataAccess.xrayChatKinds(fx, { id = "translate", translate_view = true }), nil)
    -- "Continue without" (the kind declined for this chat): out, and the chip says off
    local declined = features(xray, { _data_once = { book = "/b/x.epub", kinds = { book_text = false } } })
    prefix = WindowChat.requestPrefix(declined, "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find("Travellers pay their toll", 1, true) == nil)
    TestRunner:assertEqual((WindowChat.contextState(declined._window_chat, declined, "anthropic", "/b/x.epub", nil)), "never")
    -- allowed for all books: it goes along, and the kinds are named for the chat's record
    prefix, sent = WindowChat.requestPrefix(features(xray, { enable_book_text_extraction = true }), "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find("A >>>stone house<<< on the east road. Travellers pay their toll there.", 1, true) ~= nil, prefix)
    TestRunner:assertEqual(table.concat(sent, ","), "book_text")
    -- an allowance given in this chat (the Send's question) counts
    prefix, sent = WindowChat.requestPrefix(features(xray, { _data_once = { book = "/b/x.epub", kinds = { book_text = true } } }),
        "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find("Travellers pay their toll", 1, true) ~= nil, "Allow once in this chat")
    -- Never: out, whatever was picked
    prefix = WindowChat.requestPrefix(features(xray, { enable_book_text_extraction = "never" }), "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find("Travellers pay their toll", 1, true) == nil)
    -- a dictionary entry is nobody's data: always
    local dict = { kind = "dictionary", word = "lantern", text = "a lamp with a case around its light" }
    local f = features(dict)
    f._window_chat.sel = "lamp"
    prefix, sent = WindowChat.requestPrefix(f, "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find("a >>>lamp<<< with a case around its light", 1, true) ~= nil)
    TestRunner:assertEqual(#sent, 0, "nothing of the reader's went along")
    TestRunner:assertEqual(WindowChat.neededKinds(f), nil, "and nothing to ask")
    TestRunner:assertEqual((WindowChat.contextState(f._window_chat, f, "anthropic", "/b/x.epub", nil)), "allow")
    -- a footnote is the text around what you tap: allowed unless the reader says otherwise
    local foot = { kind = "footnote", text = FOOTNOTE, kinds = { "nearby_text" } }
    local ff = features(foot)
    ff._window_chat.sel = "night was a long"
    prefix, sent = WindowChat.requestPrefix(ff, "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find(">>>night was a long<<<", 1, true) ~= nil)
    TestRunner:assertEqual(table.concat(sent, ","), "nearby_text")
    ff.nearby_text_sharing = "never"
    prefix = WindowChat.requestPrefix(ff, "anthropic", "/b/x.epub", nil)
    TestRunner:assertTrue(prefix:find(">>>night was a long<<<", 1, true) == nil)
    -- the chip's pick of nothing
    ff.nearby_text_sharing = nil
    ff._window_chat.mode = "none"
    prefix, sent = WindowChat.requestPrefix(ff, "anthropic", "/b/x.epub", nil)
    TestRunner:assertEqual(prefix, "(Note: The reader selected the text below in a footnote or note popup of this work. "
        .. WindowChat.NOTE_RULE .. ")")
    TestRunner:assertEqual(#sent, 0)
    -- no window: nothing
    TestRunner:assertEqual(WindowChat.requestPrefix({}, "anthropic", nil, nil), nil)
end)

TestRunner:test("the wiring: the request, the input window's Send, its chip and its title read the window's description", function()
    local dialogs = read("koassistant/ui/dialogs.lua")
    -- the request's mark and its body label
    TestRunner:assertTrue(dialogs:find('selection_label = (xray_prefix and not window_chat) and "From the X-Ray entry:" or nil,', 1, true) ~= nil)
    -- the Send recomputes the note for the provider it goes to, and records the kinds
    local s = assert(dialogs:find("local send_prefix = xray_context_prefix", 1, true))
    local near = dialogs:sub(s, s + 1400)
    TestRunner:assertTrue(near:find('require("koassistant.ui.window_chat").requestPrefix(', 1, true) ~= nil)
    TestRunner:assertTrue(near:find("configuration.features._xray_chat_kinds = wc_kinds", 1, true) ~= nil)
    TestRunner:assertTrue(near:find("table.insert(parts, send_prefix)", 1, true) ~= nil)
    -- an action run from the input window: the note for an action that
    -- takes one; how much of the window's text goes with it is settled at
    -- the dispatch, after its question, for the provider the request goes to
    TestRunner:assertTrue(dialogs:find("configuration.features._xray_context_prefix = WC.takesNote(action)\n"
        .. "                            and WC.prefix(configuration.features._window_chat, nil, document_path == nil) or nil", 1, true) ~= nil)
    local w = assert(dialogs:find("if window_chat and xray_prefix then", 1, true))
    local at_dispatch = dialogs:sub(w, w + 600)
    TestRunner:assertTrue(at_dispatch:find('require("koassistant.ui.window_chat").requestPrefix(', 1, true) ~= nil)
    TestRunner:assertTrue(at_dispatch:find("temp_config.features or {}, effective_provider,", 1, true) ~= nil, "the run's own features: its allowance")
    TestRunner:assertTrue(at_dispatch:find("message_data.request_prefix = wc_prefix", 1, true) ~= nil)
    TestRunner:assertTrue(at_dispatch:find("message_data._window_kinds = wc_kinds", 1, true) ~= nil, "on the chat's record")
    local funnel = assert(dialogs:find("local asked = DataAccess.askForDispatch(", 1, true))
    TestRunner:assertTrue(w > funnel, "after the question")
    -- the chat's record reads them
    local DataAccess = require("koassistant.ui.data_access")
    TestRunner:assertEqual(table.concat(DataAccess.carriedKinds({ _window_kinds = { "nearby_text" } }), ","), "nearby_text")
    TestRunner:assertEqual(DataAccess.carriedKinds({ _window_kinds = {} }), nil)
    -- the typed Send's one question hands the window's description over, and the funnel names the action
    TestRunner:assertTrue(dialogs:find("_window_chat = configuration.features._window_chat,", 1, true) ~= nil)
    TestRunner:assertTrue(read("koassistant/ui/data_access.lua"):find("local entry_kinds, entry_amounts = DataAccess.xrayChatKinds(cf, action, provider)", 1, true) ~= nil)
    -- the chip, before the book's own scope chip is ruled out
    local c = assert(dialogs:find('return require("koassistant.ui.window_chat").chip(configuration, {', 1, true))
    local gate = assert(dialogs:find("if not (chips_book_or_highlight and has_open_book) then return nil end", c, true))
    TestRunner:assertTrue(gate > c, "whatever book is open or none")
    -- the title; the selected words are NOT shown above the box (no input
    -- window of a highlight action shows its selection: the maintainer, 2026-12-05)
    TestRunner:assertTrue(dialogs:find('require("koassistant.ui.window_chat").dialogTitle(configuration.features._window_chat)', 1, true) ~= nil)
    TestRunner:assertEqual(WindowChat.selectionLine, nil)
    local d0 = assert(dialogs:find("input_dialog = InputDialog:new{\n        title = dialog_title,", 1, true))
    TestRunner:assertTrue(dialogs:sub(d0, d0 + 400):find("description", 1, true) == nil, "the input window has no line above its box")
    -- a window of no book: its chats are its store's, from both sends of the input window
    local _a, stores = dialogs:gsub("document_path or %(configuration%.features%._xray_entry_book == false", "")
    TestRunner:assertEqual(stores, 2, "the typed Send and an action's run")
    -- the note has a block to stand in when no book is named and the prompt quotes the selection itself
    local mb = read("koassistant/request/message_builder.lua")
    TestRunner:assertTrue(mb:find("local has_context = data.book_title or data.request_prefix", 1, true) ~= nil)
    -- where a chat was started when that is not over its own book
    TestRunner:assertTrue(dialogs:find('launch_context = require("koassistant.ui.window_chat").launchContext(document_path)', 1, true) ~= nil)
    -- (an action's run reads it as it starts: another book may be open when its answer arrives)
    TestRunner:assertTrue(dialogs:find('local launched_from = require("koassistant.ui.window_chat").launchContext(document_path)', 1, true) ~= nil)
end)

-- The kind says what the CONTENT is where the one who shows it knows: the
-- X-Ray card in KOReader's footnote panel is an X-Ray entry, not a footnote
-- (the maintainer, 2026-12-05: "the dynamic footnote like the truncated x ray
-- entry, it doesnt actually go to x ray chat (the type of content) or get the
-- full content, but rather footnote and the truncated part, including 'tap
-- for the full entry'").
TestRunner:test("the X-Ray card says what it shows: an X-Ray entry, its whole text for an entry of this book", function()
    local XrayCard = require("koassistant.xray.xray_card")
    local item = { name = "The Toll House", description = "A stone house on the east road. Travellers pay their toll there.",
        significance = "Where the ledger was kept." }
    local function hit(source, extra)
        local h = { source = source, name = "The Toll House", category_key = "locations", category_label = "World", item = item }
        for k, v in pairs(extra or {}) do h[k] = v end
        return h
    end
    local live = hit("live", { built_from = { "book_text", "highlights" } })
    local c = XrayCard._cardContent(live, {})
    TestRunner:assertEqual(c.body, "A stone house on the east road.", "the card shows the first sentence")
    local w = XrayCard._windowFor(live, c)
    TestRunner:assertEqual(w.kind, "xray")
    TestRunner:assertEqual(w.entry.name, "The Toll House")
    TestRunner:assertEqual(w.entry.category, "World")
    TestRunner:assertTrue(w.text:find("Travellers pay their toll there.", 1, true) ~= nil, "the WHOLE entry, not the card's sentence")
    TestRunner:assertTrue(w.text:find("Where the ledger was kept.", 1, true) ~= nil)
    TestRunner:assertTrue(w.text:find("Tap for the entry's page", 1, true) == nil, "none of the card's own hint")
    TestRunner:assertEqual(table.concat(w.kinds, ","), "book_text,highlights", "what its X-Ray was built from")
    -- so a chat about words selected on the card is an X-Ray chat, with the entry to pick as context
    local wc = WindowChat.describe(w, "stone house")
    TestRunner:assertEqual(WindowChat.launchedFrom(wc), "xray_chat")
    TestRunner:assertEqual(WindowChat.dialogTitle(wc), "KOAssistant: X-Ray Chat")
    TestRunner:assertTrue(WindowChat.contextText(wc):find("A >>>stone house<<< on the east road. Travellers pay their toll there.", 1, true) ~= nil)
    TestRunner:assertFalse((WindowChat.contextAllowed(wc, {}, "anthropic", "/b/x.epub", nil)), "the book's text on Ask: out until picked")
    -- a section's entry the same; stamps unknown: the book's text at least
    w = XrayCard._windowFor(hit("section"), c)
    TestRunner:assertEqual(table.concat(w.kinds, ","), "book_text")
    -- a carried entry and an earlier book's: an X-Ray entry, no text of another book's X-Ray
    for _i, source in ipairs({ "carried", "predecessor" }) do
        w = XrayCard._windowFor(hit(source, { source_title = "Vol 1" }), XrayCard._cardContent(hit(source, { source_title = "Vol 1" }), {}))
        TestRunner:assertEqual(w.kind, "xray")
        TestRunner:assertEqual(w.text, nil, source .. ": the note alone")
        TestRunner:assertEqual(w.entry.elsewhere, true)
    end
    -- an upcoming entry: the name the card shows (the entry's own may be the reveal), no text
    local ahead = hit("ahead", { query = "the House", ahead_progress = 0.5 })
    w = XrayCard._windowFor(ahead, XrayCard._cardContent(ahead, {}))
    TestRunner:assertEqual(w.entry.name, "the House", "the tapped word, as the card's own name line")
    TestRunner:assertEqual(w.text, nil, "the full entry stays behind its confirm")
    TestRunner:assertEqual(w.entry.elsewhere, nil)
    -- the hand-off: the panel carries it, and the footnote popup's wrapper hands it to the menu
    local card = read("koassistant/xray/xray_card.lua")
    TestRunner:assertTrue(card:find("_koassistant_window = windowFor(hit, c),", 1, true) ~= nil)
    local main = read("main.lua")
    TestRunner:assertTrue(main:find('if type(popup._koassistant_window) == "table" then return popup._koassistant_window end\n      return {\n        kind = "footnote",', 1, true) ~= nil)
    TestRunner:assertTrue(main:find("        window = footnoteWindow(),\n", 1, true) ~= nil, "the menu gets it")
    TestRunner:assertTrue(main:find("ChatGPTViewer.windowAt(footnoteWindow(), textWidget(), text))", 1, true) ~= nil,
        "and so does a held word's lookup (B857)")
    -- KOReader's lookup window names its source (one description for the
    -- selection menu and for the window's own Chat button)
    local DictButtons = require("koassistant.ui.dict_buttons")
    local lookup = { word = "lantern", dict_index = 1, results = { { dict = "Harbour Glossary", word = "lantern",
        definition = "<p>A lamp with a case.</p><p>Carried by hand.</p>", is_html = true } } }
    local wd = DictButtons.windowOf(lookup, WindowChat.htmlText)
    TestRunner:assertEqual(wd.kind, "dictionary")
    TestRunner:assertEqual(wd.word, "lantern")
    TestRunner:assertEqual(wd.title, "Harbour Glossary")
    TestRunner:assertEqual(wd.text(), "A lamp with a case.\nCarried by hand.", "an HTML entry as its lines")
    lookup.is_wiki = true
    wd = DictButtons.windowOf(lookup, WindowChat.htmlText)
    TestRunner:assertEqual(wd.kind, "wikipedia")
    TestRunner:assertEqual(wd.title, nil, "a Wikipedia article is named by its word")
end)

-- A chat about the WHOLE of what KOReader's lookup window shows (B842; the
-- maintainer, 2026-12-05: "what about a chat about this for the whole entry
-- ... we have no way to chat about the whole entry as it shows", and of a
-- button for it: "yes, probably. Chat maybe? I think on by default").
TestRunner:test("the lookup window's Chat button: a member of the list Dictionary Window Buttons, about the whole entry", function()
    local Actions = require("koassistant.prompts.actions")
    local chat = Actions.getById("lookup_chat")
    TestRunner:assertTrue(chat ~= nil, "the member")
    TestRunner:assertEqual(chat.text, "Chat")
    TestRunner:assertEqual(chat.local_handler, "lookup_chat")
    TestRunner:assertTrue(chat.menu_button == true and chat.popup_only == true, "a button, of the dictionary popup alone")
    TestRunner:assertTrue(type(chat.in_dictionary_popup) == "number", "there by default")
    TestRunner:assertEqual(chat.in_highlight_menu, nil)
    -- last of the popup's default members
    local last = 0
    for _name, a in pairs(Actions.highlight) do
        if a.in_dictionary_popup and a.id ~= "lookup_chat" then last = math.max(last, a.in_dictionary_popup) end
    end
    TestRunner:assertTrue(chat.in_dictionary_popup > last, "after the actions")
    -- no row of a selection's menu, and no request by itself
    local ActionService = require("koassistant.prompts.action_service")
    TestRunner:assertFalse(ActionService.fitsSelectionMenu(chat))
    TestRunner:assertFalse(WindowChat.takesNote(chat))
    -- the highlight menu's manager does not list it; an add by hand goes last, the model button first
    local service = read("koassistant/prompts/action_service.lua")
    TestRunner:assertTrue(service:find("if not action.popup_only then\n            table.insert(result, {\n                action = action,\n                in_menu = ", 1, true) ~= nil)
    TestRunner:assertTrue(service:find("if action and action.goes_first then", 1, true) ~= nil)
    TestRunner:assertEqual(chat.goes_first, nil)
    TestRunner:assertTrue(Actions.getById("model_switch").goes_first == true)
    -- where it shows: KOReader's dictionary AND Wikipedia window, when something is shown
    local DictButtons = require("koassistant.ui.dict_buttons")
    local shown = { word = "lantern", dict_index = 1, results = { { dict = "D", word = "lantern", definition = "a lamp" } } }
    TestRunner:assertTrue(DictButtons.shouldShow(shown, chat, true))
    shown.is_wiki = true
    TestRunner:assertTrue(DictButtons.shouldShow(shown, chat, false), "a Wikipedia article too")
    TestRunner:assertFalse(DictButtons.shouldShow(shown, { id = "quick_define" }, true), "the actions stay off Wikipedia")
    TestRunner:assertFalse(DictButtons.shouldShow({ word = "x", results = { { no_result = true } } }, chat, true), "nothing shown: no button")
    -- what the chat says: everything shown, nothing selected; no context chip (there is nothing more to take along)
    local wc = WindowChat.describe({ kind = "dictionary", word = "verse 12", title = "A Commentary", text = "All of the entry.", whole = true }, "All of the entry.")
    local note = WindowChat.prefix(wc)
    TestRunner:assertTrue(note:find('^%(Note: The text below is everything shown in a lookup popup: the entry for "verse 12" in "A Commentary"%.') ~= nil, note)
    TestRunner:assertTrue(note:find("The reader selected", 1, true) == nil)
    TestRunner:assertEqual(WindowChat.contextText(wc), "", "the selection is the whole text")
    TestRunner:assertEqual(WindowChat.chip({ features = { _window_chat = wc } }, {}), nil)
    TestRunner:assertEqual(WindowChat.launchedFrom(wc), "window:dictionary")
    local wiki = WindowChat.describe({ kind = "wikipedia", word = "Lantern", text = "An article.", whole = true }, "An article.")
    TestRunner:assertTrue(WindowChat.prefix(wiki):find('everything shown in the Wikipedia article "Lantern"', 1, true) ~= nil)
    -- the wiring: both button builders, one opener
    local main = read("main.lua")
    TestRunner:assertTrue(main:find('elseif act.local_handler == "lookup_chat" then\n      -- The chat button (B842): the input window on the entry shown\n      spec.callback = function(popup) self_ref:chatAboutLookup(popup) end', 1, true) ~= nil)
    TestRunner:assertTrue(main:find('callback = function() self_ref:chatAboutLookup(dict_popup) end,', 1, true) ~= nil, "the older KOReader's hook")
    local o = assert(main:find("function AskGPT:chatAboutLookup(popup)", 1, true))
    local opener = main:sub(o, o + 1400)
    TestRunner:assertTrue(opener:find("local window = DictButtons.windowOf(popup, WindowChat.htmlText)", 1, true) ~= nil)
    TestRunner:assertTrue(opener:find("window.text, window.whole = text, true", 1, true) ~= nil)
    TestRunner:assertTrue(opener:find("document_path = popup._koassistant_lookup_book or ChatGPTViewer.ownerUnder(popup) or open_path,", 1, true) ~= nil,
        "the window's owner, as for words selected in it")
    TestRunner:assertTrue(opener:find("WindowChat.start(text, {", 1, true) ~= nil)
end)

TestRunner:test("where a chat was started, when that is not over its own book", function()
    local RU_NAME = "apps/reader/readerui"
    local saved = package.loaded[RU_NAME]
    package.loaded[RU_NAME] = { instance = { document = { file = "/b/open.epub" },
        doc_props = { display_title = "The Open Book", authors = "A. Writer\nB. Writer" } } }
    TestRunner:assertEqual(WindowChat.launchContext("/b/open.epub"), nil, "over its own book: nothing to say")
    local other = WindowChat.launchContext("/b/other.epub")
    TestRunner:assertEqual(other.title, "The Open Book")
    TestRunner:assertEqual(other.author, "A. Writer, B. Writer")
    TestRunner:assertEqual(other.file, "/b/open.epub")
    TestRunner:assertEqual(WindowChat.launchContext(nil).file, "/b/open.epub", "a chat of no book started beside a book, as a general chat's record")
    package.loaded[RU_NAME] = { instance = nil }
    TestRunner:assertEqual(WindowChat.launchContext("/b/other.epub").place, "file_browser", "no book open")
    TestRunner:assertEqual(WindowChat.launchContext(nil), nil, "no book anywhere: nothing")
    package.loaded[RU_NAME] = saved
end)

return TestRunner:summary()
