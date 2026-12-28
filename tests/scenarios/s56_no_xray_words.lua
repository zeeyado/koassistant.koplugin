--[[
A PDF whose text cannot be read, and what is said wherever no X-Ray comes (B956 step 5, B020).

A PDF can look as it should and give KOReader no letters: its font does not say which letters its
signs are. Such a page was sent as a page of "no letter known" signs, and paid for. Now it counts as
a page without text. The book here has 40 pages: 1 to 16 and 25 to 40 are as they should be, 17 to
24 have no letters. Three others: one whose letters end at page 16, one without a letter anywhere,
and a scan.

  1. Before a request: an X-Ray of a text that is not there is not sent, and there is nothing to
     send anyway; a Recap may be, and asks. A page to translate has its own words.
  2. A build in checkpoints: on a book without a letter it stops before anything is sent, with what
     works; where the letters end it stops as well, and a stretch without them is passed over.
  3. An answer that says the text is unusable: our words stand where the AI's stood, and nothing is
     saved, in the window and behind the page; in an EPUB they say nothing of a damaged file.
  4. A step whose text is over the reader's Max Pages: the notice names the limit, opens its
     setting and waits under it; Resume goes on with that very step, and past the pages without
     letters.
  5. An update: of the pages without letters nothing is sent, in the window and behind the page
     (which said nothing at all), and one over the limit names it.
  6. A section's X-Ray: an answer that is none leaves the one that is there.

The words one by one: tests/unit/test_no_xray_words.lua; which signs are no letters:
test_fixed_page.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local Event = require("ui/event")
local ActionCache = require("koassistant.artifacts.action_cache")
local BookSettings = require("koassistant.books.book_settings")
local XrayAuto = require("koassistant.xray.xray_auto")
local XrayParser = require("koassistant.xray.xray_parser")
local UIManager = S.UIManager

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic }, enable_web_search = false,
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false,
    _emoji_font_offered = true })

-- The network counts as there, and a request ends at the last step before the wire
local NetworkMgr = require("ui/network/manager")
for _i, name in ipairs({ "runWhenConnected", "runWhenOnline" }) do
    NetworkMgr[name] = function(_self, fn) fn() end
end
for _i, name in ipairs({ "isConnected", "isOnline", "isWifiOn" }) do
    NetworkMgr[name] = function() return true end
