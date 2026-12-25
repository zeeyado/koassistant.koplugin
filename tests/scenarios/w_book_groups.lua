-- Wiki shots for the Book Groups and Series page (docs/assets/wiki_shotlist.txt):
-- the X-Ray of a whole series, its list of people and one person's page. (The
-- Group Hub and the X-Ray's first page are the run's own pictures.)
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local ActionCache = require("koassistant.artifacts.action_cache")
local GroupPage = require("koassistant.books.group_page")
local SeriesPage = require("koassistant.books.series_page")

-- The page's pictures show a real series: the shots books of the role "series",
-- with what each one's X-Ray holds beside their names (`series_xrays`). Without
-- them the invented series stands in and the pictures are the run's own.
local staged = S.SHOTS and S.SHOTS.series_xrays
local function shoot(name)
    if staged then return S.wiki(name) end
    return S.shot((name:gsub("%.png$", "")))
end
local books, group = {}, nil
if staged then
    books = W.seriesBooks()
    for i, xray in ipairs(staged) do
        local meta = { model = "shots", used_book_text = true, full_document = xray.at == 1 or nil }
        ActionCache.set(books[i], "xray", xray.json, xray.at, meta)
        ActionCache.setXrayCache(books[i], xray.json, xray.at, meta)
    end
    group = W.group(S.SHOTS.series_name, "series", books)
else
    S.note("no shots books with X-Rays of a series: the invented one stands in, no manifest picture is made")
    for _idx, g in ipairs(require("koassistant.books.book_groups").all()) do
        if g.name == "Mock Series" then group = g end
    end
    books = group.books
end

S.open(books[3])
W.prose(20)
GroupPage.show({ group_id = group.id, plugin = S.plugin, ui = S.ui, enable_emoji = true })
S.settle(4)
S.check(S.find("📦 Series X-Ray…") == GroupPage._menu, "the hub's first row leads to the series' X-Ray")
S.shot("hub")
S.tap("📦 Series X-Ray…")
S.check(S.top() == SeriesPage._menu, "the series' X-Ray is open")
S.shot("first_page")
S.tap(S.top().item_table[1].text)
shoot("series-xray-list.png")
S.tap(S.top().item_table[staged and 2 or 1].text)
S.check(S.top() == SeriesPage._window, "an entry's page, with what each book says")
shoot("series-xray-entry.png")

S.finish()
