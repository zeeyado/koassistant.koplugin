--[[
When an X-Ray's checkpoints begin with the introduction (B664).

The introduction is a first request of its own: the premise alone, safe to open at any place, and
all there is to open while no checkpoint has been reached. It is made only for a reader who needs
it: the X-Ray follows their place (spoiler protection on, or the book's own pick) and the first
checkpoint of the plan lies ahead of them. A reader some way into the book gets their first
checkpoint at once, one request fewer; with protection off the newest checkpoint opens whatever it
reaches.

At several places of one book, for a new X-Ray and for a rebuild: the number in the form's row, the
sentence of the confirm, the confirm of building as you read, and what the build then begins with
all say the same. Then the first request itself, as it goes out, and what the reader has to open
once it is answered.

The rule on numbers: tests/unit/test_xray_auto.lua (wantsIntro, introAfterSkip).
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local Event = require("ui/event")
local ActionCache = require("koassistant.artifacts.action_cache")
local BookSettings = require("koassistant.books.book_settings")
local XrayAuto = require("koassistant.xray.xray_auto")

local INTRO_WORDS = "INTRODUCTORY X-RAY"

-- Ten chapters, the first longer and the last shorter, so that the chapters end a little after the
-- checkpoints' own places (20, 40, ...): the plan moves each to its chapter's end
local function chapter(n, lines)
    local parts = { "<h2>Chapter " .. n .. "</h2>" }
    for i = 1, lines do
        parts[#parts + 1] = "<p>Ilse Marrow put the toll ledger on the table and looked at the lamp for a long moment. "
            .. "The road below the ferry had flooded again, and nobody in the house wanted to say so first. This is line "
            .. i .. " of chapter " .. n .. ".</p>"
    end
    return table.concat(parts, "\n")
end
local files = {}
for n = 1, 10 do files[n] = chapter(n, n == 1 and 136 or n == 10 and 84 or 110) end
local file = S.makeEpub(S.BOOKS .. "/Introductions", "introductions", "The Ferry Ledger, from the start", files)

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic } })
local ui = S.open(file)
W.features({ enable_book_text_extraction = true })
local total = ui.document.info.number_of_pages
local ds = S.plugin:_openBookDS()
ds:saveSetting(BookSettings.KEY_XRAY_SPACING, 0.20)
S.closeAll()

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
    -- a cancelled request answers too, as the real one does
    if type(cfg._register_cancel) == "function" then
        cfg._register_cancel(function() callback(false, nil, "Request cancelled by user.") end)
    end
end

local function place() return ui.document:getCurrentPage() / total end
local function goTo(share)
    ui:handleEvent(Event:new("GotoPage", math.floor(share * total + 0.5)))
    S.settle()
    S.closeAll()
end
local function xray(name)
    return '{"type":"fiction","characters":[{"name":"' .. name .. '","role":"Keeper","description":"Keeps the '
        .. 'ledger."}],"locations":[],"themes":[],"lexicon":[],"timeline":[{"event":"The flood","chapter":"Chapter 1",'
        .. '"significance":"It starts."}],"current_state":{"summary":"The road is flooded."}}'
end
-- The book as it is before a case: no X-Ray, or one that reaches 22% with a checkpoint built ahead
-- (kept under both names the plugin keeps it under)
local function clean(with_xray)
    ActionCache.clear(file, "xray")
    ActionCache.clear(file, ActionCache.XRAY_CACHE_KEY)
    ActionCache.clearXrayLadder(file)
    ds:delSetting(BookSettings.KEY_XRAY_AUTO)
    if with_xray then
        for i, share in ipairs({ 0.22, 0.42 }) do
            ActionCache.pushXrayLadderRung(file, { result = xray("Checkpoint " .. i), progress_decimal = share,
                progress_page = math.floor(share * total), timestamp = os.time() + i, model = "none", used_book_text = true })
        end
        for _i, name in ipairs({ "xray", ActionCache.XRAY_CACHE_KEY }) do
            ActionCache.set(file, name, xray("Checkpoint 1"), 0.22,
                { model = "none", used_book_text = true, progress_page = math.floor(0.22 * total) })
        end
    end
    S.plugin:_refreshXrayAutoState()
end

-- The form on the whole book, by the X-Ray action's own button (a gesture, a menu row)
local function openForm(rebuild)
    S.plugin:executeBookLevelAction("xray", nil, nil, true)
    S.settle()
    S.tap(rebuild and "Rebuild…" or "Create X-Ray…")
    S.tap("The whole book")
end
local function row(pattern)
    for _i, t in ipairs(S.texts()) do if t:find(pattern) then return t end end
end
local function title() return tostring(S.top().title or S.top().text) end

-- What a build begins with: held at its first step
local held
local function hold() held = true S.plugin._fireXrayLadderRung = function() end end
local function release() held = nil S.plugin._fireXrayLadderRung = nil end
local function begun()
    local b = XrayAuto.ladderBuild()
    local out = b and { total = b.total, intro = b.intro_pending == true, first = b.rungs[1], n = #b.rungs } or {}
    XrayAuto.endLadderBuild()
    return out
end

--- One place, one kind of build: the form, both confirms and both builds
local function case(share, want, o)
    o = o or {}
    clean()
    goTo(share)
    clean(o.rebuild)
    local what = string.format("%s, %s%s", o.who or "protection on", o.rebuild and "a rebuild " or "",
        string.format("at %.0f%%", place() * 100))
    hold()
    -- in checkpoints, now
    openForm(o.rebuild)
    local shown = tonumber((row("^In checkpoints, now") or ""):match("%((%d+) background step"))
    S.tap({ "^In checkpoints, now" })
    S.tap(o.rebuild and "Rebuild" or "Create")
    local said = title()
    local intro_said = tonumber(said:match("An introduction is generated first %((%d+) requests in total%)"))
    -- (a rebuild's confirm counts the old checkpoints first, in its own sentence)
    local points = tonumber(said:match("\n(%d+) checkpoints"))
    if o.shot then S.shot(o.shot) end
    S.tap("Build")
    S.settle()
    local b = begun()
    S.check(b.intro == want and (intro_said ~= nil) == want,
        what .. ": " .. (want and "an introduction first" or "no introduction")
        .. " (the first checkpoint at " .. tostring(b.first) .. ")")
    S.check(shown == b.total and points == b.n and (not want or intro_said == b.total),
        what .. string.format(": the form says %s, the confirm %s checkpoints%s, the build makes %s requests",
            tostring(shown), tostring(points), intro_said and (" and " .. intro_said .. " requests") or "", tostring(b.total)))
    S.closeAll()
    -- in checkpoints, as I read
    openForm(o.rebuild)
    S.tap({ "^In checkpoints, as I read" })
    S.tap(o.rebuild and "Rebuild" or "Create")
    said = title()
    local now = tonumber(said:match("Requests needed now: (%d+)"))
    local named = said:find("A spoiler-free introduction comes first.", 1, true) ~= nil
    if o.shot then S.shot(o.shot .. "_as_you_read") end
    S.tap("Start")
    S.settle()
    b = begun()
    S.check(b.intro == want and named == want and now == b.total,
        what .. string.format(", as I read: %s introduction, %s requests now, the build makes %s",
            named and "an" or "no", tostring(now), tostring(b.total)))
    S.closeAll()
    release()
end

S.note("the book has " .. total .. " pages; its chapters end at "
    .. table.concat((function()
        local out = {}
        for i, b in ipairs(S.plugin:_ladderChapterBoundaries() or {}) do out[i] = string.format("%.0f%%", b.ratio * 100) end
        return out
    end)(), ", "))

-- ── Protection on ───────────────────────────────────────────────────────────
S.check(S.plugin:_xrayPosture() == "track" and S.plugin:_xrayFollowsPlace(), "spoiler protection is on")
case(0.01, true, { shot = "at_the_start" })
case(0.06, true)
-- the checkpoint's own place (20%) is behind the reader, its chapter's end is not
case(0.21, true)
case(0.15, false)
case(0.28, false, { shot = "further_on" })
case(0.50, false)
-- a rebuild: the first checkpoint at the reader's place wherever there is enough text before it
case(0.01, true, { rebuild = true })
case(0.06, false, { rebuild = true })
case(0.50, false, { rebuild = true })

-- ── Protection off: every checkpoint can be opened ──────────────────────────
ds:saveSetting(BookSettings.KEY_SPOILER_FREE, false)
S.check(S.plugin:_xrayPosture() == "full" and not S.plugin:_xrayFollowsPlace(), "spoiler protection is off")
case(0.01, false, { who = "protection off" })
case(0.50, false, { who = "protection off" })
case(0.01, false, { who = "protection off", rebuild = true })
-- … unless the book's X-Ray is set to follow the reader's place
ds:saveSetting(BookSettings.KEY_XRAY_PROMOTION, "position")
S.check(S.plugin:_xrayFollowsPlace(), "protection off, X-Ray updates on Follow my position")
case(0.01, true, { who = "protection off, following the place" })
case(0.28, false, { who = "protection off, following the place" })
ds:delSetting(BookSettings.KEY_SPOILER_FREE)
ds:delSetting(BookSettings.KEY_XRAY_PROMOTION)

-- ── The first request as it goes out, and what it leaves to open ────────────
local function firstAnswer(share)
    clean()
    goTo(share)
    sent = {}
    openForm()
    S.tap({ "^In checkpoints, now" })
    S.tap("Create")
    S.tap("Build")
    S.settle(3)
    local asked = sent[1]
    S.check(#sent == 1 and type(waiting) == "function", string.format("at %.0f%%: one request is on its way", place() * 100))
    waiting(true, xray("Ilse Marrow"), nil, nil, {})
    S.settle(4)
    local live = ActionCache.get(file, "xray")
    S.plugin:_cancelXrayLadderBuild()
    S.settle()
    S.closeAll()
    return asked or "", live or {}
end
do
    local asked, live = firstAnswer(0.01)
    S.check(asked:find(INTRO_WORDS, 1, true) and live.intro == true and (tonumber(live.progress_decimal) or 0) < 0.01,
        "at the start of the book the first request asks for the introduction, and that is what the reader can open")
    asked, live = firstAnswer(0.28)
    S.check(not asked:find(INTRO_WORDS, 1, true) and not live.intro
            and math.abs((tonumber(live.progress_decimal) or 0) - 0.22) < 0.02,
        "at 28% the first request makes the first checkpoint, and the reader can open it at once (it reaches "
        .. tostring(live.progress_decimal) .. ")")
end

S.check(held == nil, "(no build is held any more)")
S.finish()
