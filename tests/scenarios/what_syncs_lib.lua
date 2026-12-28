--[[
What a reader does with the page What to Sync, and what is in the cloud folder then: for the
scenarios of the sync between devices that go through it (B1129). Loaded after boot.lua and
cloud_lib.lua, before the first S.open; the reader has been through the Setup Wizard.

  local H = dofile(S.PLUGIN .. "/tests/scenarios/what_syncs_lib.lua")(S, C)
  H.pickFolder()  S.tap("Sync Now")  H.ends()   -- the first sync, by way of KOReader's list
  H.openPage()  H.shows("Chats = On")           -- the page, row by row
  H.filesOf("The Ferry")                        -- "chats results": a book's files in the cloud
]]
local GENERAL = "__GENERAL_CHATS__"

return function(S, C)
    S.features({ provider = "anthropic", enable_streaming = false, enable_book_text_extraction = true,
        _privacy_ask_migrated = true, enable_emoji_icons = S.EMOJI or false })
    do  -- (unfinished, the Setup Wizard's welcome opens over the page)
        local s = require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/koassistant_settings.lua")
        s:saveSetting("setup_wizard_completed", true)
        s:flush()
    end

    local Manager = require("koassistant.chat.chat_history_manager")
    local MessageHistory = require("koassistant.request.message_history")
    local SyncJoin = require("koassistant.storage.sync_join")
    local H = { GENERAL = GENERAL }

    -- A saved chat of the open book, or of no book
    function H.chat(id, words, place)
        local h = MessageHistory:new(nil, nil)
        h:addUserMessage("Tell me something")
        h:addAssistantMessage(words, "claude-haiku-5-5")
        h.conversation_id = id
        assert(Manager:new():saveConversation(h, { path = place or S.ui.document.file, ui = S.ui, title = "Chat " .. id,
            config = { provider = "anthropic", features = { is_general_context = place == GENERAL or nil } } }) == id)
    end
    function H.chatsOf(part)
        local ids = {}
        for id in pairs(Manager:new():readStore(part == GENERAL and GENERAL or S.book(part))) do ids[#ids + 1] = id end
        table.sort(ids)
        return table.concat(ids, " ")
    end

    function H.said() return tostring((S.top() or {}).text or "") end
    -- A sync's end, as the reader is told
    local ENDS = { "Uploaded to", "Received from", "Deleted ", "Nothing to sync", "was changed on another",
        "nothing else to sync", "Not synced", "could not be reached" }
    function H.ends()
        for _i = 1, 400 do
            for _idx, words in ipairs(ENDS) do
                if H.said():find(words, 1, true) then
                    local text = H.said()
                    S.note("told:", (text:gsub("\n+", " / ")))
                    S.UIManager:close(S.top())
                    S.settle()
                    return text
                end
            end
            S.settle(1)
        end
        error("the sync did not end; on top: " .. H.said())
    end
    function H.syncNow()
        S.plugin:syncNow()
        return H.ends()
    end

    -- The cloud folder: whether a text stands in any of its files; a book's files; what its
    -- list says is synced
    function H.inCloud(text)
        for _idx, name in ipairs(C.names()) do
            if C.read(name):find(text, 1, true) then return name end
        end
        return nil
    end
    function H.codeOf(part) return require("util").partialMD5(S.book(part)) end
    function H.filesOf(part)
        local out, code = {}, part == GENERAL and "general" or H.codeOf(part)
        for _idx, name in ipairs(C.names()) do
            out[#out + 1] = name:match("^koassistant_" .. code .. "_(%a+)%.lua$")
        end
        return table.concat(out, " ")
    end
    function H.list() return assert(SyncJoin.decode(C.read("koassistant_books.lua"))) end
    function H.answer(id)
        local record = (H.list().records or {})[id]
        if record then return record.value end
        return "not named"
    end

    -- A page of ours: "name = what stands at its end", row by row
    function H.rows(page)
        local out = {}
        for _idx, item in ipairs((page or S.top()).item_table) do
            local right = item.list_row and item.list_row.right
            out[#out + 1] = item.text .. (right and " = " .. right or "")
        end
        return out
    end
    function H.shows(line)
        for _idx, row in ipairs(H.rows()) do
            if row == line then return true end
        end
        S.note("on the page:", table.concat(H.rows(), " | "))
        return false
    end
    function H.openPage()
        S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Sync Between Devices" })
        S.menuTap("What to Sync")
    end
    function H.closePage()
        S.top():onClose()
        S.settle()
    end
    -- The page's last row but one, then "Books…", "Group…" or "Folder…"
    function H.add(what)
        for _idx, item in ipairs(S.top().item_table) do
            if item.text:find("for a Book, Group or Folder…", 1, true) then S.tap(item.text) break end
        end
        S.tap(what)
    end
    function H.pickBook(part)
        H.add("Books…")
        S.tap({ part })
        S.top().onLeftButtonTap()
        S.settle()
        S.tap("Confirm Selection (1)")
    end

    -- KOReader's folder lists: a folder picked with a long press
    function H.choose(name)
        local window = S.top()
        for _idx, item in ipairs(window.item_table) do
            if item.text == name .. "/" then
                window:onMenuHold(item)
                S.settle()
                return S.tap("Choose")
            end
        end
        error("no folder " .. name .. " in: " .. table.concat(S.texts(window), " | "))
    end
    -- KOReader's list of clouds, up to our question
    function H.pickFolder()
        C.account()
        S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Sync Between Devices" })
        S.menuTap({ "^Cloud Folder" })
        S.tap("My Cloud")
        H.choose("KOAssistant")
    end
    return H
end
