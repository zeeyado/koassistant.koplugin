--[[--
The line at the end of an answer that leads to what came with it: the model's
thinking, its web sources, its searches of the book's text ("Reasoning ·
Sources (4)"). A tap opens that answer's own. In a chat that more than one
model answered the line starts with the model that wrote this answer
("claude-opus-5-6 · Reasoning"), as plain words.

The line is written into the window's text (MessageHistory:createResultText)
as Markdown links of a scheme of our own. The window makes them links that
carry our dotted line and take a finger (name_links.lua) or, where nothing in
its text can be tapped, words that say where the same things are. It is on the
screen alone: a saved chat, a copy, a note and an export are made from the
messages.

@module koassistant.ui.answer_links
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local AnswerLinks = {}

-- koashow://<what>/<the answer's place among the chat's messages>
local SCHEME = "koashow://"
local ONE = "%[([^%]\n]+)%]%(" .. SCHEME .. "(%a+)/(%d+)%)"
-- A whole line of them: in italics, a paragraph of its own
local LINE = "%*(%[[^%]\n]+%]%(" .. SCHEME .. "[^*\n]*)%*"
-- What stands between two of them
local BETWEEN = " · "

-- A model's id as the text of such a link: an id with a character that would
-- end the link or the line goes without it
local function idWords(id)
    return (id:gsub("[%[%]%*\n]", { ["["] = "(", ["]"] = ")", ["*"] = "", ["\n"] = " " }))
end

-- The words of a piece for the Markdown view: an id's underscores are no marks
local function markdownWords(words)
    return (words:gsub("_", "&#95;"))
end

--- The line for one answer.
-- @param msg table the answer as the chat keeps it
-- @param index number its place among the chat's messages
-- @param show table { reasoning, web, text } which of the three the reader wants named;
--   { model } = the name of the model that wrote it, to be named first
-- @return string|nil Markdown without a line break; nil when the answer came with nothing
function AnswerLinks.line(msg, index, show)
    local links = {}
    local function add(words, what)
        links[#links + 1] = "[" .. words .. "](" .. SCHEME .. what .. "/" .. index .. ")"
    end
    if show.model then add(idWords(show.model), "model") end
    if show.reasoning and msg.reasoning then
        -- (a provider that keeps the thinking to itself: how much was asked for)
        local effort = type(msg.reasoning) == "table" and msg.reasoning._requested and msg.reasoning.effort
        add(effort and T(_("Reasoning (%1)"), effort) or _("Reasoning"), "reasoning")
    end
    if show.web and msg.web_search_used then
        local sources = type(msg.web_search_sources) == "table" and #msg.web_search_sources or 0
        add(sources > 0 and T(_("Sources (%1)"), sources) or _("Web search"), "web")
    end
    if show.text and msg.book_tools_used then
        local lookups = tonumber(msg.book_lookups) or 0
        add(lookups > 0 and T(_("Text search (%1)"), lookups) or _("Whole text"), "text")
    end
    if #links == 0 then return nil end
    return "*" .. table.concat(links, BETWEEN) .. "*"
end

--- An answer with its line under it. An answer that was cut inside a block of
--- code gets the block closed, or the line would be code too.
-- @param content string the answer
-- @param line string AnswerLinks.line
-- @return string
function AnswerLinks.under(content, line)
    local open
    for text_line in (content .. "\n"):gmatch("([^\n]*)\n") do
        local indent = text_line:match("^(%s*)```")
        if indent then
            if open then open = nil else open = indent end
        end
    end
    return content .. (open and ("\n" .. open .. "```") or "") .. "\n\n" .. line
end

--- Whether a window's text has such a line.
function AnswerLinks.has(text)
    return type(text) == "string" and text:find("](" .. SCHEME, 1, true) ~= nil
end

--- The text with its lines' links made ours, for the Markdown view.
-- @param text string
-- @param links table NameLinks.new(): a tap on one hands over { what, index }
-- @param spoilers boolean the thinking may tell more than the reader has read:
--   its link says so before it is opened
-- @return string
function AnswerLinks.linked(text, links, spoilers)
    return (text:gsub(ONE, function(words, what, index)
        if what == "model" then return markdownWords(words) end
        if what == "reasoning" and spoilers then words = T(_("%1 (may contain spoilers)"), words) end
        return links:link(words, { what = what, index = tonumber(index) })
    end))
end

--- The text with each line as words and the place where the same things are,
--- where none of its links can be tapped (the Plain Text view; a device
--- without a touch screen; KOReader's Tap to follow links off).
-- @param text string
-- @param at_gear boolean the window keeps them in its gear's menu, not under More…
-- @param italic boolean for the Markdown view
-- @return string
function AnswerLinks.asWords(text, at_gear, italic)
    if not AnswerLinks.has(text) then return text end
    return (text:gsub(LINE, function(line)
        -- (the model that wrote the answer is nowhere else to be found: its name alone)
        local model
        line = line:gsub("^" .. ONE, function(words, what)
            if what ~= "model" then return end
            model = italic and markdownWords(words) or words
            return ""
        end)
        if model and line ~= "" then line = line:sub(#BETWEEN + 1) end
        local words = line ~= ""
            and T(at_gear and _("[%1: in the gear's menu]") or _("[%1: under More…]"), (line:gsub(ONE, "%1"))) or nil
        words = model and words and (model .. BETWEEN .. words) or words or model
        return italic and ("*" .. words .. "*") or words
    end))
end

--- The text without its lines: for what a request takes from a window.
-- @param text string
-- @return string
function AnswerLinks.without(text)
    return (text:gsub(LINE .. "\n*", ""))
end

return AnswerLinks
