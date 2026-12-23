--[[--
What follows a pick on the page (B085; Select from Page, page_picker.lua): the
words a picture goes by, the menu under it, the run it starts, the question
before a picture goes to a model that reads none, and a chat's pictures shown
again.

A run about a picture is an ordinary run of a highlight action. The action gets
a short text in place of the passage ("Picture: part of page 12": what the
answer's window, the chat's title and an export show), and the picture rides
that run's own configuration, `features._picture` (Pictures.passage reads it).
The message builder puts the picture where the words would stand, and the
dispatch asks what it asks for any run.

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

--- What a picture is called above its menu.
--- @param record table  pictures.lua's (kind = "area"|"page"|"item", page = the
---   page's number as the reader knows it, or nil)
function PictureMenu.name(record)
    local page = record.page
    if record.kind == "item" then
        return page and T(_("Picture on page %1"), page) or _("A picture")
    elseif record.kind == "page" then
        return page and T(_("Page %1"), page) or _("A page")
    end
    return page and T(_("Part of page %1"), page) or _("Part of a page")
end

--- What stands where a selection's words stand: a run's passage, the answer
--- window's first line, the chat's title, an attachment's row.
function PictureMenu.label(record)
    local page = record.page
    if record.kind == "item" then
        return page and T(_("Picture on page %1"), page) or _("Picture from the book")
    elseif record.kind == "page" then
        return page and T(_("Picture: page %1"), page) or _("Picture: a page")
    end
    return page and T(_("Picture: part of page %1"), page) or _("Picture: part of a page")
end

--- The line of the question before something is sent that names the pictures.
function PictureMenu.amount(records)
    if #records > 1 then return T(_("%1 pictures of the book"), #records) end
    local record = records[1]
    local page = record.page
    if record.kind == "item" then
        return page and T(_("the picture you picked on page %1"), page) or _("the picture you picked")
    elseif record.kind == "page" then
        return page and T(_("a picture of page %1"), page) or _("a picture of the page")
    end
    return page and T(_("a picture of the part of page %1 you framed"), page)
        or _("a picture of the part of the page you framed")
end

--- What a reader may not think of: a picture of a page holds everything on it.
--- nil for a picture of the book itself.
function PictureMenu.shows(records)
    local part = false
    for _idx, record in ipairs(records) do
        if record.kind == "page" then
            return _("A picture shows everything on the page: its words, its drawings, and what is written on it.")
        elseif record.kind ~= "item" then
            part = true
        end
    end
    return part
        and _("A picture shows everything in that part of the page: its words, its drawings, and what is written on it.")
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
---   pick = function(provider, model), anyway = function(), on_cancel = function()|nil }
--- @return boolean true when the question is up (one of the three follows)
function PictureMenu.askModel(plugin, spec)
    if not plugin or reads(spec.provider, spec.model) then return false end
    local dialog
    local function done(fn, ...)
        UIManager:close(dialog)
        if fn then fn(...) end
    end
    dialog = require("ui/widget/buttondialog"):new{
        title = T(_("%1 does not read pictures."), spec.model),
        title_align = "center",
        buttons = {
            { { text = _("Choose another model…"), callback = function()
                -- (the question stays under the list: a tap outside comes back to it)
                require("koassistant.ui.model_switch").show(plugin, nil, {
                    title = _("Models that read pictures"),
                    current = false,
                    start = { provider = spec.provider, model = spec.model },
                    only = reads,
                    pick = function(provider, model) done(spec.pick, provider, model) end,
                })
            end } },
            { { text = _("Send it anyway"), callback = function()
                require("koassistant.request.model_overrides").recordLearned(
                    spec.provider, spec.model, { pictures = true })
                done(spec.anyway)
            end },
              { text = _("Cancel"), id = "close", callback = function() done(spec.on_cancel) end } },
        },
        tap_close_callback = spec.on_cancel,
    }
    UIManager:show(dialog)
    return true
end

-- The picture that is the passage and the attached ones, as one list; `path` =
-- the book they are of (all of them the book on the screen)
local function collect(entry, attached)
    local records = { entry and entry.record }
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
    return { entry = entry, passage = entry and entry.record, records = records, path = path }
end

--- The pictures of a run: its passage, when a picture was picked for it, and
--- the attached ones, when the action takes attachments.
--- @param text string|nil  what the run was handed as its passage
--- @param features table  the run's
--- @return table|nil { entry = features._picture|nil, passage = its record|nil,
---   records = all of them, path = the book they are of }, nil without any
function PictureMenu.ofRun(action, text, features)
    return collect(Pictures.passage(features, text), features._attachments_active
        and not require("koassistant.request.attachments").skippedBy(action))
end

--- The pictures of a message the reader typed: the one the input window is
--- about, and the attached ones.
--- @param text string|nil  the window's passage (nil: a reply)
--- @return table|nil  as ofRun's
function PictureMenu.ofMessage(text, features)
    return collect(Pictures.passage(features, text), true)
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

--- The model question of a run, before anything is asked about what it sends.
--- @param opts table { variant = the run option it goes out with, from_window =
---   the window that starts it (PictureMenu.target), ui, on_cancel }
--- @param go function  runs after an answer (the caller comes through here again)
--- @return boolean true when the question is up
function PictureMenu.askForRun(plugin, action, config, pictures, opts, go)
    local features = config.features
    if features._picture_model and features._picture_model.anyway then return false end
    local provider, model = PictureMenu.target(action, config, opts.variant, opts.ui, opts.from_window)
    return PictureMenu.askModel(plugin, {
        provider = provider, model = model, on_cancel = opts.on_cancel,
        pick = function(new_provider, new_model)
            local picked = { provider = new_provider, model = new_model }
            if pictures.entry then pictures.entry.target = picked else features._picture_model = picked end
            go()
        end,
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
    return PictureMenu.askModel(plugin, {
        provider = provider, model = model,
        pick = function(new_provider, new_model)
            if variant and variant.provider then
                local out = {}
                for k, v in pairs(variant) do out[k] = v end
                out.provider, out.model = new_provider, new_model
                variant = out
            else
                config.features._session_model = { provider = new_provider, model = new_model }
            end
            go(variant)
        end,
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
                and _("The picture from earlier in this chat is no longer there, so it is not sent again. The AI still has its own answers about it.")
                or T(_("%1 does not read pictures: the one from earlier in this chat is not sent to it."), spec.model),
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
            text = _("This picture can't be shown any more: the book's file is no longer the same."),
        })
        return
    end
    UIManager:show(require("ui/widget/imageviewer"):new{
        image = #images > 1 and images or images[1](),
        with_title_bar = true,
        title_text = #images > 1 and _("Pictures in this chat") or PictureMenu.name(shown),
    })
end

--------------------------------------------------------------------------------
-- The run
--------------------------------------------------------------------------------

-- The book on the screen: the one every picture is of
local function openBook(ui)
    return ui and ui.document and ui.document.file or nil
end

-- A run's own configuration: the reader's settings as they are now, nothing of
-- the window or the selection before it, and the picture in place of a passage
local function runConfig(plugin, pick)
    local config = require("koassistant.ui.chatgptviewer").selectionRunConfig(plugin)
    local features = config.features
    features._picture = { label = PictureMenu.label(pick.record), record = pick.record, page = pick.page,
        place = pick.place, path = openBook(plugin.ui) }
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
        if plugin:_checkRequirements(action, nil, variant and variant.provider) then return end
        require("koassistant.ui.dialogs").executeDirectAction(plugin.ui, action, label, config, plugin,
            variant and { run_variant = variant } or nil)
    end)
end

--- Chat/Action: the input window on the picture, as on a selection.
function PictureMenu.chat(plugin, pick)
    require("ui/network/manager"):runWhenConnected(function()
        local config, label = runConfig(plugin, pick)
        require("koassistant.ui.dialogs").showChatGPTDialog(plugin.ui, label, config, nil, plugin)
    end)
end

--------------------------------------------------------------------------------
-- The menu
--------------------------------------------------------------------------------

--- The menu's actions: what the reader keeps in the highlight menu, in its
--- order, as far as it can run on a picture, then Read as Text.
--- @return table { action, ... }
function PictureMenu.actions(plugin)
    local ActionService = require("koassistant.prompts.action_service")
    local service = plugin.action_service
    local list = {}
    local file = openBook(plugin.ui)
    for _idx, action in ipairs(service:getHighlightMenuActionObjects(file ~= nil, file)) do
        if ActionService.takesPicture(action) then list[#list + 1] = action end
    end
    local read = service:getAction("highlight", "read_as_text")
    if read and read.enabled then list[#list + 1] = read end
    return list
end

-- The picture itself above the buttons, as wide as the menu lets it be and no
-- higher than a fifth of the screen. (Not on a KOReader older than 2025.10,
-- whose menu takes no picture.)
local function addPicture(dialog, bb)
    if not (bb and dialog.addWidget and dialog.getAddedWidgetAvailableWidth) then return end
    local Geom = require("ui/geometry")
    local Size = require("ui/size")
    local border = Size.border.thin
    local width = dialog:getAddedWidgetAvailableWidth() - 2 * border
    local w, h = bb:getWidth(), bb:getHeight()
    local scale = math.min(width / w, math.floor(require("device").screen:getHeight() * 0.19) / h)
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

--- The menu on a pick. Closing it goes back to the frame on the page; an action
--- closes both.
--- @param pick table  PageCapture.take's: { record, bb, page }
--- @param picker table  the picking screen, open underneath
function PictureMenu.show(plugin, pick, picker)
    local ActionService = require("koassistant.prompts.action_service")
    local features = plugin.settings:readSetting("features") or {}
    local record, bb = pick.record, pick.bb
    local dialog
    -- the menu is gone: so is the copy of the picture it showed, and the
    -- picture itself unless something is done with it
    local function gone(used)
        picker.over = nil
        if bb then
            bb:free()
            bb = nil
        end
        if not used then Pictures.drop(record) end
    end
    local function use(fn, ...)
        UIManager:close(dialog)
        gone(true)
        picker:close()
        fn(plugin, ...)
    end

    -- (what the marks on the buttons say, read once per menu)
    local marks = ActionService.tapIndicatorOpts(plugin, features)
    local flat = {}
    for _idx, action in ipairs(PictureMenu.actions(plugin)) do
        local function run(variant) use(PictureMenu.run, action, pick, variant) end
        flat[#flat + 1] = {
            text = ActionService.getActionDisplayText(action, features, marks),
            callback = function() run(nil) end,
            hold_callback = function()
                require("koassistant.ui.action_hold").show(plugin, action, {
                    -- (Read as Text is on this menu alone, whatever the
                    -- highlight menu holds)
                    surface = not action.picture_only and "highlight" or nil,
                    picture = true, run = run,
                })
            end,
        }
    end
    flat[#flat + 1] = { text = _("Chat/Action"), callback = function() use(PictureMenu.chat, pick) end }
    local buttons = {}
    for i = 1, #flat, 2 do buttons[#buttons + 1] = { flat[i], flat[i + 1] } end

    dialog = require("ui/widget/buttondialog"):new{
        title = PictureMenu.name(record),
        title_align = "center",
        buttons = buttons,
        tap_close_callback = function() gone(false) end,
    }
    addPicture(dialog, bb)
    -- (the screen underneath closes it when the device is turned)
    picker.over = function()
        UIManager:close(dialog)
        gone(false)
    end
    UIManager:show(dialog)
    return dialog
end

--------------------------------------------------------------------------------
-- The ways in
--------------------------------------------------------------------------------

--- Select from Page itself: the picking screen, and on a pick the menu above.
--- Nothing is asked here (the question comes at the run), but where the
--- reader's setting is Never they are told before they pick anything.
--- @param selected table|nil  KOReader's selected_text: the frame starts there
--- @return table|nil picker
function PictureMenu.open(plugin, selected)
    local ui = plugin.ui
    local path = openBook(ui)
    local PageCapture = require("koassistant.ui.page_capture")
    if not path or not PageCapture.pages(ui)[1] then
        UIManager:show(require("ui/widget/infomessage"):new{
            icon = "notice-warning",
            text = _("Please open a book first"),
        })
        return nil
    end
    local features = plugin.settings:readSetting("features") or {}
    local usable, layer = require("koassistant.request.privacy_gates").usableByAny("nearby_text", features,
        require("koassistant.core.config_helper").mainProvider(features), { path = path, ui = ui })
    if not usable then
        require("koassistant.ui.data_access").refusePicture(plugin, { layer = layer, path = path, ui = ui })
        return nil
    end
    local page, frame = PageCapture.frameOf(ui, selected)
    return require("koassistant.ui.page_picker").show(ui, {
        page = page, frame = frame,
        on_pick = function(pick, picker) PictureMenu.show(plugin, pick, picker) end,
    })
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
    local picker = require("koassistant.ui.page_picker").show(opts.ui, {
        on_cancel = opts.done,
        on_pick = function(pick, picker)
            if pick.bb then pick.bb:free() end
            picker:close()
            local Attachments = require("koassistant.request.attachments")
            Attachments.add(Attachments.makePicture(pick.record, PictureMenu.label(pick.record), path), opts.list)
            opts.done()
        end,
    })
    if not picker then opts.done() end
end

return PictureMenu
