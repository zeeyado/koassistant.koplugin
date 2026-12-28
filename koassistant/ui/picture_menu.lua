--[[--
What follows a pick on the page (B085; Select from Page Image, page_picker.lua): the
words a picture goes by, which picture goes out (`sent`), the menu under it, the
run it starts, the question before a picture goes to a model that reads none, and
a chat's pictures shown again.

A run about a picture is an ordinary run of a highlight action. The action gets
a short text in place of the passage ("Image: part of page 12": what the
answer's window, the chat's title and an export show), and the picture rides
that run's own configuration, `features._picture` (Pictures.passage reads it).
The message builder puts the picture where the words would stand, and the
dispatch asks what it asks for any run.

What was picked is a passage of the book too: an answer about it is kept as a note on
it, and "Highlight" makes a highlight of it (B1101). A picture has no words, so its
highlight is called what was picked ("Word on page 14") until they are read for it
(`readFor`). "Copy" puts the words on the clipboard, read the same way (B1150), and
Generate Image draws what they tell (B1102: `wordsOf`). What is no words, a figure or a
whole page, can itself be changed by an image model (`change`).

@module koassistant.ui.picture_menu
]]

local UIManager = require("ui/uimanager")
local ModelConstraints = require("koassistant.request.model_constraints")
local Pictures = require("koassistant.request.pictures")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local PictureMenu = {}

--------------------------------------------------------------------------------
-- The words
--------------------------------------------------------------------------------

-- What a part of a page is called that is one thing: its name above the menu, and as
-- a label. nil for a frame around anything else.
local function named(record)
    local page = record.page
    if record.goes_on then
        if Pictures.isFewWords(record) then
            return T(_("Words on pages %1"), page), T(_("Image: some words on pages %1"), page)
        end
        return T(_("Passage on pages %1"), page), T(_("Image: a passage on pages %1"), page)
    end
    local unit = page and (record.unit or Pictures.isFewWords(record) and "words")
    if unit == "word" then
        return T(_("Word on page %1"), page), T(_("Image: a word on page %1"), page)
    elseif unit == "words" then
        return T(_("Words on page %1"), page), T(_("Image: some words on page %1"), page)
    elseif unit == "line" then
        return T(_("Line on page %1"), page), T(_("Image: a line on page %1"), page)
    elseif unit == "paragraph" then
        return T(_("Paragraph on page %1"), page), T(_("Image: a paragraph on page %1"), page)
    elseif unit == "formula" then
        return T(_("Formula on page %1"), page), T(_("Image: a formula on page %1"), page)
    elseif unit == "figure" then
        return T(_("Figure on page %1"), page), T(_("Image: a figure on page %1"), page)
    elseif page and record.words then
        return T(_("Passage on page %1"), page), T(_("Image: a passage on page %1"), page)
    end
    return nil
end

--- What a picture is called above its menu.
--- @param record table  pictures.lua's (kind = "area"|"page"|"item", page = the
---   page's number as the reader knows it, or nil)
function PictureMenu.name(record)
    local page = record.page
    local name = named(record)
    if name then
        return name
    elseif record.kind == "item" then
        return page and T(_("Image on page %1"), page) or _("An image")
    elseif record.kind == "page" then
        return page and T(_("Page %1"), page) or _("A page")
    end
    return page and T(_("Part of page %1"), page) or _("Part of a page")
end

--- What stands where a selection's words stand: a run's passage, the answer
--- window's first line, the chat's title, an attachment's row.
function PictureMenu.label(record)
    local page = record.page
    local _name, label = named(record)
    if label then
        return label
    elseif record.kind == "item" then
        return page and T(_("Image on page %1"), page) or _("Image from the book")
    elseif record.kind == "page" then
        return page and T(_("Image: page %1"), page) or _("Image: a page")
    end
    return page and T(_("Image: part of page %1"), page) or _("Image: part of a page")
end

--- The line of the question before something is sent that names the pictures.
function PictureMenu.amount(records)
    if #records > 1 then return T(_("%1 images of the book"), #records) end
    local record = records[1]
    local page = record.page
    if record.lines then
        return page and T(_("an image of what you picked on page %1, with the lines around it"), page)
            or _("an image of what you picked, with the lines around it")
    elseif record.goes_on then
        return T(_("an image of what you picked on pages %1"), page)
    elseif named(record) then
        return T(_("an image of what you picked on page %1"), page)
    elseif record.kind == "item" then
        return page and T(_("the image you picked on page %1"), page) or _("the image you picked")
    elseif record.kind == "page" then
        return page and T(_("an image of page %1"), page) or _("an image of the page")
    end
    return page and T(_("an image of the part of page %1 you framed"), page)
        or _("an image of the part of the page you framed")
end

--- What a reader may not think of: a picture of a page holds everything on it.
--- nil for a picture of the book itself, and for a word, lines or a formula.
function PictureMenu.shows(records)
    local part = false
    for _idx, record in ipairs(records) do
        if record.kind == "page" then
            return _("The image shows everything on the page: its words, its drawings, and what is written on it.")
        elseif record.kind ~= "item" and not record.words and record.unit ~= "formula" then
            part = true
        end
    end
    return part
        and _("The image shows everything in that part of the page: its words, its drawings, and what is written on it.")
        or nil
end

--------------------------------------------------------------------------------
-- A model that reads no pictures
--------------------------------------------------------------------------------

local function reads(provider, model)
    return ModelConstraints.readsPictures(provider, model) ~= false
end

