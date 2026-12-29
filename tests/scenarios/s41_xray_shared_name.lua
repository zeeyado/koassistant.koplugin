--[[
A name that several entries have (B012, B1049), on KOReader's own widgets.

A made book in which three people are called the Keeper. The first third of it
names Ilse Marrow on every page, the second Tobias Venn, the last nobody but
the Keeper. Its X-Ray lists Tobias, Ilse, then Nan Orrel, whom the book never
names otherwise.

  1. The card of the name, in both styles and in each third of the book: all
     three, whoever the last pages have named first. Then, with the book's
     name index, whom the book never names before whom it named long ago;
     without it (the last pages alone tell) those two as the X-Ray has them.
  2. A finger on one of them opens that one's page: on the name, on the text
     under it, on a line that text runs on to; a finger on the line above them
     asks which, in the card's order, and a row opens that one.
  3. KOReader's setting for links off, and the popup in Plain Text: the same
     people, and a tap asks which.
  4. More than three: three, or as many as the panel has room for, and a line
     that leads to the list of all.
  5. A place and a term of one name are one thing: one card, a line that leads
     to the other listing's card and back, and a tap that opens the entry.
  6. A name that one entry alone has: the card as ever.
  7. "Open entries as: The entry's page": the question comes at once.
  8. A panel too small for three: as many as stand on its one page, and the
     line that counts the others; the popup, which grows, has all three.
  9. The name inside a text of ours, an entry's page in the X-Ray: a link, as
     a name of one alone is, and a tap on it opens the card of all three, in
     the X-Ray's order whatever the book's last pages say, whoever the page's
     entry is connected with first; a tap on one opens that one's page with
     the way back, a tap on the line above them asks which; a thing listed
     twice is a link to its card; "The entry's page": the question at once.
 10. A name the reader gave somebody themselves (Add name, on an entry's
     page) counts as the X-Ray's own do: with it two have the name, and the
     card of both opens in the book and inside the X-Ray's pages alike. Who
     only has the word as a part of a longer name is not one of them.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = S.UIManager
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayIndex = require("koassistant.xray.xray_index")
local XrayParser = require("koassistant.xray.xray_parser")
local json = require("json")

local function chapter(n)
    local who = n <= 4 and "Ilse Marrow" or n <= 8 and "Tobias Venn" or "Somebody"
    local parts = { "<h2>Chapter " .. n .. "</h2>" }
    for i = 1, 45 do
        parts[#parts + 1] = "<p>" .. who .. " put the toll ledger on the table and looked at the lamp for a long moment. "
            .. "The Keeper said nothing of the salt road, and the ferry had flooded again below the house. This is line "
            .. i .. " of chapter " .. n .. ".</p>"
    end
    return table.concat(parts, "\n")
end
local files = {}
for n = 1, 12 do files[n] = chapter(n) end
local file = S.makeEpub(S.BOOKS .. "/Keeper", "keeper", "The Three Keepers", files)

local TOBIAS = { name = "Tobias Venn", aliases = { "the Keeper" }, role = "Ferryman",
    description = "Rows the ferry since the bridge fell. He was keeper of the toll house for a winter." }
local ILSE = { name = "Ilse Marrow", aliases = { "the Keeper" },
    role = "Daughter of the old toll keeper, sister of the surveyor and mother of the two boys at the inn",
    description = "Keeps the toll ledger and trusts nobody with it. She knows who owes what." }
local NAN = { name = "Nan Orrel", aliases = { "the Keeper" }, role = "Lamp keeper",
    description = "Sits by the lamp and is called nothing else in the whole valley." }
local ROAD = { name = "Salt Road", description = "The low road under the house that floods in spring." }
local ROAD_TERM = { term = "Salt Road", definition = "What the valley calls any road the sea has been on." }
local function put(characters, more)
    local data = { type = "fiction", characters = characters, locations = { ROAD }, themes = {}, lexicon = { ROAD_TERM }, timeline = {} }
    for k, v in pairs(more or {}) do data[k] = v end
    for _i, name in ipairs({ "xray", ActionCache.XRAY_CACHE_KEY }) do
        ActionCache.set(file, name, json.encode(data), 1.0, { model = "none", used_book_text = true, full_document = true })
    end
end
put({ TOBIAS, ILSE, NAN })
S.features({ xray_marking = false })
local ui = S.open(file)
local total = ui.document.info.number_of_pages
S.note("the book has " .. total .. " pages")

local features = S.plugin.settings:readSetting("features")
local function set(values)
    for k, v in pairs(values) do if v == "nil" then features[k] = nil else features[k] = v end end
    S.plugin.settings:saveSetting("features", features)
    S.plugin.settings:flush()
    S.plugin:updateConfigFromSettings()
    features = S.plugin.settings:readSetting("features")
end
local function gesture(kind, x, y)
    UIManager:sendEvent(Event:new("Gesture", { ges = kind,
        pos = Geom:new{ x = math.floor(x), y = math.floor(y), w = 0, h = 0 }, time = require("ui/time").now() }))
    S.settle()
    UIManager:forceRePaint()
end
local function goTo(share)
    S.closeAll()
    ui:handleEvent(Event:new("GotoPage", math.ceil(share * total)))
    S.settle()
end
-- the HTML widget of the card on top, whichever its style
local function cardBox()
    local top = S.top()
    if type(top) ~= "table" then return nil end
    return top.scroll_w and top.hasOverflow and top.scroll_w.htmlbox_widget
        or top.container and top.htmlwidget and top.htmlwidget.htmlbox_widget or nil
end
local function lines()
    local box, out = cardBox(), {}
    if not box then return out end
    local pg = box.document:openPage(box.page_number)
    for _i, line in ipairs(pg:getPageText()) do
        local words = {}
        for _j, w in ipairs(line) do
            if type(w) == "table" and type(w.word) == "string" then words[#words + 1] = w.word end
        end
        out[#out + 1] = { text = table.concat(words, " "), x = box.dimen.x + line.x0, y = box.dimen.y + line.y0,
            w = line.x1 - line.x0, h = line.y1 - line.y0 }
    end
    pg:close()
    return out
end
local function said()
    local out = {}
    for i, l in ipairs(lines()) do out[i] = l.text end
    return table.concat(out, " ")
end
-- a finger on the line that says `words`
local function touch(words)
    for _idx, l in ipairs(lines()) do
        if l.text:find(words, 1, true) then
            gesture("tap", l.x + math.min(l.w / 2, 60), l.y + l.h / 2)
            return true
        end
    end
    return false
end
local NAME_BOX = { x = 120, y = 180, w = 100, h = 26 }
local function open(words)
    S.closeAll()
    S.plugin:openXrayCard(words, { sboxes = { NAME_BOX }, document_path = file })
    S.settle()
    UIManager:forceRePaint()
end
-- the people on the card, by their places in it
local function order()
    local text, found = said(), {}
    for _i, name in ipairs({ "Tobias Venn", "Ilse Marrow", "Nan Orrel" }) do
        local at = text:find(name .. " ", 1, true)
        if at then found[#found + 1] = { at = at, name = name:match("^%S+") } end
    end
    table.sort(found, function(a, b) return a.at < b.at end)
    local out = {}
    for i, f in ipairs(found) do out[i] = f.name end
    return table.concat(out, ", ")
end
local function opened()
    local top = S.top()
    return type(top) == "table" and top.full_page and tostring(top.text):match("^[^\n]*") or nil
end
local function opens(name)
    return tostring(opened()):sub(1, #name) == name
end
local function asked()
    local top = S.top()
    if type(top) ~= "table" or type(top.buttontable) ~= "table" then return nil end
    return table.concat(S.texts(top), " | ")
end

-- 1. Who stands first
local function thirds(how, orders)
    for _i, style in ipairs({ "footnote", "popup" }) do
        set({ xray_card_style = style })
        for _j, t in ipairs(orders) do
            goTo(t[1])
            open("the Keeper")
            S.check(order() == t[2], string.format("%s, %s, at %d%%: %s (%s)", how, style, t[1] * 100, t[2], order()))
        end
    end
end
local stamp = XrayIndex.stamp(ui)
S.check(stamp ~= nil and XrayIndex.layout(file, stamp) == nil, "no name index of the book yet")
thirds("from the last pages", { { 0.25, "Ilse, Tobias, Nan" }, { 0.55, "Tobias, Ilse, Nan" }, { 0.95, "Tobias, Ilse, Nan" } })
do
    local forms = {}
    for _i, e in ipairs({ TOBIAS, ILSE, NAN }) do
        for _j, f in ipairs(XrayParser.matchTermSet(e).all) do forms[#forms + 1] = f end
    end
    XrayIndex.store(file, stamp, XrayIndex.scan(ui.document, forms, 1, total))
    S.check(XrayIndex.layout(file, stamp) ~= nil, "the book's name index is there")
end
thirds("from the index", { { 0.25, "Ilse, Tobias, Nan" }, { 0.55, "Tobias, Nan, Ilse" }, { 0.95, "Nan, Tobias, Ilse" } })

-- 2. A tap on one of them
for _i, style in ipairs({ "footnote", "popup" }) do
    set({ xray_card_style = style })
    goTo(0.25)
    open("the Keeper")
    S.note(style .. ": " .. said())
    S.check(said():find('"the Keeper" can be one of these. Tap the one you mean.', 1, true) == 1,
        style .. ": the line above them says what a tap does")
    S.check(said():find("Daughter of the old toll keeper, sister of the surveyor and mother of the two boys at the inn", 1, true) ~= nil
        and said():find("(Ferryman)", 1, true) ~= nil and said():find("(Lamp keeper)", 1, true) ~= nil,
        style .. ": each with who they are")
    S.check(said():find("Keeps the toll ledger", 1, true) == nil, style .. ": a role of a whole line is all that is said of her")
    S.check(said():find("Rows the ferry since the bridge fell.", 1, true) ~= nil
        and said():find("He was keeper of the toll house", 1, true) == nil, style .. ": and of him the entry's first sentence")
    S.check(cardBox().page_count == 1, style .. ": on one page")
    S.shot("three_" .. style)
    for _j, t in ipairs({ { "Ilse Marrow", "Ilse Marrow" }, { "Daughter of the old", "Ilse Marrow" }, { "boys at the inn", "Ilse Marrow" },
            { "Tobias Venn", "Tobias Venn" }, { "Rows the ferry", "Tobias Venn" }, { "Nan Orrel", "Nan Orrel" },
            { "Sits by the lamp", "Nan Orrel" } }) do
        open("the Keeper")
        S.check(touch(t[1]) and opens(t[2]),
            string.format("%s: a tap on \"%s\" opens %s (%s)", style, t[1], t[2], tostring(opened())))
    end
    open("the Keeper")
    touch("can be one of these")
    local list = asked()
    S.check(list ~= nil and list:find("^Ilse Marrow.* | Tobias Venn.* | Nan Orrel.* | ") ~= nil,
        style .. ": a tap on the line above them asks which, in the same order (" .. tostring(list) .. ")")
    S.shot("question_" .. style)
    local row
    for _j, text in ipairs(S.texts(S.top())) do if text:find("^Nan Orrel") then row = text end end
    if row then S.tap(row) end
    S.settle()
    S.check(opens("Nan Orrel"), style .. ": and a row opens that one (" .. tostring(opened()) .. ")")
end

-- 3. Where a tap cannot tell them apart
set({ xray_card_style = "footnote" })
G_reader_settings:makeFalse("tap_to_follow_links")
open("the Keeper")
S.check(order() == "Ilse, Tobias, Nan" and said():find('"the Keeper" can be one of these. Tap to choose.', 1, true) == 1,
    "links off: the same three (" .. said():sub(1, 60) .. ")")
touch("Rows the ferry")
S.check(asked() ~= nil, "and a tap on any of them asks which")
G_reader_settings:delSetting("tap_to_follow_links")
set({ xray_card_style = "popup", render_markdown = false })
open("the Keeper")
do
    local top = S.top()
    local text = type(top) == "table" and top.scroll_w and top.scroll_w.text_widget and top.scroll_w.text_widget.text or ""
    S.check(text:find('"the Keeper" can be one of these. Tap to choose.', 1, true) ~= nil and text:find("Nan Orrel", 1, true) ~= nil,
        "Plain Text: the same in words (" .. text:sub(1, 80):gsub("\n", " / ") .. ")")
    S.check(text:find("Nan Orrel[^\n]*\nSits by the lamp") ~= nil and (top.scroll_w.text_widget.getVisLineCount == nil
        or #top.scroll_w.text_widget.vertical_string_list <= top.scroll_w.text_widget:getVisLineCount()),
        "and each line under its name, so that all three are in view")
    S.shot("three_plain")
    if top.frame then gesture("tap", top.frame.dimen.x + top.frame.dimen.w / 2, top.frame.dimen.y + top.frame.dimen.h / 2) end
    S.check(asked() ~= nil, "and a tap asks which")
end
set({ render_markdown = "nil" })

-- 4. More than three
do
    local many = { TOBIAS, ILSE, NAN }
    for i = 4, 6 do
        many[i] = { name = "Keeper of House " .. i, aliases = { "the Keeper" }, role = "Neighbor", description = "Keeps a house down the road." }
    end
    put(many)
    for _i, style in ipairs({ "footnote", "popup" }) do
        set({ xray_card_style = style })
        open("the Keeper")
        local shown, more = select(2, order():gsub("%a+", "")), tonumber(said():match("and (%d) more…")) or 0
        S.check(shown + more == 6 and shown >= (style == "popup" and 3 or 2) and said():find("Keeper of House", 1, true) == nil
            and cardBox().page_count == 1, style .. ": " .. shown .. " of the six, and how many are left (" .. said() .. ")")
        S.shot("six_" .. style)
        touch("more…")
        local list = asked() or ""
        S.check(select(2, list:gsub("Keeper of House", "")) == 3 and list:find("Tobias Venn", 1, true) ~= nil,
            style .. ": a tap on that line lists all six")
    end
    put({ TOBIAS, ILSE, NAN })
end

-- 5. One thing in two categories
for _i, style in ipairs({ "footnote", "popup" }) do
    set({ xray_card_style = style })
    open("the salt road")
    if cardBox() == nil then open("Salt Road") end
    S.note(style .. ": " .. said())
    S.check(said():find("^Salt Road") ~= nil and said():find("Also under Lexicon", 1, true) ~= nil
        and said():find("The low road under the house that floods in spring.", 1, true) ~= nil,
        style .. ": the place's card says where else the name stands (" .. said() .. ")")
    S.shot("place_and_term_" .. style)
    local link
    for _j, l in ipairs(S.nameLinks(cardBox())) do if l.text == "Lexicon" then link = l end end
    if S.check(link ~= nil, style .. ": which is a link") then
        gesture("tap", link.x + link.w / 2, link.y + link.h / 2)
        S.check(said():find("What the valley calls any road the sea has been on.", 1, true) ~= nil
            and said():find("← Salt Road", 1, true) ~= nil, style .. ": to the term's card, with the way back (" .. said() .. ")")
        S.shot("term_" .. style)
    end
    open("Salt Road")
    touch("The low road")
    S.check(opens("Salt Road") and tostring(S.top().text):find("floods in spring", 1, true) ~= nil,
        style .. ": a tap opens the place's page, and asks nothing")
end

-- 6. A name of one alone
set({ xray_card_style = "footnote" })
open("Tobias Venn")
S.check(said():find("^Tobias Venn") ~= nil and said():find("Tap for the entry's page", 1, true) ~= nil
    and said():find("one of these", 1, true) == nil, "a name that one of them alone has: his card (" .. said() .. ")")
touch("Rows the ferry")
S.check(opens("Tobias Venn"), "and a tap opens his page")

-- 7. No card first
set({ xray_card_landing = false })
open("the Keeper")
S.check((asked() or ""):find("^Ilse Marrow") ~= nil, "The entry's page: the question at once, the same order (" .. tostring(asked()) .. ")")
set({ xray_card_landing = "nil" })

-- 8. No room for three
do
    local long = {}
    for i, e in ipairs({ TOBIAS, ILSE, NAN }) do
        long[i] = { name = e.name, aliases = e.aliases, role = ILSE.role, description = e.description }
    end
    put(long)
    for _i, size in ipairs({ 22, 30 }) do
        G_reader_settings:saveSetting("footnote_popup_absolute_font_size", size)
        open("the Keeper")
        local shown, more = select(2, order():gsub("%a+", "")), tonumber(said():match("and (%d) more…")) or 0
        S.check(shown >= 1 and shown + more == 3 and cardBox().page_count == 1,
            string.format("letters of %d: %d of them and %d more, on one page (%s)", size, shown, more, said()))
        if more > 0 then
            S.shot("narrow_" .. size)
            touch("more…")
            S.check((asked() or ""):find("Nan Orrel", 1, true) ~= nil,
                "and a tap on that line lists all three (" .. tostring(asked()) .. ")")
        end
    end
    G_reader_settings:delSetting("footnote_popup_absolute_font_size")
    set({ xray_card_style = "popup" })
    open("the Keeper")
    S.check(order() == "Ilse, Tobias, Nan" and said():find("more…", 1, true) == nil, "the popup has all three (" .. order() .. ")")
    S.shot("three_long_popup")
end

-- 9. The name inside an entry's page
do
    local tr = require("koassistant.core.gettext")
    local HOUSE = { name = "Toll House", description = "Where the Keeper sits at night. Tobias Venn was born there, by the Salt Road." }
    local function placePage(name)
        S.closeAll()
        S.plugin:_showLiveXray(file)
        S.settle()
        S.tap({ "^" .. tr("World") })
        S.tap({ "^" .. name })
        S.settle()
        UIManager:forceRePaint()
        local top = S.top()
        return type(top) == "table" and top.full_page and top or nil
    end
    local function housePage() return placePage("Toll House") end
    local function pageLinks(w) return S.nameLinks(w.scroll_text_w.htmlbox_widget) end
    local function linksSay(w)
        local out, last = {}, nil
        for _idx, l in ipairs(pageLinks(w)) do
            if l.number == last then out[#out] = out[#out] .. " " .. l.text else out[#out + 1] = l.text end
            last = l.number
        end
        return table.concat(out, " | ")
    end
    local function tapName(w, word)
        for _idx, l in ipairs(pageLinks(w)) do
            if l.text:find(word, 1, true) then
                gesture("tap", l.x + l.w / 2, l.y + l.h / 2)
                return true
            end
        end
        return false
    end
    put({ TOBIAS, ILSE, NAN }, { locations = { ROAD, HOUSE } })
    set({ xray_card_style = "footnote" })
    goTo(0.25)
    open("the Keeper")
    S.check(order() == "Ilse, Tobias, Nan", "in the book, here, Ilse stands first (" .. order() .. ")")
    local w = housePage()
    if not S.check(w ~= nil and opens("Toll House"), "the page of a place whose text says the Keeper") then S.finish() end
    S.check(linksSay(w) == "the Keeper | Tobias Venn | Salt Road",
        "the name three have is a link, like one's own and like a thing listed twice (" .. linksSay(w) .. ")")
    S.shot("page_names")
    for _i, style in ipairs({ "footnote", "popup" }) do
        set({ xray_card_style = style })
        w = housePage()
        tapName(w, "Keeper")
        S.note(style .. ", from the page: " .. said())
        S.check(said():find('"the Keeper" can be one of these. Tap the one you mean.', 1, true) == 1 and order() == "Tobias, Ilse, Nan",
            style .. ": a tap on it opens the card of all three, as the X-Ray lists them (" .. order() .. ")")
        S.shot("page_card_" .. style)
        S.check(touch("Nan Orrel") and opens("Nan Orrel"), style .. ": a tap on one of them opens that one's page (" .. tostring(opened()) .. ")")
        S.tap({ "^← Toll" })
        S.check(opens("Toll House"), style .. ": and ← leads back to the page the name stands on (" .. tostring(opened()) .. ")")
        tapName(S.top(), "Keeper")
        touch("can be one of these")
        local list = asked()
        S.check(list ~= nil and list:find("^Tobias Venn.* | Ilse Marrow.* | Nan Orrel[^|]*$") ~= nil,
            style .. ": a tap on the line above them asks which, in the same order (" .. tostring(list) .. ")")
        if style == "footnote" then S.shot("page_question") end
        local row
        for _j, text in ipairs(S.texts(S.top())) do if text:find("^Ilse Marrow") then row = text end end
        if row then S.tap(row) end
        S.settle()
        S.check(opens("Ilse Marrow"), style .. ": and a row opens that one (" .. tostring(opened()) .. ")")
        -- the thing the X-Ray lists twice
        w = housePage()
        tapName(w, "Salt")
        S.check(said():find("^Salt Road") ~= nil and said():find("Also under Lexicon", 1, true) ~= nil,
            style .. ": the place and the term of one name: the place's card (" .. said() .. ")")
        touch("The low road")
        S.check(opens("Salt Road"), style .. ": whose tap opens its page (" .. tostring(opened()) .. ")")
    end
    set({ xray_card_style = "footnote" })
    -- whoever the page's entry is connected with stands first
    local nan = {}
    for k, v in pairs(NAN) do nan[k] = v end
    nan.connections = { "Toll House (keeps its lamp)" }
    put({ TOBIAS, ILSE, nan }, { locations = { ROAD, HOUSE } })
    w = housePage()
    tapName(w, "Keeper")
    S.check(order() == "Nan, Tobias, Ilse", "who the place is connected with stands first (" .. order() .. ")")
    -- no card first
    set({ xray_card_landing = false })
    w = housePage()
    tapName(w, "Keeper")
    S.check((asked() or ""):find("^Nan Orrel.* | Tobias Venn.* | Ilse Marrow") ~= nil,
        "The entry's page: the question at once, the same order (" .. tostring(asked()) .. ")")
    local row
    for _j, text in ipairs(S.texts(S.top())) do if text:find("^Tobias Venn") then row = text end end
    if row then S.tap(row) end
    S.settle()
    S.check(opens("Tobias Venn"), "and a row opens that one's page (" .. tostring(opened()) .. ")")
    set({ xray_card_landing = "nil" })
    put({ TOBIAS, ILSE, NAN })

    -- 10. A name the reader gave somebody themselves
    local ORRIN = { name = "Orrin", role = "Boatwright", description = "Mends the ferry every spring and asks no pay for it." }
    local DASK = { name = "Orrin Dask", role = "Miller", description = "Grinds for the upper valley and never comes down." }
    local YARD = { name = "Boat Yard", description = "Where Orrin worked before the flood, above the Salt Road." }
    local function onCard()
        local text, out = said(), {}
        for _idx, name in ipairs({ "Orrin", "Orrin Dask", "Tobias Venn" }) do
            if text:find(name .. " · ", 1, true) then out[#out + 1] = name end
        end
        return table.concat(out, ", ")
    end
    local function several() return said():find('"Orrin" can be one of these', 1, true) == 1 end
    put({ TOBIAS, ILSE, NAN, ORRIN, DASK }, { locations = { ROAD, YARD } })
    -- as the X-Ray has it: one is called so, another has the word in a longer name
    open("Orrin")
    S.check(onCard() == "Orrin" and not several(),
        "in the book, a name one has whole and another as a part of a longer one: the card of the one (" .. said() .. ")")
    w = placePage("Boat Yard")
    if not S.check(w ~= nil and opens("Boat Yard"), "the page of a place whose text says that name") then S.finish() end
    S.check(linksSay(w) == "Orrin | Salt Road", "the name is a link there (" .. linksSay(w) .. ")")
    tapName(w, "Orrin")
    S.check(onCard() == "Orrin" and not several(), "inside the X-Ray the same: the card of the one (" .. said() .. ")")
    -- the reader says that the ferryman is called so too
    S.check(ActionCache.setUserAliases(file, { ["Tobias Venn"] = { add = { "Orrin" } } }) == true,
        "the reader gives the ferryman that name")
    open("Orrin")
    S.note("in the book: " .. said())
    S.check(several() and onCard() == "Orrin, Tobias Venn",
        "in the book the card of both now, without who only has the word in a longer name (" .. onCard() .. ")")
    for _i, style in ipairs({ "footnote", "popup" }) do
        set({ xray_card_style = style })
        w = placePage("Boat Yard")
        S.check(linksSay(w) == "Orrin | Salt Road", style .. ": still one link on the page (" .. linksSay(w) .. ")")
        tapName(w, "Orrin")
        S.note(style .. ", from the page: " .. said())
        S.check(several() and onCard() == "Orrin, Tobias Venn",
            style .. ": inside the X-Ray the card of both too (" .. onCard() .. ")")
        if style == "footnote" then S.shot("own_name_card") end
        S.check(touch("Tobias Venn") and opens("Tobias Venn"),
            style .. ": a tap on the one the reader named opens his page (" .. tostring(opened()) .. ")")
    end
    set({ xray_card_style = "footnote", xray_card_landing = false })
    w = placePage("Boat Yard")
    tapName(w, "Orrin")
    local both = asked() or ""
    S.check(both:find("Orrin", 1, true) ~= nil and both:find("Tobias Venn", 1, true) ~= nil and both:find("Orrin Dask", 1, true) == nil,
        "The entry's page: the question at once, with both (" .. both .. ")")
    set({ xray_card_landing = "nil" })
    ActionCache.setUserAliases(file, {})
    put({ TOBIAS, ILSE, NAN })
end

S.finish()
