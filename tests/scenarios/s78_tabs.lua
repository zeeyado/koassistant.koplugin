--[[
The tabs at the top of a window ("For this book | Global") are drawn as tabs (B501).

Two buttons with a dot before each read as one more choice above the choices. The one
way for every window that has them is koassistant/ui/tabs.lua; what it draws is read
here off the screen, in KOReader's own window:

- the shown tab stands in a frame that is open towards the rows under it, on a line
  that runs on under the other one, out to the window's border on both sides;
- its sides stand where the line between two buttons does in the rows under it;
- a tap on the other tab moves the frame there, a tap on the shown one changes nothing,
  not even its drawing (KOReader paints a tapped button again);
- wherever the row stands: right under a title, under words added to the window (a
  long press on a tile), and in a window its caller lays out again;
- in every window with such tabs: a setting a book can have its own value of, Domain &
  Type, the X-Ray's categories, the model of a chat, and Reasoning, whose tabs are the
  model's and all, and which opens on the one that holds what counts;
- where the window goes on under what the tabs hold, that ends with a black line, to the
  border on both sides; every other line between two rows is KOReader's gray one.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local Blitbuffer = require("ffi/blitbuffer")
local Size = require("ui/size")
local UIManager = S.UIManager
local BookSettings = require("koassistant.books.book_settings")

S.shippedSettings()
S.features({ provider = "anthropic", model = "claude-sonnet-5-6", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_streaming = false })
local ui = S.open("Mock Series 3")
local plugin = S.plugin
local file = ui.document.file

local BLACK = Blitbuffer.COLOR_BLACK.a
local function dark(x, y) return S.Screen.bb:getPixel(math.floor(x), math.floor(y)):getColor8().a <= BLACK + 40 end
-- How much of a stretch of the screen is black, in per cent
local function share(x1, y1, x2, y2)
    local n, black = 0, 0
    for x = math.floor(x1), math.floor(x2) do
        for y = math.floor(y1), math.floor(y2) do
            n = n + 1
            if dark(x, y) then black = black + 1 end
        end
    end
    return n > 0 and black / n * 100 or 0
end
-- Whether a black line runs along a row of pixels near `y`, from x1 to x2
local function across(x1, x2, y, near)
    for at = y - near, y + near do
        if share(x1, at, x2, at) > 99 then return at end
    end
end
local function down(y1, y2, x, near)
    for at = x - near, x + near do
        if share(at, y1, at, y2) > 99 then return at end
    end
end

-- The window's tabs as the screen shows them: which one is in the frame, and whether
-- the frame is whole
local function drawn(w)
    UIManager:forceRePaint()
    local tabs = {}
    for _idx, b in ipairs(S.buttons(w)) do tabs[#tabs + 1] = b end
    local left, right = tabs[1].button.dimen, tabs[2].button.dimen
    local near = Size.span.vertical_default + Size.line.thick
    local foot = left.y + left.h
    local out = {}
    for i, d in ipairs({ left, right }) do
        -- (away from the frame's side, which stands between the two)
        local x1, x2 = d.x + d.w * 0.2, d.x + d.w * 0.8
        local head, base = across(x1, x2, d.y - Size.span.vertical_default, near), across(x1, x2, foot + Size.span.vertical_default, near)
        out[i] = head and not base and "frame" or base and not head and "line" or (head and "head " or "") .. (base and "base" or "bare")
    end
    local side = down(left.y, foot, right.x - Size.line.medium, 3)
    -- the frame's other lines run to the window's border
    local box = w.movable.dimen
    local shown_left = out[1] == "frame"
    local y = across(left.x + left.w * 0.2, left.x + left.w * 0.8, shown_left and left.y - Size.span.vertical_default or foot + Size.span.vertical_default, near)
    local whole = y ~= nil and across(box.x + Size.border.window, left.x + left.w * 0.8, y, 0) ~= nil
    return out[1] .. " + " .. out[2] .. (side and ", side" or ", no side") .. (whole and ", to the border" or ", short"), side
end
local function tabsAre(w, words, shows, what)
    local texts = S.texts(w)
    S.check(texts[1] .. " | " .. texts[2] == words, what .. ": " .. texts[1] .. " | " .. texts[2])
    local seen, side = drawn(w)
    S.check(seen == shows .. ", side, to the border", what .. ": drawn " .. seen)
    return side
end
local LEFT, RIGHT = "frame + line", "line + frame"

-- The rows of a window under its tabs that end with a black line, by their first words;
-- "short" with one that does not run from border to border
local function blackUnder(w)
    UIManager:forceRePaint()
    local box, found, last = w.movable.dimen, {}, nil
    local from, to = box.x + Size.border.window, box.x + box.w - Size.border.window - 1
    local near = Size.span.vertical_default + Size.line.thick
    for i, b in ipairs(S.buttons(w)) do
        local d = b.button.dimen
        -- (one for each row; the tabs' own line is drawn above)
        if i > 2 and d.y ~= last then
            last = d.y
            local y = d.y + d.h + Size.span.vertical_default
            -- (the window's own border lies under its last row)
            if y + near < box.y + box.h - Size.border.window then
                local inside = across(d.x + d.w * 0.2, d.x + d.w * 0.8, y, near)
                if inside then
                    found[#found + 1] = b.text .. (across(from, to, inside, 0) and "" or " (short)")
                end
            end
        end
    end
    return table.concat(found, " | ")
end

-- ── A setting of a book's own ──
local function webSearch()
    BookSettings.showLayeredPicker(BookSettings.webSearchSpec(),
        { ui = ui, plugin = plugin, document_path = file, doc_settings = ui.doc_settings })
    S.settle()
    return S.top()
end
local w = webSearch()
S.shot("web_search")
local first = tabsAre(w, "For this book | [Global]", RIGHT, "Web Search opens on what counts for all")
S.check(blackUnder(w) == "", "nothing but the tabs' rows and Close in it: no black line (" .. blackUnder(w) .. ")")
S.tap("Global")
tabsAre(S.top(), "For this book | [Global]", RIGHT, "a tap on the shown one")
S.tap("For this book")
S.shot("web_search_book")
S.check(tabsAre(S.top(), "[For this book] | Global", LEFT, "the other one tapped") == first, "the frame's side stands where it stood")
S.closeAll()

-- ── Under words added to the window, with a pair of buttons in the row below ──
local PanelTiles = require("koassistant.ui.panel_tiles")
local ctx = PanelTiles.context(plugin, "quick_settings")
ctx.close, ctx.reopen, ctx.redraw = function() end, function() end, function() end
PanelTiles.hold(PanelTiles.get(plugin, "web_search"), ctx)
S.settle()
w = S.top()
S.shot("long_press")
local side = tabsAre(w, "For this book | [Global]", RIGHT, "a tile's long press")
do
    local below = S.buttons(w)[3].button.dimen
    S.check(math.abs(side - (below.x + below.w)) <= Size.line.medium, "its side stands over the line between On and Off ("
        .. side .. ", " .. below.x + below.w .. ")")
end
-- (Search Depth is a value of the tab's too: the line stands under it, on both tabs)
S.check(blackUnder(w):find("^Search Depth: [^|]*$") and not blackUnder(w):find("short"),
    "one black line, under the last row the tabs hold, from border to border: " .. blackUnder(w))
S.tap("For this book")
S.shot("long_press_book")
S.check(blackUnder(S.top()):find("^Search Depth: Follow[^|]*$") and not blackUnder(S.top()):find("short"),
    "and on the other tab: " .. blackUnder(S.top()))
S.closeAll()
PanelTiles.hold(PanelTiles.get(plugin, "quick_answer"), ctx)
S.settle()
S.shot("long_press_with_a_row")
S.check(blackUnder(S.top()) == S.texts(S.top())[3] and S.texts(S.top())[5] == "What It Turns Off…",
    "a row that is the same on both tabs stands under it: " .. blackUnder(S.top()) .. " (black), " .. table.concat(S.texts(S.top()), " | "))
S.closeAll()
PanelTiles.hold(PanelTiles.get(plugin, "languages"), ctx)
S.settle()
S.check(blackUnder(S.top()) == "", "a window without tabs has no black line (" .. blackUnder(S.top()) .. ")")
S.closeAll()

-- ── The windows with rows of their own ──
BookSettings.showXrayCategoriesPicker({ ui = ui, plugin = plugin, document_path = file, doc_settings = ui.doc_settings })
S.settle()
S.shot("xray_categories")
do
    local texts = S.texts(S.top())
    local on_book = texts[1] == "[For this book]"
    tabsAre(S.top(), on_book and "[For this book] | Global" or "For this book | [Global]", on_book and LEFT or RIGHT, "the X-Ray's categories")
end
S.closeAll()
plugin:showReasoningQuickPopup()
S.settle()
S.shot("reasoning")
tabsAre(S.top(), "For this model | [Global]", RIGHT, "Reasoning")
S.check(table.concat(S.texts(S.top()), " / "):find(
    "● Default (let each model decide) / ○ Off where possible / ○ Low / ○ Medium / ○ High / ○ Max", 1, true) ~= nil,
    "the six steps for all models: " .. table.concat(S.texts(S.top()), " / "))
S.tap("○ Medium")
S.check(S.find("● Medium") ~= nil and S.find("○ Default (let each model decide)") ~= nil, "Medium picked")
S.shot("reasoning_medium")
S.tap("For this model")
S.check(S.find("● Follow global (Medium)") ~= nil, "which the model's own tab says it follows: " .. table.concat(S.texts(S.top()), " / "))
S.shot("reasoning_model")
tabsAre(S.top(), "[For this model] | Global", LEFT, "Reasoning of the model")
S.tap({ "High" })
tabsAre(S.top(), "[For this model] | Global", LEFT, "a level picked for the model")
S.closeAll()
plugin:showReasoningQuickPopup()
S.settle()
tabsAre(S.top(), "[For this model] | Global", LEFT, "opened again, it shows what the model has of its own")
S.tap("Global")
tabsAre(S.top(), "For this model | [Global]", RIGHT, "the other one tapped")
S.closeAll()

-- ── Laid out again by its caller ──
do
    local Tabs = require("koassistant.ui.tabs")
    local dialog = require("ui/widget/buttondialog"):new{
        title = "A window",
        buttons = { Tabs.row{ { text = "One", active = true, callback = function() end }, { text = "Two", callback = function() end } },
            { { text = "Close", callback = function() end } } },
    }
    Tabs.dress(dialog)
    UIManager:show(dialog)
    S.settle()
    tabsAre(dialog, "[One] | Two", LEFT, "a window with a title")
    dialog:setTitle("A window with a longer title, which takes more than one line of it, so that all its rows move down")
    S.settle()
    S.shot("laid_out_again")
    tabsAre(dialog, "[One] | Two", LEFT, "laid out again")
end

S.finish()
