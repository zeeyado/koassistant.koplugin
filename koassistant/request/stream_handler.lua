--- Stream handler module for handling streaming AI responses
--- Based on assistant.koplugin's streaming implementation
--- Uses polling approach to avoid coroutine yield issues on some platforms
local _ = require("koassistant.core.gettext")
local InputText = require("ui/widget/inputtext")
local InputDialog = require("ui/widget/inputdialog")
local StreamMarkdown = require("koassistant.request.stream_markdown")
local Waiting = require("koassistant.ui.waiting")
local UIManager = require("ui/uimanager")
local Font = require("ui/font")
local Size = require("ui/size")
local Device = require("device")
local Screen = Device.screen
local logger = require("koassistant.core.logger")
local json = require("json")
local ffi = require("ffi")
local ffiutil = require("ffi/util")
local T = require("ffi/util").template
local UIConstants = require("koassistant.ui.constants")
local Constants = require("koassistant.core.constants")

--- Extract a clean API error message from a raw/partial response buffer.
--- Handles object {"error":{...}} and array [{"error":{...}}] shapes (any provider),
--- with a regex fallback for truncated/multi-chunk bodies. Returns nil if no error.
--- `refused`: the text is the body of a request the server refused, so a sentence in
--- any shape is its error; without it the text may be an answer that holds JSON.
local function extractApiError(text, refused)
    if not text or text == "" then return nil end
    if not (refused or text:find('"error"', 1, true) or text:find('"detail"', 1, true)) then return nil end
    local ok, j = pcall(json.decode, text)
    if ok and type(j) == "table" then
        -- One reader for every error shape (BaseHandler.errorSentence). Cold
        -- path: inline requires keep this file's big closures away from the
        -- 60-upvalue cap.
        local msg, err = require("koassistant.api.base").errorSentence(j)
        if type(err) == "table" and type(msg) == "string" and msg ~= "" then
            -- The provider's machine code (error.code / type / status) says what
            -- the sentence cannot (OpenAI's insufficient_quota shares Gemini's
            -- ordinary 429 sentence); mirrors the non-streaming consumer.
            msg = require("koassistant.request.rate_limits").withErrorCode(msg, err)
            -- A 429 body carries the quota facts (which bucket, what limit, retry delay)
            -- in error.details[] — without them error.message can't tell a per-minute
            -- speed bump from a daily wall. Wrap `err` rather than passing `j`: Gemini
            -- also answers in the array shape ([{"error":{...}}]), where the details
            -- live under j[1].error.
            local detail = require("koassistant.request.model_constraints").formatQuotaDetails({ error = err })
            if detail then return msg .. "\n\n" .. detail end
        end
        if msg then return msg end
    end
    -- Decode failed (partial body) — fall back to patterns
    local msg = text:match('"message"%s*:%s*"([^"]+)"')
    if msg and msg ~= "" then return msg end
    local code = text:match('"code"%s*:%s*(%d+)')
    if code then return "API error " .. code end
    return nil
end

--- Harvest web-search source URLs/queries from a streaming event into `prov`
--- ({ sources = {}, queries = {}, seen = {} }). Feeds the "Show Sources" viewer;
--- passive — the web_search_used flag logic in the poll loop is unchanged.
--- Everything is type-checked: luajson decodes JSON null to a truthy sentinel.
local function harvestWebSources(event, prov)
    local function addSource(url, title)
        if type(url) ~= "string" or url == "" or prov.seen[url] then return end
        prov.seen[url] = true
        table.insert(prov.sources, {
            url = url,
            title = (type(title) == "string" and title ~= "") and title or nil,
        })
    end
    local function addQuery(q)
        if type(q) ~= "string" or q == "" or prov.seen["q:" .. q] then return end
        prov.seen["q:" .. q] = true
        table.insert(prov.queries, q)
    end

    -- Anthropic: web_search_tool_result blocks arrive complete in content_block_start
    -- (search queries stream as partial input_json deltas and are not captured here)
    if event.type == "content_block_start" and type(event.content_block) == "table"
        and event.content_block.type == "web_search_tool_result"
        and type(event.content_block.content) == "table" then
        for _idx, item in ipairs(event.content_block.content) do
            if type(item) == "table" then
                addSource(item.url, item.title)
            end
        end
    end

    -- Gemini: groundingMetadata carries queries + grounding chunks with web URIs
    local gm = event.candidates and event.candidates[1]
        and event.candidates[1].groundingMetadata
    if type(gm) == "table" then
        if type(gm.webSearchQueries) == "table" then
            for _idx, q in ipairs(gm.webSearchQueries) do
                addQuery(q)
            end
        end
        if type(gm.groundingChunks) == "table" then
            for _idx, chunk in ipairs(gm.groundingChunks) do
                local web = type(chunk) == "table" and type(chunk.web) == "table" and chunk.web
                if web then
                    addSource(web.uri, web.title)
                end
            end
        end
    end

    -- OpenRouter: url_citation annotations ride choices[1].delta.annotations
    local delta = event.choices and event.choices[1] and event.choices[1].delta
    if type(delta) == "table" and type(delta.annotations) == "table" then
        for _idx, annotation in ipairs(delta.annotations) do
            if type(annotation) == "table" and annotation.type == "url_citation"
                and type(annotation.url_citation) == "table" then
                addSource(annotation.url_citation.url, annotation.url_citation.title)
            end
        end
    end

    -- DeepSeek's own web search (deepseek_web_search, PR #128): a call's progress
    -- rides choices[1].server_tool_event next to the delta. call_started carries a
    -- search's queries, call_completed its results (sources) or the page a deep
    -- search opened; the closing chunk lists every call once more in
    -- delta.server_tool_calls, read too in case an event was missed (addSource and
    -- addQuery dedupe). Its citations are url_citation annotations on that same
    -- chunk: the OpenRouter branch above reads them.
    local ds_choice = type(event.choices) == "table" and event.choices[1]
    if type(ds_choice) == "table" then
        local function harvestCall(call)
            if type(call) ~= "table" then return end
            if type(call.action) == "table" and type(call.action.queries) == "table" then
                for _idx, q in ipairs(call.action.queries) do
                    addQuery(q)
                end
            end
            if type(call.sources) == "table" then
                for _idx, item in ipairs(call.sources) do
                    if type(item) == "table" then
                        addSource(item.url, item.title)
                    end
                end
            end
            if type(call.page) == "table" then
                addSource(call.page.url, call.page.title)
            end
        end
        if type(ds_choice.server_tool_event) == "table" then
            harvestCall(ds_choice.server_tool_event.call)
        end
        local ds_steps = type(ds_choice.delta) == "table" and ds_choice.delta.server_tool_calls
        if type(ds_steps) == "table" then
            for _idx, step in ipairs(ds_steps) do
                if type(step) == "table" and type(step.calls) == "table" then
                    for _j, call in ipairs(step.calls) do
                        harvestCall(call)
                    end
                end
            end
        end
    end

    -- Perplexity: search_results (title+url; preferred over the bare citations array,
    -- which the poll loop captures separately as the legacy footnote source)
    if type(event.search_results) == "table" then
        for _idx, item in ipairs(event.search_results) do
            if type(item) == "table" then
                addSource(item.url, item.title)
            end
        end
    end

    -- Perplexity Agent API: the search runs as response.reasoning.* events (its
    -- queries, then results with url + title; pages it read alike). The terminal
    -- sweep below reads the search_results output items as well.
    if event.type == "response.reasoning.search_queries" and type(event.queries) == "table" then
        for _idx, q in ipairs(event.queries) do
            addQuery(q)
        end
    elseif event.type == "response.reasoning.search_results" and type(event.results) == "table" then
        for _idx, item in ipairs(event.results) do
            if type(item) == "table" then
                addSource(item.url, item.title)
            end
        end
    elseif event.type == "response.reasoning.fetch_url_results" and type(event.contents) == "table" then
        for _idx, page in ipairs(event.contents) do
            if type(page) == "table" then
                addSource(page.url, page.title)
            end
        end
    end

    -- Z.AI: web_search results array ({link, title, content, refer, ...}) rides the
    -- FINAL chunk of a streamed response (alongside usage) — harvested once at end
    if type(event.web_search) == "table" then
        for _idx, item in ipairs(event.web_search) do
            if type(item) == "table" then
                addSource(item.link or item.url, item.title)
            end
        end
    end

    -- OpenAI Responses API: url_citation annotations stream as their own events…
    if event.type == "response.output_text.annotation.added"
        and type(event.annotation) == "table"
        and event.annotation.type == "url_citation" then
        addSource(event.annotation.url, event.annotation.title)
    end
    -- …and the terminal event carries the full response object — sweep it for
    -- search queries + any annotations the per-event path missed (addSource/
    -- addQuery dedupe via prov.seen)
    if (event.type == "response.completed" or event.type == "response.incomplete")
        and type(event.response) == "table" and type(event.response.output) == "table" then
        for _idx, item in ipairs(event.response.output) do
            if type(item) == "table" then
                if item.type == "web_search_call" and type(item.action) == "table" then
                    addQuery(item.action.query)
                elseif item.type == "search_results" and type(item.results) == "table" then
                    -- Perplexity Agent API
                    if type(item.queries) == "table" then
                        for _j, q in ipairs(item.queries) do
                            addQuery(q)
                        end
                    end
                    for _j, result in ipairs(item.results) do
                        if type(result) == "table" then
                            addSource(result.url, result.title)
                        end
                    end
                elseif item.type == "message" and type(item.content) == "table" then
                    for _j, part in ipairs(item.content) do
                        if type(part) == "table" and type(part.annotations) == "table" then
                            for _k, ann in ipairs(part.annotations) do
                                if type(ann) == "table" and ann.type == "url_citation" then
                                    addSource(ann.url, ann.title)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

