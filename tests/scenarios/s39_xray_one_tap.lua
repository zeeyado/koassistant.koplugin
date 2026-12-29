--[[
One tap to the X-Ray (B1048), on KOReader's own screens.

A book with an X-Ray that reaches past the reader, a version at their place and the X-Ray of one
section they are in. As shipped the X-Ray tile of Quick Actions, the button in the input window and a
gesture open the X-Ray itself. What the popup has is in the opened X-Ray's menu (☰): the Section
X-Rays group with the sections, the version at the reader's place, and in Info where they are and what
comes next. A long press on the tile has the popup, and X-Ray Settings…, where the reader makes the
popup what a tap opens; closing the settings comes back to the long press. A book with no X-Ray gets
the popup whatever is set.

The rows themselves: tests/unit/test_xray_section_rows.lua; every case of the tap:
tests/unit/test_flow_xray_tap.lua. Nothing is asked of any model.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local Event = require("ui/event")
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayBrowser = require("koassistant.xray.xray_browser")
local UIManager = S.UIManager

local function chapter(n)
    local parts = { "<h2>Chapter " .. n .. "</h2>" }
    for i = 1, 60 do
        parts[#parts + 1] = "<p>Ilse Marrow put the toll ledger on the table and looked at the lamp for a long moment. "
            .. "The road below the ferry had flooded again, and nobody in the house wanted to say so first. This is line "
            .. i .. " of chapter " .. n .. ".</p>"
    end
    return table.concat(parts, "\n")
end
local function makeBook(id, title)
    local files = {}
    for n = 1, 10 do files[n] = chapter(n) end
    return S.makeEpub(S.BOOKS .. "/Tap " .. id, id, title, files)
end
local function xray(name)
    return '{"type": "fiction", "characters": [{"name": "' .. name .. '", "role": "Keeper", "description": "Keeps the '
        .. 'ledger."}], "locations": [], "themes": [], "lexicon": [], "timeline": [], '
        .. '"current_state": {"summary": "The road is flooded."}}'
end

local file = makeBook("with", "The Ferry Ledger, one tap")
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic } })
local ui = S.open(file)
W.features({ enable_book_text_extraction = true })
local total = ui.document.info.number_of_pages
local function pageAt(share) return math.ceil(share * total) end
-- installed up to 50%, checkpoints at 20, 50 and 70, the reader at 30%; the section is chapters 3 and 4
for i, share in ipairs({ 0.20, 0.50, 0.70 }) do
    ActionCache.pushXrayLadderRung(file, { result = xray("Checkpoint " .. i), progress_decimal = share,
        progress_page = pageAt(share), timestamp = os.time() + i, model = "none", used_book_text = true })
end
for _i, name in ipairs({ "xray", ActionCache.XRAY_CACHE_KEY }) do
    ActionCache.set(file, name, xray("Checkpoint 2"), 0.50,
        { model = "none", used_book_text = true, progress_page = pageAt(0.50) })
end
ActionCache.set(file, ActionCache.SECTION_XRAY_PREFIX .. "The flood", xray("In the section"), 1.0,
    { model = "none", used_book_text = true, scope_label = "The flood", scope_start_page = pageAt(0.21),
        scope_end_page = pageAt(0.39), scope_page_summary = "pp 1–2" })
ui:handleEvent(Event:new("GotoPage", pageAt(0.30)))
S.settle()
S.closeAll()

local function title(w)
    w = w or S.top()
    return tostring(w and (w.title_bar and w.title_bar.title or w.title) or "")
end
local function row(pattern, w)
    for _i, t in ipairs(S.texts(w)) do
        if type(t) == "string" and t:find(pattern) then return t end
    end
end
local function tile(hold)
    S.closeAll()
    S.plugin:onKOAssistantQuickActions()
    S.settle()
    -- (a home without the emoji font is asked once whether to install it)
    if S.find("Not now") then S.tap("Not now") end
    local text = row("^X%-Ray")
    if hold then return S.hold(text) end
    return S.tap(text)
end
local function xrayOnTop() return XrayBrowser.menu ~= nil and S.top() == XrayBrowser.menu end
local function popupOnTop() return row("^View X%-Ray") ~= nil end
local function openMenu()
    S.top().title_bar.left_button:onTapIconButton()
    S.settle()
    UIManager:forceRePaint()
end

-- ── As shipped: one tap ─────────────────────────────────────────────────────
tile()
S.check(xrayOnTop(), "as shipped a tap on the tile opens the X-Ray itself: " .. title())
S.shot("one_tap")
S.closeAll()
S.plugin:executeConfigurableAction("book", "xray")
S.settle()
S.check(xrayOnTop(), "a gesture too")
S.closeAll()
S.plugin:onKOAssistantBookChat()
S.settle()
if not row("X%-Ray") then S.tap("Show More Actions…") end
local input_button
for _i, w in ipairs(UIManager._window_stack) do input_button = input_button or row("X%-Ray$", w.widget) or row("^X%-Ray", w.widget) end
if S.check(input_button ~= nil, "the input window has the X-Ray button") then
    S.tap(input_button)
    S.check(xrayOnTop(), "and it opens the X-Ray itself")
end

