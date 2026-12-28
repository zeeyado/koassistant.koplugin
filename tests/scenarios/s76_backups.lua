--[[
Backups (B660, B663, B1127; koassistant/storage/backup_manager.lua, restore.lua,
settings_join.lua, koassistant/ui/backup_windows.lua): two devices with the same books
in other folders. Each SITTING is a KOReader of its own (started by this file once more),
on its device's home, so what one of them holds in memory never reaches the other.

A1  a device with some of everything makes a backup, in the app's own windows
B1  another one, with work of its own, restores it with Merge: both sides' things are
    there, and each names what it named before
B2  after a restart: all of it is there still. The restore point restored: it is as it
    was. A restore that fails halfway: every file as it was. Replace
A2  the first device goes back to its own backup
A3, B3  both sync through one cloud folder after that (cloud_lib.lua): what the backup
    brought and what the cloud has are one and the same, and nothing arrives twice
B4  KOReader is killed in the middle of a restore
B5  the next start has undone it and says so
]]
local SITTING = os.getenv("KOA_SITTING")

-- ── The driver: the devices' homes, one sitting after the other ─────────────
if not SITTING then
    local RUN, PLUGIN, FILE = os.getenv("KOA_RUN"), os.getenv("KOA_PLUGIN"), arg[0]
    local function sh(command)
        local ok = os.execute(command)
        return ok == true or ok == 0
    end
    local B = RUN .. "/B"
    assert(sh(string.format("mkdir -p %q/home/plugins %q/home/settings %q/home/koassistant_backups %q", B, B, B,
        B .. "/Books/On the Kobo")))
    assert(sh(string.format("ln -s %q %q", PLUGIN, B .. "/home/plugins/koassistant.koplugin")))
    -- the same files, in another folder, with nothing of ours beside them
    assert(sh(string.format("cp %q/Books/Mock\\ Series/*.epub %q", RUN, B .. "/Books/On the Kobo/")))
    -- (and one of them under a name of its own)
    assert(sh(string.format("mv %q/Mock\\ Series\\ 4* %q", B .. "/Books/On the Kobo", B .. "/Books/Renamed.epub")))
    for _idx, step in ipairs({ "A1", "B1", "B2", "A2", "A3", "B3", "B4", "B5" }) do
        local on_a = step:sub(1, 1) == "A"
        local home = on_a and RUN or B
        print("    -- device " .. step:sub(1, 1) .. ", sitting " .. step)
        io.stdout:flush()
        -- (a book is looked for under its path first: the other device's are out of reach)
        if not on_a then assert(os.rename(RUN .. "/Books", RUN .. "/Books_of_A")) end
        -- (each builds on the one before it)
        local ok = sh(string.format("KO_HOME=%q KOA_RUN=%q KOA_CLOUD=%q KOA_SITTING=%s ./luajit %q 2>&1", home .. "/home", home,
            RUN .. "/cloud", step, FILE))
        if not on_a then assert(os.rename(RUN .. "/Books_of_A", RUN .. "/Books")) end
        if step == "B4" and not ok then
            local killed = io.open(B .. "/killed", "r")
            ok = killed ~= nil
            if killed then killed:close() end
        end
        if not ok then os.exit(1) end
        if step == "A1" then
            -- the reader copies the file over
            assert(sh(string.format("cp %q/home/koassistant_backups/koassistant_backup_*.koa %q", RUN,
                B .. "/home/koassistant_backups/")))
        end
    end
    os.exit(0)
end

-- ── One sitting ─────────────────────────────────────────────────────────────
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.NAME = S.NAME .. "_" .. SITTING
S.allowForks()
local lfs = require("libs/libkoreader-lfs")
local dump = require("dump")

-- What each device has of settings before the plugin loads. Both counted their own
-- things from 1, as versions before v0.27 did
local function has(values, top)
    S.features(values)
    local s = require("luasettings"):open(S.HOME .. "/settings/koassistant_settings.lua")
    for key, value in pairs(top) do s:saveSetting(key, value) end
    s:flush()
end
if SITTING == "A1" then
    has({ provider = "anthropic", enable_book_text_extraction = true, interaction_languages = { "English", "Welsh" }, languages_migrated = true,
        notebook_save_location = "central", markdown_font_size = 26, selected_domain = "custom_1",
        custom_domains = { { id = "custom_1", name = "Tides", context = "All that is known of tides." } },
        custom_behaviors = { { id = "custom_1", name = "Terse", text = "Be brief." } },
        api_keys = { anthropic = "a-key-of-device-a" } },
        { custom_actions = { { id = "ui_1", text = "Weigh it", context = "highlight", prompt = "Weigh {highlighted_text}",
            domain = "custom_1", enabled = true } },
        highlight_menu_actions = { "explain", "ui_1" } })
elseif SITTING == "B1" then
    has({ provider = "groq", markdown_font_size = 20,
        custom_domains = { { id = "custom_1", name = "Law", context = "All that is known of the law." } },
        api_keys = { groq = "a-key-of-device-b" } },
        { custom_actions = { { id = "ui_1", text = "Rhyme it", context = "highlight", prompt = "Rhyme {highlighted_text}",
            enabled = true } },
        highlight_menu_actions = { "ui_1", "translate" } })
end

local ActionCache = require("koassistant.artifacts.action_cache")
local BackupManager = require("koassistant.storage.backup_manager")
local BookGroups = require("koassistant.books.book_groups")
local BookStore = require("koassistant.storage.book_store")
local BookSync = require("koassistant.storage.book_sync")
local FolderSettings = require("koassistant.books.folder_settings")
local Manager = require("koassistant.chat.chat_history_manager")
local MessageHistory = require("koassistant.request.message_history")
local Notebook = require("koassistant.chat.notebook")
local PinnedManager = require("koassistant.artifacts.pinned_manager")
local fingerprint = require("koassistant.storage.sync_join").fingerprint

local C = SITTING:sub(2) == "3" and dofile(S.PLUGIN .. "/tests/scenarios/cloud_lib.lua")(S, os.getenv("KOA_CLOUD"))
local GENERAL = "__GENERAL_CHATS__"
local BACKUPS = S.HOME .. "/koassistant_backups"
S.open("The Ferry")
local FERRY, ORCHARD, LANTERN = S.book("The Ferry"), S.book("The Orchard"), S.book("The Lantern")

-- ── What there is on this device ────────────────────────────────────────────

local function read(path)
    local f = path and io.open(path, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end
local function write(path, text)
    require("util").makePath(path:match("^(.*)/"))
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
end
local function walk(dir, fn)
    for entry in lfs.dir(dir) do
        if entry ~= "." and entry ~= ".." then
            local path = dir .. "/" .. entry
            if lfs.attributes(path, "mode") == "directory" then walk(path, fn) else fn(path) end
        end
    end
end
local function settings()
    S.plugin.settings:flush()
    return dofile(S.HOME .. "/settings/koassistant_settings.lua")
end
local function chat(id, question, answer, title, place)
    local h = MessageHistory:new(nil, nil)
    h:addUserMessage(question)
    h:addAssistantMessage(answer, "claude-haiku-5-5")
    h.conversation_id = id
    assert(Manager:new():saveConversation(h, { path = place or S.ui.document.file, ui = S.ui, title = title,
        config = { provider = "anthropic", features = { is_general_context = place == GENERAL or nil } } }) == id)
end
local function chatsOf(path)
    local ids = {}
    for id in pairs(Manager:new():readStore(path)) do ids[#ids + 1] = id end
    table.sort(ids)
    return table.concat(ids, " ")
end
local function byName(list, field)
    local out = {}
    for _idx, item in ipairs(list or {}) do out[item[field or "name"]] = item end
    return out
end
local function groupNames()
    local names = {}
    for i, group in ipairs(BookGroups.all()) do names[i] = group.name end
    return table.concat(names, "|")
end

--- All of it, each thing by a name and as a fingerprint: what two states have in common is
--- seen thing by thing
local function state()
    local out = {}
    local data = settings()
    for key, value in pairs(data) do
        if key ~= "features" and key:sub(1, 1) ~= "_" then out[key] = fingerprint({ value }) end
    end
    for key, value in pairs(data.features) do
        if key:sub(1, 1) ~= "_" then out["features." .. key] = fingerprint({ value }) end
    end
    for _idx, group in ipairs(BookGroups.all()) do out["group " .. group.name] = fingerprint(group) end
    local folders = FolderSettings.readFile(FolderSettings.filePath())
    for folder, values in pairs(folders and folders.folders or {}) do out["folder " .. folder] = fingerprint(values) end
    local places = { GENERAL }
    walk(S.BOOKS, function(path) if path:match("%.epub$") then places[#places + 1] = path end end)
    for _idx, place in ipairs(places) do
        local name = place:match("[^/]+$")
        for _jdx, part in ipairs(BookSync.PARTS) do
            for id, record in pairs(assert(BookSync.records(place, part))) do
                out[name .. " " .. part .. " " .. id] = BookSync._parts[part].print(id, record)
            end
        end
        if place ~= GENERAL then
            for key, value in pairs(BookStore.settings(place).data) do
                -- (KOReader opens a book: that is no setting)
                if key ~= "koassistant_last_opened" then out[name .. " " .. key] = fingerprint({ value }) end
            end
            out[name .. " notebook"] = Notebook.exists(place) and fingerprint(Notebook.read(place)) or nil
        end
    end
    return out
end
local function differ(a, b)
    local names = {}
    for name, print in pairs(a) do
        if b[name] ~= print then names[#names + 1] = (b[name] and "changed: " or "gone: ") .. name end
    end
    for name in pairs(b) do
        if a[name] == nil then names[#names + 1] = "new: " .. name end
    end
    table.sort(names)
    return names
end
local function same(a, b, what)
    local names = differ(a, b)
    for i = 1, math.min(#names, 12) do S.note(names[i]) end
    S.check(#names == 0, what)
end
local function keep(name) write(S.RUN .. "/" .. name .. ".lua", "return " .. dump(state())) end
local function kept(name) return dofile(S.RUN .. "/" .. name .. ".lua") end

-- ── The windows ─────────────────────────────────────────────────────────────

local function said()
    local w = S.top() or {}
    return tostring(w.title or "") .. "\n" .. tostring(w.text or "")
end
local function untilSaid(words, seconds)
    S.waitFor(function() return said():find(words, 1, true) ~= nil end, seconds or 60)
    assert(said():find(words, 1, true), "not said: " .. words .. "; on top: " .. said())
    return said()
end
local function open(row)
    S.closeAll()
    S.menuPath({ "KOAssistant", "Backup, Sync & Reset", row })
end
-- The rows of a window: what is ticked, and the way
local function rows() return table.concat(S.texts(), "|") end
local function nothingLeft()
    for entry in lfs.dir(BACKUPS) do
        if entry ~= "." and entry ~= ".." and entry:sub(1, 1) == "." then return false end
    end
    return true
end
-- To the end of a restore that the window on top is about to start
local function restore(name)
    S.tap("Restore")
    S.tap("Restore")
    local text = untilSaid("Please restart KOReader")
    if name then S.shot(name) end
    return text
end

local steps = {}

-- ── Device A: some of everything, and a backup of it ─────────────────────────

function steps.A1()
    chat("a1", "Who keeps the lamp?", "The ferryman's sister.", "About the lamp")
    chat("g1", "What is a ferry?", "A boat that goes to and fro.", "Ferries", GENERAL)
    assert(ActionCache.setSummaryCache(FERRY, "A summary made on device A.", 1, { model = "fixture", used_book_text = true }))
    assert(PinnedManager.addPin(FERRY, { id = "pin_a", name = "A pin", result = "Kept on A.", timestamp = os.time(), context_type = "book" }))
    assert(PinnedManager.addPin(GENERAL, { id = "pin_g", name = "A general pin", result = "Kept of no book.",
        timestamp = os.time(), context_type = "general" }))
    BookStore.settings(FERRY):saveSettings({ koassistant_book_domain = "custom_1", koassistant_book_background = "Read with the tide tables." })
    local series = byName(BookGroups.all())["Mock Series"]
    BookGroups.setSetting(series.id, "koassistant_book_domain", "custom_1")
    BookStore.settings(ORCHARD):saveSetting("koassistant_book_domain", BookStore.marker(series.id))
    FolderSettings.set(S.BOOKS .. "/Mock Series", { koassistant_book_web_search = true })
    assert(Notebook.addEntry(FERRY, "**A note**\n\nWritten on device A.\n\n---\n\n"))
    write(S.HOME .. "/koassistant_notebooks/Gone.md", "---\ntitle: \"Gone\"\nbook_path: \"/nowhere/Gone.epub\"\n---\n\n# Notebook: Gone\n\n---\n\nKept.\n")

    S.menuPath({ "KOAssistant", "Backup, Sync & Reset" })
    S.check(table.concat(S.menuRows(), "|"):find("Create Backup|Restore from Backup|View Backups|Automatic Backup: Off|Upload Backups to the Cloud Folder|Sync Between Devices|", 1, true) == 1, "the menu's first rows")
    open("Restore from Backup")
    S.check(said():find("No backups on this device", 1, true) and said():find(BACKUPS, 1, true), "with no backup, where one of another device goes")
    open("Create Backup")
    S.check(rows() == "☑ Settings|☑ Actions|☑ Domains & Behaviors|☑ Groups & Book Settings|☑ Chats|☑ X-Rays & Saved Results|☑ Notebooks|"
        .. "☐ API Keys (as plain text)|Cancel|Create Backup", "a tick for each kind, the keys left to the reader")
    S.shot("create")
    S.hold("☑ X-Rays & Saved Results")
    S.shot("what_a_row_holds")
    S.UIManager:close(S.top())
    S.settle()

    -- a tap stops it: nothing is left behind
    local archive = BackupManager._createArchive
    BackupManager._createArchive = function(...)
        require("ffi/util").sleep(20)
        return archive(...)
    end
    S.tap("☐ API Keys (as plain text)")
    S.tap("Create Backup")
    S.check(said():find("Creating backup… (tap to cancel)", 1, true) ~= nil, "a message while it is made")
    S.shot("making")
    S.settle(2)
    S.top():onTapClose()
    S.waitFor(function() return S.top() == S.ui or S.menu() ~= nil and S.top() == S.menu().show_parent end, 10)
    BackupManager._createArchive = archive
    S.check(#BackupManager:new():listBackups() == 0 and nothingLeft(), "stopped by a tap: no backup, and nothing left behind")

    open("Create Backup")
    S.tap("☐ API Keys (as plain text)")
    S.tap("Create Backup")
    local text = untilSaid("Backup created")
    S.shot("made")
    S.check(text:find("Not all of it", 1, true) == nil and nothingLeft(), "all of it could be read")
    local made = BackupManager:new():listBackups()
    S.check(#made == 1 and text:find(made[1].name, 1, true) and made[1].size > 5000, "one file, named in the message")
    keep("as_backed_up")
end

-- ── Device B: Merge ─────────────────────────────────────────────────────────

local XRAY = [[{"type":"fiction","characters":[{"name":"Orrin Blackwood","role":"Ferryman","description":"Seen once so far."}],
"locations":[],"themes":[],"lexicon":[],"timeline":[],"current_state":{"summary":"At the landing."}}]]

function steps.B1()
    chat("b1", "Where is the orchard?", "Past the landing.", "The orchard")
    chat("g2", "What is a landing?", "Where a ferry stops.", "Landings", GENERAL)
    assert(ActionCache.setXrayCache(FERRY, XRAY, 0.1, { model = "fixture", used_book_text = true }))
    assert(ActionCache.set(FERRY, "recap", "A recap made on device B.", 0.1, { model = "fixture", used_book_text = true }))
    BookStore.settings(FERRY):saveSettings({ koassistant_book_background = "Borrowed.", koassistant_book_web_search = false })
    local own = assert(BookGroups.create("By the water"))
    BookGroups.addBook(own.id, FERRY)
    FolderSettings.set(S.BOOKS .. "/On the Kobo", { koassistant_book_web_search = true })
    assert(Notebook.addEntry(FERRY, "**A note**\n\nWritten on device B.\n\n---\n\n"))
    S.check(own.id ~= "g1" and byName(settings().features.custom_domains).Law.id == "custom_1", "a new group has an id no other device has")
    keep("before")

    open("Restore from Backup")
    S.check(S.top().title:find("^Backups: 1 ") and #S.texts() == 2, "the file that was copied over is in the list")
    S.shot("list")
    S.tap(S.texts()[1])
    S.note("the backup:", (said():gsub("\n+", " / ")))
    S.note("its rows:", rows())
    S.shot("a_backup")
    S.check(rows():find("○ Replace|● Merge|☑ Settings|☑ Actions (own: 1)|☑ Domains & Behaviors (2)|☑ Groups & Book Settings (groups: 3)|"
        .. "☑ Chats (2)|☑ X-Rays & Saved Results (books: 7)|☑ Notebooks (2)|☑ API Keys|Delete|Close|Restore", 1, true) == 1,
        "what is in it, how many of each; one of another device starts with Merge")
    S.check(not said():find("this device", 1, true), "and it is not called this device's")
    S.tap("○ Replace")
    S.shot("a_backup_replace")
    S.tap("○ Merge")
    S.tap("Restore")
    S.shot("the_question")
    S.tap("Restore")
    local text = untilSaid("Please restart KOReader")
    S.note("told:", (text:gsub("\n+", " / ")))
    S.shot("restored")
    S.check(text:find("Books not found on this device: 4", 1, true) and text:find("• Mock Project A - Field Notes.epub", 1, true),
        "the books that are not here are named")
    S.check(text:find("Folder settings skipped because the folder is not on this device: 1", 1, true) ~= nil, "and the folder that is not")
    local restarts = 0
    S.UIManager.restartKOReader = function() restarts = restarts + 1 end
    S.tap("Restart Now")
    S.UIManager.restartKOReader = nil
    S.check(restarts == 1 and nothingLeft(), "Restart Now restarts")
    keep("after_merge")

    -- both sides' things, and each names what it named before
    local s = settings()
    local domains, actions = byName(s.features.custom_domains), byName(s.custom_actions, "text")
    S.check(domains.Law.id == "custom_1" and domains.Tides and domains.Tides.id ~= "custom_1" and byName(s.features.custom_behaviors).Terse.id == "custom_1",
        "two domains with one number are two: " .. tostring(domains.Tides and domains.Tides.id))
    S.check(actions["Rhyme it"].id == "ui_1" and actions["Weigh it"].domain == domains.Tides.id and s.features.selected_domain == domains.Tides.id,
        "and what named the backup's names it still")
    local menu = " " .. table.concat(s.highlight_menu_actions, " ") .. " "
    S.check(menu:find(" explain " .. actions["Weigh it"].id .. " ", 1, true) and menu:find(" ui_1 ", 1, true) and menu:find(" translate ", 1, true),
        "the highlight menu has both sides' actions: " .. menu)
    S.check(s.features.markdown_font_size == 20 and s.features.notebook_save_location ~= "central" and s.features.provider == "anthropic"
        and table.concat(s.features.interaction_languages, " ") == "English Welsh",
        "the text size and the notebooks' place are this device's, the provider and the languages the backup's")
    S.check(s.features.api_keys.anthropic == "a-key-of-device-a" and s.features.api_keys.groq == "a-key-of-device-b", "the keys of both")
    S.check(groupNames() == "By the water|Mock Series|Mock Project|Mock Shelf", "the groups of both: " .. groupNames())
    local series = byName(BookGroups.all())["Mock Series"]
    S.check(#series.books == 4 and series.books[1] == LANTERN and series.books[4] == S.BOOKS .. "/Renamed.epub"
        and series.settings.koassistant_book_domain == domains.Tides.id, "a group's books are the ones here, one that was renamed too")
    local ferry = BookStore.settings(FERRY).data
    S.check(ferry.koassistant_book_domain == domains.Tides.id and ferry.koassistant_book_background == "Read with the tide tables."
        and ferry.koassistant_book_web_search == false, "a book's own settings, joined")
    local ds = require("koassistant.storage.doc_settings").resolve(ORCHARD)
    S.check(ds:readSetting("koassistant_book_domain") == domains.Tides.id, "a book that follows its group finds it")
    S.check(FolderSettings.get(S.BOOKS .. "/On the Kobo", "koassistant_book_web_search") == true and #FolderSettings.list() == 1, "this device's folder keeps its settings")
    S.check(chatsOf(FERRY) == "a1 b1" and chatsOf(GENERAL) == "g1 g2", "the chats of both")
    local live, versions = ActionCache.getXrayCache(FERRY), ActionCache.getXrayCheckpoints(FERRY)
    local own_kept
    for _idx, version in ipairs(versions) do own_kept = own_kept or version.result:find("Seen once so far", 1, true) ~= nil end
    S.check(live.result:find("Jory Pell", 1, true) and own_kept, "the X-Ray that reaches further shows, the other is among its earlier versions")
    S.check(ActionCache.get(FERRY, "recap") and ActionCache.getSummaryCache(FERRY) and #PinnedManager.getPinnedForDocument(FERRY) == 1
        and PinnedManager.getGeneralPinned()[1].name == "A general pin", "the saved results and the pinned answers of both")
    S.check(#ActionCache.getXrayLadder(ORCHARD) > 0 and ActionCache.getUserAliases(LANTERN)["Tamsin Vael"], "checkpoints built ahead and corrected names")
    local notes = Notebook.read(FERRY)
    S.check(Notebook.getPath(FERRY):find("%.sdr/") and notes:find("Written on device A.", 1, true) and notes:find("Written on device B.", 1, true)
        and not read(Notebook.getPath(FERRY)):find("book_path", 1, true), "one notebook beside the book, with the notes of both")
    S.check(read(S.HOME .. "/koassistant_notebooks/Gone.md"):find("Kept.", 1, true) ~= nil, "and the one whose book is gone")
    -- no path of the other device where one would be looked for
    local there = S.RUN:gsub("/B$", "") .. "/Books/Mock Series/"
    local foreign = {}
    walk(S.BOOKS, function(path) if (read(path) or ""):find(there, 1, true) then foreign[#foreign + 1] = path:match("[^/]+/[^/]+$") end end)
    for _idx, name in ipairs(foreign) do S.note("a path of the other device in", name) end
    S.check(#foreign == 0, "every book named in a book's files is the one here")
    S.plugin:viewCache()
    S.shot("saved_results")
    S.closeAll()
end

-- ── Device B after a restart: the way back, a failure, Replace ───────────────

local function bytes()
    local out = {}
    local function add(path)
        -- (this device's own file about its books' codes)
        if not path:find("koassistant_sync.lua", 1, true) and not path:find("%.epub$") then out[path] = read(path) end
    end
    walk(S.HOME .. "/settings", add)
    walk(S.BOOKS, add)
    walk(S.HOME .. "/koassistant_notebooks", add)
    for _idx, name in ipairs({ "chat", "artifact", "pinned", "notebook" }) do
        out[name] = fingerprint(G_reader_settings:readSetting("koassistant_" .. name .. "_index") or {})
    end
    return out
end

function steps.B2()
    same(kept("after_merge"), state(), "after a restart everything is there still")
    local weigh = byName(settings().custom_actions, "text")["Weigh it"]
    local action = S.plugin.action_service:getAction("highlight", weigh.id)
    S.check(action and action.text == "Weigh it", "the other device's action runs under its new id")

    -- a restore that has much to bring, and cannot write into one book's folder
    local folder = require("docsettings"):getSidecarDir(ORCHARD)
    S.features({ provider = "groq" })
    S.plugin:_reloadSettingsFromDisk()
    assert(Manager:new():deleteChat(FERRY, "a1"))
    ActionCache.clearSummaryCache(FERRY)
    ActionCache.clearXrayLadder(ORCHARD)
    S.plugin.settings:flush()
    local gone = state()
    S.check(#differ(kept("after_merge"), gone) >= 4, "the reader took some of it away again")
    local was = bytes()
    os.execute(string.format("chmod 555 %q", folder))
    open("View Backups")
    S.check(#S.texts() == 3 and S.texts()[1]:find("restore point", 1, true), "the restore point is in the list")
    S.shot("list_with_a_restore_point")
    S.tap(S.texts()[2])
    S.tap("Restore")
    S.tap("Restore")
    local text = untilSaid("Restore failed.")
    os.execute(string.format("chmod 755 %q", folder))
    S.note("told:", (text:gsub("\n+", " / ")))
    S.shot("failed")
    S.check(text:find("No data was changed.", 1, true) ~= nil, "a book that cannot be written: said, and put back")
    same(was, bytes(), "every file is as it was, byte for byte")
    S.check(nothingLeft(), "nothing is left behind")

    -- the first restore point: the newest list row that is older than the one just made
    open("View Backups")
    local points = {}
    for _idx, t in ipairs(S.texts()) do if t:find("restore point", 1, true) then points[#points + 1] = t end end
    S.check(#points == 2, "the failed restore had one too")
    local target
    for _idx, held in ipairs(BackupManager:new():listBackups()) do
        if held.is_restore_point then target = held end
    end
    S.closeAll()
    -- (two rows can say the same minute: the older one is the last)
    open("View Backups")
    local row
    for _idx, b in ipairs(S.buttons()) do
        if b.text:find("restore point", 1, true) then row = b end
    end
    row.button:onTapSelectButton()
    S.settle()
    S.note("the restore point:", (said():gsub("\n+", " / ")), rows())
    S.check(said():find("created on this device", 1, true) and rows():find("● Replace|○ Merge", 1, true) == 1, "one of this device starts with Replace")
    S.shot("a_restore_point")
    S.check(target ~= nil, "there is a restore point")
    restore()
    S.closeAll()
    same(kept("before"), state(), "the restore point restored: it is as it was before the first restore")

    -- Replace with the other device's backup, without its keys
    open("View Backups")
    for _idx, b in ipairs(S.buttons()) do
        if not b.text:find("restore point", 1, true) and b.text:find("^%d") then b.button:onTapSelectButton() break end
    end
    S.settle()
    S.tap("○ Replace")
    S.tap("☑ API Keys")
    restore()
    S.closeAll()
    local s = settings()
    S.check(#s.features.custom_domains == 1 and s.features.custom_domains[1].name == "Tides" and #s.custom_actions == 1, "Replace: the backup's things alone")
    S.check(s.features.api_keys.groq == "a-key-of-device-b" and not s.features.api_keys.anthropic, "what was not ticked stays")
    S.check(s.features.markdown_font_size == 20 and groupNames() == "Mock Series|Mock Project|Mock Shelf", "this device's text size, the backup's groups")
    S.check(chatsOf(FERRY) == "a1" and chatsOf(GENERAL) == "g1" and ActionCache.get(FERRY, "recap") == nil, "its chats and its saved results")
    local notes = Notebook.read(FERRY)
    S.check(notes:find("Written on device A.", 1, true) and not notes:find("Written on device B.", 1, true), "its notebook")
end

-- ── Device A: back to its own backup ────────────────────────────────────────

function steps.A2()
    chat("a9", "After the backup?", "Yes.", "Made after the backup")
    ActionCache.deleteXray(FERRY)
    assert(Notebook.addEntry(FERRY, "**Later**\n\nA second note.\n\n---\n\n"))
    BookStore.settings(FERRY):saveSettings({ koassistant_book_background = "Changed since." })
    FolderSettings.clear(S.BOOKS .. "/Mock Series")
    BookGroups.remove(byName(BookGroups.all())["Mock Shelf"].id)
    S.features({ markdown_font_size = 30, custom_domains = {}, selected_domain = "none" })
    S.plugin:_reloadSettingsFromDisk()
    S.check(#differ(kept("as_backed_up"), state()) >= 8, "this device went on after its backup")

    open("Restore from Backup")
    S.tap(S.texts()[1])
    S.check(said():find("created on this device with KOAssistant", 1, true) and rows():find("● Replace|○ Merge", 1, true) == 1, "its own backup starts with Replace")
    S.shot("own_backup")
    local text = restore()
    S.closeAll()
    S.check(not text:find("not found on this device", 1, true), "nothing is missing here")
    same(kept("as_backed_up"), state(), "everything is as it was backed up, the folder's settings and the text size too")
    S.check(Notebook.getPath(FERRY):find("/koassistant_notebooks/", 1, true) ~= nil, "the notebook is where notebooks are kept here")

    -- Delete, in the window of a backup
    open("View Backups")
    local n = #S.texts() - 1
    S.tap(S.texts()[1])
    S.tap("Delete")
    S.shot("delete")
    S.tap("Delete")
    S.check(#S.texts() == n and #BackupManager:new():listBackups() == n - 1, "a deleted backup is gone, and the list is there again")
end

-- ── A sync after the restore ────────────────────────────────────────────────

-- The first sync through the folder both devices picked (how a reader picks it: s75)
local function firstSync()
    C.account()
    local account = S.ui.cloudstorage.servers[#S.ui.cloudstorage.servers]
    require("koassistant.storage.cloud_sync").setFolder({ name = account.name, type = account.type, address = account.address,
        username = account.username, url = "/" .. C.folder })
    S.plugin:syncNow()
    S.waitFor(function()
        local text = said()
        return text:find("the cloud folder", 1, true) or text:find("Not synced", 1, true) or text:find("Received from", 1, true)
    end, 60)
    local text = said():gsub("^%s+", ""):gsub("\n+", " / ")
    S.closeAll()
    return text
end

function steps.A3()
    keep("before_sync")
    local text = firstSync()
    S.note("told:", text)
    S.check(text:find("^Uploaded to the cloud folder:") ~= nil and #C.names() > 5, "the first device's chats and results go to the cloud")
    same(kept("before_sync"), state(), "and stay as they are here")
end

function steps.B3()
    keep("before_sync")
    local text = firstSync()
    S.check(text == "Nothing to sync: there are no changes on this device or in the cloud folder.", "what the backup brought is known again: " .. text)
    same(kept("before_sync"), state(), "nothing arrives twice")
end

-- ── Device B: KOReader is closed in the middle of a restore ─────────────────

-- The other device's backup, to be restored with Replace
local function theirBackup()
    open("View Backups")
    for _idx, b in ipairs(S.buttons()) do
        if not b.text:find("restore point", 1, true) and b.text:find("^%d") then b.button:onTapSelectButton() break end
    end
    S.settle()
    S.tap("○ Replace")
end

function steps.B4()
    chat("b9", "And since then?", "The tide went out.", "Since the backup")
    assert(ActionCache.setSummaryCache(FERRY, "A summary made since.", 1, { model = "fixture", used_book_text = true }))
    ActionCache.clearXrayLadder(ORCHARD)
    S.features({ provider = "groq" })
    S.plugin:_reloadSettingsFromDisk()
    S.plugin.settings:flush()
    G_reader_settings:flush()
    keep("before_the_cut")

    -- (no warning, as when the battery is empty: with some of the books done, and some not)
    local Waiting = require("koassistant.ui.waiting")
    local message = Waiting.message
    Waiting.message = function(o)
        local shown, moved = message(o), 0
        local move = shown.move
        shown.move = function()
            moved = moved + 1
            if moved == 8 then
                S.note("killed; the chats of the book:", (read(BookStore.pathFor(FERRY, "koassistant_chats.lua")) or ""):find("b9", 1, true)
                    and "as they were" or "the backup's")
                write(S.RUN .. "/killed", "")
                io.stdout:flush()
                os.execute("kill -9 $PPID")
            end
            return move()
        end
        return shown
    end
    theirBackup()
    restore()
    error("it was to be killed on the way")
end

function steps.B5()
    local text = said()
    S.note("told:", (text:gsub("\n+", " / ")))
    S.shot("undone")
    S.check(text:find("KOReader was closed during a restore. The restore was undone.\n\nNo data was changed.", 1, true) ~= nil,
        "the next start undoes it, and says so")
    S.closeAll()
    S.check(nothingLeft(), "nothing is left behind")
    same(kept("before_the_cut"), state(), "all is as it was before that restore")
    S.open("The Orchard")
    S.check(not said():find("closed during a restore", 1, true), "said once")
    theirBackup()
    restore()
    S.closeAll()
    S.check(chatsOf(FERRY) == "a1" and #ActionCache.getXrayLadder(ORCHARD) > 0, "and the backup can be restored")
end

steps[SITTING]()
S.finish()
