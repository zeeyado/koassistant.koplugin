--[[
What is saved opens though the kind of data it was made from is on Never now (B1066).

A look sends nothing. The buttons of an action used to refuse before anything was looked for, so a
reader who had set the book's text to Never could open an X-Ray through View Artifacts alone. Now a
tap goes on where something is saved of the action, and the refusal comes at the row that would send
something: each such row is walked here, by hand, with the book's text and the highlights on Never.

  1. The reader: X-Ray (the X-Ray itself), its popup row by row, Document Summary, Analyze Notes.
  2. The input window's buttons.
  3. A book with no X-Ray of its own but a section's and an earlier version: both can be looked at.
  4. A book with nothing saved: refused at once, as before.
  5. The file browser, no book open (X-Ray and Document Summary need the open book: not there).

Nothing may be asked of any model at any of it. What counts as saved:
tests/unit/test_action_cache_saved.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local Event = require("ui/event")
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayBrowser = require("koassistant.xray.xray_browser")
local UIManager = S.UIManager

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false })

-- The network counts as there, and a request ends at the last step before the wire
local NetworkMgr = require("ui/network/manager")
for _i, name in ipairs({ "runWhenConnected", "runWhenOnline" }) do
    NetworkMgr[name] = function(_self, fn) fn() end
end
for _i, name in ipairs({ "isConnected", "isOnline", "isWifiOn" }) do
    NetworkMgr[name] = function() return true end
end
local sent = 0
require("koassistant.tools.book_tool_runner").queryWith = function() sent = sent + 1 end
require("koassistant.request.gpt_query").query = function() sent = sent + 1 end

