--[[
The crossed-out marks beside an action's name (B920) on KOReader's real fonts
and text widgets.

A mark after an action's name says what a tap will use; crossed out, it says
the action needs the thing and cannot have it here. The crossed copies are
glyphs of a small font of the plugin's own, put at the end of KOReader's
fallback fonts at run time. The unit tests hold the rule and the font's file;
this holds what they cannot:
  * nothing is registered while the marks are off, or while nothing is
    crossed out, and the name it is registered by opens on KOReader's
    releases as well as on its nightlies;
  * each crossed mark is drawn from our font, regular and bold, in the size
    of a button, and takes the plain mark's room;
  * a text already on the screen and a text drawn anew keep their pixels, a
    character no font has (its box now comes from our font, the last one)
    keeps its room, and a face that had looked through all of KOReader's fonts
    finds ours;
  * the input window's buttons follow its chips at once: a chip that is on
    marks the actions that take it, and crosses out nothing;
  * the window, the highlight menu, Quick Actions and the lists that name
    actions cross out only what stops an action, and an action has the same
    marks in all of them.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local ffi = require("ffi")
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
local BB = require("ffi/blitbuffer")
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_data_access_indicators = false, enable_web_search = false, enable_book_tools = false,
    quick_answer_default = false })
S.open("Mock Series 3")
W.prose(4)
local MarkFont = require("koassistant.ui.mark_font")
local MARKS = require("koassistant.prompts.action_service").MARKS
local X = MarkFont.CROSSED
local OURS = "KOAssistantMarks-Regular.ttf"

-- ── A text as KOReader draws it ─────────────────────────────────────────────

local function paint(w)
    local size = w:getSize()
    local bb = BB.new(size.w + 4, size.h + 4)
    bb:fill(BB.COLOR_WHITE)
    w:paintTo(bb, 2, 2)
    local bytes = ffi.string(ffi.cast("const char*", bb.data), bb.stride * bb.h)
    bb:free()
    return bytes, size.w
end

