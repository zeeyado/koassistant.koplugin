--[[
X-Ray Settings, the one window for all that is set about X-Rays, on a real screen (B1080).
What each row says and keeps is pinned by tests/unit/test_xray_settings.lua; here is what a
reader sees and does:

  1. The window and each of its pages: every row whole and in one letter size, nothing to
     scroll, also with nine values of the book's own; Back and a tap outside lead to the window.
  2. A list, a pick for this book, the row that says so; the box for a number; the list of the
     entry page's buttons; each leads back to the page it was opened from.
  3. The doors: Book Settings, and back there; All Settings…, whose rows say the same values.
  4. In the file browser, with no book: the values for all books.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager = S.UIManager
local ActionCache = require("koassistant.artifacts.action_cache")
local BookSettings = require("koassistant.books.book_settings")
local Schema = require("koassistant.ui.settings_schema")
local SettingsWindow = require("koassistant.ui.settings_window")

local first = S.book("Mock Series 1")
S.features({ enable_emoji_icons = false, enable_emoji_panel_icons = false })
S.open(first)
ActionCache.setXrayCache(first, '{"type": "fiction", "characters": [{"name": "Hesper Dunn", "description": "Keeps the mill."}]}',
    0.3, { model = "a model", used_book_text = true })

local function list() return table.concat(S.texts(), " | ") end
local function rowOf(pattern)
    for _i, t in ipairs(S.texts()) do if t:find(pattern) then return t end end
    return "(no row " .. pattern .. ": " .. list() .. ")"
end
-- A window whose rows all fit: nothing scrolls, no name is cut or drawn smaller than the next
local function whole(what)
    UIManager:forceRePaint()
    local w = S.top()
    local sizes, tight = {}, {}
    for _i, b in ipairs(S.buttons(w)) do
        local label = b.button.label_widget
        local size = label and label.face and label.face.orig_size
        if size then sizes[size] = true end
        if b.button.did_truncation_tweaks or (label and label.isTruncated and label:isTruncated()) then
            tight[#tight + 1] = b.text
        end
    end
    local many = 0
    for _size in pairs(sizes) do many = many + 1 end
    S.check(w.cropping_widget == nil, what .. ": nothing scrolls")
    S.check(many == 1 and #tight == 0, what .. ": one letter size, every row whole (" .. table.concat(tight, " | ") .. ")")
end
local function title() return tostring(S.top().title):match("^[^\n]+") end

-- ── 1. The window and its pages ─────────────────────────────────────────────
S.plugin:showFeaturePanel("xray_settings_menu")
S.settle()
S.note(list())
whole("1, the window")
S.shot("1_window")
local pages = {}
for _i, item in ipairs(Schema:getItemById("xray_settings_menu").items) do
    if item.items then pages[#pages + 1] = item end
end
S.check(#pages == 4, "1: four pages")
for i, page in ipairs(pages) do
    local name = Schema.nameOf(page)
    S.tap(name .. "…")
    S.note(name .. ": " .. list())
    S.check(title() == name, "1: the page " .. title())
    whole("1, " .. name)
    S.shot("1_page_" .. i)
    if i % 2 == 0 then S.tap("Back") else S.top():onClose() S.settle() end
    S.check(title() == "X-Ray Settings", "1: back at the window: " .. title())
end

-- ── 2. Lists, a number, the entry page's buttons ────────────────────────────
S.tap("Underlined Names & Cards…")
S.tap("Card Shows: First sentence ▾")
whole("2, a list with tabs")
S.shot("2_card_shows")
S.tap("○ Whole entry")
S.check(rowOf("^Card Shows") == "Card Shows: Whole entry (book) ▾", "2: " .. rowOf("^Card Shows"))
S.check(W.bookDS(first):readSetting(BookSettings.KEY_XRAY_CARD_LENGTH) == "full", "2: it is the book's")
S.tap("Connections on the Card: Always ▾")
S.check(title() == "Connections on the Card (all books)" and not list():find("Global", 1, true), "2: one value for all books: " .. title())
S.shot("2_all_books")
S.tap("Close")
-- (each of the nine with a value of the book's own, its longest words)
local ds = require("koassistant.storage.doc_settings").resolve(first, S.ui)
for key, value in pairs({
    [BookSettings.KEY_XRAY_MARKING] = true, [BookSettings.KEY_XRAY_MARKING_DENSITY] = "10",
    [BookSettings.KEY_XRAY_MARKING_FAMILIES] = "people_places", [BookSettings.KEY_XRAY_MARKING_TAP] = true,
    [BookSettings.KEY_XRAY_INTERCEPT] = true, [BookSettings.KEY_XRAY_AHEAD] = true,
    [BookSettings.KEY_XRAY_AHEAD_CARD] = "entry", [BookSettings.KEY_XRAY_CARD] = "footnote",
}) do ds:saveSetting(key, value) end
S.tap("Card Shows: Whole entry (book) ▾")
S.tap("Close")
S.note(list())
whole("2, all nine of the book's own")
S.shot("2_all_nine")
S.tap("Follow global for all of these")
S.check(not list():find("(book)", 1, true) and not list():find("Follow global", 1, true), "2: all follow again: " .. list())
S.tap("Back")
S.tap("Building & Updates…")
S.tap("Earlier Versions to Keep: 5 ▾")
S.shot("2_number")
S.check(tostring(S.top().title_text):find("Earlier Versions to Keep (all books)", 1, true) ~= nil, "2: the box for the number: " .. tostring(S.top().title_text))
S.top():onClose()
S.settle()
S.check(title() == "Building & Updates", "2: and the page under it: " .. title())
S.tap("Back")
S.tap("Lists & Entry Pages…")
S.tap("Entry Page Buttons: 4…")
S.shot("2_entry_buttons")
S.top():onClose()
S.settle()
S.check(title() == "Lists & Entry Pages", "2: from the list of buttons back to the page: " .. title())
S.tap("Entry Page Connections: One button ▾")
S.check(rowOf("^Connection Buttons per Entry") ~= nil, "2: the row of one choice, at the list's end")
S.shot("2_foot_row")
S.tap("Close")
S.tap("Back")
S.tap("Close")

-- ── 3. The doors ────────────────────────────────────────────────────────────
BookSettings.show({ plugin = S.plugin, ui = S.ui })
S.settle()
local before = title()
S.tap({ "^X%-Ray" })
S.check(title() == "X-Ray Settings", "3: Book Settings' X-Ray row opens it: " .. title())
S.tap("Close")
S.check(title() == before, "3: and Close leads back there: " .. title())
S.closeAll()
S.plugin:showFeaturePanel("xray_settings_menu")
S.settle()
S.tap("All Settings…")
-- (the Settings window: KOReader's menu in a frame of its own)
local menu
S.waitFor(function()
    for _i, w in ipairs(UIManager._window_stack) do
        local inner = w.widget[1]
        if type(inner) == "table" and inner.item_table and inner.item_table_stack then menu = inner end
    end
    return menu
end, 3)
S.check(menu ~= nil and SettingsWindow.titleOf(menu) == "X-Ray", "3: All Settings… opens the page: "
    .. tostring(menu and SettingsWindow.titleOf(menu) or list()))
if menu then menu:closeMenu() end
S.settle()
for _i, page in ipairs(pages) do
    local window = SettingsWindow.show(S.plugin, page.id)
    S.settle()
    UIManager:forceRePaint()
    local rows, cut = {}, {}
    for _j, item in ipairs(window.item_table) do rows[#rows + 1] = tostring(S.itemText(item)) end
    for _j, row in ipairs(window.item_group) do
        if row.text_truncated then cut[#cut + 1] = tostring(S.itemText(row.item)) end
    end
    S.note("Settings: " .. table.concat(rows, " | "))
    S.check(#cut == 0, "3: no row of the menu's page is cut: " .. table.concat(cut, " | "))
    if page.id == "xray_new" then
        S.check(table.concat(rows, " | "):find("Preset: Reference | Categories: ", 1, true) ~= nil, "3: the menu's rows say their values too")
        S.shot("3_settings_new_xrays")
    end
    window:closeMenu()
    S.settle()
end
S.closeAll()

-- ── 4. No book ──────────────────────────────────────────────────────────────
S.close()
S.fileManager()
S.plugin:showFeaturePanel("xray_settings_menu")
S.settle()
S.note(list())
whole("4, no book")
S.shot("4_no_book")
S.check(list():find("X-Ray Shows", 1, true) == nil and list():find("Automatic X-Ray (all books): Off ▾", 1, true) ~= nil, "4: the values for all books: " .. list())
S.tap("New X-Rays…")
S.check(list():find("Instructions", 1, true) == nil, "4: no row that is a book's alone: " .. list())
S.tap({ "^Depth: " })
S.check(not list():find("For this book", 1, true), "4: no tab for a book: " .. list())
S.shot("4_depth")
S.finish()