end
local sent, waiting = {}, nil
require("koassistant.tools.book_tool_runner").queryWith = function(_query, messages, cfg, callback)
    local text = {}
    for _i, m in ipairs(messages) do text[#text + 1] = tostring(m.content) end
    sent[#sent + 1] = table.concat(text, "\n")
    waiting = callback
    if type(cfg._register_cancel) == "function" then
        cfg._register_cancel(function() callback(false, nil, "Request cancelled by user.") end)
    end
end

-- ── The books ───────────────────────────────────────────────────────────────
local PAGES = 40
local function pagesOf(unreadable)
    local pages = {}
    for n = 1, PAGES do
        pages[n] = { "This is page " .. n .. " of the ledger. Sheet " .. PagedBooks.inLetters(n) .. ".", "The keeper wrote the toll down before the boat",
            "was made fast, and nobody on the quay asked", "what it was for. Entry " .. n * 7 .. ".",
            no_letters = unreadable(n) or nil }
    end
    return pages
end
local CHAPTERS = { { "The Ferry", 1 }, { "The Flood", 17 }, { "The Ledger", 25 } }
local half = PagedBooks.pdf(S.BOOKS .. "/half_ledger.pdf", { title = "The Ferry Ledger", toc = CHAPTERS,
    pages = pagesOf(function(n) return n > 16 and n < 25 end) })
local front = PagedBooks.pdf(S.BOOKS .. "/front_ledger.pdf", { title = "The Front Ledger", toc = CHAPTERS,
    pages = pagesOf(function(n) return n > 16 end) })
local lost = PagedBooks.pdf(S.BOOKS .. "/lost_ledger.pdf", { title = "The Lost Ledger", toc = CHAPTERS,
    pages = pagesOf(function() return true end) })
local scan = PagedBooks.pdf(S.BOOKS .. "/scanned_ledger.pdf", { title = "The Scanned Ledger", toc = CHAPTERS,
    pages = (function()
        local empty = {}
        for n = 1, PAGES do empty[n] = {} end
        return empty
    end)() })

local function pagesIn(text)
    local got = {}
    for n in tostring(text):gmatch("This is page (%d+) of") do got[#got + 1] = tonumber(n) end
    for i = 2, #got do
        if got[i] ~= got[i - 1] + 1 then return table.concat(got, " ") end
    end
    return #got == 0 and "none" or got[1] .. "-" .. got[#got]
end

-- ── What a model answers ────────────────────────────────────────────────────
local REFUSED = '{"error": "The extracted text is empty or unusable, so no X-Ray can be built from it."}'
local NOTHING_NEW = '{"current_state":{"summary":"The road is flooded."},"new":{}}'
local function xray(name)
    return '{"type":"fiction","characters":[{"name":"' .. name .. '","identity":"' .. name .. ', who keeps the ledger.",'
        .. '"role":"Keeper","description":"Writes the tolls down."}],"locations":[],"themes":[],"lexicon":[],"timeline":'
        .. '[{"event":"The flood","chapter":"The Ferry","significance":"It starts."}],"current_state":{"summary":"The road '
        .. 'is flooded."}}'
end
local function answer(text)
    local done = waiting
    waiting = nil
    done(true, text, nil, nil, {})
    S.settle(4)
end

-- ── The reader ──────────────────────────────────────────────────────────────
local function open(file)
    S.open(file)
    W.features({ enable_book_text_extraction = true })
    S.closeAll()
    sent, waiting = {}, nil
end
local function goTo(page)
    S.ui:handleEvent(Event:new("GotoPage", page))
    S.settle()
    UIManager:forceRePaint()
end
local function row(pattern)
    for _i, t in ipairs(S.texts()) do if type(t) == "string" and t:find(pattern) then return t end end
end
local function title() return tostring(S.top() and (S.top().title or S.top().text)) end
local function says(part) return title():find(part, 1, true) ~= nil end
local function buttons() return table.concat(S.texts(), " | ") end
local function popup(id)
    S.closeAll()
    -- (the popup itself: a tap on X-Ray opens the X-Ray once there is one)
    S.plugin:executeBookLevelAction(id or "xray", nil, nil, true)
    S.settle()
end
local function form()
    popup()
    S.tap("Create X-Ray…")
end
local function spacing(share)
    local ds = S.plugin:_openBookDS()
    ds:saveSetting(BookSettings.KEY_XRAY_SPACING, share)
    ds:flush()
end
local function entry(key) return ActionCache.get(S.ui.document.file, key or "xray") end
local function people(e)
    local out = {}
    for _i, c in ipairs((XrayParser.parse(e and e.result or "") or {}).characters or {}) do out[#out + 1] = c.name end
    return table.concat(out, ", ")
end
local function reach() return math.floor((tonumber((entry() or {}).progress_decimal) or 0) * PAGES + 0.031) end
local function clean()
    for _i, key in ipairs({ "xray", ActionCache.XRAY_CACHE_KEY }) do ActionCache.clear(S.ui.document.file, key) end
    ActionCache.clearXrayLadder(S.ui.document.file)
    XrayAuto.recordLadderStop(nil)
    S.plugin:_refreshXrayAutoState()
    sent, waiting = {}, nil
end
-- a run in the window it is waited for in: from the form to its request or to what comes before it
local function inTheWindow()
    form()
    S.tap({ "^Up to my current position" })
    S.tap({ "^In one request now" })
    S.tap("Create")
    S.settle(3)
end

local WORKS = "What works: an EPUB of the book, or a file with good text."

-- ── 1. Before a request ─────────────────────────────────────────────────────
for _i, one in ipairs({ { lost, "pages whose letters are missing" }, { scan, "a scan" } }) do
    open(one[1])
    goTo(14)
    form()
    S.note("the form: " .. buttons())
    inTheWindow()
    S.check(#sent == 0 and says("No readable text was found in these pages.") and says(WORKS) and says("Select from Page Image"),
        one[2] .. ": no X-Ray is asked for, and it says what works")
    S.check(buttons() == "Close", "with nothing to send anyway: " .. buttons())
    S.shot(_i == 1 and "no_letters" or "scan")
    S.tap("Close")
    popup("recap")
    S.tap("Run")
    S.settle(3)
    if row("^Allow once$") then S.tap("Allow once") S.settle(3) end -- (its highlights)
    S.check(#sent == 0 and says("No readable text was found here.") and buttons() == "Cancel | Send anyway",
        "a Recap may go without the text, and asks: " .. buttons())
    if _i == 1 then S.shot("recap") end
    S.tap("Cancel")
    S.plugin:translateCurrentPage()
    S.settle()
    S.check(#sent == 0 and says("There is no text on this page.") and row("^Select from Page Image$") ~= nil,
        "a page to translate: its picture is what can be sent")
    S.closeAll()
end

-- ── 2. A build in checkpoints ───────────────────────────────────────────────
open(lost)
goTo(14)
form()
S.tap({ "^In checkpoints, now" })
S.tap("Create")
if row("^Build$") then S.tap("Build") S.settle(4) end
S.check(#sent == 0 and XrayAuto.ladderBuild() == nil, "a build of it sends nothing, and is over")
S.check(title():find("^Checkpoint build stopped at 1 of %d+%.\n\nNo readable text was found") ~= nil and says(WORKS),
    "the notice says why and what works: " .. title():gsub("\n", " / "))
S.check(buttons() == "Close", "with no Resume, which would stop there again: " .. buttons())
S.shot("build_stopped")
S.closeAll()
open(front)
goTo(4)
spacing(0.20) -- steps to pages 4 (here), 8, 16, 24, 32 and 40, the last three without a letter
form()
S.tap({ "^In checkpoints, now" })
S.tap("Create")
S.tap("Build")
S.settle(3)
S.check(#sent == 1 and pagesIn(sent[1]) == "1-4", "one whose letters end at page 16: pages " .. pagesIn(sent[1]))
answer(xray("Keeper One"))
answer(NOTHING_NEW)
S.check(#sent == 3 and pagesIn(sent[3]) == "9-16", "and on as far as they go: pages " .. pagesIn(sent[3]))
answer(NOTHING_NEW)
S.settle(4)
S.check(#sent == 3 and XrayAuto.ladderBuild() == nil and says("Checkpoint build stopped at 4 of 4.")
    and says("No readable text was found in these pages."), "past them there is nothing to read: " .. title():gsub("\n", " / "))
S.check(buttons() == "Close", "and nothing to resume: " .. buttons())
S.closeAll()
popup()
S.check(row("^Resume") == nil, "nor in the X-Ray's popup")
S.closeAll()

-- ── 3. An answer that says so ───────────────────────────────────────────────
open(half)
goTo(12)
inTheWindow()
S.check(#sent == 1 and pagesIn(sent[1]) == "1-12", "a PDF with its letters: pages " .. pagesIn(sent[1]) .. " are sent")
S.check(sent[1]:find("do NOT write the X-Ray from memory", 1, true) ~= nil, "with the words about a text nobody can read")
answer(REFUSED)
do
    local w = S.top()
    local shown = tostring(w.text)
    S.check(shown:find("No X-Ray was made.", 1, true) ~= nil and shown:find("The AI found nothing in this text", 1, true) ~= nil
        and shown:find("If it is damaged, an EPUB of the book", 1, true) ~= nil, "refused: our words are the answer")
    S.check(shown:find("empty or unusable", 1, true) == nil, "the sentence the prompt gave it is not shown")
end
S.check(entry() == nil, "nothing is saved")
S.shot("refused")
S.closeAll()
form()
S.tap({ "^In one request, in background" })
S.tap("Create")
S.tap("Generate")
S.settle(3)
answer('{"error": "I cannot read these pages, the scan is too poor."}')
S.check(title():find("^The X%-Ray was not generated%.\n\nThe AI found nothing in this text") ~= nil and buttons() == "Close",
    "behind the page the notice says it: " .. title():gsub("\n", " / "))
S.shot("refused_behind")
S.closeAll()
clean()
do -- a flowing book: no word of a damaged file
    open("Salt Line")
    goTo(30)
    inTheWindow()
    if row("^Send$") or row("^Continue$") then S.tap(row("^Send$") or row("^Continue$")) S.settle(3) end
    S.check(#sent == 1, "an EPUB's X-Ray is asked for")
    answer('{"error": "I do not know this work."}')
    local shown = tostring(S.top().text)
    S.check(shown:find("There may be too little of it (a title page, a table of contents).", 1, true) ~= nil
        and shown:find("damaged", 1, true) == nil and shown:find("In the AI's own words: I do not know this work.", 1, true) ~= nil,
        "in an EPUB: why it can be, and what the AI said of its own")
    S.closeAll()
end

-- ── 4. A step over the reader's limit ───────────────────────────────────────
open(half)
goTo(4)
clean()
spacing(0.20) -- steps to pages 4 (here), 8, 16, 24 (none of its pages has letters), 32 and 40
W.features({ max_pdf_pages = 6 })
form()
S.tap({ "^In checkpoints, now" })
S.tap("Create")
S.tap("Build")
S.settle(3)
S.check(#sent == 1 and pagesIn(sent[1]) == "1-4", "the first step is small enough: pages " .. pagesIn(sent[1]))
answer(xray("Keeper One"))
S.check(#sent == 2 and pagesIn(sent[2]) == "5-8", "and the second: pages " .. pagesIn(sent[2]))
answer(NOTHING_NEW)
S.check(#sent == 2 and XrayAuto.ladderBuild() == nil, "the third, of eight pages, would be cut: it is not sent")
S.check(title():find("^Checkpoint build stopped at 3 of 6%.\n\nOnly part of the text would be sent: from %d+%% to %d+%%") ~= nil
    and says("The rest is over your limit: Max Pages (6)."), "the notice names the limit: " .. title():gsub("\n", " / "))
S.check(buttons() == "Change the limit… | Close | Resume", "and has its door: " .. buttons())
S.shot("over_limit")
local notice = S.top()
S.tap("Change the limit…")
do -- the settings, in a window of their own
    local menu = S.top()[1]
    local rows = {}
    for _i, it in ipairs(menu and menu.item_table or {}) do rows[#rows + 1] = tostring(it.text_func and it.text_func() or it.text) end
    S.check(S.top() ~= notice and table.concat(rows, " | "):find("Max Pages (PDF, DJVU, CBZ…): 6", 1, true) ~= nil,
        "the settings open over it, on the page the limit is on: " .. table.concat(rows, " | "))
    S.shot("the_limit")
    W.features({ max_pdf_pages = 250 })
    menu:closeMenu()
    S.settle()
end
S.check(S.top() == notice, "closed, the notice is there still")
S.tap("Resume")
if row("^Resume$") then S.tap("Resume") end
S.settle(3)
S.check(#sent == 3 and pagesIn(sent[3]) == "9-16", "resumed: that very step, whole: pages " .. pagesIn(sent[3]))
answer(NOTHING_NEW)
S.settle(4)
S.check(#sent == 4 and pagesIn(sent[4]) == "25-32", "the pages without letters are passed over: the next step reads "
    .. pagesIn(sent[4]))
S.check(XrayAuto.ladderBuild() ~= nil and XrayAuto.ladderBuild().total == 3, "a step fewer than was planned")
answer(NOTHING_NEW)
answer(NOTHING_NEW)
S.check(#sent == 5 and pagesIn(sent[5]) == "33-40" and XrayAuto.ladderBuild() == nil, "and the last one: pages " .. pagesIn(sent[5]))
S.closeAll()

-- ── 5. An update ────────────────────────────────────────────────────────────
goTo(16)
S.check(reach() == 16, "the X-Ray reaches page " .. reach())
ActionCache.clearXrayLadder(half) -- (without the checkpoints ahead)
S.plugin:_refreshXrayAutoState()
goTo(23)
sent = {}
for _i, how in ipairs({ "Update", "Update in background (keep reading)" }) do
    popup()
    S.tap({ "^Update X%-Ray %(to" })
    S.tap(how)
    S.settle(3)
    S.check(#sent == 0 and says("No readable text was found in these pages.") and says(WORKS),
        how .. ", pages without letters: nothing is sent, and it says why")
    if _i == 2 then
        S.check(title():find("^The X%-Ray was not updated%.\n\n") ~= nil, "behind the page too, which was silent")
        S.shot("update_behind")
    else
        S.check(buttons() == "Close", "with nothing to send anyway: " .. buttons())
        S.shot("update_window")
    end
    S.closeAll()
end
S.check(reach() == 16, "the X-Ray is as it was")
W.features({ max_pdf_pages = 6 })
goTo(38)
popup()
S.tap({ "^Update X%-Ray %(to" })
S.tap("Update in background (keep reading)")
S.settle(3)
S.check(#sent == 0 and title():find("^The X%-Ray was not updated%.\n\nOnly part of the text would be sent") ~= nil and says("Max Pages (6)"),
    "over the limit, the notice names it: " .. title():gsub("\n", " / "))
S.check(row("^Change the limit…$") ~= nil and row("^Resume$") == nil, "with its door: " .. buttons())
S.shot("update_over_limit")
W.features({ max_pdf_pages = 250 })
S.closeAll()
popup()
S.tap({ "^Update X%-Ray %(to" })
S.tap("Update in background (keep reading)")
S.settle(3)
S.check(#sent == 1 and pagesIn(sent[1]) == "25-38" and sent[1]:find("output only an empty JSON object: {}", 1, true) ~= nil,
    "with room for it: pages " .. pagesIn(sent[1]) .. ", and what to answer to a text nobody can read")
answer("{}")
S.check(#sent == 1 and reach() == 38 and people(entry()) == "Keeper One",
    "which is nothing new: the X-Ray as it was, up to page " .. reach() .. ": " .. people(entry()))
S.closeAll()

-- ── 6. A section's X-Ray ────────────────────────────────────────────────────
local function pick(name)
    local function find(w, depth)
        if type(w) ~= "table" or depth > 6 then return nil end
        if w.item_table and w.onMenuSelect then return w end
        for i = 1, #w do
            local m = find(w[i], depth + 1)
            if m then return m end
        end
    end
    local menu = find(S.top(), 0)
    for _i, it in ipairs(menu.item_table) do
        if it.text == name then menu:onMenuSelect(it) S.settle() return end
    end
    error("no section named " .. name)
end
local function section(name)
    sent, waiting = {}, nil
    popup()
    S.tap({ "^Section X%-Rays" })
    S.tap("Generate Section X-Ray…")
    pick(name)
    S.tap("Generate")
    S.settle(3)
    -- (one is there already: whether to make it again)
    for _i, yes in ipairs({ "^Regenerate", "^Replace", "^Generate again" }) do
        if #sent == 0 and row(yes) then S.note("it asks: " .. title() .. ": " .. buttons()) S.tap({ yes }) S.settle(3) end
    end
end
local KEY = ActionCache.SECTION_XRAY_PREFIX .. "The Ledger"
local function sections()
    local out = {}
    for _i, s in ipairs(ActionCache.getSectionXrays(S.ui.document.file)) do out[#out + 1] = s.key .. " = " .. people(s.data or s) end
    return table.concat(out, "; ")
end
section("The Ledger")
S.check(#sent == 1 and pagesIn(sent[1]) == "25-40", "a section's X-Ray reads its own pages: " .. pagesIn(sent[1]))
answer(xray("Keeper Two"))
S.closeAll()
S.check(sections() == KEY .. " = Keeper Two", "saved: " .. sections())
section("The Ledger")
S.check(#sent == 1, "made again")
answer(REFUSED)
S.check(tostring(S.top().text):find("No X-Ray was made.", 1, true) ~= nil, "refused: our words are the answer")
S.closeAll()
S.check(sections() == KEY .. " = Keeper Two", "and the one that is there stays: " .. sections())
section("The Ledger")
answer("Here is an overview of the section in prose.")
S.check(says("X-Ray not saved: the response was not valid X-Ray data") and row("^Try again$") ~= nil,
    "an answer that is none: the question an X-Ray of the book has: " .. title():gsub("\n", " / "))
S.shot("section_not_saved")
S.tap("Try again")
S.settle(3)
S.check(#sent == 2 and pagesIn(sent[2]) == "25-40", "asked once more for the same pages")
answer(xray("Keeper Three"))
S.closeAll()
S.check(sections() == KEY .. " = Keeper Three", "which is saved in its place: " .. sections())
section("The Flood")
S.check(#sent == 0 and says("No readable text was found in these pages.") and buttons() == "Close", "a section without letters is not asked for")
S.shot("section_no_letters")
S.closeAll()

S.finish()
