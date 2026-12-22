-- B883 on the real widgets: a look kept for one person of a book's X-Ray.
-- The entry's menu has the row Look in pictures… (under "Edit this entry:",
-- for a person, where Illustrate… is offered); it opens one box: the look in
-- the reader's words, Draft from the book, Cancel, Save, and Remove once one
-- is kept. A kept look is in the book's own settings, the row says where it
-- was kept, and the picture popup says in one grey line that it will be
-- used: at Illustrate… for the entry drawn, at Generate Image for the people
-- on the picture's list while the prompt writer is on. A tap on the line
-- opens the look. Draft from the book and the gallery's Keep this look… ask
-- the prompt writer's model (answered here by a recorder: the network is
-- blocked) and put the answer into the box; nothing is kept before Save. The
-- entry's description is made from the book's text, which is on Ask as
-- shipped: each of the two requests asks first. The box stays open under the
-- question and the request, so a Cancel there, or a request that fails,
-- leaves it holding what it held.
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.features({ image_gen_provider = "openai", api_keys = { openai = "sk-scenario-not-a-key" } })

local ui = S.open("Mock Series 3")
local file = ui.document.file
local Dialogs = require("koassistant.ui.dialogs")
local Actions = require("koassistant.prompts.actions")
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayParser = require("koassistant.xray.xray_parser")
local XrayBrowser = require("koassistant.xray.xray_browser")
local ImageGenerator = require("koassistant.images.image_generator")
local ImageOptions = require("koassistant.images.image_options")
local NetworkMgr = require("ui/network/manager")
local SafeDocSettings = require("koassistant.storage.doc_settings")

NetworkMgr.runWhenConnected = function(_self, fn) fn() end
local drawn
ImageGenerator.generate = function(text, _config, _settings, book_info, gen_opts)
    drawn = { text = text, book_info = book_info, gen_opts = gen_opts }
end
-- The prompt writer's model, answered by a recorder
local asked, answer = nil, nil
package.loaded["koassistant.request.gpt_query"] = {
    query = function(messages, cfg, cb)
        asked = { messages = messages, cfg = cfg }
        cb(true, answer)
    end,
}

local function looks()
    return SafeDocSettings.resolve(file, ui):readSetting(ImageGenerator.LOOKS_KEY)
end
-- The window on top, the on-screen keyboard aside (an input box sits under
-- its keyboard on a device without keys: KOA_SCREEN)
local function top()
    local stack = S.UIManager._window_stack
    for i = #stack, 1, -1 do
        if stack[i].widget.name ~= "VirtualKeyboard" then return stack[i].widget end
    end
end
local function title()
    local w = top()
    return w and (w.title or (w._frame and w._frame[1] and w._frame[1][1] and w._frame[1][1].title)) or ""
end
-- The grey line of the picture popup, by its row
local function keptRow()
    for _idx, row in ipairs(top()._rows or {}) do
        if row.id == "kept_look" then return row end
    end
end

local data = XrayParser.parse(ActionCache.getXrayCache(file).result)
XrayParser.mergeUserAliases(data, ActionCache.getUserAliases(file))
local gil, place
for _idx, item in ipairs(data.characters or {}) do
    if item.name == "Gil Rook" then gil = item end
end
for _idx, item in ipairs(data.locations or {}) do place = place or item end
local covered = math.floor((ActionCache.getXrayCache(file).progress_decimal or 0) * 100 + 0.5)
S.note("the X-Ray reaches", covered, "%; a place:", place and place.name)

local browser_opts = { title = "Mock Series 3 - The Orchard", book_file = file, plugin = S.plugin,
    configuration = S.plugin.configuration, enable_emoji = false }
XrayBrowser:show(data, browser_opts, ui)
S.settle()
local function entryMenu(item, category_key)
    local name = XrayParser.getItemName(item, category_key)
    XrayBrowser:_showEntityManagePopup(item, category_key, name, nil, nil, nil, true, {})
    S.settle()
    return table.concat(S.texts(top()), " | ")
end

-- ── The row: a person's entry, under "Edit this entry:" ──
local menu = entryMenu(gil, "characters")
S.note("the entry's menu:", menu)
S.check(menu:find("Edit this entry: | Names and matching… | Look in pictures…", 1, true) ~= nil,
    "a person's menu has Look in pictures… among the entry's own settings")
S.shot("entry_menu")
S.closeAll()
XrayBrowser:show(data, browser_opts, ui)
S.settle()
if place then
    menu = entryMenu(place, "locations")
    S.check(not menu:find("Look in pictures", 1, true), "a place has no such row: " .. menu)
    S.closeAll()
    XrayBrowser:show(data, browser_opts, ui)
    S.settle()
