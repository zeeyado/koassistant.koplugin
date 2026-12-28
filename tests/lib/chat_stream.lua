--[[
An answer in OpenAI's chat format as the pieces of a stream, in each of the shapes a provider was
seen to send a lookup in (nine providers, 2026-12-28; the words here are made up). The window that
shows an answer and Test Model have to read every one of them, and read it alike.

    local ChatStream = require("chat_stream")
    local body = ChatStream.of({ content = "..", reasoning_content = "..", tool_calls = { .. } }, "tool_calls", "whole")

The message is a whole answer's own: its thinking under either name, its content a text or
Mistral's parts.
]]

local json = require("json")

local ChatStream = {}

--   arguments  how many pieces a call's arguments come in (1 = with its name)
--   thinking   where the thinking stands, if not where the message has it
--   usage      "apart" = in a last piece with no choices, "with" = with the closing piece
ChatStream.SHAPES = {
    -- OpenCode Zen, Fireworks, Together, A2Agent
    pieces = { arguments = 5, usage = "apart" },
    -- Groq
    whole = { arguments = 1, thinking = "reasoning", usage = "with" },
    -- NanoGPT: no usage at all
    details = { arguments = 1, thinking = "details" },
    -- OpenRouter: lines that are no event between the pieces, and two pieces that close
    comments = { arguments = 9, thinking = "details", usage = "with", comments = true, closes_twice = true },
    -- Mistral: every call in one piece, which closes the answer too
    parts = { arguments = 1, thinking = "parts", usage = "with", one_piece = true },
}

-- A text in about `count` pieces, no character cut in two
local function cut(text, count)
    local pieces, from, size = {}, 1, math.max(1, math.ceil(#text / count))
    while from <= #text do
        local to = math.min(from + size - 1, #text)
        while to < #text and text:byte(to + 1) >= 0x80 and text:byte(to + 1) < 0xC0 do to = to + 1 end
        pieces[#pieces + 1] = text:sub(from, to)
        from = to + 1
    end
    return pieces
end

local THINKING = {
    reasoning = function(piece) return { reasoning = piece } end,
    details = function(piece)
        return { reasoning = piece, reasoning_details = { { type = "reasoning.text", index = 0, text = piece } } }
    end,
    parts = function(piece)
        return { content = { { type = "thinking", thinking = { { type = "text", text = piece } } } } }
    end,
}

--- @param message table  a whole answer's message
--- @param finish string  its finish reason
--- @param shape string|nil  a name of SHAPES ("pieces")
--- @return string  the body of the stream
function ChatStream.of(message, finish, shape)
    local how, lines = ChatStream.SHAPES[shape or "pieces"], {}
    -- `delta` as JSON: what a provider sends empty is an object, and a null is written out
    local function add(delta, closing, usage)
        if how.comments and #lines % 3 == 0 then lines[#lines + 1] = ": still at work\n\n" end
        lines[#lines + 1] = string.format('data: {"id":"chunk","object":"chat.completion.chunk","choices":[{"index":0,'
            .. '"delta":%s,"logprobs":null,"finish_reason":%s}],"usage":%s}\n\n', delta,
            closing and json.encode(closing) or "null", usage or "null")
    end
    add('{"role":"assistant","content":""}')
    for _idx, name in ipairs({ "reasoning_content", "reasoning" }) do
        for _i, piece in ipairs(type(message[name]) == "string" and cut(message[name], 3) or {}) do
            add(json.encode(how.thinking and THINKING[how.thinking](piece) or { [name] = piece }))
        end
    end
    if type(message.content) == "table" then
        for _idx, part in ipairs(message.content) do add(json.encode({ content = { part } })) end
    else
        for _idx, piece in ipairs(cut(message.content or "", 3)) do add(json.encode({ content = piece })) end
    end

    local USAGE = '{"prompt_tokens":9,"completion_tokens":4}'
    local heads = {}
    for i, call in ipairs(message.tool_calls or {}) do
        local written = call["function"].arguments
        local whole = how.arguments == 1
        heads[i] = json.encode({ index = i - 1, id = call.id, type = "function",
            ["function"] = { name = call["function"].name, arguments = whole and written or "" } })
        if not how.one_piece then
            add('{"content":null,"tool_calls":[' .. heads[i] .. "]}")
            for _i, piece in ipairs(not whole and cut(written, how.arguments) or {}) do
                add(json.encode({ tool_calls = { { index = i - 1, ["function"] = { arguments = piece } } } }))
            end
        end
    end
    local last = how.one_piece and #heads > 0 and '{"tool_calls":[' .. table.concat(heads, ",") .. "]}" or "{}"
    if how.closes_twice then add("{}", finish) end
    add(last, finish, how.usage == "with" and USAGE or nil)
    if how.usage == "apart" then lines[#lines + 1] = 'data: {"id":"chunk","choices":[],"usage":' .. USAGE .. "}\n\n" end
    lines[#lines + 1] = "data: [DONE]\n\n"
    return table.concat(lines)
end

return ChatStream
