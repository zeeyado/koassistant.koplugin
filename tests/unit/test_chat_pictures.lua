--[[
The pictures of a chat about a book, kept with it and shown again (B085):
koassistant/chat/chat_pictures.lua with the store that writes a book's chats and
the conversation that saves one. The files are real ones in a scratch folder.

- what is remembered by its place on the page, what is kept beside the book, and
  what is neither (a whole page, a picture whose words are the answer, a picture
  of another book, a chat about no book)
- a picture goes with the last chat that holds it, whoever deletes the chat
- how much one book keeps
- a broken file and a write that fails lose no chat
- back into memory in another session: from the kept file or from the book's
- a conversation saved, opened again, sent on and saved again

Run: lua tests/unit/test_chat_pictures.lua  (or lua tests/run_tests.lua --unit)
]]

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

--------------------------------------------------------------------------------
-- KOReader's part, on real files
--------------------------------------------------------------------------------

-- One Lua process runs every test file: what stands in here is taken off again,
-- and the plugin's modules loaded around it with it.
local loaded_before = {}
for name, mod in pairs(package.loaded) do
    if name:match("^koassistant%.") then loaded_before[name] = mod end
end
for name in pairs(loaded_before) do package.loaded[name] = nil end
local stood_in = {}
local function standIn(name, value)
    stood_in[#stood_in + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
    return value
end

local DIR = os.tmpname()
os.remove(DIR)
local function sh(command) return assert(os.execute(command)) end
sh("mkdir -p '" .. DIR .. "'")

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end
local function writeFile(path, s)
    local f = assert(io.open(path, "wb"))
    f:write(s)
    f:close()
end

-- (every write counts as a later one: a second is too coarse for a test)
local written = {}
standIn("libs/libkoreader-lfs", {
    attributes = function(path, what)
        local s = readFile(path)
        if not s then return nil end
        local attr = { mode = "file", size = #s, modification = written[path] or 1 }
        if what then return attr[what] end
        return attr
    end,
})
local renames, rename = 0, os.rename
os.rename = function(from, to)  -- luacheck: ignore 122
    -- (the pictures' file alone: the chats are written the same way)
    if to:find("koassistant_chat_pictures.lua", 1, true) then renames = renames + 1 end
    written[to] = (written[to] or 1) + 1
    return rename(from, to)
end

local paths_made = true
standIn("util", { makePath = function(path) if paths_made then sh("mkdir -p '" .. path .. "'") end end })
standIn("datastorage", { getDataDir = function() return DIR end, getSettingsDir = function() return DIR end })

local function serialized(v)
    if type(v) == "table" then
        local out = {}
        for k, x in pairs(v) do out[#out + 1] = "[" .. serialized(k) .. "] = " .. serialized(x) end
        return "{ " .. table.concat(out, ", ") .. " }"
    end
    return type(v) == "string" and string.format("%q", v) or tostring(v)
end
local LuaSettings = {}
LuaSettings.__index = LuaSettings
function LuaSettings.open(_class, path)
    local ok, data = pcall(dofile, path)
    return setmetatable({ file = path, data = ok and type(data) == "table" and data or {} }, LuaSettings)
end
function LuaSettings:readSetting(key, default)
    if self.data[key] == nil then return default end
    return self.data[key]
end
function LuaSettings:saveSetting(key, value) self.data[key] = value return self end
function LuaSettings:delSetting(key) self.data[key] = nil return self end
function LuaSettings:has(key) return self.data[key] ~= nil end
function LuaSettings:flush() writeFile(self.file, "return " .. serialized(self.data)) return self end
standIn("luasettings", LuaSettings)
local DocSettings = setmetatable({ getSidecarDir = function(_class, path, location)
    return (location == "dir" and path:gsub("/([^/]+)$", "/central-%1") or path):gsub("%.%w+$", "") .. ".sdr"
end }, { __index = LuaSettings })
DocSettings.__index = DocSettings
standIn("docsettings", DocSettings)

local g, saved_g = {}, rawget(_G, "G_reader_settings")
_G.G_reader_settings = {
    readSetting = function(_s, k, d) if g[k] == nil then return d end return g[k] end,
    saveSetting = function(_s, k, v) g[k] = v end, flush = function() end,
}

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
standIn("mime", {
    b64 = function(data)
        local out = {}
        for i = 1, #data, 3 do
            local a, b, c = data:byte(i, i + 2)
            local n = a * 65536 + (b or 0) * 256 + (c or 0)
            local function at(shift)
                local k = math.floor(n / shift) % 64
                return ALPHABET:sub(k + 1, k + 1)
            end
            out[#out + 1] = at(262144) .. at(4096) .. (b and at(64) or "=") .. (c and at(1) or "=")
        end
        return table.concat(out), ""
    end,
    unb64 = function(text)
        local out = {}
        for i = 1, #text, 4 do
            local n, missing = 0, 0
            for j = i, i + 3 do
                local letter = text:sub(j, j)
                if letter == "=" then missing = missing + 1 end
                n = n * 64 + (letter ~= "=" and ALPHABET:find(letter, 1, true) - 1 or 0)
            end
            local three = string.char(math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
            out[#out + 1] = three:sub(1, 3 - missing)
        end
        return table.concat(out), ""
    end,
})

-- The page drawn again (page_capture.lua's own tests are test_page_picker's)
local again = {}
standIn("koassistant.ui.page_capture", { again = function(at, path, ui)
    again[#again + 1] = { at = at, path = path, ui = ui }
    if at.of ~= 40 then return nil end
    return "drawn again", "image/jpeg", 300, 200
end })

local Pictures = require("koassistant.request.pictures")
local ChatPictures = require("koassistant.chat.chat_pictures")
local BookStore = require("koassistant.storage.book_store")
local MessageHistory = require("koassistant.request.message_history")
local Manager = require("koassistant.chat.chat_history_manager")

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

-- Bytes that would be trouble anywhere but in base64
local DATA = "\137PNG\r\n\26\n\0\"%1%%\\]]\255\254 picture"
local BOOK, OTHER = DIR .. "/story.epub", DIR .. "/other.epub"
local KEPT = DIR .. "/story.sdr/koassistant_chat_pictures.lua"

local function picture(more)
    local p = { data = DATA, mime = "image/png", w = 30, h = 20, kind = "area", page = "12", book = BOOK }
    for k, v in pairs(more or {}) do p[k] = v end
    return assert(Pictures.add(p))
end
local PLACE = { page = 12, of = 40, x0 = 0.125, y0 = 0.25, x1 = 0.5, y1 = 0.75 }

local function reset()
    sh("rm -rf '" .. DIR .. "'/*.sdr '" .. DIR .. "'/*.lua")
    writeFile(BOOK, "a book")
    writeFile(OTHER, "another")
    BookStore.invalidate(BOOK)
    Pictures._reset()
    ChatPictures._forget()
    g, again, renames, written, paths_made = {}, {}, 0, {}, true
end
-- KOReader closed and started again: the pictures of the session are gone
local function restart()
    Pictures._reset()
    ChatPictures._forget()
    BookStore.invalidate(BOOK)
end

-- The messages of a chat that began with a picture as its passage
local function asked(record, answer)
    return {
        { role = "system", content = "Be brief." },
        { role = "user", content = "Explain [the attached picture]", is_context = true, pictures = { record } },
        { role = "assistant", content = answer or "It shows a house." },
    }
end
local function keptIn(file)
    local stored = readFile(file) and dofile(file) or {}
    local n = 0
    for _id in pairs(stored) do n = n + 1 end
    return n, stored
end

print("")
print(string.rep("=", 50))
print("  The pictures of a chat, kept with it (B085)")
print(string.rep("=", 50))

--------------------------------------------------------------------------------
print("\n  [what a saved chat has of its pictures]")

TestRunner:test("a picture the book's file can draw again: its place, nothing stored", function()
    reset()
    local record = picture{ at = PLACE }
    local messages = asked(record)
    local out = ChatPictures.forSaving(BOOK, "c1", messages, "explain")
    local saved = out[2].pictures[1]
    TestRunner:assertEqual(saved.at.page .. " of " .. saved.at.of .. " " .. saved.at.x0, "12 of 40 0.125")
    TestRunner:assertEqual(saved.kept, false)
    TestRunner:assertEqual(readFile(KEPT), nil, "no file beside the book")
    TestRunner:assertTrue(record.kept == nil and messages[2].pictures[1] == record, "the conversation's own is as it was")
    TestRunner:assertTrue(out[1] == messages[1] and out[3] == messages[3], "the other messages are the same ones")
    -- a whole page too: it is a few numbers
    out = ChatPictures.forSaving(BOOK, "c1", asked(picture{ kind = "page", at = { page = 3, of = 40, x0 = 0, y0 = 0, x1 = 1, y1 = 1 } }))
    TestRunner:assertEqual(out[2].pictures[1].at.page, 3)
    TestRunner:assertEqual(readFile(KEPT), nil)
end)

TestRunner:test("a part of a flowing page and a picture in the book: kept beside the book, once", function()
    reset()
    local part, item = picture(), picture{ kind = "item", data = DATA .. "2", mime = "image/jpeg" }
    local messages = asked(part)
    messages[#messages + 1] = { role = "user", content = "[Attached]", is_context = true, pictures = { item } }
    messages[#messages + 1] = { role = "user", content = "And this?" }
    local out = ChatPictures.forSaving(BOOK, "c1", messages, "explain")
    TestRunner:assertTrue(out[2].pictures[1].kept == true and out[4].pictures[1].kept == true)
    TestRunner:assertTrue(part.kept == nil and item.kept == nil)
    local n, stored = keptIn(KEPT)
    TestRunner:assertEqual(n, 2)
    TestRunner:assertEqual((package.loaded["mime"].unb64(stored[part.id].data)), DATA, "byte for byte")
    TestRunner:assertEqual(stored[item.id].mime, "image/jpeg")
    TestRunner:assertTrue(stored[part.id].chats.c1 and stored[part.id].when > 1700000000)
    TestRunner:assertEqual(readFile(KEPT .. ".tmp"), nil, "nothing left over")
    -- the chat is saved after every answer: the file is not written again
    TestRunner:assertEqual(renames, 1)
    out = ChatPictures.forSaving(BOOK, "c1", messages, "explain")
    TestRunner:assertTrue(out[2].pictures[1].kept == true and out[4].pictures[1].kept == true)
    TestRunner:assertEqual(renames, 1)
end)

TestRunner:test("a whole page of a flowing book is never kept", function()
    reset()
    local out = ChatPictures.forSaving(BOOK, "c1", asked(picture{ kind = "page" }), "explain")
    TestRunner:assertEqual(out[2].pictures[1].kept, false)
    TestRunner:assertEqual(readFile(KEPT), nil)
end)

TestRunner:test("nor a picture whose own words are the answer; one sent later in that chat is", function()
    for _idx, id in ipairs({ "read_as_text", "translate" }) do
        reset()
        local messages = asked(picture(), "Once upon a time")
        local out = ChatPictures.forSaving(BOOK, "c1", messages, id)
        TestRunner:assertEqual(out[2].pictures[1].kept, false, id)
        TestRunner:assertEqual(readFile(KEPT), nil, id)
        messages[#messages + 1] = { role = "user", content = "[Attached]", is_context = true, pictures = { picture() } }
        out = ChatPictures.forSaving(BOOK, "c1", messages, id)
        TestRunner:assertTrue(out[2].pictures[1].kept == false and out[4].pictures[1].kept == true, id)
    end
    local Actions = require("koassistant.prompts.actions")
    for _idx, action in ipairs(Actions.getAllBuiltin and Actions.getAllBuiltin() or {}) do
        TestRunner:assertEqual(action.picture_not_kept == true, action.id == "read_as_text" or action.id == "translate", action.id)
    end
end)

TestRunner:test("a picture of another book, and a chat about no book: the line that names it, no more", function()
    reset()
    local out = ChatPictures.forSaving(BOOK, "c1", asked(picture{ book = OTHER, at = PLACE }))
    TestRunner:assertTrue(out[2].pictures[1].at == nil and out[2].pictures[1].kept == false, "its place in that book goes too")
    TestRunner:assertEqual(out[2].pictures[1].page, "12", "what names it stays")
    out = ChatPictures.forSaving(BOOK, "c1", asked(picture{ book = OTHER }))
    TestRunner:assertEqual(out[2].pictures[1].kept, false)
    for _idx, path in ipairs({ "__GENERAL_CHATS__", "__LIBRARY_CHATS__" }) do
        out = ChatPictures.forSaving(path, "c1", asked(picture{ at = PLACE }))
        TestRunner:assertTrue(out[2].pictures[1].at == nil and out[2].pictures[1].kept == false, path)
        out = ChatPictures.forSaving(path, "c1", asked(picture()))
        TestRunner:assertEqual(out[2].pictures[1].kept, false, path)
    end
    TestRunner:assertEqual(readFile(KEPT), nil)
end)

TestRunner:test("a chat without pictures, or with ones decided before, is handed back as it is", function()
    reset()
    local plain = { { role = "user", content = "Hello" }, { role = "assistant", content = "Hi" } }
    TestRunner:assertTrue(ChatPictures.forSaving(BOOK, "c1", plain) == plain)
    local decided = picture()
    decided.kept = false
    local messages = asked(decided)
    TestRunner:assertTrue(ChatPictures.forSaving(BOOK, "c1", messages) == messages)
    TestRunner:assertEqual(renames, 0)
end)

--------------------------------------------------------------------------------
print("\n  [when it goes]")

TestRunner:test("with the last chat that holds it", function()
    reset()
    local record = picture()
    ChatPictures.forSaving(BOOK, "c1", asked(record), "explain")
    ChatPictures.forSaving(BOOK, "c2", asked(record), "explain")
    local n, stored = keptIn(KEPT)
    TestRunner:assertEqual(n, 1, "one copy for both")
    TestRunner:assertTrue(stored[record.id].chats.c1 and stored[record.id].chats.c2)
    local before = renames
    ChatPictures.follow(BOOK, { c1 = {}, c2 = {}, c3 = {} })
    TestRunner:assertEqual(renames, before, "nothing gone, nothing written")
    ChatPictures.follow(BOOK, { c2 = {}, c3 = {} })
    n, stored = keptIn(KEPT)
    TestRunner:assertTrue(n == 1 and not stored[record.id].chats.c1 and stored[record.id].chats.c2)
    ChatPictures.follow(BOOK, { c3 = {} })
    TestRunner:assertEqual(readFile(KEPT), nil, "and no empty file stays")
    ChatPictures.follow(BOOK, {})
end)

TestRunner:test("one book keeps so much: the oldest go, the newest stays whatever its size", function()
    reset()
    local most, time, now = ChatPictures.MOST_BYTES, os.time, 1800000000
    os.time = function(...) if ... then return time(...) end return now end  -- luacheck: ignore 122
    ChatPictures.MOST_BYTES = 250
    local records = {}
    for i = 1, 3 do
        now = now + 1
        records[i] = picture{ data = string.rep(tostring(i), 100) }
        local out = ChatPictures.forSaving(BOOK, "c" .. i, asked(records[i]))
        TestRunner:assertEqual(out[2].pictures[1].kept, true)
    end
    local n, stored = keptIn(KEPT)
    TestRunner:assertTrue(n == 2 and not stored[records[1].id] and stored[records[2].id] ~= nil, "the first made room")
    now = now + 1
    local large = picture{ data = string.rep("x", 400) }
    local out = ChatPictures.forSaving(BOOK, "c4", asked(large))
    TestRunner:assertEqual(out[2].pictures[1].kept, true)
    n, stored = keptIn(KEPT)
    TestRunner:assertTrue(n == 1 and stored[large.id] ~= nil)
    -- the chat whose picture went says so by itself
    local first = asked(records[1])[2].pictures[1]
    Pictures._reset()
    TestRunner:assertFalse(ChatPictures.canBring({ id = first.id, kept = true }, BOOK))
    ChatPictures.MOST_BYTES, os.time = most, time  -- luacheck: ignore 122
end)

TestRunner:test("a chat deleted from the history takes its pictures along, by whichever door", function()
    reset()
    local manager = Manager:new()
    local ids = {}
    for i = 1, 3 do
        local history = MessageHistory:new("Be brief.", "Explain", "explain")
        history:addUserMessage("Explain [the attached picture]", true, { picture{ data = DATA .. i } })
        history:addAssistantMessage("It shows a house.", "a-model")
        ids[i] = assert(manager:saveConversation(history, { path = BOOK, config = { features = {} } }))
    end
    TestRunner:assertEqual((keptIn(KEPT)), 3)
    TestRunner:assertTrue(manager:deleteChat(BOOK, ids[1]))
    TestRunner:assertEqual((keptIn(KEPT)), 2)
    TestRunner:assertTrue(manager:renameChat(BOOK, ids[2], "Another title"))
    TestRunner:assertEqual((keptIn(KEPT)), 2, "a new title moves nothing")
    manager:deleteAllChatsForDocument(BOOK)
    TestRunner:assertEqual(readFile(KEPT), nil)
end)

--------------------------------------------------------------------------------
print("\n  [a file that fails]")

TestRunner:test("a broken file is no chat's end, and is written anew", function()
    reset()
    sh("mkdir -p '" .. DIR .. "/story.sdr'")
    writeFile(KEPT, "return { [\"cut off in the mid")
    TestRunner:assertFalse(ChatPictures.canBring({ id = "1x1-1", kept = true }, BOOK))
    ChatPictures.follow(BOOK, {})
    ChatPictures.bring({ { id = "1x1-1", kept = true } }, BOOK)
    local out = ChatPictures.forSaving(BOOK, "c1", asked(picture()))
    TestRunner:assertEqual(out[2].pictures[1].kept, true)
    TestRunner:assertEqual((keptIn(KEPT)), 1)
end)

TestRunner:test("a write that fails: the chat is saved, its picture is not", function()
    reset()
    paths_made = false
    local out = ChatPictures.forSaving(BOOK, "c1", asked(picture()))
    TestRunner:assertEqual(out[2].pictures[1].kept, false)
    TestRunner:assertEqual(out[3].content, "It shows a house.")
    -- the next save of the chat tries again
    paths_made = true
    out = ChatPictures.forSaving(BOOK, "c1", asked(picture()))
    TestRunner:assertEqual(out[2].pictures[1].kept, true)
end)

--------------------------------------------------------------------------------
print("\n  [back in another session]")

TestRunner:test("each picture of a chat once, in the order they were sent", function()
    reset()
    local a, b = picture(), picture{ kind = "page" }
    local messages = asked(a)
    messages[4] = { role = "user", content = "[Attached]", is_context = true, pictures = { b, a } }
    messages[5] = { role = "user", content = "Compare them" }
    local list = ChatPictures.ofChat(messages)
    TestRunner:assertTrue(#list == 2 and list[1] == a and list[2] == b)
    TestRunner:assertEqual(#ChatPictures.ofChat(nil), 0)
end)

TestRunner:test("what can be had: held, kept, or the book's file to draw it from", function()
    reset()
    local held = picture()
    TestRunner:assertTrue(ChatPictures.canBring(held, nil), "this session has it")
    local kept = ChatPictures.forSaving(BOOK, "c1", asked(picture()))[2].pictures[1]
    local placed = ChatPictures.forSaving(BOOK, "c1", asked(picture{ at = PLACE }))[2].pictures[1]
    local page = ChatPictures.forSaving(BOOK, "c1", asked(picture{ kind = "page" }))[2].pictures[1]
    restart()
    TestRunner:assertTrue(ChatPictures.canBring(kept, BOOK))
    TestRunner:assertFalse(ChatPictures.canBring(kept, OTHER), "of that book alone")
    TestRunner:assertFalse(ChatPictures.canBring(kept, nil))
    TestRunner:assertTrue(ChatPictures.canBring(placed, BOOK))
    TestRunner:assertFalse(ChatPictures.canBring(placed, DIR .. "/gone.pdf"))
    TestRunner:assertFalse(ChatPictures.canBring(placed, nil))
    TestRunner:assertFalse(ChatPictures.canBring(page, BOOK))
    TestRunner:assertFalse(ChatPictures.canBring({ id = "1x1-1", kind = "area" }, BOOK), "a chat from before pictures were kept")
end)

TestRunner:test("a kept one comes from its file, a placed one is drawn again; the rest stays away", function()
    reset()
    local kept = ChatPictures.forSaving(BOOK, "c1", asked(picture()))[2].pictures[1]
    local placed = ChatPictures.forSaving(BOOK, "c1", asked(picture{ at = PLACE }))[2].pictures[1]
    local page = ChatPictures.forSaving(BOOK, "c1", asked(picture{ kind = "page" }))[2].pictures[1]
    local changed = ChatPictures.forSaving(BOOK, "c1", asked(picture{ at = { page = 1, of = 41 } }))[2].pictures[1]
    restart()
    local ui = { document = {} }
    ChatPictures.bring({ kept, placed, page, changed }, BOOK, ui)
    TestRunner:assertEqual(Pictures.get(kept), DATA)
    TestRunner:assertEqual(Pictures.get(placed), "drawn again")
    TestRunner:assertEqual(placed.mime .. " " .. placed.w .. "x" .. placed.h .. " " .. placed.size, "image/jpeg 300x200 11", "as it was drawn now")
    TestRunner:assertFalse(Pictures.has(page))
    TestRunner:assertFalse(Pictures.has(changed), "another file by now")
    TestRunner:assertTrue(#again == 2 and again[1].path == BOOK and again[1].ui == ui and again[1].at.page == 12)
    -- what is here is not fetched twice
    ChatPictures.bring({ kept, placed }, BOOK, ui)
    TestRunner:assertEqual(#again, 2)
end)

TestRunner:test("a passage over two pages: the chat remembers both places, and it is drawn again from both", function()
    reset()
    local at = { page = 3, of = 40, x0 = 0.5, y0 = 0.7, x1 = 0.9, y1 = 0.72, rtl = true,
        more = { page = 4, of = 40, x0 = 0.1, y0 = 0.1, x1 = 0.6, y1 = 0.12 } }
    local manager = Manager:new()
    local history = MessageHistory:new("Be brief.", "Explain", "explain")
    history:addUserMessage("Explain [the attached picture]", true, { picture{ at = at, page = "3-4", words = 9, goes_on = true } })
    history:addAssistantMessage("It is smooth.", "a-model")
    local id = assert(manager:saveConversation(history, { path = BOOK, config = { features = {} } }))
    restart()
    local record = ChatPictures.ofChat(manager:getChatById(BOOK, id).messages)[1]
    TestRunner:assertTrue(record.kept == false and record.goes_on == true and readFile(KEPT) == nil, "nothing is stored beside the book")
    ChatPictures.bring({ record }, BOOK)
    local from = again[1].at
    TestRunner:assertEqual(from.page .. " " .. from.x0 .. " | " .. from.more.page .. " " .. from.more.x1 .. " | " .. tostring(from.rtl),
        "3 0.5 | 4 0.6 | true")
    TestRunner:assertEqual(Pictures.get(record), "drawn again")
end)

TestRunner:test("a chat saved, opened in another session and gone on with", function()
    reset()
    local manager = Manager:new()
    local history = MessageHistory:new("Be brief.", "Explain", "explain")
    history:addUserMessage("Explain [the attached picture]", true, { picture() })
    history:addAssistantMessage("It shows a house.", "a-model")
    local id = assert(manager:saveConversation(history, { path = BOOK, config = { features = {} } }))
    restart()
    local chat = manager:getChatById(BOOK, id)
    local reopened = MessageHistory:fromSavedMessages(chat.messages, chat.model, chat.id, chat.prompt_action, nil, chat)
    local records = ChatPictures.ofChat(reopened:getMessages())
    TestRunner:assertTrue(#records == 1 and records[1].kept == true and not Pictures.has(records[1]))
    local message = reopened:getMessages()[2]
    TestRunner:assertTrue(type(Pictures.content(message, "chat", "openai", "gpt-6.1")) == "string", "not here yet: a line of text")
    ChatPictures.bring(records, BOOK)
    local parts = Pictures.content(message, "chat", "openai", "gpt-6.1")
    TestRunner:assertTrue(type(parts) == "table" and Pictures.fill(parts[2].image_url.url):find("base64,iVBOR", 1, true) ~= nil,
        "the picture goes with the next request")
    local writes = renames
    reopened:addUserMessage("And the door?")
    reopened:addAssistantMessage("It is red.", "a-model")
    TestRunner:assertEqual(manager:saveConversation(reopened, { path = BOOK, config = { features = {} }, from = chat }), id)
    TestRunner:assertEqual(renames, writes, "the picture is not written again")
    TestRunner:assertEqual(#manager:getChatById(BOOK, id).messages, 5)
    TestRunner:assertEqual((keptIn(KEPT)), 1)
end)

TestRunner:test("KOReader's place for a book's data has changed: the file is found where it was", function()
    reset()
    local kept = ChatPictures.forSaving(BOOK, "c1", asked(picture()))[2].pictures[1]
    -- (another "Book metadata location" since: the registry's one mover)
    sh("mv '" .. DIR .. "/story.sdr' '" .. DIR .. "/central-story.sdr'")
    restart()
    TestRunner:assertTrue(ChatPictures.canBring(kept, BOOK))
    ChatPictures.bring({ kept }, BOOK)
    TestRunner:assertEqual(Pictures.get(kept), DATA)
    TestRunner:assertTrue(readFile(KEPT) ~= nil, "and moved here")
end)

--------------------------------------------------------------------------------

sh("rm -rf '" .. DIR .. "'")
os.rename = rename  -- luacheck: ignore 122
_G.G_reader_settings = saved_g
for i = #stood_in, 1, -1 do package.loaded[stood_in[i].name] = stood_in[i].value end
local mine = {}
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then mine[#mine + 1] = name end
end
for _idx, name in ipairs(mine) do package.loaded[name] = nil end
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end

return TestRunner:summary()