end

-- ── The box: empty at first, typed, saved ──
entryMenu(gil, "characters")
S.tap("Look in pictures…")
S.settle()
local box = top()
S.check(title() == "Look in pictures: Gil Rook", "the row opens the look's box: " .. title())
local words = table.concat(S.texts(top()), " | ")
S.note("the box:", words)
S.check(words:find("Draft from the book", 1, true) and words:find("Cancel | Save", 1, true)
    and not words:find("Remove", 1, true), "Draft from the book, Cancel and Save; nothing to remove yet")
S.check(box:getInputText() == "", "empty until the reader gives it one")
S.check(type(box.description) == "string" and box.description:find("face, hair, build, age", 1, true) ~= nil
    and box.description:find("Clothes are better left to the scene", 1, true) ~= nil, "the hint says what works")
S.shot("box_empty")
S.check(looks() == nil, "nothing is kept by opening it")
box._input_widget:setText("A lean man of about fifty with a grey beard,\n  a broken nose and pale eyes.")
S.tap("Save")
S.settle()
local kept = looks() and looks()["gil rook"]
S.check(kept and kept.text == "A lean man of about fifty with a grey beard, a broken nose and pale eyes.",
    "Save keeps the text on one line, under the entry's name")
S.check(kept and kept.name == "Gil Rook" and math.floor((kept.at or -1) * 100 + 0.5) == covered,
    "with how far the book's X-Ray had reached (" .. covered .. "%)")

-- ── The row and the box of a kept look ──
XrayBrowser:show(data, browser_opts, ui)
S.settle()
menu = entryMenu(gil, "characters")
local kept_row = "Look in pictures (kept at " .. covered .. "%)…"
S.check(menu:find(kept_row, 1, true) ~= nil, "the row says where it was kept: " .. menu)
S.tap(kept_row)
S.settle()
box = top()
words = table.concat(S.texts(top()), " | ")
S.check(box:getInputText() == kept.text and words:find("Cancel | Remove | Save", 1, true) ~= nil,
    "the box opens on the kept look, with Remove")
S.check(box.description:find("Kept when the book's X-Ray reached " .. covered .. "%.", 1, true) ~= nil,
    "and says where it was kept")
S.shot("box_kept")
S.tap("Cancel")
S.settle()
S.check(looks()["gil rook"].text == kept.text, "Cancel changes nothing")
S.closeAll()

-- ── Illustrate…: one grey line says the look will be used; a tap opens it ──
XrayBrowser:show(data, browser_opts, ui)
S.settle()
XrayBrowser.xray_data = XrayBrowser.xray_data or data
XrayBrowser:_illustrate(gil, "characters")
S.settle()
local popup = top()
local row = keptRow()
S.check(title() == "Illustrate \"Gil Rook\"" and row ~= nil
    and row.text == "Uses the look you kept for Gil Rook. Tap to change.",
    "the popup says the kept look will be used: " .. tostring(row and row.text))
S.check(popup._scroll == nil and popup._frame.dimen.h <= S.Screen:getHeight(), "and still fits the screen")
S.note("popup height with the line:", popup._frame.dimen.h, "of", S.Screen:getHeight())
S.shot("illustrate_line")
row.callback()
S.settle()
S.check(title() == "Look in pictures: Gil Rook" and top():getInputText() == kept.text,
    "a tap on the line opens the look")
S.tap("Cancel")
S.settle()
S.check(title() == "Illustrate \"Gil Rook\"" and keptRow() ~= nil, "Cancel: back in the popup, the line as it was")
-- the line follows the Prompt dial's other choice too: an entry's own prompt carries the look
S.tap("Illustrate")
S.check(drawn and drawn.gen_opts.entry and drawn.gen_opts.entry.name == "Gil Rook", "Illustrate draws the entry")
S.closeAll()

-- ── Generate Image: the people on the picture's list, while the writer reads them ──
local passage = "Gil Rook handed Tamsin the knife by way of hello."
S.chapter("The Grafter")
Dialogs.executeDirectAction(ui, Actions.highlight.image_gen, passage, S.plugin.configuration, S.plugin)
S.settle()
row = keptRow()
S.check(S.find("X-Ray entries: Gil Rook ▾") ~= nil and row ~= nil
    and row.text == "Uses the look you kept for Gil Rook. Tap to change.",
    "a passage that names him: the same line")
