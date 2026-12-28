local BookTools = require("koassistant.tools.book_tools")
local BookSettings = require("koassistant.books.book_settings")
local ConfigHelper = require("koassistant.core.config_helper")
local Constants = require("koassistant.core.constants")
local DebugUtils = require("koassistant.core.debug_utils")
local ModelConstraints = require("koassistant.request.model_constraints")
local ResponseParser = require("koassistant.api.response_parser")
local ScopeResolver = require("koassistant.request.scope_resolver")
local ToolWire = require("koassistant.api.tool_wire")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local BookToolRunner = {}

-- Lookup-effort dial (tools_ux_plan.md §2): features.tool_lookup_effort scales how much
-- searching a session may do. turns/calls cap the loop (both modes); bundle_chars caps
-- the phase-2 context bundle (gather only — individual tool caps of 8K/read target and
-- 180-char snippets bound each call, but nothing else bounds the session total).
-- "standard" = the former hard constants; unknown/missing values fall back to it.
-- The whole-text path's size is the reader's own setting (wholeTextLimit), not the
-- effort's (B402).
local EFFORT_BUDGETS = {
    quick    = { turns = 2, calls = 4,  bundle_chars = 32000 },
    standard = { turns = 6, calls = 8,  bundle_chars = 32000 },
    thorough = { turns = 10, calls = 16, bundle_chars = 48000 },
}
-- A search about a passage starts from this much of the text before it (characters).
local RUN_UP_CHARS = 5000
local function budgetFor(features)
    return EFFORT_BUDGETS[(features or {}).tool_lookup_effort] or EFFORT_BUDGETS.standard
end
BookToolRunner.budgetFor = budgetFor  -- exposed for unit tests

-- What is left, said with every round's results: lookups AND rounds. Told the lookups alone
-- the model planned for rounds it did not have, and its search was cut off in the middle
-- (20 of 48 typed questions, B992).
local function budgetLeft(budget, turns, calls)
    local rounds = math.max(0, budget.turns - turns)
    local left = string.format("%d of %d lookups and %d of %d rounds remaining",
        math.max(0, budget.calls - calls), budget.calls, rounds, budget.turns)
    if rounds == 1 then
        left = left .. ". The next round is the last one: ask for everything you still need in it, "
            .. "and read the pages the hits point to rather than only searching again."
    end
    return left
end
BookToolRunner._budgetLeft = budgetLeft  -- exposed for unit tests
-- Diagnostic blocks (lookups trace, raw tool-result dump, token usage) are emitted only
-- when features.tool_workflow_diagnostics is on (gated in finish()); off by default. The dump
-- can contain raw book-text snippets, so it must never ship on for ordinary users.
local VERBOSE_TOOL_OUTPUT = true
local VERBOSE_SECTION_MAX_CHARS = 256
local SHOW_TURN_TOKEN_USAGE = true

--- Whether an answer that searches the text is one conversation (B1073): the model looks
--- things up while it works on its answer, in the window the answer comes in, and writes it
--- there. false = every search in two steps: rounds that only collect, then a request of its
--- own for the answer (which stays the way where one conversation cannot be had: below,
--- oneConversation).
BookToolRunner.ONE_CONVERSATION = true

-- What one conversation is told. The same working advice as the gather's below, plus the
-- one decision a gather round does not have: whether to look at all.
local TOOL_INSTRUCTIONS = [[


LOOKING THINGS UP: You can look things up in the text the reader has open, with three tools: toc lists its contents, search_text finds words, read_around reads the pages around a hit or a page number.
First decide whether the message asks what the text says, shows or argues. If it does, look that up before you answer, unless it already stands in this conversation. If it does not, these tools have nothing to add: what lies outside the text (its author, its times, what a word or an idea means in general) you answer without them, even where the text speaks of the same thing, and so you do with a wish about your last answer (shorter, simpler, in other words).
Batch related lookups in one call. To find a chapter or essay by its title, call toc with title_contains rather than searching the text for the title. A hit is one sentence: read around the hits that seem to answer, with enough pages to hold the whole scene or argument, before you answer from them. When what you read raises a question that matters for the answer, look that up too. Every tool result carries a notes field stating what it could not search, list or read: a search that finds nothing under such a note proves nothing.
When you have what the answer needs, answer. Mention a limit of the lookups only where it bears on the answer; never describe the lookups themselves, their caps or hit counts.]]

-- Reading-scope clause appended to the tool instructions. "current" enforces spoiler safety
-- (the model is also clamped in BookTools); "full" lets it use the whole document.
local SCOPE_NOTE_CURRENT = " The tools can only read pages up to the user's current reading position; do not request or claim access to later pages."
local SCOPE_NOTE_FULL = " The tools can read the entire document."
-- "part" = the pages the reader picked for this run (a section, a range of sections, B148).
local SCOPE_NOTE_PART = " The tools can only read the part of the document the user chose for this task; do not request or claim access to its other pages."
local function scopeNote(reading_scope)
    if reading_scope == "part" then return SCOPE_NOTE_PART end
    return reading_scope == "full" and SCOPE_NOTE_FULL or SCOPE_NOTE_CURRENT
end

-- What the last request of a search says for the case that it was not found: a model that is
-- told nothing makes something up. The same words in both forms of that request (askFinal,
-- startGenerate).
local NOT_FOUND = "Where the question asks what the text says and it was not found, or a part of the text was out of reach, say so in one sentence: do not guess, and do not fill the gap from memory."

-- What one conversation is told once its lookups are used up. It rides a user message of its
-- own, never the system text: the system prompt stays the earlier requests' (B416).
local FINAL_INSTRUCTIONS = "Use what you have looked up to answer the user's question; do not call more tools. Do not describe the lookups, their caps, hit counts, partial matches or cut passages. " .. NOT_FOUND

local FINAL_NOTE_CURRENT = " Do not use or reveal any information about events or plot developments beyond the user's current reading position."

-- Where the reader did not let the text be read for this message (askForText): what each
-- call is answered with, and what the answer is asked for with
local NOT_ALLOWED = "The reader has not allowed the text to be read."
local NOT_ALLOWED_INSTRUCTIONS = "The reader does not want the text to be read for this message, so the tools stay closed. Answer from what stands in this conversation and from what you know. Where the answer depends on what the text itself says, say in one sentence that you have not read it."

-- About how much the tools take in a request: what they are, and how they are used
local TOOLS_CHARS = 8000

-- A short text handed over whole, at the first lookup
local WHOLE_NOTE = "This is all of the readable text: there is nothing else to look up."
local WHOLE_ELSEWHERE = "The first result holds all of the readable text, this too."

-- Gather mode (gather_then_generate_plan.md D2): phase 1 collects passages only; the
-- model signals completion via the `done` tool, then phase 2 answers as a normal
-- (streamed, web-search-capable) request with the gathered passages injected.
local GATHER_INSTRUCTIONS = [[

GATHER PHASE: Do not answer the user's question yet. Use the tools (search_text, read_around, toc) to collect the passages needed to answer it; batch related lookups in one call. To find a chapter or essay by its title, call toc with title_contains rather than searching the text for the title. A hit is one sentence: read around the hits that seem to answer before you are done, with enough pages to hold the whole scene or argument. When you have gathered enough evidence — or if the question needs no lookups — call the done tool. In this phase respond only with tool calls, never with prose. Every tool result carries a notes field stating what it could not search, list or read: read it before deciding you are done.]]

-- What the lookup round of an action is told beside the task (gatherForAction, B992). Told the
-- action's name and the passage alone, every model looked up the passage's own sentences and
-- read the reader's own page, and brought nothing the answer did not have.
local PASSAGE_TASK = "The reader selected a passage in the text they are reading and asked for the task below. Another request writes the answer, from the passage and from what you collect now."
local PASSAGE_KNOWN = "The passage and the text above are already handed to that request: do not search for the passage's own sentences, and do not read those pages again."
local PASSAGE_ALONE = "The passage is already handed to that request: do not search for its own sentences. Read the page it stands on only when what is around it is needed."
local PASSAGE_FIND = [[ what the passage rests on and what is above does not explain: the earlier scenes, events, people, objects, promises, terms or arguments it refers to, answers or follows from.
- First settle what these are, and which parts of the contents they are likely to stand in.
- Search for each by names and concrete words the text itself would use at that place, not by the wording of the passage. Give two or three wordings where it may have used another word (a synonym, a title, a nickname, a first name alone).
- Read around the hits that tell of it: a hit's one sentence is not enough to explain from.
- When nothing of that kind is missing, ]]
local PASSAGE_COLLECT = "Collect" .. PASSAGE_FIND .. "call done."
-- The same for one conversation, where nobody else writes the answer
local PASSAGE_LOOK = "Before you answer, look up" .. PASSAGE_FIND .. "answer."
local LOOK_KNOWN = "The passage and the text that leads up to it stand above: do not search for the passage's own sentences, and do not read those pages again."
local LOOK_ALONE = "The passage stands above: do not search for its own sentences. Read the page it stands on only when what is around it is needed."

local FUNCTION_DECLARATIONS = {
    {
        name = "search_text",
        description = "Search the readable text, word by word (no meaning matching: cover synonyms with several queries). Pass multiple terms via queries=[...] to batch lookups in one call. Returns per-query blocks with at most 12 hits each (raise with max_hits, up to 40), best score first and at most 2 per page; total_hits is always the exact count and page_summary lists the pages with hits. Each hit states its match_type: phrase, tokens (every word), substring (the words occur only inside longer words, e.g. anima in animals: weak evidence, ranked below whole-word hits), or partial (a query of 3+ words with most of its words present; the missing words are listed). Where nothing of that kind is found, looser finds follow by themselves: forms (another form of a word, e.g. promised for promise), near (the words within 3 neighbouring sentences) or alone (only the rarest word); the notes say which words stand nowhere. No typo tolerance: retry a name with another spelling if it finds nothing. In a long text each query costs one document search per word (at most 6 new words per call, longest first; a very common word does not narrow the search), so prefer few, specific words. Anything left out (hits, pages, hidden sections, spent budget) is stated in notes. Hit IDs are namespaced (e.g. q1:p42:3); call read_around for surrounding context.",
        parameters = {
            type = "object",
            properties = {
                queries = {
                    type = "array",
                    description = "Multiple phrases, names, or details to search for in one call. Preferred when you have several distinct lookups.",
                    items = { type = "string" },
                },
                query = {
                    type = "string",
                    description = "Single phrase, name, event, or detail. Use queries=[...] for multiple terms.",
                },
                case_sensitive = {
                    type = "boolean",
                    description = "Require exact casing. Defaults to false.",
                },
                max_hits = {
                    type = "integer",
                    description = "Hits returned per query. Defaults to 12, capped at 40.",
                },
            },
        },
    },
    {
        name = "read_around",
        description = "Read surrounding text near one or more search hits or page numbers: up to 5 pages and 8000 characters per target, 4 targets per call, within the readable range. Notes state any target that was moved, skipped or cut.",
        parameters = {
            type = "object",
            properties = {
                hit_id = {
                    type = "string",
                    description = "A hit_id returned by search_text, such as q1:p42:3.",
                },
                page = {
                    type = "integer",
                    description = "Page to read around when no hit_id is available.",
                },
                hit_ids = {
                    type = "array",
                    description = "Multiple hit_id values returned by search_text. Up to 4 are read in one call.",
                    items = { type = "string" },
                },
                pages = {
                    type = "array",
                    description = "Multiple page numbers to read around. Up to 4 are read in one call.",
                    items = { type = "integer" },
                },
                targets = {
                    type = "array",
                    description = "Multiple targets, each with hit_id or page. Up to 4 are read in one call.",
                    items = {
                        type = "object",
                        properties = {
                            hit_id = { type = "string" },
                            page = { type = "integer" },
                        },
                    },
                },
                before_pages = {
                    type = "integer",
                    description = "Number of pages before the target page. Defaults to 1.",
                },
                after_pages = {
                    type = "integer",
                    description = "Number of pages after the target page. Defaults to 1.",
                },
            },
        },
    },
    {
        name = "toc",
        description = "List table-of-contents entries within the readable range: at most 120 per call, in document order, out of possibly many more; total_entries is the exact count of matching entries. When the full list exceeds the cap and no max_depth is given, only the levels that fit are listed (depth_shown) so the structure survives; the note says how to go deeper. Narrow with max_depth (1 = volumes or parts) or title_contains; each entry carries its parent path. No snippets by default. Entries left out (cap, hidden sections, past the reader's position) are stated in notes.",
        parameters = {
            type = "object",
            properties = {
                max_snippet_chars = {
                    type = "integer",
                    description = "Maximum snippet length per entry. Defaults to 0 and is capped at 800.",
                },
                max_entries = {
                    type = "integer",
                    description = "Maximum number of TOC entries. Defaults to 120 (the ceiling).",
                },
                max_depth = {
                    type = "integer",
                    description = "Only entries at this depth or shallower (1 = top level).",
                },
                title_contains = {
                    type = "string",
                    description = "Only entries whose title contains this text (case-insensitive).",
                },
            },
        },
    },
}

-- Gather-phase terminator: deterministic loop exit (no answer prose to throw away).
-- Only declared in gather mode; the interactive loop keeps its detect-text termination.
local DONE_DECLARATION = {
    name = "done",
    description = "Call when you have gathered enough passages to answer the user's question, or when the question needs no lookups.",
    parameters = {
        type = "object",
        properties = {},
    },
}

local GATHER_DECLARATIONS = {}
for _idx, spec in ipairs(FUNCTION_DECLARATIONS) do
    table.insert(GATHER_DECLARATIONS, spec)
end
table.insert(GATHER_DECLARATIONS, DONE_DECLARATION)

local function appendListItem(items, text)
    if text and text ~= "" then
        table.insert(items, "- " .. text)
    end
end

local function copyMessages(messages)
    local copy = {}
    for _idx, msg in ipairs(messages or {}) do
        table.insert(copy, ConfigHelper:deepCopy(msg))
    end
    return copy
end

-- The pages of a contents entry, and that it goes on after them. The entry the reader is in
-- the middle of has no last page where they do not share their place (BookTools:hidesEnd).
local function entryPages(entry)
    local first, last = entry.start_page or 0, entry.end_page
    if entry.continues_past_position then
        if not last then return string.format("from p. %d, continues past what you may read", first) end
        return string.format("pp. %d-%d, continues past the reader's position", first, last)
    end
    return string.format("pp. %d-%d%s", first, last or 0,
        entry.continues_past_part and ", goes on past the chosen part" or "")
end

-- Contents outline for the scope message: the levels that fit, one line per entry, and
-- what was left out. Sent once per session so the model's first query can start from the
-- book's shape instead of a guess.
local function outlineLines(outline)
    local lines = {}
    if type(outline) ~= "table" then return lines end
    if not outline.has_toc then
        table.insert(lines, "This text has no table of contents.")
        return lines
    end
    local shown = #(outline.entries or {})
    local levels = ""
    if outline.depth_shown and outline.deepest and outline.depth_shown < outline.deepest then
        levels = string.format(", levels 1-%d of %d", outline.depth_shown, outline.deepest)
    end
    table.insert(lines, string.format("Contents outline (%d of %d entries within the readable range%s; call toc for page ranges, deeper levels or a title filter):",
        shown, outline.total or shown, levels))
    for _idx, entry in ipairs(outline.entries or {}) do
        table.insert(lines, string.format("- %s%s (%s)",
            entry.path and (entry.path .. " > ") or "",
            entry.title or "",
            entryPages(entry)))
    end
    if (outline.omitted or 0) > 0 then
        table.insert(lines, string.format("... %d more entries at these levels are not listed here.", outline.omitted))
    end
    if (outline.past_position or 0) > 0 and outline.reading_scope ~= "full" then
        table.insert(lines, string.format("%d entries start after the reader's current position and are not listed (spoiler protection).", outline.past_position))
    end
    if (outline.outside or 0) > 0 then
        table.insert(lines, string.format("%d entries stand outside the chosen part and are not listed.", outline.outside))
    end
    if (outline.hidden or 0) > 0 then
        table.insert(lines, string.format("%d entries are in sections the reader has hidden (KOReader hidden flows) and are not listed.", outline.hidden))
    end
    return lines
end

-- The page the reader is on is said only where they share their place (scope.place_withheld).
local function appendScopeMessage(messages, scope, look)
    if type(scope) ~= "table" then return end
    local lines = { "[What you can look up]" }
    if not scope.place_withheld then
        table.insert(lines, string.format("Current page: %s of %s",
            tostring(scope.current_page or "?"), tostring(scope.total_pages or "?")))
    end
    if scope.reading_scope == "full" then
        table.insert(lines, string.format("You may read the entire document (pages 1-%s).",
            tostring(scope.end_page or scope.total_pages or "?")))
    elseif scope.reading_scope == "part" then
        table.insert(lines, string.format("Readable page range: %s-%s, the part of the text the reader chose for this task.",
            tostring(scope.start_page or 1), tostring(scope.end_page or "?")))
        table.insert(lines, "Do not request pages outside it.")
    elseif scope.place_withheld then
        table.insert(lines, "You may read from the start up to the place the reader has reached; the tools refuse later pages.")
        table.insert(lines, "Do not infer content after that place.")
    else
        table.insert(lines, string.format("Readable page range: 1-%s", tostring(scope.end_page or "?")))
        table.insert(lines, string.format("Do not request or infer content after page %s.", tostring(scope.end_page or "?")))
    end
    if scope.page_chars then
        table.insert(lines, string.format("A page holds about %d characters on this screen.", scope.page_chars))
    end
    -- The text's language decides the search language: an English question about a
    -- German one still needs German queries, and nothing else tells the model that.
    if scope.language then
        table.insert(lines, string.format("Language of the text: %s. Write search_text queries in that language, even when the reader writes in another one.",
            tostring(scope.language)))
    else
        table.insert(lines, "Write search_text queries in the language the text is in, which may differ from the reader's.")
    end
    if scope.outline then
        table.insert(lines, "")
        for _idx, line in ipairs(outlineLines(scope.outline)) do
            table.insert(lines, line)
        end
    elseif scope.contents_withheld then
        table.insert(lines, "Its contents are not listed here: call toc for them.")
    end
    -- A part of the text goes along by itself (BookPart.putAlong): pointed at here once more,
    -- since a small model looked up what it had just been given
    if require("koassistant.request.message_history").textKey(messages) then
        table.insert(lines, "\nA part of this text already stands at the start of the conversation, word for word. When it holds what the message asks for, answer from it and look nothing up. Look up only what it does not say.")
    end
    if look then
        table.insert(lines, "\n[What to look up]\n" .. look)
    end
    table.insert(messages, {
        role = "user",
        content = table.concat(lines, "\n"),
        is_context = true,
    })
end

-- The scope message's language line follows the "Book text language" setting (global,
-- default off; per book or group: off / from metadata / a chosen or typed language).
-- Off or unknown sends only the rule to write queries in the text's language.
-- unasked = the text is still on Ask (askForText): its contents, which are words of it, stay
-- out as well.
local function scopeForMessage(tools, ui, features, unasked)
    local scope = tools:getScope({ no_outline = unasked })
    scope.contents_withheld = unasked
    scope.language = BookSettings.resolveBookTextLanguage(ui and ui.doc_settings, features,
        tools:getBookLanguage())
    scope.page_chars = tools:pageChars()
    return scope
end

-- mode: "tools" = a request of one conversation, which looks things up or answers; "final" =
-- its last one, which may only answer (the history replays tool turns, so the declarations
-- must stay); "gather" = a round of the two steps, which only collects.
local function buildToolConfig(config, mode, reading_scope)
    local tool_config = ConfigHelper:deepCopy(config or {})
    tool_config.features = tool_config.features or {}
    if mode == "gather" then
        -- Read by the app and shown to nobody. The rounds read the open book for the window
        -- they are waited for in: no Background button there (B930). The answer itself has
        -- it (startGenerate).
        tool_config.features.enable_streaming = false
        tool_config.features.enable_web_search = false
        tool_config.enable_web_search = false
        tool_config._background = nil
    elseif type(tool_config.system) == "table" then
        -- The next request of the conversation begins with this one: worth a cache's mark
        tool_config.system.one_shot = nil
    end

    if mode == "final" then
        -- The message history still contains tool turns, and providers reject
        -- tool_use/tool_result replay when no tools are declared (Anthropic 400s, including
        -- via OpenRouter backends). Keep the declarations and forbid further calls via mode
        -- NONE — handlers render it as tool_choice "none" / functionCallingConfig NONE.
        tool_config.tools = {
            specs = FUNCTION_DECLARATIONS,
            mode = "NONE",
        }
    elseif mode == "gather" then
        -- ANY forces a tool call every gather round (search_text/... or done): the model
        -- can never answer in prose on the non-streamed gather path, so the final answer
        -- always comes from the streamed phase 2. Handlers render it as tool_choice
        -- any/required/functionCallingConfig ANY; prose acceptance in step_gather stays
        -- as a fallback for providers that ignore it.
        tool_config.tools = {
            specs = GATHER_DECLARATIONS,
            mode = "ANY",
        }
    else
        -- Provider-neutral tool declaration; each provider's buildRequestBody renders its format.
        tool_config.tools = {
            specs = FUNCTION_DECLARATIONS,
            mode = "AUTO",
        }
    end

    -- Append the spoiler-scope clause so the instructions match the structural clamp in BookTools.
    -- "final" keeps the tool rounds' text, word for word: the Claude 5.5 family accepts a
    -- returned thinking block only while the system prompt it was made under is unchanged
    -- (a 400 on accounts created from 2026-08-31, B416). Its own wording rides a message.
    local instructions = (mode == "gather" and GATHER_INSTRUCTIONS or TOOL_INSTRUCTIONS) .. scopeNote(reading_scope)
    -- Budget-aware prompt (tools_ux_plan.md §2): tell the model its total lookup budget
    -- up front so it plans (broad → narrow, deliberate done) instead of being cut off by
    -- an invisible cap. Kept on "final" too, for the same unchanged system text.
    local budget = budgetFor(tool_config.features)
    instructions = instructions
        .. string.format(" You may use at most %d lookups in total, across at most %d rounds.", budget.calls, budget.turns)
    tool_config.system = tool_config.system or {}
    tool_config.system.text = (tool_config.system.text or "") .. instructions
    return tool_config
end

-- `part` = the part picked for the reading scope "part": { start_page, end_page, starts_at,
-- ends_at = the headings it stands between (ScopeResolver.section) }; `place` = the reader's
-- page for a run that keeps to it; `provider` = who gets what is found; `text_places` = what the
-- text says of its own place in this run (Actions.textPlaces).
local function buildToolSettings(features, reading_scope, part, place, provider, text_places)
    features = features or {}
    return {
        -- Consent is enforced upstream in BookToolRunner.shouldUse (requires
        -- enable_book_text_extraction, or a trusted provider) before the runner ever
        -- builds tools, so the extractor is enabled here unconditionally — this also
        -- covers the trusted-provider bypass case (extraction setting may be off).
        enable_book_text_extraction = true,
        max_book_text_chars = features.max_book_text_chars,
        max_pdf_pages = features.max_pdf_pages,
        reading_scope = reading_scope,
        read_floor = part and part.start_page or nil,
        read_ceiling = part and part.end_page or nil,
        read_starts_at = part and part.starts_at or nil,
        read_ends_at = part and part.ends_at or nil,
        read_place = place,
        text_places = text_places,
        place_withheld = not require("koassistant.request.privacy_gates").allows("position",
            { features = features, provider = provider }),
    }
end

-- Resolve the tool reading scope from the spoiler posture (request layer —
-- spoiler_posture_plan.md §2): the Spoiler chip's per-chat value when present
-- (true OR false, so unchecking un-clamps even while the global is on), else
-- the text's Type > per-book override > global. Protected → "current" (clamp to
-- reading position); otherwise → "full" (whole document).
local function resolveReadingScope(config, ui)
    local features = config and config.features or {}
    local posture = BookSettings.resolveSpoilerPosture(ui and ui.doc_settings, features,
        { session = features._spoiler_free_active })
    return posture.protected and "current" or "full"