--- Before a picture goes to a model that reads none: the reader is told, with
--- the models that do one tap away. What the plugin knows of a model can be
--- behind its provider, so the picture can be sent anyway; that is kept for
--- this exact model until its provider refuses one.
--- @param spec table { provider, model = where the picture would go,
---   pick = function(provider, model), anyway = function(), on_cancel = function()|nil,
---   keep = function(provider, model)|nil (it is about something picked from a page:
---   the model for all of those from now on) }
--- @return boolean true when the question is up (one of them follows)
function PictureMenu.askModel(plugin, spec)
    if not plugin or reads(spec.provider, spec.model) then return false end
    local dialog
    local function done(fn, ...)
        UIManager:close(dialog)
        if fn then fn(...) end
    end
    local function row(text, pick)
        return { { text = text, callback = function()
            -- (the question stays under the list: a tap outside comes back to it)
            require("koassistant.ui.model_switch").show(plugin, nil, {
                title = _("Models that read images"),
                current = false,
                start = { provider = spec.provider, model = spec.model },
                only = reads,
                pick = function(provider, model) done(pick, provider, model) end,
            })
        end } }
    end
    local buttons = {
        row(spec.keep and _("Choose another model this time…") or _("Choose another model…"), spec.pick),
        { { text = _("Send it anyway"), callback = function()
            require("koassistant.request.model_overrides").recordLearned(
                spec.provider, spec.model, { pictures = true })
            done(spec.anyway)
        end },
          { text = _("Cancel"), id = "close", callback = function() done(spec.on_cancel) end } },
    }
    if spec.keep then table.insert(buttons, 1, row(_("Choose a model for Select from Page Image…"), spec.keep)) end
    dialog = require("ui/widget/buttondialog"):new{
        title = T(_("%1 does not read images."), spec.model),
        title_align = "center",
        buttons = buttons,
        tap_close_callback = spec.on_cancel,
    }
    UIManager:show(dialog)
    return true
end

--------------------------------------------------------------------------------
-- Which picture goes out
--------------------------------------------------------------------------------

-- The most lines that go along on one side of what was picked, those that do for a
-- sentence, and how many characters a line holds, about
local MOST, SENTENCE, LINE = 8, 2, 50

-- How many lines above and below a word (a line, a passage) go with it: what the run
-- would get of the text around a selection, by the same settings, counted in lines. A
-- word, or a few, needs them to be read right: there they go for an action too that
-- takes no text around a selection (Translate, as shipped), while Surrounding Context
-- is on.
-- @param few boolean  what was picked is a word or a few
-- @return number|nil above  nil: none at all
-- @return number|nil below  nil: nothing that stands after it
local function linesFor(action, features, path, ui, few)
    local BookSettings = require("koassistant.books.book_settings")
    local Actions = require("koassistant.prompts.actions")
    local ds = path and require("koassistant.storage.doc_settings").resolve(path, ui) or nil
    local mode, characters
    if Actions.takesWordContext(action) then
        -- (a dictionary's: the setting of its own, or its window's Ctx button)
        mode = features._dictionary_context_explicit and features.dictionary_context_mode
            or BookSettings.resolveDictionaryContext(ds, features)
        characters = features.dictionary_context_chars
    else
        local around = features._highlight_context_active or not action and features._session_highlight_context
            or BookSettings.resolveHighlightContext(ds, features)
        mode = Actions.effectiveSurroundingContextMode(action, features, around)
        characters = action and action.context_chars or features._session_ctx_chars or features.highlight_context_chars
        if not mode and few and around and around ~= "none" then mode = "sentence" end
    end
    if not mode or mode == "none" then return nil end
    local lines = SENTENCE
    if mode == "paragraph" then
        lines = MOST
    elseif mode == "characters" then
        lines = math.max(1, math.min(MOST, math.ceil((tonumber(characters) or 100) / LINE)))
    end
    local protected = features._spoiler_free_active
    if protected == nil then protected = BookSettings.resolveSpoilerFree(ds, features) end
    local limit = require("koassistant.ui.dialogs").contextAfterLimit(features, protected and true or false)
    if limit == "none" then return lines, nil end
    return lines, limit == "sentence" and 1 or lines
end

--- The picture that goes out for what was picked: itself, or, where the run would get
--- the text around a selection too, the lines it stands in with a box around it. ONE
--- picture either way: a word is read right far more often in its lines than cut out
--- of them, and two pictures cost twice (docs/vision_plan.md 16.5). It is made once
--- for the pick and kept with it.
--- @param entry table  features._picture (Pictures.passage)
--- @param action table|nil  nil = a message the reader typed
--- @param features table  the run's
--- @return table record
function PictureMenu.sent(entry, action, features, ui)
    if not entry.around then return entry.record end
    local above, below = linesFor(action, features, entry.path, ui, Pictures.isFewWords(entry.record))
    if not above then return entry.record end
    local key = above .. "/" .. tostring(below)
    entry.lines = entry.lines or {}
    if not Pictures.has(entry.lines[key]) then
        entry.lines[key] = entry.around(above, below) or entry.record
    end
    return entry.lines[key]
end

