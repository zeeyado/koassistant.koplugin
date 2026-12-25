--[[
The chat window's row of buttons as KOReader draws it (B744, B1055), with the
fonts and the translations a reader has.

  1. The icons: each one is a glyph of KOReader's own symbols font, and no font
     that is asked before it has a glyph of its own at that place.
  2. The chat window as shipped: Reply with its icon and its word, icons for
     the rest, Close in the corner; the buttons are equally wide, equally high,
     and fill the window's width to the pixel.
  3. A long press on an icon says its name, a greyed one's too, and the words
     are still there once the finger has lifted (KOReader takes a notice off at
     the next touch); one whose button has choices of its own opens those.
  4. The same row in words is as high.
  5. In every language of the app: with icons every button stands on the row
     at the size of words; with words every label is whole, none cut and none
     drawn smaller than the rest, and what has no room is under More….
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local lfs = require("libs/libkoreader-lfs")
local Event = require("ui/event")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = S.UIManager
local WindowButtons = require("koassistant.ui.window_buttons")
local gettext = require("koassistant.core.gettext")

S.shippedSettings()
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic }, enable_streaming = false })
S.open("Mock Series 3")
local book = S.ui.document.file

local Manager = require("koassistant.chat.chat_history_manager")
local MessageHistory = require("koassistant.request.message_history")
local ChatHistoryDialog = require("koassistant.chat.chat_history_dialog")

