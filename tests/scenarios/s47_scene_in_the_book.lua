-- B965, step 3, on the real widgets: a picture in the reader's own words of a
-- scene that is looked up in the open book first. The picture popup's row
-- Search the text stands beside the X-Ray entries: Off as shipped, On where the
-- reader turned the window's Text button on (never while a Scope pick or Quick
-- turns that off). On, the prompt is written by AI for this picture, and the text says
-- which X-Ray entries go along, unless the reader made the list by hand; words
-- sent as typed take none of it. No setting changes. A model without tools, or
-- a book whose text is on Never: N/A, and a tap says why. No row for the
-- general chat or a book that is not open: nothing there to search.
-- Nothing is sent or drawn: the generator is replaced by a recorder (what a run
-- looks up and asks is the live scenario's and the unit tests').
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.features({ provider = "anthropic", image_gen_provider = "openai", image_gen_style = "ink", spoiler_free_chat = true,
    api_keys = { openai = "sk-scenario-not-a-key", anthropic = "sk-scenario-not-a-key" } })

local ui = S.open("Mock Series 3")
local file = ui.document.file
local ImageGenerator = require("koassistant.images.image_generator")
require("ui/network/manager").runWhenConnected = function(_self, fn) fn() end

local drawn
ImageGenerator.generate = function(text, _config, _settings, book_info, gen_opts)
    drawn = { text = text, book_info = book_info, gen_opts = gen_opts }
end
local function features() return S.plugin.settings:readSetting("features") or {} end
local function texts() return table.concat(S.texts(), " | ") end
local function window(words)
    S.closeAll()
    S.plugin:onKOAssistantBookChat()
    S.settle()
    if words then S.plugin.current_input_dialog:setInputText(words) end
end
local function popup(words)
    window(words)
    S.tap("Generate Image")
end
-- The two buttons of the line, as KOReader drew them: neither in a smaller font
-- than the other rows', neither cut
local function lineLooks(what)
    local seen = {}
    for _idx, b in ipairs(S.buttons()) do
        for _j, start in ipairs({ "Search the text", "X-Ray entries", "Prompt" }) do
            if b.text:find(start, 1, true) == 1 then
                local label = b.button.label_widget
                seen[start] = { size = label and label.face and label.face.orig_size, shrunk = b.button.did_truncation_tweaks == true,
                    y = b.button.dimen and b.button.dimen.y }
            end
        end
    end
    local a, e, p = seen["Search the text"], seen["X-Ray entries"], seen["Prompt"]
    S.note(what .. ":", a and (tostring(a.size) .. (a.shrunk and " shrunk" or "")) or "-", e and (tostring(e.size) .. (e.shrunk and " shrunk" or "")) or "-",
        p and tostring(p.size) or "-")
    S.check(a and e and p and a.y == e.y, what .. ": Search the text and the X-Ray entries on one line")
    S.check(a and e and p and a.size == p.size and e.size == p.size and not a.shrunk and not e.shrunk,
        what .. ": in the size of the other rows, and whole")
end

-- ── As shipped: Off, and the picture is what it was ──
popup("the scene where Gil Rook grafts the first tree")
local all = texts()
S.note("popup, off:", all)
S.check(all:find("What to draw: the scene where Gil Rook grafts", 1, true) == 1
    and all:find("| Search the text: Off ▾ | X-Ray entries: Gil Rook ▾ | Prompt: As you typed it ▾", 1, true) ~= nil,
    "the row is there, Off, and the prompt as typed")
lineLooks("off")
S.check(S.top()._scroll == nil, "it fits the screen")
S.shot("popup_off")
S.tap("Generate")
S.check(drawn and drawn.gen_opts.search == false and drawn.gen_opts.written == false, "Generate: nothing is looked up")

-- ── On, from its list ──
drawn = nil
popup("the scene where Gil Rook grafts the first tree")
S.tap("Search the text: Off ▾")
local rows = S.texts()
S.note("its list:", table.concat(rows, " | "))
S.check(rows[1] == "✓ Off: drawn from your words" and rows[2] == "On: the AI looks it up in the book first, up to your page",
    "two choices, and how far it reads under spoiler protection")
S.shot("list")
S.tap("On: the AI looks it up in the book first, up to your page")
all = texts()
S.note("popup, on:", all)
S.check(all:find("| Search the text: On ▾ | X-Ray entries: Gil Rook ▾ | Prompt: Written by AI ▾", 1, true) ~= nil,
    "On, and the prompt is written by AI")
S.check(features().image_gen_words_writer ~= true and features().enable_book_tools ~= true, "for this picture: no setting is touched")
lineLooks("on")
S.check(S.top()._scroll == nil, "it fits the screen")
S.shot("popup_on")
S.tap("Generate")
S.check(drawn and drawn.gen_opts.search == true and drawn.gen_opts.written == true and drawn.gen_opts.spoiler == true
    and drawn.gen_opts.ui == ui and drawn.book_info.file == file, "Generate hands the search on, up to the reader's page")