S.check(top()._scroll == nil and top()._frame.dimen.h <= S.Screen:getHeight(), "the popup fits the screen")
S.shot("passage_line")
S.tap("Prompt: Written by AI ▾")
S.tap("The passage as is, with your note and the style")
S.check(keptRow() == nil, "Passage as is reads no entry: no line")
S.tap("Prompt: Passage as is ▾")
S.tap({ "^Written by AI: chat model" })
S.check(keptRow() ~= nil, "Written by AI again: the line again")
-- removed from the line's box: the popup comes back without the line
keptRow().callback()
S.settle()
S.tap("Remove")
S.settle()
S.check(looks() == nil, "Remove takes the look out of the book's settings")
S.check(title() == "Generate Image" and keptRow() == nil, "and the popup is back without the line")
S.closeAll()

-- ── Draft from the book: the model's answer goes into the box, nothing is kept before Save ──
XrayBrowser:show(data, browser_opts, ui)
S.settle()
entryMenu(gil, "characters")
S.tap("Look in pictures…")
S.settle()
top()._input_widget:setText("typed first")
answer = "A wiry man in his fifties with a grey beard and a broken nose."
S.tap("Draft from the book")
S.settle()
-- the entry's description is made from the book's text: asked first, for the
-- provider that writes
local question = tostring(top() and top().title)
S.note("the question:", (question:gsub("\n", " / ")))
S.check(question:find("Look in pictures will send to Anthropic:", 1, true) ~= nil
    and question:find("this entry's description from the book's X-Ray (made from its text)", 1, true) ~= nil,
    "the tap asks before the entry's description goes, naming the provider and what goes")
S.check(asked == nil, "nothing is sent before the answer")
local under = false
for _idx, w in ipairs(S.UIManager._window_stack) do
    local widget = w.widget
    if widget and widget.getInputText and widget.title == "Look in pictures: Gil Rook"
            and widget:getInputText() == "typed first" then
        under = true
    end
end
S.check(under, "the box stays open under the question, holding what was typed")
if os.getenv("KOA_SCREEN") then
    local box_under
    for _idx, w in ipairs(S.UIManager._window_stack) do
        if w.widget.getInputText then box_under = w.widget end
    end
    S.check(box_under and box_under:isKeyboardVisible() == false, "its keyboard out of the question's way")
end
S.shot("draft_question")
S.tap("Cancel")
S.settle()
S.check(asked == nil and title() == "Look in pictures: Gil Rook" and top():getInputText() == "typed first",
    "Cancel sends nothing and leaves the box as it was")
-- (a device without keys: the keyboard went for the question and is back)
if os.getenv("KOA_SCREEN") then
    S.check(top():isKeyboardVisible() == true, "and its keyboard is back")
end
S.tap("Draft from the book")
S.settle()
S.tap("Allow once")
S.settle()
S.check(asked ~= nil and asked.cfg.system.text:find("how one person from a book looks", 1, true) ~= nil,
    "Allow once: the prompt writer's model is asked")