-- ── 1. The icons ────────────────────────────────────────────────────────────
do
    local wrong, n = {}, 0
    local charcode = require("ffi/util").utf8charcode
    local fonts = { "cfont" }
    for _idx, name in ipairs(Font.fallbacks) do fonts[#fonts + 1] = name end
    -- (the rows' icons, and the few that stand among the menus' emojis)
    local all = {}
    for name, icon in pairs(WindowButtons.ICONS) do all[name] = icon end
    for name, icon in pairs(require("koassistant.core.constants").SIGNS) do all["sign of " .. name] = icon end
    for name, icon in pairs(all) do
        n = n + 1
        local code, found = charcode(icon), nil
        for _idx, font in ipairs(fonts) do
            local ok, face = pcall(Font.getFace, Font, font, 21)
            if ok and face and face.ftsize:hasGlyph(code) then
                found = font
                break
            end
        end
        if not (found and found:find("symbols.ttf", 1, true)) then
            wrong[#wrong + 1] = name .. " (" .. tostring(found) .. ")"
        end
    end
    S.check(n > 30 and #wrong == 0, n .. " icons, all of them in KOReader's symbols font"
        .. (#wrong > 0 and (", but: " .. table.concat(wrong, ", ")) or ""))
end

-- ── The windows ─────────────────────────────────────────────────────────────
local history = MessageHistory:new(nil, nil)
history:addUserMessage("The passage.", true)
history:addUserMessage("Who keeps the lamp?", false)
history:addAssistantMessage("The keeper's daughter keeps it.", "claude-haiku-5-5")
local id = Manager:new():saveConversation(history, { path = book, ui = S.ui, highlighted_text = "the lamp room",
    config = { provider = "anthropic", features = {} }, book_metadata = { title = "A title", author = "An author" } })
local function chatWindow(features)
    S.closeAll()
    if features then W.features(features) end
    Manager:new():setLastOpenedChat(book, id)
    S.plugin:onKOAssistantContinueLastOpened()
    S.settle(1)
    UIManager:forceRePaint()
    return ChatHistoryDialog.current_chat_viewer
end
-- The row on the screen: every button with its place, its words, its size
local function row(v)
    local out, ids = {}, {}
    for id, b in pairs(v.button_table.button_by_id) do ids[b] = id end
    for _idx, b in ipairs(v.button_table.buttons_layout[1]) do
        out[#out + 1] = { id = ids[b], text = b.text, button = b, w = b.dimen.w, h = b.dimen.h, x = b.dimen.x, y = b.dimen.y,
            size = b.label_widget and b.label_widget.face and b.label_widget.face.orig_size,
            cut = b.label_widget and b.label_widget.isTruncated and b.label_widget:isTruncated() or false }
    end
    return out
end
local function each(list, field)
    local out = {}
    for i, b in ipairs(list) do out[i] = tostring(b[field]) end
    return table.concat(out, " ")
end
local function spread(list, field, from)
    local least, most = math.huge, 0
    for i = from or 1, #list do
        least, most = math.min(least, list[i][field]), math.max(most, list[i][field])
    end
    return most - least
end

-- ── 2. As shipped ───────────────────────────────────────────────────────────
local v = chatWindow()
if not S.check(v and #v.button_table.buttons_layout == 1, "the chat opens, with one row of buttons") then S.finish() end
local icons = row(v)
S.check(each(icons, "id") == "ask_another_question copy_chat save_to_note save_to_notebook top bottom more close",
    "Reply, Copy, Save to Note, Notebook, the two arrows, More… and Close (" .. each(icons, "id") .. ")")
S.check(icons[1].text == WindowButtons.ICONS.ask_another_question .. "  " .. gettext("Reply")
    and icons[2].text == WindowButtons.ICONS.copy_chat and icons[7].text == WindowButtons.ICONS.more
    and icons[8].text == WindowButtons.ICONS.close,
    "Reply with its word, icons for the rest")
S.check(spread(icons, "h") == 0 and spread(icons, "w", 2) <= 1, "equally high, and all but Reply equally wide ("
    .. each(icons, "w") .. ", " .. each(icons, "h") .. ")")
do
    local first, last = icons[1], icons[#icons]
    local across = last.x + last.w - first.x
    S.check(math.abs(across - v.button_table.width) <= 1, "they fill the row (" .. across .. " of " .. v.button_table.width .. ")")
end
S.shot("icons")

-- ── 3. A long press ─────────────────────────────────────────────────────────
local function hold(b)
    local at = Geom:new{ x = b.x + math.floor(b.w / 2), y = b.y + math.floor(b.h / 2), w = 0, h = 0 }
    for _idx, kind in ipairs({ "hold", "hold_release" }) do
        UIManager:sendEvent(Event:new("Gesture", { ges = kind, pos = at, time = require("ui/time").now() }))
    end
    -- (no settle: it would run a notice's timeout too)
    UIManager:forceRePaint()
    local top = S.top()
    return top ~= v and top or nil
end
do
    local said = hold(icons[5])
    S.check(said and tostring(said.text):find(gettext("First page"), 1, true), "a long press on an arrow says where it leads ("
        .. tostring(said and said.text) .. ")")
    if said then UIManager:close(said) end
    said = hold(icons[3])
    S.check(icons[3].button.enabled == false and said and tostring(said.text):find(gettext("Save to Note"), 1, true),
        "one on a greyed icon says which button it is (" .. tostring(said and said.text) .. ")")
    if said then UIManager:close(said) end
    said = hold(icons[2])
    S.check(said and #S.texts(said) > 3, "one on Copy opens what it can take (" .. table.concat(S.texts(said or {}), " | ") .. ")")
    if said then UIManager:close(said) end
    S.settle(1)
end

-- ── 4. The same in words ────────────────────────────────────────────────────
v = chatWindow({ window_button_icons = false })
local words = row(v)
S.check(words[1].text == icons[1].text and words[2].text == gettext("Copy"), "in words Reply keeps its icon ("
    .. each(words, "text") .. ")")
S.check(words[1].h == icons[1].h and spread(words, "h") == 0, "the row is as high as with icons")
S.shot("words")

-- ── 5. Every language ───────────────────────────────────────────────────────
local languages = {}
for entry in lfs.dir(S.PLUGIN .. "/locale") do
    if lfs.attributes(S.PLUGIN .. "/locale/" .. entry .. "/LC_MESSAGES/koassistant.po", "mode") == "file" then
        languages[#languages + 1] = entry
    end
end
table.sort(languages)
local function in_language(lang, with_icons)
    W.features({ ui_language = lang, window_button_icons = with_icons })
    gettext.reload()
    return row(chatWindow())
end
local short, cut, smaller, fewer = {}, {}, {}, {}
for _idx, lang in ipairs(languages) do
    local with = in_language(lang, true)
    local without = in_language(lang, false)
    if #with < #icons or with[1].size ~= icons[1].size then short[#short + 1] = lang end
    for _i, list in ipairs({ with, without }) do
        for _j, b in ipairs(list) do
            if b.cut then cut[#cut + 1] = lang .. ": " .. b.text end
        end
    end
    local size
    for _i, b in ipairs(without) do
        if not b.button.koa_sign and b.id ~= "top" and b.id ~= "bottom" then
            if size and b.size ~= size then smaller[#smaller + 1] = lang .. ": " .. b.text end
            size = size or b.size
        end
    end
    if #without < #words then fewer[#fewer + 1] = lang end
    S.note(string.format("%-6s icons %d at %s | words %d at %s: %s  [%s]", lang, #with, tostring(with[1].size),
        #without, tostring(without[1].size), each(without, "text"), each(without, "w")))
end
S.check(#languages >= 25, #languages .. " languages")
S.check(#short == 0, "with icons: every button on the row, at the size of words" .. (#short > 0 and ", not in " .. table.concat(short, " ") or ""))
S.check(#cut == 0, "no label is cut" .. (#cut > 0 and ": " .. table.concat(cut, " | ") or ""))
S.check(#smaller == 0, "in words: one size for a row's words" .. (#smaller > 0 and ", not " .. table.concat(smaller, " | ") or ""))
S.note("in words, a button more under More… in: " .. (#fewer > 0 and table.concat(fewer, " ") or "none"))
W.features({ ui_language = "auto", window_button_icons = true })
gettext.reload()

S.finish()
