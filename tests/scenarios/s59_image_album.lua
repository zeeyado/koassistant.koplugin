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
-- the three other lists that cross all books lead to one another. The pictures
-- are planted through the plugin's own save; no provider is asked.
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
S.check(table.concat(ids, " ") == "image_size image_rotate image_info delete_image prev_image next_image close",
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
UIManager:close(info)
S.settle()

-- ── 7. Delete goes on with what is left ──
v.button_table:getButtonById("delete_image").callback()
S.settle()
S.check(tostring(S.top().text):find("Delete this image?", 1, true) ~= nil, "Delete asks first")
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

S.finish()