local material = asked and asked.messages[#asked.messages].content or ""
S.note("the draft's material:", material)
S.check(material:find('<person name="Gil Rook" type="person"', 1, true) ~= nil
    and material:find("<book title=", 1, true) ~= nil, "with the entry and the book")
S.check(asked and asked.cfg.system.text:find("has not finished the book", 1, true) ~= nil,
    "and the rule for a reader who has not finished (spoiler protection is on as shipped)")
S.check(title() == "Look in pictures: Gil Rook" and top():getInputText() == answer,
    "the draft takes the place of what the box held: " .. tostring(top().getInputText and top():getInputText()))
S.check(looks() == nil, "nothing is kept yet")
S.shot("box_draft")
S.tap("Save")
S.settle()
S.check(looks() and looks()["gil rook"].text == answer, "Save keeps the draft")
S.closeAll()

-- a draft that fails puts back what the box held
XrayBrowser:show(data, browser_opts, ui)
S.settle()
entryMenu(gil, "characters")
S.tap(kept_row)
S.settle()
top()._input_widget:setText("my own words")
package.loaded["koassistant.request.gpt_query"].query = function(_messages, _cfg, cb) cb(false, nil, "HTTP 500: down") end
S.tap("Draft from the book")
S.settle()
S.tap("Allow once")
S.settle()
local notice = top()
S.check(notice and type(notice.text) == "string" and notice.text:find("The look could not be written", 1, true) ~= nil,
    "a failure is said: " .. tostring(notice and notice.text))
S.UIManager:close(notice)
S.settle()
S.check(title() == "Look in pictures: Gil Rook" and top():getInputText() == "my own words",
    "and the box still holds what it held")
S.tap("Cancel")
S.settle()
S.closeAll()
package.loaded["koassistant.request.gpt_query"].query = function(messages, cfg, cb)
    asked = { messages = messages, cfg = cfg }
    cb(true, answer)
end

-- ── The gallery: Keep this look… on a picture that shows the person ──
local ImageBrowser = require("koassistant.images.image_browser")
local people = ImageBrowser.lookPeople({ book_file = file, entries = { "Gil Rook", place and place.name or "nowhere" },
    prompt = "A wiry man with a grey beard at an orchard gate." })
S.check(#people == 1 and people[1].name == "Gil Rook", "a picture's people: the persons among its entries")
S.check(#ImageBrowser.lookPeople({ book_file = file, entries = { place and place.name or "nowhere" } }) == 0,
    "a picture of a place alone has nobody whose look to keep")
-- A picture of Gil Rook and a place, saved as a drawn one is (s04's way);
-- then the gallery, a long press on it, and the row in its window
local Blitbuffer = require("ffi/blitbuffer")
local bb = Blitbuffer.new(240, 320, Blitbuffer.TYPE_BB8)
bb:fill(Blitbuffer.Color8(0xCC))
bb:paintRect(60, 80, 120, 160, Blitbuffer.Color8(0x33))
local png = S.RUN .. "/planted.png"
bb:writePNG(png)
local fh = assert(io.open(png, "rb"))
local bytes = fh:read("*a")
fh:close()
local saved = ImageGenerator.saveImage(bytes, "Gil Rook", { file = file, title = "Mock Series 3 - The Orchard" },
    "A wiry man with a grey beard at an orchard gate. The picture contains no text, letters, titles or captions.",
    "Prompt written by scenario from: the passage, the X-Ray entry for Gil Rook.",
    { entries = { "Gil Rook", place and place.name or "nowhere" }, provider = "openai", model = "scenario",
      kinds = { "book_text" }, written = true })
S.check(saved ~= nil, "a picture that shows Gil Rook is in the gallery")
ImageBrowser.show({ book_file = file, book_title = "Mock Series 3 - The Orchard" })
S.settle()
local gallery = top()
-- its own picture among the book's (a whole run's home also holds the one
-- another scenario saved for this book)
local mine
for _idx, item in ipairs(gallery and gallery.items or {}) do
    if item.path == saved then mine = item end
end
S.check(gallery and gallery.on_hold and mine ~= nil, "the gallery shows it")
gallery.on_hold(mine)
S.settle()
local hold_window = top()
local hold_rows = table.concat(S.texts(hold_window), " | ")
S.note("the picture's window:", hold_rows)
S.check(hold_rows:find("Keep this look for Gil Rook… | Delete image…", 1, true) ~= nil,
    "a long press on the picture offers Keep this look for Gil Rook…, above Delete image…")
S.shot("gallery_hold")
asked, answer = nil, "A wiry man with a grey beard."
S.tap("Keep this look for Gil Rook…")
S.settle()
question = tostring(top() and top().title)
S.note("the question:", (question:gsub("\n", " / ")))
S.check(question:find("this picture's prompt and this entry's description", 1, true) ~= nil,
    "a look read from a picture asks for the prompt and the description")
S.tap("Allow once")
S.settle()
material = asked and asked.messages[#asked.messages].content or ""
S.check(material:find("<prompt>A wiry man with a grey beard at an orchard gate.</prompt>", 1, true) ~= nil
    and material:find('<person name="Gil Rook"', 1, true) ~= nil,
    "the request carries the picture's prompt (without its no-text line) and who is meant: " .. material)
S.check(title() == "Look in pictures: Gil Rook" and top():getInputText() == "A wiry man with a grey beard.",
    "the box opens with the look read from the prompt")
S.check(looks()["gil rook"].text ~= "A wiry man with a grey beard.", "the kept look is untouched until Save")
S.shot("box_from_picture")
S.tap("Save")
S.settle()
S.check(looks()["gil rook"].text == "A wiry man with a grey beard.", "Save replaces it")
S.check(top() == hold_window, "and the picture's window is still there under the box")
-- an emptied box saved removes the look
ImageOptions.showLook(S.plugin, { file = file, ui = ui, data = data, item = gil, category_key = "characters" })
S.settle()
top()._input_widget:setText("   ")
S.tap("Save")
S.settle()
S.check(looks() == nil, "an emptied box saved removes the look")
S.closeAll()

S.finish()
