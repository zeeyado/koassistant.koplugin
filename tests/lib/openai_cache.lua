-- What OpenAI's prompt cache reads back of a request, by its documented rules
-- (developers.openai.com, "Prompt caching", as of 2026-12-28), for bodies as
-- koassistant/api/openai.lua builds them for either of its two APIs. For GPT-5.6 and later; the
-- models before them keep a request at places of their own choice.
--
--   local cache = OpenAICache.new()
--   local got = cache:send(body)     -- the requests in the order they are sent
--   got.marks    how many marks of ours it has
--   got.blocks   how many blocks it has: the tools, the system text, the messages' own
--   got.read     how many of them are read back, from the first on (0 = none)
--   got.upto     the text of the last one read ("" = it has none, nil = nothing is read)
--   got.written  how many of them are kept for a later request (0 = nothing is written)
--
-- The rules. A request is kept at the end of its latest user message or tool answer, at the end of
-- its opening developer messages (the page names that place only among those looked at; bills of
-- 2026-12-28 show it kept), and at the latest three marks of ours; with `prompt_cache_options.mode`
-- = "explicit" at the latest four marks alone, so with none it is not kept at all. What was kept
-- is looked for at the marks of the new request (its first 2 and its latest 50), and but for that
-- mode at the ends of its latest 21 such messages and of its opening developer messages. Requests
-- with different `prompt_cache_key`s read nothing of each other's (OpenRouter makes one of its
-- `session_id`, bills of 2026-12-28). Another effort of the reasoning
-- changes the start of everything; `tool_choice` changes nothing. A text is the same as a list that
-- holds only it. From GPT-6.2 on `instructions` stand after the input and are never kept. Left
-- out, since no test of ours turns on them: the thirty minutes an entry lives and the shortest
-- start that is kept (1,024 tokens).

local OpenAICache = {}
OpenAICache.__index = OpenAICache

-- A table as one line of text, its keys in order, without the marks
local function said(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys, parts = {}, {}
    for k in pairs(v) do
        if k ~= "prompt_cache_breakpoint" then keys[#keys + 1] = k end
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for i, k in ipairs(keys) do parts[i] = tostring(k) .. "=" .. said(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
end

-- Whether a model puts `instructions` after the input: "gpt-6.2-sol" does, "gpt-6-luna" does not
local function instructionsLast(model)
    local major, minor = tostring(model):match("gpt%-(%d+)%.?(%d*)")
    major, minor = tonumber(major) or 0, tonumber(minor) or 0
    return major > 6 or major == 6 and minor >= 2
end

-- The request as one row of blocks. `upto` = everything from the request's start to the block's
-- end, which is what an entry is found by; `ends` = an eligible message ends here.
local function rowOf(body)
    local effort = body.reasoning_effort or body.reasoning and body.reasoning.effort
    local row, before = {}, { tostring(body.model), tostring(body.prompt_cache_key or body.session_id), tostring(effort) }
    local kinds = {}
    local function put(kind, block, text, marked)
        before[#before + 1] = kind .. said(block)
        row[#row + 1] = { text = text or "", marked = marked, upto = table.concat(before, "\1") }
        kinds[#row] = kind
    end
    for _idx, tool in ipairs(body.tools or {}) do put("tools", tool) end
    if body.instructions and not instructionsLast(body.model) then put("developer", body.instructions, body.instructions) end
    for _idx, item in ipairs(body.input or body.messages) do
        local role = item.role == "system" and "developer" or item.role
        if item.type == "function_call_output" or role == "tool" then
            put("answer", item, item.output or item.content)
        elseif not role or item.tool_calls then
            put("call", item)
        else
            local content = item.content
            if type(content) == "string" then content = { { text = content } } end
            before[#before + 1] = "\2" .. role
            for i, block in ipairs(content) do
                -- ("input_text" and "text" are one thing, and so is a bare text)
                put(role, block.text or block, block.text, block.prompt_cache_breakpoint ~= nil)
                kinds[#row] = i == #content and role or "inside"
            end
        end
    end
    local opening = true
    for i, block in ipairs(row) do
        local kind, next_kind = kinds[i], kinds[i + 1]
        if kind ~= "developer" and kind ~= "tools" then opening = false end
        block.ends = kind == "user" or kind == "answer" and next_kind ~= "answer"
            or kind == "developer" and opening and next_kind ~= "developer"
        block.opening = kind == "developer" and block.ends
    end
    return row
end

function OpenAICache.new()
    return setmetatable({ kept = {} }, OpenAICache)
end

function OpenAICache:send(body)
    local row, explicit = rowOf(body), body.prompt_cache_options and body.prompt_cache_options.mode == "explicit"
    local marked, ends, look, keep = {}, {}, {}, {}
    for i, block in ipairs(row) do
        if block.marked then marked[#marked + 1] = i end
        if block.ends then ends[#ends + 1] = i end
        if block.opening and not explicit then look[i], keep[i] = true, true end
    end
    for n, i in ipairs(marked) do
        if n <= 2 or n > #marked - 50 then look[i] = true end
        if n > #marked - (explicit and 4 or 3) then keep[i] = true end
    end
    if not explicit then
        for n = math.max(1, #ends - 20), #ends do look[ends[n]] = true end
        if #ends > 0 then keep[ends[#ends]] = true end
    end
    local got = { marks = #marked, blocks = #row, read = 0, written = 0 }
    for i = #row, 1, -1 do
        if look[i] and self.kept[row[i].upto] then
            got.read, got.upto = i, row[i].text
            break
        end
    end
    for i in pairs(keep) do
        self.kept[row[i].upto] = true
        if i > got.read then got.written = math.max(got.written, i - got.read) end
    end
    return got
end

return OpenAICache
