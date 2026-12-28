--[[--
A chat's answer that is waited for behind the page.

Every request of a chat (a typed question, an action whose answer is a chat, a
question about a saved result, each reply) carries an offer of the background
list (koassistant/ui/background_tasks.lua), so each window it waits in has the
Background button. The button, the list and the telling are the list's; what
belongs to a chat is here:

  * the offer in the chat's words (`offer`; `send` for a first request,
    `offerRun` for an action's, `offerReply` for a reply, whose chat window
    leaves the screen with the waiting window),
  * an answer that arrives while the reader reads on (`arrived`): saved as
    the reader's Auto-save settings say, then handed to the list,
  * a request that brought nothing (`failed`),
  * the chat's window opened later (`open`), and a request sent again after a
    sleep, with the plugin and the book that are open THEN (`nowOpen`),
  * a reply that must not be sent, because the conversation went on elsewhere
    (`mayReply`),
  * what the question before a delete says of the chats' answers (`deleteNote`;
    the store's deletes take them out of the list).

A chat is handed around as one table, what its window is built from: { title,
history, text = the passage, config, document_path, plugin, book_metadata,
launch_context, ui }. The config is the chat's own copy, never the shared one:
hours of other requests may lie between a question and its answer.

@module koassistant.chat.background_chat
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local BackgroundChat = {}

local STORES = { ["__GENERAL_CHATS__"] = true, ["__LIBRARY_CHATS__"] = true }

local function list()
    return require("koassistant.ui.background_tasks")
end

local function words(text)
    return type(text) == "string" and text:match("%S") and text or nil
end

--- What a chat's row and messages call it: its action (nil for a typed one)
--- and the words that tell it apart. A reply is known by its question; a
--- first request by the passage for an action and by the question for a typed
--- one, as the chat's own title is made (MessageHistory:getSuggestedTitle).
--- @return string title, string|nil name
function BackgroundChat.subject(history, question, book_title)
    local first, second = history.source_input, history.source_highlight
    if history.prompt_action then first, second = second, first end
    return words(question) or words(first) or words(second) or words(book_title) or "",
        history.prompt_action and _(history.prompt_action) or nil
end

--- Give a chat's request its offer: each attempt has its own.
--- It rides the configuration to the windows the request waits in, and the
--- conversation to where its answer is shown.
--- @param config table what this one attempt goes out with
--- @param history table MessageHistory
--- @param spec table { question = a reply's text, book_title, and what an
---   offer takes: resend, on_sent, back, start_away }
--- @return table the offer
function BackgroundChat.offer(config, history, spec)
    local title, name = BackgroundChat.subject(history, spec.question, spec.book_title)
    local offer = list().offer({
        kind = "chat", key = history.conversation_id, title = title, name = name,
        resend = spec.resend, on_sent = spec.on_sent, back = spec.back, start_away = spec.start_away,
    })
    config._background = offer:carrier()
    history._background = config._background
    return offer
end

--- The plugin and the reader a chat goes on with NOW: since its request was
--- sent the reader may have closed its book or opened another one. A chat
--- whose book is not the open one goes on without a reader (nothing of it may
--- come from the open book: its place, its text, a note on its page), and one
--- about a passage names its book on its own configuration, as every
--- highlight-shaped request about another book does.
--- @param attempt table|nil what a request goes out with, where that is not
---   the chat's own configuration (a copy without web search)
--- @return table|nil plugin, table|nil ui
function BackgroundChat.nowOpen(chat, attempt)
    local plugin = list().pluginInstance() or chat.plugin
    local ui = plugin and plugin.ui
    local config, book, history = chat.config, chat.document_path, chat.history
    if config._rerun_action then
        config._rerun_ui, config._rerun_plugin = ui, plugin
    end
    local elsewhere = book and not STORES[book] and not (ui and ui.document and ui.document.file == book)
    for _idx, cfg in ipairs({ config, attempt ~= config and attempt or nil }) do
        cfg.features = cfg.features or {}
        local f = cfg.features
        -- the passage and the book the chat was started with come back when
        -- that book is open again
        history._own = history._own or { passage = f.selection_data, book = f._xray_entry_book }
        f.selection_data, f._xray_entry_book = history._own.passage, history._own.book
        if elsewhere then
            f.selection_data = nil
            if not (f.is_book_context or f.is_general_context or f.is_library_context) then
                f._xray_entry_book = book
            end
        end
    end
    -- (written out: `cond and nil or ui` is always ui)
    if elsewhere then return plugin, nil end
    return plugin, ui
end

--- Send a chat's first request, with its offer.
--- @param chat table
--- @param config table what this attempt goes out with (the chat's own, or a
---   copy without web search or book tools)
--- @param go function(plugin, ui): put it on the wire; called again after a
---   sleep, with what is open then
function BackgroundChat.send(chat, config, go)
    BackgroundChat.offer(config, chat.history, {
        book_title = chat.book_metadata and chat.book_metadata.title,
        resend = function() go(BackgroundChat.nowOpen(chat, config)) end,
    })
    go(chat.plugin, chat.ui)
end

--- The offer of an action whose answer is a chat, and the completion that
--- stands before its caller's: that one opens the chat's window, where an
--- answer that was sent away is kept from the page (`arrived`); a run that
--- was sent away and brought nothing never reaches it.
--- @param chat table as far as the runner knows it: { history, config,
---   document_path, plugin, book_metadata }
--- @param spec table { start_away, typed = what was typed with the action }
--- @return function the run's completion, table the offer (`now_open` = how a
---   request sent again gets the plugin and the reader of that moment)
function BackgroundChat.offerRun(on_complete, chat, spec)
    local offer = BackgroundChat.offer(chat.config, chat.history, {
        book_title = chat.book_metadata and chat.book_metadata.title,
        start_away = spec.start_away,
    })
    offer.now_open = function() return BackgroundChat.nowOpen(chat) end
    return function(history, config_or_err)
        if not history and BackgroundChat.failed(chat.history, config_or_err, spec.typed) then return end
        return on_complete(history, config_or_err)
    end, offer