S.check(drawn and not drawn.gen_opts.picked_by_hand, "the names the words brought are no list made by hand")
-- a Cancel at the question leads back here
drawn.gen_opts.back()
S.settle()
S.check(S.find("Search the text: On ▾") ~= nil and S.find("Prompt: Written by AI ▾") ~= nil, "back in the popup, it is still On")
-- the words as typed: nothing is looked up for them
S.tap("Prompt: Written by AI ▾")
S.tap("Your words as you typed them, with the style")
S.check(S.find("Search the text: Off ▾") ~= nil and S.find("Prompt: As you typed it ▾") ~= nil, "as typed: Off")
S.tap("Generate")
S.check(drawn.gen_opts.search == false and drawn.gen_opts.written == false, "and nothing is looked up")

-- ── The window's Text button starts it once the reader turned it on; the text says who is there ──
drawn = nil
window("the scene where the first tree is cut down")
S.check(S.find("Text ON") ~= nil, "the window's Text button is on as shipped, which starts no search for a picture (above)")
S.tap("Text ON")
S.tap("Text OFF")
S.tap("Generate Image")
all = texts()
S.note("popup, from the window:", all)
S.check(all:find("| Search the text: On ▾ | X-Ray entries: from the text ▾ | Prompt: Written by AI ▾", 1, true) ~= nil,
    "turned on by hand in the window: On here, and the text says which entries go along")
lineLooks("from the text")
S.shot("popup_from_the_text")
-- a list made by hand stays as it is made
S.tap("X-Ray entries: from the text ▾")
S.shot("picker")
S.note("the picker:", texts():sub(1, 200))
S.tap({ "Jory" })
S.top():onClose()
S.settle()
S.check(S.find("X-Ray entries: Jory ▾") ~= nil, "a name ticked is named")
S.tap("Generate")
S.check(drawn and drawn.gen_opts.search == true and drawn.gen_opts.picked_by_hand == true
    and table.concat(drawn.gen_opts.picked or {}, "|") == "Jory", "and nobody joins a list made by hand")

-- Text ON, but Quick turns it off: so it is off here
drawn = nil
window("the scene where the first tree is cut down")
S.tap("Text ON")
S.tap("Text OFF")
S.tap({ "^Quick" })
S.check(S.find("Text OFF*") ~= nil, "Quick turns the window's Text button off")
S.tap("Generate Image")
S.check(S.find("Search the text: Off ▾") ~= nil, "and the popup starts Off")

-- ── The setting for all books starts it too, spoiler protection off reads the whole book ──
S.closeAll()
S.features({ enable_book_tools = true, spoiler_free_chat = false })
S.plugin:updateConfigFromSettings()
popup("the last scene of the book")
S.check(S.find("Search the text: On ▾") ~= nil, "Text Search on for all books: On")
S.tap("Search the text: On ▾")
S.check(S.find("✓ On: the AI looks it up in the book first") ~= nil, "without spoiler protection no page is named")
S.closeAll()

-- ── N/A: a model that cannot search, a book on Never ──
S.features({ provider = "perplexity", api_keys = { openai = "sk-scenario-not-a-key", perplexity = "pplx-scenario-not-a-key" } })
S.plugin:updateConfigFromSettings()
popup("the last scene of the book")
S.check(S.find("Search the text: N/A") ~= nil and S.find("Prompt: As you typed it ▾") ~= nil, "a model without tools: N/A, and as typed")
lineLooks("n/a")
S.tap("Search the text: N/A")
local said = S.top().text or ""
S.note("why:", said)
S.check(said:find("isn't available for Perplexity", 1, true) ~= nil and said:find("another one can be picked under Prompt", 1, true) ~= nil,
    "a tap says why, and what helps")
S.shot("not_available")
S.closeAll()
S.features({ provider = "anthropic", api_keys = { openai = "sk-scenario-not-a-key", anthropic = "sk-scenario-not-a-key" },
    enable_book_text_extraction = "never" })
S.plugin:updateConfigFromSettings()
popup("the last scene of the book")
S.tap("Search the text: N/A")
S.check((S.top().text or ""):find("set to Never", 1, true) ~= nil, "a book on Never: said")
S.closeAll()
S.features({ enable_book_text_extraction = false })
S.plugin:updateConfigFromSettings()

-- ── Nothing to search: no row ──
S.plugin:onKOAssistantGeneralChat()
S.settle()
S.plugin.current_input_dialog:setInputText("an owl")
S.tap("Generate Image")
S.check(not texts():find("Search the text", 1, true), "the general chat has no such row")
S.closeAll()
local other = S.book("Mock Series 1")
S.fileManager()
S.plugin:showKOAssistantDialogForFile(other, "Mock Series 1", "Someone")
S.settle()
S.plugin.current_input_dialog:setInputText("the orchard in winter")
S.tap("Generate Image")
S.check(not texts():find("Search the text", 1, true) and S.find("What to draw: the orchard in winter") ~= nil,
    "nor has a book that is not open")
S.closeAll()

S.finish()
