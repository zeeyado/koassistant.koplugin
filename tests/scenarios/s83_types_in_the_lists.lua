--[[
A text's Type in the lists that name it (B973), as KOReader draws them: the emoji before its name in
the Group Hub, the chats by book, a search over the chats and the saved results, and the Type's own
row in the Book Hub.

  1. The Group Hub: one text of each kind, picked or known by its file, each with its emoji.
  2. The Book Hub: its row says the Type and who decides; a tap picks another, the row follows, and
     so does the row of the hub under it.
  3. The chats by book, and the texts a search over them names (rows of two lines).
  4. The saved results. A list of two hundred texts opens the files of the page on the screen alone.
  5. With the icons off every list shows the names alone.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
S.shippedSettings()
S.features({ enable_emoji_icons = true, enable_emoji_panel_icons = false, enable_data_access_indicators = false })
local ActionCache = require("koassistant.artifacts.action_cache")
local BookSettings = require("koassistant.books.book_settings")
local SafeDocSettings = require("koassistant.storage.doc_settings")
local GroupPage = require("koassistant.books.group_page")

local TEXTS = {
    { "Night Boats", "📖" },
    { "Keeping a Lamp", "📃", pick = "own:Sermon" },
    { "On Tolls", "🎒", pick = "textbook" },
    { "The Weight of a Bell", "🔬", more = { identifiers = { "doi:10.5555/bell.7" } } },
    { "Bell Towers", "📰", more = { identifiers = { "wikipedia_en_342342_1261111111" } } },
    { "Winding the Clock", "🛠️", pick = "manual" },
    { "Bells of the North", "🎓", pick = "academic_book" },
}
local paths = {}
for i, t in ipairs(TEXTS) do
    local parts = {}
    for n = 1, 4 do parts[n] = "<h1>Part " .. n .. "</h1><p>" .. ("The keeper trims the wick. "):rep(60) .. "</p>" end
    paths[i] = S.makeEpub(S.BOOKS .. "/Shelf", "text_" .. i, t[1], parts, nil, t.more)
    -- (KOReader knows what a file says of itself once it was opened)
    S.open(paths[i])
    if t.pick then SafeDocSettings.resolve(paths[i], S.ui):saveSetting(BookSettings.KEY_TYPE, t.pick) end
end

-- The rows of the list on the screen in KOReader's own widgets
local function drawn()
    local out = {}
    for _i, row in ipairs(S.top().item_group or {}) do
        if row.entry and type(row.text) == "string" then out[#out + 1] = row.text end
    end
    return out
end
-- Has each text its emoji before `before` and its name?
local function all(what, before, after)
    local rows = drawn()
    for i, t in ipairs(TEXTS) do
        local want, found = t[2] .. " " .. (before and i .. before or "") .. t[1] .. (after or ""), false
        for _j, row in ipairs(rows) do found = found or row == want end
        S.check(found, what .. ": " .. want .. (found and "" or "; there: " .. table.concat(rows, " | ")))
    end
end

-- ── 1. The Group Hub ────────────────────────────────────────────────────────
S.open(paths[1])
local group = W.group("The Tower", "project", paths)
GroupPage.show({ group_id = group.id, plugin = S.plugin, ui = S.ui })
S.settle()
all("1: the Group Hub", ". ")
S.shot("group_hub")

-- ── 2. The Book Hub ─────────────────────────────────────────────────────────
S.tap({ "2%. Keeping a Lamp$" })
local function typeRow()
    for _i, t in ipairs(drawn()) do if t:find("Type: ", 1, true) then return t end end
    return "(no row: " .. table.concat(drawn(), " | ") .. ")"
end
S.check(typeRow() == "📃 Type: Sermon", "2: the Book Hub says the Type: " .. typeRow())
S.shot("book_hub")
S.tap("📃 Type: Sermon")
S.check(S.find("● Sermon") ~= nil and S.find("[For this book]") ~= nil, "2: a tap opens its picker on this text: " .. table.concat(S.texts(), " | "))
S.shot("picker")
S.tap("○ Manual")
S.settle()
S.check(typeRow() == "🛠️ Type: Manual", "2: a pick, and the row follows: " .. typeRow())
S.top().onReturn()
S.settle()
TEXTS[2][2] = "🛠️"
all("2: back on the Group Hub", ". ")
S.closeAll()
require("koassistant.books.book_page").show({ file = paths[4], plugin = S.plugin, ui = S.ui })
S.settle()
S.check(typeRow() == "🔬 Type: Automatic (Paper)", "2: a text its file names: " .. typeRow())
S.closeAll()

-- ── 3. The chats ────────────────────────────────────────────────────────────
local chats = require("koassistant.chat.chat_history_manager"):new()
local function chat(i, title)
    return { id = "chat_" .. i, title = title, timestamp = os.time() - i * 60, model = "a-model", metadata = {}, tags = {},
        document_path = paths[i] or "__GENERAL_CHATS__", book_title = TEXTS[i] and TEXTS[i][1],
        messages = { { role = "user", content = "Who rings it?" }, { role = "assistant", content = "The keeper." } } }
end
for i = 1, #TEXTS do chats:saveChatToDocSettings(i == 1 and S.ui or nil, chat(i, "A question")) end
chats:saveGeneralChat(chat(99, "A bell"))
S.plugin:showChatHistory({ all_books = true })
S.settle()
all("3: the chats", nil, " • A. Fixture")
S.check(table.concat(drawn(), "\n"):find("💬 ", 1, true) ~= nil, "3: the general chats keep theirs")
S.shot("chats")
-- (the page of a search, without the child process that reads the chats)
require("koassistant.chat.chat_history_dialog"):_showFound(S.ui, chats, S.plugin.configuration, {}, { up = function() end }, "bell", false, {})
S.settle()
local found = "\n" .. table.concat(drawn(), "\n") .. "\n"
S.check(found:find("\n🔬 The Weight of a Bell\n", 1, true) ~= nil and found:find("\n📰 Bell Towers\n", 1, true) ~= nil
    and found:find("\n🎓 Bells of the North\n", 1, true) ~= nil, "3: the texts a search names: " .. found:gsub("\n", " | "))
S.shot("found")
S.closeAll()

-- ── 4. The saved results ────────────────────────────────────────────────────
for _i, path in ipairs(paths) do ActionCache.set(path, "recap", "What happened so far.", 0.3, { model = "a-model", used_book_text = true }) end
S.plugin:showArtifactBrowser()
S.settle()
all("4: the saved results", nil, " · A. Fixture")
S.shot("saved_results")
S.closeAll()
local many = {}
for n = 1, 200 do many[n] = { text = "Text " .. n, file = paths[(n - 1) % #paths + 1] } end
local opened, resolve = 0, SafeDocSettings.resolve
SafeDocSettings.resolve = function(...) opened = opened + 1 return resolve(...) end
for n, row in ipairs(many) do many[n] = BookSettings.withTypeEmoji(row, row.file, { ui = S.ui, features = S.plugin.settings:readSetting("features"), enable_emoji = true }) end
local began = require("ui/time").now()
local list = require("ui/widget/menu"):new{ title = "Two hundred", item_table = many, is_borderless = true, is_popout = false }
S.UIManager:show(list)
S.settle()
local took = require("ui/time").to_ms(require("ui/time").now() - began)
local shown = #drawn()
S.check(shown > 5 and opened == shown, "4: of two hundred texts the files of the page alone are read: " .. opened .. " for " .. shown .. " rows, the page in " .. took .. " ms")
SafeDocSettings.resolve = resolve
S.closeAll()

-- ── 5. Without icons ────────────────────────────────────────────────────────
W.features({ enable_emoji_icons = false })
S.plugin:showArtifactBrowser()
S.settle()
local plain = "\n" .. table.concat(drawn(), "\n") .. "\n"
S.check(plain:find("\nKeeping a Lamp · ", 1, true) ~= nil and plain:find("\nBell Towers · ", 1, true) ~= nil, "5: the names alone: " .. plain:gsub("\n", " | "))
S.closeAll()
S.finish()
