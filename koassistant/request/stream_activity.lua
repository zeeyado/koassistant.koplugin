--[[
What a model does while no words of its answer come (B903): its thinking, its
searches on the web and in the open text, the wait. The streaming window shows it under the words
that are there so far, drawn so that nobody takes it for the answer, and the
answer's next words take it away. Pure: no widget and no setting is read here.

What is shown has two parts, each at a place of its own, so that the page
stands still while one of them grows:
  - the searches since the last words: a heading, a line for each query, the
    sites found; for the open text (B1073) a line for each lookup, with what
    came of it;
  - under them the newest stretch of thinking. A search ends a stretch. A
    short one stays, to be read while the search runs (a model that hands over
    the summary of a stretch when it ends would show none otherwise); a long
    one goes, or the search would stand a page away from what the window shows.

Under spoiler protection the thinking stays off the screen (`hidden`): a model
asks itself what it must not give away ("should I mention that the brother did
it?"). The window says that the model thinks, why the text is not there and
that a tap shows it, for that request alone. Show Reasoning has it afterwards,
as always.
]]

local Constants = require("koassistant.core.constants")
local _ = require("koassistant.core.gettext")

local StreamActivity = {}
StreamActivity.__index = StreamActivity

-- Bytes of a finished stretch that may stay beside a search: about twelve
-- lines, half a page of a small reader
StreamActivity.KEPT = 800

--- @param opts table|nil { emoji = the search's icon before its heading,
---   hidden = the thinking stays off the screen }
function StreamActivity.new(opts)
    opts = opts or {}
    return setmetatable({
        emoji = opts.emoji,
        hidden = opts.hidden and true or false,
        searching = false,      -- a search began since the last words
        thinking = false,       -- a stretch of thinking is arriving
        counted = false,        -- a model says how much it thinks, not what
        thought = nil,          -- the newest stretch, in pieces
        queries = {},
        typed = nil,            -- a query that is still arriving
        found = nil,            -- the line with the sites found
        looking = false,        -- a lookup in the open text began since the last words
        lookups = {},           -- what was looked up there, a line each
        rev = 0,                -- one more for everything the window shows differently
    }, StreamActivity)
end

function StreamActivity:_changed()
    self.rev = self.rev + 1
end

--- A piece of the model's thinking.
--- @return boolean whether a new stretch begins with it
function StreamActivity:think(text)
    local begins = not self.thinking
    if begins then
        self.thinking, self.thought = true, {}
    end
    table.insert(self.thought, text)
    if begins or not self.hidden then self:_changed() end
    return begins
end

--- The model says that it thinks, and nothing of what (Anthropic's running count).
function StreamActivity:counts()
    self.counted = true
end

-- A search ends the stretch of thinking before it.
local function endStretch(self)
    if not self.thinking then return end
    self.thinking = false
    if self.hidden or #table.concat(self.thought) > StreamActivity.KEPT then self.thought = nil end
end

--- A search begins (or gives another sign that it runs).
function StreamActivity:search()
    endStretch(self)
    self.searching = true
    self:_changed()
end

--- The model looks something up in the open text (once more, or for the first time).
function StreamActivity:lookUp()
    endStretch(self)
    self.looking = true
    self:_changed()
end

--- One lookup that is done, in the reader's words.
function StreamActivity:lookedUp(line)
    table.insert(self.lookups, line)
    self:_changed()
end

--- A query, whole.
function StreamActivity:query(text)
    if type(text) ~= "string" or text == "" then return end
    table.insert(self.queries, text)
    self:_changed()
end

--- The line with the sites a search has found so far.
function StreamActivity:sites(line)
    if line ~= self.found then
        self.found = line
        self:_changed()
    end
end

--- The queries an event names. Each provider has its own events for them, and
--- none is part of the answer:
--- * Anthropic streams a query as pieces of JSON on the block of the search:
---   shown once its closing quote is there, final when the block ends;
--- * OpenAI's finished web_search_call item, Perplexity's search_queries event
---   and DeepSeek's call_started event carry theirs whole.
--- @param event table parsed JSON event
--- @return boolean whether the event changed what is shown
function StreamActivity:readQueries(event)
    if type(event) ~= "table" then return false end
    local before = self.rev
    local block = event.content_block
    if event.type == "content_block_start" and type(block) == "table"
            and block.type == "server_tool_use" and block.name == "web_search" then
        self._block, self._pieces = event.index, {}
    elseif self._block and event.index == self._block then
        local delta = event.delta
        if event.type == "content_block_delta" and type(delta) == "table"
                and delta.type == "input_json_delta" and type(delta.partial_json) == "string" then
            table.insert(self._pieces, delta.partial_json)
            local query = table.concat(self._pieces):match('"query"%s*:%s*"(.-)"%s*[,}]')
            if query and query ~= "" and query ~= self.typed then
                self.typed = query
                self:_changed()
            end
        elseif event.type == "content_block_stop" then
            self:query(self.typed)
            self.typed, self._block, self._pieces = nil, nil, nil
        end
    end

    local item = event.item
    if event.type == "response.output_item.done" and type(item) == "table"
            and item.type == "web_search_call" and type(item.action) == "table" then
        self:query(item.action.query)
    end
    if event.type == "response.reasoning.search_queries" and type(event.queries) == "table" then
        for _idx, query in ipairs(event.queries) do self:query(query) end
    end
    local choice = type(event.choices) == "table" and event.choices[1]
    local call = type(choice) == "table" and choice.server_tool_event
    if type(call) == "table" and call.type == "call_started" and type(call.call) == "table"
            and type(call.call.action) == "table" and type(call.call.action.queries) == "table" then
        for _idx, query in ipairs(call.call.action.queries) do self:query(query) end
    end
    return self.rev ~= before
end

--- Words of the answer: what stood under them goes.
--- @return boolean whether anything did
function StreamActivity:words()
    local stood = self.searching or self.looking or self.thought ~= nil
    self.searching, self.thinking, self.counted, self.thought = false, false, false, nil
    self.queries, self.typed, self.found = {}, nil, nil
    self.looking, self.lookups = false, {}
    if stood then self:_changed() end
    return stood
end

--- Whether the model does something else than write since its last words.
function StreamActivity:busy()
    return self.searching or self.looking or self.thinking or self.counted
end

--- Whether the model thinks at this moment and the window does not show it.
function StreamActivity:withheld()
    return self.hidden and self.thinking
end

--- Shows the thinking from here on, or keeps it off the screen again.
function StreamActivity:hide(hidden)
    self.hidden = hidden and true or false
    self:_changed()
end

--- The thinking that may be shown now, nil for none.
function StreamActivity:thoughts()
    if self.hidden or not self.thought then return nil end
    local text = table.concat(self.thought):gsub("^%s+", "")
    return text ~= "" and text or nil
end

--- What stands under the answer's words, in its order.
--- @param waiting string|nil the waiting line as it stands
--- @param note string|nil a sentence under it
--- @return table list of { kind = "search"|"thinking"|"waiting", head = its first
---   line, text = the rest ("" for none) }
function StreamActivity:pieces(waiting, note)
    local pieces = {}
    if self.looking then
        local none = #self.lookups == 0
        pieces[1] = { kind = "search",
            head = Constants.getEmojiText("🔍", none and _("Searching the text…") or _("Searching the text:"), self.emoji),
            text = none and "" or "• " .. table.concat(self.lookups, "\n• ") }
    end
    if self.searching then
        local lines, seen = {}, {}
        for _idx, query in ipairs(self.queries) do
            if not seen[query] then
                seen[query] = true
                lines[#lines + 1] = "• " .. query
            end
        end
        if self.typed and not seen[self.typed] then lines[#lines + 1] = "• " .. self.typed end
        local head = #lines > 0 and _("Searching the web:") or _("Searching the web...")
        lines[#lines + 1] = self.found
        pieces[#pieces + 1] = { kind = "search", head = Constants.getEmojiText("🔍", head, self.emoji),
            text = table.concat(lines, "\n") }
    end
    local thoughts = self:thoughts()
    if thoughts then
        pieces[#pieces + 1] = { kind = "thinking", head = _("Thinking:"), text = thoughts }
    end
    if waiting then
        pieces[#pieces + 1] = { kind = "waiting", head = waiting, text = note or "" }
    end
    return pieces
end

--- The words of the answer so far with those pieces under them, as plain text.
function StreamActivity.plain(answer, pieces)
    local parts = {}
    if answer ~= "" then parts[1] = answer end
    for _idx, piece in ipairs(pieces) do
        parts[#parts + 1] = piece.head
            .. (piece.text ~= "" and ((piece.kind == "waiting" and "\n\n" or "\n") .. piece.text) or "")
    end
    return table.concat(parts, "\n\n")
end

return StreamActivity