local function widget(text, bold)
    -- (a button's own face: ui/widget/button)
    return TextWidget:new{ text = text, face = Font:getFace("cfont", 20), bold = bold }
end

-- the font file each glyph of a drawn text came from, "missing" for none
local function fontsOf(w)
    local out = {}
    for _idx, g in ipairs(w._xshaping or {}) do
        local face = w.face.getFallbackFont(g.font_num)
        out[#out + 1] = g.glyph == 0 and "missing" or tostring(face and face.orig_font):match("([^/]+)$")
    end
    return out
end

local function hasInk(bytes)
    return bytes:find("[^\255]") ~= nil
end

-- the action's button in a window: its text after the action's name
local function marks(name)
    for _idx, t in ipairs(S.texts()) do
        if type(t) == "string" and t:sub(1, #name) == name then
            local rest = t:sub(#name + 1)
            if rest == "" then return "" end
            if rest:sub(1, 1) == " " and not rest:match("^ [%a%(]") then return rest:sub(2) end
        end
    end
    return nil
end

local function says(state, expected)
    local wrong = {}
    for name, want in pairs(expected) do
        local got = marks(name)
        if got ~= want then wrong[#wrong + 1] = name .. ": \"" .. tostring(got) .. "\", expected \"" .. want .. "\"" end
    end
    S.check(#wrong == 0, state .. (#wrong > 0 and (" (" .. table.concat(wrong, "; ") .. ")") or ""))
    if #wrong > 0 then S.note("there:", table.concat(S.texts(), " | ")) end
end

local function openMenu()
    S.closeAll()
    if S.ui.highlight.clear then S.ui.highlight:clear() end
    W.select(12, 9)
    W.highlightMenu()
end

local function openWindow()
    openMenu()
    S.tap({ "^Chat/Action" })
    -- (a home without the emoji font is asked once whether to install it)
    if S.find("Not now") then S.tap("Not now") end
end

-- ── Before any mark is crossed out ──────────────────────────────────────────

local own_fonts = #Font.fallbacks
-- (letters of several of KOReader's own fallback fonts)
local PLAIN = "Explain in Context \u{2713} \u{0639}\u{0631}\u{0628}\u{064A} \u{4E2D}\u{6587} \u{0905}"
local on_screen = widget(PLAIN)
local before = paint(on_screen)
local bold_before = paint(widget(PLAIN, true))
local UNKNOWN = "A\u{0378}B"
local _unknown_before, unknown_width = paint(widget(UNKNOWN))
-- a face that has looked through every font KOReader has, and found nothing
local lost = widget(X.web)
paint(lost)
S.check(fontsOf(lost)[1] == "missing", "none of KOReader's own fonts has a glyph at our code points")

W.features({ enable_web_search = true })
openWindow()
says("the marks off: names alone, with web search on", { ["Explain"] = "", ["Connect"] = "", ["Fact Check"] = "" })
S.check(#Font.fallbacks == own_fonts, "and KOReader's fonts are as they were")

-- (its source popup offers the book's text and a search of it: both marks)
local EITHER = MARKS.book_text .. MARKS.book_search
W.features({ enable_data_access_indicators = true, enable_web_search = false })
openWindow()
says("the marks on, every chip off: nothing is crossed out", {
    ["Explain"] = "", ["Connect"] = "", ["Fact Check"] = MARKS.web, ["Explain in Context"] = EITHER })
S.check(#Font.fallbacks == own_fonts, "and the font is still not needed")
S.shot("window_chips_off")

-- ── The window's chips: a mark where the action takes it, else nothing ──────

S.tap({ "^🌐 OFF" })
says("the Web chip on: who searches, and no mark on who does not", {
    ["ELI5"] = "", ["Elaborate"] = "", ["Explain"] = "", ["Summarize"] = "", ["Translate"] = "",
    ["Explain in Context"] = EITHER,
    ["Connect"] = MARKS.web, ["Fact Check"] = MARKS.web, ["AI Wiki"] = MARKS.web, ["Counterpoint"] = MARKS.web })
S.shot("window_web_on")
S.tap({ "^🔍 OFF" })
says("Text on too, which is for what is typed: no mark changes", {
    ["Explain"] = "", ["Connect"] = MARKS.web, ["Fact Check"] = MARKS.web, ["Explain in Context"] = EITHER })
S.shot("window_web_and_text_on")
S.tap({ "^⚡ OFF" })
says("and Quick: who takes the preset, which turns the search of the book off", {
    ["ELI5"] = MARKS.quick, ["Explain"] = MARKS.quick, ["Explain in Context"] = MARKS.book_text .. MARKS.quick,
    ["Translate"] = "", ["Summarize"] = "", ["Fact Check"] = MARKS.web })
S.shot("window_all_on")
S.check(#Font.fallbacks == own_fonts, "nothing is crossed out whatever is on: the font is still not needed")

-- ── An action that always searches, at a provider that cannot ───────────────

S.closeAll()
W.features({ provider = "mistral", api_keys = { mistral = "sk-scenario-not-a-key" }, enable_web_search = true })
openWindow()
says("a provider without web search: what always searches is crossed out, and nothing else", {
    ["Fact Check"] = X.web, ["Connect"] = "", ["Explain"] = "" })
S.shot("window_no_web")
S.check(#Font.fallbacks == own_fonts + 1 and Font.fallbacks[#Font.fallbacks]:match("([^/]+)$") == OURS,
    "the marks' font stands after KOReader's own, once")
-- KOReader's releases put their fonts folder before every name they are given, a
-- full path too; the KOReader these scenarios run on may be a nightly that does not
S.check(pcall(require("ffi/freetype").newFaceSize, require("fontlist").fontdir .. "/" .. Font.fallbacks[#Font.fallbacks], 20),
    "by a name that opens it from inside KOReader's own fonts folder, as its releases do")

-- the button on the screen draws it from there
do
    local shaped
    for _idx, b in ipairs(S.buttons()) do
        local label = b.text == "Fact Check " .. X.web and b.button.label_widget
        if label and label._xshaping then shaped = fontsOf(label) end
    end
    S.check(shaped ~= nil and shaped[#shaped] == OURS, "the button on the screen draws the crossed mark from it: "
        .. tostring(shaped and shaped[#shaped]))
end

-- every crossed mark, in both weights, beside the plain one
do
    local bad = {}
    for name, glyph in pairs(X) do
        for _idx, bold in ipairs({ false, true }) do
            local w, plain = widget(glyph, bold), widget(MARKS[name], bold)
            local bytes, width = paint(w)
            local plain_bytes, plain_width = paint(plain)
            if fontsOf(w)[1] ~= OURS or not hasInk(bytes) then
                bad[#bad + 1] = name .. " is not drawn"
            elseif fontsOf(plain)[1] == "NotoEmoji-Regular.ttf" and width ~= plain_width then
                bad[#bad + 1] = name .. " takes " .. width .. ", the plain mark " .. plain_width
            elseif bytes == plain_bytes then
                bad[#bad + 1] = name .. " looks like the plain mark"
            end
        end
    end
    S.check(#bad == 0, "all nine crossed marks are drawn from our font, regular and bold, in the plain mark's room"
        .. (#bad > 0 and (": " .. table.concat(bad, "; ")) or ""))
end

S.check(paint(on_screen) == before, "a text already on the screen keeps its pixels")
S.check(paint(widget(PLAIN)) == before, "the same text drawn anew too")
S.check(paint(widget(PLAIN, true)) == bold_before, "and in bold")
do
    local w = widget(UNKNOWN)
    local bytes, width = paint(w)
    S.check(fontsOf(w)[2] == "missing" and hasInk(bytes) and width == unknown_width,
        "a character no font has is still a box, as wide as before (" .. unknown_width .. ", now " .. width .. ")")
end
do
    local found = widget(X.web)
    paint(found)
    S.check(fontsOf(found)[1] == OURS, "a face that had looked through every font finds the new one")
end

-- ── The menus and the lists: the same marks for the same action ─────────────

S.closeAll()
W.features({ provider = "anthropic", enable_book_tools = true })
openMenu()
says("the highlight menu with web search on for all books: nothing crossed out", {
    ["Explain"] = "", ["Quick Explain"] = "", ["Summarize"] = "", ["Quick Define"] = "" })
do
    local AS = S.plugin.action_service
    for _idx, id in ipairs({ "explain_in_context", "connect", "fact_check" }) do
        if not AS:isInHighlightMenu(id) then AS:addToHighlightMenu(id) end
    end
    local function nameAndMarks(text)
        for _idx, name in ipairs({ "Explain in Context", "Connect", "Fact Check", "Summarize" }) do
            local at, to = text:find(name, 1, true)
            -- (a tick, a place and a star may stand before the name, more words after the marks)
            if at and not text:sub(1, at - 1):find("%a") then
                return name, (text:sub(to + 1):match("^ ([\194-\244][\128-\244]*)") or "")
            end
        end
    end
    local function gather(texts)
        local out = {}
        for _idx, t in ipairs(texts) do
            local name, found = nameAndMarks(type(t) == "string" and t or "")
            if name and out[name] == nil then out[name] = found end
        end
        return out
    end
    local function rows(items)
        local texts = {}
        for _idx, item in ipairs(items or {}) do texts[#texts + 1] = item.text end
        return texts
    end
    openMenu()
    local menu = gather(S.texts())
    S.tap({ "^Chat/Action" })
    local places = { ["the chat window"] = gather(S.texts()) }
    S.closeAll()
    for place, open in pairs({ ["Manage Actions"] = "showPromptsManager", ["the menu's editor"] = "showHighlightMenuManager" }) do
        S.plugin[open](S.plugin)
        S.settle()
        places[place] = gather(rows(S.top().item_table))
        S.closeAll()
    end
    places["the bypass picker"] = gather(rows(S.plugin:buildHighlightBypassActionMenu()))
    S.check(menu["Explain in Context"] == EITHER and menu["Connect"] == MARKS.web
        and menu["Fact Check"] == MARKS.web and menu["Summarize"] == "",
        "the highlight menu, Web and Text on for all books: the text or a search of it, the web, the web, nothing")
    for place, there in pairs(places) do
        local wrong = {}
        for name, marks_there in pairs(menu) do
            if there[name] ~= marks_there then
                wrong[#wrong + 1] = name .. " \"" .. tostring(there[name]) .. "\", the menu \"" .. marks_there .. "\""
            end
        end
        S.check(#wrong == 0, place .. " gives the four the same marks" .. (#wrong > 0 and (": " .. table.concat(wrong, "; ")) or ""))
    end
end

W.features({ provider = "anthropic", enable_book_text_extraction = "never" })
S.plugin:onKOAssistantQuickActions()
S.settle()
says("Quick Actions with the book's text on Never: what needs it is refused, and says so", {
    ["X-Ray"] = X.book_text, ["Document Summary"] = X.book_text,
    -- (the source popup opens with AI knowledge picked, and such a run follows the web search setting)
    ["Key Arguments"] = MARKS.web, ["Extract Key Insights"] = MARKS.web, ["About"] = MARKS.web })
S.shot("quick_actions_text_never")
S.closeAll()

W.features({ enable_book_text_extraction = true })
S.plugin:onKOAssistantBookChat()
S.settle()
says("the book's window with web search on: with the book's text to read they do not search", {
    ["Key Arguments"] = MARKS.book_text, ["Extract Key Insights"] = MARKS.book_text,
    ["About"] = MARKS.web, ["Reviews"] = MARKS.web })
S.shot("book_window_web_on")
S.closeAll()
W.features({ work_type = "paper" })
S.plugin:onKOAssistantBookChat()
S.settle()
says("and with the Type set to Paper they do", {
    ["Key Arguments"] = MARKS.book_text .. MARKS.web, ["Extract Key Insights"] = MARKS.book_text .. MARKS.web,
    ["Discussion Questions"] = MARKS.book_text })
S.shot("book_window_paper")
S.closeAll()

S.finish()
