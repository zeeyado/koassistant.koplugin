--[[
The emojis on a KOReader that has no font for them (B1196), which is every
KOReader as it comes: KOAssistant lends it its own while it runs, and installs
nothing. On KOReader's real fonts and text widgets:
  * for a reader who said No emojis, an emoji in a text shows all the same, and
    KOReader's own symbols are drawn as before;
  * the Setup Wizard's question turns them on, asked from KOReader's menu: that menu's
    rows have them as soon as the question is answered;
  * with them on, every emoji in the plugin's own texts comes from that one font,
    regular and bold (but for a cloud, which KOReader's Chinese font has too: that one
    stands before any font a reader or a plugin adds);
  * a text that was on the screen before keeps its pixels, and a font object that
    a menu keeps for the whole run finds the emojis too;
  * no file is copied and no setting of KOReader's is written;
  * an emoji font the reader has in KOReader goes first, and ours fills up what it
    lacks. One that is registered and was deleted since is none (before v0.27 the
    plugin installed one);
  * a reader who has never touched the switches has the emojis from the start;
  * our font file gone from the plugin's folder: said once, with the way to get it back.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local ffi = require("ffi")
local BB = require("ffi/blitbuffer")
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
local OURS = "NotoEmoji-Regular.ttf"

-- ── A text as KOReader draws it ─────────────────────────────────────────────

local function paint(w)
    local size = w:getSize()
    local bb = BB.new(size.w + 4, size.h + 4)
    bb:fill(BB.COLOR_WHITE)
    w:paintTo(bb, 2, 2)
    local bytes = ffi.string(ffi.cast("const char*", bb.data), bb.stride * bb.h)
    bb:free()
    return bytes
end

local function widget(text, bold, face)
    return TextWidget:new{ text = text, face = face or Font:getFace("cfont", 20), bold = bold }
end

-- the font file each glyph of a text comes from, "missing" for none
local function fontsOf(w)
    paint(w)
    local out = {}
    for _idx, g in ipairs(w._xshaping or {}) do
        local face = w.face.getFallbackFont(g.font_num)
        out[#out + 1] = g.glyph == 0 and "missing" or tostring(face and face.orig_font):match("([^/]+)$")
    end
    return out
end

local function place()
    for i, name in ipairs(Font.fallbacks) do
        if name:match("([^/]+)$") == OURS then return i end
    end
end

local function utf8char(n) return require("util").unicodeCodepointToUtf8(n) end

-- every emoji in the plugin's own texts
local function ourEmojis()
    local seen, out = {}, {}
    local function add(char)
        if not seen[char] then
            seen[char] = true
            out[#out + 1] = char
        end
    end
    local lfs = require("libs/libkoreader-lfs")
    local function walk(path)
        if lfs.attributes(path, "mode") == "directory" then
            for name in lfs.dir(path) do
                if name:sub(1, 1) ~= "." then walk(path .. "/" .. name) end
            end
        elseif path:match("%.lua$") then
            local f = assert(io.open(path, "r"))
            for line in f:lines() do
                -- (the pictographs, and the older symbols that are written with an emoji's sign after them)
                for char in line:gmatch("\240\159[\128-\191][\128-\191]") do add(char) end
                for char in line:gmatch("(\226[\128-\191][\128-\191])\239\184\143") do add(char) end
                -- (and either of them written as a code)
                for code, after in line:gmatch("\\u{(%x+)}(\\?u?{?%x*)") do
                    local n = tonumber(code, 16)
                    if n >= 0x1F000 and n < 0x20000 or n < 0x3000 and after:upper() == "\\U{FE0F" then add(utf8char(n)) end
                end
            end
            f:close()
        end
    end
    walk(S.PLUGIN .. "/koassistant")
    walk(S.PLUGIN .. "/main.lua")
    for _name, mark in pairs(require("koassistant.prompts.action_service").MARKS) do add(mark) end
    return out
end

-- which of them come from another font than ours, or from none
local KOREADERS = { ["\u{2601}"] = "NotoSansCJKsc-Regular.otf" }   -- (Sync Now's sign, a line drawing as ours are)
local function notOurs()
    local wrong = {}
    for _idx, char in ipairs(ourEmojis()) do
        for _j, bold in ipairs({ false, true }) do
            local from = fontsOf(widget(char, bold))[1]
            if from ~= (KOREADERS[char] or OURS) then wrong[#wrong + 1] = char .. " (" .. tostring(from) .. ")" break end
        end
    end
    return wrong
end

-- ── KOReader before the plugin is loaded ────────────────────────────────────

local own_fonts = #Font.fallbacks
-- (letters and symbols of several of KOReader's own fallback fonts, two of them also in the emoji font)
local PLAIN = "Explain \u{2713} \u{0639}\u{0631}\u{0628}\u{064A} \u{4E2D}\u{6587} \u{0905} \u{2699} \u{26A1}"
local on_screen, on_screen_bold = widget(PLAIN), widget(PLAIN, true)
local before, bold_before = paint(on_screen), paint(on_screen_bold)
-- a face that has looked through all of KOReader's fonts, kept by a menu for the whole run
local kept = Font:getFace("cfont", 22)
S.check(fontsOf(widget("\u{1F600}", false, kept))[1] == "missing", "KOReader has no font for an emoji")

-- ── A reader who said No emojis ─────────────────────────────────────────────

S.features({ provider = "anthropic", setup_wizard_completed = true })
S.open("Mock Series 3")
S.check(place() == own_fonts + 1, "the plugin is loaded and its icons are off: its font stands after KOReader's own")
S.check(fontsOf(widget("\u{1F600}"))[1] == OURS, "an emoji in a text is drawn")
S.check(fontsOf(widget("\u{1F600}", false, kept))[1] == OURS, "by a font object from before it came too")
S.check(paint(widget(PLAIN)) == before and paint(widget(PLAIN, true)) == bold_before, "KOReader's own symbols look as before")
local with_emoji = widget("\u{1F600} " .. PLAIN)
local with_emoji_before = paint(with_emoji)

-- ── With them on ────────────────────────────────────────────────────────────

S.plugin:onKOAssistantAISettings()
S.settle()
S.shot("panel_without")
S.closeAll()
-- a menu's rows as they are drawn: each keeps the words it was made with
local function drawnRows(menu)
    local out = {}
    for _idx, row in ipairs(menu.item_group) do
        if row.item_frame then out[#out + 1] = row.item_frame[1][2].text end
    end
    return table.concat(out, " | ")
end
local menu = S.menuPath({ "KOAssistant", "Setup Wizard" }) or S.menu()
S.check(drawnRows(menu):find("[\240-\244]") == nil, "KOReader's menu, our rows in it, without emojis: " .. drawnRows(menu))
S.tap({ "^Emoji icons: " })
S.check(table.concat(S.texts(), " | ") == "○ Show emojis | ● No emojis | Cancel | Save", "the wizard's question, asked from it")
S.tap("○ Show emojis")
S.tap("Save")
S.tap("Close")
S.settle()
S.check(S.menu() == menu and select(2, drawnRows(menu):gsub("[\240-\244]", "")) > 3, "answered, that menu has them, with nothing opened again: " .. drawnRows(menu))
S.shot("menu_with")
S.closeMenu()
S.check(place() == Font.additional_fallback_insert_indice, "turned on: it stands where KOReader puts a reader's own fonts")
do
    local wrong = notOurs()
    S.check(#wrong == 0, #ourEmojis() .. " emojis in the plugin's texts, each drawn from its own font, regular and bold"
        .. (#wrong > 0 and (": not " .. table.concat(wrong, ", ")) or ""))
end
S.check(paint(on_screen) == before and paint(on_screen_bold) == bold_before, "a text on the screen keeps its pixels")
S.check(paint(with_emoji) == with_emoji_before, "one with an emoji too")
S.check(fontsOf(widget("\u{1F4DA}\u{1F916}", true, kept))[1] == OURS, "a kept font object goes on finding them")
S.plugin:onKOAssistantAISettings()
S.settle()
S.shot("panel_with")
S.closeAll()

-- ── Nothing of KOReader's is written ────────────────────────────────────────

local lfs, data = require("libs/libkoreader-lfs"), require("datastorage"):getDataDir()
S.check(G_reader_settings:readSetting("font_ui_fallbacks") == nil, "no font is registered in KOReader's settings")
S.check(lfs.attributes(data .. "/fonts/" .. OURS, "mode") == nil, "and none was copied into its folder")

-- ── KOReader's own emoji font, and one that is gone ─────────────────────────

local MarkFont = require("koassistant.ui.mark_font")
local ours, first = MarkFont._path(MarkFont.EMOJI), Font.additional_fallback_insert_indice
-- KOReader as it starts, with that font of the reader's in its list
local function startWith(name)
    for i = #Font.fallbacks, 1, -1 do
        if Font.fallbacks[i]:match("([^/]+)$") == OURS then table.remove(Font.fallbacks, i) end
    end
    if name then table.insert(Font.fallbacks, first, name) end
    for hash in pairs(Font.faces) do Font.faces[hash] = nil end
    MarkFont.reset()
    S.plugin:updateConfigFromSettings()
end
-- (the plugin's file by another name is a file of the reader's)
startWith("../" .. ours)
S.check(Font.fallbacks[first] == "../" .. ours and Font.fallbacks[first + 1] == ours and #Font.fallbacks == own_fonts + 2,
    "a KOReader with an emoji font of the reader's: that one first, ours right behind it")
S.check(#notOurs() == 0, "and every emoji shows")
startWith("/gone/" .. OURS)
S.check(Font.fallbacks[first] == ours and #notOurs() == 0, "one that was deleted: ours stands before it, and every emoji shows")

-- ── A reader who has never touched the switches ─────────────────────────────

S.emojisAsShipped(S.plugin.settings)
startWith(nil)
S.check(place() == first and #notOurs() == 0, "nothing set: every emoji shows from the start")
S.plugin:onKOAssistantAISettings()
S.settle()
S.check(select(2, table.concat(S.texts(), " | "):gsub("[\240-\244]", "")) > 3, "and the panel has them: " .. table.concat(S.texts(), " | "))
S.closeAll()

-- ── Our font file gone from the plugin's folder ─────────────────────────────

do
    local path = MarkFont._path
    MarkFont._path = function(file) return file ~= MarkFont.EMOJI and path(file) or nil end
    startWith(nil)
    S.settle()
    local w = S.top()
    local said = type(w) == "table" and tostring(w.text) or ""
    -- (the plugin's folder by its own name, which in a run is not koassistant.koplugin)
    S.check(said:find("/fonts/NotoEmoji-Regular.ttf", 1, true) ~= nil and said:find("Installing KOAssistant again", 1, true) ~= nil,
        "the reader is told what is missing and how to get it back: " .. said:gsub("\n+", " / "))
    S.shot("font_missing")
    S.closeAll()
    S.plugin:updateConfigFromSettings()
    S.settle()
    S.check(S.top() == S.ui, "once, not at every change of a setting")
    require("koassistant.ui.setup_wizard").stepIcons(S.plugin, { force = true, single = true }, function() end)
    S.settle()
    S.check(tostring(S.top().title or ""):find("font file is missing", 1, true) ~= nil
        or tostring(S.top().text or ""):find("font file is missing", 1, true) ~= nil, "and where the reader asks for the emojis")
    S.shot("question_font_missing")
    S.closeAll()
    MarkFont._path = path
    S.plugin:updateConfigFromSettings()
    S.check(place() == first and MarkFont.emojiProblem() == nil, "the file is back: the emojis show with the next change of a setting, with no restart")
end

S.finish()
