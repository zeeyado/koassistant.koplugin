--[[
A long PDF is read while the screen goes on (B956, its third step).

A PDF's text is read page by page, a second or two on a computer and most of a minute on an
e-reader, and nothing on the screen moved meanwhile. Now the app reads for a moment and a child
process the rest. The book here is invented, and its engine is slowed to an e-reader's pace.

  1. A run the reader waits for: a message that moves, the app never held up for long, the whole
     text in the request. The next run on the book finds the pages read.
  2. A tap on the message: nothing goes out and nothing is left behind.
  3. A typed message with the whole book: the same, and a tap leaves the window with the words.
  4. A build behind the page: no message, and the reader turns pages meanwhile. A child shares the
     app's place in an open PDF's file, so it opens the file anew. Without that every page is wrong
     in both. Cancelled, and with the book closed.
  5. Text Search looks through the book in a child process too. A window stands over the page
     meanwhile, so no reader turns one; whatever the app draws by itself costs no hit and leaves
     the open book whole (B1069).
  6. An X-Ray's Mentions over the whole book.

The rules one by one: tests/unit/test_waiting.lua, test_fixed_page.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local PagedBooks = dofile((os.getenv("KOA_PAGED") or S.PLUGIN) .. "/tests/lib/paged_books.lua")
local Event = require("ui/event")
local ActionCache = require("koassistant.artifacts.action_cache")
local FixedPage = require("koassistant.request.fixed_page")
local XrayAuto = require("koassistant.xray.xray_auto")
local ffiutil = require("ffi/util")
local time = require("ui/time")
local UIManager = S.UIManager
S.allowForks()

-- (no names underlined on the pages: their look after each turn would find every name before the Mentions are asked for,
-- and settle() runs at once what a reader's page turns never wait for; s73_underlined_names_on_a_pdf has them)
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic }, xray_marking = false,
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false,
    enable_web_search = false, enable_book_tools = false, quick_answer_default = false, spoiler_free_chat = false })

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

-- ── The book ────────────────────────────────────────────────────────────────
local PAGES, PACE = 160, 15 -- a page takes the engine this many milliseconds
local pages = {}
for n = 1, PAGES do
    pages[n] = { "This is page " .. n .. " of the harbour log. Sheet " .. PagedBooks.inLetters(n) .. ".", "The keeper wrote the toll down before the boat",
        "was made fast, and nobody on the quay asked", "what it was for. Entry " .. n * 7 .. "." }
end
local pdf = PagedBooks.pdf(S.BOOKS .. "/harbour_log.pdf", { title = "Harbour Log", author = "A. Fixture", pages = pages,
    toc = { { "Winter", 1 }, { "Spring", 61 }, { "Summer", 121 } } })
local function pagesIn(text)
    local first, last, n = nil, nil, 0
    for digits in tostring(text):gmatch("This is page (%d+) of the harbour log") do
        first, last, n = first or tonumber(digits), tonumber(digits), n + 1
    end
    return n == 0 and "none" or string.format("%d-%d, %d pages", first, last, n)
end

-- Opened anew, so none of its pages are remembered, with its engine at an e-reader's pace; how many
-- pages the app itself reads of it (a child process counts in a copy of its own)
local read_by_app = 0
local function open()
    S.open(pdf)
    W.features({ enable_book_text_extraction = true })
    local doc = S.ui.document
    local engine = getmetatable(doc).__index.getPageText
    doc.getPageText = function(self, page)
        ffiutil.usleep(PACE * 1000)
        read_by_app = read_by_app + 1
        return engine(self, page)
    end
end
-- every page as the open book gives it now, past what is remembered, against what was written into it
local function wrongPages()
    local wrong = 0
    for page = 1, PAGES do
        local ok, text = pcall(function()
            local p = S.ui.document._document:openPage(page)
            local lines = p:getPageText()
            p:close()
            return FixedPage.join(lines)
        end)
        if not (ok and text:find("This is page " .. page .. " of the harbour log.", 1, true)) then wrong = wrong + 1 end
    end
    return wrong
