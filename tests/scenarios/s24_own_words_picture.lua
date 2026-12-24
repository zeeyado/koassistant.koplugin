-- B965 on the real widgets: Generate Image without a highlight. What is typed
-- in the chat window is what to draw: a tap opens the picture popup with the
-- words on its first row; with nothing typed the box "What to draw" asks
-- first. From the general chat the picture belongs to no book, whatever book
-- is open (no entries, none of its style, nothing of it in the run); from a
-- book's window, open or closed, it is that book's, with the X-Ray entries the
-- words name on the list. The words go as typed unless the reader picks
-- Written by AI, a setting of this kind of picture alone. Words that say how
-- the picture is made ("a photo of ...") win over the Style: its button says
-- so and leads back to it (B1007). What is attached in the window goes with
-- the picture and no further (its own button in the popup, only then; the
-- prompt is written by AI for it), and the window's Spoiler button counts, for
-- a passage's picture too. The gallery's menu starts one too.
-- Nothing is drawn: the generator is replaced by a recorder (the network is
-- blocked anyway).
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.features({ image_gen_provider = "openai", api_keys = { openai = "sk-scenario-not-a-key" }, image_gen_style = "ink" })

local ui = S.open("Mock Series 3")
local file = ui.document.file
local ImageGenerator = require("koassistant.images.image_generator")
local BookSettings = require("koassistant.books.book_settings")
local NetworkMgr = require("ui/network/manager")

local drawn
ImageGenerator.generate = function(text, _config, _settings, book_info, gen_opts)
    drawn = { text = text, book_info = book_info, gen_opts = gen_opts }
end
NetworkMgr.runWhenConnected = function(_self, fn) fn() end

local function features() return S.plugin.settings:readSetting("features") or {} end
local function popupTitle()
    local w = S.top()
    return w and w._frame and w._frame[1] and w._frame[1][1] and w._frame[1][1].title or nil
