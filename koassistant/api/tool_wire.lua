-- Provider-neutral tool-call wiring for the book-tool runner.
--
-- The runner (koassistant/tools/book_tool_runner.lua) is provider-agnostic: it executes tools and
-- drives the agentic loop, but it must NOT know each provider's wire format. This registry holds,
-- per provider, how to serialize one completed tool turn back into the message history — i.e. echo
-- the model's tool-call turn, then append the tool results in the provider's native shape so the
-- provider's buildRequestBody can replay them.
--
-- The other two wire layers live where they naturally belong:
--   * tool DECLARATION  -> each provider's buildRequestBody reads the neutral config.tools
--                          ({ specs = {...}, mode = "auto" }) and emits its own format.
--   * tool-call DETECTION -> each provider's response_parser transformer emits the neutral shape
--                          { _tool_calls = true, calls = {{id,name,args}}, raw_assistant_turn = <native> }.
--
-- Adding a provider = register an adapter here + handle config.tools in its buildRequestBody
-- + detect tool calls in its response_parser transformer.

local json = require("json")

local ToolWire = { adapters = {} }

--- Serialize a tool result to a string, for providers whose tool-result content must be a string
--- (Anthropic, OpenAI). Gemini sends the raw result table instead. JSON keeps it lossless.
function ToolWire.stringifyResult(name, result)
    local ok, encoded = pcall(json.encode, result or {})
    if ok and type(encoded) == "string" then return encoded end
    return tostring(result)
end

-- Gemini: tool turns use parts; the model echo keeps its native parts, and each result becomes a
-- functionResponse part on a "tool" turn (gemini.lua maps the "tool" role to "user").
ToolWire.adapters.gemini = {
    --- @param messages table  the working message list (mutated in place)
    --- @param raw_assistant_turn table  the model's content as returned by the parser
    --- @param executed table  array of { call = {id,name,args}, result = <table> }
    appendToolTurn = function(messages, raw_assistant_turn, executed)
        if raw_assistant_turn and raw_assistant_turn.parts then
            table.insert(messages, {
                role = raw_assistant_turn.role or "model",
                parts = raw_assistant_turn.parts,
            })
        end
        local parts = {}
        for _, item in ipairs(executed or {}) do
            local response = { name = item.call.name, response = item.result }
            if item.call.id then response.id = item.call.id end
            table.insert(parts, { functionResponse = response })
        end
        if #parts > 0 then
            table.insert(messages, { role = "tool", parts = parts })
        end
    end,
}

-- Anthropic: tool turns use content blocks. The assistant echo keeps its native content array
-- (text + tool_use blocks); each result becomes a tool_result block on a user turn, with the
-- result stringified (Anthropic tool_result.content must be a string or content-block array).
ToolWire.adapters.anthropic = {
    appendToolTurn = function(messages, raw_assistant_turn, executed)
        if raw_assistant_turn and raw_assistant_turn.content then
            table.insert(messages, {
                role = raw_assistant_turn.role or "assistant",
                content = raw_assistant_turn.content,
            })
        end
        local blocks = {}
        for _, item in ipairs(executed or {}) do
            table.insert(blocks, {
                type = "tool_result",
                tool_use_id = item.call.id,
                content = ToolWire.stringifyResult(item.call.name, item.result),
            })
        end
        if #blocks > 0 then
            table.insert(messages, { role = "user", content = blocks })
        end
    end,
}