end
local function goTo(page)
    S.ui:handleEvent(Event:new("GotoPage", page))
    UIManager:forceRePaint()
end

-- ── The app's loop ──────────────────────────────────────────────────────────
-- (KOReader's running clock: the wiki profile stops the day's)
local function now() return time.to_ms(time.now()) end
-- the longest the app was held up at a stretch since the last begin()
local longest = 0
local function timed(fn)
    local from = now()
    fn()
    longest = math.max(longest, now() - from)
end
-- a run, started by what fn does
local function begin(fn)
    sent, waiting, longest, read_by_app = {}, nil, 0, 0
    timed(fn)
end
-- the loop as the app turns it, until cond() holds; each() is what the reader does meanwhile
local function loopUntil(cond, seconds, each)
    local stop = now() + seconds * 1000
    while not cond() and now() < stop do
        timed(function() S.settle(1) end)
        if each then each() end
        ffiutil.usleep(10000)
    end
    return cond() and true or false
end
local HELD = 1000 -- the whole book would hold the app up for 2.4 s

-- the window on top, if it is the message, by its first line
local function message()
    local w = S.top()
    return type(w) == "table" and type(w.text) == "string"
        and (w.text:match("^(Reading pages [^\n]*)") or w.text:match("^(Finding the X%-Ray names [^\n]*)")) or nil
end
local function onTop()
    local w = S.top()
    return tostring(w and (w.title or w.text) or "nothing"):gsub("\n", " / ") .. "  [" .. table.concat(S.texts(), " | ") .. "]"
end
local MESSAGE = "Reading pages 1–160… (tap to cancel)"
-- its words as they stand on the screen now
local function moving()
    local function find(w, depth)
        if type(w) ~= "table" or depth > 12 then return nil end
        if type(w.setText) == "function" and tostring(w.text):find(MESSAGE, 1, true) == 1 then return w.text end
        for _i, part in ipairs(w) do
            local text = find(part, depth + 1)
            if text then return text end
        end
    end
    return find(S.top(), 0)
end
local function tapMessage()
    if message() then S.top():onTapClose() end
    S.settle(4)
end

-- ── 1. A run the reader waits for ───────────────────────────────────────────
local function createWhole()
    S.closeAll()
    S.plugin:executeBookLevelAction("xray", nil, nil, true)
    S.settle()
    S.tap("Create X-Ray…")
    S.tap("The whole book")
    S.tap("In one request now")
    begin(function() S.tap("Create") end)