end

--- The offer of a reply. To the reader the chat's window and the window the
--- reply waits in are one: sent away, both leave the screen, and the chat
--- comes back whole at its new answer. A reply that brings nothing leaves
--- the chat in the list, and it opens with the question in the reply box.
--- @param spec table {
---   config = what the reply goes out with, history, question,
---   window = function(): the window that shows the chat now,
---   resend = function(): send it again after a sleep,
---   reopen = function(question): open the chat again, that text in its box }
--- @return table what `arrived` takes for a reply: `window` = the chat's
---   window that left with it, once it has
function BackgroundChat.offerReply(spec)
    local history = spec.history
    local sent = {}
    BackgroundChat.offer(spec.config, history, {
        question = spec.question,
        resend = spec.resend,
        on_sent = function()
            sent.window = spec.window()
            if sent.window then sent.window:onClose() end
        end,
        back = {
            view = function()
                -- A request that a sleep stopped ends without a word to
                -- anybody: its question still stands in the chat then
                local messages = history:getMessages()
                local last = messages[#messages]
                if last and last.role == "user" and not last.is_context then
                    history:removeLastUserMessage()
                end
                spec.reopen(spec.question)
            end,
        },
    })
    return sent
end

--- Whether the request of a conversation is in the background now.
function BackgroundChat.isAway(history)
    local offer = list().offerOf(history)
    return offer ~= nil and offer:away()
end

--- A chat's answer is in, and it is saved or not (`unsaved`). For a run the
--- reader sent away it waits in the list, whose View calls `view`.
--- @return boolean false: the reader waited for it, the caller shows it
function BackgroundChat.waits(history, unsaved, view)
    local offer = list().offerOf(history)
    return offer ~= nil and offer:finish({ unsaved = unsaved, view = view })
end

--- A chat's answer is in, and its window is about to show it. For a run the
--- reader sent away this stands in for that window: the chat is saved as the
--- reader's settings say and waits in the list.
--- @param chat table
--- @param sent table|nil for a reply, what `offerReply` gave
--- @return boolean false: the reader waited for it, the caller shows it
function BackgroundChat.arrived(chat, sent)
    local history = chat.history
    if not BackgroundChat.isAway(history) then return BackgroundChat.waits(history) end
    local plugin = list().pluginInstance()
    if plugin then chat.plugin, chat.ui = plugin, plugin.ui end
    local is_reply = sent ~= nil
    local manager = require("koassistant.chat.chat_history_manager"):new()
    local id = manager:autoSave(chat, is_reply)
    local features = chat.config and chat.config.features
    if features and manager.savesByItself(features, is_reply) then
        -- Its Save button says "Autosaved", or, for a chat that could not be
        -- saved (its book is gone, it was deleted meanwhile), saves it
        features.expanded_from_skip = not id or nil
    end
    return BackgroundChat.waits(history, not id, function()
        BackgroundChat.open(chat, { reply = is_reply, window = is_reply and sent.window or nil })
    end)
end

--- A chat's request brought nothing. For one that was sent away the list says
--- why (a stop says nothing). What was typed into the input window waits
--- where that window's gear finds it (Restore last input), in the plugin
--- instance that is there by then; a reply's text waits in its reply box.
--- @param history table MessageHistory
--- @param err string|nil why, or the reader's own cancel
--- @param typed string|nil what was typed into the input window
--- @return boolean false: the reader waited for it, the caller says it
function BackgroundChat.failed(history, err, typed)
    if not BackgroundChat.isAway(history) then return BackgroundChat.waits(history) end
    local offer = list().offerOf(history)
    typed = words(typed)
    local plugin = list().pluginInstance()
    if typed and plugin then plugin._last_input = typed end
    if require("koassistant.ui.dialogs").isUserCancel(err) then return offer:finish({}) end
    local message = err or _("Unknown error")
    if typed then
        message = message .. "\n\n"
            .. _("What you typed is kept. To get it back, open the Chat/Action window, tap the gear ⚙, then \"Restore last input\".")
    end
    return offer:finish({ message = message })
end

--- Open the window of a chat whose answer waited in the list.
--- @param chat table
--- @param later table { reply = boolean, window = the window its reply was
---   sent from, draft = what goes back into the reply box (`giveBack`) }
function BackgroundChat.open(chat, later)
    -- A window of the same chat, opened from Chat History meanwhile, shows
    -- less of it than this one
    local other = require("koassistant.chat.chat_history_dialog").current_chat_viewer
    local shown = other and other.original_history
    if shown and shown.conversation_id == chat.history.conversation_id then other:onClose() end
    local plugin, ui = BackgroundChat.nowOpen(chat)
    require("koassistant.ui.dialogs").showResponseDialog(chat.title, chat.history, chat.text, nil, chat.config,
        chat.document_path, plugin, chat.book_metadata, chat.launch_context, ui, later)
    BackgroundChat.giveBack(_G.ActiveChatViewer, later and later.draft)
end

--- What was typed into a reply that brought no answer goes back into the
--- chat's reply box, with what was attached to it, and the box opens: the chat
--- by itself would look as if the question were gone.
--- @param window table|nil the chat's window, just shown
--- @param draft string|nil
function BackgroundChat.giveBack(window, draft)
    if not (window and words(draft)) then return end
    window.reply_draft = draft
    require("koassistant.request.attachments").takeBack(window.original_history)
    -- once the window is drawn: the box stands over it
    require("ui/uimanager"):nextTick(function() window:askAnotherQuestion() end)
end

--- Whether a reply may be sent from a chat's window now. Not while the chat
--- has an answer in the list, on its way or not opened yet, and not when the
--- saved chat went on after this window was opened: the store keeps one
--- conversation, and what this window knows would replace the newer messages.
--- @param history table the window's MessageHistory
--- @param path string the chat's store
--- @return boolean false: refused, and said
function BackgroundChat.mayReply(history, path)
    local text
    if list().holds("chat", history.conversation_id) then
        text = list().alreadyText("chat")
    elseif history.chat_id then
        local saved = require("koassistant.chat.chat_history_manager"):new():getChatById(path, history.chat_id)
        if #(saved and saved.messages or {}) > #history:getMessages() then
            text = _("This chat went on after this window was opened. Close it and open the chat from Chat History to go on.")
        end
    end
    if not text then return true end
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{ text = text })
    return false
