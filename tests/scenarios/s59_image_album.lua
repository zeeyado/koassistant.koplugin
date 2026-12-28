-- The Generated Images gallery as an album (B881, B1059), on KOReader's own
-- windows with a reader's taps, swipes and keys. A picture of a set opens on
-- the whole screen with the others of its set before and after it: the title
-- says what it is of, the line under it where one is and where in the book the
-- picture belongs; a tap on the right or the left third of the screen, a swipe
-- and the page keys turn; a tap in the middle takes the title and the buttons
-- away, and they stay away while the reader turns; at an original size a swipe
-- moves the picture, as in KOReader. Delete goes on with the next picture, a
-- picture just made opens with its book's others behind it, and closing leaves
-- the grid on the page of the picture shown last. The ☰ of the gallery and of
-- the three other lists that cross all books lead to one another. The gallery
-- stands newest first or as in the book, and shows a book's pictures by who and
-- what is in them, or by style, each a page of tiles; a picture from before the
-- place was kept gets it from KOReader's own reading statistics, a real
-- database here. Pictures of one passage, or made from one another, are one
-- tile, whose other pictures have a page of their own (B1083). The pictures are
-- planted through the plugin's own save; no provider is asked.
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.features({ image_gen_provider = "openai", api_keys = { openai = "sk-scenario-not-a-key" } })

local ui = S.open("Mock Series 3")
local file = ui.document.file
local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local lfs = require("libs/libkoreader-lfs")
local ContextExtractor = require("koassistant.request.context_extractor")
local ImageBrowser = require("koassistant.images.image_browser")
local ImageGenerator = require("koassistant.images.image_generator")
local UIManager, Screen = S.UIManager, S.Screen
local TITLE = "Mock Series 3 - The Orchard"

-- ── Pictures, each with a gray of its own, saved as drawn ones are ──
local GRAYS, count = {}, 0
local function plant(subject, gray, book, meta, w, h)
    count = count + 1
    local bb = Blitbuffer.new(w or 600, h or 900, Blitbuffer.TYPE_BB8)
    bb:fill(Blitbuffer.Color8(gray))
    local png = S.RUN .. "/planted" .. count .. ".png"
    bb:writePNG(png)
    bb:free()
    local f = assert(io.open(png, "rb"))
    local bytes = f:read("*a")
    f:close()
    meta = meta or {}
    meta.provider, meta.model = "openai", "scenario"
    local path, decoded = ImageGenerator.saveImage(bytes, subject, book, "A picture of " .. subject .. ", drawn for a check.",
        nil, meta)
    assert(path, "planted")
    -- (the gallery is newest first: a minute between each)
    lfs.touch(path, 1700000000 + count * 60)
    local name = path:match("([^/]+)$")
    GRAYS[name] = gray
    return name, decoded
end
local THIS = { file = file, title = TITLE }
local OTHER = { file = S.book("Mock Series 1"), title = "Mock Series 1 - The Mill" }
local names = {}
for i = 1, 11 do
    names[i] = plant("Scene " .. i .. " by the salt-apple rows", 20 + i * 15, THIS,
        { place = { share = i / 20, xpointer = "/body" }, style = i == 9 and "an ink drawing" or nil })
end
plant("A mill wheel", 240, OTHER)
plant("An owl on a lighthouse", 10, nil)

