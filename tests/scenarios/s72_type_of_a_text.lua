--[[
What a text is, its Type, picked by a reader's taps, and what follows from it (B973).

One choice in place of three switches that did not know each other. What the model is told is read
from the requests as they would go out, what a reader sees from the screens:

  1. Nothing picked: the row says Automatic, a request names the title alone and carries the
     reminder about spoilers.
  2. A listed Type, in the book's settings: the row and the request say it; there is nothing in a
     manual to spoil, so the reminder is gone and the spoiler row says why.
  3. A word of the reader's own: told as it was typed, with the reminder; it stays in the list.
  4. From a long press on the Domain button of a chat, a tap on which has the domains alone:
     Paper, handled as research (the button's sign, the note in the system text, a paper's own
     words for About).
  5. That word in another book: listed there, taken out by a long press; the book that has it
     keeps it.
  6. A group's Type, and 7. a folder's, for books that hold none; the nearest place decides.
  8. What a text's own file says, where nobody picked a Type. A PDF with a DOI on its first page is
     a paper before anything was asked about it: told so, handled as research and unprotected, until
     protection is turned on for it; its X-Ray is no paper's until that is picked. Then the other
     signs, each in a book of its own: the heading "Abstract" (first met by a run on a highlight),
     arXiv's number, a page saved from the web by its number or its file's name, an ISBN, a series;
     and a long text with a DOI, a novel for all we know, which keeps its protection. An action on
     a passage tells the AI the DOI too, as its prompt says it does (B1116).
  9. All texts: the row in the settings menu; a book with a Type of its own keeps it.
 10. Research Mode as it was set before there was a Type: it reads Paper until a Type is picked.
 11. The Domain is a setting of its own: a book's and a group's settings and the settings menu
     have the domains alone, on the tab of the place (a chat's button: 4; the tile: s85_tiles).
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local UIManager = S.UIManager
S.shippedSettings()
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic }, enable_streaming = false,
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false })
local BookGroups = require("koassistant.books.book_groups")
local BookSettings = require("koassistant.books.book_settings")
local BookToolRunner = require("koassistant.tools.book_tool_runner")
require("ui/network/manager").runWhenConnected = function(_self, fn) fn() end

-- ── The books ───────────────────────────────────────────────────────────────
local function made(dir, name, title, more, parts)
    local files = {}
    for n = 1, parts or 12 do
        files[n] = "<h1>Part " .. n .. "</h1><p>" .. ("The keeper trims the wick and writes the hour down. "):rep(30) .. "</p>"
    end
    for n, html in pairs(more and more.files or {}) do files[n] = html end
    return S.makeEpub(S.BOOKS .. "/" .. dir, name, title, files, nil, more)
end
local lamp = made("Shelf", "keeping_a_lamp", "Keeping a Lamp")
local tolls = made("Shelf", "on_tolls", "On Tolls")
local quay = made("Quay", "quay_rules", "Quay Rules")
local older = made("Shelf", "night_boats", "Night Boats")
local function printed(name, title, count, first)
    local pages = {}
    for n = 1, count do
        pages[n] = { "This is page " .. n .. " of the study of ferry tolls. Sheet " .. PagedBooks.inLetters(n) .. ".",
            "The keeper wrote the toll down before boat " .. PagedBooks.inLetters(n) .. " was made fast." }
    end
    table.insert(pages[1], first)
    return PagedBooks.pdf(S.BOOKS .. "/" .. name .. ".pdf", { title = title, pages = pages })
end
local pdf = printed("ferry_tolls", "Ferry Tolls", 12, "https://doi.org/10.5555/ferry.2026.114")