end
open()
goTo(100)
createWhole()
S.check(message() == MESSAGE and #sent == 0, "a long PDF: a message says what is read: " .. onTop())
S.check(read_by_app > 5 and read_by_app < 60, "the app itself read for a moment: " .. read_by_app .. " pages of " .. PAGES)
S.shot("reading")
do
    local last, moves = moving(), 0
    S.check(loopUntil(function() return #sent > 0 end, 20, function()
        local text = moving()
        if text and text ~= last then moves, last = moves + 1, text end
    end), "the request goes out by itself")
    S.check(moves >= 2, "the message moved meanwhile (" .. moves .. " times)")
end
S.check(pagesIn(sent[1]) == "1-160, 160 pages", "with the whole text: " .. pagesIn(sent[1]))
S.check(message() == nil, "and the message is gone")
S.check(longest < HELD, string.format("the app was never held up for long: %.0f ms at most", longest))
S.check(wrongPages() == 0, "the open book gives every page as it is written")
waiting(false, nil, "Request cancelled by user.")
S.settle(4)
createWhole()
S.check(#sent == 1 and pagesIn(sent[1]) == "1-160, 160 pages" and read_by_app == 0,
    "the next run on the book finds its pages read: " .. pagesIn(sent[1]) .. ", " .. read_by_app .. " read anew")
waiting(false, nil, "Request cancelled by user.")
S.settle(4)

-- ── 2. A tap on the message ─────────────────────────────────────────────────
open()
goTo(100)
createWhole()
S.check(message() == MESSAGE, "read anew in the book opened again: " .. onTop())
tapMessage()
S.check(message() == nil and #sent == 0, "a tap ends it: " .. onTop())
loopUntil(function() return #sent > 0 end, 4)
S.check(#sent == 0 and S.top() == S.ui, "nothing goes out afterwards, and the page is there: " .. onTop())
S.check(ActionCache.get(pdf, "xray") == nil and XrayAuto.ladderBuild() == nil, "nothing is saved and nothing runs")
createWhole()
S.check(loopUntil(function() return #sent > 0 end, 20) and pagesIn(sent[1]) == "1-160, 160 pages",
    "the same run can be started again: " .. pagesIn(sent[1]))
waiting(false, nil, "Request cancelled by user.")
S.settle(4)

-- ── 3. A typed message with the whole book ──────────────────────────────────
open()
goTo(100)
S.closeAll()
S.plugin:onKOAssistantBookChat()
S.settle()
S.plugin.current_input_dialog:setInputText("What did the boats pay?")
S.tap({ "^Scope" })
S.tap({ "Full document$" })
S.settle()
begin(function() S.tap("Send") end)
S.check(message() == MESSAGE, "a typed message with the whole book: " .. onTop())
S.shot("reading_message")
tapMessage()
loopUntil(function() return #sent > 0 end, 4)
S.check(#sent == 0 and S.plugin.current_input_dialog ~= nil and UIManager:isWidgetShown(S.plugin.current_input_dialog)
    and S.plugin.current_input_dialog:getInputText() == "What did the boats pay?",
    "a tap leaves the window as it was, with the words")
begin(function() S.tap("Send") end)
S.check(loopUntil(function() return #sent > 0 end, 20) and pagesIn(sent[1]) == "1-160, 160 pages"
    and sent[1]:find("What did the boats pay?", 1, true) ~= nil and #sent == 1,
    "sent again, it goes out once, with the text and the words: " .. pagesIn(sent[1]))
S.check(longest < HELD, string.format("the app was never held up for long: %.0f ms at most", longest))
waiting(false, nil, "Request cancelled by user.")
S.settle(4)

-- ── 4. A build behind the page, and the reader reads on ─────────────────────
local function xray(name)
    return '{"type":"nonfiction","key_figures":[{"name":"' .. name .. '","role":"Keeper","description":"Writes the '
        .. 'tolls down.","aliases":["the keeper"]}],"locations":[],"core_concepts":[],"arguments":[],"terminology":[],'
        .. '"argument_development":[],"current_position":{"summary":"The tolls are counted."}}'
end
local function keep(name, share)
    for _i, key in ipairs({ "xray", ActionCache.XRAY_CACHE_KEY }) do
        ActionCache.set(pdf, key, xray(name), share,
            { model = "none", used_book_text = true, progress_page = math.floor(share * PAGES + 0.5) })
    end
end
keep("Old Keeper", 0.4)
local function rebuild()
    S.closeAll()
    goTo(150)
    S.plugin:executeBookLevelAction("xray", nil, nil, true)
    S.settle()
    S.tap("Rebuild…")
    S.tap({ "^Up to my current position .*from scratch$" })
    S.note("the form: " .. table.concat(S.texts(), " | "))
    S.tap({ "^In one request" })
    S.tap("Rebuild")
    S.settle()
    begin(function() S.tap("Generate") end)
end
local turned = 0
local function turnPages()
    turned = turned + 1
    goTo(turned * 7 % PAGES + 1)
end
open()
rebuild()
S.check(message() == nil and #sent == 0, "a build behind the page shows no message: " .. onTop())
S.check(XrayAuto.ladderBuild() ~= nil, "and is on its way")
S.closeAll()
turned = 0
S.check(loopUntil(function() return #sent > 0 end, 20, turnPages) and pagesIn(sent[1]) == "1-150, 150 pages",
    "with " .. turned .. " pages turned meanwhile the request has the text up to the place it began at: " .. pagesIn(sent[1]))
S.check(turned > 20 and longest < HELD, string.format("the app was never held up for long: %.0f ms at most", longest))
S.check(wrongPages() == 0, "and the open book gives every page as it is written: " .. wrongPages() .. " wrong")
waiting(true, xray("New Keeper"), nil, nil, {})
S.settle(4)
S.check(tostring((ActionCache.get(pdf, "xray") or {}).result):find("New Keeper", 1, true) ~= nil, "the new X-Ray is saved")

open()
rebuild()
S.closeAll()
S.plugin:executeBookLevelAction("xray", nil, nil, true)
S.settle()
S.note("the X-Ray's popup meanwhile: " .. table.concat(S.texts(), " | "))
S.tap({ "tap to cancel" })
S.settle(4)
loopUntil(function() return #sent > 0 end, 4)
S.check(#sent == 0 and XrayAuto.ladderBuild() == nil, "its row in the X-Ray's popup cancels it, and nothing goes out: " .. onTop())
S.check(tostring((ActionCache.get(pdf, "xray") or {}).result):find("New Keeper", 1, true) ~= nil, "the X-Ray that is there stays")

open()
rebuild()
S.closeAll()
S.close()
loopUntil(function() return #sent > 0 end, 4)
S.check(#sent == 0 and XrayAuto.ladderBuild() == nil, "the book closed meanwhile: nothing goes out and nothing runs on")

-- ── 5. Text Search ──────────────────────────────────────────────────────────
open()
local BookTools = require("koassistant.tools.book_tools")
local function search(each)
    local tools = BookTools:new(S.ui, { reading_scope = "full", enable_book_text_extraction = true })
    local result
    begin(function() tools:searchBookAsync({ queries = { "Entry 7", "Entry 1120" } }, function(r) result = r end) end)
    turned = 0
    loopUntil(function() return result ~= nil end, 30, each)
    local found = {}
    for _i, block in ipairs(result and result.queries or {}) do
        for _j, hit in ipairs(block.results or {}) do found[#found + 1] = hit.page end
    end
    table.sort(found)
    return result, table.concat(found, " ")
end
local still, still_at = search()
S.note("nobody turns a page: " .. tostring(still and still.total_hits) .. " hits, on pages " .. still_at)
local moving, moving_at = search(turnPages)
S.check(still and moving and (still.total_hits or 0) > 0 and moving.total_hits == still.total_hits and moving_at == still_at,
    string.format("Text Search with %d pages drawn meanwhile finds the same: %s hits", turned, tostring(moving and moving.total_hits)))
S.check(wrongPages() == 0, "and the open book gives every page as it is written: " .. wrongPages() .. " wrong")

-- ── 6. Mentions ─────────────────────────────────────────────────────────────
open()
local XrayParser = require("koassistant.xray.xray_parser")
local XrayBrowser = require("koassistant.xray.xray_browser")
XrayBrowser:show(XrayParser.parse(xray("The Keeper")), { title = "Harbour Log", book_file = pdf, plugin = S.plugin,
    configuration = S.plugin.configuration, enable_emoji = false }, S.ui)
S.settle()
begin(function() XrayBrowser:showMentions("all") S.settle() end)
S.check(message() == "Finding the X-Ray names in the book… (tap to cancel)", "the Mentions of a whole book: " .. onTop())
tapMessage()
S.check(S.top() == XrayBrowser.menu and not XrayBrowser.current_title:find("Mentions", 1, true),
    "a tap goes back to the X-Ray: " .. tostring(XrayBrowser.current_title))
begin(function() XrayBrowser:showMentions("all") S.settle() end)
S.check(loopUntil(function() return tostring(XrayBrowser.current_title):find("Mentions", 1, true) ~= nil end, 20),
    "read to the end, the list is there: " .. onTop())
S.check(longest < HELD and read_by_app == 0,
    string.format("the app was never held up for long: %.0f ms at most, %d pages read by it", longest, read_by_app))
S.closeAll()
S.finish()