-- ── The books ───────────────────────────────────────────────────────────────
local function makeBook(id, title)
    local files = {}
    for n = 1, 8 do
        local parts = { "<h2>Chapter " .. n .. "</h2>" }
        for i = 1, 40 do
            parts[#parts + 1] = "<p>Ilse Marrow put the toll ledger on the table and looked at the lamp for a long "
                .. "moment. This is line " .. i .. " of chapter " .. n .. ".</p>"
        end
        files[n] = table.concat(parts, "\n")
    end
    return S.makeEpub(S.BOOKS .. "/Never " .. id, id, title, files)
end
local XRAY = '{"type": "fiction", "characters": [{"name": "Ilse Marrow", "role": "Keeper", "description": "Keeps the '
    .. 'ledger."}], "locations": [], "themes": [], "lexicon": [], "timeline": [], '
    .. '"current_state": {"summary": "The road is flooded."}}'
local function pageAt(share) return math.ceil(share * S.ui.document.info.number_of_pages) end
--- The X-Ray of a section the reader is in, `at` being their place
local function section(file, at)
    ActionCache.set(file, ActionCache.SECTION_XRAY_PREFIX .. "The flood", XRAY, 1.0,
        { model = "none", used_book_text = true, scope_label = "The flood", scope_start_page = pageAt(at - 0.09),
            scope_end_page = pageAt(at + 0.09), scope_page_summary = "pp 1–2" })
end
local function never(on)
    local value = on and "never" or true
    W.features({ enable_book_text_extraction = value, enable_highlights_sharing = value, enable_annotations_sharing = value })
end

local full = makeBook("full", "The Ferry Ledger")
S.open(full)
never(false)
for _i, name in ipairs({ "xray", ActionCache.XRAY_CACHE_KEY }) do
    ActionCache.set(full, name, XRAY, 0.30, { model = "none", used_book_text = true, progress_page = pageAt(0.30) })
end
for i, share in ipairs({ 0.20, 0.30, 0.70 }) do
    ActionCache.pushXrayLadderRung(full, { result = XRAY, progress_decimal = share, progress_page = pageAt(share),
        timestamp = os.time() + i, model = "none", used_book_text = true })
end
section(full, 0.50)
for _i, name in ipairs({ "summarize_full_document", ActionCache.SUMMARY_CACHE_KEY }) do
    ActionCache.set(full, name, "The tolls are counted.", 1.0, { model = "none", used_book_text = true })
end
ActionCache.set(full, "analyze_highlights", "You marked the ledger twice.", 0.30, { model = "none", used_highlights = true })
S.ui:handleEvent(Event:new("GotoPage", pageAt(0.50)))
S.settle()
S.closeAll()

-- ── What is on the screen ───────────────────────────────────────────────────
local function title(w)
    w = w or S.top()
    return (tostring(w and (w.title_bar and w.title_bar.title or w.title) or ""):gsub("\n", " / "))
end
local function rows() return table.concat(S.texts(), " | ") end
local function refused() return title():find("which is set to Never", 1, true) ~= nil end
local function xrayShown() return XrayBrowser.menu ~= nil and S.top() == XrayBrowser.menu end
--- Taps `row` of the popup `open` shows and says what came: every row in its own fresh popup
local function walk(label, open, wanted)
    for _i, step in ipairs(wanted) do
        S.closeAll()
        open()
        local path, last = {}, nil
        for part in step[1]:gmatch("[^>]+") do path[#path + 1] = part:match("^%s*(.-)%s*$") end
        for _j, text in ipairs(path) do
            local there
            for _k, t in ipairs(S.texts()) do
                if t == text or text:find("^%^") and tostring(t):find(text) then there = t end
            end
            if not there then
                last = "no row " .. text .. " in: " .. rows()
                break
            end
            S.tap(there, S.top())
        end
        local what = refused() and "refused" or "opens"
        S.check(not last and what == step[2] and (not step[3] or step[3]()),
            label .. ", " .. step[1] .. ": " .. step[2] .. " (" .. (last or title()):sub(1, 110) .. ")")
    end
    S.closeAll()
end
local function run(action_id, popup)
    return function()
        S.plugin:executeBookLevelAction(action_id, nil, nil, popup)
        S.settle()
    end
end

-- ── 1. In the reader ────────────────────────────────────────────────────────
never(true)
run("xray")()
S.check(xrayShown() and not refused(), "1: with the text on Never a tap on X-Ray opens the saved one: " .. title())
S.closeAll()
run("xray", true)()
S.note("1: the X-Ray's popup: " .. rows())
S.shot("xray_popup")
walk("1: the X-Ray's popup", run("xray", true), {
    { "^View X%-Ray", "opens", xrayShown },
    { "^Resume building checkpoints", "refused" },
    { "Extend…", "refused" },
    { "Rebuild…", "refused" },
    { "^Section X%-Rays > ^View \"The flood\"", "opens", xrayShown },
    { "^Section X%-Rays > ^View Section X%-Rays", "opens" },
    { "^Section X%-Rays > Generate Section X-Ray…", "refused" },
    { "^Section X%-Rays > Generate for a section range…", "refused" },
    { "^Versions > ^All versions", "opens" },
    { "X-Ray Settings…", "opens" },
})
run("xray", true)()
S.tap("Link and merge…")
S.note("1: its Link and merge… group: " .. rows())
S.closeAll()
run("summarize_full_document")()
S.check(not refused(), "1: Document Summary opens its popup: " .. rows())
S.shot("summary_popup")
walk("1: Document Summary", run("summarize_full_document"), {
    { "^View Document Summary", "opens" },
    { "New Document Summary…", "refused" },
})
run("analyze_highlights")()
S.check(not refused(), "1: Analyze Notes, its data on Never too: " .. rows())
walk("1: Analyze Notes", run("analyze_highlights"), {
    { "^View Analyze Notes", "opens" },
    { "^Update Analyze Notes", "refused" },
    { "Redo Analyze Notes (complete)", "refused" },
})

-- ── 2. The input window ─────────────────────────────────────────────────────
local function button(text)
    return function()
        S.plugin:onKOAssistantBookChat()
        S.settle()
        if not S.find(text) then S.tap("Show More Actions…") end
        S.tap(text)
    end
end
button("X-Ray")()
S.check(xrayShown(), "2: the input window's X-Ray opens it too: " .. title())
walk("2: Document Summary there", button("Document Summary"), {
    { "^View Document Summary", "opens" },
    { "New Document Summary…", "refused" },
})
walk("2: Analyze Notes there", button("Analyze Notes"), {
    { "^View Analyze Notes", "opens" },
    { "Redo Analyze Notes (complete)", "refused" },
})

-- ── 3. No X-Ray of its own, but something to look at ────────────────────────
S.close()
local part = makeBook("part", "The Lamp Ledger")
S.open(part)
section(part, 0.30)
ActionCache.pushXrayLadderRung(part, { result = XRAY, progress_decimal = 0.70, progress_page = pageAt(0.70),
    timestamp = os.time(), model = "none", used_book_text = true })
S.ui:handleEvent(Event:new("GotoPage", pageAt(0.30)))
S.settle()
S.closeAll()
run("xray")()
S.note("3: a book with a section's X-Ray and a checkpoint: " .. rows())
walk("3: no X-Ray yet", run("xray"), {
    { "Create X-Ray…", "refused" },
    { "^Section X%-Rays > ^View \"The flood\"", "opens", xrayShown },
    { "^Section X%-Rays > Generate Section X-Ray…", "refused" },
    { "^All versions", "opens" },
})

-- ── 4. Nothing saved ────────────────────────────────────────────────────────
S.close()
local none = makeBook("none", "The Blank Ledger")
S.open(none)
S.closeAll()
for _i, id in ipairs({ "xray", "summarize_full_document", "analyze_highlights" }) do
    run(id)()
    S.check(refused(), "4: nothing saved, " .. id .. " is refused at once: " .. title():sub(1, 110))
    S.closeAll()
end

-- ── 5. The file browser ─────────────────────────────────────────────────────
S.close()
S.fileManager(full:match("^(.*)/[^/]*$"))
local function fromFiles(file, book_title, action_id)
    return function()
        S.plugin:executeFileBrowserAction(file, book_title, "A. Fixture", {}, action_id)
        S.settle()
    end
end
walk("5: Analyze Notes from the file browser", fromFiles(full, "The Ferry Ledger", "analyze_highlights"), {
    { "^View Analyze Notes", "opens" },
    { "Redo Analyze Notes (complete)", "refused" },
})
fromFiles(none, "The Blank Ledger", "analyze_highlights")()
S.check(refused(), "5: and a book with nothing saved is refused: " .. title():sub(1, 110))
S.closeAll()

S.check(sent == 0, "nothing was asked of any model (" .. sent .. ")")
S.finish()
