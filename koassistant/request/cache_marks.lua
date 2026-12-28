--[[--
The marks that say how far a provider is to keep a request, so that the next one reads that much
back at a small price (its prompt cache).

Most providers need none: they know by themselves how much of a request they have just read.
Claude, and OpenAI's models from GPT-5.6 on, read back only what was kept up to a mark. One mark
stands at the end of each request without a word of ours, and that is the wrong place for a chat
about a text, whose requests end with lines of one send alone (the reader's place, the answer's
language, what there is to look up). So a request gets two more kinds:

 - at the end of the message the chat itself ends with (`chat_end`, BookToolRunner.queryWith),
   where lines of ours follow it: the next message reads the conversation back (B1154);
 - in a text of the work that goes along with every question about it (`stays`,
   MessageHistory.wireMessages): the next question about it, a chat of its own as often as not,
   begins with the same words. A text up to the reader's place grows at its end, so it is cut at
   every STEP, at a line's end, and what was kept of it is found while it grows.

An answer that is saved as a result has no later request that begins with its question (`one_shot`,
B728), and keeping costs more than reading: of such a request the system text alone is kept, which
the next step of a chain begins with.

A body builder makes one object for a request, asks it for the content of the system text and of
each message that stays, tells it which built message the chat ends with, and closes it once the
list is whole:

    local marks = CacheMarks.new("openai", "input_text", one_shot)   -- nil for the kind: it does nothing
    content = marks:system(text)
    content = marks:staying(msg) or Pictures.content(msg, ...)
    marks:chatEnd(msg, built)
    marks:close(list)

Pure. The rules by which each provider reads back, as code for tests: tests/lib/claude_cache.lua,
tests/lib/openai_cache.lua.

@module koassistant.request.cache_marks
]]

local CacheMarks = {}
CacheMarks.__index = CacheMarks

-- What comes after the last whole step is paid for again by the next question of a reader who has
-- read on. Smaller costs nothing, but what was kept is looked for twenty (Claude) or fifty (OpenAI)
-- steps back and no further: far more than is read while it is kept (five and thirty minutes).
local STEP = 10000

-- `last` = how many of a long text's blocks have a mark, from its end. Claude takes four marks in
-- a request and finds what was kept at a block before a mark too (twenty places back). OpenAI
-- keeps the latest three and looks at the marks alone, at the latest fifty: each of these has one.
local KINDS = {
    claude = { field = "cache_control", mark = { type = "ephemeral" }, last = 2 },
    openai = { field = "prompt_cache_breakpoint", mark = { mode = "explicit" }, last = 50 },
}

--- @param kind string|nil  "claude" or "openai" (the shape of the mark); nil or false = no marks
--- @param block_type string|nil  what a block of text is called on this wire ("text")
--- @param one_shot boolean|nil  no later request begins with this one's messages
function CacheMarks.new(kind, block_type, one_shot)
    return setmetatable({ kind = kind and KINDS[kind] or nil, block_type = block_type or "text", one_shot = one_shot, count = 0 }, CacheMarks)
end

function CacheMarks:put(block)
    local mark = {}
    for k, v in pairs(self.kind.mark) do mark[k] = v end
    block[self.kind.field] = mark
    self.count = self.count + 1
end

--- The content of the message that holds the system text.
function CacheMarks:system(text)
    if not (self.kind and self.one_shot) then return text end
    local block = { type = self.block_type, text = text }
    self:put(block)
    return { block }
end

--- The content of a message whose text stays, cut into blocks with their marks.
--- @return table|nil  nil = its content is as any other message's
function CacheMarks:staying(msg)
    if not self.kind or self.one_shot or not msg.stays then return nil end
    local text, blocks, from = msg.content, {}, 1
    local function add(upto)
        local part = text:sub(from, upto)
        -- (a block of blanks alone is refused)
        if part:find("%S") then
            blocks[#blocks + 1] = { type = self.block_type, text = part }
            from = upto + 1
        end
    end
    for step = STEP, #text, STEP do
        local line_end = text:sub(from, step):match("^.*()\n")
        if line_end then add(from + line_end - 1) end
    end
    add(#text)
    for i = math.max(1, #blocks - self.kind.last + 1), #blocks do self:put(blocks[i]) end
    return blocks
end

--- Which built message the chat itself ends with.
function CacheMarks:chatEnd(msg, built)
    if msg.chat_end then self.ends_with = built end
end

--- The mark at the chat's end, on copies of what the message holds. None where nothing follows it
--- (the mark at the request's own end stands there).
--- @param list table  the request's messages, all of them
function CacheMarks:close(list)
    local built = self.ends_with
    if not self.kind or self.one_shot or not built or built == list[#list] then return end
    local blocks, last = {}, {}
    if type(built.content) == "string" then
        blocks[1] = { type = self.block_type, text = built.content }
    else
        for i, block in ipairs(built.content) do blocks[i] = block end
    end
    for k, v in pairs(blocks[#blocks]) do last[k] = v end
    self:put(last)
    blocks[#blocks] = last
    built.content = blocks
end

return CacheMarks