end
-- the box What to draw is typed in (KOReader's keyboard sits above it)
local function wordsBox()
    local stack = S.UIManager._window_stack
    for i = #stack, 1, -1 do
        if stack[i].widget.title == "What to draw" then return stack[i].widget end
    end
end
local function openGeneral(words)
    S.closeAll()
    S.plugin:onKOAssistantGeneralChat()
    S.settle()
    if words then S.plugin.current_input_dialog:setInputText(words) end
end
local function texts() return table.concat(S.texts(), " | ") end

-- The open book has a style of its own: a picture of nobody's takes none of it
require("koassistant.storage.doc_settings").resolve(file, ui):saveSetting(BookSettings.KEY_IMAGE_STYLE, "woodcut")

-- ── The general chat window, words typed ──
openGeneral("an owl on a lighthouse in a storm")
S.check(S.find("Generate Image") ~= nil, "the general chat window offers Generate Image")
S.shot("general_window")
S.tap("Generate Image")
S.check(popupTitle() == "Generate Image", "a tap opens the picture popup, not a chat")
local all = texts()
S.note("popup:", all)
S.check(all:find("What to draw: an owl on a lighthouse in a storm", 1, true) == 1, "the words typed are its first row")
S.check(not all:find("X-Ray entries", 1, true) and not all:find("Add a note", 1, true), "no entries, no note")
S.check(all:find("Prompt: As you typed it ▾", 1, true) ~= nil, "as typed, by default")
S.check(all:find("Style: Ink drawing ▾", 1, true) ~= nil and not all:find("(book)", 1, true),
    "the reader's own style, not the open book's")
S.check(S.top()._scroll == nil, "it fits the screen")
S.shot("popup_general")
S.tap("Generate")
S.check(drawn and drawn.text == "an owl on a lighthouse in a storm" and drawn.gen_opts.words == true, "Generate draws the words")
S.check(drawn and drawn.book_info == nil and drawn.gen_opts.book_metadata == nil and drawn.gen_opts.background == nil,
    "and nothing of the open book goes along")

-- ── Nothing typed: the box asks ──
drawn = nil
openGeneral()
S.tap("Generate Image")
local box = wordsBox()
S.check(box ~= nil and box.description == nil and type(box.input_hint) == "string"
    and box.input_hint:find("in your own words", 1, true) ~= nil, "with nothing typed the box What to draw opens, its hint in grey")
S.shot("words_box")
S.tap("Cancel", box)
S.check(popupTitle() == nil and drawn == nil, "Cancel: nothing opens, nothing is drawn")
openGeneral()
S.tap("Generate Image")
wordsBox():setInputText("a fox asleep")
S.tap("OK")
S.check(S.find("What to draw: a fox asleep") ~= nil, "the words, then the popup with them")

-- ── Words that say how the picture is made win over the Style (B1007) ──
drawn = nil
openGeneral("a photo of an owl on a lighthouse in a storm")
S.tap("Generate Image")
S.check(S.find("Style: from your words ▾") ~= nil, "a photo asked for: the Style button says the words decide")
S.check(S.top()._scroll == nil, "it fits the screen")
S.shot("popup_from_words")
S.tap("Style: from your words ▾")
local rows = S.texts()
S.note("style, from the words:", table.concat(rows, " | "))
S.check(rows[1] == "✓ From your words: photo" and rows[2] == "Ink drawing" and rows[3] == "Another style…",
    "its list: the words' own, the Style there is, and any other")
S.shot("style_from_words")
S.tap("Ink drawing")
S.check(popupTitle() == "Generate Image" and S.find("Style: Ink drawing ▾") ~= nil, "a tap puts the Style over the words")
S.tap("Generate")
S.check(drawn and drawn.gen_opts.style_over == true and features().image_gen_style == "ink", "for this picture, and no setting changes")
-- the next one asks afresh; Another style… is the usual list
openGeneral("a photo of an owl")
S.tap("Generate Image")
S.tap("Style: from your words ▾")
S.tap("Another style…")
rows = S.texts()
S.note("style list:", table.concat(rows, " | "))
S.check(table.concat(rows, "|"):find("✓ Ink drawing|Pencil sketch|Woodcut|Photographic|Film still|Comic|None, just the words|Custom…", 1, true) ~= nil,
    "the styles, None among them")
S.shot("style_list")
S.top():onClose()
S.settle()
S.check(popupTitle() == "Generate Image" and S.find("Style: from your words ▾") ~= nil, "closed without a pick, the words still decide")
S.tap("Style: from your words ▾")
S.tap("Another style…")
S.tap("None, just the words")
S.check(features().image_gen_style == "none" and S.find("Style: None ▾") ~= nil, "None is a pick like another")
S.tap({ "^What to draw:" })
wordsBox():setInputText("an owl")
S.tap("OK")
S.check(S.find("Style: None ▾") ~= nil, "other words that leave the look open: the Style setting")
S.tap("Generate")
S.check(drawn and drawn.text == "an owl" and drawn.gen_opts.style_over == nil, "nothing of the earlier words' pick is left")
S.features({ image_gen_style = "ink" })
-- the words are read with KOReader's own case folding: a capital in another script
local WordsKind = require("koassistant.images.words_kind")
for _idx, case in ipairs({ { "Фото лисы на снегу", "Фото" }, { "Світлина лиса на снігу", "Світлина" },
        { "ÖLGEMÄLDE eines Fuchses", "ÖLGEMÄLDE" }, { "Лиса на снегу", nil } }) do
    S.check(WordsKind.of(case[1]) == case[2], case[1] .. " → " .. tostring(WordsKind.of(case[1])))
end

-- ── The Prompt choice is this kind of picture's own ──
openGeneral("a fox asleep")
S.tap("Generate Image")
S.tap("Prompt: As you typed it ▾")
rows = S.texts()
S.note("prompt list:", table.concat(rows, " | "))
S.check(rows[1] == "✓ Your words as you typed them, with the style", "as typed leads the list, and is marked")
S.shot("prompt_list")
S.tap({ "^Written by AI: chat model" })
S.check(S.find("Prompt: Written by AI ▾") ~= nil and features().image_gen_words_writer == true
    and features().image_gen_writer ~= false, "Written by AI is kept for the reader's own words")
S.tap("Prompt: Written by AI ▾")
S.tap("Your words as you typed them, with the style")
S.check(features().image_gen_words_writer == false and features().image_gen_writer ~= false,
    "and back, a passage's prompt untouched")
S.closeAll()

-- ── A book's window: that book's picture ──
drawn = nil
S.plugin:onKOAssistantBookChat()
S.settle()
S.plugin.current_input_dialog:setInputText("Gil Rook and Jory at the gate at dusk")
S.check(S.find("Generate Image") ~= nil, "a book's chat window offers it")
S.shot("book_window")
S.tap("Generate Image")
all = texts()
S.note("popup, book:", all)
S.check(all:find("X-Ray entries: Gil Rook, Jory ▾", 1, true) ~= nil, "the entries the words name are on the list")
S.check(all:find("Style: Woodcut (book) ▾", 1, true) ~= nil, "in the book's own style")
S.check(S.top()._scroll == nil, "it fits the screen")
S.shot("popup_book")
-- other words: the row opens the box on them, and the list follows
S.tap({ "^What to draw:" })
box = wordsBox()
S.check(box and box:getInputText() == "Gil Rook and Jory at the gate at dusk", "a tap on the words opens them to change")
box:setInputText("Jory alone at the gate")
S.tap("OK")
S.check(S.find("What to draw: Jory alone at the gate") ~= nil and S.find("X-Ray entries: Jory ▾") ~= nil,
    "the changed words, and the entry they no longer name is gone")
S.tap("Generate")
S.check(drawn and drawn.text == "Jory alone at the gate" and drawn.book_info and drawn.book_info.file == file
    and table.concat(drawn.gen_opts.picked or {}, "|") == "Jory", "Generate draws them for this book")
S.check(drawn and drawn.gen_opts.book_metadata and drawn.gen_opts.book_metadata.title ~= nil, "with its title for the prompt")
S.check(S.plugin._last_input == "Jory alone at the gate", "and they are there again under Restore last input")

-- ── What is attached in the window, and its Spoiler button ──
local Attachments = require("koassistant.request.attachments")
local function attachNote(words)
    S.tap("Note…")
    for i = #S.UIManager._window_stack, 1, -1 do
        local w = S.UIManager._window_stack[i].widget
        if w.title == "Attach a note" then w:setInputText(words) S.tap("Attach", w) return end
    end
    error("no box for a note")
end
S.closeAll()
drawn = nil
S.features({ image_gen_words_writer = false, spoiler_free_chat = true })
S.plugin:onKOAssistantBookChat()
S.settle()
S.plugin.current_input_dialog:setInputText("Jory at the gate")
S.tap({ "^Attach" })
S.note("attach menu, chat:", texts())
attachNote("Jory wears a green cloak")
S.check(Attachments.count() == 1 and S.find("Attach (1)") ~= nil, "a note is attached in the window")
S.shot("window_attached")
S.tap("Generate Image")
all = texts()
S.note("popup, attached:", all)
S.check(all:find("What to draw: Jory at the gate | Search the text: Off ▾ | X-Ray entries: Jory ▾ | Attached: Jory wears a green cloak ▾ | Prompt: Written by AI ▾", 1, true) == 1,
    "the popup has it on a row of its own, and says the prompt is written by AI")
S.check(features().image_gen_words_writer == false, "the setting is not touched")
S.check(Attachments.count() == 0, "nothing is left attached for the next chat")
S.check(S.top()._scroll == nil, "it fits the screen")
S.shot("popup_attached")
-- the window's own menu, on this picture's list
S.tap({ "^Attached:" })
rows = texts()
S.note("attach menu, picture:", rows)
S.check(rows:find("Attached (1): manage… | Notebook (this book) | Select from Page… | Artifact… | Chat… | Text file… | Cancel", 1, true) == 1,
    "its menu: no Note… there, the popup has the words")
S.shot("popup_attach_menu")
S.tap("Cancel")
S.check(popupTitle() == "Generate Image", "closed, the popup is there")
-- a chat from the history too, picked from its browser over the popup
S.tap({ "^Attached:" })
S.tap("Attached (1): manage…")
S.check(S.find("Remove: Jory wears a green cloak") ~= nil, "what is attached can be taken off")
S.shot("popup_attach_manage")
S.tap("Close")
-- as typed after all: this picture alone
S.tap("Prompt: Written by AI ▾")
S.tap("Your words as you typed them, with the style")
S.check(S.find("Attached, not used: Jory wears a green cloak ▾") ~= nil and S.find("Prompt: As you typed it ▾") ~= nil,
    "as typed: the row says it is not used")
S.shot("popup_attached_not_used")
S.tap("Generate")
S.check(drawn and drawn.gen_opts.attached == nil and drawn.gen_opts.written == false, "and it is not")
-- Cancel at the question that comes with Generate leads back here, with all of it
drawn.gen_opts.back()
S.settle()
S.check(popupTitle() == "Generate Image" and S.find("What to draw: Jory at the gate") ~= nil
    and S.find("Attached, not used: Jory wears a green cloak ▾") ~= nil, "the popup again, as it was left")
S.tap("Prompt: As you typed it ▾")
S.tap({ "^Written by AI: chat model" })
S.check(S.find("Attached: Jory wears a green cloak ▾") ~= nil and features().image_gen_words_writer == false,
    "Written by AI again: used, and still no setting")
S.tap("Generate")
S.check(drawn and #(drawn.gen_opts.attached or {}) == 1 and drawn.gen_opts.attached[1].text == "Jory wears a green cloak"
    and drawn.gen_opts.written == true and drawn.gen_opts.spoiler == true, "Generate takes it along, under the book's spoiler protection")
-- the last one taken off: the way to add one stays, and the setting decides again
drawn.gen_opts.back()
S.settle()
S.tap({ "^Attached:" })
S.tap("Attached (1): manage…")
S.tap("Remove: Jory wears a green cloak")
S.check(S.find("Attach…") ~= nil and S.find("Prompt: As you typed it ▾") ~= nil, "taken off: Attach…, and as typed")
S.closeAll()

-- A passage's picture from the window its highlight opens: the Spoiler button
-- there counts for it, and what is attached goes along (the writer is on for a
-- passage as shipped). The words are the page's own, held and dragged.
local function passageWindow()
    S.closeAll()
    local doc, hl = ui.document, ui.highlight
    local from = doc:getNextVisibleWordStart(doc:getXPointer())
    local to = from
    for _i = 1, 6 do to = doc:getNextVisibleWordEnd(to) or to end
    local boxes = doc:getScreenBoxesFromPositions(from, to, true)
    local first, last = boxes[1], boxes[#boxes]
    local page = ui.view.state.page
    hl.hold_pos = { x = first.x + 1, y = first.y + math.floor(first.h / 2), page = page }
    hl.holdpan_pos = { x = last.x + last.w - 1, y = last.y + math.floor(last.h / 2), page = page }
    hl.selected_text = doc:getTextFromPositions(hl.hold_pos, hl.holdpan_pos)
    local words = hl.selected_text.text
    hl:onShowHighlightMenu()
    S.settle()
    S.tap({ "^Chat/Action" })
    return words
end
for _idx, on in ipairs({ true, false }) do
    drawn = nil
    local words = passageWindow()
    S.check(S.find("Spoiler Protection ON") ~= nil, "a passage's window, protected as the book is")
    if not on then S.tap("Spoiler Protection ON") end
    S.tap({ "^Attach" })
    attachNote("The keeper is an old woman")
    if on then S.shot("passage_window_attached") end
    S.tap("Show More Actions…")
    S.tap("Generate Image")
    S.check(S.find("Attached: The keeper is an old woman ▾") ~= nil and S.find("Prompt: Written by AI ▾") ~= nil,
        "its popup has the row too")
    S.check(S.top()._scroll == nil, "and fits the screen")
    if on then S.shot("passage_popup_attached") end
    S.tap("Generate")
    S.check(drawn and drawn.text == words and #(drawn.gen_opts.attached or {}) == 1 and drawn.gen_opts.spoiler == on,
        "the picture is made with it, spoiler protection " .. (on and "on" or "off, as the window's button says"))
end
S.check(Attachments.count() == 0 and features().spoiler_free_chat == true, "nothing stays behind: no attachment, no setting")
S.closeAll()

-- ── The gallery starts one ──
local Blitbuffer = require("ffi/blitbuffer")
local bb = Blitbuffer.new(240, 320, Blitbuffer.TYPE_BB8)
bb:fill(Blitbuffer.Color8(0xCC))
local png = S.RUN .. "/planted_words.png"
bb:writePNG(png)
local f = assert(io.open(png, "rb"))
local bytes = f:read("*a")
f:close()
ImageGenerator.saveImage(bytes, "an owl", nil, "an owl", nil, { provider = "openai", model = "scenario" })
ImageGenerator.saveImage(bytes, "Jory", { file = file, title = "Mock Series 3 - The Orchard" }, "Jory.", nil,
    { entries = { "Jory" }, provider = "openai", model = "scenario" })
local ImageBrowser = require("koassistant.images.image_browser")
for _idx, case in ipairs({
    { what = "All images", open = function() ImageBrowser.show() S.tap("All images") end },
    { what = "a book's pictures", open = function() ImageBrowser.show({ book_file = file }) end, book = true },
}) do
    S.closeAll()
    drawn = nil
    case.open()
    S.settle()
    local grid = S.top()
    grid.on_menu()
    S.settle()
    S.note(case.what .. ", menu:", texts())
    S.check(S.texts()[1] == "New picture…", case.what .. ": the menu starts with New picture…")
    if case.book then S.shot("gallery_menu") end
    S.tap("New picture…")
    box = wordsBox()
    S.check(box ~= nil, "it asks what to draw")
    box:setInputText("Jory in the snow")
    S.tap("OK")
    S.tap("Generate")
    S.check(drawn and drawn.text == "Jory in the snow" and (drawn.book_info and drawn.book_info.file or nil) == (case.book and file or nil),
        case.book and "and the picture is that book's" or "and the picture is nobody's, whatever book is open")
    S.check(drawn and type(drawn.gen_opts.on_viewer_close) == "function", "the gallery shows it first when its window closes")
end
-- one X-Ray entry's pictures have Illustrate… for that
S.closeAll()
local data = require("koassistant.xray.xray_parser").parse(
    require("koassistant.artifacts.action_cache").getXrayCache(file).result)
local jory, category = ImageGenerator.entryNamed(data, "Jory")
local names, others, main = ImageGenerator.entryNames(data, jory, category)
ImageBrowser.show({ entry = { book_file = file, names = names, others = others, main = main, title = "Jory" } })
S.settle()
S.top().on_menu()
S.settle()
S.check(S.find("New picture…") == nil, "an entry's pictures have no such row")
S.closeAll()

-- ── A closed book, from the file browser ──
local other = S.book("Mock Series 1")
S.fileManager()
drawn = nil
S.plugin:showKOAssistantDialogForFile(other, "Mock Series 1", "Someone")
S.settle()
S.plugin.current_input_dialog:setInputText("the orchard in winter")
S.check(S.find("Generate Image") ~= nil, "a closed book's chat window offers it")
S.tap("Generate Image")
S.tap("Generate")
S.check(drawn and drawn.book_info and drawn.book_info.file == other, "and the picture is that book's")

-- ── No key anywhere: the button is there, and a tap asks who draws and takes a key (B1045) ──
S.closeAll()
S.features({ image_gen_provider = "auto", provider = "anthropic", api_keys = {}, api_key_selected = {} })
S.plugin:onKOAssistantGeneralChat()
S.settle()
S.plugin.current_input_dialog:setInputText("a lighthouse in the fog")
S.check(S.find("Generate Image") ~= nil, "without any key the general chat window still has it")
S.tap("Generate Image")
S.settle()
do
    local rows = S.texts()
    S.check(table.concat(rows, " | "):find("OpenAI (no key) | xAI (Grok) (no key) | Gemini (no key) | "
        .. "OpenRouter (no key) | Replicate (no key) | Another provider… | Cancel", 1, true) ~= nil,
        "the question lists the image providers, each to add its key: " .. table.concat(rows, " | "))
end
S.shot("no_key_question")
S.tap("Gemini (no key)")
S.settle()
S.check(tostring(S.top().title):find("Gemini", 1, true) ~= nil and S.find("Save") ~= nil, "a row opens its key's box")
S.shot("no_key_box")
S.tap("Cancel")
S.settle()
S.check(S.find("Gemini (no key)") ~= nil, "the box left without a key: the question again")
S.tap("Gemini (no key)")
S.settle()
S.top():setInputText("gm-scenario-not-a-key")
S.tap("Save")
S.settle()
do
    local rows = table.concat(S.texts(), " | ")
    S.check(rows:find("a lighthouse in the fog", 1, true) ~= nil and rows:find("Provider: Gemini", 1, true) ~= nil,
        "a key saved: the picture's popup, with the words typed and the new provider: " .. rows)
end
S.shot("no_key_popup")
S.check(S.plugin.settings:readSetting("features").image_gen_provider == "gemini", "the answer saved as Provider")
S.closeAll()

S.finish()
