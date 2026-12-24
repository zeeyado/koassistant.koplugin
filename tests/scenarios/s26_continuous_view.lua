--[[
What follows page turns, in KOReader's continuous view (B1002).

While a reflowable book scrolls, KOReader says where the reader is with PosUpdate and never sends
PageUpdate. Here a book made for it is read on with KOReader's own page steps, once in page view (the
control) and once in the continuous view: the X-Ray checkpoint that waits ahead is installed as the
reader passes it, and the quiz is offered at a chapter's end. In the continuous view the reader may
also drag the text with a finger: the quiz's question waits until the finger is up (a window shown in the
middle of a drag takes the finger's release: KOReader's scroll then never ends, and the next drag
jumps back by the length of this one; a PDF that scrolls had that before).

The handlers on stand-ins: tests/unit/test_continuous_view.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local time = require("ui/time")
local ActionCache = require("koassistant.artifacts.action_cache")
local UIManager = S.UIManager
S.features({ enable_chapter_quiz = true, quiz_min_chapter_pages = 0, quiz_min_chapter_time = 0 })

local function chapter(n)
    local parts = { "<h2>Chapter " .. n .. "</h2>" }
    for i = 1, 14 do
        parts[#parts + 1] = "<p>Ilse Marrow put the toll ledger on the table and looked at the lamp for a long moment. "
            .. "The road below the ferry had flooded again, and nobody in the house wanted to say so first. This is line "
            .. i .. " of chapter " .. n .. ".</p>"
    end
    return table.concat(parts, "\n")
end

local function xray(name)
    return '{"type": "fiction", "characters": [{"name": "' .. name .. '", "role": "Keeper", "description": "Keeps the '
        .. 'ledger."}], "locations": [], "themes": [], "lexicon": [], "timeline": [], '
        .. '"current_state": {"summary": "The road is flooded."}}'
end

-- The quiz's question when it is on top, and the chapter it names
local function question()
    local top = S.top()
    return top ~= S.ui and type(top.text) == "string" and top.text:match("^End of: ([^\n]+)") or nil
end

-- KOReader's glide after the finger, and what waits for it, each at its own pace (S.settle runs every
-- waiting task at once, whatever its time)
local function inRealTime(cond, seconds)
    local ffi = require("ffi")
    pcall(ffi.cdef, "int usleep(unsigned int usec);")
    for _i = 1, seconds * 50 do
        UIManager:setInputTimeout(0)
        UIManager:handleInput()
        if cond() then return true end
        ffi.C.usleep(20000)
    end
    return false
end

-- Turn or scroll on by whole screens, a step at a time; stops where `stop` says
local function readOn(ui, steps, stop)
    for _i = 1, steps do
        ui.rolling:onGotoViewRel(1)
        S.settle()
        UIManager:forceRePaint()
        if stop and stop() then return end
    end
end

for _i, view in ipairs({ "page", "scroll" }) do
    local what = view == "page" and "page view" or "the continuous view"
    local id = "read_in_" .. view
    local files = {}
    for n = 1, 8 do files[n] = chapter(n) end
    local file = S.makeEpub(S.BOOKS .. "/Views " .. view, id, "The Ferry Ledger, " .. view, files)
    local ui = S.open(file)
    local doc = ui.document
    if view == "scroll" then
        doc.configurable.view_mode = 1
        ui:handleEvent(Event:new("SetViewMode", "scroll"))
        S.settle()
        UIManager:forceRePaint()
    end
    local total = doc.info.number_of_pages
    local starts = {}
    for _j, entry in ipairs(ui.toc.toc) do starts[#starts + 1] = entry.page end
    S.note(what .. ": " .. total .. " pages, chapters at " .. table.concat(starts, ", "))

    -- An X-Ray up to chapter 2, and the checkpoint built ahead of it, up to chapter 4
    local now, ahead = starts[2] / total, starts[4] / total
    ActionCache.setXrayCache(file, xray("Ilse Marrow"), now, { model = "none", used_book_text = true, progress_page = starts[2] })
    ActionCache.pushXrayLadderRung(file, { result = xray("Tam Reddick"), progress_decimal = ahead,
        progress_page = starts[4], timestamp = os.time() + 1, model = "none", used_book_text = true })
    S.plugin:_refreshXrayAutoState()
    local function installed()
        return tonumber(ActionCache.getXrayCache(file).progress_decimal) > now + 0.01
    end

    -- ── The checkpoint ──────────────────────────────────────────────────────
    -- (read to, page by page: a jump there would be a look until five pages were turned; B917)
    readOn(ui, 60, function()
        S.closeAll()
        return doc:getCurrentPage() >= starts[3]
    end)
    local seen = {}
    readOn(ui, 12, function()
        local q = question()
        if q then seen[#seen + 1] = q end
        S.closeAll()
        return doc:getCurrentPage() >= starts[4] + 1
    end)
    local at = doc:getCurrentPage()
    S.check(installed(), what .. ": the checkpoint up to page " .. starts[4] .. " is installed once the reader is past it (page "
        .. at .. ")")
    -- ── The quiz at a chapter's end ─────────────────────────────────────────
    S.check(#seen == 1 and seen[1] == ui.toc.toc[3].title, what .. ": the quiz is offered once, at the end of the chapter that was read ("
        .. table.concat(seen, ", ") .. ")")

    -- ── With the finger ─────────────────────────────────────────────────────
    if view == "scroll" then
        local w, h = S.Screen:getWidth(), S.Screen:getHeight()
        local finger = { x = math.floor(w / 2), y = math.floor(h * 0.6) }
        local moved, clock = 0, time.now()
        local function send(kind, dy)
            moved = moved + (dy or 0)
            clock = clock + time.s(1)
            UIManager:sendEvent(Event:new("Gesture", { ges = kind, direction = "north", distance = moved,
                relative = Geom:new{ x = 0, y = -moved, w = 0, h = 0 }, time = clock,
                pos = Geom:new{ x = finger.x, y = finger.y, w = 0, h = 0 } }))
        end
        -- the end of chapter 5 a third of a screen below the screen's top
        ui.rolling:onGotoXPointer(ui.toc.toc[6].xpointer)
        ui.rolling:_gotoPos(ui.rolling.current_pos - math.floor(h / 3))
        S.settle()
        S.closeAll()
        S.check(doc:getCurrentPage() < starts[6], "the finger goes down on page " .. doc:getCurrentPage()
            .. ", before chapter 6 at page " .. starts[6])
        for _j = 1, 8 do send("pan", math.floor(h / 16)) end
        S.check(doc:getCurrentPage() >= starts[6], "the text follows it into chapter 6 (page " .. doc:getCurrentPage() .. ")")
        S.settle()
        S.check(not question(), "while the finger moves the text nothing is asked")
        for _j = 1, 2 do send("pan", math.floor(h / 16)) end
        send("pan_release")
        inRealTime(question, 8)
        S.check(question() == ui.toc.toc[5].title, "the finger is up: the quiz is offered (" .. tostring(question()) .. ")")
        S.check(inRealTime(function() return not UIManager.currently_scrolling end, 8), "and KOReader's scroll ends, its glide too")
        S.shot("after_the_drag")
        S.closeAll()
        -- the next drag starts from where the text stands
        local before = ui.rolling.current_pos
        moved = 0
        send("pan", 20)
        send("pan", 20)
        S.check(math.abs(ui.rolling.current_pos - before) <= 40, "the next drag starts from where the text stands (moved by "
            .. (ui.rolling.current_pos - before) .. " for 40)")
        send("pan_release")
        S.settle()
    end
    S.close()
end

S.finish()