end

-- The scope an action's search runs under: the popup's pick (features._tool_reading_scope,
-- consumed here), else the posture's. Second value: the part picked there.
local function takeScope(config, ui)
    local features = config and config.features or {}
    local picked = features._tool_reading_scope
    features._tool_reading_scope = nil
    if type(picked) == "table" then return "part", picked end
    if picked == "full" or picked == "current" then return picked end
    return resolveReadingScope(config, ui)
end

-- Live spoiler line (spoiler_posture_plan.md C4 REVISED 2026-08-11, PROVISIONAL —
-- maintainer wants this model revisited): protection rides each SEND as one
-- instruction line, appended as its OWN final user message and computed from the
-- posture and reading position AT THAT MOMENT — never baked into the system
-- prompt (which stays stable for provider prefix caches) and never written into
-- MessageHistory (wire-time copy: transcript, saves and exports stay clean, and
-- lines never accumulate across replies). A running chat therefore follows the
-- reader: read on and the boundary moves with you; toggle protection and the next
-- reply obeys. Gated on features._spoiler_live, set only by
-- buildUnifiedRequestConfig for book/highlight chats whose action doesn't
-- skip_spoiler (and restored across resume via control_state) — headless,
-- background and merge traffic never carries it. For a text that has nothing to
-- spoil (its Type) the line says so in the reminder's place.
local function liveSpoilerLine(cfg, ui)
    local features = cfg and cfg.features or {}
    if features._spoiler_live ~= true then return nil end
    -- Defense in depth (2026-08-12 device log): general/library chats never
    -- get the line, whatever an upstream flag claims — the resume legacy
    -- default marked sentinel-path chats eligible for a while.
    if features.is_general_context or features.is_library_context then return nil end
    -- One-shot stand-down (spoiler-scope consent, 2026-08-17): the reader
    -- explicitly chose a beyond-position span for THIS request, so the nudge
    -- must not fight the scope it consented to. Consumed here; the next
    -- protected send re-resolves and the nudge returns.
    if features._spoiler_scope_consent then
        features._spoiler_scope_consent = nil
        return nil
    end
    -- A highlight-shaped request that names its own book, or none (B829:
    -- words selected in a window of another book than the open one, or of a
    -- general chat): that book's protection and saved place, never the open
    -- book's, and no line at all for a request of no book (B874: a quick
    -- action on another book's chat told the model "the reader is at 12% of
    -- this book" with the open book's place).
    local named = features._xray_entry_book
    if named == false then return nil end
    local book_file = (type(named) == "string" and named ~= "" and named)
        or (features.book_metadata and features.book_metadata.file)
    local book_open = ui and ui.document
        and (not book_file or ui.document.file == book_file) or false
    local ds
    if book_open then
        ds = ui.doc_settings
    elseif book_file then
        ds = require("koassistant.storage.doc_settings").resolve(book_file, ui)
    end
    local posture = BookSettings.resolveSpoilerPosture(ds, features,
        { session = features._spoiler_free_active })
    -- (off because of the Type, or off in this chat as well: the chip starts
    -- where the Type puts it, so what is asked here is the Type itself)
    if not posture.protected and not BookSettings.typeWithoutSpoilers(ds, features) then return nil end
    -- Privacy gate (2026-08-15 device-round audit): the reader's position is
    -- basic-stats data — with stats sharing off (and the provider untrusted)
    -- this line must NOT disclose it, exactly as extractForAction already
    -- withholds {reading_progress}. The no-progress nudge variant covers it.
    local stats_ok = require("koassistant.request.privacy_gates").allows("position",
        { features = features, provider = cfg and cfg.provider })
    local progress
    if not stats_ok then
        progress = nil
    elseif book_open then
        local rp = require("koassistant.request.context_extractor"):new(ui):getReadingProgress()
        progress = rp and rp.formatted
    elseif ds and ds.readSetting then
        -- Closed book: the sidecar position is current by definition (nothing can
        -- advance while the book isn't being read).
        local pf = ds:readSetting("percent_finished")
        if type(pf) == "number" and pf > 0 then
            progress = string.format("%d%%", math.floor(pf * 100 + 0.5))
        end
    end
    local Templates = require("koassistant.prompts.templates")
    -- Diagnostic (device round 2026-08-12: spoiler reasoning sighted in a
    -- general chat — general/library must never reach here, _spoiler_live
    -- stays nil for them): log every ACTUAL injection so a logged round can
    -- separate our line from the model's own spoiler-awareness.
    require("koassistant.core.logger").dbg("KOAssistant: live spoiler line appended — progress:",
        progress or "none", "book:", book_file or (book_open and "open") or "?")
    return Templates.spoilerLine(posture.protected, progress)
end
BookToolRunner._liveSpoilerLine = liveSpoilerLine  -- exposed for unit tests (its siblings already are)

-- Pure decoration half, exposed for unit tests: append `line` as its OWN user
-- message at the END of a COPIED array — the originals are MessageHistory's live
-- tables and must never mutate. Own-message rather than glued into the user's
-- text, for two reasons. Caching: automatic prefix caches (OpenAI/Gemini/
-- DeepSeek) key on byte-identical history — with a standalone line every stored
-- message repeats exactly across requests and only the line's own tokens are
-- ever uncached, whereas gluing into the last user message makes that message's
-- CLEAN form (what the next request replays from history) a guaranteed miss.
-- Anthropic keeps what stands before a mark, and a mark after the line would
-- never be found again: it has one where the chat's own messages end
-- (withChatEnd). Separation: the user's words are never rewritten, and
-- the model reads the line as standalone scaffolding — the same wire shape the
-- Attach chip already ships on every provider (consecutive user messages are
-- established). `in_prompt` marks an action whose prompt resolved
-- {spoiler_free_nudge} in place: its FIRST request (no assistant turn yet)
-- already carries the instruction (the never-both rule), replies decorate.
function BookToolRunner.decorateSpoilerMessages(messages, line, in_prompt)
    if not line or type(messages) ~= "table" then return messages end
    local has_user, has_assistant
    for _i, m in ipairs(messages) do
        if m.role == "user" then
            has_user = true
        elseif m.role == "assistant" then
            has_assistant = true
        end
    end
    if not has_user then return messages end
    if in_prompt and not has_assistant then return messages end
    local out = {}
    for i, m in ipairs(messages) do out[i] = m end
    table.insert(out, { role = "user", content = line, is_context = true })
    return out
end

-- The line that names the answer language (B891: SystemPrompts.answerLanguageLine,
-- set on the request's config by handlePredefinedPrompt) as the request's LAST
-- message, where it was measured: a small model takes an answer's language
-- from the end of the request. The FIRST request alone: once the chat holds
-- an answer, what the reader writes decides the language of the next one, so
-- no reply carries it, whatever config it rides. On a COPY, as the spoiler
-- line: the chat's own messages, its save and its exports never hold it.
function BookToolRunner.decorateLanguageLine(messages, line)
    if type(line) ~= "string" or line == "" or type(messages) ~= "table" then return messages end
    local has_user = false
    for _i, m in ipairs(messages) do
        if m.role == "assistant" then return messages end
        if m.role == "user" then has_user = true end
    end
    if not has_user then return messages end
    local out = {}
    for i, m in ipairs(messages) do out[i] = m end
    out[#out + 1] = { role = "user", content = line, is_context = true }
    return out
end

-- A chat whose language was picked (B893, features._session_language): the
-- picked language's line (SystemPrompts.pickedLanguageLine) as the LAST
-- message of every request, a reply's too, on a copy as the line above. The
-- first request keeps its own decision when it made one (`first_line`: the
-- line above went out, or false: an action that names its own language).
function BookToolRunner.decoratePickedLanguage(messages, language, first_line)
    if type(language) ~= "string" or not language:find("%S") or type(messages) ~= "table" then
        return messages
    end
    local has_user, has_assistant = false, false
    for _i, m in ipairs(messages) do
        if m.role == "assistant" then has_assistant = true end
        if m.role == "user" then has_user = true end
    end
    if not has_user then return messages end
    if not has_assistant and first_line ~= nil then return messages end
    local out = {}
    for i, m in ipairs(messages) do out[i] = m end
    out[#out + 1] = {
        role = "user",
        content = require("koassistant.prompts.system_prompts").pickedLanguageLine(language),
        is_context = true,
    }
    return out
end

-- The config a request of such a chat is sent with: a copy whose system text
-- names the pick (SystemPrompts.withPickedLanguage). The chat's own config,
-- its save and Follow keep the text it was built with.
function BookToolRunner.pickedLanguageConfig(cfg)
    local f = type(cfg) == "table" and cfg.features
    local language = type(f) == "table" and f._session_language
    if type(language) ~= "string" or not language:find("%S") then return cfg end
    local system = require("koassistant.prompts.system_prompts").withPickedLanguage(cfg.system, language)
    if system == cfg.system then return cfg end
    local copy = {}
    for k, v in pairs(cfg) do copy[k] = v end
    copy.system = system
    return copy
end

-- Whether a request of these features keeps to the reader's place in its book (B917).
local function keepsToPlace(features, ui)
    local file = BookSettings.requestBook(features, ui)
    if not file then return false end
    local ds
    if ui and ui.document and ui.document.file == file then
        ds = ui.doc_settings
    else
        ds = require("koassistant.storage.doc_settings").resolve(file, ui)
    end
    return BookSettings.notesStopAtPlace(ds, features, { session = features._spoiler_free_active })
end

-- The page a run on a picked section keeps to: the last lines of the section, on the next
-- heading's page, are left out while that page is ahead of a reader the run keeps to, as when
-- the section's text is sent.
local function placeWithin(part, features, ui)
    return part and part.ends_at and keepsToPlace(features, ui)
        and require("koassistant.request.context_extractor").lastPageOnScreen(ui) or nil
end

--- Whether the model's thinking stays off the screen while the answer is on its
--- way (B903): for a request that keeps to the reader's place in a book. Its
--- prompt keeps the answer to that place; what a model asks itself on the way
--- ("should I say who did it?") nothing keeps there. A chat about a saved result
--- (`_spoiler_live` false) is not kept to the place, nor is a request of no book.
--- @param cfg table the request's config
--- @param ui table|nil
--- @return boolean
function BookToolRunner.hidesThinking(cfg, ui)
    local features = type(cfg) == "table" and cfg.features or {}
    if features._spoiler_live == false then return false end
    return keepsToPlace(features, ui)
end

-- "37", "36–38"
local function pageSpan(first, last)
    if last == nil or last == first then return tostring(first) end
    return tostring(first) .. "–" .. tostring(last)
end

local LINE_QUERIES, LINE_PAGES = 4, 6

-- The first pages something was found on: by the numbers an answer calls them (a hit's cite_as), where
-- the document has any that stay (a page before the first of these is then left out), else as KOReader
-- does
local function pagesOf(entries)
    local own, all = {}, {}
    for i, entry in ipairs(entries or {}) do
        local page = tostring(entry.cite_as or ""):match("^p%. (.+)$")
        if page and page ~= own[#own] then own[#own + 1] = page end
        all[i] = tostring(entry.page)
    end
    local pages = own[1] and own or all
    return table.concat(pages, ", ", 1, math.min(#pages, LINE_PAGES)) .. (#pages > LINE_PAGES and ", …" or "")
end

-- One lookup in the reader's words: a line of the window that shows the search, of Sources &
-- Lookups, and of the record a saved chat keeps. (What the model reads is formatToolResultText's.)
local function summarizeToolCall(call, result, tools)
    local name = call and call.name or "tool"
    result = result or {}
    -- (never as a search that found nothing)
    if result.ok == false then return _("A lookup failed") end
    if name == "search_text" then
        local found = {}
        for i, block in ipairs(result.queries or {}) do
            if i > LINE_QUERIES then
                found[i] = "…"
                break
            end
            -- (with its pages, so that Sources & Lookups shows where the answer comes from also
            -- when nothing was read around them)
            local count = tonumber(block.total_hits) or 0
            local where = _("not found")
            if block.error then
                where = _("could not be searched")
            elseif count == 1 then
                where = T(_("1 place, p. %1"), pagesOf(block.page_summary))
            elseif count > 1 then
                where = T(_("%1 places, p. %2"), count, pagesOf(block.page_summary))
            end
            -- (the rest of what was looked for stands nowhere near it)
            if block.only_word and count > 0 then where = T(_('only "%1": %2'), block.only_word, where) end
            found[i] = string.format('"%s" (%s)', block.query or "", where)
        end
        return T(_("Looked for %1"), table.concat(found, ", "))
    elseif name == "read_around" then
        local spans, seen = {}, {}
        for _i, item in ipairs(result.results or { result }) do
            local range = item.range
            local span
            if range and tools then
                span = pageSpan(tools:spanOf(range.start_page, range.end_page))
            elseif range then
                span = pageSpan(range.start_page, range.end_page)
            end
            if span and not seen[span] then
                seen[span] = true
                spans[#spans + 1] = span
            end
        end
        local list = table.concat(spans, ", ")
        return T((list:find("–", 1, true) or list:find(",", 1, true)) and _("Read pages %1") or _("Read page %1"), list)
    elseif name == "toc" then
        local title = type(call.args) == "table" and call.args.title_contains
        if type(title) ~= "string" or not title:find("%S") then return _("Looked at the table of contents") end
        return T((tonumber(result.entry_count) or 0) > 0 and _('Looked in the table of contents for "%1"')
            or _('Looked in the table of contents for "%1" (not found)'), title)
    end
    return name
end

local function appendTrace(answer, trace)
    if type(answer) ~= "string" or #trace == 0 then return answer end
    local lines = { "", "---", "**Lookups used:**" }
    for _idx, item in ipairs(trace) do
        appendListItem(lines, item)
    end
    return answer .. "\n" .. table.concat(lines, "\n")
end

-- Notes ride the result table (the JSON the model sees during the rounds); the bundle
-- prints them too so phase 2 inherits every disclosure.
local function noteLines(lines, notes, indent)
    for _idx, note in ipairs(notes or {}) do
        table.insert(lines, (indent or "  ") .. "note: " .. tostring(note))
    end
end

local function formatToolResultText(name, result)
    result = result or {}  -- defensive, mirrors summarizeToolCall (BookTools:execute always returns a table)
    if result.ok == false then
        -- A failed call must never render as a legitimate zero-hit result — "0 hits"
        -- reads as evidence of absence to the model, not as tool failure.
        return string.format("%s: lookup failed — %s", name, tostring(result.error or "unknown error"))
    end
    if name == "search_text" then
        local query_count = result.query_count or (result.queries and #result.queries) or 0
        local lines = {}
        noteLines(lines, result.notes)
        if result.queries then
            for q_index, block in ipairs(result.queries) do
                table.insert(lines, string.format("  [q%d %q] %d hit(s) across %d page(s)",
                    q_index,
                    block.query or "",
                    block.total_hits or 0,
                    block.matching_pages or 0))
                noteLines(lines, block.notes, "    ")
                local page_lines = {}
                if block.page_summary then
                    for i, page in ipairs(block.page_summary) do
                        if i > 20 then
                            table.insert(page_lines, string.format("... %d more page(s)", #block.page_summary - 20))
                            break
                        end
                        table.insert(page_lines, string.format("p%d%s:%d", page.page or 0,
                            page.cite_as and " (" .. page.cite_as .. ")" or "", page.count or 0))
                    end
                end
                if #page_lines > 0 then
                    table.insert(lines, "    pages: " .. table.concat(page_lines, ", "))
                end
                if block.results then
                    for i, hit in ipairs(block.results) do
                        if i > 12 then
                            table.insert(lines, string.format("    ... %d more hit(s)", #block.results - 12))
                            break
                        end
                        local missing = ""
                        if type(hit.missing) == "table" and #hit.missing > 0 then
                            missing = ", missing: " .. table.concat(hit.missing, " ")
                        end
                        table.insert(lines, string.format("    [%s, p%d, %s%s%s] %s",
                            hit.hit_id or "?",
                            hit.page or 0,
                            hit.match_type or "?",
                            missing,
                            hit.cite_as and ", cite_as " .. hit.cite_as or "",
                            hit.snippet or ""))
                    end
                end
            end
        end
        local header = string.format("search_text: %d quer%s, %d total hit(s)",
            query_count,
            query_count == 1 and "y" or "ies",
            result.total_hits or 0)
        if #lines > 0 then
            return header .. "\n" .. table.concat(lines, "\n")
        end
        return header
    elseif name == "read_around" then
        if result.results then
            local lines = { string.format("read_around: %d targets", result.target_count or #result.results) }
            noteLines(lines, result.notes)
            for _idx, item in ipairs(result.results) do
                local range = item.range or {}
                noteLines(lines, item.notes)
                table.insert(lines, string.format("  [%s, pp. %s-%s] %s",
                    item.hit_id or ("p" .. tostring(item.page or "?")),
                    tostring(range.start_page or "?"),
                    tostring(range.end_page or "?"),
                    item.text or ""))
            end
            return table.concat(lines, "\n")
        else
            local range = result.range or {}
            -- (a heading of its own: what the app read before the first lookup, readUpTo)
            local lines = { result.heading and (result.heading .. ":")
                or string.format("read_around: pp. %s-%s",
                    tostring(range.start_page or "?"),
                    tostring(range.end_page or "?")) }
            noteLines(lines, result.notes)
            table.insert(lines, "  " .. (result.text or ""))
            return table.concat(lines, "\n")
        end
    elseif name == "toc" then
        local lines = {}
        noteLines(lines, result.notes)
        if result.entries then
            for _idx, entry in ipairs(result.entries) do
                local snippet = entry.snippet and #entry.snippet > 0 and (": " .. entry.snippet) or ""
                table.insert(lines, string.format("  %s%s (%s)%s",
                    entry.path and (entry.path .. " > ") or "",
                    entry.title or "",
                    entryPages(entry),
                    snippet))
            end
        end
        local header = string.format("toc: %d entries", result.entry_count or 0)
        if #lines > 0 then
            return header .. "\n" .. table.concat(lines, "\n")
        end
        return header
    end
    return name .. ": " .. tostring(result)
end

local function truncateSection(text, max_chars)
    if type(text) ~= "string" or max_chars <= 0 or #text <= max_chars then
        return text
    end
    return ScopeResolver.utf8Head(text, max_chars - 3) .. "..."
end

-- Every distinct note the session's tool results carried (result, per-query block and
-- per-target levels), in first-seen order. Phase 2 is a normal request with the original
-- system prompt, so the notes must ride the context block itself to reach the answer.
-- The notes worth relaying to the reader: parts of the book a lookup could not reach,
-- and lookups that could not run (error blocks). Routine caps (BookTools.isRoutineNote)
-- stay in the tool results the model already read.
local function collectNotes(tool_outputs)
    local notes, seen = {}, {}
    local function take(list)
        for _idx, note in ipairs(list or {}) do
            if type(note) == "string" and not seen[note] and not BookTools.isRoutineNote(note) then
                seen[note] = true
                table.insert(notes, note)
            end
        end
    end
    for _idx, output in ipairs(tool_outputs or {}) do
        for _jdx, item in ipairs(output.executed or {}) do
            local result = item.result
            if type(result) == "table" then
                take(result.notes)
                if type(result.error) == "string" then take({ result.error }) end
                for _kdx, block in ipairs(result.queries or {}) do
                    take(block.notes)
                    if type(block.error) == "string" then take({ block.error }) end
                end
                for _kdx, target in ipairs(result.results or {}) do
                    if type(target) == "table" then take(target.notes) end
                end
            end
        end
    end
    return notes
end
BookToolRunner._collectNotes = collectNotes  -- exposed for unit tests
BookToolRunner._summarizeToolCall = summarizeToolCall  -- exposed for unit tests

local LOOKUP_LIMITS_HEADER = "[Lookup limits]\nParts of the text the lookups above could not reach:"
local LOOKUP_LIMITS_FOOTER = "Mention this in one plain sentence at the end of your answer only where it could change the answer (a part of the text out of reach, a lookup that could not run); otherwise say nothing about the lookups. Never fill such a gap from memory or the web without saying that the text itself was not consulted for it."

local function lookupLimitsBlock(tool_outputs)
    local notes = collectNotes(tool_outputs)
    if #notes == 0 then return nil end
    local lines = { LOOKUP_LIMITS_HEADER }
    for _idx, note in ipairs(notes) do
        table.insert(lines, "- " .. note)
    end
    table.insert(lines, LOOKUP_LIMITS_FOOTER)
    return table.concat(lines, "\n")
end
BookToolRunner._lookupLimitsBlock = lookupLimitsBlock  -- exposed for unit tests

-- Gather mode: assemble the phase-2 context bundle from the session's tool results.
-- Chronological; identical formatted sections deduplicate (repeated identical lookups
-- collapse); FAILED calls (ok == false) are skipped entirely — plan §4: keep the partial
-- bundle, and an all-failures session leaves the bundle empty so the honest "no relevant
-- passages" note fires instead. Capped to bundle_chars (from the lookup-effort budget):
-- an overflowing section is truncated into the remaining budget (a single batched
-- read_around can exceed the whole cap — dropping it whole could empty the bundle),
-- later ones get an omission note so truncation never reads as full coverage.
local function buildGatherBundle(tool_outputs, bundle_chars)
    local sections = {}
    local seen = {}
    local total = 0
    local omitted = 0
    for _idx, output in ipairs(tool_outputs or {}) do
        for _jdx, item in ipairs(output.executed or {}) do
            if type(item.result) == "table" and item.result.ok == false then
                -- skip failed calls (the error text still reaches diagnostics via
                -- formatToolResultText's error branch in appendVerboseToolOutput)
            else
                local about = type(item.result) == "table" and item.result.how_to_cite
                if about then
                    table.insert(sections, 1, about)
                    total = total + #about
                end
                local section = formatToolResultText(item.call.name, item.result)
                if type(section) == "string" and #section > 0 and not seen[section] then
                    seen[section] = true
                    local remaining = bundle_chars - total
                    if #section <= remaining then
                        table.insert(sections, section)
                        total = total + #section
                    elseif remaining > 500 then
                        table.insert(sections, truncateSection(section, remaining)
                            .. "\n(this result was cut here to fit the context bundle)")
                        total = bundle_chars
                    else
                        omitted = omitted + 1
                    end
                end
            end
        end
    end
    if omitted > 0 then
        table.insert(sections, string.format("(%d further tool result(s) omitted — bundle size limit)", omitted))
    end
    return table.concat(sections, "\n\n")
end

local function appendVerboseToolOutput(answer, tool_outputs)
    if not VERBOSE_TOOL_OUTPUT or type(answer) ~= "string" or #tool_outputs == 0 then
        return answer
    end

    local lines = { "", "---", "**Tool results sent to model:**", "",
        string.format("(each section truncated to %d chars; verbose preview only)", VERBOSE_SECTION_MAX_CHARS) }
    for i, output in ipairs(tool_outputs) do
        table.insert(lines, "")
        table.insert(lines, string.format("Turn %d:", i))
        for _idx, item in ipairs(output.executed or {}) do
            local section = formatToolResultText(item.call.name, item.result)
            table.insert(lines, truncateSection(section, VERBOSE_SECTION_MAX_CHARS))
        end
    end
    return answer .. "\n" .. table.concat(lines, "\n")
end

-- What several requests of one answer used, together (`total` nil = the first)
local function mergeUsage(total, usage)
    if type(usage) ~= "table" then return total end
    total = total or { _call_count = 0 }
    total._call_count = total._call_count + 1

    local fields = {
        "input_tokens",
        "output_tokens",
        "total_tokens",
        "cache_read",
        "cache_creation",
        "reasoning_tokens",
    }
    for _idx, field in ipairs(fields) do
        if type(usage[field]) == "number" then
            total[field] = (total[field] or 0) + usage[field]
        end
    end

    if not usage.total_tokens then
        local computed = (usage.input_tokens or 0) + (usage.output_tokens or 0) + (usage.reasoning_tokens or 0)
        if computed > 0 then
            total.total_tokens = (total.total_tokens or 0) + computed
        end
    end

    return total
end
BookToolRunner.mergeUsage = mergeUsage

local function formatTurnUsage(usage)
    if type(usage) ~= "table" then
        return "unavailable"
    end

    local parts = {}
    if usage.input_tokens then
        table.insert(parts, string.format("%d input", usage.input_tokens))
    end
    if usage.output_tokens then
        table.insert(parts, string.format("%d output", usage.output_tokens))
    end
    if usage.reasoning_tokens and usage.reasoning_tokens > 0 then
        table.insert(parts, string.format("%d thinking", usage.reasoning_tokens))
    end
    if usage.cache_read and usage.cache_read > 0 then
        table.insert(parts, string.format("%d cache_read", usage.cache_read))
    end
    if usage.cache_creation and usage.cache_creation > 0 then
        table.insert(parts, string.format("%d cache_write", usage.cache_creation))
    end

    local text = usage.total_tokens and string.format("%d total tokens", usage.total_tokens)
        or DebugUtils.formatUsage(usage)
    if usage.total_tokens and #parts > 0 then
        text = text .. " (" .. table.concat(parts, ", ") .. ")"
    end
    if text == "" then
        text = "unavailable"
    end

    if usage._call_count and usage._call_count > 0 then
        local call_label = usage._call_count == 1 and "API call" or "API calls"
        text = text .. string.format(" across %d %s", usage._call_count, call_label)
    end
    return text
end

local function appendTurnTokenUsage(answer, usage)
    if not SHOW_TURN_TOKEN_USAGE or type(answer) ~= "string" then
        return answer
    end
    return answer .. "\n\n---\n**Total token usage this turn:** " .. formatTurnUsage(usage)
end

-- Whether an open document has text to look up. A scan and a comic have none: the reader's
-- page is looked at first, then a few spread through the document, and the first one with text
-- ends the look. Kept for as long as the document is open.
local TEXT_LOOK_PAGES = 8
local has_text = setmetatable({}, { __mode = "k" })
function BookToolRunner.documentHasText(ui)
    local document = ui.document
    local info = document.info
    -- (pages read as pictures by KOReader's own setting: what the file holds is not known)
    if type(info) ~= "table" or not info.has_pages
            or type(document.configurable) == "table" and document.configurable.forced_ocr == 1 then
        return true
    end
    if has_text[document] == nil then
        local FixedPage = require("koassistant.request.fixed_page")
        local total = tonumber(info.number_of_pages) or 0
        local pages = { require("koassistant.request.context_extractor").currentPage(ui) }
        for i = 1, math.min(total, TEXT_LOOK_PAGES) do
            pages[#pages + 1] = math.ceil(total * (i - 0.5) / math.min(total, TEXT_LOOK_PAGES))
        end
        has_text[document] = false
        for _idx, page in ipairs(pages) do
            local ok, found = pcall(FixedPage.hasText, document, page)
            if ok and found then
                has_text[document] = true
                break
            end
        end
    end
    return has_text[document]
end

-- Session-level eligibility: everything shouldUse checks EXCEPT the activation decision
-- (global flag / session checkbox) and the context flags. Used by the input dialog to
-- decide whether the per-chat "Book tools" checkbox is worth showing at all (it gates
-- context itself); capability + adapter + extraction consent + open document with text.
-- Returns eligible:boolean and, when false, a reason: "provider" (no tools capability /
-- wire adapter), "consent" (no text-extraction consent), "no_book", or "no_text" (its pages
-- are pictures). The reason lets UI callers (the smart-retrieval popup row) explain a grayed
-- option; boolean-only callers are unaffected.
function BookToolRunner.sessionEligible(config, ui, opts)
    local features = config and config.features or {}
    -- The tools search the OPEN book: a request about another book (a chat
    -- started from a Book Hub or a group hub while this one is open) has
    -- nothing here to search, whatever the open book's settings say (B387)
    local target = features.book_metadata and features.book_metadata.file
    -- (words selected in another book's window, or in a window of no book: the
    -- request names that book, or none)
    if features._xray_entry_book ~= nil and not features.is_book_context then
        target = BookSettings.highlightRunBook(features, ui)
        if not target then return false, "no_book" end
    end
    if target and ui and ui.document and ui.document.file
            and target ~= ui.document.file then
        return false, "no_book"
    end
    local provider = config and (config.provider or config.default_provider)
    -- Provider/model must support function calling AND have a tool_wire adapter; otherwise
    -- fall through to the normal (whole-context) path. Generalizes the old gemini-only gate.
    local model = config and ConfigHelper:getModelInfo(config)
    if not (ModelConstraints.supportsCapability(provider, model, "tools") and ToolWire.hasAdapter(provider)) then
        return false, "provider"
    end
    -- Tools are a form of book-text extraction → the book-text gate of
    -- koassistant/request/privacy_gates.lua, for the provider the passages
    -- reach: the book's own value, the run's allowance (Allow once), trust,
    -- the switch. opts.offer = true asks whether tools can be OFFERED (a row,
    -- a chip): everything but Never; the session itself needs "allow", and the
    -- question comes from the surface that starts it (B395 slice 2).
    local Gates = require("koassistant.request.privacy_gates")
    local state, layer = Gates.resolve("book_text", Gates.context(features, provider,
        { ds = ui and ui.doc_settings, path = ui and ui.document and ui.document.file }))
    -- (a "Continue without" was for that one request: the next search asks again)
    local offered = opts and opts.offer and (state ~= "never" or layer == "once")
    if state ~= "allow" and not offered then
        return false, "consent"
    end
    if ui == nil or ui.document == nil then
        return false, "no_book"
    end
    if not BookToolRunner.documentHasText(ui) then return false, "no_text" end
    return true
end

--- The book-text state a tool session would run under, for the surface that
--- must ask before it starts: "allow" | "ask" | "never".
function BookToolRunner.consentState(config, ui)
    local features = config and config.features or {}
    local provider = config and (config.provider or config.default_provider)
    local Gates = require("koassistant.request.privacy_gates")
    return (Gates.resolve("book_text", Gates.context(features, provider,
        { ds = ui and ui.doc_settings, path = ui and ui.document and ui.document.file })))
end

--- The search's button as the input window's toolbar and the Reply box show it,
--- one wording for both: the magnifier with icons on, else the first word of the
--- feature's name (Text Search), as the Web button has it.
--- @param on boolean|nil nil = this chat cannot search (N/A)
function BookToolRunner.buttonLabel(on, emoji)
    if emoji then
        return "\u{1F50D} " .. (on == nil and _("N/A") or on and _("ON") or _("OFF"))
    end
    return on == nil and _("Text N/A") or on and _("Text ON") or _("Text OFF")
end

--- What a tap on that button says while it reads N/A.
--- @param reason string sessionEligible's, or the window's own: "xray" (a chat
---   about an X-Ray entry), "scope" (the Scope pick sends the text already),
---   "attached" (so does a part of it under Attach)
function BookToolRunner.unavailableText(reason, provider)
    if reason == "xray" then
        return _("Text Search isn't available in X-Ray chats.")
    elseif reason == "scope" then
        return _("The text picked under Scope (Ctx beside a passage) goes with this message, so there is nothing to search for. Take it off there to let the AI search instead.")
    elseif reason == "attached" then
        return _("The book text you attached goes with this message, so there is nothing to search for. Remove it under Attach to let the AI search instead.")
    elseif reason == "consent" then
        return _("Text Search reads this book's text, which is set to Never for this book or for all books (Book Settings → Privacy & Data, Settings → Privacy & Data).")
    elseif reason == "no_text" then
        return T(_("There is no text to search here: the pages are images (a scan or a comic). %1 sends the image of a page instead."),
            require("koassistant.ui.page_picker").NAME)
    end
    return T(_("Text Search isn't available for %1.\n\nIt needs a provider and a model that can use tools (Test Model shows whether yours can)."),
        provider or _("this provider"))
end

-- D3 smart retrieval gate (tools_ux_plan.md §4): allowed when the session could
-- run tools. The old posture-off master switch is gone (binary collapse
-- 2026-08-12 — Off is a chip DEFAULT, not a hard kill), so this is now a thin
-- alias of sessionEligible kept for its call sites and reason strings:
-- "provider" | "consent" | "no_book". opts.offer: see sessionEligible.
-- Neither the Text Search switch nor a book's own value of it is checked, by
-- design (B479): smart retrieval is book text, which the text answer governs.
function BookToolRunner.smartRetrievalAllowed(config, ui, opts)
    return BookToolRunner.sessionEligible(config, ui, opts)
end

-- Models whose provider refused a streamed request with tools in it: their searches run in
-- two steps for the rest of the session ("provider model").
local refused_streamed_tools = {}
local function modelKey(config)
    return tostring(config.provider or config.default_provider) .. " "
        .. tostring(ModelConstraints.dispatchModel(config))
end

-- Models on which a search nobody picked stays off for a while (defaultOn), and why: "refused" =
-- a message was answered without the tools right after the provider had refused it with them, for
-- no reason it named (ModelConstraints.mayBeTheTools); "plan" = an answer that looked things up
-- ended on the plan's limit. One the reader picked is tried every time.
local kept_off = {}  -- { why, at }
local KEPT_OFF_SECONDS = 3600
BookToolRunner._now = os.time  -- (the clock, for tests)
local function keepOff(config, why)
    kept_off[modelKey(config)] = { why = why, at = BookToolRunner._now() }
end

-- Whether a refusal is the plan's limit for a minute or so. Not a day's: a minute later that one is
-- no nearer its end, and a message with no search in it is refused as well.
local function onPlanLimit(err)
    return ModelConstraints.isRateLimitError(err) and not ModelConstraints.isBillingWall(err)
        and not require("koassistant.request.rate_limits").namesDay(err)
end

-- No provider says in its documents that it takes no streamed request with tools, and
-- servers that take none were reported: their error speaks of both.
local function refusesStreamedTools(err)
    local text = type(err) == "string" and err:lower() or ""
    return text:find("%f[%a]stream") ~= nil
        and (text:find("tool", 1, true) ~= nil or text:find("function", 1, true) ~= nil)
end

--- Whether a request that searches the text does it in one conversation (ONE_CONVERSATION).
--- Not where the plugin reads the answer as data (a quiz, an X-Ray) or hands it on whole (an
--- action's whole_answer): the words a model writes before a lookup would stand in it. And
--- not where the request cannot hold our tools beside what its answer needs
--- (ModelConstraints.canLookUpWhileAnswering).
--- @param config table the request's config, or what is known of it before it is built
---   (provider, model, features)
--- @param opts table|nil { web = whether it will search the web, data = whether its answer
---   is data }: what such a config cannot say itself
--- @return boolean
function BookToolRunner.oneConversation(config, opts)
    if not BookToolRunner.ONE_CONVERSATION or refused_streamed_tools[modelKey(config)] then return false end
    local features = config.features or {}
    local data, web = opts and opts.data, opts and opts.web
    if data == nil then
        data = features.hidden_streaming == true or features.plain_streaming == true or config._whole_answer
    end
    if data then return false end
    if web == nil then web = require("koassistant.request.answer_now").searches(config) end
    return ModelConstraints.canLookUpWhileAnswering(config.provider or config.default_provider,
        ModelConstraints.dispatchModel(config), web)
end

-- Whether a chat holds all of the open text that its search could read: it went along with one
-- of the messages, whole or up to the reader's place, and they have not read on since.
-- so_far: { messages = those a request takes along }, or { chat = the chat a reply is about to be
-- sent in }, of which one that goes on without its stored context sends less.
local function holdsAllText(config, ui, so_far)
    local document = ui and ui.document
    local pages = document and document.info and document.info.number_of_pages
    if not so_far or not pages then return false end
    local messages = so_far.messages or so_far.chat and require("koassistant.ui.data_access")
        .sendableMessages(so_far.chat:getMessages(), config.features)
    local upto = require("koassistant.request.message_history").textUpTo(messages, document.file, pages)
    if not upto then return false end
    return upto >= pages or resolveReadingScope(config, ui) == "current"
        and upto >= (require("koassistant.request.context_extractor").currentPage(ui) or pages)
end

--- Whether a chat with no On or Off of its own searches: what the reader picked, for the
--- open book or for all of them; where nobody picked anything, what it ships as. As shipped
--- it is on only where the search is part of the answer (oneConversation): in two steps
--- every message would pay one more request, those that need nothing from the text too, and
--- that is the reader's to choose. And not on a server of the reader's own whose window for
--- the model is small or not known (ModelConstraints.ownServerRoom). Nor in a chat that holds
--- all the text there is to read: nothing is left to look up, and a request that begins with
--- the search is another one to a provider's cache than the one before it, which had none: it
--- would be paid for that whole text once more (B1154).
--- @param opts table|nil oneConversation's, and what there is of the chat so far (holdsAllText's)
--- @return boolean on
--- @return string|nil held  it ships as On and is off here for a reason of ours: "text" (the chat
---   has it all), "web" (in two steps for the web search alone), "model" (in two steps whatever
---   is on), "room" (the window), "refused" (the provider lately refused a message for its
---   tools, as it seems) or "plan" (an answer that searched lately ended on the plan's limit)
function BookToolRunner.defaultOn(config, ui, opts)
    config = config or {}
    local on, chosen = BookSettings.resolveBookTools(ui and ui.doc_settings, config.features)
    local held
    if on and not chosen then
        local off = kept_off[modelKey(config)]
        local own_server, room = ModelConstraints.ownServerRoom(config.provider or config.default_provider,
            ModelConstraints.dispatchModel(config), config.features)
        if holdsAllText(config, ui, opts) then
            held = "text"
        elseif off and BookToolRunner._now() - off.at < KEPT_OFF_SECONDS then
            held = off.why
        elseif own_server and (room or 0) < ModelConstraints.LOOKUP_ROOM then
            held = "room"
        elseif not BookToolRunner.oneConversation(config, opts) then
            held = BookToolRunner.oneConversation(config, { web = false, data = opts and opts.data }) and "web" or "model"
        end
    end
    return on and not held, held
end

--- Whether a request is set to search: the chat's own On or Off (features._tools_active;
--- nil = it follows the settings, read at every send), except in the request a chat starts
--- with where that one brings what it is to read (features._no_search_yet: an action's own
--- request, a typed message with a part of the text; the window that shows its answer takes
--- the mark off).
--- @param opts table|nil defaultOn's
function BookToolRunner.isOn(config, ui, opts)
    local features = config and config.features or {}
    -- (an action whose own request looks things up: gatherForAction, in_answer)
    if features._tool_task then return true end
    if features._no_search_yet then return false end
    if features._tools_active ~= nil then return features._tools_active == true end
    return (BookToolRunner.defaultOn(config, ui, opts))
end

--- Whether this request searches the open book. Where the search is part of the answer a
--- text on Ask is no reason against it: the question comes when the model first wants to
--- look something up (run), and until then nothing of the text goes out. In two steps the
--- text must be allowed by now. opts.offer: whether it would search, the text once allowed
--- (whoever asks for it before the send: asksFirst). opts.messages, opts.chat: defaultOn's.
function BookToolRunner.shouldUse(config, ui, opts)
    local features = config and config.features or {}
    -- (the reader picked the search for this run, wherever it was started)
    local task = features._tool_task
    if not task and (features.is_library_context == true or features.is_general_context == true
            or features._xray_chat_active == true) then
        return false
    end
    if not BookToolRunner.isOn(config, ui, opts) then return false end
    local offer = opts and opts.offer or not task and BookToolRunner.oneConversation(config)
    return (BookToolRunner.sessionEligible(config, ui, { offer = offer }))
end

--- Whether a message must ask for the book's text before it is sent: it will search, and in
--- two steps, whose first request already does.
function BookToolRunner.asksFirst(config, ui)
    return BookToolRunner.shouldUse(config, ui, { offer = true })
        and not BookToolRunner.oneConversation(config)
end

--- The search in a window's next message: what its button shows, and what goes by it. ONE
--- answer for the input window and the Reply box.
--- @param to table  where the message goes: { provider, model, features }
--- @param ui table|nil
--- @param has table  what the window has: own = its own On or Off for the search (nil: it
---   follows the settings), web = the same for the web search, quick = Quick is on,
---   web_now = whether the message searches the web, where that is not what Quick leaves of web,
---   chat = the chat a reply is sent in
--- @return table {
---   eligible, reason = sessionEligible's (a text on Ask is offered),
---   on = whether the message searches the text,
---   by_quick = Quick turned it off (QuickPreset.shown),
---   held = nil | "text" | "web" | "model" | "room" | "refused" | "plan": off for a reason of ours
---     (defaultOn),
---   asks_first = the text is asked for before the message is sent (asksFirst) }
function BookToolRunner.inNextMessage(to, ui, has)
    local QuickPreset = require("koassistant.request.quick_preset")
    local features = {}
    for k, v in pairs(to.features or {}) do features[k] = v end
    features._tools_active, features._no_search_yet = has.own, nil
    local web_now = has.web_now
    if web_now == nil then web_now = QuickPreset.shown("web", has.web, has.quick, features) end
    local request = { provider = to.provider, model = to.model, features = features,
        enable_web_search = web_now == true }
    local state = {}
    state.eligible, state.reason = BookToolRunner.sessionEligible(request, ui, { offer = true })
    local by_quick = QuickPreset.forces("tools", has.quick, features)
    local own, held = has.own, nil
    if own == nil then
        -- (what Quick changes is told against the message as it would be without Quick)
        local web
        if by_quick then web = has.web == true and ModelConstraints.requestCanSearch(request) end
        own, held = BookToolRunner.defaultOn(request, ui, { web = web, chat = has.chat })
    end
    state.on, state.by_quick = QuickPreset.shown("tools", own, has.quick, features)
    if not by_quick then state.held = held end
    state.asks_first = state.eligible and state.on and not BookToolRunner.oneConversation(request)
        and not (features.is_general_context or features.is_library_context)
    return state
end

--- inNextMessage for the input window. A model picked for this chat counts, and the Quick
--- preset's (Dialogs.runTarget).
--- @param own boolean|nil its own On or Off for the search
--- @param web boolean|nil the same for the web search
function BookToolRunner.inWindow(configuration, ui, own, web)
    local features = configuration.features or {}
    local provider, model = require("koassistant.ui.picture_menu").target(nil, configuration)
    return BookToolRunner.inNextMessage({ provider = provider, model = model, features = features }, ui,
        { own = own, web = web, quick = features._session_quick_answer })
end

--- A chat's record (data_kinds) after an answer that read something in the text on its way:
--- only then was the chat given any of it.
--- @param chat table  what holds the record: the chat's MessageHistory, or a saved chat
--- @param provenance table|boolean|nil  the answer's (run's fifth argument to on_complete)
function BookToolRunner.recordRead(chat, provenance)
    local used = type(provenance) == "table" and provenance.book_tools
    if type(used) ~= "table" or not ((used.lookups or 0) > 0 or used.whole_text) then return end
    chat.data_kinds = require("koassistant.ui.data_access").joinKinds(chat.data_kinds, { "book_text" })
end

--- What the long press on the button says where the search is off for a reason of ours.
--- @param held string|nil inNextMessage's
function BookToolRunner.heldNote(held)
    if held == "text" then
        return _("Text is off: all the text the AI may read is in this chat already, so there is nothing to look up. A tap on Text turns it on anyway.")
    elseif held == "web" then
        return _("Text is off because Web is on: with this model, searching both takes one more request for every message. A tap on Text turns it on anyway.")
    elseif held == "model" then
        return _("Text is off here: with this model, it takes one more request for every message. A tap on Text turns it on anyway.")
    elseif held == "room" then
        return _("Text is off here: your own server may give the model too small a context window for it (it needs 16K or more). A tap on Text turns it on anyway.")
    elseif held == "refused" then
        return _("Text is off for now: the provider refused a message that could search, and answered it without. A tap on Text turns it on anyway.")
    elseif held == "plan" then
        return _("Text is off for now: the last answer that searched took more than your plan allows. A tap on Text turns it on anyway.")
    end
    return nil
end

--- The line a tap on Web shows where it took the search of the text away.
--- @param before table, now table  inNextMessage's, before the tap and after it
function BookToolRunner.offForWeb(before, now)
    if before.eligible and before.on and now.held == "web" then
        return _("Text is off while Web is on. Tap Text for both.")
    end
    return nil
end

-- The messages of a chat with its end said on the last one (`chat_end`, on copies): what
-- follows is written for one send alone (the reader's place, the answer's language, what
-- there is to look up), and the next message's request has the answer in its place. So the
-- two requests are the same up to here and no further, which a provider that reads a start
-- back only from where it was told to keep it has to know (cache_marks.lua).
local function withChatEnd(messages)
    if type(messages) ~= "table" or #messages == 0 then return messages end
    local out, last = {}, {}
    for i, message in ipairs(messages) do out[i] = message end
    for k, v in pairs(out[#out]) do last[k] = v end
    last.chat_end = true
    out[#out] = last
    return out
end
BookToolRunner._withChatEnd = withChatEnd  -- exposed for unit tests

-- Convenience wrapper: route through BookToolRunner.run when shouldUse is true,
-- otherwise call query_fn directly. Lets all chat reply paths share one call site
-- without each caller knowing about the runner.
function BookToolRunner.queryWith(query_fn, messages, cfg, callback, plugin, ui)
    -- (asked before the line below uses up a consent to read past the place)
    local hides_thinking = BookToolRunner.hidesThinking(cfg, ui)
    -- Live spoiler line: decorate a COPY, so that each send carries exactly one
    -- line, current as of that send. The shown copy of the first question
    -- stays out of every request (MessageHistory.wireMessages).
    -- What was found for earlier answers goes along as far as this model and plan take it.
    local fits
    local send_messages = require("koassistant.request.message_history").wireMessages(messages, function(chars)
        fits = fits or BookToolRunner.wholeTextFitsModel(cfg or {}, messages)
        return fits(TOOLS_CHARS + chars)
    end)
    local own_messages = send_messages and #send_messages or 0
    send_messages = withChatEnd(send_messages)
    send_messages = BookToolRunner.decorateSpoilerMessages(send_messages,
        liveSpoilerLine(cfg, ui),
        cfg and cfg.features and cfg.features._spoiler_in_prompt)
    local with_place = send_messages and #send_messages or 0
    -- the answer language last of all (B891): an action's first request alone
    local first_line = cfg and cfg.features and cfg.features._answer_language_line
    send_messages = BookToolRunner.decorateLanguageLine(send_messages, first_line)
    -- a language picked for this chat (B893): its line on every other request,
    -- its sentence in the system text of the copy that is sent
    send_messages = BookToolRunner.decoratePickedLanguage(send_messages,
        cfg and cfg.features and cfg.features._session_language, first_line)
    local all_messages = send_messages and #send_messages or 0
    local send_cfg = BookToolRunner.pickedLanguageConfig(cfg)
    -- told to the streaming window on the copy that is sent, this send's alone
    local AnswerNow = require("koassistant.request.answer_now")
    local can_answer_now = AnswerNow.offered(cfg, messages)
    if hides_thinking or can_answer_now then
        if send_cfg == cfg then
            send_cfg = {}
            for k, v in pairs(cfg) do send_cfg[k] = v end
        end
        send_cfg._hide_thinking = hides_thinking or nil
        send_cfg._can_answer_now = can_answer_now or nil
    end
    -- Answer now, tapped while the text was searched for this action: its
    -- answer is asked for at once too (this send's alone)
    local features = cfg and cfg.features
    if features and features._answering_now then
        features._answering_now = nil
        send_cfg, send_messages = AnswerNow.request(send_cfg, send_messages)
    end
    -- A chat's system text is written at its start, and an action's question
    -- with it. Where the web was turned off in the chat since, or a model was
    -- picked that cannot search, our words about searching stay out of what is
    -- sent (B1095): told to search, with nothing to search with, a model
    -- writes the search out as its answer (B798)
    if send_cfg and not AnswerNow.searches(send_cfg) then
        send_cfg, send_messages = AnswerNow.withoutSearchWords(send_cfg, send_messages)
    end
    local searches = BookToolRunner.shouldUse(send_cfg, ui, { messages = messages })
    -- What an action's request is to look up is that one send's: the chat that
    -- follows holds the same table (send_cfg may have one of its own)
    local task = features and features._tool_task
    if task then features._tool_task, send_cfg.features._tool_task = nil, nil end
    if searches then
        return BookToolRunner.run({
            query_fn = query_fn,
            messages = send_messages,
            config = send_cfg,
            settings = plugin and plugin.settings,
            plugin = plugin,
            ui = ui,
            task = task,
            has_text = holdsAllText(send_cfg, ui, { messages = messages }),
            lines = all_messages - own_messages,
            language_line = all_messages > with_place and send_messages[all_messages].content or nil,
            on_complete = callback,
        })
    end
    return query_fn(send_messages, send_cfg, callback, plugin and plugin.settings)
end

-- Whole-text path (docs/tool_based_context_plan.md 9.6 step 0, the "if it fits, put it
-- in the prompt" rule): when the readable text is no longer than the reader's size
-- (wholeTextLimit) and the model is known to take it (wholeTextFitsModel), the gather
-- skips its rounds and phase 2 gets the text itself. A search over a 20-page range hands
-- the model 12 snippets of a text it could simply read.
-- Returns nil (search as usual) when the text overflows, is empty, would not fit the
-- model, or the setting is off.
-- Size first, text second. Pages are screens, so bytes per page are roughly constant
-- within a book: three sampled pages spread through the range give an estimate, and a
-- range that is clearly over budget is skipped without extracting it. (The first
-- version asked the extractor for the whole range with a size cap; it extracts the
-- entire range and truncates afterwards, which froze the device on an 18k-page book.)
-- A range that plausibly fits is then measured page by page with an early exit, and
-- taken in one piece: a page ends in the middle of a sentence, or of a word.
local WHOLE_TEXT_SAMPLE_PAGES = 3
local WHOLE_TEXT_ESTIMATE_SLACK = 1.5  -- skip when the estimate exceeds this times the budget

local function estimateReadableBytes(tools, first_page, end_page, limit)
    local span = end_page - first_page + 1
    if span <= WHOLE_TEXT_SAMPLE_PAGES * 2 then return 0 end  -- too small to bother
    local sampled = 0
    for i = 1, WHOLE_TEXT_SAMPLE_PAGES do
        local page = first_page - 1 + math.floor(span * (i - 0.5) / WHOLE_TEXT_SAMPLE_PAGES)
        page = math.max(first_page, math.min(end_page, page))
        sampled = sampled + #tools:roughPageText(page, limit + 1)
    end
    return sampled / WHOLE_TEXT_SAMPLE_PAGES * span
end

-- The reader's size ("Text Search: Read Short Texts Whole", B402). false = Off and
-- true = Medium are the old on/off switch's own values, kept as two of the choices so a
-- stored pick reads right without a migration.
local WHOLE_TEXT_SIZES = { small = 16000, medium = 64000, large = 128000 }
local function wholeTextLimit(features)
    local v = (features or {}).tool_whole_text
    if v == false or v == "off" then return nil end
    return WHOLE_TEXT_SIZES[v] or WHOLE_TEXT_SIZES.medium
end
BookToolRunner.wholeTextLimit = wholeTextLimit  -- exposed for unit tests

-- What the model is known to take (B402), for the text plus the rest of the prompt: the
-- per-minute plan this session knows and the context window a refusal has named (the
-- dispatch path's own RateLimits condition), its context window, and the one a server of
-- the reader's own is known to give, less what the answer needs. A text that would not fit
-- is searched instead of sent to be refused.
local ANSWER_ROOM = 4096  -- tokens (what ollama.lua adds to a prompt when it asks for a window)
-- What a request whose size is known (`tokens`, B1179) leaves of the plan's minute for the answer
-- and the thinking before it; one taken at three bytes a token leaves more than it seems to
local PLAN_ANSWER_TOKENS = 1500
local MOST_BYTES_A_TOKEN = 6
local function wholeTextFitsModel(config, messages)
    local RateLimits = require("koassistant.request.rate_limits")
    local provider = config.provider or config.default_provider
    local model = ModelConstraints.dispatchModel(config)
    local base = RateLimits.promptChars(config.system and config.system.text, messages)
    local _own, room = ModelConstraints.ownServerRoom(provider, model, config.features)
    return function(text_chars, tokens)
        local chars = base + text_chars
        local taken = tokens and tokens + PLAN_ANSWER_TOKENS - RateLimits.FLOOR
        if RateLimits.promptExceedsPlan(provider, model, chars, ModelConstraints.learnedWindow(provider, model), taken) then
            return false
        end
        if ModelConstraints.checkContextWindow(provider, model, chars) then return false end
        return not room or chars / RateLimits.BYTES_PER_TOKEN + ANSWER_ROOM <= room
    end
end
BookToolRunner.wholeTextFitsModel = wholeTextFitsModel  -- exposed for unit tests

local function wholeReadableText(tools, features, fits)
    local limit = wholeTextLimit(features)
    if not limit then return nil end
    local scope = tools:getScope()
    local first_page = tonumber(scope.start_page) or 1
    local end_page = tonumber(scope.end_page)
    if not end_page or end_page < 1 then return nil end
    local estimate = estimateReadableBytes(tools, first_page, end_page, limit)
    if estimate > limit * WHOLE_TEXT_ESTIMATE_SLACK then
        return nil
    end
    -- The model's limits on the same lenient estimate, before anything is extracted
    if fits and estimate > 0 and not fits(estimate / WHOLE_TEXT_ESTIMATE_SLACK) then
        return nil
    end
    local total = 0
    for page = first_page, end_page do
        -- limit + 1 so an oversized single page is seen as such (the default per-page
        -- extraction cap would hide it).
        local ok, text = pcall(tools.getPageText, tools, page, limit + 1)
        if not ok then return nil end
        total = total + #text
        if total > limit then return nil end
    end
    -- (its pages fit: what it says of its own places is on top of that)
    local ok, whole = pcall(tools.extract, tools, first_page, end_page, 2 * limit, "answer")
    local text = ok and not whole.truncated and whole.text:gsub("^%s+", ""):gsub("%s+$", "") or ""
    if #text == 0 then return nil end
    if fits and not fits(#text) then return nil end
    -- What its first and last page are called, where that is not KOReader's own count
    local first, last = whole.first_number, whole.last_number
    if first == tostring(first_page) and last == tostring(end_page) then first, last = nil, nil end
    return {
        text = text,
        chars = #text,
        start_page = first_page,
        end_page = end_page,
        first_number = first,
        last_number = last,
        total_pages = scope.total_pages,
        reading_scope = scope.reading_scope,
        place_withheld = scope.place_withheld,
    }
end

local function wholeTextRangeLine(whole)
    -- (its pages by the numbers it names them with: how many there are in all, those do not say)
    local pages = whole.first_number and string.format("Pages %s-%s", whole.first_number, whole.last_number)
    if whole.reading_scope == "part" then
        return (pages or string.format("Pages %d-%d of %d", whole.start_page, whole.end_page, whole.total_pages or whole.end_page))
            .. ", the part the reader chose for this task; the rest of the text is not given here."
    end
    if whole.reading_scope ~= "full" and whole.total_pages and whole.end_page < whole.total_pages then
        if whole.place_withheld then
            return "The text from its start up to the place the reader has reached; spoiler protection keeps the later pages out of reach, so say so if the question needs them."
        end
        return (pages or string.format("Pages 1-%d of %d", whole.end_page, whole.total_pages))
            .. ", up to the reader's current position; spoiler protection keeps the later pages out of reach, so say so if the question needs them."
    end
    return (pages or string.format("Pages 1-%d", whole.end_page)) .. ", the whole text."
end

-- The page range comes AFTER the text: a page turn then changes only the block's end, so
-- providers that cache by prefix in small steps (OpenAI and DeepSeek, for two) still reuse
-- the text read before. With the range first, the change began at the top and the whole
-- text was billed again (B402).
local WHOLE_TEXT_HEAD = "[The readable text, in full]"
local function wholeTextBlock(whole)
    return (whole.reading_scope == "part" and "[The part of the text the reader chose, in full]"
        or WHOLE_TEXT_HEAD) .. "\n\n" .. whole.text
        .. "\n\n[End of the readable text] " .. wholeTextRangeLine(whole)
end

-- Where a chat's messages hold that block already, given at a lookup of an earlier message
-- (MessageHistory.wireMessages puts it back), or nil
local function wholeTextAt(messages)
    local head = require("koassistant.prompts.templates").PASSAGES_HEAD .. "\n" .. WHOLE_TEXT_HEAD
    for i, message in ipairs(messages or {}) do
        if message.is_context and type(message.content) == "string"
                and message.content:sub(1, #head) == head then
            return i
        end
    end
    return nil
end

-- About how long a tool's result is in a request, or its messages and its tools are
local function resultChars(value)
    if type(value) == "string" then return #value + 3 end
    if type(value) ~= "table" then return 6 end
    local n = 2
    for key, item in pairs(value) do
        n = n + (type(key) == "string" and #key + 3 or 0) + resultChars(item)
    end
    return n
end

--- The question about the text, for a search that is part of the answer: asked when the model
--- first wants to look something up (run), or when an answer that has not asked yet is sent
--- to the background. An Allow holds as at any other door: for this chat, for the book, as
--- the reader picks. "Continue without" is for this message alone, so the next message that
--- needs the text asks again.
--- @param go function  go(true), go(false) = not for this message, go(nil) = cancelled
function BookToolRunner.askForText(plugin, config, ui, go)
    local Gates = require("koassistant.request.privacy_gates")
    local features = config.features or {}
    local provider = config.provider or config.default_provider
    local path = ui and ui.document and ui.document.file
    -- Answered on a copy: what the chat keeps of the answer is settled below. (A decline of
    -- an earlier message is none of this one's.)
    local asked = {}
    for k, v in pairs(features) do asked[k] = v end
    if type(features._data_once) == "table" then
        local once = {}
        for k, v in pairs(features._data_once) do once[k] = v end
        once.kinds = {}
        for kind, allowed in pairs(features._data_once.kinds or {}) do once.kinds[kind] = allowed end
        if once.kinds.book_text == false then once.kinds.book_text = nil end
        asked._data_once = once
    end
    require("koassistant.ui.data_access").withAccess(plugin, nil, {
        features = asked, provider = provider, path = path, ui = ui,
        kinds = { { kind = "book_text", required = false } },
        action_name = _("Text Search"),
        amounts = { book_text = _("the passages it looks up in this book") },
        on_cancel = function() go(nil) end,
    }, function()
        local allowed = Gates.resolve("book_text", Gates.context(asked, provider,
            { ds = ui and ui.doc_settings, path = path })) == "allow"
        -- (More… may have changed a setting, whatever the answer was)
        local kept = features._data_once
        Gates.copyPrivacy(asked, features)
        if not allowed then features._data_once = kept end
        go(allowed)
    end)
end

-- The same for a text that went in full, no lookups (summarizeToolCall's kind of line)
local function wholeTextTraceLine(whole)
    local pages = pageSpan(whole.first_number or whole.start_page or 1, whole.last_number or whole.end_page)
    if whole.reading_scope == "part" then return T(_("Read all of the part you picked (p. %1)"), pages) end
    if whole.reading_scope ~= "full" and whole.end_page < (whole.total_pages or 0) then
        return T(_("Read the whole text up to your page (p. %1)"), pages)
    end
    return _("Read the whole text")
end

-- Execute a turn's tool calls in order, then opts.on_done(executed, saw_done). search_text
-- runs off the UI thread (BookTools.executeAsync); while its child runs the kill sits in
-- opts.cancel_slot, so the window's Stop and Answer now keep their semantics, and
-- opts.on_cancelled stands in for the killed round's callback (it must apply the same
-- guards). Without a window a waiting message shows the search, where the run's other waits
-- stand (opts.corner = in the corner); a tap on it cancels.
-- opts.on_wait(seconds|nil) reports the elapsed search time (nil = the search ended).
local function runToolCalls(tools, calls, opts)
    local executed = {}
    local saw_done = false
    local index = 0
    local next_call
    next_call = function()
        index = index + 1
        local call = calls[index]
        if not call then return opts.on_done(executed, saw_done) end
        if opts.skip_done and call.name == "done" then
            saw_done = true
            return next_call()
        end
        if opts.on_call then opts.on_call(call) end
        local cancelled = false
        local wait_box = nil
        local function closeWait()
            if wait_box then
                local box = wait_box
                wait_box = nil
                box.dismiss_callback = nil  -- fires on any close, programmatic included
                pcall(function() require("ui/uimanager"):close(box) end)
            end
        end
        local cancel = tools:executeAsync(call.name, call.args or {}, function(result)
            if cancelled then return end
            if opts.cancel_slot then opts.cancel_slot.cancel = nil end
            closeWait()
            if opts.on_wait then opts.on_wait(nil) end
            table.insert(executed, { call = call, result = result })
            if opts.on_result then opts.on_result(call, result) end
            return next_call()
        end, function(seconds)
            if not cancelled and opts.on_wait then opts.on_wait(seconds) end
        end)
        if cancel then
            local function kill()
                if cancelled then return end
                cancelled = true
                pcall(cancel)
                closeWait()
                if opts.on_wait then opts.on_wait(nil) end
                opts.on_cancelled()
            end
            if opts.cancel_slot then
                opts.cancel_slot.cancel = kill
            end
            if not opts.has_status then
                local ok, box = pcall(function()
                    return require("koassistant.ui.waiting").message{
                        text = opts.corner and _("Searching the text…") or _("Searching the text…\nTap to stop."),
                        corner = opts.corner,
                        dismissable = true,
                        dismiss_callback = function()
                            wait_box = nil
                            if opts.cancel_slot and opts.cancel_slot.cancel then
                                local slot_cancel = opts.cancel_slot.cancel
                                opts.cancel_slot.cancel = nil
                                slot_cancel()
                            else
                                kill()
                            end
                        end,
                    }
                end)
                if ok and box then
                    wait_box = box
                    pcall(function() require("ui/uimanager"):show(box) end)
                end
            end
        end
    end
    next_call()
end

-- A plan's limit in the middle of an answer, in seconds: the longest wait for it, and how long
-- an answer waits for it in all. And how many waits in a row, with nothing brought between them.
local PLAN_WAIT_SECONDS = 60
local PLAN_WAITS_SECONDS = 180
local PLAN_WAITS_IN_A_ROW = 3

-- A request that searches the text, from its first message to the answer.
-- params: { query_fn, messages, config, settings, plugin, ui, on_complete,
--           task = an action's own search (gatherForAction, in_answer), or nil,
--           has_text = the chat holds all there is to read (the reader turned the search on for it),
--           lines = how many of the last messages are lines of ours (queryWith: the place,
--           the answer's language), language_line = the text of the last one where it names
--           the language: it stays the last thing a request says (B891), whatever is looked up }
function BookToolRunner.run(params)
    params = params or {}
    BookToolRunner._cancelled = false
    BookToolRunner._skip_gather = false
    local query_fn = params.query_fn
    local on_complete = params.on_complete
    if not query_fn then
        if on_complete then on_complete(false, nil, "Book tool runner missing query function") end
        return nil
    end

    local config = params.config or {}
    local features = config.features or {}
    local provider = config.provider or config.default_provider
    local offer = require("koassistant.ui.background_tasks").offerOf(config)
    -- An action's own request (gatherForAction, in_answer): its scope, and what to look up
    local task = params.task
    local reading_scope = task and task.scope or resolveReadingScope(config, params.ui)
    -- (the answer to a typed message may say where something stands)
    local text_places = "answer"
    if task then text_places = task.text_places end
    local tools = BookTools:new(params.ui, buildToolSettings(features, reading_scope, task and task.part,
        task and task.place, provider, text_places))
    local trace = task and task.trace or {}  -- (what was read ahead for it stands first)
    local tool_outputs = {}
    local token_usage = nil
    local tool_turns = 0
    local tool_calls = 0
    local budget = budgetFor(features)
    local completed = false
    local answering_now = false  -- Answer now ended the lookups
    local in_two_steps = not BookToolRunner.oneConversation(config)
    -- Whether the text may be read for this message. nil = it is on Ask: the reader is asked
    -- when the model first wants something from it (askForText), and until then nothing of it
    -- goes out. In two steps it is allowed by now (shouldUse).
    local may_read = BookToolRunner.consentState(config, params.ui) == "allow" or nil

    -- A text no longer than the reader's size is given whole, and there is nothing to look up:
    -- with the question where the search is a step of its own, else at the first lookup, from
    -- where it stays in the chat. (For an action gatherForAction has asked that.)
    local whole_text
    local function giveWhole()
        if task or params.has_text or not in_two_steps and wholeTextAt(params.messages) then return nil end
        whole_text = wholeReadableText(tools, features, wholeTextFitsModel(config, params.messages))
        if whole_text then trace = { wholeTextTraceLine(whole_text) } end
        return whole_text
    end

    -- What a request that looks things up is sent: the chat, and what there is to look up.
    -- It grows by each turn and its results, and by nothing else.
    local messages
    local function startMessages()
        messages = copyMessages(params.messages)
        local language = params.language_line and table.remove(messages)
        appendScopeMessage(messages, scopeForMessage(tools, params.ui, features, not may_read),
            task and task.passage and ((task.run_up and LOOK_KNOWN or LOOK_ALONE) .. "\n"
                .. (in_two_steps and PASSAGE_COLLECT or PASSAGE_LOOK)) or nil)
        if language then table.insert(messages, language) end
    end

    -- How much was found, and whether the message with so much more is known not to fit: the
    -- plan and the size of the model, as far as this session has learned them
    -- @param tokens number|nil  how big that request is, where it is known (sizeOf)
    local found_chars = 0
    local function fits(more_chars, tokens)
        return wholeTextFitsModel(config, params.messages)(more_chars, tokens)
    end

    -- How big a request of this answer is in the provider's own tokens, once it has counted one
    -- (B1179): by how many bytes made a token there, less a tenth, since what was found after it
    -- may be denser. Three bytes are taken for one until then (RateLimits), a third too many in
    -- most scripts: a search would end while the plan has room for more.
    local bytes_a_token
    -- @param request_config table  the request's: its rules and its tools count
    -- @return number bytes, number|nil tokens
    local function sizeOf(request_config, list, more_chars)
        local system = request_config.system
        local bytes = #(type(system) == "table" and system.text or "") + resultChars(request_config.tools)
            + resultChars(list) + (more_chars or 0)
        return bytes, bytes_a_token and math.ceil(bytes / bytes_a_token) or nil
    end
    -- @param usage table|nil  the answer's own count (DebugUtils.extractUsage)
    local function counted(bytes, usage)
        local tokens = type(usage) == "table" and usage.input_tokens or 0
        -- (Claude states apart what it read from its cache and wrote there)
        if tokens > 0 and usage.cache_creation then tokens = tokens + usage.cache_creation + (usage.cache_read or 0) end
        -- (no text has so many bytes to a token: a count of a part of the request)
        if tokens > 0 and bytes / tokens < MOST_BYTES_A_TOKEN then bytes_a_token = bytes / tokens * 0.9 end
    end

    -- One conversation: what its requests share (StreamHandler:showStreamDialog lists it),
    -- the one that is out, and what the last turn looked up
    local lookups = {}
    local pending
    local just_found = {}
    local brought = 0  -- requests that brought something

    -- Gather-phase status window (streamed sessions only): one dialog that ticks per
    -- lookup round; closed before phase 2, whose normal stream dialog takes its place.
    local status_handle
    local search_wait = nil  -- elapsed seconds of the running search child, for the window
    -- Cancel handle for the in-flight non-streaming request while its loading dialog is
    -- suppressed (the status window replaces it). Filled by handleNonStreamingBackground
    -- via config._register_cancel; consumed by the status window's Stop.
    local cancel_slot = {}

    local function closeStatus()
        if status_handle then
            status_handle.close()
            status_handle = nil
        end
    end

    local function updateStatus()
        if not status_handle then return end
        local counter = tool_calls == 1 and _("1 lookup so far")
            or T(_("%1 lookups so far"), tool_calls)
        local lines = { _("Searching the text…"), counter, "" }
        for _idx, item in ipairs(trace) do
            table.insert(lines, "• " .. item)
        end
        if search_wait then
            table.insert(lines, "")
            table.insert(lines, T(_("Still searching… %1 s"), search_wait))
        end
        status_handle.setText(table.concat(lines, "\n"))
    end

    local function finish(success, answer, err, reasoning, web_search_used)
        if completed then return end
        completed = true
        closeStatus()
        if lookups.window then lookups.window.close() end
        -- (a request with no tools in it, answered with one more lookup: there is nothing to show)
        if success and type(answer) == "table" then
            success, answer, err = false, nil, _("The model asked for one more search instead of answering.")
        end
        if not success and brought > 0 and onPlanLimit(err) then
            keepOff(config, "plan")
            -- (said where it changes what this chat's next message does)
            if not task and features._tools_active == nil
                    and select(2, BookToolRunner.defaultOn(config, params.ui)) == "plan" then
                err = err .. "\n\n" .. _("This answer took more than your plan allows, so for the next hour this model answers without searching the text. A tap on Text turns the search on anyway.")
            end
        end
        if success and type(answer) == "string" then
            -- The lookups trace, the raw tool-result dump (may contain book-text snippets),
            -- and the token-usage footer are developer diagnostics for the experimental tools:
            -- emit only behind their own opt-in (NOT show_debug_in_chat — that's the general
            -- debug section). Off by default → clean answers.
            if config.features and config.features.tool_workflow_diagnostics == true then
                answer = appendTrace(answer, trace)
                answer = appendVerboseToolOutput(answer, tool_outputs)
                answer = appendTurnTokenUsage(answer, token_usage)
            end
        end
        -- Fold book-tool lookups into the provenance slot (5th arg): the per-message
        -- "Searched the book" indicator + the "Show Sources" viewer read it from the
        -- saved message, replacing the old note baked into the answer text.
        local provenance = web_search_used
        if success and (tool_calls > 0 or whole_text) then
            if type(provenance) ~= "table" then
                provenance = provenance and { web_search = true } or {}
            end
            -- (kept with the answer: the chat's later requests get it back. A text that goes
            -- with every question is not)
            local passages
            if tool_calls > 0 then
                passages = buildGatherBundle(tool_outputs, budget.bundle_chars)
            elseif not in_two_steps then
                passages = wholeTextBlock(whole_text)
            end
            provenance.book_tools = { lookups = tool_calls, trace = trace,
                whole_text = whole_text and true or nil, passages = passages }
        end
        if on_complete then
            on_complete(success, answer, err, reasoning, provenance)
        end
    end

    -- A request goes out. One that a sleep stopped, or that a sleep between two requests
    -- held back, goes out when the run is woken.
    local sent = 0
    local function send(request)
        pending = request
        if lookups.asleep then return nil end
        lookups.streamed = nil
        sent = sent + 1
        return request()
    end

    -- Between two requests of a run that has left its window: no window's controls reach it,
    -- so the list's Stop and a sleep do
    local function holdAway()
        offer:attach({
            stop = function() lookups.stopped(false, nil, _("Request cancelled by user.")) end,
            sleep = function()
                lookups.asleep = true
                return true
            end,
        })
    end

    -- A plan's limit for a minute, met in the middle of an answer: what was looked up would be
    -- lost, and the same question would meet it again. Waited for where the provider says how
    -- long, then the same request goes out. The time counts, not how often: a provider that does
    -- not count what it has in its cache names a few seconds, for each request of a long search.
    -- The last one is the wait after which another whole one would be too much, or the third in
    -- a row that brought nothing.
    -- @param last function|nil  what goes out after the last wait in place of the same request:
    --   one lookup more, and the limit would be met with no wait left
    -- @return boolean  whether it is waited for
    local waited, in_a_row, brought_then = 0, 0, 0
    local function noMoreWaits()
        return waited > PLAN_WAITS_SECONDS - PLAN_WAIT_SECONDS or in_a_row >= PLAN_WAITS_IN_A_ROW
    end
    local function waitForPlan(err, request, last)
        if brought ~= brought_then then in_a_row, brought_then = 0, brought end
        if noMoreWaits() or brought == 0 or not onPlanLimit(err) then return false end
        local seconds = require("koassistant.request.rate_limits").retryAfter(err, provider,
            ModelConstraints.dispatchModel(config))
        if not seconds or seconds > PLAN_WAIT_SECONDS then return false end
        seconds = math.ceil(seconds) + 1
        waited, in_a_row = waited + seconds, in_a_row + 1
        if not noMoreWaits() then last = nil end
        local UIManager = require("ui/uimanager")
        local box
        if offer and offer:away() then
            holdAway()
        else
            box = require("koassistant.ui.waiting").message{
                text = T(_("Your plan's limit for one minute is reached.\nThe answer goes on in %1 s.\nTap to stop."), seconds),
                corner = features._minimal_popup_eligible == true or features._corner_notice == true,
                dismissable = true,
                dismiss_callback = function()
                    box = nil
                    finish(false, nil, _("Request cancelled by user."))
                end,
            }
            UIManager:show(box)
        end
        local at = sent
        UIManager:scheduleIn(seconds, function()
            if box then
                box.dismiss_callback = nil  -- fires on any close, programmatic included
                UIManager:close(box)
            end
            -- (a run woken from a sleep has asked again by itself)
            if completed or sent ~= at then return end
            if last then last() else send(request) end
        end)
        return true
    end

    -- The message as any other, with no search in it: a model that takes no tools, a text that
    -- may not be read where the search is a step of its own.
    -- @param answered function|nil  called when an answer came
    local function answerWithout(answered)
        closeStatus()
        if offer then offer.resend, offer.ask_first = function() return answerWithout(answered) end, nil end
        return query_fn(copyMessages(params.messages), config, function(success, answer, err, reasoning, web_search_used, usage)
            if completed then return end
            token_usage = mergeUsage(token_usage, usage)
            if success and answered then answered() end
            finish(success, answer, err, reasoning, web_search_used)
        end, params.settings)
    end

    -- The first request was refused because the model takes no tools: kept for this exact model
    -- (the search is not offered on it from then on), said in a line, and the message is
    -- answered as any other. Refused for no reason that was named: asked once without the
    -- tools, and only an answer shows that they were it. An action that was to look things up
    -- shows the refusal.
    -- @return boolean  whether it goes on
    local function withoutTools(err)
        local model = ModelConstraints.dispatchModel(config)
        local named = ModelConstraints.toolsRefusal(err, provider, model)
        if task or not (named or ModelConstraints.mayBeTheTools(err, provider, model)) then return false end
        local function tell(text)
            if offer and offer:away() then return end
            require("ui/uimanager"):show(require("ui/widget/notification"):new{ text = text, timeout = 3 })
        end
        if named then
            tell(_("This model can't search the text, so it answers without."))
            answerWithout()
        else
            answerWithout(function()
                keepOff(config, "refused")
                tell(_("The search was refused, so this answer is without it."))
            end)
        end
        return true
    end

    -- What the turns before an answer said, thought and found on the web is part of it. A
    -- stream's window puts them together itself; for answers that come whole it is done here.
    local function keepTurn(turn, web)
        if lookups.streamed then return end
        local words, thought = ToolWire.wordsOf(turn)
        local inline
        words, inline = ResponseParser.extractThinkTags(words)
        thought = thought or inline
        local kept = ResponseParser.wordsBeforeSearch(words or "", ResponseParser.TEXT_SEARCH_MARKER)
        lookups.said = (lookups.said or "") .. kept
        if thought then lookups.thought = (lookups.thought and lookups.thought .. "\n\n" or "") .. thought end
        lookups.web = ResponseParser.joinWeb(lookups.web, web)
    end
    local function withTurns(answer, reasoning, web)
        if lookups.streamed then return answer, reasoning, web end
        if type(answer) == "string" then answer = (lookups.said or "") .. answer end
        -- (a table says that reasoning was asked for and is not shown)
        if lookups.thought and type(reasoning) ~= "table" then
            reasoning = lookups.thought .. (reasoning and "\n\n" .. reasoning or "")
        end
        return answer, reasoning, ResponseParser.joinWeb(lookups.web, web)
    end

    -- Gather phase 2: a NORMAL request (streaming and web search per the user's settings)
    -- built from the ORIGINAL history — no tool turns to replay, so no tools declaration —
    -- with the gathered passages injected as a context block before the user's question.
    -- After Answer now it is asked for at once: no thinking and no web search comes
    -- before that answer either (AnswerNow.request).
    local startGenerate
    startGenerate = function()
        closeStatus()
        local base_config, base_messages = config, params.messages
        if answering_now then
            base_config, base_messages = require("koassistant.request.answer_now").request(config, params.messages)
        end
        local gen_messages = copyMessages(base_messages)
        -- (a text given whole at an earlier message is not sent twice)
        if whole_text and wholeTextAt(gen_messages) then table.remove(gen_messages, wholeTextAt(gen_messages)) end
        -- What was found, cut to what fits where that is known to be less
        local gen_config = ConfigHelper:deepCopy(base_config)
        gen_config.tools = nil
        local room = budget.bundle_chars
        local function bundleFits(chars) return fits(chars, select(2, sizeOf(gen_config, gen_messages, chars))) end
        while room > 2000 and not bundleFits(math.min(room, found_chars)) do room = math.floor(room / 2) end
        local bundle = buildGatherBundle(tool_outputs, room)
        local context_text
        local limits = lookupLimitsBlock(tool_outputs)
        if whole_text then
            context_text = wholeTextBlock(whole_text)
        elseif bundle and #bundle > 0 then
            context_text = require("koassistant.prompts.templates").PASSAGES_HEAD .. "\n" .. bundle
            if limits then context_text = context_text .. "\n\n" .. limits end
            context_text = context_text .. "\n\n" .. NOT_FOUND
        elseif tool_calls > 0 then
            -- Lookups ran but returned nothing usable: say so honestly instead of letting
            -- the model imply it read the text (same spirit as {text_fallback_nudge}).
            -- When phase 2 has web search available, say so — "answer from general
            -- knowledge" alone reads as an instruction NOT to search.
            local web_available
            if base_config.enable_web_search ~= nil then
                web_available = base_config.enable_web_search == true
            else
                web_available = features.enable_web_search == true
            end
            web_available = web_available
                and ModelConstraints.supportsWebSearch(provider, ModelConstraints.dispatchModel(config))
            local Templates = require("koassistant.prompts.templates")
            context_text = "[Lookup note]\nThe lookups found no relevant passages for this question. "
                .. (web_available and Templates.LOOKUPS_EMPTY_WEB or Templates.LOOKUPS_EMPTY)
                .. " and general knowledge, and say so when the text itself would have been needed."
            if limits then context_text = context_text .. "\n\n" .. limits end
        else
            -- No lookups at all (the model called done at once, or Answer now came before
            -- the first). Phase 2 is a normal request that knows nothing about the tools, so
            -- an answer about the book's content would read as if the text were checked.
            -- Say what was within reach and ask for the disclosure only when it applies.
            local scope = scopeForMessage(tools, params.ui, features, true)
            local range = ""
            if scope.reading_scope ~= "full" and scope.end_page and scope.total_pages
                and scope.end_page < scope.total_pages and not scope.place_withheld then
                range = string.format(" Only pages 1-%d of %d were within reach (the reader's current position; spoiler protection).",
                    scope.end_page, scope.total_pages)
            end
            context_text = "[Lookup note]\nThe text was not consulted for this question: no lookups were made."
                .. range
                .. " If your answer describes what the text says, state that it comes from general knowledge and not from the text itself; a question that does not concern its content needs no such note."
        end
        if context_text then
            local insert_at = #gen_messages + 1 - (params.lines or 0)
            for i = #gen_messages, 1, -1 do
                local msg = gen_messages[i]
                if msg.role == "user" and not msg.is_context then
                    insert_at = i
                    break
                end
            end
            -- The readable text goes right after the chat's opening context message, the
            -- same place every turn, so every turn after the first finds it inside the
            -- prompt cache's prefix; passages found by a search answer one question and
            -- stay just before it (B402). Only an opening context message anchors it: the
            -- live spoiler line is context too, and it comes last.
            local opening = gen_messages[1]
            if whole_text and opening and opening.role == "user" and opening.is_context then
                insert_at = 2
            end
            table.insert(gen_messages, insert_at, {
                role = "user",
                content = context_text,
                is_context = true,
            })
        end
        local _bytes, tokens = sizeOf(gen_config, gen_messages)
        gen_config._prompt_tokens = tokens
        -- (one conversation whose model was told to answer and asked for more, or whose next
        -- request would not fit: what it said before it looked something up stays)
        local goes_on = not in_two_steps and not answering_now
        if goes_on then gen_config._lookups = function() return lookups end end
        -- An answer waited for in the background and stopped by a sleep is
        -- asked for again with what was found: no second search (B930)
        if offer then
            offer.ask_first = nil  -- nothing more is read
            offer.resend = function()
                lookups.asleep = nil
                return startGenerate()
            end
        end
        local function request()
            return query_fn(gen_messages, gen_config, function(success, answer, err, reasoning, web_search_used, usage)
                if completed then return end
                token_usage = mergeUsage(token_usage, usage)
                if not success and waitForPlan(err, request) then return end
                if success and goes_on then
                    answer, reasoning, web_search_used = withTurns(answer, reasoning, web_search_used)
                end
                -- The "Searched the book — N lookups" trust signal is no longer appended to
                -- the answer text: finish() folds the lookups into the provenance slot and
                -- the chat view renders it as a per-message indicator (keeps saved answers
                -- and exports clean).
                finish(success, answer, err, reasoning, web_search_used)
            end, params.settings)
        end
        return send(request)
    end

    local step_gather
    step_gather = function()
        if completed then return nil end
        if BookToolRunner._cancelled then
            finish(false, nil, _("Request cancelled by user."))
            return nil
        end
        if tool_turns >= budget.turns or tool_calls >= budget.calls then
            -- Budget exhausted = gathered enough; generate from what we have.
            return startGenerate()
        end

        local tool_config = buildToolConfig(config, "gather", reading_scope)
        tool_config.features.loading_message = tool_turns == 0
            and _("Text Search\nThinking...")
            or _("Text Search\nReading...")
        if status_handle then
            tool_config.features._suppress_loading_dialog = true
        end
        tool_config._register_cancel = function(cancel_fn)
            cancel_slot.cancel = cancel_fn
        end
        local bytes, tokens = sizeOf(tool_config, messages)
        tool_config._prompt_tokens = tokens

        return query_fn(messages, tool_config, function(success, answer, err, reasoning, web_search_used, usage)
            cancel_slot.cancel = nil
            -- A round parked behind NetworkMgr:runWhenConnected can fire AFTER Stop
            -- already finished the run — bail before doing any work with its result.
            if completed then return end
            token_usage = mergeUsage(token_usage, usage)
            counted(bytes, usage)
            -- Answer now has already gone on to the answer (startGenerate); what
            -- becomes of this round (usually its cancel) must neither finish() the
            -- run nor start another round.
            if BookToolRunner._skip_gather then return end
            if not success then
                if tool_turns == 0 and withoutTools(err) then return end
                finish(false, nil, err, reasoning, web_search_used)
                return
            end
            brought = brought + 1

            if type(answer) ~= "table" or answer._tool_calls ~= true then
                -- The model answered as prose instead of gathering (provider ignored the
                -- gather protocol). Accept it — same outcome as interactive mode; discarding
                -- and regenerating would double-bill the turn.
                finish(true, answer, nil, reasoning, web_search_used)
                return
            end

            local calls = answer.calls or {}
            if #calls == 0 then
                finish(false, nil, _("The model sent an empty search request"))
                return
            end

            tool_turns = tool_turns + 1

            return runToolCalls(tools, calls, {
                skip_done = true,
                cancel_slot = cancel_slot,
                has_status = status_handle ~= nil,
                on_call = function() tool_calls = tool_calls + 1 end,
                on_result = function(call, result)
                    table.insert(trace, summarizeToolCall(call, result, tools))
                    found_chars = found_chars + resultChars(result)
                    updateStatus()
                end,
                on_wait = function(seconds)
                    search_wait = seconds
                    updateStatus()
                end,
                on_cancelled = function()
                    -- Same guard as the round callback above: Answer now sets its
                    -- flag before it stops the search and goes on by itself.
                    if completed or BookToolRunner._skip_gather then return end
                    finish(false, nil, _("Request cancelled by user."))
                end,
                on_done = function(executed, saw_done)
                    if completed or BookToolRunner._skip_gather then return end
                    if #executed > 0 then
                        table.insert(tool_outputs, { executed = executed })
                    end

                    if saw_done then
                        -- done terminates the phase; this turn is never replayed (phase 2
                        -- starts from the original history), so unanswered echoed calls
                        -- can't 400.
                        return startGenerate()
                    end

                    if #executed > 0 then
                        -- Budget-aware prompt (tools_ux_plan.md §2): the round's last
                        -- result table carries the remaining budget — stringifyResult
                        -- JSON-encodes the table verbatim, so this reaches the model on
                        -- every provider. The bundle and diagnostics formatters read named
                        -- fields, so it never leaks to the user.
                        local last_result = executed[#executed].result
                        if type(last_result) == "table" then
                            last_result.lookup_budget = budgetLeft(budget, tool_turns, tool_calls)
                        end
                        -- Keep the gather conversation going in the provider's native wire shape.
                        ToolWire.appendToolTurn(provider, messages, answer.raw_assistant_turn, executed)
                    end
                    updateStatus()
                    return step_gather()
                end,
            })
        end, params.settings)
    end

    -- The two steps. A text that fits goes with the question whole, and nothing is looked up
    local function startGather()
        if giveWhole() then return startGenerate() end
        startMessages()
        -- Status window only for streamed sessions; with streaming off, the per-round
        -- loading InfoMessages (and phase 2's own) remain the UI, exactly as interactive.
        if features.enable_streaming ~= false then
            local ok, StreamHandler = pcall(require, "koassistant.request.stream_handler")
            if ok and StreamHandler and StreamHandler.showToolStatusDialog then
                -- pcall the construction too: a failed dialog must degrade to the
                -- per-round loading InfoMessages, never kill the request.
                local ok2, handle = pcall(StreamHandler.showToolStatusDialog, {
                    settings = {
                        large_stream_dialog = features.large_stream_dialog,
                        response_font_size = features.markdown_font_size,
                        enable_emoji_icons = features.enable_emoji_icons == true,
                    },
                    initial_text = _("Searching the text…"),
                    on_stop = function()
                        BookToolRunner._cancelled = true
                        if cancel_slot.cancel then
                            -- Kills the in-flight subprocess; its callback lands in
                            -- step_gather's not-success branch → finish(cancelled).
                            local cancel = cancel_slot.cancel
                            cancel_slot.cancel = nil
                            pcall(cancel)
                        else
                            finish(false, nil, _("Request cancelled by user."))
                        end
                    end,
                    on_answer_now = function()
                        -- No more lookups, the answer from what was found: kill the round
                        -- that is out and go straight to phase 2. The dead round's callback
                        -- stops at the flag (guard in step_gather).
                        if completed or BookToolRunner._skip_gather then return end
                        BookToolRunner._skip_gather = true
                        answering_now = true
                        if cancel_slot.cancel then
                            local cancel = cancel_slot.cancel
                            cancel_slot.cancel = nil
                            pcall(cancel)
                        end
                        startGenerate()
                    end,
                })
                if ok2 and type(handle) == "table" then status_handle = handle end
            end
        end
        return step_gather()
    end

    -- One conversation

    -- A search that is running ends, and nobody is told of it
    local function endSearch()
        local cancel = cancel_slot.cancel
        cancel_slot.cancel = nil
        if cancel then pcall(cancel) end
    end

    -- The reader stopped while no request was on its way
    lookups.stopped = function(...)
        finish(...)
        endSearch()
    end

    lookups.answerNow = function()
        if completed or answering_now then return nil end
        answering_now, pending = true, nil
        endSearch()
        return startGenerate()
    end

    -- The reader's answer on the text, asked for once however many wait for it: a lookup, and
    -- the Background button (whose Cancel is no answer for the lookup, which then asks itself)
    local asking
    local function askForText(go)
        if asking then
            table.insert(asking, go)
            return
        end
        asking = { go }
        BookToolRunner.askForText(params.plugin, config, params.ui, function(answer)
            local waiting = asking
            asking = nil
            if completed then return end
            may_read = answer
            if offer and answer ~= nil then offer.ask_first = nil end
            for i, told in ipairs(waiting) do
                if answer == nil and i > 1 then askForText(told) else told(answer) end
            end
        end)
    end

    local ask

    -- The last request: this too only appends (the system text stays the earlier requests', see
    -- buildToolConfig), so the thinking blocks the history replays stay valid.
    local function askFinal(instructions)
        table.insert(messages, {
            role = "user",
            content = instructions .. (params.language_line and "\n" .. params.language_line or ""),
        })
        return ask("final")
    end
    local function finalInstructions()
        return FINAL_INSTRUCTIONS .. (reading_scope ~= "full" and FINAL_NOTE_CURRENT or "")
    end

    -- A turn whose calls are answered with no lookup (strict providers want a result for each)
    local function answerCalls(turn, resultOf)
        local executed = {}
        for i, call in ipairs(turn.calls) do
            executed[i] = { call = call, result = resultOf(i) }
        end
        ToolWire.appendToolTurn(provider, messages, turn.raw_assistant_turn, executed)
    end

    local step

    -- What a turn asked for, looked up; then the next request
    local lookUp
    lookUp = function(turn)
        local calls = turn.calls or {}
        if #calls == 0 then
            return finish(false, nil, _("The model sent an empty search request"))
        end
        local away = offer ~= nil and offer:away()
        if may_read == nil and not away then
            return askForText(function(answer)
                if completed or answering_now then return end
                if answer == nil then return finish(false, nil, _("Request cancelled by user.")) end
                -- (the window under the question is drawn first)
                require("ui/uimanager"):scheduleIn(0.1, function()
                    if not (completed or answering_now) then lookUp(turn) end
                end)
            end)
        end
        if not may_read then
            answerCalls(turn, function() return { ok = false, error = NOT_ALLOWED } end)
            return askFinal(NOT_ALLOWED_INSTRUCTIONS)
        end
        just_found = {}
        if tool_turns == 0 and giveWhole() then
            table.insert(just_found, trace[1])
            if lookups.window then lookups.window.lookedUp(trace[1]) end
            answerCalls(turn, function(i)
                if i > 1 then return { ok = true, notes = { WHOLE_ELSEWHERE } } end
                return { ok = true, text = whole_text.text, range = wholeTextRangeLine(whole_text), notes = { WHOLE_NOTE } }
            end)
            return askFinal(finalInstructions())
        end
        tool_turns = tool_turns + 1
        if away and not lookups.window then holdAway() end
        -- Every call of the turn is carried out: each must get a result, or strict providers
        -- (Anthropic) refuse the next request (HTTP 400). The budget caps the turns that
        -- follow (step), so a turn may slightly overrun it.
        return runToolCalls(tools, calls, {
            cancel_slot = cancel_slot,
            has_status = away or lookups.window ~= nil,
            corner = features._minimal_popup_eligible == true or features._corner_notice == true,
            on_call = function() tool_calls = tool_calls + 1 end,
            on_result = function(call, result)
                local line = summarizeToolCall(call, result, tools)
                found_chars = found_chars + resultChars(result)
                table.insert(trace, line)
                table.insert(just_found, line)
                if lookups.window then lookups.window.lookedUp(line) end
            end,
            on_cancelled = function()
                if completed or answering_now then return end
                finish(false, nil, _("Request cancelled by user."))
            end,
            on_done = function(executed)
                if completed or answering_now then return end
                table.insert(tool_outputs, { executed = executed })
                -- Budget-aware prompt: see the step_gather counterpart above. The answer may
                -- come next, so the last thing it reads names its language too.
                local last_result = executed[#executed].result
                if type(last_result) == "table" then
                    last_result.lookup_budget = budgetLeft(budget, tool_turns, tool_calls)
                    last_result.answer_language = params.language_line
                end
                -- Serialize the model echo + tool results in the provider's native shape.
                ToolWire.appendToolTurn(provider, messages, turn.raw_assistant_turn, executed)
                return step()
            end,
        })
    end

    -- Whether the conversation as it stands now is not known to be too long for one more request
    local round_config  -- the last one's
    local function nextFits()
        return fits(TOOLS_CHARS + found_chars, round_config and select(2, sizeOf(round_config, messages)))
    end

    -- What a request that was refused can still become. The first one: a search in two steps
    -- (a provider that takes no streamed request with tools), or no search (withoutTools). A
    -- later one: an answer from as much of what was found as fits, the same request a little
    -- later, or, where the server may not have taken what a lookup leaves in it (a turn it
    -- wants in another shape), an answer from what was found by a request without any of that.
    -- @return boolean  whether it goes on
    local function goesOnAfter(request, err)
        if Constants.isUserCancel(err) then return false end
        if brought > 0 then
            -- (refused for its size alone: it was bigger than it was taken for)
            if ModelConstraints.isSizeError(err) and require("koassistant.request.rate_limits").refusalKind(err) ~= "burst" then
                bytes_a_token = nil
            end
            if not whole_text and not nextFits() then
                startGenerate()
                return true
            end
            -- (after the last wait the small request: what was found, and no tools. It is half the
            -- size, and a model that is only told to stop may answer without thinking and make it up)
            if waitForPlan(err, request, startGenerate) then return true end
            if not ModelConstraints.mayBeTheTools(err, provider, ModelConstraints.dispatchModel(config)) then
                return false
            end
            startGenerate()
            return true
        end
        if not (lookups.streamed and refusesStreamedTools(err)) then return withoutTools(err) end
        refused_streamed_tools[modelKey(config)] = true
        -- (a run that has left its window ends: the two steps wait in one)
        if offer and offer:away() then return false end
        in_two_steps = true
        if may_read then
            startGather()
        else
            askForText(function(answer)
                if answer == nil then return finish(false, nil, _("Request cancelled by user.")) end
                if answer then return startGather() end
                return answerWithout()
            end)
        end
        return true
    end

    -- One request of the conversation ("tools" or "final": buildToolConfig), and what
    -- becomes of what it brings
    ask = function(mode)
        local request
        request = function()
            round_config = buildToolConfig(config, mode, reading_scope)
            round_config._lookups = function() return lookups end
            local bytes, tokens = sizeOf(round_config, messages)
            round_config._prompt_tokens = tokens
            -- (what a waiting box says while an answer comes whole: what was just looked up)
            if #just_found > 0 and round_config.features.loading_message == nil then
                round_config.features.loading_message = _("Searching the text:") .. "\n• "
                    .. table.concat(just_found, "\n• ")
            end
            return query_fn(messages, round_config, function(success, answer, err, reasoning, web_search_used, usage)
                if completed or answering_now then return end
                pending = nil
                token_usage = mergeUsage(token_usage, usage)
                counted(bytes, usage)
                if not success then
                    if goesOnAfter(request, err) then return end
                    return finish(false, nil, err, reasoning, web_search_used)
                end
                brought = brought + 1
                if type(answer) == "table" and answer._tool_calls == true then
                    keepTurn(answer.raw_assistant_turn, web_search_used)
                    -- Told to answer from what it has, and it asks for more: the answer is
                    -- asked for by a request that has no tools
                    if mode == "final" then return startGenerate() end
                    return lookUp(answer)
                end
                answer, reasoning, web_search_used = withTurns(answer, reasoning, web_search_used)
                return finish(true, answer, nil, reasoning, web_search_used)
            end, params.settings)
        end
        return send(request)
    end

    step = function()
        if completed then return nil end
        -- (known not to fit: asked for with as much of what was found as does)
        if found_chars > 0 and not nextFits() then return startGenerate() end
        if tool_turns < budget.turns and tool_calls < budget.calls then return ask("tools") end
        return askFinal(finalInstructions())  -- the lookups are used up
    end

    if in_two_steps then return startGather() end
    if offer then
        offer.resend = function()
            lookups.asleep = nil
            if pending then return send(pending) end
        end
        -- Nobody is there to ask once the run has left its window: asked as it leaves
        if may_read == nil then
            offer.ask_first = function(leave)
                askForText(function(answer)
                    if answer ~= nil then leave() end
                end)
            end
        end
    end
    startMessages()
    return step()
end

--- What an action asks, for the lookup round (B992): its own prompt, without what stands for
--- material (that round gets none of it) and without the work's name (the answering request
--- names it, as the reader's Book info allows). Model-facing, never translated.
function BookToolRunner.actionTask(action)
    action = action or {}
    local name = "Task: " .. tostring(action.text or action.id or "action")
    local prompt = type(action.prompt) == "string" and action.prompt or ""
    prompt = prompt:gsub('From "{title}"{author_clause}%.?{doi_clause}', "")  -- the built-ins' own naming line
        :gsub("{highlighted_text}", "the passage below")
        :gsub("{title}", "the text"):gsub("{author}", "its author")
        :gsub("{[%w_]+}", "")
        :gsub("[ \t]+\n", "\n"):gsub("\n\n\n+", "\n\n")
        :gsub("^%s+", ""):gsub("%s+$", "")
    if prompt == "" then return name end
    return name .. "\n\n" .. prompt
end

-- The lookup round's first message: the task, the passage, what leads up to it, and what to
-- collect. A run with no passage (an action about the whole work) is told its task alone.
local function gatherMessage(task, passage, run_up)
    if type(passage) ~= "string" or passage == "" then return task end
    local parts = { PASSAGE_TASK, "[Task]\n" .. task, "[The passage]\n" .. passage }
    if run_up then
        table.insert(parts, "[" .. run_up.heading .. "]\n" .. run_up.text)
    end
    table.insert(parts, "[What to collect]\n" .. (run_up and PASSAGE_KNOWN or PASSAGE_ALONE)
        .. "\n" .. PASSAGE_COLLECT)
    return table.concat(parts, "\n\n")
end
BookToolRunner._gatherMessage = gatherMessage  -- exposed for unit tests

-- An action's search (D3 smart retrieval — tools_ux_plan.md §4), before the action's own
-- request, which takes what is handed back here in place of extracted text: the readable
-- text itself where it fits; what the lookups found (the done-terminated loop, run here
-- against `question`); or, with in_answer, the task, and that request looks things up
-- itself (run()). No chat history is involved; activation is the popup's explicit source
-- choice, so posture/_tools_active play no role here (only sessionEligible, checked by the
-- popup before offering the option).
-- What leads up to a passage is read by the app before the first round (BookTools:readUpTo):
-- it goes into the question and ends the bundle; it is no lookup and is not counted.
-- params: { question = what is asked (actionTask), passage = the selected text or nil,
--           pictures = the records that go with it, passage_page = the page it is on (a
--           picture of the page as the passage: `passage` is then the line about it, B085),
--           query_fn, config, ui, settings,
--           in_answer = one conversation: nothing is looked up here (oneConversation),
--           text_places = what the text says of its own place for this answer
--           (Actions.textPlaces), nil for nothing,
--           answer_now = other words for the Answer now button, where what follows is no
--           answer (StreamHandler.showToolStatusDialog),
--           on_complete(bundle|nil, info) } — bundle is a string ("" = zero-gather);
--           nil bundle means the gather failed, with info = { cancelled = true } or
--           { error = msg }. On success info = { tool_calls = N, trace = {...},
--           answer_now = true where that button ended the search,
--           task = with in_answer, what the action's request takes along
--           (features._tool_task); the bundle is then what leads up to the passage }
--           (trace = per-lookup summary lines for the provenance surface).
function BookToolRunner.gatherForAction(params)
    params = params or {}
    local on_complete = params.on_complete or function() end
    local query_fn = params.query_fn
    local config = params.config or {}
    local features = config.features or {}
    if not query_fn then
        on_complete(nil, { error = "Book tool runner missing query function" })
        return nil
    end
    BookToolRunner._cancelled = false
    BookToolRunner._skip_gather = false
    local provider = config.provider or config.default_provider
    -- Explicit scope pick (round 4, maintainer: scope means SCOPE regardless of
    -- source): the unified popup's smart-retrieval dispatch stashes the committed
    -- scope — "full" = whole document (the Run consent already covered unread
    -- reach under protection), "current" = up to the reading position,
    -- { start_page, end_page } = the part picked there (B148: its text alone is
    -- searched, read and listed). Consumed ONCE here so it can never leak into a
    -- later session's tool scope; direct entries set nothing and keep the
    -- posture-resolved clamp.
    local reading_scope, part = takeScope(config, params.ui)
    local place = placeWithin(part, features, params.ui)
    local tools = BookTools:new(params.ui, buildToolSettings(features, reading_scope, part, place, provider,
        params.text_places))
    local budget = budgetFor(features)
    local messages
    local trace = {}
    local tool_outputs = {}
    local tool_turns = 0
    local tool_calls = 0
    local completed = false
    local cancel_slot = {}
    local status_handle
    local search_wait = nil

    local function closeStatus()
        if status_handle then
            status_handle.close()
            status_handle = nil
        end
    end

    local function updateStatus()
        if not status_handle then return end
        local counter = tool_calls == 1 and _("1 lookup so far")
            or T(_("%1 lookups so far"), tool_calls)
        local lines = { _("Searching the text…"), counter, "" }
        for _idx, item in ipairs(trace) do
            table.insert(lines, "• " .. item)
        end
        if search_wait then
            table.insert(lines, "")
            table.insert(lines, T(_("Still searching… %1 s"), search_wait))
        end
        status_handle.setText(table.concat(lines, "\n"))
    end

    local function finish(bundle, info)
        if completed then return end
        completed = true
        closeStatus()
        on_complete(bundle, info)
    end

    -- What leads up to the passage stands last, next to the task, where it stands when the
    -- text itself is sent; its room is kept from the start, whatever the lookups bring.
    local run_up_text = ""
    local function deliver(answer_now)
        local bundle = buildGatherBundle(tool_outputs, budget.bundle_chars - #run_up_text)
        if run_up_text ~= "" then
            bundle = bundle == "" and run_up_text or bundle .. "\n\n" .. run_up_text
        end
        finish(bundle, { tool_calls = tool_calls, trace = trace, answer_now = answer_now })
    end

    -- The readable text fits the reader's size and the model: the action gets it in full,
    -- no rounds. Its prompt is built afterwards, so the model check counts the system
    -- prompt and the text.
    local whole = wholeReadableText(tools, features, wholeTextFitsModel(config, nil))
    if whole then
        finish(wholeTextBlock(whole), { tool_calls = 0, trace = { wholeTextTraceLine(whole) }, whole_text = true })
        return nil
    end

    local run_up = params.passage and tools:readUpTo(params.passage, RUN_UP_CHARS, params.passage_page) or nil
    if run_up then
        table.insert(trace, T(_("Read what comes before the passage (p. %1)"),
            pageSpan(tools:spanOf(run_up.range.start_page, run_up.range.end_page))))
    end
    if params.in_answer then
        finish(run_up and run_up.text or "", { tool_calls = 0, trace = trace, task = {
            scope = reading_scope, part = part, place = place, trace = trace, text_places = params.text_places,
            passage = params.passage ~= nil, run_up = run_up ~= nil,
            label = run_up and (run_up.heading .. ":") or nil,
        } })
        return nil
    end
    if run_up then run_up_text = formatToolResultText("read_around", run_up) end
    messages = { { role = "user", content = gatherMessage(params.question or "", params.passage, run_up),
        pictures = params.pictures } }
    appendScopeMessage(messages, scopeForMessage(tools, params.ui, features))

    local step
    step = function()
        if completed then return nil end
        if BookToolRunner._cancelled then
            return finish(nil, { cancelled = true })
        end
        if tool_turns >= budget.turns or tool_calls >= budget.calls then
            return deliver()
        end

        local tool_config = buildToolConfig(config, "gather", reading_scope)
        tool_config.features.loading_message = tool_turns == 0
            and _("Text Search\nThinking...")
            or _("Text Search\nReading...")
        if status_handle then
            tool_config.features._suppress_loading_dialog = true
        end
        tool_config._register_cancel = function(cancel_fn)
            cancel_slot.cancel = cancel_fn
        end

        return query_fn(messages, tool_config, function(success, answer, err)
            cancel_slot.cancel = nil
            -- Answer now sets its flag before it stops this round, whose own "cancelled"
            -- comes at once, and hands over what was found itself (as in run()).
            if completed or BookToolRunner._skip_gather then return end
            if not success then
                -- (without streaming a round's own waiting message stops it, on a tap)
                return finish(nil, (BookToolRunner._cancelled or Constants.isUserCancel(err))
                    and { cancelled = true } or { error = err })
            end
            if type(answer) ~= "table" or answer._tool_calls ~= true then
                -- Provider ignored the gather protocol (prose despite mode ANY):
                -- there is no chat to accept it into — deliver what was gathered.
                return deliver()
            end
            local calls = answer.calls or {}
            if #calls == 0 then
                return deliver()
            end

            tool_turns = tool_turns + 1
            return runToolCalls(tools, calls, {
                skip_done = true,
                cancel_slot = cancel_slot,
                has_status = status_handle ~= nil,
                on_call = function() tool_calls = tool_calls + 1 end,
                on_result = function(call, result)
                    table.insert(trace, summarizeToolCall(call, result, tools))
                    updateStatus()
                end,
                on_wait = function(seconds)
                    search_wait = seconds
                    updateStatus()
                end,
                on_cancelled = function()
                    -- Answer now sets its flag before killing the search and delivers itself.
                    if completed or BookToolRunner._skip_gather then return end
                    finish(nil, { cancelled = true })
                end,
                on_done = function(executed, saw_done)
                    if completed or BookToolRunner._skip_gather then return end
                    if #executed > 0 then
                        table.insert(tool_outputs, { executed = executed })
                    end

                    if saw_done then
                        return deliver()
                    end

                    if #executed > 0 then
                        -- Budget-aware prompt: see the step_gather counterpart in run().
                        local last_result = executed[#executed].result
                        if type(last_result) == "table" then
                            last_result.lookup_budget = budgetLeft(budget, tool_turns, tool_calls)
                        end
                        ToolWire.appendToolTurn(provider, messages, answer.raw_assistant_turn, executed)
                    end
                    updateStatus()
                    return step()
                end,
            })
        end, params.settings)
    end

    -- Status window (same degradation pattern as run()'s gather mode): streamed sessions
    -- get the ticking dialog; otherwise the per-round loading InfoMessages remain the UI.
    if features.enable_streaming ~= false then
        local ok, StreamHandler = pcall(require, "koassistant.request.stream_handler")
        if ok and StreamHandler and StreamHandler.showToolStatusDialog then
            local ok2, handle = pcall(StreamHandler.showToolStatusDialog, {
                settings = {
                    large_stream_dialog = features.large_stream_dialog,
                    response_font_size = features.markdown_font_size,
                },
                initial_text = _("Searching the text…"),
                on_stop = function()
                    BookToolRunner._cancelled = true
                    if cancel_slot.cancel then
                        local cancel = cancel_slot.cancel
                        cancel_slot.cancel = nil
                        pcall(cancel)
                    else
                        finish(nil, { cancelled = true })
                    end
                end,
                answer_now = params.answer_now,
                on_answer_now = function()
                    -- Deliver the bundle gathered so far ("" on zero-gather, which the
                    -- caller's fallback path already handles). deliver() → finish() sets
                    -- completed, so a killed round's late callback bails on that guard.
                    if completed then return end
                    BookToolRunner._skip_gather = true
                    if cancel_slot.cancel then
                        local cancel = cancel_slot.cancel
                        cancel_slot.cancel = nil
                        pcall(cancel)
                    end
                    deliver(true)
                end,
            })
            if ok2 and type(handle) == "table" then status_handle = handle end
        end
    end
    return step()
end

BookToolRunner.function_declarations = FUNCTION_DECLARATIONS
-- Gather set incl. the empty-properties `done` tool — exported so the model
-- audit's tool legs probe the REAL specs (the empty-properties shape is the
-- field-found Gemini rejection class; tests/model_audit.lua T7 P1.3).
BookToolRunner.gather_declarations = GATHER_DECLARATIONS

function BookToolRunner.cancel()
    BookToolRunner._cancelled = true
end

return BookToolRunner