-- Bedrock Converse (PR #113): replay its assistant content blocks verbatim,
-- then send every tool result together in the one user turn Converse wants.
ToolWire.adapters.bedrock = {
    appendToolTurn = function(messages, raw_assistant_turn, executed)
        if raw_assistant_turn and raw_assistant_turn.content then
            table.insert(messages, {
                role = raw_assistant_turn.role or "assistant",
                content = raw_assistant_turn.content,
            })
        end
        local blocks, answered = {}, {}
        for _idx, item in ipairs(executed or {}) do
            if item.call.id then
                table.insert(blocks, {
                    toolResult = {
                        toolUseId = item.call.id,
                        content = { { json = item.result or {} } },
                    },
                })
                answered[item.call.id] = true
            end
        end
        for _idx, block in ipairs(raw_assistant_turn and raw_assistant_turn.content or {}) do
            local tool_use = type(block) == "table" and block.toolUse
            if type(tool_use) == "table" and tool_use.toolUseId and not answered[tool_use.toolUseId] then
                table.insert(blocks, {
                    toolResult = {
                        toolUseId = tool_use.toolUseId,
                        content = { { json = { ok = false, error = "tool call not handled" } } },
                        status = "error",
                    },
                })
            end
        end
        if #blocks > 0 then
            table.insert(messages, { role = "user", content = blocks })
        end
    end,
}

-- OpenAI Responses shape (R3, responses_api_plan.md): the parser hands us the raw
-- output[] array under raw_assistant_turn._responses_output. Echo reasoning /
-- function_call / message / web_search_call items verbatim (a reasoning item must
-- be followed by the item it led to, a web search included; the builder requests
-- the reasoning's encrypted form for stateless replay), then append one
-- function_call_output item per result. The whole turn goes into the history as
-- ONE { _responses_items = {...} } entry that only buildResponsesRequest consumes
-- (endpoint routing is stable across a session).
local function appendResponsesToolTurn(messages, output, executed)
    local items = {}
    for _, item in ipairs(output) do
        if type(item) == "table" and (item.type == "reasoning" or item.type == "function_call"
                or item.type == "message" or item.type == "web_search_call") then
            table.insert(items, item)
        end
    end
    local answered = {}
    for _, ex in ipairs(executed or {}) do
        if ex.call.id then
            table.insert(items, {
                type = "function_call_output",
                call_id = ex.call.id,
                output = ToolWire.stringifyResult(ex.call.name, ex.result),
            })
            answered[ex.call.id] = true
        end
    end
    -- Every echoed function_call must receive an output (same rule as the chat
    -- shape below — the API rejects unanswered calls).
    for _, item in ipairs(output) do
        if type(item) == "table" and item.type == "function_call"
                and item.call_id and not answered[item.call_id] then
            table.insert(items, {
                type = "function_call_output",
                call_id = item.call_id,
                output = "{\"ok\":false,\"error\":\"tool call not handled\"}",
            })
        end
    end
    table.insert(messages, { _responses_items = items })
end

-- OpenAI: the assistant echo is the whole message object (carries tool_calls; content may be
-- nil/empty — buildRequestBody must preserve such turns), then one {role="tool"} message per
-- result, keyed by tool_call_id, with string content. reasoning_details rides along on the
-- echo: OpenRouter's reasoning backends (Anthropic thinking, Gemini thought signatures)
-- require it back verbatim on replayed tool-call turns. reasoning_content rides along too:
-- some servers refuse a replayed tool-call turn without it (each provider's message-copy
-- loop decides whether it goes on the wire: deepseek.lua's always, openai_compatible.lua's
-- for a model known to want it, the capability thinking_back).
ToolWire.adapters.openai = {
    appendToolTurn = function(messages, raw_assistant_turn, executed)
        if raw_assistant_turn and type(raw_assistant_turn._responses_output) == "table" then
            return appendResponsesToolTurn(messages, raw_assistant_turn._responses_output, executed)
        end
        local echoed_calls = nil
        if raw_assistant_turn and raw_assistant_turn.tool_calls then
            echoed_calls = raw_assistant_turn.tool_calls
            table.insert(messages, {
                role = raw_assistant_turn.role or "assistant",
                content = type(raw_assistant_turn.content) == "string"
                    and raw_assistant_turn.content or nil,
                tool_calls = echoed_calls,
                reasoning_details = raw_assistant_turn.reasoning_details,
                reasoning_content = type(raw_assistant_turn.reasoning_content) == "string"
                    and raw_assistant_turn.reasoning_content or nil,
            })
        end
        local answered = {}
        for _, item in ipairs(executed or {}) do
            table.insert(messages, {
                role = "tool",
                tool_call_id = item.call.id,
                content = ToolWire.stringifyResult(item.call.name, item.result),
            })
            if item.call.id then answered[item.call.id] = true end
        end
        -- Every echoed tool_call_id must receive a tool message (OpenAI rejects the request
        -- otherwise). Calls filtered upstream (e.g. web_search sentinels, malformed entries)
        -- get a stub result.
        if type(echoed_calls) == "table" then
            for _, tc in ipairs(echoed_calls) do
                if tc.id and not answered[tc.id] then
                    table.insert(messages, {
                        role = "tool",
                        tool_call_id = tc.id,
                        content = "{\"ok\":false,\"error\":\"tool call not handled\"}",
                    })
                end
            end
        end
    end,
}

-- OpenRouter speaks the OpenAI tool wire format verbatim (it normalizes across backends).
ToolWire.adapters.openrouter = ToolWire.adapters.openai

-- OpenAI Subscription uses the Responses wire through the Codex backend. The
-- handler adapts its mandatory SSE transport for non-streamed gather turns.
ToolWire.adapters.openai_codex = ToolWire.adapters.openai

-- Tools wave 1 (web_search_tool_plan.md rollout): these providers speak the OpenAI
-- chat-completions tool wire verbatim. Each also has a `tools` capability list in
-- koassistant/request/model_constraints.lua (the load-bearing gate — some backends silently ignore the
-- tools param) and a _tool_calls detection branch in its response_parser transformer.
-- xAI note: since 2026-08-14 tool sessions on responses_web_search-capable
-- models ride xAI's Responses endpoint (xai.lua buildResponsesRequest — the
-- openai adapter's _responses_output branch covers the replay); other xai
-- models keep the chat wire below.
ToolWire.adapters.deepseek = ToolWire.adapters.openai
ToolWire.adapters.mistral = ToolWire.adapters.openai
ToolWire.adapters.groq = ToolWire.adapters.openai
ToolWire.adapters.xai = ToolWire.adapters.openai

-- Ollama (probed live on 0.17.7, 2026-08-14): OpenAI tool wire with object-form
-- `arguments` — the raw assistant turn echoes verbatim (object arguments
-- accepted back) and {role="tool", tool_call_id, content} results replay
-- cleanly, so the openai adapter fits unchanged. The capability half of the
-- runner's gate is DERIVED per model from /api/show's capabilities array
-- (fetchDerivedModelCaps) — local model names are user-specific, never curated.
ToolWire.adapters.ollama = ToolWire.adapters.openai

-- qwen: tools wave 2, PROBED live 2026-08-15 on DashScope international
-- (qwen3-max: flat defs, forced tool_choice required/none, two-round replay
-- through this adapter — all green; curated tools list carries membership).
ToolWire.adapters.qwen = ToolWire.adapters.openai

-- kimi: tools wave 2, PROBED live 2026-08-15 (kimi-k2.6 international):
-- forced tool_choice works ONLY with thinking disabled — kimi.lua forces
-- thinking={type="disabled"} + drops temperature on tool sessions (probed:
-- disabled + tool_choice=required → clean function call). OpenAI dialect.
ToolWire.adapters.kimi = ToolWire.adapters.openai

-- fireworks: tools wave 2, PROBED live 2026-08-15 on a keyed account (the
-- model_audit battery's real-runner-spec legs: flat defs accepted, forced
-- tool_choice "required"/"none" both honored, two-round replay through this
-- adapter's encoding green on all six serving ids in the curated list).
-- Plain OpenAI chat dialect; curated `tools` capability list in
-- koassistant/request/model_constraints.lua carries the membership half of the gate.
ToolWire.adapters.fireworks = ToolWire.adapters.openai

-- together: curated 2026-12-08 on a funded key; the batteries' tool legs (flat defs,
-- forced "required"/"none", two-round replay through this adapter's encoding) green
-- on the four listed ids. Membership half: capabilities.together.tools.
ToolWire.adapters.together = ToolWire.adapters.openai

-- Community set (M1): plain OpenAI chat wire, parser key "openai" (shared
-- _tool_calls extraction). The capability half of the runner's gate comes from
-- the derived layer ("Test this provider") or user grants — never curated.
-- NVIDIA (curated 2026-08-20): plain OpenAI chat wire, tool calls probed live.
ToolWire.adapters.nvidia = ToolWire.adapters.openai

ToolWire.adapters.cerebras = ToolWire.adapters.openai
ToolWire.adapters.minimax = ToolWire.adapters.openai
ToolWire.adapters.deepinfra = ToolWire.adapters.openai
ToolWire.adapters.novita = ToolWire.adapters.openai
ToolWire.adapters.hyperbolic = ToolWire.adapters.openai
ToolWire.adapters.nebius = ToolWire.adapters.openai
ToolWire.adapters.chutes = ToolWire.adapters.openai
ToolWire.adapters.featherless = ToolWire.adapters.openai
ToolWire.adapters.vercel = ToolWire.adapters.openai
ToolWire.adapters.trustedrouter = ToolWire.adapters.openai
ToolWire.adapters.quicksilverpro = ToolWire.adapters.openai
ToolWire.adapters.sambanova = ToolWire.adapters.openai
ToolWire.adapters.requesty = ToolWire.adapters.openai
ToolWire.adapters.doubao = ToolWire.adapters.openai
ToolWire.adapters.nanogpt = ToolWire.adapters.openai
ToolWire.adapters.opencode = ToolWire.adapters.openai
ToolWire.adapters.opencode_go = ToolWire.adapters.openai
ToolWire.adapters.a2agent = ToolWire.adapters.openai

-- Custom providers (ids always "custom_<slug>", generated in main.lua) speak the
-- OpenAI chat wire by construction — same dialect as the wave-1 aliases above, and
-- their parser key is "openai" (custom_openai.lua), which already emits the neutral
-- _tool_calls shape. They reach tools only when the user grants the capability in
-- custom_models.lua (the supportsCapability half of the runner's gate).
local function adapterFor(provider)
    if provider == nil then return nil end
    local adapter = ToolWire.adapters[provider]
    if adapter then return adapter end
    if provider:match("^custom_") then return ToolWire.adapters.openai end
    return nil
end

--- Whether a provider can wire tool turns (membership gate for the runner's shouldUse).
function ToolWire.hasAdapter(provider)
    return adapterFor(provider) ~= nil
end

--- What a turn that asks for a lookup says beside it, on any of the wires above: the words
--- for the reader and the model's thinking.
--- @param turn table|nil the parser's raw_assistant_turn
--- @return string words "" for none, string|nil thinking
function ToolWire.wordsOf(turn)
    local words, thinking = {}, {}
    local function add(list, text)
        if type(text) == "string" and text ~= "" then table.insert(list, text) end
    end
    local function read(blocks)
        if type(blocks) == "string" then return add(words, blocks) end
        for _idx, block in ipairs(type(blocks) == "table" and blocks or {}) do
            if type(block) == "table" then
                local bedrock = type(block.reasoningContent) == "table" and block.reasoningContent.reasoningText
                add(thinking, block.thinking)
                add(thinking, type(bedrock) == "table" and bedrock.text)
                add((block.thought == true or block.type == "thinking") and thinking or words, block.text)
            end
        end
    end
    if type(turn) == "table" then
        add(thinking, turn.reasoning_content)
        if type(turn.reasoning_content) ~= "string" then add(thinking, turn.reasoning) end
        read(turn.content)
        read(turn.parts)
        for _idx, item in ipairs(type(turn._responses_output) == "table" and turn._responses_output or {}) do
            if type(item) == "table" and item.type == "message" then read(item.content) end
        end
    end
    return table.concat(words, "\n\n"), #thinking > 0 and table.concat(thinking, "\n\n") or nil
end

--- Append one completed tool turn to the message history in the provider's native shape.
function ToolWire.appendToolTurn(provider, messages, raw_assistant_turn, executed)
    local adapter = adapterFor(provider)
    if adapter and adapter.appendToolTurn then
        adapter.appendToolTurn(messages, raw_assistant_turn, executed)
    end
end

return ToolWire
