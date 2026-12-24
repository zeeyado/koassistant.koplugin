--[[
A look ahead leaves the X-Ray where the reader reads (B917).

A book with X-Ray checkpoints built ahead, spoiler protection on. A reader who jumps to a later
place, turns a page or two there and goes back finds the X-Ray as it was; five page turns in a row
at the new place are reading, the X-Ray moves there and one line says so. The same for a jump over
several checkpoints (more than a quarter of the book), for a book that was closed in the middle of a
look, and for one that opens far past what its X-Ray covers. Nothing is asked of any model: the
checkpoints are put beside the book as a build leaves them.

The rule on numbers: tests/unit/test_reading_place.lua; an imported story guide under the same rule:
tests/unit/test_story_guide_follow.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local Event = require("ui/event")
local ActionCache = require("koassistant.artifacts.action_cache")
local UIManager = S.UIManager

-- every notice shown from here on; the first of them as a picture (S.settle lets its time run out)
local notices, pictured = {}, false
local show = UIManager.show
UIManager.show = function(self, widget, ...)
    local out = show(self, widget, ...)
    if type(widget) == "table" and widget.toast and type(widget.text) == "string" then
        notices[#notices + 1] = widget.text
        if not pictured and widget.text:find("moved with you", 1, true) then
            pictured = true
            UIManager:forceRePaint()
            S.shot("moved_with_the_reader")
        end
    end
    return out
end

local function chapter(n)
    local parts = { "<h2>Chapter " .. n .. "</h2>" }
    for i = 1, 110 do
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

-- A book of its own with an X-Ray up to 20% and checkpoints built at 20, 40, 52, 64, 76 and 100%
local STEPS = { 0.20, 0.40, 0.52, 0.64, 0.76, 1.0 }
local function makeBook(id, title)
    local files = {}
    for n = 1, 10 do files[n] = chapter(n) end
    return S.makeEpub(S.BOOKS .. "/Looks " .. id, id, title, files)
end
local function giveXray(file, total)
    for i, share in ipairs(STEPS) do
        ActionCache.pushXrayLadderRung(file, { result = xray("Checkpoint " .. i), progress_decimal = share,
            progress_page = math.floor(share * total), timestamp = os.time() + i, model = "none", used_book_text = true })
    end
    ActionCache.setXrayCache(file, xray("Checkpoint 1"), STEPS[1], { model = "none", used_book_text = true,
        progress_page = math.floor(STEPS[1] * total) })
end

local ui, doc, file, total
local function pageAt(share) return math.ceil(share * total) end
local function reach() return tonumber(ActionCache.getXrayCache(file).progress_decimal) end
local function turn(n)
    for _i = 1, n or 1 do
        ui.rolling:onGotoViewRel(1)
        S.settle()
    end
end
-- as a tap in the contents: KOReader keeps the place for its way back
local function jump(page)
    ui.link:addCurrentLocationToStack()
    ui:handleEvent(Event:new("GotoPage", page))
    S.settle()
end
local function back()
    ui.link:onGoBackLink()
    S.settle()
end
local function took()
    local out = notices
    notices = {}
    return table.concat(out, " | ")
end
local function openBook(id, title)
    file = makeBook(id, title)
    ui = S.open(file)
    doc = ui.document
    total = doc.info.number_of_pages
    giveXray(file, total)
    S.plugin:_refreshXrayAutoState()
    -- the reader reads at 24%: there by a jump, and on from there
    jump(pageAt(0.24))
    turn(6)
    S.closeAll()
    took()
end

-- ── A look at the next checkpoint's place, and back ─────────────────────────
openBook("look", "The Ferry Ledger, looked ahead")
local home = doc:getCurrentPage()
S.note("the book has " .. total .. " pages; the reader is on page " .. home .. ", the X-Ray reaches " .. reach())
S.check(S.plugin:_xrayPosture() == "track" and reach() == STEPS[1],
    "spoiler protection is on and the X-Ray is up to 20% (the reader at " .. string.format("%.2f", home / total) .. ")")
jump(pageAt(0.41))
turn(1)
S.check(reach() == STEPS[1], "a jump past the next checkpoint (40%) and one page turn there: the X-Ray stays (" .. reach() .. ")")
turn(3)
S.check(reach() == STEPS[1], "four page turns there: it stays (" .. reach() .. ")")
back()
S.check(doc:getCurrentPage() == home, "back on page " .. doc:getCurrentPage())
turn(1)
S.check(reach() == STEPS[1] and took() == "", "and reading on at the old place it is as it was, with no notice")

-- ── Reading on there ────────────────────────────────────────────────────────
jump(pageAt(0.41))
turn(4)
S.check(reach() == STEPS[1], "the same jump, four page turns: not yet")
turn(1)
S.check(reach() == STEPS[2], "the fifth in a row: the X-Ray is at the reader's new place (" .. reach() .. ")")
local said = took()
S.check(said == "X-Ray moved with you to 40%.", "and one line says so: " .. said)

-- ── Page by page over a checkpoint: as ever, without a word ─────────────────
while doc:getCurrentPage() < pageAt(0.52) - 1 do turn(1) end
S.check(reach() == STEPS[2], "before the next one (52%) nothing moves")
turn(2)
S.check(reach() == STEPS[3] and took() == "", "read up to it, it installs without a notice (" .. reach() .. ")")

-- ── A jump over two checkpoints, by more than a quarter of the book ─────────
jump(pageAt(0.80))
turn(4)
S.check(reach() == STEPS[3], "a jump from 52% to 80%, four page turns: the X-Ray stays")
turn(1)
S.check(reach() == STEPS[5], "the fifth: it is there, over two checkpoints (" .. reach() .. ")")
S.check(took() == "X-Ray moved with you to 76%.", "and says so")
S.close()

-- ── Closed in the middle of a look ──────────────────────────────────────────
openBook("closed", "The Ferry Ledger, closed in a look")
jump(pageAt(0.41))
turn(1)
S.close()
ui = S.open(file)
doc = ui.document
S.check(doc:getCurrentPage() > pageAt(0.40), "the book closed at the later place opens there (page " .. doc:getCurrentPage() .. ")")
S.check(reach() == STEPS[1], "and its X-Ray is still the one of the place that was read (" .. reach() .. ")")
turn(1)
S.check(reach() == STEPS[1], "one page turn: still")
-- by hand it moves at once, whatever was turned
S.check(S.plugin:_fireXrayLadderPromotion({ manual = true }) == true and reach() == STEPS[2],
    "asked for from the X-Ray's menu it comes at once (" .. reach() .. ")")
took()
S.close()

-- ── A book that opens far past what its X-Ray covers ────────────────────────
openBook("far", "The Ferry Ledger, read elsewhere")
jump(pageAt(0.80))
require("koassistant.xray.xray_auto").readsHere(file) -- as after a restart: nothing is known of a jump
S.close()
local asked = 0
ui = S.open(file)
doc = ui.document
local fire = S.plugin._fireXrayLadderPromotion
S.plugin._fireXrayLadderPromotion = function(...) asked = asked + 1 return fire(...) end
S.check(reach() == STEPS[1], "opened at 80% with an X-Ray up to 20%: it stays (" .. reach() .. ")")
turn(4)
S.check(reach() == STEPS[1] and asked == 0, "four page turns: it stays, and no page turn tried in vain (" .. asked .. ")")
turn(1)
S.check(reach() == STEPS[5] and took() == "X-Ray moved with you to 76%.",
    "the fifth: it is at the reader's place, and says so (" .. reach() .. ")")
S.close()

UIManager.show = show
S.finish()