-- ── What goes out ───────────────────────────────────────────────────────────
local sent = {}
local queryWith = BookToolRunner.queryWith
BookToolRunner.queryWith = function(_query, messages, config, done, plugin, ui)
    return queryWith(function(wire, cfg, on_done)
        local all = {}
        for _i, m in ipairs(wire) do all[#all + 1] = tostring(m.content) end
        sent[#sent + 1] = { text = table.concat(all, "\n"), last = all[#all], system = cfg.system and cfg.system.text or "" }
        on_done(true, "An answer.")
        return "An answer."
    end, messages, config, done, plugin, ui)
end
local function box()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then return w end
    end
end
local function chat()
    S.closeAll()
    S.plugin:onKOAssistantBookChat()
    S.settle()
end
local NOTHING = { text = "", last = "", system = "" }
-- a typed question about the open book, as it goes out
local function ask()
    chat()
    sent = {}
    box():setInputText("What is it about?")
    S.tap("Send", box())
    S.settle()
    S.closeAll()
    return sent[1] or NOTHING
end
-- the line that names the work, up to the title
local function named(r, title)
    return r.text:match('([^\n"]*"' .. title .. '")') or "(no title: " .. r.text:sub(1, 80) .. ")"
end
local function has(text, what) return text:find(what, 1, true) ~= nil end
-- What a request is told about spoilers: the reminder, the line that there is nothing to spoil, or neither
local function spoilers(r)
    if has(r.text, "IMPORTANT: Do not reveal") then return "protected" end
    if has(r.text, "There is nothing in it to spoil: answer about all of it.") then return "nothing to spoil" end
    return "silent: " .. r.last:sub(1, 60)
end
local function research(r) return has(r.system, "This is an academic/research paper.") end

-- ── What a reader sees ──────────────────────────────────────────────────────
local function title(w)
    w = w or S.top()
    return type(w.title) == "string" and w.title or ""
end
local function settings(path)
    S.closeAll()
    BookSettings.show({ plugin = S.plugin, ui = S.ui, document_path = path })
    S.settle()
end
local function rowOf(pattern)
    for _i, t in ipairs(S.texts()) do if t:find(pattern) then return t end end
    return "(no row " .. pattern .. ": " .. table.concat(S.texts(), " | ") .. ")"
end
local function typeRow() return rowOf("^Type: ") end
local function page(n)
    S.ui:handleEvent(require("ui/event"):new("GotoPage", n))
    S.settle()
    S.closeAll()
end

-- ── 1. Nothing picked ───────────────────────────────────────────────────────
S.open(lamp)
page(5)
settings()
S.check(typeRow() == "Type: Automatic", "1: a book nobody said anything about: " .. typeRow())
local went = ask()
S.check(named(went, "Keeping a Lamp") == 'Title: "Keeping a Lamp"', "1: a request names the title alone: " .. named(went, "Keeping a Lamp"))
S.check(spoilers(went) == "protected" and not research(went), "1: with the reminder, and no word of research")

-- ── 2. A listed Type ────────────────────────────────────────────────────────
settings()
S.tap("Type: Automatic")
S.check(title():find("^Type\nThe AI is told the title alone"), "2: the picker says what Automatic does: " .. title():gsub("\n", " / "))
S.shot("picker")
S.tap("○ Manual")
S.check(typeRow() == "Type: Manual", "2: one tap, and the row says it: " .. typeRow())
S.check(rowOf("^Spoiler protection") == "Spoiler protection: Follow global (On) (off: Type is Manual)",
    "2: the spoiler row keeps what is set, and says why it is off: " .. rowOf("^Spoiler protection"))
S.shot("book_settings_manual")
S.tap("Type: Manual")
S.check(S.find("● Manual") ~= nil and has(title(), "The AI is told that it is a manual.") and has(title(), "Spoiler protection is off."),
    "2: opened again: " .. title():gsub("\n", " / "))
went = ask()
S.check(named(went, "Keeping a Lamp") == 'Manual: "Keeping a Lamp"', "2: the request says it: " .. named(went, "Keeping a Lamp"))
S.check(spoilers(went) == "nothing to spoil" and not research(went), "2: there is nothing in it to spoil: " .. spoilers(went))

-- ── 3. A word of the reader's own ───────────────────────────────────────────
settings()
S.tap("Type: Manual")
S.tap("Your own word…")
S.shot("own_word")
box():setInputText("Sermon")
S.tap("Save", box())
S.check(typeRow() == "Type: Sermon", "3: a typed word: " .. typeRow())
S.check(rowOf("^Spoiler protection") == "Spoiler protection: Follow global (On)", "3: protection is back: " .. rowOf("^Spoiler protection"))
went = ask()
S.check(named(went, "Keeping a Lamp") == 'Sermon: "Keeping a Lamp"' and spoilers(went) == "protected",
    "3: told as typed, with the reminder: " .. named(went, "Keeping a Lamp") .. ", " .. spoilers(went))

-- ── 4. From a chat ──────────────────────────────────────────────────────────
chat()
S.tap("Domain", box())
S.check(title() == "Domain" and S.find("Type: ") == nil and S.find("Background: ") == nil,
    "4: a tap on the Domain button has the domains alone: " .. table.concat(S.texts(), " | "))
S.shot("chat_domain")
S.tap("Close", S.top())
S.hold("Domain", box())
S.check(S.find("Type: Sermon ▾") ~= nil, "4: a long press has the Type: " .. table.concat(S.texts(), " | "))
S.shot("chat_domain_held")
S.tap("Type: Sermon ▾")
S.tap("○ Paper")
S.check(S.find("Type: Paper ▾") ~= nil, "4: a pick leads back to it")
S.tap("Close", S.top())
S.check(S.find("(research) Domain") ~= nil, "4: the button says that a paper is handled as research: " .. table.concat(S.texts(box()), " | "))
S.check(S.find("\u{F132} OFF") ~= nil, "4: and the Spoiler button of the same window follows: " .. table.concat(S.texts(box()), " | "))
S.shot("chat_paper")
sent = {}
box():setInputText("What is it about?")
S.tap("Send", box())
S.settle()
went = sent[1] or NOTHING
S.check(named(went, "Keeping a Lamp") == 'Paper: "Keeping a Lamp"' and research(went) and spoilers(went) == "nothing to spoil",
    "4: sent from there: a paper, as research, with nothing to spoil: " .. named(went, "Keeping a Lamp") .. ", " .. spoilers(went))
chat()
sent = {}
S.tap({ "^About" }, box())
S.settle()
went = sent[1] or NOTHING
S.check(has(went.text, "Provide a comprehensive overview of this research"), "4: About in a paper's own words: " .. went.text:sub(1, 120))
S.closeAll()

-- ── 5. The word in another book ─────────────────────────────────────────────
settings()
S.tap("Type: Paper")
S.tap("○ Sermon")
S.open(tolls)
page(5)
settings()
S.tap("Type: Automatic")
S.check(S.find("○ Sermon") ~= nil, "5: the word waits in another book's list")
S.hold("○ Sermon")
S.tap("Take out")
S.check(S.find("○ Sermon") == nil and has(title(), "Type\n"), "5: a long press took it out, and the list is back")
S.closeAll()
S.open(lamp)
settings()
S.check(typeRow() == "Type: Sermon", "5: the book that has it keeps it: " .. typeRow())
S.tap("Type: Sermon")
S.check(S.find("● Sermon") ~= nil, "5: and its list shows it")
S.closeAll()

-- ── 6. A group's Type ───────────────────────────────────────────────────────
local group = W.group("The Crossing", "project", { lamp, tolls })
local function groupPage()
    S.closeAll()
    require("koassistant.books.group_settings").show({ group_id = group.id, plugin = S.plugin, ui = S.ui })
    S.settle()
end
groupPage()
S.check(typeRow() == "Type: not set", "6: a group says nothing at first: " .. typeRow())
S.tap("Type: not set")
S.tap("○ Textbook")
S.settle()
S.check(type(S.top().text) == "string" and has(S.top().text, "Apply Type: Textbook to all 2 books in The Crossing?")
    and has(S.top().text, "1 of them have their own value"), "6: it asks whether its books take it: " .. tostring(S.top().text))
S.tap("Not now")
settings()
S.check(typeRow() == "Type: Sermon", "6: Not now leaves the books alone: " .. typeRow())
S.open(tolls)
settings()
S.tap("Type: Automatic")
S.tap({ "^○ Follow group" })
S.check(typeRow() == "Type: Follow group The Crossing (Textbook)", "6: a book follows by a tap of its own: " .. typeRow())
S.shot("follows_group")
went = ask()
S.check(named(went, "On Tolls") == 'Textbook: "On Tolls"' and spoilers(went) == "nothing to spoil" and not research(went),
    "6: and is told as the group says: " .. named(went, "On Tolls"))

-- ── 7. A folder's Type ──────────────────────────────────────────────────────
local shelf = S.BOOKS .. "/Quay"
local fm = S.fileManager(S.BOOKS)
fm.file_chooser:showFileDialog({ path = shelf, is_file = false, text = "Quay/" })
S.settle()
S.tap({ "^Folder Settings" })
S.check(typeRow() == "Type: not set", "7: a folder says nothing at first: " .. typeRow())
S.tap("Type: not set")
S.tap("○ Article")
S.check(typeRow() == "Type: Article", "7: the folder's: " .. typeRow())
S.shot("folder")
S.closeAll()
S.open(quay)
page(5)
settings()
S.check(typeRow() == "Type: Follow folder Quay (Article)", "7: a book in it that nobody opened before: " .. typeRow())
went = ask()
S.check(named(went, "Quay Rules") == 'Article: "Quay Rules"' and spoilers(went) == "nothing to spoil",
    "7: told as the folder says: " .. named(went, "Quay Rules"))
settings()
S.tap("Type: Follow folder Quay (Article)")
S.tap("○ Fiction")
went = ask()
S.check(named(went, "Quay Rules") == 'Book: "Quay Rules"' and spoilers(went) == "protected",
    "7: a novel among the articles, by a pick of its own: " .. named(went, "Quay Rules"))

-- ── 8. What its own file says ───────────────────────────────────────────────
S.open(pdf)
page(5)
settings()
S.check(typeRow() == "Type: Automatic (Paper)", "8: before anything was asked about the PDF: " .. typeRow())
S.check(rowOf("^Spoiler protection") == "Spoiler protection: Follow global (On) (off: Type is Paper)",
    "8: and nothing in it to spoil: " .. rowOf("^Spoiler protection"))
S.shot("book_settings_found")
S.tap("Type: Automatic (Paper)")
S.check(S.find("● Follow global (Automatic)") ~= nil and has(title(), "The file has a DOI or an arXiv number")
    and has(title(), "Spoiler protection is off, unless you turn it on for this text."), "8: the picker says why: " .. title():gsub("\n", " / "))
S.shot("found")
S.closeAll()
went = ask()
S.check(named(went, "Ferry Tolls") == 'Paper: "Ferry Tolls"' and research(went) and spoilers(went) == "nothing to spoil",
    "8: its DOI says that it is a paper: " .. named(went, "Ferry Tolls") .. ", " .. spoilers(went))
settings()
S.tap("Spoiler protection: Follow global (On) (off: Type is Paper)")
S.check(has(title(), "Off here by itself: the Type is Paper"), "8: the picker of the protection says it too: " .. title():gsub("\n", " / "))
S.shot("protection_of_a_found_paper")
S.tap("○ On")
S.check(rowOf("^Spoiler protection") == "Spoiler protection: On", "8: a pick for this text stands: " .. rowOf("^Spoiler protection"))
went = ask()
S.check(named(went, "Ferry Tolls") == 'Paper: "Ferry Tolls"' and spoilers(went) == "protected",
    "8: a paper all the same, with the reminder: " .. named(went, "Ferry Tolls") .. ", " .. spoilers(went))
local function form()
    S.closeAll()
    S.plugin:_showXrayCreationChooser(S.plugin.action_service:getAction("book", "xray"), "xray", function() end)
    S.settle()
end
form()
S.check(S.find("Type: Automatic ▾") ~= nil, "8: a new X-Ray of it is no paper's by itself")
S.tap("Type: Automatic ▾")
S.tap("○ Paper")
S.check(S.find("Type: Paper ▾") ~= nil, "8: until it is picked there")
S.shot("form")
S.closeAll()
settings()
S.check(typeRow() == "Type: Paper" and has(rowOf("^Spoiler protection"), "(off: Type is Paper)"), "8: which is the book's Type: " .. typeRow())
S.closeAll()

-- The other signs, each in a book nobody said anything about
local bell = made("Signs", "weight_of_a_bell", "The Weight of a Bell",
    { files = { "<h1>The Weight of a Bell</h1>", "<h2>Abstract</h2><p>We weigh a bell without taking it down.</p>" } })
S.open(bell)
page(5)
sent = {}
W.select(0, 16)
W.highlightMenu()
S.tap("Explain")
S.settle()
went = sent[1] or NOTHING
S.check(named(went, "The Weight of a Bell") == 'From the paper "The Weight of a Bell"' and research(went)
    and spoilers(went) == "nothing to spoil", "8: a run on a highlight is the first to meet it: "
    .. named(went, "The Weight of a Bell") .. ", " .. spoilers(went))
S.open(made("Signs", "casting_a_bell", "Casting a Bell",
    { files = { "<h1>Casting a Bell</h1><p>doi:10.5555/casting.7</p>" } }))
page(5)
sent = {}
W.select(0, 16)
W.highlightMenu()
S.tap({ "^Chat/Action" })
S.tap({ "^Explain in Context" })
S.tap({ "^AI knowledge" })
S.tap("Run")
S.settle()
went = sent[1] or NOTHING
S.check(has(went.text, "\nDOI: 10.5555/casting.7\n") and has(went.text, 'the paper "Casting a Bell"'),
    "8: an action on a passage says the DOI: " .. named(went, "Casting a Bell") .. ", " .. tostring(went.text:match("DOI:[^\n]*")))
local NONE = "Type: Automatic"
for _i, b in ipairs({
    { "a paper's first page", bell, "The Weight of a Bell", NONE .. " (Paper)", "Paper", "nothing to spoil" },
    { "arXiv's number down the side of a long one", printed("moving_bells", "Moving Bells", 120, "arXiv:2201.11903v6 [cs.CL] 10 Jan 2023"),
        "Moving Bells", NONE .. " (Paper)", "Paper", "nothing to spoil" },
    { "a page KOReader saved from Wikipedia", made("Signs", "bell_towers", "Bell Towers", { identifiers = { "wikipedia_en_342342_1261111111" } }),
        "Bell Towers", NONE .. " (Article)", "Article", "nothing to spoil" },
    { "one kept for reading later, by its file's name", made("Signs", "[w-id_12] Bell Ringers", "Bell Ringers"),
        "Bell Ringers", NONE .. " (Article)", "Article", "nothing to spoil" },
    { "one of a news feed, by its file's name", made("Signs", "26-12-24_08-15_A Bell Is Stolen", "A Bell Is Stolen"),
        "A Bell Is Stolen", NONE .. " (Article)", "Article", "nothing to spoil" },
    { "an ISBN", made("Signs", "bell_and_candle", "Bell and Candle", { identifiers = { "ISBN:9780141439600" } }),
        "Bell and Candle", NONE .. " (Book)", "Book", "protected" },
    { "a series", made("Signs", "the_third_bell", "The Third Bell", { series = "The Bells" }),
        "The Third Bell", NONE .. " (Book)", "Book", "protected" },
    { "a DOI in a text as long as a book", made("Signs", "bells_of_the_north", "Bells of the North",
        { identifiers = { "doi:10.5555/bells.2026" } }, 160), "Bells of the North", NONE .. " (Academic book)", "Academic book", "protected" },
}) do
    S.open(b[2])
    page(5)
    settings()
    local row, spoiler_row = typeRow(), rowOf("^Spoiler protection")
    went = ask()
    S.check(row == b[4] and named(went, b[3]) == b[5] .. ': "' .. b[3] .. '"' and spoilers(went) == b[6]
        and has(spoiler_row, "(off: Type is") == (b[6] == "nothing to spoil"),
        "8: " .. b[1] .. ": " .. row .. " | " .. spoiler_row .. " | " .. named(went, b[3]) .. ", " .. spoilers(went))
end

-- ── 9. All texts ────────────────────────────────────────────────────────────
local MENU = { "KOAssistant", "How the AI Answers" }
S.open(older)
page(5)
S.menuPath({ MENU[1], MENU[2], { "^Type: " } })
S.check(S.find("● Automatic") ~= nil and S.find("[For this book]") == nil, "9: the settings menu's row opens on all texts: " .. table.concat(S.texts(), " | "))
S.tap("○ Academic book")
S.closeAll()
S.menuPath(MENU)
local rows = table.concat(S.menuRows(), " | ")
S.check(has(rows, "Type: Academic book"), "9: which says it: " .. rows)
S.closeMenu()
settings()
S.check(typeRow() == "Type: Follow global (Academic book)", "9: a book with nothing of its own follows: " .. typeRow())
went = ask()
S.check(named(went, "Night Boats") == 'Academic book: "Night Boats"' and not research(went), "9: and is told so: " .. named(went, "Night Boats"))
S.open(lamp)
settings()
S.check(typeRow() == "Type: Sermon", "9: one that has its own keeps it: " .. typeRow())
S.closeAll()

-- ── 10. As it was set before ────────────────────────────────────────────────
S.open(older)
W.bookDS():saveSetting(BookSettings.KEY_RESEARCH, true)
settings()
S.check(typeRow() == "Type: Paper", "10: Research Mode from before reads Paper: " .. typeRow())
went = ask()
S.check(named(went, "Night Boats") == 'Paper: "Night Boats"' and research(went), "10: and does what it did: " .. named(went, "Night Boats"))
settings()
S.tap("Type: Paper")
S.tap("○ Automatic")
S.check(typeRow() == "Type: Automatic", "10: a pick takes its place: " .. typeRow())
S.check(BookSettings.held(W.bookDS(), BookSettings.KEY_RESEARCH) == nil, "10: nothing of the older setting is left")
went = ask()
S.check(named(went, "Night Boats") == 'Title: "Night Boats"' and not research(went), "10: " .. named(went, "Night Boats"))
S.check(BookGroups.byId(group.id).settings[BookSettings.KEY_TYPE] == "textbook", "(the group's Type is the group's all along)")

-- ── 11. The Domain, by itself ───────────────────────────────────────────────
local function domainsAlone(where, tabs)
    local texts = table.concat(S.texts(), " | ")
    S.check(title() == "Domain" and has(texts, tabs) and has(texts, " None | ") and not has(texts, "Type: ")
        and not has(texts, "Background: "), "11: " .. where .. ": " .. title() .. ": " .. texts)
end
S.open(tolls)
settings()
local of_the_book = typeRow()
S.tap({ "^Domain: " })
domainsAlone("Book Settings", "[For this book] | Global")
S.tap("○ Synthesis")
S.check(rowOf("^Domain: ") == "Domain: Synthesis" and typeRow() == of_the_book, "11: a pick changes the domain and nothing else: "
    .. rowOf("^Domain: ") .. ", " .. typeRow())
groupPage()
S.tap({ "^Domain: " })
domainsAlone("a group", "[For this group] | Global")
S.closeAll()
S.menuPath({ MENU[1], MENU[2], { "^Domain: " } })
domainsAlone("the settings menu", "For this book | [Global]")
S.shot("domain_from_the_settings")
S.finish()
