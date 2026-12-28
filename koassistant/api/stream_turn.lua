--[[
A model's turn that arrives in pieces, put together again as the answer its
provider would have sent whole (B1073). A request that carries our lookup tools
streams like any other: the words go to the window as they come, and a lookup
the model asks for is collected here, because on most wires it arrives in pieces
of its arguments, and what has to be handed back with its result (the thinking's
signature, the call's id) comes in events of its own.

What comes out has gone through the provider's own parser (response_parser.lua),
so a lookup from a stream and one from a whole answer have the same neutral shape
and are sent back the same way (tool_wire.lua). Which wire it is is told from the
events, never from the provider's name: one handler may speak two, and a gateway
hands on what it got.

How a stream's lines are read stands here too (dataOf, eventOf, errorOf), for the
window that reads them as they come and for Test Model, which has them all at once.

Pure: no request, no screen.
]]

local json = require("json")

local StreamTurn = {}
StreamTurn.__index = StreamTurn

function StreamTurn.new()
    return setmetatable({}, StreamTurn)
end

-- KOReader's JSON decoder hands a null over as a function
local function given(value)
    if type(value) == "function" then return nil end
    return value
end

local function text(value)
    return type(value) == "string" and value or nil
end

local function filled(value)
    return type(value) == "string" and value ~= "" and value or nil
end

-- (an emoji sent as an escape pair may be split between two pieces)
local function joined(pieces)
    if not pieces then return nil end
    return require("koassistant.request.scope_resolver").joinSurrogates(table.concat(pieces))
end

local function copied(source)
    local copy = {}
    for key, value in pairs(source) do copy[key] = value end
    return copy
end

-- A call's arguments, whole: an object, or the text of one. Cut off in the
-- middle they are none (a provider refuses the turn that hands broken JSON back).
local function arguments(written)
    local ok, decoded = pcall(json.decode, written)
    if ok and type(decoded) == "table" then return decoded, written end
    return {}, "{}"
end

-- == Chat completions: choices[1].delta ==

-- The call a piece belongs to. Its index says so; a host that sends none goes on
-- with the last call, and one that numbers every call 0 tells them apart by id.
local function chatCall(self, piece)
    local index, id = given(piece.index), filled(piece.id)
    local named = type(piece["function"]) == "table" and filled(piece["function"].name)
    local call
    if type(index) == "number" then
        call = self.by_index[index]
    elseif id then
        for _idx, known in ipairs(self.calls) do
            if known.id == id then call = known end
        end
    else
        call = self.calls[#self.calls]
        if call and named and call["function"].name then call = nil end
    end
    if call and id and call.id and call.id ~= id then call = nil end
    if not call then
        call = { type = "function", ["function"] = {}, pieces = {} }
        table.insert(self.calls, call)
    end
    if type(index) == "number" then self.by_index[index] = call end
    return call
end

local function takeChat(self, event)
    local choice = event.choices[1]
    local delta = type(choice) == "table" and choice.delta
    if type(choice) == "table" and filled(choice.finish_reason) then self.finish = choice.finish_reason end
    if type(delta) ~= "table" then return end
    self.wire = "openai"
    self.said, self.thought, self.reasons = self.said or {}, self.thought or {}, self.reasons or {}
    self.calls, self.by_index = self.calls or {}, self.by_index or {}

    if text(delta.content) then
        table.insert(self.said, delta.content)
    elseif type(delta.content) == "table" then
        for _idx, part in ipairs(delta.content) do
            if type(part) == "table" and part.type ~= "thinking" and text(part.text) then
                table.insert(self.said, part.text)
            end
        end
    end
    if text(delta.reasoning_content) then table.insert(self.thought, delta.reasoning_content) end
    -- (a gateway's own list, sent back as it came: what one text was cut into
    -- becomes one again)
    if type(delta.reasoning_details) == "table" then
        for _idx, detail in ipairs(delta.reasoning_details) do
            local last = self.reasons[#self.reasons]
            local field = type(detail) == "table"
                and (detail.type == "reasoning.text" and "text" or detail.type == "reasoning.summary" and "summary")
            if field and last and last.type == detail.type and given(last.index) == given(detail.index) then
                last[field] = (text(last[field]) or "") .. (text(detail[field]) or "")
                for key, value in pairs(detail) do
                    if key ~= field and given(value) ~= nil and given(last[key]) == nil then last[key] = value end
                end
            elseif type(detail) == "table" then
                table.insert(self.reasons, copied(detail))
            end
        end
    end
    if type(delta.tool_calls) == "table" then
        for _idx, piece in ipairs(delta.tool_calls) do
            if type(piece) == "table" then
                local call = chatCall(self, piece)
                local fn = type(piece["function"]) == "table" and piece["function"] or {}
                call.id = call.id or filled(piece.id)
                call["function"].name = call["function"].name or filled(fn.name)
                if text(fn.arguments) then
                    table.insert(call.pieces, fn.arguments)
                elseif type(fn.arguments) == "table" then
                    call.pieces = { json.encode(fn.arguments) }
                end
                -- what a host puts beside a call belongs to it (Google's
                -- signature on its OpenAI-shaped address)
                for key, value in pairs(piece) do
                    if key ~= "index" and key ~= "id" and key ~= "type" and key ~= "function"
                            and given(value) ~= nil then
                        call[key] = value
                    end
                end
                self.called = true
            end
        end
    end
end

local function wholeChat(self)
    local calls = {}
    for _idx, call in ipairs(self.calls) do
        local whole = copied(call)
        local written = table.concat(call.pieces)
        whole.pieces = nil
        whole["function"] = {
            name = call["function"].name,
            arguments = select(2, arguments(written ~= "" and written or "{}")),
        }
        if whole["function"].name then table.insert(calls, whole) end
    end
    return { choices = { {
        finish_reason = self.finish,
        message = {
            role = "assistant",
            content = #self.said > 0 and joined(self.said) or nil,
            reasoning_content = #self.thought > 0 and joined(self.thought) or nil,
            reasoning_details = #self.reasons > 0 and self.reasons or nil,
            tool_calls = calls,
        },
    } } }
end

-- == Anthropic: blocks by index, each opened, added to and closed ==

local function takeClaude(self, event)
    self.wire = "anthropic"
    self.blocks, self.order = self.blocks or {}, self.order or {}
    local index = given(event.index)
    if event.type == "content_block_start" and type(event.content_block) == "table" and index then
        local entry = { block = copied(event.content_block), said = {}, thought = {}, written = {} }
        if text(entry.block.text) then table.insert(entry.said, entry.block.text) end
        if text(entry.block.thinking) then table.insert(entry.thought, entry.block.thinking) end
        self.blocks[index] = entry
        table.insert(self.order, entry)
        if entry.block.type == "tool_use" then self.called = true end
        return
    end
    local delta = event.delta
    if type(delta) ~= "table" then return end
    if event.type == "message_delta" then
        self.finish = filled(delta.stop_reason) or self.finish
        return
    end
    local entry = event.type == "content_block_delta" and self.blocks[index]
    if not entry then return end
    if text(delta.text) then table.insert(entry.said, delta.text) end
    if text(delta.thinking) then table.insert(entry.thought, delta.thinking) end
    if text(delta.partial_json) then table.insert(entry.written, delta.partial_json) end
    if text(delta.signature) then entry.block.signature = delta.signature end
    if type(delta.citation) == "table" then
        -- (a list of its own: the one that opened the block stays as it came)
        local citations = {}
        for _idx, known in ipairs(type(entry.block.citations) == "table" and entry.block.citations or {}) do
            table.insert(citations, known)
        end
        table.insert(citations, delta.citation)
        entry.block.citations = citations
    end
end

local function wholeClaude(self)
    local content = {}
    for _idx, entry in ipairs(self.order) do
        local block = copied(entry.block)
        if block.type == "text" then block.text = joined(entry.said) end
        if block.type == "thinking" then block.thinking = joined(entry.thought) end
        if #entry.written > 0 then
            block.input = arguments(table.concat(entry.written))
        end
        -- (an empty text is refused when it is handed back)
        if block.type ~= "text" or block.text ~= "" then table.insert(content, block) end
    end
    return { type = "message", role = "assistant", content = content, stop_reason = self.finish }
end

-- == OpenAI's Responses: finished items, and the whole answer at the end ==

local function takeResponses(self, event)
    self.wire = "openai_responses"
    self.items = self.items or {}
    if event.type == "response.output_item.done" and type(event.item) == "table" then
        table.insert(self.items, {
            item = event.item, output_index = given(event.output_index), sequence = #self.items + 1,
        })
        if event.item.type == "function_call" then self.called = true end
    elseif (event.type == "response.completed" or event.type == "response.incomplete")
            and type(event.response) == "table" then
        self.terminal = event.response
        for _idx, item in ipairs(type(event.response.output) == "table" and event.response.output or {}) do
            if type(item) == "table" and item.type == "function_call" then self.called = true end
        end
    end
end

local function wholeResponses(self)
    local whole = copied(self.terminal or {})
    whole.output = require("koassistant.api.response_parser").mergeResponsesOutput(self.items,
        type(whole.output) == "table" and whole.output or nil)
    return whole
end

-- == Gemini: parts in their order, a call always whole ==

-- Words alone: a part with a signature, a call or a picture is handed back as it
-- came, and never joined to another.
local function plainWords(part)
    if not text(part.text) then return false end
    for key, value in pairs(part) do
        if key ~= "text" and key ~= "thought" and given(value) ~= nil then return false end
    end
    return true
end

local function takeGemini(self, event)
    local candidate = event.candidates[1]
    if type(candidate) ~= "table" then return end
    self.wire = "gemini"
    self.parts = self.parts or {}
    self.finish = filled(candidate.finishReason) or self.finish
    local parts = type(candidate.content) == "table" and candidate.content.parts
    if type(parts) ~= "table" then return end
    for _idx, part in ipairs(parts) do
        if type(part) == "table" then
            local last = self.parts[#self.parts]
            local words, thought = plainWords(part), part.thought == true
            if words and last and last.words and last.thought == thought then
                table.insert(last.words, part.text)
            else
                table.insert(self.parts, { part = part, thought = thought, words = words and { part.text } or nil })
            end
            if type(part.functionCall) == "table" or type(part.function_call) == "table" then self.called = true end
        end
    end
end

local function wholeGemini(self)
    local parts = {}
    for _idx, entry in ipairs(self.parts) do
        if not entry.words then
            table.insert(parts, entry.part)
        else
            local words = joined(entry.words)
            if words ~= "" then table.insert(parts, { text = words, thought = entry.thought or nil }) end
        end
    end
    return { candidates = { { content = { role = "model", parts = parts }, finishReason = self.finish } } }
end

-- == Ollama: a message a line, a call always whole ==

local function takeOllama(self, event)
    self.wire = "ollama"
    self.said, self.thought, self.calls = self.said or {}, self.thought or {}, self.calls or {}
    local message = event.message
    if text(message.content) then table.insert(self.said, message.content) end
    if text(message.thinking) then table.insert(self.thought, message.thinking) end
    for _idx, call in ipairs(type(message.tool_calls) == "table" and message.tool_calls or {}) do
        table.insert(self.calls, call)
        self.called = true
    end
end

local function wholeOllama(self)
    return { done = true, message = {
        role = "assistant",
        content = joined(self.said),
        thinking = #self.thought > 0 and joined(self.thought) or nil,
        tool_calls = self.calls,
    } }
end

local WHOLE = {
    openai = wholeChat,
    anthropic = wholeClaude,
    openai_responses = wholeResponses,
    gemini = wholeGemini,
    ollama = wholeOllama,
}

--- One event of the stream, decoded.
function StreamTurn:take(event)
    if type(event) ~= "table" then return end
    local kind = text(event.type)
    if kind and kind:sub(1, 9) == "response." then
        takeResponses(self, event)
    elseif type(event.choices) == "table" then
        takeChat(self, event)
    elseif type(event.candidates) == "table" then
        takeGemini(self, event)
    elseif kind and (kind:sub(1, 14) == "content_block_" or kind == "message_delta") then
        takeClaude(self, event)
    elseif not kind and type(event.message) == "table" then
        takeOllama(self, event)
    end
end

--- The answer as its provider would have sent it whole, and the name of the parser
--- that reads it (ResponseParser:parseResponse). nil where no event had a shape we know.
--- @return table|nil whole, string|nil wire
function StreamTurn:whole()
    if not self.wire then return nil end
    return WHOLE[self.wire](self), self.wire
end

--- What the model asks to look up, in the shape a whole answer gives it:
--- { _tool_calls = true, calls = {{ id, name, args }}, raw_assistant_turn }.
--- nil when it asks for nothing: its words are the answer then.
function StreamTurn:asks()
    if not self.called then return nil end
    local ok, turn = require("koassistant.api.response_parser"):parseResponse(self:whole())
    if ok and type(turn) == "table" and turn._tool_calls == true then return turn end
    return nil
end

-- == A stream's lines ==

--- What a line carries behind its "data:", or nil for any other line.
function StreamTurn.dataOf(line)
    if line:sub(1, 5) ~= "data:" then return nil end
    return line:sub(6):match("^%s*(.-)%s*$")
end

--- An event, decoded and without its nulls, or nil where it cannot be read.
function StreamTurn.eventOf(written)
    local ok, event = pcall(json.decode, written)
    if not ok or type(event) ~= "table" then return nil end
    return require("koassistant.api.response_parser").withoutNulls(event)
end

--- What an event says went wrong, or nil: an "error" of its own (most providers), the
--- flat event of OpenAI's Responses ({ type = "error", code, message }), or a request that
--- failed there with its answer half made.
function StreamTurn.errorOf(event)
    local err = event.error
    if err then
        if type(err) ~= "table" then return tostring(err) end
        return text(err.message) or text(err.type) or json.encode(err)
    end
    if event.type == "error" then return text(event.message) or text(event.code) end
    if event.type == "response.failed" and type(event.response) == "table"
            and type(event.response.error) == "table" then
        return text(event.response.error.message) or text(event.response.error.code) or "Request failed"
    end
    return nil
end

--- A stream that is there whole, read as its window reads it line by line
--- (StreamHandler: tests/unit/test_stream_rounds.lua gives both the same streams).
--- @param body string
--- @return table turn
--- @return string|nil err  what an event says went wrong; nothing behind it counts
function StreamTurn.read(body)
    local turn = StreamTurn.new()
    for line in body:gmatch("([^\r\n]*)[\r\n]") do
        local data = StreamTurn.dataOf(line)
        if data == "[DONE]" then break end
        local event = (data or line:sub(1, 1) == "{") and StreamTurn.eventOf(data or line)
        if event then
            local err = StreamTurn.errorOf(event)
            if err then return turn, err end
            turn:take(event)
        end
    end
    return turn
end

return StreamTurn
