-- Wiki shots for the Using X-Ray page (docs/assets/wiki_shotlist.txt)
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic } })
local UIManager = S.UIManager

-- The page's pictures show an X-Ray a model built of a real book: the shots
-- book of the role "xray", whose sidecar holds the X-Ray and the reader's
-- place it was built at. Without one the invented series stands in and the
-- pictures are the run's own (shots/), never the manifest's: an invented
-- X-Ray is no picture for a reader.
local real = S.shotsBook("xray")
local function shoot(name)
    if real then return S.wiki(name) end
    return S.shot((name:gsub("%.png$", "")))
end
if not real then
    S.note("no shots book of the role \"xray\": the invented series stands in, no manifest picture is made")
end

-- A list's title as its bar shows it now (the bar keeps its first title in
-- `title` when the text alone is replaced)
local function title(w)
    w = w or S.top()
    local bar = w and w.title_bar
    local shown = bar and bar.title_widget and bar.title_widget.text
    return tostring(shown or (bar and bar.title) or (w and w.title) or "")
end

local ui = S.open(real or "Mock Series 3")
local file = ui.document.file

-- The X-Ray's first page: its categories with their counts
S.plugin:_showLiveXray(file)
S.settle()
local browser = S.top()
local first_title = title(browser)
S.check(browser and browser.item_table ~= nil and first_title:find("X%-Ray") ~= nil,
    "the X-Ray opens in its browser (" .. first_title .. ")")
S.note("first page:", table.concat(S.texts(), " | "))
shoot("xray-browser.png")

-- Its first category (the Cast of a novel): a row per entry, the name, the
-- role beside it, the start of the description below
local categories = browser.item_table
browser:onMenuSelect(categories[1])
S.settle()
local rows = S.top().item_table
S.check(rows ~= nil and rows ~= categories and #rows > 0 and title() ~= first_title,
    "a category opens as the list of its entries (" .. title() .. ", " .. #(rows or {}) .. " rows)")
local first = rows[1]
local spec = type(first.list_row) == "table" and first.list_row or {}
local detail = spec.detail
if type(detail) == "function" then detail = detail() end
S.check(type(detail) == "string" and detail ~= "", "a row carries a line of description under its name")
shoot("xray-entry-list.png")

-- The first entry's page
local list = S.top()
list:onMenuSelect(first)
S.settle()
local entry = S.top()
S.check(entry ~= list and type(entry.text) == "string" and #entry.text > 40,
    "a tap on a row opens the entry's page")
S.note("the entry's buttons:", #S.texts())
shoot("xray-entry.png")

-- Chapter Appearances of that entry. The name index is read first when the
-- book's stored one is of another layout (a child process, on a device too)
S.allowForks()
S.tap({ "Appearances" })
local counted = S.waitFor(function()
    local w = S.top()
    return w ~= entry and w ~= nil and w.item_table ~= nil and #w.item_table > 2
end, 180)
S.check(counted, "Chapter Appearances lists the chapters (" .. #((S.top() or {}).item_table or {}) .. " rows)")
S.settle()
shoot("xray-chapter-appearances.png")
S.closeAll()

-- A page of the book with names underlined, and the card of one of them.
-- The page: the one among the pages the X-Ray covers with the most names
-- marked above the card (the footnote panel takes the screen's foot); the
-- density is the shipped one, which reads the name index, so a page's marks
-- are the same whichever way the reader came to it
local pages = ui.document:getPageCount()
local live = require("koassistant.artifacts.action_cache").getXrayCache(file) or {}
local covered = math.floor((tonumber(live.progress_decimal) or 0) * pages)
local here = math.min(math.max(ui.view.state.page or 1, covered), pages)
local height = S.Screen:getHeight()
local card_top = math.floor(height * 0.72)
local function above(marks)
    local out = {}
    for _idx, m in ipairs(marks) do
        if m.y > height * 0.08 and m.y + m.h < card_top then out[#out + 1] = m end
    end
    return out
end
local best, best_page = 0, nil
for p = here, 2, -1 do
    W.page(p)
    local n = #above(S.marks())
    if n > best then best, best_page = n, p end
    if best >= 4 then break end
end
S.check(best_page ~= nil,
    "a page with underlined names is found (" .. best .. " above the card's place)")
if best_page then
    W.page(best_page)
    local marks = above(S.marks())
    S.note("underlined on the page:", #S.marks(), "of them above the card's place:", #marks)
    -- A tap on the first of them, as the reader's finger makes it
    local pick = marks[1]
    ui.highlight:onTap(nil, { ges = "tap", pos = require("ui/geometry"):new{
        x = pick.x + math.floor(pick.w / 2), y = pick.y + math.floor(pick.h / 2), w = 0, h = 0 } })
    S.settle()
    UIManager:forceRePaint()
    S.check(S.top() ~= ui, "the card of an underlined name opens")
    shoot("xray-card.png")
    S.closeAll()
end
S.finish()