end

--- What the question before a delete says of answers that go with their chats:
--- one that is waited for in the background is stopped, one that came and was
--- not opened yet is lost.
--- @param ids table|function the ids of the chats, or a function that gives
---   them (asked only when a chat waits in the list at all)
--- @return string a paragraph for the end of the question, "" for nothing to say
function BackgroundChat.deleteNote(ids)
    local held = list().held("chat")
    if next(held) == nil then return "" end
    if type(ids) == "function" then ids = ids() end
    local n = { waiting = 0, unopened = 0, unanswered = 0 }
    for _idx, id in ipairs(ids) do
        if held[id] then n[held[id]] = n[held[id]] + 1 end
    end
    local said = {}
    if #ids == 1 then
        said[1] = n.waiting > 0 and _("It is waiting for an answer in the background. That request is stopped.")
            or n.unopened > 0 and _("Its newest answer, which you have not opened yet, goes with it.") or nil
    else
        if n.waiting == 1 then
            said[1] = _("One of them is waiting for an answer in the background. That request is stopped.")
        elseif n.waiting > 1 then
            said[1] = T(_("%1 of them are waiting for an answer in the background. Those requests are stopped."), n.waiting)
        end
        if n.unopened == 1 then
            said[#said + 1] = _("One of them has an answer you have not opened yet. It goes too.")
        elseif n.unopened > 1 then
            said[#said + 1] = T(_("%1 of them have an answer you have not opened yet. They go too."), n.unopened)
        end
    end
    return #said > 0 and "\n\n" .. table.concat(said, "\n\n") or ""
end

return BackgroundChat