-- The picture that is the passage and the attached ones, as one list; `path` =
-- the book they are of (all of them the book on the screen)
local function collect(entry, attached, action, features, ui)
    local passage = entry and PictureMenu.sent(entry, action, features, ui)
    local records = { passage }
    local path = entry and entry.path
    if attached then
        local Attachments = require("koassistant.request.attachments")
        for _idx, e in ipairs(Attachments.getList() or {}) do
            if e.type == "picture" then
                records[#records + 1] = e.record
                path = path or e.path
            end
        end
    end
    if #records == 0 then return nil end
    return { entry = entry, passage = passage, records = records, path = path }
end

--- The pictures of a run: its passage, when a picture was picked for it, and
--- the attached ones, when the action takes attachments.
--- @param text string|nil  what the run was handed as its passage
--- @param features table  the run's
--- @return table|nil { entry = features._picture|nil, passage = the record that goes
---   out for it (`sent`)|nil, records = all of them, path = the book they are of },
---   nil without any
function PictureMenu.ofRun(action, text, features, ui)
    return collect(Pictures.passage(features, text), features._attachments_active
        and not require("koassistant.request.attachments").skippedBy(action), action, features, ui)
end

--- The pictures of a message the reader typed: the one the input window is
--- about, and the attached ones.
--- @param text string|nil  the window's passage (nil: a reply)
--- @return table|nil  as ofRun's
function PictureMenu.ofMessage(text, features, ui)
    return collect(Pictures.passage(features, text), true, nil, features, ui)
end

--- Where a run or a typed message goes (Dialogs.runTarget): the provider, and
--- the model by the name the request carries.
--- @param action table|nil  nil = a typed message
--- @param variant table|nil  the run option it goes out with
--- @param from_window table|nil  the window that starts it, where its picks are
---   not on the configuration yet
function PictureMenu.target(action, config, variant, ui, from_window)
    local to = require("koassistant.ui.dialogs").runTarget(action, config,
        { run_variant = variant or false, from_window = from_window, ui = ui })
    local model = ModelConstraints.dispatchModel({ provider = to.provider, model = to.model, features = config.features })
    return to.provider, require("koassistant.request.model_lists").retiredReplacement(to.provider, model) or model
end

--- The run option a run with pictures goes out with: the reader's own, and in
--- it the model they picked because the run's own reads none (askForRun). That
--- pick stays with a picture that is the passage (Try again, a run from the
--- answer's window); for attached ones it lasts for the one dispatch.
function PictureMenu.variant(features, pictures, variant)
    local picked = pictures.entry and pictures.entry.target or features._picture_model
    if not (picked and picked.provider) or (variant and variant.provider) then return variant end
    local out = {}
    for k, v in pairs(variant or {}) do out[k] = v end
    out.provider, out.model = picked.provider, picked.model
    return out
end

-- That question's answer for all picks from now on: the model is kept, and this run
-- goes to it as it goes to one picked for it alone
local function keeping(plugin, pick)
    return function(provider, model)
        require("koassistant.ui.model_switch").keepForPictures(plugin, { provider = provider, model = model })
        pick(provider, model)
    end
end

--- The model question of a run, before anything is asked about what it sends.
--- @param opts table { variant = the run option it goes out with, from_window =
---   the window that starts it (PictureMenu.target), ui, on_cancel }
--- @param go function  runs after an answer (the caller comes through here again)
--- @return boolean true when the question is up
function PictureMenu.askForRun(plugin, action, config, pictures, opts, go)
    local features = config.features
    if features._picture_model and features._picture_model.anyway then return false end
    local provider, model = PictureMenu.target(action, config, opts.variant, opts.ui, opts.from_window)
    local function pick(new_provider, new_model)
        local picked = { provider = new_provider, model = new_model }
        if pictures.entry then pictures.entry.target = picked else features._picture_model = picked end
        go()
    end
    return PictureMenu.askModel(plugin, {
        provider = provider, model = model, on_cancel = opts.on_cancel, pick = pick,
        keep = pictures.entry and keeping(plugin, pick) or nil,
        anyway = function()
            features._picture_model = { anyway = true }
            go()
        end,
    })
end

--- The model question of a message typed in the input window. A model picked
--- here is the chat's own from then on, or takes the place of the one picked
--- for this Send.
--- @param variant table|nil  Send's run option
--- @param go function(variant)  sends again
--- @return boolean true when the question is up (a Cancel leaves the window as it is)
function PictureMenu.askForSend(plugin, config, variant, go)
    local provider, model = PictureMenu.target(nil, config, variant)
    local function pick(new_provider, new_model)
        if variant and variant.provider then
            local out = {}
            for k, v in pairs(variant) do out[k] = v end
            out.provider, out.model = new_provider, new_model
            variant = out
        else
            config.features._session_model = { provider = new_provider, model = new_model }
        end
        go(variant)
    end
    return PictureMenu.askModel(plugin, {
        provider = provider, model = model, pick = pick,
        keep = config.features._picture and keeping(plugin, pick) or nil,
        anyway = function() go(variant) end,
    })
end

-- The pictures a chat holds: those of a message that has no answer yet (a
-- reply that failed keeps its attachments), and whether one before it stays
-- behind in the next request: "unread" (the model reads none), "gone" (it was
-- sent in an earlier session and nothing brings it back: chat_pictures.lua),
-- nil.
local function chatPictures(messages, provider, model)
    local last_answer, read_here = 0, reads(provider, model)
    for i, msg in ipairs(messages) do
        if msg.role == "assistant" then last_answer = i end
    end
    local waiting, behind = false, nil
    for i, msg in ipairs(messages) do
        for _idx, record in ipairs(type(msg.pictures) == "table" and msg.pictures or {}) do
            if i > last_answer and Pictures.has(record) then
                waiting = true
            elseif not read_here then
                behind = "unread"
            elseif not Pictures.has(record) then
                behind = "gone"
            end
        end
    end
    return waiting, behind
end

--- Before a reply goes out: whether its model reads the pictures that go with
--- it, and whether they may go. (What the chat was given before is
--- DataAccess.beforeReply's question, asked first.) The chat's pictures of an
--- earlier session are brought back here, for a model that reads them; one that
--- does not go out again is said once per chat and model.
--- @param spec table  history (the chat's MessageHistory), features (the
---   chat's own), provider, model (where the reply goes), path (the chat's
---   book), ui, on_cancel, pick = function(provider, model) (this chat's own
---   model from now on), again = function() (the reply from its start: after a
---   pick, or Send it anyway)
--- @param go function  sends the reply
--- @return boolean true when something is up
function PictureMenu.beforeReply(plugin, spec, go)
    local history = spec.history
    local staged = PictureMenu.ofMessage(nil, spec.features)
    if reads(spec.provider, spec.model) then
        local ChatPictures = require("koassistant.chat.chat_pictures")
        ChatPictures.bring(ChatPictures.ofChat(history:getMessages()), spec.path, spec.ui)
    end
    local waiting, behind = chatPictures(history:getMessages(), spec.provider, spec.model)
    if (staged or waiting) and PictureMenu.askModel(plugin, {
            provider = spec.provider, model = spec.model, on_cancel = spec.on_cancel, anyway = spec.again,
            pick = function(provider, model)
                spec.pick(provider, model)
                spec.again()
            end }) then
        return true
    end
    if behind and history._picture_said ~= tostring(spec.model) then
        history._picture_said = tostring(spec.model)
        UIManager:show(require("ui/widget/infomessage"):new{
            text = behind == "gone"
                and _("The image from earlier in this chat is no longer there, so it is not sent again. The AI still has its own answers about it.")
                or T(_("%1 does not read images: the one from earlier in this chat is not sent to it."), spec.model),
            timeout = 5,
        })
    end
    if not staged then return false end
    return require("koassistant.ui.data_access").askForMessage(plugin, {
        features = spec.features, provider = spec.provider, path = spec.path, ui = spec.ui,
        kinds = {}, amounts = {}, action_name = _("Reply"),
        on_cancel = spec.on_cancel, on_refused = spec.on_cancel,
    }, staged, go)
end

--- The pictures of a chat on the whole screen, in KOReader's picture viewer.
--- @param records table  the ones to show, in order (ChatPictures.ofChat's)
--- @param path string|nil  the chat's book
--- @param ui table|nil  the reader, when a book is open
function PictureMenu.view(records, path, ui)
    require("koassistant.chat.chat_pictures").bring(records, path, ui)
    local RenderImage = require("ui/renderimage")
    local images, shown = { image_disposable = true }, nil
    for _idx, record in ipairs(records) do
        local data = Pictures.get(record)
        if data then
            shown = shown or record
            images[#images + 1] = function() return RenderImage:renderImageData(data, #data) end
        end
    end
    if not shown then
        UIManager:show(require("ui/widget/infomessage"):new{
            text = _("This image can't be shown any more: the book's file is no longer the same."),
        })
        return
    end
    UIManager:show(require("ui/widget/imageviewer"):new{
        image = #images > 1 and images or images[1](),
        with_title_bar = true,
        title_text = #images > 1 and _("Images in this chat") or PictureMenu.name(shown),
    })
end

--------------------------------------------------------------------------------
-- The run
--------------------------------------------------------------------------------

-- The book on the screen: the one every picture is of
local function openBook(ui)
    return ui and ui.document and ui.document.file or nil
end

-- What was picked as a passage for a highlight, or nil where there can be none: with its
-- text (a book whose text flows has it), or its name in place of one, `unread` while that
-- stands for words
local function passageOf(pick)
    local passage = pick.passage
    if passage and not passage.text then
        passage.text = PictureMenu.name(pick.record)
        passage.unread = passage.pos0.picked == "words" or pick.record.unit == "formula" or nil
    end
    return passage
end

-- A run's own configuration: the reader's settings as they are now, nothing of
-- the window or the selection before it, and the picture in place of a passage
local function runConfig(plugin, pick)
    local config = require("koassistant.ui.chatgptviewer").selectionRunConfig(plugin)
    local features = config.features
    features._picture = { label = PictureMenu.label(pick.record), record = pick.record, page = pick.page,
        place = pick.place, around = pick.around, passage = pick.passage, path = openBook(plugin.ui) }
    features.selection_data = passageOf(pick)
    -- (no chat's chips: this run starts a chat of its own)
    features._session_model, features._session_reasoning, features._session_quick_answer = nil, nil, nil
    features.compact_view, features.dictionary_view, features.minimal_buttons = nil, nil, nil
    return config, features._picture.label
end

--- Run an action on the picture, as the highlight menu runs it on a selection.
--- @param pick table  PageCapture.take's
--- @param variant table|nil  a run option (the long-press menu's)
function PictureMenu.run(plugin, action, pick, variant)
    require("ui/network/manager"):runWhenConnected(function()
        local config, label = runConfig(plugin, pick)
        local kept = Pictures.modelFor(config.features, action)
        if plugin:_checkRequirements(action, nil, variant and variant.provider or kept and kept.provider) then return end
        require("koassistant.ui.dialogs").executeDirectAction(plugin.ui, action, label, config, plugin,
            variant and { run_variant = variant } or nil)
    end)
end

--- Run an action on the image of a whole page, with nothing to pick (Translate Page).
--- @param page number|nil  nil = the one in view that shows the most
function PictureMenu.runOnPage(plugin, action, page, variant)
    if PictureMenu.refused(plugin) then return end
    local view = require("koassistant.ui.page_capture").open(plugin.ui, page)
    local pick = view and require("koassistant.ui.page_picker").picture(view,
        { frame = require("koassistant.ui.page_frame").whole() })
    if not pick then return end
    pick.bb:free()
    pick.bb = nil
    PictureMenu.run(plugin, action, pick, variant)
end

--- Chat/Action: the input window on the picture, as on a selection.
function PictureMenu.chat(plugin, pick)
    require("ui/network/manager"):runWhenConnected(function()
        local config, label = runConfig(plugin, pick)
        require("koassistant.ui.dialogs").showChatGPTDialog(plugin.ui, label, config, nil, plugin)
    end)
end

-- Where in its file a picture stands, nil for one the file cannot draw again
local function placeInFile(record)
    local at, place = record.at, {}
    -- (a passage over the end of a page has a second place)
    while at do
        for _idx, key in ipairs({ "page", "x0", "y0", "x1", "y1" }) do place[#place + 1] = at[key] end
        at = at.more
    end
    return place[1] and table.concat(place, "|") or nil
end

-- What was read last, where it stands and by whom: Copy and then Highlight on the same
-- words is one request (another model, picked because a letter was wrong, reads anew)
local last_read = {}
local function readBy(record, provider, model)
    local place, book = placeInFile(record), Pictures.bookOf(record)
    return place and book and table.concat({ book, tostring(provider), tostring(model), place }, "|") or nil
end

-- What was picked as text, for what cannot see: one small request reads it, Read as
-- Text's own (a word in its lines). What was read last is not asked for again.
-- @param spec table { text = what the reader tapped (the question names it), waiting =
--   what the screen's corner says while it is read, nil = nothing is shown, to =
--   { provider, model } that was shown the picture already: it goes there, and nothing
--   is asked again; nil = where a run goes, asked as one asks }
-- @param done function(answer, err)  not called where the reader said no
local function read(plugin, pick, spec, done)
    local action = {}
    for k, v in pairs(require("koassistant.prompts.actions").getById("read_as_text")) do action[k] = v end
    action.text, action.waiting, action.unseen = spec.text, spec.waiting, spec.waiting == nil
    action.whole_answer = true  -- (a cut answer's notice is no word of the book)
    local config, label = runConfig(plugin, pick)
    config.features._run_variant = spec.to
    local place = readBy(pick.record, PictureMenu.target(action, config, spec.to, plugin.ui))
    if place and last_read.place == place then return done(last_read.answer) end
    local function keep(answer, err)
        if Pictures.asPassage(pick.record, answer) then last_read = { place = place, answer = answer } end
        done(answer, err)
    end
    require("ui/network/manager"):runWhenConnected(function()
        if plugin:_checkRequirements(action) then return end
        require("koassistant.ui.dialogs").executeActionForResult(action, label, plugin.ui, config, plugin, nil,
            keep, spec.to == nil)
    end)
end

-- That request came back without the words that were asked for
local function sayUnread(answer, err, text)
    if answer then
        UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = 4 })
    elseif not require("koassistant.core.constants").isUserCancel(err) then
        require("koassistant.ui.dialogs").showRequestError(_("Error: ") .. tostring(err))
    end
end

-- The picked word, for what looks words up: KOReader's dictionary, the X-Ray
-- @param name string  what the reader tapped
-- @param done function(word)
local function readWord(plugin, pick, name, done)
    read(plugin, pick, { text = name, waiting = _("Reading the word…") }, function(answer, err)
        local word = Pictures.asWord(answer)
        if word then return done(word) end
        sayUnread(answer, err, _("The word could not be read."))
    end)
end

--- KOReader's own dictionary for a picked word. (Its window can keep what it finds as a
--- note there.)
function PictureMenu.dictionary(plugin, name, pick)
    readWord(plugin, pick, name, function(word)
        local passage = passageOf(pick)
        if passage and passage.unread then
            passage.text, passage.unread = word, nil
        end
        require("koassistant.ui.chatgptviewer").lookupNative(word, plugin.ui, passage)
    end)
end

--- The words of a highlight that was picked as a picture: read for it, with nothing on
--- the screen, unless it has some already. What was read of a word or a few is shown, so
--- that a wrong letter is seen.
--- @param pick table  PageCapture.take's, or a run's features._picture
--- @param annotation table  KOReader's
--- @param to table|nil  { provider, model } that was shown the picture already (`read`)
function PictureMenu.readFor(plugin, pick, annotation, to)
    local HighlightNote = require("koassistant.chat.highlight_note")
    local name = PictureMenu.name(pick.record)
    if not HighlightNote.isWordless(plugin.ui, annotation, name) then return end
    -- (the chat may have gone on with a model that reads none)
    if to and not reads(to.provider, to.model) then to = nil end
    read(plugin, pick, { text = _("Highlight"), to = to }, function(answer, err)
        local words = Pictures.asPassage(pick.record, answer)
        local text
        if words then
            local given = HighlightNote.giveText(plugin.ui, annotation, words, name)
            text = given and Pictures.isFewWords(pick.record) and T(_("Highlighted: %1"), words)
        elseif HighlightNote.isWordless(plugin.ui, annotation, name)
                and not require("koassistant.core.constants").isUserCancel(err) then
            text = _("Highlighted, but the words could not be read")
        end
        if text then UIManager:show(require("ui/widget/notification"):new{ text = text, timeout = 3 }) end
    end)
end

--- KOReader's Select, for a passage that goes on: the next long press on a word ends it,
--- on this page or the one beside it (page_hold.lua).
function PictureMenu.select(plugin, pick)
    require("koassistant.ui.page_hold").begin(plugin, {
        passage = passageOf(pick), span = pick.what.span, page = pick.page, number = pick.record.page })
end

--- What was picked as a highlight of the book, as KOReader's own Highlight makes one.
function PictureMenu.highlight(plugin, pick)
    local HighlightNote = require("koassistant.chat.highlight_note")
    local made = HighlightNote.mark(plugin.ui, passageOf(pick))
    local text
    if not made then
        text = _("Failed to create highlight")
    elseif pick.passage.unread and HighlightNote.isWordless(plugin.ui, made.annotation, PictureMenu.name(pick.record)) then
        return PictureMenu.readFor(plugin, pick, made.annotation)
    elseif not made.created then
        text = _("This passage is a highlight already")
    end
    if text then UIManager:show(require("ui/widget/notification"):new{ text = text, timeout = 2 }) end
end

--- The words of what was picked (Pictures.isText): the book's own where it has them, else
--- read for it, and no window opens.
--- @param pick table  PageCapture.take's, or a run's features._picture
--- @param name string  what the reader tapped (the question names it)
--- @param done function(words)  not called without any: the reader was told, or said no
function PictureMenu.wordsOf(plugin, pick, name, done)
    local own = pick.passage and not pick.passage.unread and pick.passage.text
    if not own and pick.record.kind == "page" and not plugin.ui.paging then
        own = require("koassistant.request.context_extractor"):new(plugin.ui, {}):getVisiblePageText().text
    end
    if own and own:find("%S") then return done(require("util").cleanupSelectedText(own)) end
    read(plugin, pick, { text = name, waiting = _("Reading the words…") }, function(answer, err)
        local words = Pictures.asPassage(pick.record, answer)
        if words then return done(words) end
        sayUnread(answer, err, _("The words could not be read."))
    end)
end

--- Those words on the clipboard, as KOReader's Copy puts a selection there. A word or a
--- few are shown, so that a wrong letter is seen.
function PictureMenu.copy(plugin, pick)
    PictureMenu.wordsOf(plugin, pick, _("Copy"), function(words)
        require("device").input.setClipboardText(words)
        UIManager:show(require("ui/widget/notification"):new{
            text = Pictures.isFewWords(pick.record) and T(_("Copied: %1"), words) or _("Selection copied to clipboard."),
        })
    end)
end

--- What was picked, changed in the reader's words by an image model: the box a picture of
--- the gallery has (picture_actions.lua). The pick itself is kept nowhere; the new picture
--- is saved among the others, with the book it is from and its place there.
function PictureMenu.change(plugin, pick)
    local ui, record = plugin.ui, pick.record
    local file, place = openBook(ui), placeInFile(record) or record.id
    require("koassistant.images.picture_actions").change({ name = place, record = record, entry = {
        book_file = file, book_title = ui.doc_props and (ui.doc_props.display_title or ui.doc_props.title),
        description = PictureMenu.name(record), picked = place, kinds = { "nearby_text" },
        place = require("koassistant.images.image_generator").placeOf(ui, file,
            pick.passage and pick.passage.pos0 or { page = pick.page }),
    } }, { plugin = plugin, ui = ui })
end

--- An action that looks the word up here and asks no model: the X-Ray's.
function PictureMenu.lookUp(plugin, action, pick)
    readWord(plugin, pick, action.text, function(word)
        require("koassistant.ui.dialogs").executeDirectAction(plugin.ui, action, word,
            require("koassistant.ui.chatgptviewer").selectionRunConfig(plugin), plugin)
    end)
end

--------------------------------------------------------------------------------
-- The menu
--------------------------------------------------------------------------------

-- Whether what was picked is something drawn (a chart, a table, a picture of the book),
-- as far as anybody can tell: no words, no formula, not all of a page
local function isFigure(record)
    return record.kind ~= "page" and not record.words and (record.unit or "figure") == "figure"
end

--- The menu's buttons: what the reader keeps in the highlight menu, in its
--- order, as far as it can be had on this picture (Add to Notebook has no text
--- here: Read as Text's answer does), and Read as Text at the end of the
--- actions. On a figure the two that are made for it stand before the others:
--- Explain Figure, Read as Text.
--- @param record table  the pick's: a word or a few can be looked up too
--- @return table { action, ... }
function PictureMenu.actions(plugin, record)
    local ActionService = require("koassistant.prompts.action_service")
    local isSwitch = require("koassistant.ui.action_buttons").isSwitch
    local service = plugin.action_service
    local list = {}
    local function add(at, id)
        local action = service:getAction("highlight", id)
        if action and action.enabled then table.insert(list, at, action) end
    end
    local file = openBook(plugin.ui)
    for _idx, action in ipairs(service:getHighlightMenuActionObjects(file ~= nil, file)) do
        local kind = action.local_handler
        if ActionService.takesPicture(action, record) or isSwitch(action) or kind == "selection_chat"
                or kind == "xray_lookup" and Pictures.isFewWords(record) then
            list[#list + 1] = action
        end
    end
    if isFigure(record) then
        local first = 1
        while list[first] and isSwitch(list[first]) do first = first + 1 end
        add(first, "read_as_text")
        add(first, "explain_figure")
    else
        add(ActionService.endPlace(list), "read_as_text")
    end
    return list
end

-- The picture itself above the buttons, as wide as the menu lets it be and no
-- higher than a fifth of the screen (a word, a line: than two rows of print would be).
-- (Not on a KOReader older than 2025.10, whose menu takes no picture.)
local function addPicture(dialog, bb, one_line)
    if not (bb and dialog.addWidget and dialog.getAddedWidgetAvailableWidth) then return end
    local Geom = require("ui/geometry")
    local Size = require("ui/size")
    local border = Size.border.thin
    local width = dialog:getAddedWidgetAvailableWidth() - 2 * border
    local w, h = bb:getWidth(), bb:getHeight()
    local scale = math.min(width / w, math.floor(require("device").screen:getHeight() * (one_line and 0.07 or 0.19)) / h)
    local tw, th = math.max(1, math.floor(w * scale)), math.max(1, math.floor(h * scale))
    dialog:addWidget(require("ui/widget/container/centercontainer"):new{
        dimen = Geom:new{ w = width + 2 * border, h = th + 2 * border },
        require("ui/widget/container/framecontainer"):new{
            padding = 0, margin = 0, bordersize = border,
            require("ui/widget/imagewidget"):new{
                image = bb, image_disposable = false, width = tw, height = th, scale_factor = 0,
            },
        },
    })
end

-- What a tap can mean, as the menu's buttons say it
local function unitName(unit)
    if unit == "word" then return _("Word") end
    if unit == "line" then return _("Line") end
    if unit == "paragraph" then return _("Paragraph") end
    if unit == "formula" then return _("Formula") end
    return _("Figure")
end

-- Beside what was picked, where KOReader puts its own highlight menu for a selection
-- there (its setting, Highlight dialog position: the middle of the screen as shipped)
-- @param boxes table|nil  where it stands on the screen
local function besidePick(ui, boxes, dialog)
    local highlight = ui and ui.highlight
    if not (boxes and highlight and highlight._getDialogAnchor) then return nil end
    -- (the rectangles are the screen's: KOReader has nothing to work out)
    local asked = setmetatable({ ui = {}, selected_text = { sboxes = boxes } }, { __index = highlight })
    local ok, at, down = pcall(highlight._getDialogAnchor, asked, dialog)
    if not ok then return nil end
    return at, down
end

-- The menu under a pick: the picture, what else the tap can mean (one of them takes
-- the place of this pick), and `rows` of the caller's. Closing it goes back to the
-- frame on the page.
-- @param ui table  the reader
-- @param picker table  what the pick was made on: the picking screen, or the page of the
--   book itself (page_hold.lua). choose(what) takes something else, boxes() is where the
--   pick stands on the screen, close() ends it, dismissed() (if there) hears that the
--   menu was closed without a tap on a row
-- @param rows function(menu) -> rows of buttons. menu.use(fn, ...) closes the menu and
--   the picking screen and calls fn; menu.close() closes both and lets go of the pick;
--   menu.leave(show) closes the menu for a screen of its own, the pick kept: show(back)
--   returns what closes that screen, back() brings the menu again; menu.again() makes it
--   anew where it is open; menu.window() is the open menu
local function menuOn(ui, pick, picker, rows)
    local record, bb = pick.record, pick.bb
    local dialog
    local over = false
    -- the menu is gone: so is the copy of the picture it showed, and the
    -- picture itself unless something is done with it
    local function gone(used)
        over, picker.over = true, nil
        if bb then
            bb:free()
            bb, pick.bb = nil, nil
        end
        if not used then Pictures.drop(record) end
    end
    local function close(used)
        UIManager:close(dialog)
        gone(used)
    end
    -- (without a row's tap)
    local function left()
        gone(false)
        if picker.dismissed then picker:dismissed() end
    end
    local menu = {}
    function menu.window() return dialog end
    function menu.again()
        -- (the device was turned meanwhile, and what was picked let go of)
        if over then return end
        UIManager:close(dialog)
        menuOn(ui, pick, picker, rows)
    end
    function menu.use(fn, ...)
        close(true)
        picker:close()
        fn(...)
    end
    function menu.close()
        close(false)
        picker:close()
    end
    function menu.leave(show)
        UIManager:close(dialog)
        local closeIt = show(function() menuOn(ui, pick, picker, rows) end)
        picker.over = function()
            closeIt()
            gone(false)
        end
    end

    local buttons = {}
    local choices = pick.what and pick.what.choices or {}
    if #choices > 1 then
        local row = {}
        for i, choice in ipairs(choices) do
            local this = choice == pick.what
            row[i] = { text = (this and "● " or "○ ") .. unitName(choice.unit), callback = function()
                if this then return end
                close(false)
                picker:choose(choice)
            end }
        end
        buttons[1] = row
    end
    for _idx, row in ipairs(rows(menu)) do buttons[#buttons + 1] = row end

    dialog = require("ui/widget/buttondialog"):new{
        title = PictureMenu.name(record),
        title_align = "center",
        buttons = buttons,
        anchor = function() return besidePick(ui, picker:boxes(), dialog) end,
        tap_close_callback = left,
    }
    -- (it was laid out for the screen as it was)
    dialog.onScreenResize = function()
        UIManager:close(dialog)
        left()
    end
    addPicture(dialog, bb, record.unit == "word" or record.unit == "line" or record.unit == "formula" or Pictures.isFewWords(record))
    -- (the screen underneath closes it when the device is turned)
    picker.over = function() close(false) end
    UIManager:show(dialog)
    return dialog
end

--- The menu on a pick: the buttons of the highlight menu that a picture can have,
--- KOReader's dictionary for a word, and the door to the list they come from.
--- @param pick table  PageCapture.take's, with `what` = what was picked
--- @param picker table  what it was picked on (menuOn); its rows(menu), if there, are the
---   ways on from there
function PictureMenu.show(plugin, pick, picker)
    local ActionButtons = require("koassistant.ui.action_buttons")
    local record = pick.record
    return menuOn(plugin.ui, pick, picker, function(menu)
        local list = PictureMenu.actions(plugin, record)
        local buttons = ActionButtons.new(plugin, list, { window = menu.window, again = menu.again, picked = true })
        local flat = {}
        for i, action in ipairs(list) do
            local function run(variant)
                if action.local_handler == "selection_chat" then
                    menu.use(PictureMenu.chat, plugin, pick)
                elseif action.local_handler == "xray_lookup" then
                    menu.use(PictureMenu.lookUp, plugin, action, pick)
                else
                    menu.use(PictureMenu.run, plugin, action, pick, variant)
                end
            end
            flat[i] = buttons:switch(i) or {
                id = ActionButtons.id(i),
                text = buttons:text(action),
                callback = function() run(nil) end,
                hold_callback = function()
                    require("koassistant.ui.action_hold").show(plugin, action, {
                        -- (what is made for a picture is on this menu alone,
                        -- whatever the highlight menu holds)
                        surface = not action.picture_only and "highlight" or nil,
                        picture = true, run = run, on_change = menu.again,
                    })
                end,
            }
        end
        if Pictures.isFewWords(record) then
            local name = _("Open KOReader's dictionary")
            flat[#flat + 1] = { text = name, callback = function() menu.use(PictureMenu.dictionary, plugin, name, pick) end }
        end
        local rows = {}
        for i = 1, #flat, 2 do rows[#rows + 1] = { flat[i], flat[i + 1] } end
        -- what KOReader's own menu does with a selection, in one row as it stands there (a
        -- row more, and the menu of a word in the middle of a small screen covers the word)
        local own = {}
        local function add(name, callback, enabled)
            own[#own + 1] = { text = name, callback = callback, enabled = enabled }
        end
        -- (words on a page of a file: what a page of text has KOReader selects itself)
        if plugin.ui.paging and pick.passage and pick.what.span and plugin.ui.highlight.startSelection then
            add(_("Select"), function()
                menu.close()
                PictureMenu.select(plugin, pick)
            end)
        end
        if pick.passage then add(_("Highlight"), function() menu.use(PictureMenu.highlight, plugin, pick) end) end
        if not isFigure(record) then
            add(_("Copy"), function() menu.use(PictureMenu.copy, plugin, pick) end, require("device"):hasClipboard())
        end
        if isFigure(record) or record.kind == "page" then
            add(_("Change picture…"), function() menu.use(PictureMenu.change, plugin, pick) end)
        end
        if own[1] then rows[#rows + 1] = own end
        for _idx, row in ipairs(picker.rows and picker:rows(menu) or {}) do rows[#rows + 1] = row end
        -- (under the double line: what changes this menu, not what runs)
        rows[#rows + 1] = {}
        rows[#rows + 1] = { { text = _("Choose and Sort Actions…"), callback = function()
            menu.leave(function(back)
                local manager = require("koassistant.ui.prompts_manager"):new(plugin)
                manager:showHighlightMenuManager(back)
                -- (Reset to defaults opens it anew: the one that is open now)
                return function() UIManager:close(manager.highlight_menu_manager) end
            end)
        end } }
        return rows
    end)
end

--------------------------------------------------------------------------------
-- The ways in
--------------------------------------------------------------------------------

--- Nothing is asked before a pick (the question comes at the run), but where the
--- reader's setting is Never for the open book they are told.
--- @return boolean  they were
function PictureMenu.refused(plugin)
    local ui = plugin.ui
    local path = openBook(ui)
    local features = plugin.settings:readSetting("features") or {}
    local usable, layer = require("koassistant.request.privacy_gates").usableByAny("nearby_text", features,
        require("koassistant.core.config_helper").mainProvider(features), { path = path, ui = ui })
    if usable then return false end
    require("koassistant.ui.data_access").refusePicture(plugin, { layer = layer, path = path, ui = ui })
    return true
end

--- The picking screen, and on a pick the menu above.
--- @param page number|nil  the page it starts on; nil = the one in view
--- @param what table|nil  what is framed at its start (page_capture.lua's head)
--- @param view table|nil  that page, where it was opened already
--- @return table|nil picker
function PictureMenu.pick(plugin, page, what, view)
    return require("koassistant.ui.page_picker").show(plugin.ui, {
        page = page, what = what, view = view,
        on_pick = function(pick, picker) PictureMenu.show(plugin, pick, picker) end,
    })
end

--- Select from Page Image itself.
--- @param selected table|nil  KOReader's selected_text: the frame starts there
--- @return table|nil picker
function PictureMenu.open(plugin, selected)
    local ui = plugin.ui
    local PageCapture = require("koassistant.ui.page_capture")
    if not openBook(ui) or not PageCapture.pages(ui)[1] then
        UIManager:show(require("ui/widget/infomessage"):new{
            icon = "notice-warning",
            text = _("Please open a book first"),
        })
        return nil
    end
    if PictureMenu.refused(plugin) then return nil end
    return PictureMenu.pick(plugin, PageCapture.selected(ui, selected))
end

--------------------------------------------------------------------------------
-- A picture attached to a chat
--------------------------------------------------------------------------------

--- Whether there is a page on the screen to pick from (the Attach list's row).
function PictureMenu.canAttach(ui)
    return openBook(ui) ~= nil and #require("koassistant.ui.page_capture").pages(ui) > 0
end

--- The Attach list's row: pick on the page, and the picture is attached to the
--- chat. Asked at its Send, told at once where the setting is Never, as above.
--- @param opts table  features, provider (the chat's), ui, list and providers
---   (what it is added to and everybody who gets that, nil = what is staged
---   for the chat), done (the window draws itself again; runs after a Cancel
---   too)
function PictureMenu.attach(plugin, opts)
    local path = openBook(opts.ui)
    local Gates = require("koassistant.request.privacy_gates")
    for _idx, provider in ipairs(opts.providers or { opts.provider }) do
        local state, layer = Gates.resolve("nearby_text",
            Gates.context(opts.features, provider, { path = path, ui = opts.ui }))
        if state == "never" then
            require("koassistant.ui.data_access").refusePicture(plugin, { layer = layer, path = path, ui = opts.ui })
            return
        end
    end
    local function add(pick)
        local Attachments = require("koassistant.request.attachments")
        Attachments.add(Attachments.makePicture(pick.record, PictureMenu.label(pick.record), path), opts.list)
        opts.done()
    end
    local picker = require("koassistant.ui.page_picker").show(opts.ui, {
        on_cancel = opts.done,
        on_pick = function(pick, picker)
            if #(pick.what and pick.what.choices or {}) > 1 then
                -- a tap, which can mean more than one thing: shown first
                menuOn(opts.ui, pick, picker, function(menu)
                    return { { { text = _("Attach"), callback = function() menu.use(add, pick) end } } }
                end)
                return
            end
            if pick.bb then pick.bb:free() end
            picker:close()
            add(pick)
        end,
    })
    if not picker then opts.done() end
end

return PictureMenu
