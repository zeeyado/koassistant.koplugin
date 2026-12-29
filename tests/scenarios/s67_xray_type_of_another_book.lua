--[[
The Type picked for a book: the offer to build its X-Ray again, and who gets it (B442, B973).

What a text is decides what a NEW X-Ray of it holds, so a pick that asks for another one than the
open book has offers to build it again. The offer read the type at a place where it never was, so
nobody ever saw it, and the form's greyed Type of an X-Ray that is only extended said "Auto"
whatever it was built as. Asked for another book (its Book Settings, reached over the group's page)
or for a whole group, it would have been about the open book, which nothing was picked for. By the
taps a reader makes, over the row in the X-Ray's settings:

  1. The open book's own Book Settings: the offer names what the X-Ray was built as and what it
     would become; "Rebuild…" opens the form with that Type; a pick of the one it has asks nothing.
  2. Extending it: the form's greyed Type is the X-Ray's own.
  3. Another volume's Book Settings, over the group's page: the pick is that book's, no offer.
  4. The group's own settings: the pick is the group's, no offer.
  5. An imported story guide, which nothing rebuilds: no offer.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_emoji_panel_icons = false })
local ActionCache = require("koassistant.artifacts.action_cache")
local BookGroups = require("koassistant.books.book_groups")
local BookSettings = require("koassistant.books.book_settings")

local function list() return table.concat(S.texts(), " | ") end
local function says()
    local out, seen = {}, {}
    local function walk(w, depth)
        if type(w) ~= "table" or seen[w] or depth > 30 then return end
        seen[w] = true
        if type(w.text) == "string" then out[#out + 1] = w.text end
        for i = 1, #w do walk(w[i], depth + 1) end
    end
    walk(S.top(), 0)
    return table.concat(out, " | ")
end
local OFFER = "This book's X-Ray was built as"
local function asked() return says():find(OFFER, 1, true) ~= nil end
local FICTION = '{"type":"fiction","characters":[{"name":"Hesper Dunn","role":"pilot","description":"Steers."}],'
    .. '"locations":[],"themes":[],"lexicon":[],"timeline":[],"current_state":{"summary":"At sea."}}'

local first, second = S.book("Mock Series 1"), S.book("Mock Series 2")
S.open(first)
-- (built to 10% as an X-Ray that goes on from there: the book is open at 17%)
ActionCache.setXrayCache(first, FICTION, 0.1, { model = "test", used_book_text = true })
ActionCache.set(first, "xray", FICTION, 0.1, { model = "test", used_book_text = true })
S.check(ActionCache.parsedXrayFor(first).data.type == "fiction", "(the open book has an X-Ray of the type Fiction)")

-- ── 1. The open book's own settings ─────────────────────────────────────────
-- (a book's X-Ray row opens X-Ray Settings, with the Type on its page New X-Rays; a group's its own rows)
local function pickType(option)
    S.tap({ "^X%-Ray" })
    if S.find("New X-Rays…") then S.tap("New X-Rays…") end
    S.tap({ "^Type: " })
    S.tap({ option })
    S.settle()
end
BookSettings.show({ plugin = S.plugin, ui = S.ui })
S.settle()
pickType("Nonfiction$")
S.shot("offer")
S.check(says():find(OFFER .. " Fiction. Rebuild it as Nonfiction?", 1, true) ~= nil,
    "1: the open book's own pick offers its rebuild: " .. says():sub(1, 160))
if asked() then
    S.tap("Rebuild…")
    S.settle()
    S.shot("form")
    S.check(S.find("Rebuild") ~= nil and S.find("Type: Nonfiction ▾") ~= nil,
        "1: and its answer is the form of a rebuild, with that Type: " .. list():sub(1, 400))
    S.tap("Cancel")
end
S.closeAll()
BookSettings.show({ plugin = S.plugin, ui = S.ui })
S.settle()
pickType("Fiction$")
S.check(not asked(), "1: a pick of the type it was built as asks nothing: " .. says():sub(1, 120))
S.closeAll()

-- ── 2. Its form when it is updated ──────────────────────────────────────────
W.bookDS(first):saveSetting(BookSettings.KEY_TYPE, nil)
local action = S.plugin.action_service:getAction("book", "xray")
S.plugin:_showXrayCreationChooser(action, "xray", function() end)
S.settle()
S.shot("extend")
S.check(S.find("Update") ~= nil, "2: (the form updates it: " .. list():sub(1, 200) .. ")")
S.check(S.find("Type: Fiction ▾") ~= nil, "2: its greyed Type is what the X-Ray was built as: " .. list())
S.closeAll()

-- ── 3. Another volume's settings ────────────────────────────────────────────
S.plugin:openGroupHubFor(first)
S.settle()
S.tap({ "Mock Series 2" })
S.settle()
S.tap("Open it")   -- (a later volume asks before its page opens)
S.settle()
S.note("3: the second volume's page: " .. list())
S.tap({ "^Book Settings" })
W.bookDS(first):saveSetting(BookSettings.KEY_TYPE, "nonfiction")
pickType("Paper$")
S.shot("another_book")
S.check(W.bookDS(second):readSetting(BookSettings.KEY_TYPE) == "paper", "3: the pick is the second volume's")
S.check(not asked(), "3: and nothing is asked about the open book: " .. says():sub(1, 160))
S.closeAll()

-- ── 4. The group's settings ─────────────────────────────────────────────────
local group = BookGroups.groupsFor(first)[1]
require("koassistant.books.group_settings").show({ group_id = group.id, plugin = S.plugin, ui = S.ui })
S.settle()
pickType("Paper$")
S.shot("group")
S.check(BookGroups.byId(group.id).settings[BookSettings.KEY_TYPE] == "paper", "4: the pick is the group's")
S.check(not asked(), "4: and nothing is asked about the open book: " .. says():sub(1, 160))
S.closeAll()

-- ── 5. A story guide ────────────────────────────────────────────────────────
ActionCache.setXrayCache(first, FICTION, 0.4, { model = "test", producer = ActionCache.STORY_GUIDE })
W.bookDS(first):saveSetting(BookSettings.KEY_TYPE, nil)
BookSettings.show({ plugin = S.plugin, ui = S.ui })
S.settle()
pickType("Nonfiction$")
S.check(ActionCache.isStoryGuide(ActionCache.getXrayCache(first)) and not asked(),
    "5: an imported story guide is never offered a rebuild: " .. says():sub(1, 120))
S.finish()