local function onRecord()
    local out = {}
    for name in pairs(ImageGenerator.readIndex()) do out[#out + 1] = name end
    return out
end

-- ── Fingers, keys, what is on the screen ──
-- (a message or a notice that goes by itself is gone once the loop is stepped
-- through its timers: what each said is kept)
local spoken = {}
do
    local show = UIManager.show
    UIManager.show = function(self, w, ...)
        if type(w) == "table" and type(w.text) == "string" and not w.title_bar then spoken[#spoken + 1] = w.text end
        return show(self, w, ...)
    end
end
local function said(text) return tostring(spoken[#spoken]):find(text, 1, true) ~= nil end
local function gesture(kind, x, y, more)
    local ges = { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = require("ui/time").now() }
    for k, v in pairs(more or {}) do ges[k] = v end
    UIManager:sendEvent(Event:new("Gesture", ges))
    S.settle(1)
    UIManager:forceRePaint()
end
local function key(name)
    UIManager:sendEvent(Event:new("KeyPress", require("device/key"):new(name, Device.input.modifiers or {})))
    S.settle(1)
    UIManager:forceRePaint()
end
local function view()
    local w = S.top()
    return w and w.items and w.turn and w or nil
end
-- the gray in the middle of the screen
local function middle()
    return Screen.bb:getPixel(math.floor(Screen:getWidth() / 2), math.floor(Screen:getHeight() / 2)):getColor8().a
end
local function shows(name)
    local v = view()
    return v ~= nil and v:item().name == name and math.abs(middle() - GRAYS[name]) <= 2
end
local function line() return view() and view().title_bar.subtitle or "" end
local function tapAt(share) gesture("tap", math.floor(Screen:getWidth() * share), math.floor(Screen:getHeight() / 2)) end
local function swipe(direction)
    gesture("swipe", math.floor(Screen:getWidth() / 2), math.floor(Screen:getHeight() / 2), { direction = direction, distance = 200 })
end
local function icon(w) return w.title_bar.left_button end
-- the line under a page's title: whose pictures they are
local function under(page) return select(2, require("koassistant.ui.full_page").shownTitle(page.title_bar)) end
local function menuRows(page)
    icon(page).callback()
    S.settle()
    local out = {}
    for _r, row in ipairs(S.top().buttons) do
        for _c, b in ipairs(row) do out[#out + 1] = b.enabled == false and "(" .. b.text .. ")" or b.text end
    end
    return table.concat(out, " | ")
end

-- ── 1. The gallery's first page, and its way to the other lists ──
S.plugin:showImageBrowser()
S.settle()
local places = S.top()
local rows = table.concat(S.texts(places), " | ")
S.note("the places:", rows)
S.check(rows:find("All images", 1, true) and rows:find(TITLE, 1, true) and rows:find("Without a book", 1, true),
    "the gallery opens on the places its pictures come from")
rows = menuRows(places)
S.note("its ☰:", rows)
S.check(rows:find("Chat History → | Notebooks → | Artifacts → | (Generated Images) | New picture…", 1, true) == 1,
    "its ☰ leads to the other lists, itself greyed")
S.shot("places_menu")
S.tap("Artifacts →")
S.settle()
local artifacts = S.top()
S.check(not UIManager:isWidgetShown(places) and artifacts ~= places, "Artifacts → closes the gallery and opens the artifacts")
rows = menuRows(artifacts)
S.note("the artifacts' ☰:", rows)
S.check(rows:find("Chat History → | Notebooks → | (Artifacts) | Generated Images →", 1, true) == 1, "whose ☰ leads back")
-- (nobody has written into a notebook yet)
S.tap("Notebooks →")
S.check(said("No notebooks yet."), "a list with nothing in it only says so")
S.settle()
S.check(S.top() == artifacts, "and the reader is where they were")
do
    local history = require("koassistant.request.message_history"):new(nil, nil)
    history:addUserMessage("The passage.", true)
    history:addUserMessage("Who keeps the orchard?", false)
    history:addAssistantMessage("The grower's daughter keeps it.", "scenario")
    require("koassistant.chat.chat_history_manager"):new():saveConversation(history, { path = file, ui = ui,
        highlighted_text = "the orchard", config = { provider = "anthropic", features = {} },
        book_metadata = { title = TITLE, author = "An author" } })
    S.check(require("koassistant.chat.notebook").addEntry(file, "A line of the reader's own.\n"), "a chat and a notebook, planted")
end
icon(artifacts).callback()
S.settle()
S.tap("Notebooks →")
S.settle()
S.check(not UIManager:isWidgetShown(artifacts), "one with something in it takes the page's place")
rows = menuRows(S.top())
S.check(rows:find("Chat History → | (Notebooks) | Artifacts → | Generated Images →", 1, true) == 1, "the notebooks': " .. rows)
S.tap("Chat History →")
S.settle()
rows = menuRows(S.top())
S.check(rows:find("(Chat History) | Notebooks → | Artifacts → | Generated Images →", 1, true) == 1, "the chats': " .. rows)
S.tap("Generated Images →")
S.settle()
places = S.top()
S.check(#places.item_table == 4 and places.title == "Generated Images", "and Generated Images → comes back to the gallery")

-- ── 2. A book's pictures, one on the whole screen ──
S.tap(TITLE, places)
S.settle()
local grid = S.top()
S.check(grid.items ~= nil and #grid.items == 11 and grid:pageCount() == 2, "the book's eleven pictures, on two pages of the grid")
S.shot("grid")
grid.on_tap(grid.items[3])
S.settle()
UIManager:forceRePaint()
S.check(shows(names[9]), "a tap opens that picture (" .. middle() .. ")")
local v = view()
S.note("title:", v.title_bar.title, "; line:", line())
S.check(v.title_bar.title == "Scene 9 by the salt-apple rows", "the title says what it is of")
S.check(line() == "3 of 11 · 45% · Ink drawing", "the line under it: where one is, where in the book, the style: " .. line())
S.shot("whole")
local ids, id_of = {}, {}
for id, b in pairs(v.button_table.button_by_id) do id_of[b] = id end
for _idx, b in ipairs(v.button_table.buttons_layout[1]) do ids[#ids + 1] = tostring(id_of[b]) end
S.note("the row:", table.concat(ids, " "))
S.check(table.concat(ids, " ") == "image_change image_regenerate image_size image_rotate image_info delete_image prev_image next_image close",
    "the row as shipped: nothing is left for More…, so it has none")

-- ── 3. Turning ──
tapAt(0.9)
S.check(shows(names[8]) and line():find("^4 of 11") ~= nil, "a tap on the right: the next picture")
tapAt(0.1)
S.check(shows(names[9]), "a tap on the left: the one before")
swipe("west")
S.check(shows(names[8]), "a swipe to the left: the next one")
swipe("east")
S.check(shows(names[9]), "a swipe to the right: the one before")
if Device:hasKeys() then
    key("RPgFwd")
    S.check(shows(names[8]), "the page key: the next one")
    key("RPgBack")
    S.check(shows(names[9]), "and back")
end
v.button_table:getButtonById("next_image").callback()
S.settle(1)
UIManager:forceRePaint()
S.check(shows(names[8]), "the arrow on the row: the next one")
v:_show(1)
UIManager:forceRePaint()
S.check(shows(names[11]) and v.button_table:getButtonById("prev_image").enabled == false,
    "on the first picture the arrow back is greyed")
tapAt(0.1)
S.settle()
S.check(shows(names[11]) and said("This is the first picture."), "and a tap there says so")

-- ── 4. The picture alone ──
local with_bars = v.img_container_h
tapAt(0.5)
S.check(shows(names[11]) and v.img_container_h == Screen:getHeight() and v.img_container_h > with_bars,
    "a tap in the middle: the picture alone on the screen")
S.shot("alone")
tapAt(0.9)
S.check(shows(names[10]) and v.img_container_h == Screen:getHeight(), "and it stays so while the reader turns")
tapAt(0.5)
S.check(v.img_container_h == with_bars and line():find("^2 of 11") ~= nil, "another tap brings them back, on this picture")

-- ── 5. Its original size: a swipe moves it, and the next picture is whole again ──
local size = v.button_table:getButtonById("image_size")
size.callback()
S.settle(1)
UIManager:forceRePaint()
S.check(v.scale_factor == 1, "original size")
v:onZoomIn(4)
UIManager:forceRePaint()
local was = v._center_x_ratio
swipe("west")
S.check(view() == v and v:item().name == names[10] and v._center_x_ratio ~= was, "a swipe moves a picture larger than the screen")
tapAt(0.9)
S.check(shows(names[9]) and v.scale_factor == 0, "the next one is whole on the screen again")

-- ── 6. What the triangle opens, and Info ──
v.title_bar.left_button.callback()
S.settle(1)
UIManager:forceRePaint()
S.check(tostring(v.title_bar.subtitle):find("A picture of Scene 9 by the salt-apple rows, drawn for a check.", 1, true) ~= nil,
    "the triangle opens the prompt")
S.shot("prompt")
v.title_bar.left_button.callback()
S.settle(1)
v.button_table:getButtonById("image_info").callback()
S.settle()
local info = S.top()
S.check(info ~= v and tostring(info.text):find("Drawn by OpenAI / scenario.", 1, true) ~= nil, "Info: who drew it, and its prompt")
S.check(info.title == v.title_bar.title and tostring(info.text):match("[^\n]*$") == "File: " .. v:item().name,
    "under the picture's own title, with its file's name at the end: " .. tostring(info.title) .. " / " .. tostring(info.text):match("[^\n]*$"))
UIManager:close(info)
S.settle()

-- ── 7. Delete goes on with what is left ──
v.button_table:getButtonById("delete_image").callback()
S.settle()
S.check(tostring(S.top().text) == "Delete this image?\n\n" .. v.title_bar.title, "Delete asks first, and says which: "
    .. tostring(S.top().text):gsub("\n", " / "))
S.top().ok_callback()
UIManager:close(S.top())
S.settle()
UIManager:forceRePaint()
S.check(view() == v and shows(names[8]) and line():find("^3 of 10") ~= nil,
    "the picture that took its place is shown: " .. line())

-- ── 8. A picture just made while the view is open comes into it; closed, the grid shows the last one's page ──
local fresh, decoded = plant("A picture made just now", 200, THIS, { place = { share = 0.2 } })
local heard = 0
ImageBrowser.showNew(fresh, function() heard = heard + 1 end, decoded)
S.settle()
UIManager:forceRePaint()
S.check(view() == v and shows(fresh) and line():find("^1 of 11") ~= nil, "a new picture of the set comes into the open view")
S.check(heard == 1, "and who asked for it hears")
v:_show(11)
UIManager:forceRePaint()
S.check(shows(names[1]), "the last picture")
v:onClose()
S.settle()
UIManager:forceRePaint()
S.check(S.top() == grid and grid.page == 2, "closed: the grid is on the page of the picture shown last")

-- ── 9. A picture just made with no gallery open: its book's others behind it ──
S.closeAll()
heard = 0
local again, bb = plant("A second one", 90, THIS)
ImageBrowser.showNew(again, function() heard = heard + 1 end, bb)
S.settle()
UIManager:forceRePaint()
v = view()
S.check(shows(again) and line() == "1 of 12", "a picture just made opens on the whole screen: " .. line())
tapAt(0.9)
S.check(shows(fresh), "with the book's others behind it")
v:onClose()
S.settle()
S.check(heard == 1 and S.top() == ui, "closed, the reader is back in the book")
-- one with no book, alone in its set: no arrows, a tap anywhere is the middle's
local lone
for name in pairs(ImageGenerator.readIndex()) do if name:find("owl", 1, true) then lone = name end end
ImageBrowser.showNew(lone)
S.settle()
UIManager:forceRePaint()
v = view()
S.check(shows(lone) and v.button_table:getButtonById("next_image") == nil and #v.items == 1, "a picture alone in its set has no arrows")
-- (as a picture saved before its prompt was kept)
S.check(v.button_table:getButtonById("image_info").enabled, "Info is there")
v:item().entry.prompt = nil
v:_show(1)
UIManager:forceRePaint()
S.check(v.button_table:getButtonById("image_info").enabled == false and not v.title_bar.left_icon,
    "and is greyed for a picture nothing is recorded of, which has no triangle either")
tapAt(0.9)
S.check(shows(lone) and v.with_title_bar == false, "and a tap on its right third is the middle's")
v:onClose()
S.settle()

-- ── 10. The screen turned: by the device's own sensor, which asks the window
-- on top alone ──
S.plugin:showImageBrowser()
S.settle()
places = S.top()
S.tap(TITLE, places)
S.settle()
grid = S.top()
grid.on_tap(grid.items[1])
S.settle()
v = view()
v:_show(12)
local w0, h0 = Screen:getWidth(), Screen:getHeight()
UIManager:sendEvent(Event:new("SetRotationMode", 1))
S.settle()
UIManager:forceRePaint()
S.check(Screen:getWidth() == h0 and view() == v and v.width == h0 and v.height == w0 and shows(names[1])
    and v.title_bar.width == h0 and v.button_table.width > w0
    -- (its border lies outside the screen, on every side)
    and 2 * v.main_frame.dimen.x + v.main_frame.dimen.w == h0 and 2 * v.main_frame.dimen.y + v.main_frame.dimen.h == w0,
    "the screen turned: the same picture, over the whole screen (" .. Screen:getWidth() .. "x" .. Screen:getHeight() .. ")")
S.shot("turned")
v:onClose()
S.settle()
UIManager:forceRePaint()
S.check(S.top() == grid and grid.dimen.w == h0 and grid:perPage() == 8 and grid.page == 2,
    "the grid under it took the new shape too, on the page of that picture")
UIManager:sendEvent(Event:new("SetRotationMode", 0))
S.settle()
UIManager:forceRePaint()
S.check(Screen:getWidth() == w0 and S.top() == grid and grid.dimen.w == w0 and grid:perPage() == 9, "turned back from the grid")
grid:onClose()
S.settle()
UIManager:forceRePaint()
S.check(S.top() == places and places.dimen.w == w0, "and the list of places under that one")
S.closeAll()

-- ── 11. An interface that runs right to left: the next picture lies on the left ──
do
    local mirrored = BD.mirroredUILayout
    BD.mirroredUILayout = function() return true end
    ImageBrowser.showNew(names[5])
    S.settle()
    local at = view().at
    tapAt(0.1)
    S.check(view().at == at + 1, "mirrored: a tap on the left is the next picture")
    swipe("east")
    BD.mirroredUILayout = mirrored
    S.check(view() ~= nil, "and nothing fails")
    S.closeAll()
end

-- ── 12. The book's title is in the line where the pictures come from more than one ──
do
    local function allImages()
        S.plugin:showImageBrowser()
        S.settle()
        if S.top().item_table then
            S.tap("All images", S.top())
            S.settle()
        end
        local all = S.top()
        for i, item in ipairs(all.items) do
            if item.name == names[8] then all.on_tap(all.items[i]) end
        end
        S.settle()
        local text = line()
        S.closeAll()
        return text
    end
    local with, total = allImages(), #onRecord()
    S.check(with:find("^%d+ of " .. total .. " · Mock Series 3 .-· 40%%$") ~= nil, "All images: the line names the book: " .. with)
    local others = {}
    for name, entry in pairs(ImageGenerator.readIndex()) do
        if entry.book_file ~= file then others[#others + 1] = name end
    end
    ImageGenerator.deleteImages(others)
    local without = allImages()
    S.check(without:find("^%d+ of %d+ · 40%%$") ~= nil, "with one book's pictures alone it does not: " .. without)
end

-- ── 13. Where a picture belongs in its book ──
do
    local pages = ui.document:getPageCount()
    ui:handleEvent(Event:new("GotoPage", math.floor(pages / 2)))
    S.settle()
    local page = ContextExtractor.currentPage(ui)
    local place = ImageGenerator.placeOf(ui, file)
    S.check(place ~= nil and math.abs(place.share - page / pages) < 0.001 and type(place.xpointer) == "string",
        "a picture with no passage stands at the page the reader is on (" .. tostring(place and place.share) .. ")")
    local start = ui.document:getPageXPointer(3)
    place = ImageGenerator.placeOf(ui, file, start)
    S.check(place ~= nil and place.xpointer == start and math.abs(place.share - 3 / pages) < 0.001, "one of a passage where the passage begins")
    S.check(ImageGenerator.placeOf(ui, OTHER.file) == nil and ImageGenerator.placeOf(nil, file) == nil,
        "a book that is not open: nobody can say")
end

-- ── 14. The book's order, with pictures from before they kept their place ──
do
    ImageGenerator.deleteImages(onRecord())
    require("koassistant.artifacts.action_cache").setXrayCache(file, '{"type":"fiction","characters":['
        .. '{"name":"Wren Haskett","aliases":["the grafter"],"role":"Keeps the trees"},'
        .. '{"name":"Tobias Hale","role":"Buys the fruit"},{"name":"Odile","role":"In no picture"}],'
        .. '"locations":[{"name":"The Salt Row"}]}', 1, { model = "scenario", used_book_text = true })
    local WATER, INK = "a watercolor painting", "an ink drawing"
    local at = {}
    -- (planted oldest first; share nil = from before the place was kept)
    for _idx, p in ipairs({
        { "Tobias Hale shut the gate.", 200, nil, nil, WATER },           -- (its passage names him)
        { "The late frost", 190, 0.8, { "Wren Haskett" }, WATER },
        { "The first graft", 180, 0.2, { "the grafter", "The Salt Row" }, INK },
        { "A cart on the road", 170, 0.5, { "Tobias Hale", "The Salt Row" }, WATER },
        { "Tobias Hale shut the gate.", 160, nil, nil, WATER },           -- drawn again, much later
        { "Seeds", 150, 0.02 }, { "A wall", 140, 0.04 }, { "Rain", 130, 0.06 }, { "Bees", 120, 0.08 },
        { "Wren's hands", 110, 0.95, { "Wren Haskett" }, WATER },
    }) do
        at[#at + 1] = plant(p[1], p[2], THIS, { place = p[3] and { share = p[3] }, entries = p[4], style = p[5] })
    end
    local mill = plant("A mill wheel", 240, OTHER)
    plant("The mill at night", 230, OTHER)
    -- the two old ones as v0.24 saved them: made in 2020, a day and a month in
    local store = require("luasettings"):open(ImageGenerator.getImagesDir() .. "/" .. ImageGenerator.getIndexFilename())
    local index = store:readSetting("images")
    index[at[1]].created, index[at[5]].created = 1600086400, 1602600000
    store:saveSetting("images", index)
    store:flush()
    -- what KOReader's statistics have of that time: 30 of 100 pages, a month later 90 of 100
    local SQ3 = require("lua-ljsqlite3/init")
    local db = require("datastorage"):getSettingsDir() .. "/statistics.sqlite3"
    S.note("a statistics database of KOReader's own:", tostring(lfs.attributes(db, "mode")))
    local md5 = ui.doc_settings:readSetting("partial_md5_checksum")
    S.check(type(md5) == "string" and md5:find("^%x+$") ~= nil, "KOReader keeps the book's checksum: " .. tostring(md5))
    local conn = SQ3.open(db)
    conn:exec([[
        CREATE TABLE IF NOT EXISTS book (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT, authors TEXT, notes INTEGER,
            last_open INTEGER, highlights INTEGER, pages INTEGER, series TEXT, language TEXT, md5 TEXT,
            total_read_time INTEGER, total_read_pages INTEGER);
        CREATE TABLE IF NOT EXISTS page_stat_data (id_book INTEGER, page INTEGER NOT NULL DEFAULT 0,
            start_time INTEGER NOT NULL DEFAULT 0, duration INTEGER NOT NULL DEFAULT 0,
            total_pages INTEGER NOT NULL DEFAULT 0, UNIQUE (id_book, page, start_time));]])
    conn:exec(string.format("INSERT INTO book (id, title, authors, md5) VALUES (90001, 'as it was', 'A', '%s');", md5))
    for _idx, v in ipairs({ { 29, 1600000000 }, { 30, 1600086000 }, { 31, 1600087000 }, { 90, 1602590000 } }) do
        conn:exec(string.format("INSERT INTO page_stat_data VALUES (90001, %d, %d, 30, 100);", v[1], v[2]))
    end
    conn:close()

    local function open(title)
        S.plugin:showImageBrowser()
        S.settle()
        S.tap(title, S.top())
        S.settle()
        return S.top()
    end
    local function order(g)
        local out = {}
        for i, item in ipairs(g.items) do
            for n, name in ipairs(at) do if item.name == name then out[i] = tostring(n) end end
            out[i] = out[i] or "?"
        end
        return table.concat(out, " ")
    end
    grid = open(TITLE)
    S.check(order(grid) == "10 9 8 7 6 5 4 3 2", "newest first, as shipped, the two of one passage as one: " .. order(grid))
    rows = menuRows(grid)
    S.note("its ☰:", rows)
    S.check(rows == "Order: Newest first | People and things… | Styles… | New picture… | Delete these images… | Quick Settings",
        "the ☰ of a book's pictures: " .. rows)
    S.shot("set_menu")
    S.tap("Order: Newest first")
    S.settle()
    UIManager:forceRePaint()
    S.check(S.top() == grid and grid.page == 1 and order(grid) == "6 7 8 9 3 5 4 2 10",
        "as in the book: the two old ones at 30%: " .. order(grid))
    S.check(ImageGenerator.readIndex()[at[5]].place.share == 0.3, "what the statistics say is kept with the picture")
    rows = menuRows(grid)
    S.check(rows:find("^Order: As in the book | ") ~= nil, "the row says so: " .. rows)
    UIManager:close(S.top())
    S.settle()
    grid.on_tap(grid.items[6])
    S.settle()
    UIManager:forceRePaint()
    S.check(shows(at[5]) and line() == "6 of 9 · 30% · Watercolor · Versions: 2", "the line of an old picture: " .. line())
    tapAt(0.9)
    S.check(shows(at[4]) and line():find("^7 of 9 · 50%%") ~= nil, "turning goes on through the book: " .. line())
    view():onClose()
    S.settle()
    -- a picture made from here stands in its place, and the grid is on its page
    local newPicture = rawget(S.plugin, "newPicture")
    local asked_for
    S.plugin.newPicture = function(_self, book, on_close)
        asked_for = book
        local name, made = plant("The last apples", 100, THIS, { place = { share = 0.99 } })
        at[11] = name
        ImageBrowser.showNew(name, on_close, made)
    end
    icon(grid).callback()
    S.settle()
    S.tap("New picture…")
    S.settle()
    UIManager:forceRePaint()
    S.plugin.newPicture = newPicture
    S.check(asked_for == file and shows(at[11]) and line() == "10 of 10 · 99%", "a new picture opens in its place: " .. line())
    view():onClose()
    S.settle()
    S.check(S.top() == grid and grid.page == 2 and grid.items[10].name == at[11], "and closed, the grid shows its page")

    -- ── 15. People and things ──
    local function tiles(page)
        local out = {}
        for i, tile in ipairs(page.items) do out[i] = tile.label .. " " .. tile.count end
        return table.concat(out, ", ")
    end
    icon(grid).callback()
    S.settle()
    S.tap("People and things…")
    S.settle()
    UIManager:forceRePaint()
    local people = S.top()
    S.check(people ~= grid and people.title == "People and things (3)" and under(people) == TITLE
        and tiles(people) == "Wren Haskett 3, Tobias Hale 2, The Salt Row 2",
        "who and what the pictures show, people first: " .. tiles(people))
    S.check(people.items[1].name == at[10] and people.items[1].thumb ~= nil, "a tile is that one's newest picture")
    S.shot("people")
    people.on_tap(people.items[1])
    S.settle()
    local his = S.top()
    S.check(his.title == "Generated Images (3)" and under(his) == "Wren Haskett" and order(his) == "3 2 10",
        "a tap opens that one's pictures, as in the book: " .. his.title .. " / " .. tostring(under(his)) .. " " .. order(his))
    rows = menuRows(his)
    S.check(rows == "Order: As in the book | Delete these images… | Quick Settings", "whose ☰ has the order too: " .. rows)
    UIManager:close(S.top())
    S.settle()
    his.on_tap(his.items[1])
    S.settle()
    view().button_table:getButtonById("delete_image").callback()
    S.settle()
    S.top().ok_callback()
    UIManager:close(S.top())
    S.settle()
    view():onClose()
    S.settle()
    his:onClose()
    S.settle()
    UIManager:forceRePaint()
    S.check(S.top() == people and tiles(people) == "Tobias Hale 2, Wren Haskett 2, The Salt Row 1",
        "one of them deleted: the tiles are counted again: " .. tiles(people))
    rows = menuRows(people)
    S.check(rows == "Quick Settings", "the page's own ☰: " .. rows)
    UIManager:close(S.top())
    S.settle()
    people:onClose()
    S.settle()
    S.check(S.top() == grid and #grid.items == 9, "and so is the book's grid under it")

    -- ── 16. Styles ──
    icon(grid).callback()
    S.settle()
    S.tap("Styles…")
    S.settle()
    UIManager:forceRePaint()
    local styles = S.top()
    S.check(styles.title == "Styles (2)" and under(styles) == TITLE and tiles(styles) == "Watercolor 4, Without a style 5", "the styles, the ones without last: "
        .. styles.title .. ": " .. tiles(styles))
    S.shot("styles")
    styles.on_tap(styles.items[1])
    S.settle()
    S.check(S.top().title == "Generated Images (4)" and under(S.top()) == "Watercolor" and order(S.top()) == "5 4 2 10",
        "a tap opens that style's: " .. S.top().title .. " / " .. tostring(under(S.top())) .. " " .. order(S.top()))
    S.closeAll()

    -- ── 17. All images: book after book, and a book of which nothing is known ──
    grid = open("All images")
    S.check(order(grid) == "6 7 8 9 5 4 2 10 11 ? ?", "one book after the other, the one with the newest picture first: " .. order(grid))
    icon(grid).callback()
    S.settle()
    S.tap("Styles…")
    S.settle()
    S.top().on_tap(S.top().items[1])
    S.settle()
    S.top().on_tap(S.top().items[1])
    S.settle()
    S.check(line():find("^1 of 4 · Mock Series 3 .- · 30%% · Watercolor · Versions: 2$") ~= nil,
        "a style's pictures from all books name the book: " .. line())
    S.closeAll()
    S.plugin:showImageBrowser()
    S.settle()
    S.tap(OTHER.title, S.top())
    S.settle()
    grid = S.top()
    icon(grid).callback()
    S.settle()
    S.tap("Order: As in the book")
    S.settle()
    S.check(#grid.items == 2 and grid.items[2].name == mill, "back to the newest first")
    icon(grid).callback()
    S.settle()
    spoken = {}
    S.tap("Order: Newest first")
    S.check(said("It is not known where in the book these pictures belong."), "a book the statistics do not know: said")
    UIManager:close(S.top())
    S.settle()
    rows = menuRows(grid)
    S.check(rows:find("^Order: Newest first | ") ~= nil, "and nothing is changed")
    S.tap("People and things…")
    S.check(said("comes from the book's X-Ray"), "and without an X-Ray nobody is known in them")
    S.closeAll()
    -- (pictures of no book have styles, and no book's order)
    plant("A fox in the snow", 210, nil, { style = INK })
    plant("A ship of glass", 220, nil, { style = INK })
    plant("A quiet street", 225, nil, { style = WATER })
    grid = open("Without a book")
    rows = menuRows(grid)
    S.check(rows == "Styles… | New picture… | Delete these images… | Quick Settings", "the ☰ of the pictures of no book: " .. rows)
    S.tap("Styles…")
    S.settle()
    S.top().on_tap(S.top().items[1])
    S.settle()
    local inks = S.top()
    rows = menuRows(inks)
    S.check(inks.title == "Generated Images (2)" and under(inks) == "Ink drawing" and rows == "Delete these images… | Quick Settings",
        "and of a style's among them: " .. inks.title .. ": " .. rows)
    S.closeAll()

    -- ── 18. A device without a touchscreen: lists of names ──
    local touch = Device.isTouchDevice
    Device.isTouchDevice = function() return false end
    local list = open(TITLE)
    S.check(#list.item_table == 9 and list.items == nil and list.item_table[1].text:find("The last apples", 1, true) ~= nil
        and list.item_table[7].text == at[5]:gsub("%.%w+$", "") .. " (2)",
        "a list of names, a stack with its number: " .. tostring(list.item_table[1].text) .. " | " .. tostring(list.item_table[7].text))
    icon(list).callback()
    S.settle()
    S.tap("People and things…")
    S.settle()
    local names_list = S.top()
    S.check(names_list.title == "People and things (3)" and names_list.item_table[1].text == "Tobias Hale"
        and names_list.item_table[1].mandatory == "2", "People and things as one too")
    S.tap("Tobias Hale", names_list)
    S.settle()
    S.check(S.top().title == "Generated Images (2)" and under(S.top()) == "Tobias Hale", "a tap opens the person's list")
    S.top():onClose()
    S.top():onClose()
    S.settle()
    S.check(S.top() == list, "back at the list of names")
    list.item_table[7].callback()
    S.settle()
    local two_of = S.top()
    S.check(two_of.title == "Versions (2)" and two_of.item_table[1].text == "1. Watercolor" and two_of.item_table[2].text == "2. Watercolor",
        "a tap on a stack opens the list of its versions: " .. two_of.title .. ": " .. tostring(two_of.item_table[1].text))
    two_of.item_table[1].callback()
    S.settle()
    UIManager:forceRePaint()
    S.check(shows(at[1]) and line():find("^Version 1 of 2") ~= nil, "and a tap there the picture: " .. line())
    Device.isTouchDevice = touch
    S.closeAll()
end

-- ── 19. Stacks: what belongs together is one tile (B1083) ──
do
    ImageGenerator.deleteImages(onRecord())
    local WATER, INK = "a watercolor painting", "an ink drawing"
    local GATE = "The gate in the wall stood open."
    local one = plant(GATE, 200, THIS, { place = { share = 0.4 }, style = WATER })
    local jars = plant("A row of jars", 180, THIS, { place = { share = 0.1 } })
    local two = plant(GATE, 160, THIS, { place = { share = 0.4 }, style = INK })
    local wren = plant("Wren Haskett", 140, THIS, { entries = { "Wren Haskett" }, place = { share = 0.6 } })
    local three = plant(GATE, 120, THIS, { place = { share = 0.4 } })
    -- (as a picture made from another one is recorded)
    local bare = plant("Wren Haskett", 100, THIS, { entries = { "Wren Haskett" }, place = { share = 0.6 },
        stack = wren, from = wren, changes = { "without the hat" } })
    local features = S.plugin.settings:readSetting("features")
    features.image_gallery_order = "newest"
    S.plugin.settings:saveSetting("features", features)

    S.plugin:showImageBrowser()
    S.settle()
    UIManager:forceRePaint()
    grid = S.top()
    local function tiles(page)
        local out = {}
        for i, item in ipairs(page.items) do out[i] = item.label .. " " .. tostring(item.count) end
        return table.concat(out, " | ")
    end
    S.check(grid.title == "Generated Images (3)" and under(grid) == TITLE and tiles(grid) == "Wren Haskett 2 | The gate in the wall stood open 3 | A row of jars nil",
        "three tiles for six pictures: " .. grid.title .. ": " .. tiles(grid))
    S.check(grid.items[1].name == bare and grid.items[2].name == three, "the newest on top")
    S.check(ImageBrowser.count() == 3 and ImageGenerator.booksWithImages()[file].count == 3, "the other surfaces count them so too")
    S.shot("stacks")
    -- the edges of the pictures under it, on the screen
    local pile
    local function find(w)
        if type(w) ~= "table" or pile then return end
        if type(w.step) == "number" and w.step > 0 then pile = w return end
        for _idx, child in ipairs(w) do find(child) end
    end
    find(grid)
    local function gray(x, y) return Screen.bb:getPixel(x, y):getColor8().a end
    local mid = pile and math.floor(pile.dimen.y + pile.dimen.h / 2)
    local right = pile and pile.dimen.x + pile.dimen.w - 1
    S.check(pile and gray(right, mid) == 0 and gray(right - pile.step, mid) == 0 and gray(right - math.floor(pile.step / 2), mid) == 255,
        "the edges of two more behind the picture")

    grid.on_tap(grid.items[2])
    S.settle()
    UIManager:forceRePaint()
    S.check(shows(three) and line() == "2 of 3 · 40% · Versions: 3", "on the whole screen: how many there are: " .. line())
    local function button(id) return view().button_table:getButtonById(id) end
    S.check(button("image_versions") ~= nil and button("image_versions").enabled, "and a button for them")
    S.shot("stack_view")
    tapAt(0.9)
    S.check(shows(jars) and not button("image_versions").enabled, "gray at a picture that is alone")
    tapAt(0.1)
    button("image_versions").callback()
    S.settle()
    UIManager:forceRePaint()
    local page = S.top()
    S.check(page.title == "Versions (3)" and under(page) == "" and page.items[1].name == one and page.items[3].name == three
        and tiles(page) == "1. Watercolor nil | 2. Ink drawing nil | 3. Without a style nil",
        "their page, the first made first, each with what tells it from the others: " .. page.title .. ": " .. tiles(page))
    S.shot("versions")
    rows = menuRows(page)
    S.check(rows == "Delete these images… | Quick Settings", "its ☰: " .. rows)
    UIManager:close(S.top())
    S.settle()
    page.on_tap(page.items[1])
    S.settle()
    UIManager:forceRePaint()
    S.check(shows(one) and line() == "Version 1 of 3 · Watercolor · 40%" and button("image_versions") == nil,
        "one of them on the whole screen: " .. line())
    button("delete_image").callback()
    S.settle()
    S.check(S.top().text:find("other versions", 1, true) == nil, "deleted there, it is one picture")
    S.top().ok_callback()
    UIManager:close(S.top())
    S.settle()
    UIManager:forceRePaint()
    S.check(shows(two) and line():find("^Version 1 of 2") ~= nil, "the next one comes: " .. line())
    view():onClose()
    S.settle()
    S.check(S.top() == page and page.title_bar.title_widget.text == "Versions (2)" and tiles(page) == "1. Ink drawing nil | 2. Without a style nil",
        "the page counts again: " .. page.title_bar.title_widget.text .. ": " .. tiles(page))
    page:onClose()
    S.settle()
    UIManager:forceRePaint()
    S.check(S.top() == grid and tiles(grid) == "Wren Haskett 2 | The gate in the wall stood open 2 | A row of jars nil",
        "closed, the gallery is under it, no picture between: " .. tiles(grid))

    -- another picture of that passage, made from the open view
    grid.on_tap(grid.items[2])
    S.settle()
    local four, made = plant(GATE, 80, THIS, { place = { share = 0.4 } })
    ImageBrowser.showNew(four, nil, made)
    S.settle()
    UIManager:forceRePaint()
    S.check(shows(four) and line() == "Version 3 of 3 · 40%" and button("image_versions") == nil,
        "a new one opens among its versions, the newest: " .. line())
    tapAt(0.1)
    S.check(shows(three) and line() == "Version 2 of 3 · 40%", "the one before it is a tap to the left: " .. line())
    view():onClose()
    S.settle()
    S.check(S.top() == grid and grid.items[1].name == four and grid.items[1].count == 3, "closed, it is on top of its stack in the gallery")
    S.closeAll()
    -- one that waited in the background while a newer one was made
    ImageBrowser.showNew(two)
    S.settle()
    UIManager:forceRePaint()
    S.check(shows(two) and line() == "Version 1 of 3 · Ink drawing · 40%", "one that is not the newest opens at its place among them: " .. line())
    -- a new version of another picture, while this one is open
    local hat, drawn = plant("Wren Haskett", 60, THIS, { entries = { "Wren Haskett" }, place = { share = 0.6 }, stack = wren, from = bare,
        changes = { "without the hat", "at the window" } })
    ImageBrowser.showNew(hat, nil, drawn)
    S.settle()
    UIManager:forceRePaint()
    S.check(shows(hat) and line() == "Version 3 of 3 · changed: at the window · 60%", "one of another stack takes the view's place: " .. line())
    view():onClose()
    S.settle()
    S.check(view() == nil, "and closed, no picture is under it")
    ImageGenerator.deleteImages({ hat })
    S.closeAll()

    -- a deletion takes the one on top; all of them are counted when all go
    S.plugin:showImageBrowser()
    S.settle()
    grid = S.top()
    grid.on_tap(grid.items[1])
    S.settle()
    button("delete_image").callback()
    S.settle()
    S.check(S.top().text:find("Its other versions stay.", 1, true) ~= nil, "the question says that the others stay: " .. S.top().text:gsub("\n", " / "))
    S.top().ok_callback()
    UIManager:close(S.top())
    S.settle()
    UIManager:forceRePaint()
    S.check(shows(three) and line() == "2 of 3 · 40% · Versions: 2", "the view goes on with the newest that is left of them: " .. line())
    view():onClose()
    S.settle()
    S.check(tiles(grid) == "Wren Haskett 2 | The gate in the wall stood open 2 | A row of jars nil" and grid.items[2].name == three,
        "the one before it is on top now, in its own place by age: " .. tiles(grid))
    icon(grid).callback()
    S.settle()
    S.tap("Delete all images…")
    S.settle()
    S.check(S.top().text == "Delete all 5 generated images?\n\nOlder versions are among them.", "all are counted: " .. S.top().text:gsub("\n", " / "))
    S.closeAll()
end

S.finish()