--- Compact "Found: <domains>" line for the live web-search status (better live output,
--- 2026-07-22): turns harvested sources into a short, deduped domain list so the wait
--- shows what's turning up, not just the query. Google/Vertex redirect blobs are opaque,
--- so those fall back to their title. Display-only; the full source list rides provenance
--- ("Show Sources"). Returns nil until something usable is harvested.
local function webSourcesFoundLine(prov, enable_emoji)
    if not prov or type(prov.sources) ~= "table" or #prov.sources == 0 then return nil end
    local labels, seen = {}, {}
    for _idx, src in ipairs(prov.sources) do
        local label
        local url = src.url
        if type(url) == "string" and not url:find("^https://vertexaisearch%.cloud%.google%.com/") then
            label = url:match("^https?://([^/]+)")
            if label then label = label:gsub("^www%.", "") end
        end
        label = label or src.title  -- redirect blob or no host: use the title instead
        if type(label) == "string" and label ~= "" and not seen[label] then
            seen[label] = true
            table.insert(labels, label)
        end
    end
    if #labels == 0 then return nil end
    local shown = {}
    for i = 1, math.min(#labels, 6) do shown[i] = labels[i] end
    local text = table.concat(shown, ", ")
    if #labels > 6 then
        text = T(_("%1 (+%2 more)"), text, #labels - 6)
    end
    return Constants.getEmojiText("\u{1F517}", T(_("Found: %1"), text), enable_emoji)
end

--- Close the current prose segment when a web search starts (report 3(b) decision,
--- 2026-07-12): substantive prose the model wrote before searching is KEPT behind an
--- inline marker (it is a completed text block the model composed knowing it stays
--- visible — post-search text often references it); only short filler ("Let me
--- search the web.") is dropped. Mirrors the non-streaming Anthropic assembly.
--- Mutates `buffer` (entries from segment_start on are the current segment) and
--- returns the next segment's start index.
local function closeWebSearchSegment(buffer, segment_start)
    local ResponseParser = require("koassistant.api.response_parser")
    local segment = table.concat(buffer, "", segment_start, #buffer)
    local trimmed = segment:gsub("^%s+", ""):gsub("%s+$", "")
    if #trimmed < ResponseParser.WEB_PRESEARCH_FILLER_CHARS then
        -- Filler (or nothing): drop the segment, no marker
        while #buffer >= segment_start do
            table.remove(buffer)
        end
    else
        table.insert(buffer, "\n\n" .. ResponseParser.WEB_SEARCH_MARKER .. "\n\n")
    end
    return #buffer + 1
end

local StreamHandler = {
    interrupt_stream = nil,      -- function to interrupt the stream query
    user_interrupted = false,    -- flag to indicate if the stream was interrupted
}

--- Index of the "}" matching the "{" at `open`, honoring strings and escapes
--- (a brace inside an error message must not close the object).
--- @return number|nil
local function matchBrace(text, open)
    local depth, i, n = 0, open, #text
    local in_string, escaped = false, false
    while i <= n do
        local c = text:sub(i, i)
        if in_string then
            if escaped then escaped = false
            elseif c == "\\" then escaped = true
            elseif c == '"' then in_string = false end
        elseif c == '"' then in_string = true
        elseif c == "{" then depth = depth + 1
        elseif c == "}" then
            depth = depth - 1
            if depth == 0 then return i end
        end
        i = i + 1
    end
    return nil
end

--- Locate a provider error object appended to the END of a stream buffer.
---
--- The old gate was '"error"%s*:%s*{%s*"code"' — `code` first inside the object,
--- which is Gemini's shape and only Gemini's. OpenAI and OpenRouter put `message`
--- first, Anthropic wraps as {"type":"error","error":{"type":...}}, so a mid-stream
--- error from any of those was never detected: the raw error JSON just stayed glued
--- to the end of the answer, unlabelled.
---
--- Matching any '"error": {' would instead truncate answers that merely DISCUSS
--- JSON, so the discriminator is POSITION, not key order: the object must be the
--- last thing in the buffer. A provider error appended mid-stream ends the stream;
--- an error body quoted inside model prose has more prose after it.
--- ("Does the rewrapped tail decode?" was tried first and is NOT a discriminator —
--- KOReader's json decodes a valid prefix and ignores trailing garbage.)
--- @param text string Accumulated stream buffer
--- @return number|nil Byte offset of the `"error"` key, nil if no trailing error
function StreamHandler._findTrailingApiError(text)
    if type(text) ~= "string" or text == "" then return nil end
    local from = 1
    while true do
        local key_pos, brace_pos = text:find('"error"%s*:%s*{', from)
        if not key_pos then return nil end
        local close = matchBrace(text, brace_pos)
        -- Nothing but the enclosing wrapper's own punctuation may follow.
        if close and text:sub(close + 1):match("^[%s%]}]*$")
            and pcall(json.decode, "{" .. text:sub(key_pos, close) .. "}") then
            return key_pos
        end
        from = key_pos + 1
    end
end

-- Exposed for unit testing (the locals above are the canonical implementations).
StreamHandler.extractApiError = extractApiError

--- The reader's sentence for a refused request on the streaming path: the
--- status from the fetch child's marker ("HTTP 401: ..." on macOS, "Error
--- 401: ..." on the transport every device uses) and the provider's own
--- sentence from the JSON body that streamed before it, read as a whole
--- answer's error is (the sentence, the machine code, the quota facts). The
--- marker's text when the body gives nothing.
--- @param marker_text string what follows the marker's prefix
--- @param body string|nil the error body's lines, joined
--- @return string
function StreamHandler.non200Message(marker_text, body)
    marker_text = tostring(marker_text or ""):match("^%s*(.-)%s*$")
    body = type(body) == "string" and body:match("^%s*(.-)%s*$") or ""
    local clean = #body > 0 and extractApiError(body, true) or nil
    if clean then
        -- The status code is the marker's, the sentence the body's: keep both
        local code = marker_text:match("^HTTP%s+(%d+)") or marker_text:match("^Error%s+(%d+)")
        if code and not clean:match("^HTTP%s+%d+") then
            clean = "HTTP " .. code .. ": " .. clean
        end
    else
        clean = marker_text
    end
    if not clean or clean == "" then clean = "Request failed" end
    return clean
end
StreamHandler.harvestWebSources = harvestWebSources
StreamHandler.closeWebSearchSegment = closeWebSearchSegment

function StreamHandler:new(o)
    o = o or {}
    setmetatable(o, self)
    self.__index = self
    return o
end

--- Custom InputText class for showing streaming responses
--- Uses fast e-ink refresh mode and ignores all input events
local StreamText = InputText:extend{}

function StreamText:addChars(chars)
    self.readonly = false                           -- widget is inited with `readonly = true`
    InputText.addChars(self, chars)                 -- can only add text by our method
end

function StreamText:initTextBox(text, char_added)
    local t0 = StreamMarkdown._now()
    self.for_measurement_only = true                -- trick the method from super class
    InputText.initTextBox(self, text, char_added)   -- skips `UIManager:setDirty`
    -- Our own refresh of the text area, the Markdown view's kind ("ui": "fast"
    -- is black and white only on e-ink). This view asked for "fast" until
    -- B752, and while it FOLLOWED the text most of its updates reached the
    -- screen as "ui" all the same: a tick laid the text out twice (the text,
    -- then the padded page), each new widget flipped the scroll buttons'
    -- at-top state, InputDialog then refreshed its whole frame as "ui", and
    -- UIManager joins overlapping requests under the higher type (measured in
    -- the app, 2026-11-15: 86 of 103 updates as "ui"). A window that does not
    -- follow, the default now, lays the text out once a tick and flips
    -- nothing: 108 of its 110 updates reached the screen as "fast" (measured
    -- 2026-11-19), rough text for as long as the answer arrived.
    UIManager:setDirty(self.parent, function() return StreamMarkdown.REFRESH, self.dimen end)
    self.for_measurement_only = false
    -- what the updates cost, for a report from a device (Console Debug)
    self.koa_stats = self.koa_stats or StreamMarkdown.Stats.new()
    self.koa_stats:work("layout", StreamMarkdown._now() - t0, #(text or self.text or ""))
end

function StreamText:paintTo(bb, x, y)
    local t0 = StreamMarkdown._now()
    if InputText.paintTo then InputText.paintTo(self, bb, x, y) end
    if self.koa_stats then self.koa_stats:painted(t0, StreamMarkdown._now() - t0) end
end

function StreamText:onCloseWidget()
    logger.dbg("KOAssistant: text stream closed:", (self.koa_stats or StreamMarkdown.Stats.new()):line())
    -- fast mode makes screen dirty, clean it with `flashui`
    UIManager:setDirty(self.parent, function() return "flashui", self.dimen end)
    return InputText.onCloseWidget(self)
end

-- Export StreamText class
StreamHandler.StreamText = StreamText


--- The waiting dots: one source for every wait (koassistant/ui/waiting.lua, B709)
function StreamHandler:createWaitingAnimation()
    return Waiting.dots()
end

--- Quiet ticks (0.4 s each) after the last words before a stream shows the
--- waiting dots after its text (B709, #126): about a second
StreamHandler.PAUSE_TICKS = 2

-- Requests on the wire. _G.KOAssistantStreaming, which the update checker and
-- the X-Ray's automatic starts wait out, was one flag that one stream window
-- set and cleared. A run sent to the background and the next run in its
-- window are two requests alive at once (B930), so the flag is a count: set
-- while any holder is left.
local wire_holds = 0

--- Mark a request as on the wire until the function this returns is called
--- (its second call does nothing).
function StreamHandler.wireHold()
    wire_holds = wire_holds + 1
    _G.KOAssistantStreaming = true
    local released = false
    return function()
        if released then return end
        released = true
        wire_holds = math.max(0, wire_holds - 1)
        if wire_holds == 0 then _G.KOAssistantStreaming = nil end
    end
end

--- Keep an expanded-mode stream dialog clear of the status bar and aligned with
--- the viewer that replaces it. InputDialog centres itself in a CenterContainer
--- sized to the whole screen and re-derives screen_height in its own init, so
--- the band can only be narrowed afterwards; CenterContainer reads self.dimen at
--- paintTo, so poking it before the show is enough. Standard mode is a no-op.
local function clampDialogToChatRegion(dialog)
    local reserve = UIConstants.FOOTER_RESERVE()
    if reserve <= 0 then return end
    local container = dialog and dialog[1]
    if container and container.dimen then
        container.dimen.h = container.dimen.h - reserve
    end
end

--- A stream window's title bar as the chat window's (B696): the same face on
--- one line and the same space under its line, so the bar is as tall as the
--- chat window's and its line stays where it is when that window takes the
--- stream's place. InputDialog builds its bar in its own bold face, with room
--- for several lines and no space under the line (seven pixels lower on a
--- 300 dpi screen); the bar is laid out again with the chat window's values
--- and the close button InputDialog has none of.
local function titleBarLikeChat(dialog, close_callback)
    local bar = dialog.title_bar
    bar.close_callback = close_callback
    bar.title_face = require("koassistant.ui.chatgptviewer").title_face or bar.title_face
    bar.title_multilines = false
    bar.bottom_v_padding = nil  -- the title bar's own default under its line, as the chat window's has
    -- KOReader's own way to lay a title bar out again (TitleBar:setTitle):
    -- without the clear, the first layout's title and line stay underneath
    if bar.clear then bar:clear() end
    bar:init()
    if dialog.vgroup and dialog.vgroup.resetLayout then dialog.vgroup:resetLayout() end
end

-- What an InputDialog adds around its text (its border, the title bar, the
-- input widget's insets, the button row), by the kind of its input widget:
-- measured on the first window of a session, exact from then on
local dialog_chrome = {}

--- A window's button rows for ONE build of it. KOReader's InputDialog adds
--- its scroll buttons to the first row it is handed, which is the caller's
--- own table, and buildInChatFrame may build a window twice: rows handed to
--- both builds got the arrows twice (the first window after a start showed
--- four, two of them the freed window's). Every build takes a copy.
local function ownRows(rows)
    local out = {}
    for i, row in ipairs(rows) do
        local copy = {}
        for j, button in ipairs(row) do copy[j] = button end
        out[i] = copy
    end
    return out
end

--- One size for the words of a row (B930), the arithmetic: KOReader gives a
--- row's buttons equal shares, and a word wider than its share is drawn
--- smaller, one size at a time, then on two lines. A button whose word is
--- wider than its share gets what the word needs with a little air, and the
--- others share the rest equally, as before.
--- needs[i] = what button i's word needs; others = how many buttons the row
--- gets besides (the scroll arrows the dialog adds), each needing other_need;
--- available = the row's width for its buttons; air = the room a widened
--- button gets beside its word.
--- @return table|nil { [i] = width } for the widened buttons; nil where equal
---   shares fit every word already, and where the words do not fit the row
---   even so (KOReader then fits each word as it always did)
function StreamHandler.rowWidths(needs, others, other_need, available, air)
    local count = #needs + others
    local wide, wide_count, taken = {}, 0, 0
    local share
    repeat
        local grew = false
        share = math.floor((available - taken) / (count - wide_count))
        for i, need in ipairs(needs) do
            if not wide[i] and need > share then
                wide[i] = need + air
                wide_count, taken, grew = wide_count + 1, taken + need + air, true
            end
        end
    until not grew or count == wide_count
    if wide_count == 0 or count == wide_count or share < other_need then return nil end
    return wide
end

-- What a word needs as a button of a dialog's row: KOReader's own button,
-- built as its button table builds one, with no width set. Nil where it
-- cannot be measured: the look of a row must never cost the window.
local function wordWidth(text)
    local ok, width = pcall(function()
        local button = require("ui/widget/button"):new{
            text = text, bordersize = 0, margin = 0,
            padding = Size.padding.buttontable, padding_h = Size.padding.button,
        }
        local w = button:getSize().w
        if button.free then button:free() end
        return w
    end)
    return ok and type(width) == "number" and width > 0 and width or nil
end

--- One size for the words of a window's button row (rowWidths): sets `width`
--- on the entries whose words are wider than an equal share. With five
--- buttons on an e-reader's screen "Stop" stood at full size beside a smaller
--- "Background" and a two-line "Autoscroll OFF ↓".
--- row = the window's first row as the InputDialog is handed it, before the
--- dialog adds its two scroll arrows (counted here); an entry whose word
--- changes while the window stands names every word it shows in `koa_words`.
--- dialog_width = the InputDialog's width.
local function evenRow(row, dialog_width)
    local needs = {}
    for i, entry in ipairs(row) do
        local need = 0
        for _idx, word in ipairs(entry.koa_words or { entry.text }) do
            local w = wordWidth(word)
            if not w then return end
            need = math.max(need, w)
        end
        needs[i] = need
    end
    local up, down = wordWidth("△"), wordWidth("▽")
    if not (up and down) then return end
    -- (the dialog's button table is the dialog's width less its button
    -- padding on each side, with a line between two buttons)
    local available = dialog_width - 2 * Size.padding.default - Size.line.medium * (#row + 1)
    local wide = StreamHandler.rowWidths(needs, 2, math.max(up, down), available, 2 * Size.padding.default)
    for i, width in pairs(wide or {}) do row[i].width = width end
end

--- A stream window in the chat window's frame (B696): `build(text_height)`
--- makes the InputDialog (with `buttons = ownRows(...)`: it may run twice),
--- `height` is the chat window's height (the inside of
--- its frame; UIConstants), `kind` names the input widget ("markdown" |
--- "plain"). The height of the text was the window's minus a guess at
--- everything around it (120 scaled pixels), so the stream's frame stood a
--- few pixels off the chat window's wherever the guess was not exact. What
--- the dialog adds is read off the built window; one built on a wrong guess
--- is built once more, and the measure serves every later window.
local function buildInChatFrame(build, height, kind, close_callback)
    local outer = height + 2 * Size.border.window
    local text_height = outer - (dialog_chrome[kind] or (Screen:scaleBySize(120) + 2 * Size.border.window))
    local dialog = build(text_height)
    titleBarLikeChat(dialog, close_callback)
    local frame = dialog.dialog_frame
    if not (frame and frame.getSize) then return dialog end
    local chrome = frame:getSize().h - text_height
    if chrome ~= dialog_chrome[kind] then
        dialog_chrome[kind] = chrome
        if outer - chrome ~= text_height and outer - chrome > 0 then
            if dialog.free then dialog:free() end
            dialog = build(outer - chrome)
            titleBarLikeChat(dialog, close_callback)
        end
    end
    return dialog
end
StreamHandler._buildInChatFrame = buildInChatFrame   -- for tests

--- Lightweight status dialog for the gather phase of tool workflows: same geometry and
--- look as the streaming dialog, but with externally-pushed text (no subprocess of its
--- own). The tool runner updates it per lookup round, closes it, and the phase-2 streamed
--- request then opens the real stream dialog in the same place.
--- @param opts table: { settings = {large_stream_dialog, response_font_size, enable_emoji_icons},
---                      initial_text = string, on_stop = function, on_skip = function,
---                      on_quick = function,
---                      on_background = function, background_kind = string,
---                      on_hide = function, stop_text = string,
---                      title = string (optional; defaults to "AI is responding") }
--- on_background (optional) adds the Background button beside Stop (the one
--- every waiting window shows, koassistant/ui/background_tasks.lua): the caller
--- closes this window and lets the work go on without it; background_kind names
--- the kind of result (the button's long-press shows how the reader is told;
--- without one a long-press does nothing).
--- on_skip (optional) adds a "Skip lookups" button: stop gathering but continue the
--- request with whatever was collected (vs Stop, which kills the whole request).
--- on_quick (optional) adds a ⚡ button: abandon gathering and resend with quick posture
--- (a plain fast answer, ignoring the book work — vs Skip, which answers with it).
--- on_hide (optional) is for work that goes on without this window and was never
--- started in it (a checkpoint build): the title bar's X and the Back key then only
--- take the window away, as its Background button does (on_background, the one button
--- for that; never a second one with a word of its own), and Stop (stop_text names
--- it) is the one that ends the work.
--- @return table handle: { setText = fn(text), close = fn() } (close is idempotent)
function StreamHandler.showToolStatusDialog(opts)
    opts = opts or {}
    local settings = opts.settings or {}

    -- The stream dialog's size: the chat window's frame (buildInChatFrame)
    local large_dialog = settings.large_stream_dialog ~= false
    local width = UIConstants.CHAT_WIDTH({ compact = not large_dialog })
    local window_height = large_dialog and UIConstants.CHAT_HEIGHT() or UIConstants.COMPACT_DIALOG_HEIGHT()
    local font_size = settings.response_font_size or 20

    local closed = false
    local dialog
    local function stop()
        if opts.on_stop then opts.on_stop() end
    end
    local button_row = {
        {
            text = opts.stop_text or _("Stop"),
            -- InputDialog runs the button named "close" for the Back key
            id = opts.on_hide and "stop" or "close",
            callback = stop,
        },
    }
    if opts.on_background then
        table.insert(button_row, require("koassistant.ui.background_tasks").button({
            kind = opts.background_kind, on_background = opts.on_background,
            -- the long-press list hangs from the button itself
            anchor = function()
                local button = dialog and dialog.button_table and dialog.button_table:getButtonById("background")
                return button and button.dimen
            end,
        }))
    end
    if opts.on_skip then
        table.insert(button_row, {
            text = _("Skip lookups"),
            id = "skip_lookups",
            callback = function() opts.on_skip() end,
        })
    end
    -- Quick-answer retry (input safety net S3, gather-⚡): abandon the book gathering and
    -- resend with quick posture. The runner's on_quick cancels the in-flight lookup and
    -- finishes with the sentinel that drives the resend; here we just give the tap
    -- immediate feedback. Only present when the run is quick-eligible.
    if opts.on_quick then
        table.insert(button_row, {
            text = settings.enable_emoji_icons and "\u{26A1}" or _("Quick"),
            id = "quick_retry",
            callback = function()
                UIManager:show(require("ui/widget/infomessage"):new{
                    text = _("Quick answer, resending..."),
                    timeout = 2,
                })
                opts.on_quick()
            end,
        })
    end
    evenRow(button_row, width)
    dialog = buildInChatFrame(function(text_height)
        return InputDialog:new{
            title = opts.title or _("AI is responding"),
            inputtext_class = StreamText,
            input_face = Font:getFace("infofont", font_size),
            width = width,
            text_height = text_height,
            is_movable = not large_dialog,
            readonly = true,
            fullscreen = false,
            allow_newline = true,
            add_nav_bar = false,
            cursor_at_end = false,
            add_scroll_buttons = true,
            condensed = true,
            auto_para_direction = true,
            scroll_by_pan = true,
            buttons = ownRows({ button_row }),
        }
    end, window_height, "plain", opts.on_hide or stop)
    if opts.on_hide then
        -- No button is named "close" then (Stop is "stop"), and InputDialog
        -- would close the window itself at the Back key, behind the caller's
        -- back: the key does what the title bar's X does
        dialog.onCloseDialog = function()
            opts.on_hide()
            return true
        end
    end
    if large_dialog then clampDialogToChatRegion(dialog) end
    UIManager:show(dialog)

    local handle = {}
    function handle.setText(text)
        if closed then return end
        if dialog and dialog._input_widget then
            dialog._input_widget:setText(text or "", true)
        end
    end
    function handle.close()
        if closed then return end
        closed = true
        UIManager:close(dialog)
    end
    handle.setText(opts.initial_text or "")
    return handle
end

--- Show streaming dialog and process the stream using polling
--- This function returns immediately; use the callback to get results
--- @param backgroundQueryFunc function: The background request function from handler
--- @param provider_name string: Name of the provider (for display)
--- @param model string: Model name (for display)
--- @param settings table: Plugin settings (optional)
--- @param on_complete function: Callback with (success, content, error) when stream completes
function StreamHandler:showStreamDialog(backgroundQueryFunc, provider_name, model, settings, on_complete)
    self.user_interrupted = false
    self.abnormal_stop = nil  -- an abnormal finish reason seen on the wire (SAFETY, content_filter ...)
    local streamDialog
    local animation_task = nil
    -- Holds the FUNCTION that is scheduled (pollForData / drainTick): KOReader's
    -- UIManager:scheduleIn returns nothing and unschedule() takes the action, so
    -- storing the scheduler's return value left every pending tick alive.
    local poll_task = nil
    local stream_finished = false  -- finishStream runs once, whoever calls it twice
    local ui_update_task = nil  -- Forward declaration for display throttling
    local first_content_received = false
    -- A stream that pauses after its first words shows the waiting dots after
    -- its text until words come again (B709, #126; display only, the answer
    -- is never touched): what the pause tick saw last (n chunks, the web
    -- status), its quiet ticks, the frame shown, its stop. It also holds
    -- `ended`: the provider has said the answer is finished (endsAnswer)
    local pause = { quiet = 0 }

    -- Stream processing state
    local pid, parent_read_fd = nil, nil
    local partial_data = ""
    local result_buffer = {}
    local reasoning_buffer = {}  -- Capture reasoning content during stream
    local error_body_lines = {}  -- raw unrecognized lines (e.g. a non-200 JSON error body
                                 -- streamed before the PROTOCOL_NON_200 marker on non-macOS);
                                 -- kept OUT of result_buffer so fragments never reach the viewer
    local non200 = false
    local stream_error = nil  -- set by SSE/NDJSON error events, and by the status line of a connection that
                              -- broke in the middle of the answer; finishStream owns the single report
    local completed = false
    local in_reasoning_phase = false  -- Track if we're currently showing reasoning
    local in_web_search_phase = false  -- Track if web search tool is executing
    local web_search_status = nil  -- Display-only "Searching the web…" line, rendered as a
                                   -- suffix by scheduleUIUpdate; never enters result_buffer
    local web_found_status = nil   -- Display-only "Found: <domains>" line, refreshed from
                                   -- web_prov.sources as they harvest; cleared with the phase
    local web_query_block_idx = nil  -- Anthropic server_tool_use block streaming the query
    local web_query_parts = nil      -- Accumulated input_json_delta fragments for it
    -- Accumulated search queries this phase (2026-07-22): providers can issue many
    -- searches per question (OpenAI especially, uncapped) -- show them piling up instead
    -- of a single line that flashes and replaces itself. web_current_query is the
    -- in-progress Anthropic query (streams incrementally), committed to web_queries on
    -- content_block_stop; OpenAI queries arrive complete and append directly.
    local web_queries = {}
    local web_current_query = nil
    local function rebuildWebSearchStatus()
        local emoji = settings and settings.enable_emoji_icons
        local lines, seen = {}, {}
        for _idx, q in ipairs(web_queries) do
            if not seen[q] then seen[q] = true; table.insert(lines, "• " .. q) end
        end
        if type(web_current_query) == "string" and web_current_query ~= "" and not seen[web_current_query] then
            table.insert(lines, "• " .. web_current_query)
        end
        if #lines > 0 then
            web_search_status = Constants.getEmojiText("🔍", _("Searching the web:"), emoji)
                .. "\n" .. table.concat(lines, "\n")
        else
            web_search_status = Constants.getEmojiText("🔍", _("Searching the web..."), emoji)
        end
    end
    local web_search_used = false  -- Track if web search was ever used during this stream
    local segment_start_idx = 1  -- First result_buffer index of the current prose segment
    local perplexity_citations = nil  -- Capture Perplexity citations from SSE events
    local web_prov = { sources = {}, queries = {}, seen = {} }  -- Web-search provenance ("Show Sources")
    local was_truncated = false  -- Track if response was truncated (max tokens)
    -- INPUT truncation, the mirror of the above: the server cut the PROMPT to
    -- fit its context window and answered from the remainder. Ollama reports
    -- the prompt tokens it actually evaluated, so this is proof, not a guess.
    local input_truncation = nil

    -- A prompt longer than the server's context window is not refused, it is
    -- trimmed from the front and answered from what is left, which reads exactly
    -- like a complete answer (device 2026-08-20: a recap of a whole book came
    -- back confident and built on a third of it). Ollama's done chunk reports
    -- prompt_eval_count, so compare it with what the request actually carried.
    -- The chars/6 threshold sits well below any real tokenizer ratio (that same
    -- log measured 4.4 chars per token), so only provable cuts are reported.
    local function noteInputTruncation(event)
        local evaluated = tonumber(event and event.prompt_eval_count)
        local chars = tonumber(settings and settings.prompt_chars)
        if not (evaluated and chars) or chars <= 0 then return end
        if evaluated >= chars / 6 then return end
        input_truncation = { evaluated = evaluated, chars = chars }
        -- Teach the handler what this server actually allows, so the NEXT
        -- oversized request is warned about before it is sent instead of after
        -- it has streamed for minutes.
        if (settings and settings.provider_name) == "ollama" then
            local ok, OllamaHandler = pcall(require, "koassistant.api.ollama")
            if ok and OllamaHandler and OllamaHandler.recordObservedContext then
                OllamaHandler.recordObservedContext(model, evaluated)
            end
        end
        logger.warn(string.format(
            "KOAssistant: the server evaluated only %d prompt tokens of ~%d characters sent"
            .. " — the prompt was truncated to fit its context window",
            evaluated, chars))
    end

    -- Said out loud, and left on screen: this is the difference between an
    -- answer the reader can trust and one they cannot, so it does not expire on
    -- a timeout the way a toast does. Unattended work (background X-Ray builds,
    -- hidden streams) logs it and stays quiet.
    local function showInputTruncationNotice()
        if not input_truncation then return end
        if settings and settings.hidden_streaming then return end
        local est_tokens = math.max(1, math.floor(input_truncation.chars / 4.4))
        local pct = math.max(1, math.floor((input_truncation.evaluated / est_tokens) * 100 + 0.5))
        local text
        if (settings and settings.provider_name) == "ollama" then
            text = T(_([[Only part of this request reached the model.

Ollama read about %1% of it (%2 tokens) and answered from that part. The rest, usually the earliest book text, was cut to fit the context window.

To send more, raise Ollama's context window: set OLLAMA_CONTEXT_LENGTH on the server, or add PARAMETER num_ctx to the model. KOAssistant can also size it per request (model menu, "Context window"). A larger window uses more memory on the machine running Ollama.]]),
                tostring(pct), tostring(input_truncation.evaluated))
        else
            text = T(_([[Only part of this request reached the model.

The provider read about %1% of it (%2 tokens) and answered from that part. The rest was cut to fit the model's context window. Try a smaller scope, or a model with a larger context.]]),
                tostring(pct), tostring(input_truncation.evaluated))
        end
        local InfoMessage = require("ui/widget/infomessage")
        -- no timeout: tap to dismiss. For a run in the background it comes
        -- in the middle of reading: a page turn on its way does not take it
        UIManager:show(InfoMessage:new{ text = text, flush_events_on_show = pause.detached or nil })
    end
    local interrupted_detail    -- Provider error that ended the stream early (not a token limit)
    -- Hidden streaming: accumulate data but show placeholder (for quiz etc.)
    local hidden_streaming = settings and settings.hidden_streaming
    -- Markdown while streaming (B562): the rendered view stands in for the
    -- plain widget; never for a hidden stream (its placeholder and Show/Hide
    -- are plain text)
    local markdown_stream = settings and settings.stream_markdown == true and not hidden_streaming or false
    -- The placeholder was hardcoded quiz wording, so every other hidden-output
    -- action (X-Ray merges since round 25) announced itself as "Generating
    -- quiz" (device report). Callers name their own work; quiz stays default.
    local hidden_label = (settings and settings.hidden_streaming_label)
        or _("Generating quiz")
    local hidden_note = settings and settings.hidden_streaming_note
    if hidden_note == nil then hidden_note = _("Output hidden to avoid spoilers.") end
    local function hiddenPlaceholder(frame)
        local text = hidden_label .. (frame or "...")
        if hidden_note ~= "" then text = text .. "\n\n" .. hidden_note end
        return text
    end
    local hidden_output_visible = false  -- Toggle: user pressed "Show" to reveal
    local has_streamed_content = false  -- Track if real content (not error text) was extracted
    local usage_data = nil  -- Track token usage from SSE events
    -- State for <think> tag parsing (R1-style models: groq, together, fireworks, sambanova, ollama, perplexity)
    local think_tag_active = false   -- Currently inside <think> block
    local think_tag_checked = false  -- Already determined if response starts with <think>
    local think_tag_partial = ""     -- Buffer for partial tag detection at start

    local chunksize = 1024 * 16
    local buffer = ffi.new('char[?]', chunksize, {0})
    local buffer_ptr = ffi.cast('void*', buffer)
    local PROTOCOL_NON_200 = "X-NON-200-STATUS:"
    -- Poll interval from settings (default 125ms), converted to seconds
    local poll_interval_ms = settings and settings.poll_interval_ms or 125
    local check_interval_sec = poll_interval_ms / 1000

    --- Process streamed content through <think> tag state machine.
    --- R1-style models (groq, together, fireworks, sambanova, ollama, perplexity)
    --- wrap reasoning in <think>...</think> inline in content. This splits
    --- that into separate reasoning and content streams.
    --- @param content string: Raw streamed content chunk
    --- @param reasoning string|nil: Reasoning already extracted by extractContentFromSSE
    --- @return string|nil content, string|nil reasoning
    local function processThinkTags(content, reasoning)
        -- Skip if provider already returned native reasoning (DeepSeek, Anthropic, Gemini, Z.AI)
        if reasoning then return content, reasoning end
        if not content or #content == 0 then return content, nil end

        if not think_tag_checked then
            -- Accumulate start of response to detect <think> prefix
            think_tag_partial = think_tag_partial .. content
            local trimmed = think_tag_partial:gsub("^%s+", "")
            if trimmed:match("^<[Tt]hink>") then
                -- Response starts with <think> — enter thinking mode
                think_tag_active = true
                think_tag_checked = true
                content = trimmed:gsub("^<[Tt]hink>", "")
                think_tag_partial = ""
            elseif #trimmed >= 7 or (trimmed ~= "" and not trimmed:match("^<")) then
                -- Long enough to know it's not <think>, or doesn't start with <
                think_tag_checked = true
                content = think_tag_partial
                think_tag_partial = ""
                return content, nil  -- Normal content
            else
                -- Still accumulating (e.g., just "<" or "<th")
                return nil, nil
            end
        end

        if think_tag_active then
            -- Look for </think> closing tag
            local s, e = content:find("</[Tt]hink>")
            if s then
                think_tag_active = false
                local think_part = content:sub(1, s - 1)
                local content_part = content:sub(e + 1):gsub("^%s*\n?", "")
                return (#content_part > 0 and content_part or nil),
                       (#think_part > 0 and think_part or nil)
            else
                -- All content is reasoning
                return nil, content
            end
        end

        return content, nil
    end

    local function cleanup()
        if animation_task then
            UIManager:unschedule(animation_task)
            animation_task = nil
        end
        if pause.stop then
            pause.stop()
            pause.stop = nil
        end
        if poll_task then
            UIManager:unschedule(poll_task)
            poll_task = nil
        end
        if pid then
            ffiutil.terminateSubProcess(pid)
            -- Schedule cleanup of subprocess
            local collect_and_clean
            collect_and_clean = function()
                if ffiutil.isSubProcessDone(pid) then
                    if parent_read_fd then
                        ffiutil.readAllFromFD(parent_read_fd)
                    end
                    logger.dbg("collected previously dismissed subprocess")
                else
                    if parent_read_fd and ffiutil.getNonBlockingReadSize(parent_read_fd) ~= 0 then
                        ffiutil.readAllFromFD(parent_read_fd)
                        parent_read_fd = nil
                    end
                    UIManager:scheduleIn(5, collect_and_clean)
                    logger.dbg("previously dismissed subprocess not yet collectable")
                end
            end
            UIManager:scheduleIn(5, collect_and_clean)
        end
    end

    -- Reading-position carry: assigned after the autoscroll state exists (locals
    -- below finishStream in file order can't be captured here directly)
    local captureReadPosition

    local function finishStream()
        if stream_finished then return end
        stream_finished = true
        -- Capture the reader's spot BEFORE the dialog closes: if they paused the
        -- follow and were reading mid-response, the completion viewer lands there.
        -- Captured always, handed over only on the success path below.
        local read_pos_snippet, read_pos_occurrence
        -- (a run in the background has no window whose place could be kept,
        -- and must not hand one to whatever window opens next)
        if captureReadPosition and not pause.detached then
            read_pos_snippet, read_pos_occurrence = captureReadPosition()
        end
        cleanup()
        -- Off the wire immediately (all exit paths)
        if pause.release then pause.release() end

        -- Cancel pending UI update if any
        if ui_update_task then
            UIManager:unschedule(ui_update_task)
            ui_update_task = nil
        end
        -- (once: a window the Background button took away is closed already)
        if not pause.closed then
            pause.closed = true
            UIManager:close(streamDialog)
        end

        -- An error event that was a refused request's body (see the NDJSON
        -- branch): with the status marker the drain collected, it is reported
        -- as every other refused request, status and error code included. The
        -- message alone named no status, and the tips read the wrong case (an
        -- account out of credit got the rate-limit tip and Try again; seen in
        -- the real app on the device transport, 2026-11-12).
        if stream_error and not non200 and #error_body_lines > 0 and type(partial_data) == "string" then
            local marker_text = partial_data:match("X%-NON%-200%-STATUS:([^\r\n]*)")
            if marker_text then
                stream_error = self.non200Message(marker_text, table.concat(error_body_lines))
            end
            for _idx = #error_body_lines, 1, -1 do error_body_lines[_idx] = nil end
        end

        -- If unrecognized lines were buffered but no error marker fired, this was a
        -- genuine (if unusual) content stream — flush them so nothing is lost.
        if not non200 and #error_body_lines > 0 then
            for _idx = 1, #error_body_lines do
                table.insert(result_buffer, error_body_lines[_idx])
            end
            for _idx = #error_body_lines, 1, -1 do error_body_lines[_idx] = nil end
        end

        local result = table.concat(result_buffer):match("^%s*(.-)%s*$") or "" -- trim
        -- An emoji sent as an escape pair: each piece was joined as it came
        -- (KOReader's JSON decoder leaves the pair as two invalid halves);
        -- once more on the whole, for a pair split across two pieces
        result = require("koassistant.request.scope_resolver").joinSurrogates(result)
        -- A search with no prose after it leaves a dangling trailing marker
        do
            local marker = require("koassistant.api.response_parser").WEB_SEARCH_MARKER
            if #result >= #marker and result:sub(-#marker) == marker then
                result = result:sub(1, #result - #marker):match("^%s*(.-)%s*$") or ""
            end
        end

        if self.user_interrupted then
            if on_complete then on_complete(false, nil, _("Request cancelled by user.")) end
            return
        end

        if stream_error then
            -- An SSE/NDJSON error event set this; report it once, here, so error branches
            -- don't call on_complete a second time (double-handling / stacked popups).
            if not has_streamed_content or result == "" then
                if on_complete then on_complete(false, nil, stream_error) end
                return
            end
            -- The words the reader watched arrive stay theirs, under a notice
            -- that says why they stop (B193). An answer its provider had
            -- already called finished is whole.
            if not pause.ended then interrupted_detail = stream_error end
        end

        if non200 then
            -- Try to parse error from JSON in result
            -- The opening '{' may have been consumed by the NDJSON branch
            -- (it tries json.decode("{") which fails, silently dropping the line),
            -- so try prepending '{' if result doesn't start with it
            local json_candidate = result
            if result:sub(1, 1) ~= '{' then
                json_candidate = '{' .. result
            end

            local endPos = json_candidate:reverse():find("}")
            if endPos and endPos > 0 then
                local ok, j = pcall(json.decode, json_candidate:sub(1, #json_candidate - endPos + 1))
                if ok and type(j) == "table" then
                    -- Type-checked: luajson decodes JSON null to a truthy sentinel.
                    local err = (type(j.error) == "table" and type(j.error.message) == "string"
                            and j.error.message)
                        or (type(j.message) == "string" and j.message)
                        or nil
                    if err and err ~= "" then
                        -- Quota facts (bucket, limit, retry delay) live in error.details[].
                        local detail = require("koassistant.request.model_constraints").formatQuotaDetails(j)
                        if detail then err = err .. "\n\n" .. detail end
                        if on_complete then on_complete(false, nil, err) end
                        return
                    end
                end
            end

            -- Pattern match fallback: extract "message" value from raw text
            local msg = result:match('"message"%s*:%s*"([^"]+)"')
            if msg then
                if on_complete then on_complete(false, nil, msg) end
                return
            end

            if on_complete then on_complete(false, nil, result) end
            return
        end

        -- Check for empty result - this can happen if the stream completed
        -- but no content was received (e.g., API returned empty response or error)
        if result == "" then
            -- Log partial_data which might contain error info
            if partial_data and #partial_data > 0 then
                logger.dbg("Stream ended with no content but partial_data:", partial_data:sub(1, 500))
                -- Try to extract error from partial data
                if partial_data:sub(1, 1) == "{" then
                    local ok, j = pcall(json.decode, partial_data)
                    if ok and j and j.error then
                        local err_msg = j.error.message or j.error.code or json.encode(j.error)
                        if on_complete then on_complete(false, nil, err_msg) end
                        return
                    end
                end
            end
            -- Reasoning-only completion (#98): the model streamed thinking but the
            -- stream ended before any answer text. Say so instead of dumping the
            -- raw tail — and distinguish the token-exhaustion case (the thinking
            -- consumed the whole max_tokens budget) from an abnormal stream end.
            if #reasoning_buffer > 0 then
                local err
                if was_truncated then
                    err = _("The model spent its entire response limit on reasoning and never started the answer. Try again, or lower the reasoning effort.")
                else
                    err = _("The model produced only reasoning and no answer text. Try again.")
                end
                if on_complete then on_complete(false, nil, err) end
                return
            end
            if self.abnormal_stop then
                -- The provider stopped before any text (Gemini SAFETY, OpenAI content_filter):
                -- name the reason instead of "No response received"
                local ResponseParser = require("koassistant.api.response_parser")
                if on_complete then on_complete(false, nil, ResponseParser.stopError(self.abnormal_stop)) end
                return
            end
            local raw = partial_data and partial_data:match("^%s*(.-)%s*$") or ""
            if #raw > 0 then
                if on_complete then on_complete(false, nil, _("No response received. Raw: ") .. raw:sub(1, 200)) end
                return
            end
            if on_complete then on_complete(false, nil, _("No response received from AI")) end
            return
        end

        -- Detect mid-stream API errors (e.g., Gemini 500 arriving as raw multi-line JSON)
        -- Error text from unrecognized lines may be appended to result_buffer.
        -- Case 1: No real content was streamed — report as failure
        -- Case 2: Real content was streamed then error appended — strip error, mark truncated
        if not has_streamed_content then
            -- Whole response is an API error (e.g. 429 quota, 400) — surface the
            -- real message instead of dumping the raw JSON body ("Error: {").
            local apierr = extractApiError(result) or extractApiError(partial_data)
            if apierr then
                if on_complete then on_complete(false, nil, apierr) end
                return
            end
        else
            -- Provider-shape-agnostic (see _findTrailingApiError): the gate and the
            -- split position are now the SAME match, so an earlier '"error":' that
            -- is not an object can no longer send the split to the wrong offset.
            local error_pos = StreamHandler._findTrailingApiError(result)
            if error_pos then
                -- Content before the error key, minus any dangling brace/bracket
                -- that actually belongs to the error JSON (avoids leaving "{").
                local before = result:sub(1, error_pos - 1):match("^(.-)%s*$") or ""
                if before:match("^[%s{%[]*$") then
                    -- No real content preceded the error — it was a pure error response
                    local apierr = extractApiError(result) or extractApiError(partial_data)
                    if on_complete then on_complete(false, nil, apierr or _("API error")) end
                    return
                end
                -- Real content streamed then error appended — strip the error and
                -- mark the answer as PROVIDER-interrupted, not token-truncated.
                -- Extract before overwriting `result`: the error body lives in the
                -- tail we are about to discard.
                interrupted_detail = extractApiError(result) or extractApiError(partial_data) or true
                result = before
                logger.warn("Mid-stream API error detected after content, treating as interrupted:",
                    type(interrupted_detail) == "string" and interrupted_detail or "no detail")
            end
        end

        -- Reasoning the think machine never engaged on, split off before any
        -- notice is appended: a <think> block that starts mid-text (the machine
        -- detects a LEADING opener only; the non-stream path removes the block
        -- wherever it is), or an orphan </think> (template-opened reasoning: no
        -- opener ever streamed, so the reasoning streamed as answer text).
        if #reasoning_buffer == 0 and not think_tag_active then
            local answer, late_reasoning = require("koassistant.api.response_parser")
                .extractThinkTags(result)
            if answer ~= result then
                result = answer
                if late_reasoning then reasoning_buffer[1] = late_reasoning end
            end
        end

        -- Append the incomplete-response notice, naming the actual cause
        if interrupted_detail then
            local ResponseParser = require("koassistant.api.response_parser")
            result = result .. ResponseParser.interruptedNotice(
                type(interrupted_detail) == "string" and interrupted_detail or nil)
        elseif was_truncated then
            local ResponseParser = require("koassistant.api.response_parser")
            result = result .. ResponseParser.TRUNCATION_NOTICE
        elseif self.abnormal_stop then
            local ResponseParser = require("koassistant.api.response_parser")
            result = result .. ResponseParser.stopNotice(self.abnormal_stop)
        end

        -- Append Perplexity citation footnotes (captured during streaming)
        if perplexity_citations then
            local ResponseParser = require("koassistant.api.response_parser")
            result = result .. ResponseParser.formatCitations(perplexity_citations)
        end
        -- Perplexity Agent API: normalize its citation markers, list the cited results
        if web_prov.agent_results then
            local ResponseParser = require("koassistant.api.response_parser")
            result = ResponseParser.agentCitations(result, web_prov.agent_results)
        end

        -- Debug: Print token usage from accumulated SSE events
        if settings and settings.debug and usage_data then
            local DebugUtils = require("koassistant.core.debug_utils")
            print(string.format("[%s] Token usage: %s", provider_name or "Stream",
                DebugUtils.formatUsage(usage_data)))
        end

        -- Pass reasoning content as 4th arg, web_search_used as 5th, usage as 6th.
        local reasoning_content = #reasoning_buffer > 0
            and require("koassistant.request.scope_resolver").joinSurrogates(table.concat(reasoning_buffer)) or nil
        -- Web-search slot: provenance table when source details were captured, else
        -- plain true (legacy shape). Bare Perplexity citation URLs are folded in only
        -- when no titled search_results arrived for the same response.
        local search_used = nil
        if web_search_used then
            if #web_prov.sources == 0 and perplexity_citations then
                for _idx, url in ipairs(perplexity_citations) do
                    if type(url) == "string" and url ~= "" and not web_prov.seen[url] then
                        web_prov.seen[url] = true
                        table.insert(web_prov.sources, { url = url })
                    end
                end
            end
            if #web_prov.sources > 0 or #web_prov.queries > 0 then
                search_used = {
                    web_search = true,
                    sources = #web_prov.sources > 0 and web_prov.sources or nil,
                    queries = #web_prov.queries > 0 and web_prov.queries or nil,
                }
            else
                search_used = true
            end
        end
        -- Reading-position carry hand-over (success only): module slot, consumed
        -- once by the completion viewer's landing (TTL-guarded there — a stream
        -- that completes into a non-chat surface never consumes it).
        if read_pos_snippet then
            StreamHandler.pending_read_position = { snippet = read_pos_snippet,
                occurrence = read_pos_occurrence, ts = os.time() }
            logger.dbg("KOAssistant: stream read-position captured,", #read_pos_snippet,
                "bytes, occurrence:", read_pos_occurrence or 1)
        end
        if on_complete then on_complete(true, result, nil, reasoning_content, search_used, usage_data) end

        showInputTruncationNotice()

        -- Show any pending update popup (deferred during streaming)
        local ok, UpdateChecker = pcall(require, "koassistant.storage.update_checker")
        if ok and UpdateChecker and UpdateChecker.showPendingUpdate then
            UpdateChecker.showPendingUpdate()
        end
    end

    local function _closeStreamDialog()
        -- Stop / X after the stream already reached its end (the drain grace
        -- below, waiting for a trailing rate-limit marker) closes the dialog;
        -- it must not throw a complete answer away as "cancelled".
        if not completed then
            self.user_interrupted = true
        end
        finishStream()
    end

    -- The window leaves and the stream goes on (B930, the Background button):
    -- from here on nothing is drawn, and the end is told by the run's offer,
    -- never by a window. The state rides the pause table, which the poll
    -- loop's helpers hold already (that loop sits near LuaJIT's 60 upvalues).
    local function detach()
        if pause.detached then return end
        pause.detached = true
        if animation_task then
            UIManager:unschedule(animation_task)
            animation_task = nil
        end
        if pause.stop then
            pause.stop()
            pause.stop = nil
        end
        if ui_update_task then
            UIManager:unschedule(ui_update_task)
            ui_update_task = nil
        end
        if not pause.closed then
            pause.closed = true
            UIManager:close(streamDialog)
        end
    end

    -- The device goes to sleep with its radio while the run is in the
    -- background: this request can never complete. It is killed with no word
    -- to anybody (no completion runs), and the list sends the run's request
    -- again when Wi-Fi is back. An answer that already reached its end is
    -- left to finish.
    local function dropForSleep()
        if stream_finished or completed then return false end
        stream_finished = true
        cleanup()
        if pause.release then pause.release() end
        if ui_update_task then
            UIManager:unschedule(ui_update_task)
            ui_update_task = nil
        end
        if not pause.closed then
            pause.closed = true
            UIManager:close(streamDialog)
        end
        return true
    end

    -- Dialog size configuration (uses UIConstants for consistency): the chat
    -- window's own frame, whose inside is window_height tall (buildInChatFrame)
    local width, window_height, is_movable
    local large_dialog = settings and settings.large_stream_dialog ~= false
    if large_dialog then
        -- Large streaming dialog (95% of screen)
        width = UIConstants.CHAT_WIDTH()
        window_height = UIConstants.CHAT_HEIGHT()
        is_movable = false
    else
        -- Compact streaming dialog (same size as compact chat view)
        width = UIConstants.CHAT_WIDTH({ compact = true })
        window_height = UIConstants.COMPACT_DIALOG_HEIGHT()
        is_movable = true
    end

    local font_size = (settings and settings.response_font_size) or 20
    local auto_scroll = settings and settings.stream_auto_scroll == true

    -- Auto-scroll state: starts based on setting, can be toggled by user
    local auto_scroll_active = auto_scroll
    local page_scroll = settings and settings.stream_page_scroll ~= false  -- default true
    local page_top_line = 1  -- Top line of current auto-scroll page (page-based mode only)

    -- Display throttling for performance (affects both auto-scroll and manual modes)
    local display_interval_sec = ((settings and settings.display_interval_ms) or 250) / 1000
    local pending_ui_update = false

    -- Apply page-based scroll: advance page if overflowed, pad text to fill page, scroll
    -- Must be called after iw:setText(display, true) so widget dimensions are available.
    -- Uses scrollToBottom() instead of directly setting virtual_line_num, so the
    -- ScrollTextWidget's scroll indicator and position tracking stay in sync.
    -- This works because padding aligns text to the page boundary, making "bottom"
    -- equal to the correct page position.
    local function applyPageScroll(iw, display)
        local stw = iw.text_widget  -- ScrollTextWidget
        local inner = stw and stw.text_widget  -- TextBoxWidget
        if not inner or not inner.lines_per_page or inner.lines_per_page <= 0 then return end
        local lpp = inner.lines_per_page
        local total_lines = #(inner.vertical_string_list or {})

        -- Check if content overflowed current page
        if total_lines > page_top_line + lpp - 1 then
            while total_lines > page_top_line + lpp - 1 do
                page_top_line = page_top_line + lpp
            end
        end

        -- Pad text with empty lines to fill the current page.
        -- This creates the blank space for text to stream into.
        local page_end = page_top_line + lpp - 1
        if total_lines < page_end then
            iw:setText(display .. string.rep("\n", page_end - total_lines), true)
        end

        -- Scroll to current page via scrollToBottom (padding makes bottom = page position).
        -- Goes through InputText → ScrollTextWidget → TextBoxWidget chain,
        -- keeping scroll indicator and position tracking in sync.
        iw:scrollToBottom()
    end

    -- Paused in page mode: keep padding the CURRENT page — no page advance, no
    -- scroll. Without this, the paused tick's unpadded setText re-init hits
    -- TextBoxWidget's no-blank-at-end clamp (scrollViewToCharPos,
    -- max_empty_lines = 0) and yanks the frozen view up by however much of the
    -- page was still blank — "pressing Autoscroll OFF moves you up almost a
    -- whole page" (2026-08-15 device round). The reader's page stays put; text
    -- keeps filling it, and once real content passes the page end the padding
    -- condition stops applying by itself.
    local function holdPageScroll(iw, display, keep_charpos, keep_top)
        local stw = iw.text_widget
        local inner = stw and stw.text_widget
        if not inner or not inner.lines_per_page or inner.lines_per_page <= 0 then return end
        local lpp = inner.lines_per_page
        local total_lines = #(inner.vertical_string_list or {})
        local page_end = page_top_line + lpp - 1
        if total_lines < page_end then
            -- The unpadded setText that just ran clamp-yanked the view AND
            -- initTextBox's trailing resyncPos ("Get back possibly modified
            -- charpos and virtual_line_num") wrote the yanked position back
            -- onto the InputText — restore the reader's pre-tick position
            -- first, or the padded re-init below re-reads the yank and the
            -- freeze fails exactly as before (2026-08-15 second report)
            if keep_top then
                iw.charpos, iw.top_line_num = keep_charpos, keep_top
            end
            iw:setText(display .. string.rep("\n", page_end - total_lines), true)
        end
    end

    -- Reading-position carry (forward-declared above finishStream): when the
    -- reader paused the follow (setting off, button, or by scrolling) and the
    -- stream ends, capture the response text at the TOP of their current view.
    -- The completion viewer lands on that text instead of the reply anchor. A
    -- raw snippet is enough — the viewer extracts a render-safe anchor from it
    -- (this display is raw source text; the viewer may render markdown).
    -- Skipped while following (they're at the tail — the normal landing is
    -- right), before any content, in hidden streams, and during reasoning
    -- (that transcript isn't part of the final answer text).
    local keep_read_position = settings and settings.stream_keep_read_position ~= false
    captureReadPosition = function()
        if not keep_read_position or auto_scroll_active then return nil end
        if not first_content_received or hidden_streaming or in_reasoning_phase then return nil end
        local iw = streamDialog and streamDialog._input_widget
        -- The Markdown view reads its page's first words (the viewer lands on
        -- the page holding them, counting occurrences the same way)
        if iw and iw.markdown_stream then return iw:capturePosition() end
        local stw = iw and iw.text_widget
        local tb = stw and stw.text_widget
        local vsl = tb and tb.vertical_string_list
        local line = vsl and tb.virtual_line_num and vsl[tb.virtual_line_num]
        local charlist = tb and tb.charlist
        if not (line and line.offset and charlist and line.offset <= #charlist) then return nil end
        -- Reader never left the top (autoscroll off, or paused at line 1):
        -- there is no position to keep — the completion viewer opens at the
        -- top anyway, and a carried first-words anchor just breaks the page
        -- under any viewer-only prefix (recon 2b, 2026-08-16)
        if tb.virtual_line_num == 1 then return nil end
        -- offsets are CHAR indices into charlist (page padding sits at the end,
        -- so a real top line always points into content). The snippet starts at
        -- the EXACT top visible line: the completion viewer splits the holding
        -- paragraph at this very text (round 15c), so the landed page starts
        -- with the same words the reader had at the top of their view — a
        -- block-start snap here would cost paragraph-granularity ("misses by
        -- some lines", logged device round).
        local snippet = table.concat(charlist, "", line.offset, math.min(#charlist, line.offset + 320))
        if snippet:match("^%s*$") then return nil end
        -- Occurrence ordinal (2026-08-15): short anchors (Arabic especially)
        -- can repeat inside the reply — count how many times the anchor the
        -- viewer will extract from this snippet already occurred BEFORE the
        -- reader's line, so the completion viewer splits at THEIR occurrence
        -- instead of blindly at the first after the reply marker. Shared
        -- extractor (viewer export) so both sides count the same text.
        local occurrence
        local ok_v, Viewer = pcall(require, "koassistant.ui.chatgptviewer")
        local anchor = ok_v and Viewer.extractCarryAnchor
            and Viewer.extractCarryAnchor(snippet) or nil
        if anchor and line.offset > 1 then
            local prefix = table.concat(charlist, "", 1, line.offset - 1)
            occurrence = 1
            local from = 1
            while true do
                local s = prefix:find(anchor, from, true)
                if not s then break end
                occurrence = occurrence + 1
                from = s + 1
            end
        end
        return snippet, occurrence
    end

    -- Hidden streaming: build placeholder text with animated dots
    local hidden_animation = hidden_streaming and self:createWaitingAnimation()
    local hidden_animation_task = nil
    -- B2 (spoiler_posture_plan): the hidden display is a STABLE header (label +
    -- animated dots + note) with the reasoning transcript below it while reasoning
    -- streams (round 26: reasoning is let through -- it is not the output the
    -- hiding protects). Every writer composes this same shape, so repaints differ
    -- only in the dots frame and newly arrived reasoning -- no more
    -- placeholder/transcript alternation. The dots frame is owned by the 0.4s
    -- animation timer ALONE; chunk-driven repaints reuse the current frame, so
    -- the cadence stays steady no matter how chunks arrive.
    local hidden_frame = "."
    local function hiddenDisplay()
        local text = hiddenPlaceholder(hidden_frame)
        if in_reasoning_phase and #reasoning_buffer > 0 then
            text = text .. "\n\n" .. table.concat(reasoning_buffer)
        end
        return text
    end
    -- Phase-transition blank (reasoning->answer, web->answer, first content):
    -- swaps the visible buffer in normal mode. In hidden mode the header must
    -- never blank -- the wipe showed as a flash until the next throttled repaint.
    local function clearStreamDisplay()
        if pause.detached then return end
        if hidden_streaming and not hidden_output_visible then return end
        streamDialog._input_widget:setText("", true)
    end
    -- First real content: stop the waiting animation -- except in hidden mode,
    -- where the timer chain keeps running as the placeholder's single frame owner.
    local function stopWaitingAnimation()
        if hidden_streaming then return end
        if animation_task then
            UIManager:unschedule(animation_task)
            animation_task = nil
        end
    end

    -- Throttled UI update function - batches multiple chunks into single display refresh
    local function scheduleUIUpdate()
        if pending_ui_update or completed or pause.detached then return end
        pending_ui_update = true
        -- scheduleIn returns NOTHING (KOReader): the handle finishStream
        -- unschedules is the function itself, and a tick that still fires
        -- after the stream finished paints nothing (the sweep of 2026-11-06)
        local function tick()
            pending_ui_update = false
            ui_update_task = nil
            if not completed and not stream_finished and not pause.detached
                    and streamDialog and streamDialog._input_widget then
                local iw = streamDialog._input_widget
                local keep_charpos, keep_top
                if not auto_scroll_active and not iw.markdown_stream then
                    -- Preserve user's manual scroll position
                    iw:resyncPos()
                    -- Capture NOW: the unpadded setText below clamp-yanks the
                    -- view once the page padding vanishes (no-blank-at-end),
                    -- and initTextBox's trailing resyncPos writes the YANKED
                    -- position back onto the InputText — holdPageScroll
                    -- restores from these before re-initing with padding
                    keep_charpos, keep_top = iw.charpos, iw.top_line_num
                end
                local display
                if hidden_streaming and not hidden_output_visible then
                    -- Stable header with the reasoning transcript below it (B2,
                    -- composed in hiddenDisplay); the dots frame is not advanced
                    -- here -- the animation timer owns the cadence.
                    display = hiddenDisplay()
                else
                    -- During a web search, base the display on the answer so far rather
                    -- than the reasoning transcript — a search right after thinking shows
                    -- the clean status line, not reasoning with a status stuck to it
                    display = (in_reasoning_phase and not in_web_search_phase)
                        and table.concat(reasoning_buffer) or table.concat(result_buffer)
                    if in_web_search_phase and web_search_status then
                        -- Keep the search status visible across throttled repaints
                        -- (display-only suffix; result_buffer is never touched). The
                        -- "Found: <domains>" line hangs under the query line.
                        local status_suffix = web_search_status
                        if web_found_status then
                            status_suffix = status_suffix .. "\n" .. web_found_status
                        end
                        display = #display > 0 and (display .. "\n\n" .. status_suffix)
                            or status_suffix
                    end
                    -- The pause dots, unless words came since the pause tick looked
                    if pause.frame and #result_buffer + #reasoning_buffer == pause.n
                            and web_search_status == pause.status then
                        display = #display > 0 and (display .. "\n\n" .. pause.frame) or pause.frame
                    end
                end
                if iw.markdown_stream then
                    -- The rendered view decides when to re-render (line ends, a
                    -- floor between renders) and shows the last page while
                    -- following, the reader's page otherwise
                    iw.follow = auto_scroll_active
                    iw.waiting = pause.frame
                    iw:setText(display)
                else
                    iw:setText(display, true)

                    if not (hidden_streaming and not hidden_output_visible) then
                        if auto_scroll_active then
                            if page_scroll then
                                applyPageScroll(iw, display)
                            else
                                iw:scrollToBottom()
                            end
                        elseif page_scroll then
                            holdPageScroll(iw, display, keep_charpos, keep_top)
                        end
                    end
                end
            end
        end
        ui_update_task = tick
        UIManager:scheduleIn(display_interval_sec, tick)
    end

    -- Functions to toggle auto-scroll (forward declarations)
    local turnOffAutoScroll, turnOnAutoScroll

    turnOffAutoScroll = function(cause)
        if auto_scroll_active then
            auto_scroll_active = false
            logger.dbg("KOAssistant: stream autoscroll paused —", cause or "toggle")
            -- The rendered view learns it now, not at the next tick: a
            -- drawing it holds back (the floor between drawings) comes
            -- before that tick whenever the answer stops arriving for a
            -- moment, and showed the last page again right after the
            -- reader's step up
            local iw = streamDialog._input_widget
            if iw and iw.markdown_stream then iw.follow = false end
            -- Update button to show current state (OFF)
            local btn = streamDialog.button_table:getButtonById("scroll_control")
            if btn then
                btn:setText(_("Autoscroll OFF ↓"), btn.width)
                btn.callback = turnOnAutoScroll
                UIManager:setDirty(streamDialog, "ui")
            end
        end
    end

    turnOnAutoScroll = function()
        auto_scroll_active = true
        logger.dbg("KOAssistant: stream autoscroll resumed — toggle")
        local iw = streamDialog._input_widget
        if iw and iw.markdown_stream then
            -- The rendered view: the latest text, then its last page
            iw.follow = true
            iw:setText(in_reasoning_phase and table.concat(reasoning_buffer) or table.concat(result_buffer))
            iw:jumpToEnd()
        elseif iw then
            if page_scroll then
                -- Page-based: jump to the last page of content. Compose the
                -- hidden shape when a hidden stream's output is concealed —
                -- painting the raw buffers here flashed the concealed output
                -- (quiz answers) until the next throttled repaint re-hid it.
                local display
                if hidden_streaming and not hidden_output_visible then
                    display = hiddenDisplay()
                else
                    display = in_reasoning_phase and table.concat(reasoning_buffer) or table.concat(result_buffer)
                end
                iw:setText(display, true)
                local stw = iw.text_widget
                local inner = stw and stw.text_widget
                if inner and inner.lines_per_page and inner.lines_per_page > 0 then
                    local total_lines = #(inner.vertical_string_list or {})
                    if total_lines > inner.lines_per_page then
                        local pages = math.ceil(total_lines / inner.lines_per_page)
                        page_top_line = (pages - 1) * inner.lines_per_page + 1
                    else
                        page_top_line = 1
                    end
                else
                    page_top_line = 1
                end
                applyPageScroll(iw, display)
            else
                -- Bottom-scroll: just scroll to bottom
                iw:scrollToBottom()
            end
        end
        -- Update button to show current state (ON)
        local btn = streamDialog.button_table:getButtonById("scroll_control")
        if btn then
            btn:setText(_("Autoscroll ON ↓"), btn.width)
            btn.callback = turnOffAutoScroll
            UIManager:setDirty(streamDialog, "ui")
        end
    end

    -- Build buttons - always include Autoscroll toggle
    local dialog_buttons = {
        {
            {
                text = _("Stop"),
                id = "close",
                callback = _closeStreamDialog,
            },
            {
                -- Button shows current state, click toggles
                text = auto_scroll and _("Autoscroll ON ↓") or _("Autoscroll OFF ↓"),
                id = "scroll_control",
                callback = auto_scroll and turnOffAutoScroll or turnOnAutoScroll,
                koa_words = { _("Autoscroll ON ↓"), _("Autoscroll OFF ↓") },   -- (evenRow)
            },
        }
    }

    -- Quick-answer retry (input safety net S3): abandon this streamed answer and resend
    -- with quick posture (reasoning off / web off / tools off / preset model). Always
    -- present when a retry is possible; the ONLY disable is when the run is ALREADY quick
    -- (nothing to speed up). The resend itself is handled by queryChatGPT, which reads
    -- self.quick_retry_requested off this handler instance when the stream finishes.
    if settings and settings.quick_retry_available then
        table.insert(dialog_buttons[1], {
            text = settings.enable_emoji_icons and "\u{26A1}" or _("Quick"),
            id = "quick_retry",
            enabled = not settings.quick_already_active,
            callback = function()
                self.quick_retry_requested = true
                UIManager:show(require("ui/widget/infomessage"):new{
                    text = _("Quick answer, resending..."),
                    timeout = 2,
                })
                _closeStreamDialog()
            end,
        })
    end

    -- Add Show/Hide toggle for hidden streaming actions (e.g. quiz)
    if hidden_streaming then
        table.insert(dialog_buttons[1], 2, {
            text = _("Show"),
            id = "hidden_toggle",
            koa_words = { _("Show"), _("Hide") },   -- (evenRow)
            callback = function()
                hidden_output_visible = not hidden_output_visible
                local btn = streamDialog.button_table:getButtonById("hidden_toggle")
                if btn then
                    btn:setText(hidden_output_visible and _("Hide") or _("Show"), btn.width)
                    UIManager:setDirty(streamDialog, "ui")
                end
                -- Force immediate display update
                if streamDialog and streamDialog._input_widget then
                    local iw = streamDialog._input_widget
                    local display
                    if hidden_output_visible then
                        display = in_reasoning_phase and table.concat(reasoning_buffer) or table.concat(result_buffer)
                    else
                        display = hiddenDisplay()
                    end
                    iw:setText(display, true)
                    if hidden_output_visible and auto_scroll_active then
                        iw:scrollToBottom()
                    end
                end
            end,
        })
    end

    -- A request that may leave its window (B930): THE Background button, from
    -- the run's offer (settings.background), second in the row.
    -- A tap adds the task and takes this window away (detach); a request of
    -- the same run that starts later (sent again after a sleep, or at a limit
    -- the provider stated) finds the run away and shows no window at all.
    local offer = settings and settings.background
    local background_controls
    if offer then
        background_controls = {
            stop = _closeStreamDialog,
            sleep = dropForSleep,
            close = detach,
            -- the long-press list hangs from the button itself
            anchor = function()
                local button = streamDialog and streamDialog.button_table
                    and streamDialog.button_table:getButtonById("background")
                return button and button.dimen
            end,
        }
        if offer:open() then
            table.insert(dialog_buttons[1], 2, offer:button(background_controls))
        elseif offer:away() then
            pause.detached = true
        end
    end

    -- Title: the action being run, else the generic state line. Capped so the
    -- title ends on a whole character with its ellipsis: the title bar shows
    -- one line (titleBarLikeChat) and would cut a longer one itself. The cap
    -- counts display width, a 3- or 4-byte character (CJK, kana, Hangul) as
    -- two units.
    local stream_title = _("AI is responding")
    local req_title = settings and settings.request_title
    if type(req_title) == "string" and req_title:find("%S") then
        req_title = req_title:gsub("%s+", " "):match("^%s*(.-)%s*$")
        local units, kept = 0, {}
        stream_title = req_title
        for ch in req_title:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            units = units + (#ch >= 3 and 2 or 1)
            if units > 32 then
                stream_title = table.concat(kept) .. "…"
                break
            end
            kept[#kept + 1] = ch
        end
    end

    -- The window in the chat window's frame, its title bar as that window's
    -- and with the close button (buildInChatFrame)
    evenRow(dialog_buttons[1], width)
    streamDialog = buildInChatFrame(function(text_height)
        return InputDialog:new{
            title = stream_title,
            inputtext_class = markdown_stream and StreamMarkdown or StreamText,
            input_face = Font:getFace("infofont", font_size),

            -- size parameters
            width = width,
            text_height = text_height,
            is_movable = is_movable,

            -- behavior parameters
            readonly = true,
            fullscreen = false,
            allow_newline = true,
            add_nav_bar = false,
            cursor_at_end = true,
            add_scroll_buttons = true,
            condensed = true,
            auto_para_direction = true,
            scroll_by_pan = true,
            buttons = ownRows(dialog_buttons),
            -- The Markdown view's render options (koassistant/request/stream_markdown.lua)
            koa_stream = markdown_stream and {
                features = settings and settings.features,
                text_align = settings and settings.text_align,
                font_size = font_size,
            } or nil,
        }
    end, window_height, markdown_stream and "markdown" or "plain", _closeStreamDialog)
    if large_dialog then clampDialogToChatRegion(streamDialog) end
    if pause.detached then
        -- built, never shown: the task takes this request's Stop and its
        -- sleep rule in place of the dead request's
        offer:attach(background_controls)
    else
        UIManager:show(streamDialog)
    end

    -- Hook into scroll callbacks to auto-pause when user scrolls.
    -- Installed UNCONDITIONALLY (not only when the setting starts ON): the
    -- Autoscroll button can turn following on mid-stream, and without the hooks
    -- that state fought the reader — every repaint yanked the view back to the
    -- tail with no way to pause by scrolling. turnOffAutoScroll no-ops while
    -- following is already off, so the hooks are inert until it matters.
    --
    -- Directional rule: an UPWARD step input (button, key, swipe) while
    -- FOLLOWING pauses in place and is CONSUMED: "stop the page where it is"
    -- (the maintainer, 2026-08-15, and again on a reader with page keys,
    -- 2026-11-14: "while it does stop the autoscroll, it still ALSO scroll
    -- back one page"); looking back is the NEXT press, which scrolls normally
    -- once following is off. The same on every page, the first included.
    -- (Between 2026-11-06 and 2026-11-14, never released, the first step
    -- paused and scrolled in one press.) A DOWNWARD scroll pauses only when the
    -- view actually moved: page-down while sitting at the tail moves nothing,
    -- and silently stopping the follow there left the stream stalled exactly
    -- where the reader wanted it. Pan/drag is direct manipulation — it pauses
    -- AND honors the dragged position, never consumed.
    do
        -- The view's position: the plain widget's top line, the Markdown
        -- view's page (its inner widget is a ScrollHtmlWidget, with the same
        -- scrollText and onScrollUp the hooks below wrap)
        local function innerLineNum(stw)
            if stw and stw.htmlbox_widget then return stw.htmlbox_widget.page_number end
            local tb = stw and stw.text_widget
            return tb and tb.virtual_line_num
        end

        -- Hook scroll buttons on InputText (the dialog's △/▽ buttons call
        -- ScrollTextWidget:scrollUp/scrollDown directly, not scrollText, so the
        -- inner hooks below never see them).
        local original_scrollUp = streamDialog._input_widget.scrollUp
        streamDialog._input_widget.scrollUp = function(self_widget, ...)
            if auto_scroll_active then
                -- First upward press while following: stop in place, eat the scroll
                turnOffAutoScroll("scroll-up button")
                return
            end
            return original_scrollUp(self_widget, ...)
        end

        local original_scrollDown = streamDialog._input_widget.scrollDown
        streamDialog._input_widget.scrollDown = function(self_widget, ...)
            local before = innerLineNum(self_widget.text_widget)
            local res = original_scrollDown(self_widget, ...)
            if innerLineNum(self_widget.text_widget) ~= before then
                turnOffAutoScroll("scroll-down button")
            end
            return res
        end

        -- Hook the inner ScrollTextWidget for swipe, device key, and pan scrolling.
        -- Swipes and device keys dispatch directly to the inner widget (bypassing
        -- InputText), calling scrollText(). Pan/drag calls onPanReleaseText().
        -- The inner widget is recreated on every setText(), so we hook initTextBox
        -- to re-apply hooks to each new instance.
        local function hookInnerWidget(input_widget)
            local inner = input_widget.text_widget
            if not inner then return end

            local orig_scrollText = inner.scrollText
            if orig_scrollText then
                inner.scrollText = function(self_w, direction, ...)
                    if direction and direction < 0 then
                        if auto_scroll_active then
                            -- First upward step while following: stop in place
                            turnOffAutoScroll("swipe/key up")
                            return
                        end
                        return orig_scrollText(self_w, direction, ...)
                    end
                    local before = innerLineNum(self_w)
                    local res = orig_scrollText(self_w, direction, ...)
                    if innerLineNum(self_w) ~= before then
                        turnOffAutoScroll("swipe/key down")
                    end
                    return res
                end
            end

            -- Pan has no direction argument here; movement is the signal (an
            -- upward pan that can't move — already at the top — stays a no-op).
            local orig_onPanRelease = inner.onPanReleaseText
            if orig_onPanRelease then
                inner.onPanReleaseText = function(self_w, ...)
                    local before = innerLineNum(self_w)
                    local res = orig_onPanRelease(self_w, ...)
                    if innerLineNum(self_w) ~= before then
                        turnOffAutoScroll("pan")
                    end
                    return res
                end
            end

            -- Hook onScrollUp to catch the page-up key: a key press arrives
            -- here first, and ScrollTextWidget.onScrollUp() only calls
            -- scrollText() when virtual_line_num > 1, so on page 1 the
            -- scrollText hook above never fires — and upward pauses even
            -- without movement.
            local orig_onScrollUp = inner.onScrollUp
            if orig_onScrollUp then
                inner.onScrollUp = function(self_w, ...)
                    if auto_scroll_active then
                        -- First upward key while following: stop in place,
                        -- consume the event (true = handled, no propagation)
                        turnOffAutoScroll("page-up")
                        return true
                    end
                    return orig_onScrollUp(self_w, ...)
                end
            end
        end

        local original_initTextBox = streamDialog._input_widget.initTextBox
        streamDialog._input_widget.initTextBox = function(self_widget, ...)
            original_initTextBox(self_widget, ...)
            hookInnerWidget(self_widget)
        end
        hookInnerWidget(streamDialog._input_widget)
    end

    -- Set up waiting animation
    local animation = self:createWaitingAnimation()
    local function getWaitingText()
        if hidden_streaming and not hidden_output_visible then
            hidden_frame = hidden_animation:getNextFrame()
            return hiddenDisplay()
        end
        return self.waitingLine(pause.thought, animation:getNextFrame())
    end
    if not pause.detached then streamDialog._input_widget:setText(getWaitingText(), true) end
    local function updateAnimation()
        -- A Stop before the first token, a failed subprocess start and a Stop
        -- during hidden streaming end the stream without `completed`: the tick
        -- used to repaint the closed dialog every 0.4 s until KOReader restarted
        -- (and a window the Background button took away has nothing to move)
        if completed or stream_finished or pause.detached then return end
        if not first_content_received then
            streamDialog._input_widget:setText(getWaitingText(), true)
            UIManager:scheduleIn(Waiting.INTERVAL, updateAnimation)
        elseif hidden_streaming then
            -- Sole frame owner for the hidden placeholder (B2). Keep ticking even
            -- while the output is revealed (Show pressed) so the dots resume
            -- moving when the user hides it again; only paint when hidden.
            hidden_frame = hidden_animation:getNextFrame()
            if not hidden_output_visible then
                streamDialog._input_widget:setText(hiddenDisplay(), true)
            end
            UIManager:scheduleIn(Waiting.INTERVAL, updateAnimation)
        end
    end
    -- Holds the FUNCTION (UIManager:scheduleIn returns nothing and unschedule
    -- takes the action, as for poll_task): cleanup and stopWaitingAnimation
    -- drop the pending tick through it
    animation_task = updateAnimation
    UIManager:scheduleIn(Waiting.INTERVAL, updateAnimation)

    -- After the first words the stream redraws only while words come: on an
    -- e-reader that sleeps about 5 s after the last screen update, a pause
    -- (a web search, a slow provider) waited for the next tap (B709, #126).
    -- After PAUSE_TICKS quiet ticks the dots show after the text and move;
    -- words arriving take them away
    pause.dots = self:createWaitingAnimation()
    -- The title carries the waiting dots from the first words to the end
    -- (B752). A window that does not follow shows a page that stands still
    -- while the answer grows under it, and the pause dots stand after the
    -- text, off that page: nothing on screen said whether the answer was
    -- still arriving, and an e-reader that sleeps after its last screen
    -- update could doze in the middle of one. KOReader's own way to change a
    -- one-line title in place (TitleBar:setTitle: the text widget's text and
    -- a "ui" refresh of the bar alone).
    local title_dots = self:createWaitingAnimation()
    pause.stop = Waiting.tick(function()
        if completed or stream_finished or pause.detached then return false end
        if not first_content_received or hidden_streaming then return end
        local bar = streamDialog and streamDialog.title_bar
        if bar and bar.setTitle then
            bar:setTitle(stream_title .. " " .. title_dots.getNextFrame())
        end
        local n = #result_buffer + #reasoning_buffer
        if n ~= pause.n or web_search_status ~= pause.status then
            pause.n, pause.status, pause.quiet = n, web_search_status, 0
            pause.thought_before = pause.thought
            if pause.frame then
                pause.frame = nil
                scheduleUIUpdate()
            end
            return
        end
        pause.quiet = pause.quiet + 1
        if pause.quiet >= StreamHandler.PAUSE_TICKS then
            -- (a model that thinks again after its first words: its count so far)
            pause.frame = self.waitingLine(pause.thought ~= pause.thought_before and pause.thought or nil,
                pause.dots.getNextFrame())
            scheduleUIUpdate()
        end
    end)

    -- Mark streaming as active (for update checker to defer popups): one
    -- holder of the wire count, released at this stream's end
    pause.release = StreamHandler.wireHold()

    -- Start the subprocess
    pid, parent_read_fd = ffiutil.runInSubProcess(backgroundQueryFunc, true)

    if not pid then
        logger.warn("Failed to start background query process.")
        pause.release()  -- off the wire on subprocess failure
        cleanup()
        if not pause.closed then
            pause.closed = true
            UIManager:close(streamDialog)
        end
        if on_complete then on_complete(false, nil, _("Failed to start subprocess for request")) end
        return
    end

    -- Drain the pipe before the teardown (#106 follow-up). The forked fetch child
    -- writes RateLimits.PROTOCOL_MARKER BEFORE the body on the macOS raw-SSL path
    -- and AFTER it on the http.request path every device uses (koassistant/api/
    -- base.lua:backgroundRequest), where the body streams through an ltn12 sink and
    -- the headers only exist once it is gone. The line loop below returns out of the
    -- WHOLE poll callback at "data: [DONE]" and at every error branch, and
    -- finishStream() -> cleanup() SIGKILLs the child, so a trailing marker is lost,
    -- not merely unscanned: it has to be waited for. endStream() replaces every
    -- finishStream() call inside the poll loop. It harvests the tail already in hand
    -- and, when nothing has been learned yet, keeps the child and the descriptor
    -- alive for a bounded grace (ended early by the marker or by the child exiting).
    -- At least four polls AND at least half a second: the marker follows the last
    -- body chunk by the child's own return from http.request, so a reader who set
    -- the poll interval to 25 ms must not shrink the grace to 100 ms.
    local DRAIN_MAX_POLLS = math.max(4, math.ceil(0.5 / check_interval_sec))
    local marker_seen = false
    local drain_polls = 0
    local drainTick  -- forward declaration: scheduled by endStream, assigned below

    local function recordMarkerFields(fields)
        if type(fields) ~= "table" then return end
        marker_seen = true  -- the line arrived; whether it taught anything is separate
        -- Inline require: this closure family sits near the 60-upvalue cap.
        local RL = require("koassistant.request.rate_limits")
        local pname = settings and settings.provider_name
        local mname = settings and settings.model
        if RL.record(pname, mname, fields, "header") then
            logger.dbg("KOAssistant: stream learned per-minute allowance",
                RL.known(pname, mname).limit_tokens, "for", pname, mname or "?")
        end
    end

    --- Take every marker line OUT of the text (protocol, never prose: finishStream
    --- shows partial_data as "No response received. Raw: ...") and record it.
    local function harvestMarkers(text)
        if type(text) ~= "string" or text == "" then return text end
        local RL = require("koassistant.request.rate_limits")
        while true do
            -- Only a COMPLETE line, and only at a line start (a model quoting the
            -- prefix mid-line is content): a marker cut in half by a read boundary
            -- would decode a truncated number ("limit_tokens=80" out of 8000).
            local s = RL.findMarker(text)
            if not s or not text:find("\n", s, true) then return text end
            -- Strip the line even when it decodes to nothing: it is protocol,
            -- never prose, and must not reach the "Raw:" fallback string.
            local fields, cleaned = RL.extractMarker(text)
            text = cleaned
            marker_seen = true  -- a complete line arrived, so the drain can end
            if fields then recordMarkerFields(fields) end
        end
    end

    --- At teardown a marker cut off without its newline can never complete:
    --- drop it (never decode it) so it cannot reach the "Raw:" fallback either.
    local function dropHalfMarker(text)
        if type(text) ~= "string" or text == "" then return text end
        local RL = require("koassistant.request.rate_limits")
        local s = RL.findMarker(text)
        if not s then return text end
        local cut = text:sub(1, s - 1):gsub("\r?\n?$", "")
        return cut
    end

    local function endStream()
        partial_data = harvestMarkers(partial_data)
        -- Behind an error event the status line may still be on its way (the
        -- child writes it after the allowance marker): that marker alone does
        -- not end the wait then
        local awaiting_status = stream_error and not non200
            and not (type(partial_data) == "string" and partial_data:find("X-NON-200-STATUS:", 1, true))
        if (marker_seen and not awaiting_status) or not parent_read_fd or drain_polls >= DRAIN_MAX_POLLS then
            partial_data = dropHalfMarker(partial_data)
            finishStream()
            return
        end
        -- Ask whether the child is gone BEFORE looking at the pipe: a marker it
        -- writes between the two questions is then still seen as readable, and
        -- read by the tick below, instead of being finished over.
        local gone = pid and ffiutil.isSubProcessDone(pid)
        local avail = tonumber(ffiutil.getNonBlockingReadSize(parent_read_fd)) or 0
        if avail <= 0 and gone then
            partial_data = dropHalfMarker(partial_data)
            finishStream()  -- the child is gone: nothing more can arrive
            return
        end
        drain_polls = drain_polls + 1
        UIManager:scheduleIn(avail > 0 and 0 or check_interval_sec, drainTick)
        poll_task = drainTick
    end

    drainTick = function()
        poll_task = nil
        -- A cancel during the grace already finished the stream (and on device
        -- the pending tick cannot be unscheduled by handle: see poll_task).
        if stream_finished or self.user_interrupted then return end
        local avail = parent_read_fd
            and (tonumber(ffiutil.getNonBlockingReadSize(parent_read_fd)) or 0) or 0
        if avail > 0 then
            local bytes_read = tonumber(ffi.C.read(parent_read_fd, buffer_ptr, chunksize))
            if bytes_read and bytes_read > 0 then
                partial_data = partial_data .. ffi.string(buffer, bytes_read)
            end
        end
        endStream()
    end

    -- Polling function to check for data
    local function pollForData()
        if completed or self.user_interrupted then
            return
        end

        local readsize = ffiutil.getNonBlockingReadSize(parent_read_fd)
        if readsize > 0 then
            local bytes_read = tonumber(ffi.C.read(parent_read_fd, buffer_ptr, chunksize))
            if bytes_read < 0 then
                local err = ffi.errno()
                logger.warn("readAllFromFD() error: " .. ffi.string(ffi.C.strerror(err)))
                completed = true
                endStream()
                return
            elseif bytes_read == 0 then
                completed = true
                endStream()
                return
            else
                local data_chunk = ffi.string(buffer, bytes_read)
                -- Split lines with a position index over one immutable string:
                -- re-slicing partial_data per line copies the shrinking remainder
                -- every iteration — O(n²) when a 16KB chunk holds many SSE lines.
                -- partial_data gets the unconsumed tail at EVERY exit from this
                -- loop (break + each early return) — finishStream reads it for
                -- error diagnostics.
                local data = partial_data .. data_chunk
                local pos = 1
                -- Marker protocol, hoisted out of the line loop below: the elseif
                -- chain tests it once per line, and a file-local reference would
                -- add an upvalue to this closure (53 of LuaJIT's 60).
                local RL = require("koassistant.request.rate_limits")

                -- Process complete lines
                while true do
                    local line_end = data:find("[\r\n]", pos)
                    if not line_end then
                        partial_data = data:sub(pos)
                        break
                    end

                    local line = data:sub(pos, line_end - 1)
                    -- Handle both \r\n and \n line endings
                    pos = line_end + 1
                    if data:sub(line_end, line_end) == "\r" and
                       data:sub(line_end + 1, line_end + 1) == "\n" then
                        pos = line_end + 2  -- Skip both \r and \n
                    end

                    -- Parse SSE data line (handle both "data: " and "data:" formats)
                    local data_prefix_len = nil
                    if line:sub(1, 6) == "data: " then
                        data_prefix_len = 6
                    elseif line:sub(1, 5) == "data:" then
                        data_prefix_len = 5
                    end

                    if data_prefix_len then
                        local json_str = line:sub(data_prefix_len + 1):match("^%s*(.-)%s*$") -- trim
                        if json_str == '[DONE]' then
                            partial_data = data:sub(pos)
                            completed = true
                            endStream()
                            return
                        end

                        local ok, event = pcall(json.decode, json_str)
                        if ok and event then
                            -- Debug: Log SSE event structure (first few events only; the count of
                            -- a model's thinking comes about once a second for as long as it
                            -- thinks, and its first event says it all)
                            if settings and settings.debug and not first_content_received
                                    and not (pause.thought and self.thinkingTokens(event)) then
                                local preview = json_str:sub(1, 200)
                                if #json_str > 200 then preview = preview .. "..." end
                                print("SSE event:", preview)
                            end

                            -- Check for error response in SSE data (OpenRouter/OpenAI format)
                            if event.error then
                                local err_message = event.error.message or event.error.type or json.encode(event.error)
                                logger.warn("SSE error event received:", err_message)
                                partial_data = data:sub(pos)
                                completed = true
                                stream_error = err_message  -- finishStream reports it once
                                endStream()
                                return
                            elseif event.type == "error"
                                    and (type(event.message) == "string" or type(event.code) == "string") then
                                -- OpenAI Responses flat error event ({type:"error", code, message};
                                -- Anthropic's {type:"error", error:{…}} hits the branch above)
                                local err_message = event.message or event.code
                                logger.warn("Responses stream error event:", err_message)
                                partial_data = data:sub(pos)
                                completed = true
                                stream_error = err_message
                                endStream()
                                return
                            elseif event.type == "response.failed"
                                    and type(event.response) == "table"
                                    and type(event.response.error) == "table" then
                                -- OpenAI Responses terminal failure carrying the response object
                                local rerr = event.response.error
                                local err_message = rerr.message or rerr.code or "Request failed"
                                logger.warn("Responses stream failed:", err_message)
                                partial_data = data:sub(pos)
                                completed = true
                                stream_error = err_message
                                endStream()
                                return
                            end

                            -- Check for truncation before extracting content
                            if self:checkIfTruncated(event) then
                                was_truncated = true
                            end
                            self.abnormal_stop = self:abnormalStopReason(event) or self.abnormal_stop

                            -- Capture token usage from SSE events (provider-specific)
                            local DebugUtils = require("koassistant.core.debug_utils")
                            local event_usage = DebugUtils.extractUsage(event)
                            if event_usage then
                                -- Merge: later events may have more complete data
                                usage_data = usage_data or {}
                                if event_usage.input_tokens then usage_data.input_tokens = event_usage.input_tokens end
                                if event_usage.output_tokens then usage_data.output_tokens = event_usage.output_tokens end
                                if event_usage.total_tokens then usage_data.total_tokens = event_usage.total_tokens end
                                -- Round 26: reasoning_tokens was dropped here, so the
                                -- debug line never showed thinking on a streamed request
                                if event_usage.reasoning_tokens then usage_data.reasoning_tokens = event_usage.reasoning_tokens end
                                if event_usage.cache_read then usage_data.cache_read = event_usage.cache_read end
                                if event_usage.cache_creation then usage_data.cache_creation = event_usage.cache_creation end
                            end

                            -- How much a model has thought that shows nothing of it yet:
                            -- the waiting line's (pause.thought)
                            local thought = self.thinkingTokens(event)
                            if thought then pause.thought = (pause.thought or 0) + thought end

                            local content, reasoning = self:extractContentFromSSE(event)

                            -- Process <think> tags from R1-style models
                            content, reasoning = processThinkTags(content, reasoning)

                            -- Check for Gemini groundingMetadata (web search indicator)
                            -- Only set web_search_used if metadata contains actual search results
                            local gm = event.candidates and event.candidates[1] and event.candidates[1].groundingMetadata
                            if gm then
                                -- Check if search was actually performed (not just enabled)
                                if (gm.webSearchQueries and #gm.webSearchQueries > 0) or
                                   (gm.groundingChunks and #gm.groundingChunks > 0) or
                                   (gm.groundingSupports and #gm.groundingSupports > 0) then
                                    web_search_used = true
                                end
                            end

                            -- Capture Perplexity citations (top-level array in SSE events)
                            if event.citations and type(event.citations) == "table" and #event.citations > 0 then
                                perplexity_citations = event.citations
                                web_search_used = true
                            end

                            -- Z.AI: web_search results array on the final chunk
                            if type(event.web_search) == "table" and #event.web_search > 0 then
                                web_search_used = true
                            end

                            -- OpenRouter, DeepSeek: a citation in the delta, with or
                            -- without text on the same chunk
                            if self.hasCitation(event) then
                                web_search_used = true
                            end

                            -- Capture web-search source details for "Show Sources".
                            -- When a new source lands, refresh the live "Found: <domains>"
                            -- line and repaint so the wait shows what is turning up.
                            local prev_source_count = #web_prov.sources
                            harvestWebSources(event, web_prov)
                            if #web_prov.sources ~= prev_source_count then
                                web_found_status = webSourcesFoundLine(web_prov, settings and settings.enable_emoji_icons)
                                if in_web_search_phase then scheduleUIUpdate() end
                            end

                            -- Anthropic streams the search query as input_json_delta
                            -- fragments on the server_tool_use block: accumulate them and
                            -- upgrade the generic status line to show the live query.
                            -- Display-only; other providers never emit these events.
                            if event.type == "content_block_start" and event.content_block
                                    and event.content_block.type == "server_tool_use"
                                    and event.content_block.name == "web_search" then
                                web_query_block_idx = event.index
                                web_query_parts = {}
                            elseif web_query_block_idx and event.index == web_query_block_idx then
                                if event.type == "content_block_delta" and event.delta
                                        and event.delta.type == "input_json_delta"
                                        and type(event.delta.partial_json) == "string" then
                                    table.insert(web_query_parts, event.delta.partial_json)
                                    -- Tolerant extract: matches once the closing quote of the
                                    -- query value has streamed in; show it as the in-progress
                                    -- query (committed to the accumulated list on block-stop)
                                    local query = table.concat(web_query_parts):match('"query"%s*:%s*"(.-)"%s*[,}]')
                                    if query and #query > 0 then
                                        web_current_query = query
                                        rebuildWebSearchStatus()
                                        if in_web_search_phase then scheduleUIUpdate() end
                                    end
                                elseif event.type == "content_block_stop" then
                                    -- Commit the finished query to the accumulated list
                                    if type(web_current_query) == "string" and web_current_query ~= "" then
                                        table.insert(web_queries, web_current_query)
                                        web_current_query = nil
                                        rebuildWebSearchStatus()
                                    end
                                    web_query_block_idx = nil
                                    web_query_parts = nil
                                end
                            end

                            -- OpenAI Responses: the completed web_search_call item carries
                            -- its query — append it to the accumulated list (display-only)
                            if event.type == "response.output_item.done"
                                    and type(event.item) == "table"
                                    and event.item.type == "web_search_call"
                                    and type(event.item.action) == "table"
                                    and type(event.item.action.query) == "string"
                                    and event.item.action.query ~= "" then
                                table.insert(web_queries, event.item.action.query)
                                rebuildWebSearchStatus()
                                if in_web_search_phase then scheduleUIUpdate() end
                            end

                            -- Perplexity Agent API: its queries arrive complete on their own
                            -- event (display-only), and each finished search_results item
                            -- holds the ids its inline citations point at (footnotes at the
                            -- end; kept on web_prov, not a new local: closure upvalue cap)
                            if event.type == "response.reasoning.search_queries"
                                    and type(event.queries) == "table" then
                                for _idx, q in ipairs(event.queries) do
                                    if type(q) == "string" and q ~= "" then
                                        table.insert(web_queries, q)
                                    end
                                end
                                rebuildWebSearchStatus()
                                if in_web_search_phase then scheduleUIUpdate() end
                            elseif event.type == "response.output_item.done"
                                    and type(event.item) == "table"
                                    and event.item.type == "search_results"
                                    and type(event.item.results) == "table" then
                                web_prov.agent_results = web_prov.agent_results or {}
                                for _idx, result in ipairs(event.item.results) do
                                    table.insert(web_prov.agent_results, result)
                                end
                                if #event.item.results > 0 then web_search_used = true end
                            end

                            -- Handle reasoning content (displayed with header, saved separately)
                            if type(reasoning) == "string" and #reasoning > 0 then
                                table.insert(reasoning_buffer, require("koassistant.request.scope_resolver").joinSurrogates(reasoning))

                                -- Update UI with reasoning
                                if not first_content_received then
                                    first_content_received = true
                                    stopWaitingAnimation()
                                    in_reasoning_phase = true
                                    clearStreamDisplay()
                                    if auto_scroll_active then page_top_line = 1 end
                                end

                                scheduleUIUpdate()
                            end

                            -- DeepSeek: a search's queries arrive complete with its
                            -- call_started event: append them to the accumulated
                            -- list (display-only, as above)
                            do
                                local ds_choice = type(event.choices) == "table" and event.choices[1]
                                local ds_event = type(ds_choice) == "table" and ds_choice.server_tool_event
                                if type(ds_event) == "table" and ds_event.type == "call_started"
                                        and type(ds_event.call) == "table"
                                        and type(ds_event.call.action) == "table"
                                        and type(ds_event.call.action.queries) == "table" then
                                    for _idx, q in ipairs(ds_event.call.action.queries) do
                                        if type(q) == "string" and q ~= "" then
                                            table.insert(web_queries, q)
                                        end
                                    end
                                    rebuildWebSearchStatus()
                                    if in_web_search_phase then scheduleUIUpdate() end
                                end
                            end

                            -- Handle regular content
                            if type(content) == "string" and #content > 0 then
                                -- Check for web search marker
                                if content == "__WEB_SEARCH_START__"
                                        and has_streamed_content and self.isSearchEvidence(event) then
                                    -- Proof of a search that already ran (citations,
                                    -- grounding data), arriving after answer text:
                                    -- the search WAS used, and nothing starts. Read
                                    -- as a start, it closed the answer as "words
                                    -- before a search", and an answer under 80
                                    -- bytes was dropped as filler (B797: DeepSeek
                                    -- sends its citations with the closing chunk).
                                    web_search_used = true
                                elseif content == "__WEB_SEARCH_START__" then
                                    if not in_web_search_phase then
                                        -- Close the current prose segment: substantive
                                        -- pre-search text is kept behind an inline marker,
                                        -- short filler dropped (see closeWebSearchSegment)
                                        segment_start_idx = closeWebSearchSegment(result_buffer, segment_start_idx)
                                    end
                                    in_web_search_phase = true
                                    web_search_used = true
                                    if not first_content_received then
                                        first_content_received = true
                                        stopWaitingAnimation()
                                    end
                                    -- Display-only status, rendered as a suffix by scheduleUIUpdate
                                    -- so throttled repaints keep it visible (never enters
                                    -- result_buffer). Shows the accumulated query list (the
                                    -- provider handlers above append each search); this just
                                    -- ensures the header appears the moment a search starts.
                                    rebuildWebSearchStatus()
                                    scheduleUIUpdate()
                                else
                                    -- If transitioning from web search or reasoning to answer, clear display
                                    if in_web_search_phase then
                                        in_web_search_phase = false
                                        web_search_status = nil
                                        web_found_status = nil
                                        web_queries = {}
                                        web_current_query = nil
                                        clearStreamDisplay()
                                        if auto_scroll_active then page_top_line = 1 end
                                    end
                                    if in_reasoning_phase then
                                        in_reasoning_phase = false
                                        -- Clear the reasoning display and show answer
                                        clearStreamDisplay()
                                        if auto_scroll_active then page_top_line = 1 end
                                    end

                                    table.insert(result_buffer, require("koassistant.request.scope_resolver").joinSurrogates(content))
                                    has_streamed_content = true

                                    -- Update UI
                                    if not first_content_received then
                                        first_content_received = true
                                        stopWaitingAnimation()
                                        clearStreamDisplay()
                                        if auto_scroll_active then page_top_line = 1 end
                                    end

                                    scheduleUIUpdate()
                                end
                            end

                            if self.endsAnswer(event) then
                                pause.ended = true
                            elseif type(content) == "string" and #content > 0 then
                                pause.ended = nil  -- (words after it: not finished yet)
                            end
                        else
                            -- Its length only: a connection that breaks leaves
                            -- half a line of the answer here
                            logger.warn("KOAssistant: unreadable SSE line,", #json_str, "bytes")
                        end
                    elseif line:sub(1, 6) == "event:" then
                        -- Ignore SSE event lines
                    elseif line:sub(1, 3) == "id:" or line:sub(1, 6) == "retry:" then
                        -- SSE ids and reconnect hints (Qwen writes "id: N" per chunk;
                        -- they used to be buffered as unrecognized lines and flushed
                        -- into the saved answer at stream end)
                    elseif line:sub(1, 1) == ":" then
                        -- SSE comment/keep-alive
                    elseif line:sub(1, #RL.PROTOCOL_MARKER) == RL.PROTOCOL_MARKER then
                        -- Per-minute admission limits (docs/tpm_admission_plan.md): the
                        -- fetch child forwards the provider's rate-limit headers as one
                        -- marker line (before the body on macOS, after it elsewhere).
                        recordMarkerFields(RL.decodeMarker(line))
                    elseif line:sub(1, 1) == "{" then
                        -- Raw JSON line (NDJSON format - used by Ollama)
                        local ok, event = pcall(json.decode, line)
                        if ok and event then
                            -- Check for truncation
                            if self:checkIfTruncated(event) then
                                was_truncated = true
                            end
                            self.abnormal_stop = self:abnormalStopReason(event) or self.abnormal_stop

                            -- Capture token usage from NDJSON events
                            local DebugUtils = require("koassistant.core.debug_utils")
                            local event_usage = DebugUtils.extractUsage(event)
                            if event_usage then
                                usage_data = usage_data or {}
                                if event_usage.input_tokens then usage_data.input_tokens = event_usage.input_tokens end
                                if event_usage.output_tokens then usage_data.output_tokens = event_usage.output_tokens end
                                if event_usage.total_tokens then usage_data.total_tokens = event_usage.total_tokens end
                                -- Round 26: reasoning_tokens was dropped here, so the
                                -- debug line never showed thinking on a streamed request
                                if event_usage.reasoning_tokens then usage_data.reasoning_tokens = event_usage.reasoning_tokens end
                                if event_usage.cache_read then usage_data.cache_read = event_usage.cache_read end
                                if event_usage.cache_creation then usage_data.cache_creation = event_usage.cache_creation end
                            end

                            -- Check for error response: an "error", or before the
                            -- answer's first words a bare sentence, as seven
                            -- providers refuse a request (Mistral's {"detail": ..},
                            -- Cohere's {"message": ..}; an Ollama message is a table)
                            local refusal = event.error
                            if not refusal and not has_streamed_content then
                                refusal = require("koassistant.api.base").errorSentence(event)
                            end
                            if refusal then
                                -- Route the NDJSON error to the error path (like the SSE branch);
                                -- appending it to result_buffer would render it as the AI's answer
                                -- and save it to chat history. Ollama's event.error is usually a
                                -- plain string, but tolerate a table form (extract message/type).
                                local err_message = refusal
                                if type(err_message) == "table" then
                                    err_message = err_message.message or err_message.type or json.encode(err_message)
                                end
                                partial_data = data:sub(pos)
                                completed = true
                                stream_error = tostring(err_message)
                                -- This line may be a REFUSED request's whole body
                                -- (most providers answer a non-200 with one
                                -- JSON line): on the transport
                                -- every device uses it comes before the status
                                -- marker. Kept for finishStream, which reads it
                                -- with the marker's status once the drain has it.
                                table.insert(error_body_lines, line)
                                endStream()
                                return
                            -- Check for Ollama done signal
                            elseif event.done == true then
                                -- done_reason "length" = generation hit num_predict or the
                                -- context window (#98: Gemma-class models can spend the whole
                                -- window thinking — the truncation-aware empty-result message
                                -- needs this flag)
                                if event.done_reason == "length" then
                                    was_truncated = true
                                end
                                noteInputTruncation(event)
                                partial_data = data:sub(pos)
                                completed = true
                                endStream()
                                return
                            else
                                -- Try to extract streaming content
                                local content, reasoning = self:extractContentFromSSE(event)

                                -- Process <think> tags from R1-style models
                                content, reasoning = processThinkTags(content, reasoning)

                                -- Check for Gemini groundingMetadata (web search indicator)
                                if event.candidates and event.candidates[1] and event.candidates[1].groundingMetadata then
                                    web_search_used = true
                                end

                                -- Handle reasoning content (same logic as SSE handling)
                                if type(reasoning) == "string" and #reasoning > 0 then
                                    table.insert(reasoning_buffer, require("koassistant.request.scope_resolver").joinSurrogates(reasoning))

                                    if not first_content_received then
                                        first_content_received = true
                                        stopWaitingAnimation()
                                        in_reasoning_phase = true
                                        clearStreamDisplay()
                                        if auto_scroll_active then page_top_line = 1 end
                                    end

                                    scheduleUIUpdate()
                                end

                                -- Handle regular content
                                if type(content) == "string" and #content > 0 then
                                    if in_reasoning_phase then
                                        in_reasoning_phase = false
                                        clearStreamDisplay()
                                        if auto_scroll_active then page_top_line = 1 end
                                    end

                                    table.insert(result_buffer, require("koassistant.request.scope_resolver").joinSurrogates(content))
                                    has_streamed_content = true

                                    if not first_content_received then
                                        first_content_received = true
                                        stopWaitingAnimation()
                                        clearStreamDisplay()
                                        if auto_scroll_active then page_top_line = 1 end
                                    end

                                    scheduleUIUpdate()
                                end
                            end
                        else
                            -- Its length only (the line can be a piece of an
                            -- answer), and at debug level: the "{" that opens an
                            -- indented error body lands here on every such error
                            logger.dbg("KOAssistant: unreadable NDJSON line,", #line, "bytes")
                            -- The first line of an indented error body is a lone
                            -- "{" (Gemini, OpenAI): kept with the lines that
                            -- follow, so the body decodes whole at the status
                            -- marker and keeps the provider's error code. It was
                            -- dropped, and the sentence then came from a pattern,
                            -- without the code the account-limit tip reads.
                            if not has_streamed_content and #result_buffer == 0 then
                                table.insert(error_body_lines, line)
                            end
                        end
                    elseif line:sub(1, #PROTOCOL_NON_200) == PROTOCOL_NON_200 then
                        -- Prefer the clean message from the JSON error body that streamed in
                        -- before the marker (non-macOS path); mirrors the non-streaming consumer
                        -- in koassistant/request/gpt_query.lua. macOS sends only the marker (no body), so
                        -- error_body_lines is empty and we fall back to the marker text, which is
                        -- already clean ("HTTP <code>: <message>" from BaseHandler.formatNon200).
                        -- After words of an answer the line is no refusal: the
                        -- connection broke, and a line cut in half is all that
                        -- error_body_lines can hold.
                        local clean = self.non200Message(line:sub(#PROTOCOL_NON_200 + 1),
                            not has_streamed_content and table.concat(error_body_lines) or nil)
                        -- (cleared in place: closures hold these upvalues by reference)
                        for _idx = #error_body_lines, 1, -1 do error_body_lines[_idx] = nil end
                        if has_streamed_content then
                            stream_error = clean
                        else
                            non200 = true
                            -- result_buffer must hold ONLY the clean message.
                            for _idx = #result_buffer, 1, -1 do result_buffer[_idx] = nil end
                            table.insert(result_buffer, clean)
                        end
                        partial_data = data:sub(pos)
                        completed = true
                        endStream()
                        return
                    else
                        if #line:match("^%s*(.-)%s*$") > 0 then
                            -- Buffer separately, NOT into result_buffer. On non-macOS a non-200
                            -- JSON error body streams in as "unrecognized" lines before the
                            -- PROTOCOL_NON_200 marker; inserting it into result_buffer dumps
                            -- garbled JSON fragments into the viewer.
                            table.insert(error_body_lines, line)
                            -- warn once per stream (issue #104: warn always reaches
                            -- crash.log), and its length alone: a line that is no
                            -- event can be a piece of the answer
                            if #error_body_lines == 1 then
                                logger.warn("Unrecognized line format:", #line, "bytes")
                            end
                            logger.dbg("Unrecognized line:", line)
                        end
                    end
                end
            end
        elseif readsize == 0 then
            -- No data available, check if subprocess is done
            if ffiutil.isSubProcessDone(pid) then
                completed = true
                endStream()
                return
            end
        else
            -- Error reading
            local err = ffi.errno()
            logger.warn("Error reading from parent_read_fd:", err, ffi.string(ffi.C.strerror(err)))
            completed = true
            endStream()
            return
        end

        -- Schedule next poll
        UIManager:scheduleIn(check_interval_sec, pollForData)
        poll_task = pollForData
    end

    -- Start polling
    UIManager:scheduleIn(check_interval_sec, pollForData)
    poll_task = pollForData
end

--- Check if an SSE event indicates the response was truncated (max tokens)
--- @param event table: Parsed JSON event
--- @return boolean truncated
function StreamHandler:checkIfTruncated(event)
    -- OpenAI/DeepSeek format: finish_reason = "length" (Mistral's
    -- "model_length" too: the parser's one rule)
    local choice = event.choices and event.choices[1]
    if type(choice) == "table"
            and require("koassistant.api.response_parser").isCutReason(choice.finish_reason) then
        return true
    end

    -- Anthropic format: message_stop event with stop_reason = "max_tokens"
    if event.type == "message_stop" or event.type == "message_delta" then
        if event.delta and event.delta.stop_reason == "max_tokens" then
            return true
        end
    end

    -- OpenAI Responses format: terminal event carries the full response object;
    -- status "incomplete" with reason max_output_tokens = output cap hit
    local resp = event.response
    if type(resp) == "table" and resp.status == "incomplete"
            and type(resp.incomplete_details) == "table"
            and resp.incomplete_details.reason == "max_output_tokens" then
        return true
    end

    -- Gemini format: finishReason = "MAX_TOKENS"
    local gemini_candidate = event.candidates and event.candidates[1]
    if gemini_candidate and gemini_candidate.finishReason == "MAX_TOKENS" then
        return true
    end

    -- Cohere format: the closing event, delta.finish_reason = "MAX_TOKENS"
    if event.type == "message-end" and type(event.delta) == "table"
            and event.delta.finish_reason == "MAX_TOKENS" then
        return true
    end

    return false
end

--- Whether an event says the provider has finished the answer, for whatever
--- reason: what the connection does after it takes nothing from the answer (B193).
--- (JSON null decodes to a function: only a string is a reason.)
--- @param event table Parsed JSON event
--- @return boolean
function StreamHandler.endsAnswer(event)
    local kind = event.type
    if kind == "message_stop" or kind == "message-end"
            or kind == "response.completed" or kind == "response.incomplete" then
        return true
    end
    local function given(holder, field)
        return type(holder) == "table" and type(holder[field]) == "string" and holder[field] ~= ""
    end
    return given(type(event.choices) == "table" and event.choices[1], "finish_reason")
        or given(event.delta, "stop_reason")
        or given(type(event.candidates) == "table" and event.candidates[1], "finishReason")
end

--- The abnormal finish reason an event carries, if any (parity audit F059/F276):
--- OpenAI choices[].finish_reason, Anthropic message_delta.delta.stop_reason,
--- Gemini candidates[].finishReason, a Gemini promptFeedback.blockReason
--- (the prompt itself rejected: no candidates ever arrive), or Cohere's
--- message-end.delta.finish_reason, with the words it puts beside ERROR.
--- @param event table Parsed JSON event
--- @return string|nil
function StreamHandler:abnormalStopReason(event)
    local ResponseParser = require("koassistant.api.response_parser")
    local choice = event.choices and event.choices[1]
    local reason = type(choice) == "table" and choice.finish_reason or nil
    if not reason and type(event.delta) == "table"
            and (event.type == "message_delta" or event.type == "message_stop") then
        reason = event.delta.stop_reason
    end
    if not reason and type(event.delta) == "table" and event.type == "message-end" then
        reason = event.delta.finish_reason
        if reason == "ERROR" and type(event.delta.error) == "string" and event.delta.error ~= "" then
            reason = "ERROR: " .. event.delta.error
        end
    end
    local candidate = event.candidates and event.candidates[1]
    if not reason and type(candidate) == "table" then
        reason = candidate.finishReason
    end
    if not reason and type(event.promptFeedback) == "table"
            and type(event.promptFeedback.blockReason) == "string" and event.promptFeedback.blockReason ~= "" then
        reason = "prompt blocked: " .. event.promptFeedback.blockReason
    end
    return ResponseParser.abnormalStop(reason)
end

--- A url_citation annotation in an OpenAI-shaped delta: OpenRouter's web
--- search, and DeepSeek's own, which sends its citations with the closing chunk.
--- @param event table: Parsed JSON event
--- @return boolean
function StreamHandler.hasCitation(event)
    local choice = type(event) == "table" and type(event.choices) == "table" and event.choices[1]
    local delta = type(choice) == "table" and choice.delta
    if type(delta) ~= "table" or type(delta.annotations) ~= "table" then return false end
    for _idx, annotation in ipairs(delta.annotations) do
        if type(annotation) == "table" and annotation.type == "url_citation" then
            return true
        end
    end
    return false
end

--- Whether an event is PROOF of a search that already ran (citations, Gemini's
--- grounding data), as against the start of one (a tool call, a search event).
--- Both give the search-start marker. Before any answer text the proof opens the
--- search line like a start; after it the poll loop only notes that a search was
--- used: the text before a start is "words before a search" (kept behind an
--- inline marker, or dropped as filler under 80 bytes), and that is the whole
--- answer when the proof comes last.
--- @param event table: Parsed JSON event
--- @return boolean
function StreamHandler.isSearchEvidence(event)
    if StreamHandler.hasCitation(event) then return true end
    local candidate = type(event) == "table" and type(event.candidates) == "table" and event.candidates[1]
    return type(candidate) == "table" and type(candidate.groundingMetadata) == "table"
end

--- The tokens of thinking an event reports (Anthropic's running count, about one
--- a second while a model thinks: each states the tokens since the one before).
--- @param event table: Parsed JSON event
--- @return number|nil
function StreamHandler.thinkingTokens(event)
    local delta = type(event) == "table" and event.type == "content_block_delta" and event.delta
    -- (an event that carries text has null there, which the app's JSON decoder
    -- hands over as a function)
    if type(delta) == "table" and delta.type == "thinking_delta" and type(delta.estimated_tokens) == "number"
            and delta.estimated_tokens > 0 then
        return delta.estimated_tokens
    end
    return nil
end

--- The waiting line: the dots, and before them how much the model has thought so
--- far where it says so. The count stands first, so only the dots move at each step.
--- @param tokens number|nil
--- @param frame string: the waiting dots as they stand
--- @return string
function StreamHandler.waitingLine(tokens, frame)
    if not tokens then return frame end
    local digits = string.format("%d", tokens)
    local grouped = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return T(_("Thinking: about %1 tokens so far"), grouped) .. " " .. frame
end

--- Extract content from SSE event based on provider format
--- @param event table: Parsed JSON event
--- @return string|nil content, string|nil reasoning_content
--- Returns: (content, nil) for regular content
---          (nil, reasoning) for reasoning-only chunks
---          (content, reasoning) if both present in same event
function StreamHandler:extractContentFromSSE(event)
    -- OpenAI Responses API (/v1/responses): semantic event types; `delta` is a
    -- STRING here (Chat Completions' delta is a table, so the branches below
    -- would silently miss these). Only three event types carry displayable
    -- signal; every other lifecycle event returns nothing.
    local ev_type = event.type
    if type(ev_type) == "string" and ev_type:sub(1, 9) == "response." then
        if ev_type == "response.output_text.delta" then
            if type(event.delta) == "string" and event.delta ~= "" then
                return event.delta, nil
            end
            return nil, nil
        end
        if ev_type == "response.reasoning_summary_text.delta" then
            -- Summaries are not requested in R1/R2; supported for forward-compat
            if type(event.delta) == "string" and event.delta ~= "" then
                return nil, event.delta
            end
            return nil, nil
        end
        if ev_type == "response.output_item.added" and type(event.item) == "table"
                and event.item.type == "web_search_call" then
            return "__WEB_SEARCH_START__", nil
        end
        -- Perplexity Agent API: a search starts with its queries event
        if ev_type == "response.reasoning.search_queries" then
            return "__WEB_SEARCH_START__", nil
        end
        return nil, nil
    end

    -- OpenAI/DeepSeek/xAI format: choices[0].delta.content
    local choice = event.choices and event.choices[1]
    if choice then
        -- DeepSeek's own web search (deepseek_web_search): a server-side call
        -- starts. Its progress rides choice.server_tool_event next to an empty
        -- delta (call_started, then call_completed with the results).
        local tool_event = type(choice) == "table" and choice.server_tool_event
        if type(tool_event) == "table" and tool_event.type == "call_started"
                and type(tool_event.call) == "table"
                and tool_event.call.type == "deepseek_web_search" then
            return "__WEB_SEARCH_START__", nil
        end

        -- A finish_reason on this chunk is read by checkIfTruncated and
        -- abnormalStopReason; the chunk's own delta still counts (the sweep of
        -- 2026-11-06: a host that sends the last words with the stop lost them;
        -- an empty delta returns nothing below, as before)
        local delta = choice.delta
        if type(delta) == "table" then
            -- Check for web search tool calls (OpenAI/xAI)
            -- xAI uses "live_search" type
            if type(delta.tool_calls) == "table" then
                for _idx, tool_call in ipairs(delta.tool_calls) do
                    if tool_call.type == "web_search" or tool_call.type == "live_search" or
                       (tool_call["function"] and (tool_call["function"].name == "web_search" or tool_call["function"].name == "live_search")) then
                        return "__WEB_SEARCH_START__", nil
                    end
                end
            end

            -- Check for OpenRouter web search annotations (url_citation)
            -- OpenRouter uses Exa search via :online suffix, annotations appear in delta
            -- (DeepSeek's own web search sends the same shape with its closing
            -- chunk). Only on a chunk without text of its own, so no text is lost;
            -- the poll loop reads the marker as proof of a past search once
            -- answer text has streamed (isSearchEvidence).
            if type(delta.annotations) == "table"
                    and not (type(delta.content) == "string" and delta.content ~= "") then
                for _idx, annotation in ipairs(delta.annotations) do
                    if type(annotation) == "table" and annotation.type == "url_citation" then
                        return "__WEB_SEARCH_START__", nil
                    end
                end
            end

            -- DeepSeek/OpenRouter: reasoning_content or reasoning comes alongside regular content
            local reasoning = delta.reasoning_content or delta.reasoning
            local content = delta.content
            -- llama.cpp streams "content": null in its role-priming chunk; luajson
            -- decodes JSON null to a truthy function sentinel (issue #93)
            if type(reasoning) ~= "string" then reasoning = nil end
            if type(content) ~= "string" and type(content) ~= "table" then content = nil end

            -- Handle structured content blocks (Mistral Magistral)
            if type(content) == "table" then
                local text_parts, think_parts = {}, {}
                for _idx, block in ipairs(content) do
                    if type(block) == "table" then
                        if block.type == "thinking" and block.thinking then
                            for _j, t in ipairs(block.thinking) do
                                if t.text then table.insert(think_parts, t.text) end
                            end
                        elseif block.type == "text" and block.text then
                            table.insert(text_parts, block.text)
                        elseif block.text then
                            table.insert(text_parts, block.text)
                        end
                    end
                end
                content = #text_parts > 0 and table.concat(text_parts) or nil
                local think = #think_parts > 0 and table.concat(think_parts) or nil
                if content or think then return content, think end
            end

            if reasoning or content then
                return content, reasoning
            end
        end
    end

    -- Anthropic format: Check for thinking block start (no content yet, just marker)
    if event.type == "content_block_start" and event.content_block then
        if event.content_block.type == "thinking" then
            -- Initial thinking text might be in the block
            local text = event.content_block.thinking
            return nil, text  -- May be nil, that's okay
        end
        -- Web search tool use indicator
        -- Note: Anthropic uses "server_tool_use" for built-in tools like web_search,
        -- and "tool_use" for user-defined tools
        local block_type = event.content_block.type
        if block_type == "tool_use" or block_type == "server_tool_use" then
            if event.content_block.name == "web_search" then
                return "__WEB_SEARCH_START__", nil
            end
        end
    end

    -- Anthropic format: content_block_stop indicates tool finished executing
    if event.type == "content_block_stop" then
        -- This could be end of tool execution; caller tracks state
        -- Return nil, nil - the next content_block_start with type="text" will clear search phase
    end

    -- Anthropic format: delta.text or delta.thinking
    local anthropic_delta = event.delta
    if anthropic_delta then
        if anthropic_delta.thinking then
            -- This is thinking/reasoning content
            return nil, anthropic_delta.thinking
        end
        if anthropic_delta.text then
            return anthropic_delta.text, nil
        end
    end

    -- Cohere format: delta.message.content, a table with a piece of the text or
    -- of the thinking (content-start's is empty; a citation has no content)
    local cohere_message = type(event.delta) == "table" and event.delta.message
    local cohere_content = type(cohere_message) == "table" and cohere_message.content
    if type(cohere_content) == "table" then
        local text, thinking = cohere_content.text, cohere_content.thinking
        if type(text) ~= "string" or text == "" then text = nil end
        if type(thinking) ~= "string" or thinking == "" then thinking = nil end
        if text or thinking then return text, thinking end
    end

    -- Anthropic message event: content[0].text or content[0].thinking
    local anthropic_content = event.content and event.content[1]
    if anthropic_content then
        if anthropic_content.type == "thinking" and anthropic_content.thinking then
            return nil, anthropic_content.thinking
        end
        if anthropic_content.text then
            return anthropic_content.text, nil
        end
    end

    -- Gemini format: candidates[0].content.parts[0].text
    -- Parts with thought=true are thinking/reasoning
    local gemini_candidate = event.candidates and event.candidates[1]
    if gemini_candidate then
        local parts = gemini_candidate.content and gemini_candidate.content.parts

        -- Check for Google Search grounding (web search indicator)
        -- Only show search indicator if metadata contains actual search results
        -- and no content in this chunk (to not lose text)
        local gm = gemini_candidate.groundingMetadata
        if gm then
            -- Check if search was actually performed
            local search_used = (gm.webSearchQueries and #gm.webSearchQueries > 0) or
                               (gm.groundingChunks and #gm.groundingChunks > 0) or
                               (gm.groundingSupports and #gm.groundingSupports > 0)
            if search_used then
                local has_content = false
                if parts then
                    for _idx, part in ipairs(parts) do
                        if part.text and part.text ~= "" then
                            has_content = true
                            break
                        end
                    end
                end
                if not has_content then
                    return "__WEB_SEARCH_START__", nil
                end
            end
        end

        if parts then
            local content_text = nil
            local reasoning_text = nil

            for _idx, part in ipairs(parts) do
                if part.text then
                    if part.thought then
                        -- Thinking/reasoning part
                        reasoning_text = (reasoning_text or "") .. part.text
                    else
                        -- Regular content part
                        content_text = (content_text or "") .. part.text
                    end
                end
            end

            if content_text or reasoning_text then
                return content_text, reasoning_text
            end
        end
    end

    -- Ollama format: message.content (NDJSON streaming). Models run with the
    -- native think API deliver reasoning in message.thinking instead of inline
    -- <think> tags — capture it so a thinking-only stream isn't invisible (#98).
    -- Type-checked: luajson decodes JSON null to a truthy sentinel.
    local ollama_message = event.message
    if ollama_message then
        local o_content = ollama_message.content
        if type(o_content) ~= "string" or o_content == "" then o_content = nil end
        local o_thinking = ollama_message.thinking
        if type(o_thinking) ~= "string" or o_thinking == "" then o_thinking = nil end
        if o_content or o_thinking then
            return o_content, o_thinking
        end
    end

    return nil, nil
end

return StreamHandler