-- ── What the popup had, in the opened X-Ray's menu ──────────────────────────
tile()
openMenu()
S.check(S.find("Section X-Rays (1)…") ~= nil and S.find("View earlier version (20%)") ~= nil,
    "the menu has the sections and the version at the reader's place: " .. table.concat(S.texts(), " | "))
S.shot("menu")
S.tap("Info")
S.check(tostring(S.top().text):find("You're at 30%%") ~= nil, "Info ends with where the reader is: "
    .. (tostring(S.top().text):match("[^\n]*$") or ""))
S.shot("info")
UIManager:close(S.top())
S.settle()
openMenu()
S.tap("Section X-Rays (1)…")
S.check(row("^View \"The flood\"") ~= nil and row("^Back$") ~= nil, "the group opens in the menu's place: "
    .. table.concat(S.texts(), " | "))
S.shot("menu_sections")
S.tap("View Section X-Rays (1)")
S.check(XrayBrowser.menu ~= nil and UIManager:isWidgetShown(XrayBrowser.menu) and not xrayOnTop(),
    "the list stands over the X-Ray")
S.tap({ "^The flood" })
S.check(xrayOnTop() and title():find("§ The flood", 1, true) ~= nil, "a section picked there opens in its place: " .. title())
local shown = 0
for _i, w in ipairs(UIManager._window_stack) do if w.widget.item_table then shown = shown + 1 end end
S.check(shown == 1, "one X-Ray on the screen, not two (" .. shown .. ")")
openMenu()
S.check(S.find("Section X-Rays (1)…") == nil, "a section's own menu has no such group")
S.closeAll()
tile()
openMenu()
S.tap("View earlier version (20%)")
S.check(xrayOnTop() and title():find("X%-Ray Version") ~= nil, "the version at the reader's place opens: " .. title())

-- ── A long press has the popup and the settings ─────────────────────────────
tile(true)
S.check(S.find("Open the X-Ray popup…") ~= nil and S.find("X-Ray Settings…") ~= nil,
    "the tile's long press: " .. table.concat(S.texts(), " | "))
S.shot("long_press")
S.tap("Open the X-Ray popup…")
S.check(popupOnTop(), "opens the popup: " .. title():gsub("\n", " / "))
S.check(title():find("You're at 30%%") ~= nil, "which says where the reader is")
S.check(S.texts()[2] == "View earlier version (20%)", "the version at their place stands under View: " .. tostring(S.texts()[2]))
S.tap("Section X-Rays (1)…")
S.check(row("^View \"The flood\"") ~= nil and row("^View Section X%-Rays %(1%)") ~= nil
    and row("^Build Section X%-Ray") ~= nil and row("^Build for several sections") ~= nil,
    "and its Section X-Rays group: " .. table.concat(S.texts(), " | "))
S.shot("popup_sections")
S.tap("Back")
S.check(popupOnTop(), "Back: the popup again")

-- ── The popup in its place, picked in the long press's settings ─────────────
tile(true)
local held = table.concat(S.texts(), " | ")
S.tap("X-Ray Settings…")
S.tap("Lists & Entry Pages…")
S.check(row("^X%-Ray Button Opens: The X%-Ray") ~= nil, "the page says what the button opens: " .. table.concat(S.texts(), " | "))
S.shot("panel")
S.tap({ "^X%-Ray Button Opens" })
S.tap({ "^○ The popup" })
S.check(row("^X%-Ray Button Opens: The popup") ~= nil, "a pick shows on the page at once")
S.tap("Back")
S.tap("Close")
S.check(S.find("Open the X-Ray popup…") == nil and S.find("X-Ray Settings…") ~= nil and held:find("Open the X%-Ray popup") ~= nil,
    "closing the window comes back to the long press, which needs no way to the popup now: " .. table.concat(S.texts(), " | "))
tile()
S.check(popupOnTop() and not xrayOnTop(), "and the tile opens the popup")
S.closeAll()

-- ── A book with no X-Ray ────────────────────────────────────────────────────
S.close()
ui = S.open(makeBook("without", "The Ferry Ledger, none yet"))
S.settle()
tile()
S.check(row("^Build X%-Ray") ~= nil and not xrayOnTop(), "a book with no X-Ray gets the popup: " .. table.concat(S.texts(), " | "))
S.closeAll()
tile(true)
S.check(S.find("Open the X-Ray popup…") == nil, "and its long press names no popup")
S.closeAll()

-- ── And back, from the X-Ray's own menu ─────────────────────────────────────
S.close()
ui = S.open(file)
S.settle()
tile(true)
S.check(S.find("Open the X-Ray popup…") == nil, "the popup is still what a tap opens")
S.tap("X-Ray Settings…")
S.tap("Close")
tile()
S.tap({ "^View X%-Ray" })
openMenu()
S.tap("X-Ray Settings…")
S.tap("Lists & Entry Pages…")
S.tap({ "^X%-Ray Button Opens" })
S.tap({ "^○ The X%-Ray itself" })
S.tap("Back")
S.tap("Close")
S.check(xrayOnTop(), "the X-Ray stays under its settings")
tile()
S.check(xrayOnTop(), "and the tile opens the X-Ray again")
S.closeAll()

S.finish()
