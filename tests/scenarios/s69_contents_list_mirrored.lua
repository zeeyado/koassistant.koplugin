--[[
The sign that opens a chapter's branch, in an interface that reads from right to left (B627).

The plugin's two lists of a book's contents (the section picker, and the X-Ray browser's Mentions
by chapter) are KOReader's own list: the first third of a row with chapters inside it opens and
closes them, the rest of the row picks the chapter. KOReader's interface in Arabic, Hebrew or
Persian is drawn the other way round, the signs at the right, and there both ends of the row
opened the branch: a tap at the left end of a chapter's row could not pick it. Taps on the rows
themselves, in both lists, in both directions of the interface.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local BD = require("ui/bidi")
local UIManager = S.UIManager
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayBrowser = require("koassistant.xray.xray_browser")

local body = {}
for i = 1, 4 do body[i] = "<h1 id='c" .. i .. "'>Chapter " .. i .. "</h1><p>Hesper Dunn steers past the lamp.</p>" end
local book = S.makeEpub(S.BOOKS, "the_strait", "The Strait", { table.concat(body, "<p style='page-break-before: always'>…</p>") },
    { { "Part One", "c1" }, { "Chapter 1", "c1", 2 }, { "Chapter 2", "c2", 2 }, { "Part Two", "c3" }, { "Chapter 4", "c4", 2 } })
S.open(book)
ActionCache.setXrayCache(book, '{"type":"fiction","characters":[{"name":"Hesper Dunn","role":"pilot","description":"Steers."}]}',
    1, { model = "test", used_book_text = true, full_document = true })

-- KOReader's list in a window on top
local function listOnTop()
    local found
    local function walk(w, depth)
        if type(w) ~= "table" or depth > 6 or found then return end
        if w.item_table and w.item_group then found = w return end
        for i = 1, #w do walk(w[i], depth + 1) end
    end
    walk(S.top(), 0)
    return found
end
local function rows(menu)
    local out = {}
    for _idx, it in ipairs(menu.item_table) do out[#out + 1] = (it.text:gsub("^%s+", "")) end
    return table.concat(out, " | ")
end
-- A finger on the row with this text, at `share` of its width from the left
local function tapRow(menu, text, share)
    UIManager:forceRePaint()
    for i = 1, #menu.item_group do
        local row = menu.item_group[i]
        if row.entry and row.entry.text and row.entry.text:find(text, 1, true) then
            local dimen = row[1].dimen
            row:onTapSelect(nil, { pos = { x = dimen.x + share * dimen.w, y = dimen.y + dimen.h / 2 } })
            S.settle()
            return true
        end
    end
    error("no row " .. text .. " in: " .. rows(menu))
end

-- The two lists: how each is opened, and what tells that a chapter was picked
local picked
local LISTS = {
    { name = "the section picker", open = function()
        S.plugin:_showSectionPicker(nil, { title = "Which section?", on_select = function(entry) picked = entry.title end })
    end },
    { name = "Mentions by chapter", open = function()
        S.plugin:showCacheViewer({ name = "X-Ray", key = "_xray_cache", data = ActionCache.getXrayCache(book) })
        S.settle()
        local showMentions = XrayBrowser.showMentions
        XrayBrowser.showMentions = function(browser, chapter)
            picked = type(chapter) == "table" and chapter.title or chapter
            return showMentions(browser, chapter)
        end
        XrayBrowser:showMentions("all")
        S.settle()
        picked = nil
        XrayBrowser:showChapterPicker("all")
        XrayBrowser._restore = function() XrayBrowser.showMentions = showMentions end
    end },
}
for _d, direction in ipairs({ { "left to right", false, 0.1, 0.9 }, { "right to left", true, 0.9, 0.1 } }) do
    G_reader_settings:saveSetting("dev_reverse_ui_layout_mirroring", direction[2])
    BD.setup("en")
    S.check(BD.mirroredUILayout() == direction[2], "(the interface is drawn from " .. direction[1] .. ")")
    for _l, list in ipairs(LISTS) do
        local name = list.name .. ", " .. direction[1] .. ": "
        picked = nil
        list.open()
        S.settle()
        local menu = listOnTop()
        local before = rows(menu)
        tapRow(menu, "Part Two", direction[3])
        S.check(picked == nil and rows(menu) ~= before and rows(menu):find("Chapter 4", 1, true) ~= nil,
            name .. "a tap on the sign opens the chapters inside: " .. rows(menu))
        S.shot((_l == 1 and "picker_" or "mentions_") .. (direction[2] and "rtl" or "ltr"))
        tapRow(menu, "Part Two", direction[4])
        S.check(picked == "Part Two", name .. "a tap at the row's other end picks the chapter: " .. tostring(picked) .. "; " .. rows(menu))
        S.closeAll()
        if XrayBrowser._restore then XrayBrowser._restore() XrayBrowser._restore = nil end
    end
end
S.finish()
