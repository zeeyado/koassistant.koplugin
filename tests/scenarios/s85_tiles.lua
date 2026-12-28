--[[
What a tap on a tile of a panel does and what a long press does (B1141), on KOReader's
own widgets.

tests/unit/test_panels.lua holds the rule for every tile: the words on it promise what a
tap does ("Name: value" is turned over or its values are listed, "Name…" opens a window,
a name goes there), and what a tap opens is never a third thing beside the window of the
long press. Here the tiles that had two different menus, as a finger meets them:

- Model, Behavior, Language, Translate, Dictionary, Reasoning, Domain: a tap opens the
  list of the value on the tile; the long press's window has the same value in a row that
  opens the same list; closed, the panel or the window is back, with what was picked;
- Type, which comes on no panel: put there from the list of settings, then the same;
- the list of the answers' languages leads to Your Languages and is back with them;
- Text Selection… and Browse…: a tap opens the window of the long press, less the place
  on the panel and the gesture;
- a long press on a row of Browse… opens that page's own window, which puts it on the
  panel; a tap on the row opens the page;
- a list of boxes to tick that scrolls stays where it was;
- every tile's window stands whole on the screen, its rows' words whole.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager, Screen = S.UIManager, S.Screen
local PanelStore = require("koassistant.ui.panel_store")

S.shippedSettings()
S.features({ provider = "anthropic", model = "claude-sonnet-5-6", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_streaming = false, _emoji_font_offered = true })
S.open("Mock Series 3")
W.prose(4)

local function says(w) return table.concat(S.texts(w or S.top()), " | ") end
local function titled(title, what)
    local w = S.top()
    return S.check(w ~= nil and w.title == title, what .. ": " .. tostring(w and w.title) .. " | " .. says(w):sub(1, 160))
end
local function panel()
    S.closeAll()
    S.plugin:onKOAssistantAISettings()
    S.settle()
end
-- The words on the panel's tile of this name
local function tile(name)
    for _i, text in ipairs(S.texts()) do
        if text:find(name, 1, true) == 1 then return text end
    end
end
local function features() return S.plugin.settings:readSetting("features") or {} end
-- The window of a long press without what is about the tile itself
local FOOT = { ["Move"] = true, ["Remove from Panel"] = true, ["Gesture…"] = true, ["All Settings…"] = true, ["Close"] = true }
local function rows(w)
    local out = {}
    for _i, text in ipairs(S.texts(w)) do
        if not FOOT[text] then out[#out + 1] = text end
    end
    return table.concat(out, " | ")
end

-- ── A choice: the tap lists its values, the window's row opens the same list ──

for _i, one in ipairs({
    { tile = "Model", row = "Model", list = "Model" },
    { tile = "Behavior", row = "Behavior", list = "AI Behavior" },
    { tile = "Language", row = "Answers", list = "Answer Language" },
    { tile = "Translate", row = "Translation Language", list = "Translation Language" },
    { tile = "Dictionary", row = "Dictionary Language", list = "Dictionary Language" },
    { tile = "Reasoning", row = "Reasoning", list = "Reasoning" },
}) do
    panel()
    local before = tile(one.tile .. ": ")
    S.tap(before)
    titled(one.list, "a tap on \"" .. before .. "\" opens its values")
    local listed = says()
    S.shot("tap_" .. one.tile:lower())
    S.tap("Close")
    S.check(S.top().title == "Quick Settings" and tile(one.tile .. ": ") == before, "closed, the panel is back as it was")
    S.hold(before)
    titled(one.tile, "a long press opens its window")
    S.shot("hold_" .. one.tile:lower())
    S.check(S.texts()[#S.texts()] == "Close" and S.find("Remove from Panel") == S.top(), "with its place on the panel")
    S.tap({ "^" .. one.row .. ": " })
    S.check(says() == listed, "whose row " .. one.row .. " opens the same list")
    S.tap("Close")
    titled(one.tile, "closed, the window is back")
end

-- What is picked is on the window at once, and on the panel once that is closed
S.tap({ "^Reasoning: Default" })
S.tap("For this model")
S.tap({ "High" })
S.tap("Close")
S.check(rows():find("^Reasoning: [^|]*High[^|]* ▾ | Other Models…$") ~= nil, "a level picked for the model, the window says it: " .. rows())
S.tap("Close")
S.check((tile("Reasoning: ") or ""):find("High", 1, true) ~= nil, "and so does the tile: " .. tostring(tile("Reasoning: ")))
S.tap({ "^Reasoning: " })
S.check(S.texts()[1] == "[For this model]", "tapped now, the list opens on what the model has of its own")
S.tap({ "^○ Follow global" })
S.tap("Close")

-- ── The languages ───────────────────────────────────────────────────────────

panel()
S.tap({ "^Language: " })
S.check(says() == "Your Languages: (not set) ▾ | Set your languages first | Close", "none set yet: the list leads to where they are set: " .. says())
S.tap({ "^Your Languages: " })
titled("Your Languages", "the row opens them")
do
    local w = S.top()
    local crop = w.cropping_widget
    S.check(crop ~= nil, "a list that scrolls")
    S.check(S.texts(w)[2] == "Add Custom Language..." and S.texts(w)[3] == "○ English", "a row that is no box has no mark: " .. says(w):sub(1, 90))
    if crop then
        UIManager:forceRePaint()
        -- (KOReader scrolls a window of buttons by whole rows)
        w:setScrolledOffset({ x = 0, y = w.buttontable:getStepScrollGrid()[8].top })
        UIManager:setDirty(w, "ui")
        UIManager:forceRePaint()
        local at = w:getScrolledOffset().y
        S.tap("○ Español")
        S.check(S.top() ~= w and S.top().title == "Your Languages" and S.find("● Español") == S.top(), "Español is ticked, the list stays")
        S.check(at > 0 and S.top():getScrolledOffset().y == at, "where it was (" .. at .. ", " .. S.top():getScrolledOffset().y .. ")")
        S.shot("your_languages")
    end
end
S.tap("○ English")
S.tap("Close")
S.check(says() == "Your Languages: Español, English ▾ | ✓ Español | English | Close", "closed, the answers' list has them: " .. says())
S.shot("answer_languages")
S.tap("English")
S.check(S.top().title == "Quick Settings" and tile("Language: ") == "Language: English" and features().primary_language == "English",
    "one picked: it is on the tile (" .. tostring(tile("Language: ")) .. ")")
S.tap({ "^Translate: " })
S.tap("Español")
S.check(tile("Translate: ") == "Translate: Español" and tile("Dictionary: ") == "Dictionary: Español ↵T",
    "the translations' language, and the dictionary that follows it: " .. tostring(tile("Dictionary: ")))
S.hold({ "^Language: " })
S.check(rows() == "Answers: English ▾ | Translations: Español ▾ | Dictionary: Español ↵T ▾ | Answer in the Book's Language: Off | Language for This Book…",
    "all three in Language's window: " .. rows())
S.shot("languages")

-- ── Domain ──────────────────────────────────────────────────────────────────

panel()
S.tap({ "^Domain: " })
titled("Domain", "a tap on Domain lists the domains")
S.check(says():find("^%[For this book%] | Global | ● Follow global %(None%) | ○ None | ") ~= nil, "for this book first: " .. says())
S.tap("○ None")
S.check(S.top().title == "Quick Settings" and tile("Domain: ") == "Domain: None (book)", "a pick, and the tile says whose it is: " .. tostring(tile("Domain: ")))
S.hold({ "^Domain: " })
S.check(rows():find("^%[For this book%] | Global | Domain: None ▾ | Type: ") ~= nil, "its window has the domain, the type and the background: " .. rows())
S.shot("hold_domain")

-- ── Type, on no panel as shipped: put there from the list, then used ────────

panel()
S.check(not (tile("Type: ")), "Quick Settings comes without it")
S.top().left_icon_tap_callback()
S.settle()
S.tap("Add a Tile…")
S.tap("Setting…")
S.tap({ "Type$" })
S.check(S.find("✓ Type") ~= nil, "ticked in the list of settings")
S.shot("add_type")
panel()
S.check(tile("Type: ") == "Type: Automatic", "it says what the open book is: " .. says())
S.tap({ "^Type: " })
S.check((S.top().title or ""):find("^Type\n") ~= nil and says():find("^%[For this book%] | Global | ● Follow global %(Automatic%) | ") ~= nil,
    "a tap opens the types, for this book first: " .. says())
S.shot("tap_type")
S.tap("○ Textbook")
S.check((S.top().text or ""):find("Rebuild it as Nonfiction?", 1, true) ~= nil, "the book's X-Ray was made for another type: the question that comes at every door: " .. tostring(S.top().text))
S.tap("Not now")
S.check(S.top().title == "Quick Settings" and tile("Type: ") == "Type: Textbook (book)", "a pick, and the tile says whose it is: " .. says())
S.check((tile("Spoiler Protection: ") or "") == "Spoiler Protection: Off (Type: Textbook)", "what follows from it is on another tile: " .. says())
S.hold({ "^Type: " })
S.check(rows():find("^%[For this book%] | Global | Type: Textbook ▾ | Domain: None ▾ | Background: ") ~= nil, "its window has the same rows as Domain's, its own first: " .. rows())
S.shot("hold_type")

-- ── A group: a tap opens the window of the long press ───────────────────────

panel()
S.tap("Text Selection…")
titled("Text Selection", "a tap on Text Selection… opens its window")
local tapped, words = rows(), S.top().text
S.check(tapped == "Dictionary Bypass: Off | Quick Define ▾ | Highlight Bypass: Off | Translate ▾ | Long-press on text: Ask with popup dialog ▾"
        .. " | Read Pages as Images: Off ▾ | Look Up Short Selections: Off ▾",
    "the bypasses with their actions, and the rest: " .. tapped)
S.check(says():find("Close$") and not says():find("Move") and not says():find("Gesture…", 1, true), "without the tile's own place")
S.shot("text_selection")
S.tap("Dictionary Bypass: Off")
S.check(S.top().title == "Text Selection" and features().dictionary_bypass_enabled == true and rows():find("^Dictionary Bypass: On | ") ~= nil,
    "a bypass turned over in it, and the window says so")
S.tap("Dictionary Bypass: On")
S.tap("Close")
S.check(S.top().title == "Quick Settings" and tile("D.Bypass: ") == "D.Bypass: Off", "back on the panel")
S.hold("Text Selection…")
S.check(rows() == tapped and S.top().text == words and S.find("Remove from Panel") == S.top() and S.find("Gesture…") == S.top(),
    "a long press opens the same one, with the tile's own place and gesture")

panel()
S.tap("Browse…")
titled("Browse", "a tap on Browse… opens its window")
S.check(rows() == "Chat History | Notebooks | Artifacts | Generated Images | Groups", "the five lists: " .. rows())
S.shot("browse")
S.hold("Artifacts")
titled("Artifacts", "a long press on one of them opens that page's own window")
S.check(S.find("Add to Quick Settings") == S.top() and S.find("Generated Images") ~= nil, "which can put it on the panel: " .. says())
S.shot("browse_row_held")
S.tap("Add to Quick Settings")
do
    local on = false
    for _i, entry in ipairs(PanelStore.tiles(features(), "quick_settings")) do on = on or PanelStore.idOf(entry) == "browse_artifacts" end
    S.check(on, "added")
end
S.closeAll()
panel()
S.check(tile("Artifacts") ~= nil, "it is on the panel: " .. says():sub(-160))
S.tap("Browse…")
S.hold("Artifacts")
S.check(S.find("Add to Quick Settings") == nil, "held again, there is nothing to add")
S.closeAll()
panel()
S.tap("Browse…")
S.tap("Groups")
S.check(S.top().item_table ~= nil and S.find("Browse…") == nil, "a tap on one opens the page, with no panel under it: " .. tostring(S.top().title))
S.closeAll()

-- ── Every window whole on the screen ────────────────────────────────────────

-- The words of a window that KOReader cut off
local function cutOff(w, out, depth)
    if type(w) ~= "table" or depth > 14 then return out end
    if type(w.text) == "string" and type(w.isTruncated) == "function" and w:isTruncated() then out[#out + 1] = w.text end
    for i = 1, #w do cutOff(w[i], out, depth + 1) end
    return out
end
for _i, which in ipairs({ { "onKOAssistantAISettings", "Quick Settings" }, { "onKOAssistantQuickActions", "Quick Actions" } }) do
    local tallest, tallest_name, count, cut, missing = 0, nil, 0, {}, {}
    local function open()
        S.closeAll()
        S.plugin[which[1]](S.plugin)
        S.settle()
        UIManager:forceRePaint()
        return S.top()
    end
    local texts = S.texts(open())
    for _j, text in ipairs(texts) do
        local on = open()
        for _k, b in ipairs(S.buttons(on)) do
            if b.text == text then
                b.button:onHoldSelectButton()
                break
            end
        end
        S.settle()
        UIManager:forceRePaint()
        local w = S.top()
        if w == on or not (w.movable and w.movable.dimen) then
            missing[#missing + 1] = text
        else
            count = count + 1
            local h = w.movable.dimen.h
            if h > tallest then tallest, tallest_name = h, text end
            for _k, word in ipairs(cutOff(w, {}, 0)) do cut[#cut + 1] = text .. ": " .. word end
        end
    end
    S.closeAll()
    S.check(count == #texts and #missing == 0, which[2] .. ": every tile's long press has a window (" .. count .. " of " .. #texts .. ") " .. table.concat(missing, ", "))
    S.check(tallest <= Screen:getHeight() * 0.8, "none is taller than four fifths of the screen (" .. tostring(tallest_name) .. ": "
        .. math.floor(tallest / Screen:getHeight() * 100 + 0.5) .. "%)")
    S.check(#cut == 0, "and every row's words are whole " .. table.concat(cut, "; "))
end

S.finish()
