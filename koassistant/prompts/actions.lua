-- Action definitions for KOAssistant
-- Actions are UI elements (buttons) that trigger AI interactions
--
-- This module separates concerns:
--   - Actions: UI definition, context, behavior control, API parameters
--   - Templates: User prompt text (in templates.lua)
--   - System prompts: AI behavior variants (in system_prompts.lua)
--
-- NEW ARCHITECTURE (v0.5):
--   System array: behavior (from variant/override/none) + domain [CACHED]

local Constants = require("koassistant.core.constants")
--   User message: context data + action prompt (template) + runtime input
--
-- Action schema:
--   id               - Unique identifier (required)
--   text             - Button display text (required)
--   context          - Where it appears: "highlight", "book", "library", "general", "both" (required)
--   template         - User prompt template ID from templates.lua (required for builtin)
--   prompt           - Direct user prompt text (for custom actions without template)
--   behavior_variant - Override global behavior: "mini", "standard", "full", "none" or a behavior id (optional)
--   behavior_override- Custom behavior text, replaces variant entirely (optional)
--   extended_thinking- Override global thinking: "off" to disable, "on" to enable (optional)
--   thinking_budget  - Token budget when extended_thinking="on" (1024-32000, default 4096)
--   api_params       - Optional API parameters: { temperature, max_tokens }
--   skip_language_instruction - Don't include user's language preferences in system prompt (optional)
--   skip_language_line - A built-in whose prompt names its answer's language in words: no line
--                      naming the answer language at its request's end (B891,
--                      SystemPrompts.answerLanguageLine; a language placeholder needs none)
--   skip_domain      - Don't include the domain layer in the system prompt (optional)
--   skip_background  - The book's Background note stays out of its requests (optional): for
--                      what a note would only distract, as in a translation or a definition.
--                      A domain left out (skip_domain) says nothing about it
--   enable_web_search - nil = the reader's setting (a chat's, a book's, the one for all
--                      books), true = always, false = never, "automatic" = never, but the
--                      reader's setting where ActionService.webRule says so: for a paper
--                      (doi_web_override) and where it answers without the book's text (the
--                      source popup's AI knowledge). Automatic on the action's page (optional)
--   skip_spoiler     - Spoiler-protection gate (spoiler_posture_plan.md §3), tri-state:
--                      nil = apply the resolved posture (chip > Type > book > global)
--                      to book/highlight-context requests (default), true = never
--                      (artifact/translate/dictionary families — the scope pick or the
--                      prompt owns spoiler discipline), false = as nil. The row Spoiler
--                      Protection of the action's page.
--                      When protected, prompts carrying {spoiler_free_nudge} resolve it
--                      in place; all others get it as a turn-level message at each send (queryWith)
--   include_book_context - Include book metadata with highlight context (optional)
--   about            - What the action does in one sentence, at most about 100 letters:
--                      under its name where its button is held (action_hold.lua) and on a
--                      panel. Every built-in has one (test_action_about); an action of the
--                      reader's own shows the first sentence of its description
--   description      - Human-readable summary of what the action does (optional, shown at
--                      the top of the action's page)
--   settings         - The id of the settings page (or of the one row of it) that is about
--                      this action: its long press ends with the way there. An id of
--                      settings_schema.lua, never a path (optional)
--   enabled          - Default enabled state (default: true)
--   builtin          - Whether this is a built-in action (default: true for this file)
--   storage_key      - Override chat save location (optional):
--                      nil/unset: Default (current document, or __GENERAL_CHATS__ for general context)
--                      "__SKIP__": Don't save this chat at all
--                      Custom string: Save to that pseudo-document
--   whole_answer     - A run that has no use for half an answer (the AI merges, a summary made
--                      on the way to another run): Stop in the streaming window cancels it,
--                      and one through Dialogs.executeActionForResult gets an answer that was
--                      cut off as an error that says so (optional)
--   source_selection - Open the scope and source popup before the action runs, where it has
--                      something to pick (ActionService.picksSource): the book's text
--                      (use_book_text, and a prompt with a place for it: placesForText), a
--                      saved summary (use_summary_cache), or, for an action whose answer is
--                      saved, the part of the book. "Ask every time" on the action's
--                      page. For an
--                      action on a passage it opens at EVERY door the action is tapped from
--                      (the input window, the highlight menu, a gesture, the dictionary
--                      popup, a window's selection menu; B974): Dialogs.opensSourcePicker
--                      decides, Dialogs.runWithSource runs the pick. A pick the reader
--                      keeps ("Always run like this", koassistant/ui/kept_source.lua)
--                      runs without the popup; it is stored with the settings, never on
--                      the action (optional)
--   smart_retrieval  - Offer "Smart retrieval" as a 4th source in the source popup: the AI
--                      gathers relevant passages via the local book tools and they replace
--                      full-text extraction (D3, tools_ux_plan.md §4). Only meaningful with
--                      source_selection and use_book_text; always rendered, grayed with the
--                      reason when unavailable (optional)
--   accept_quick_answer - Opt in to the session Quick Answer posture (⚡ chip): when the
--                      user has Quick Answer on, this action's dialog launch also gets
--                      the concise nudge + reasoning/web off (controls_parity_plan.md §10).
--                      Only for conversational explain-type actions — never artifact/JSON
--                      actions (X-Ray, quiz, translate) (optional, default false)
--   model_tier       - Speed hint (item 18e): use a faster model of the current provider
--                      for this action — "fastest" (walk ultrafast→flagship) or a tier
--                      name (ultrafast/fast/standard/flagship). Model only; prompt and
--                      settings unchanged. Active by default; Advanced → "Faster Models
--                      for Quick Actions" is the global kill-switch. Explicit
--                      provider/model pins and ⚡ session picks win; providers without
--                      tier placements keep the current model (optional)
--   local_handler    - Dispatch to a named handler (dialogs handleLocalAction) instead
--                      of the chat pipeline (xray_lookup, image_gen, image_words). The
--                      action's page has no rows on how it answers for these
--   local_note       - A note under the title of the action's page, in place of the
--                      generic "local action: no AI call is made" line — for local
--                      handlers that DO call an API (image_gen, image_words);
--                      translated string (optional)
--   popup_only       - With menu_button: a button of the dictionary popup alone
--                      (lookup_chat); the highlight menu's manager does not list it.
--   menu_only        - With menu_button: a button of the highlight menu alone
--                      (page_select, quick_switch, selection_chat, add_to_notebook); the
--                      dictionary popup's manager does not list it.
--   bypass_too       - With menu_button: a bypass can run it all the same
--                      (selection_chat, whose window opens on what was selected).
--   keeps_koa_mark   - The button keeps its (KOA) mark where the reader marks only the
--                      names KOReader has too (Constants.koaLabel): it stands among
--                      KOReader's own buttons under a name that says nothing of this
--                      plugin (lookup_chat, B875; book_info's About in the file browser)
--   picture_only     - An action of the menu on a picture of the page alone (read_as_text,
--                      B085; explain_figure, B1042): in no list, no other menu and no
--                      input window (ActionService:getAllActions leaves it out). What it
--                      shows on and where it stands: PictureMenu.actions
--   picture_not_kept - The answer to a picture is that picture's own words (read_as_text,
--                      translate): a chat that begins with it keeps no copy of a part of
--                      an EPUB's page (koassistant/chat/chat_pictures.lua) (optional)
--   passage_as_text  - The answer is the passage itself, written out (read_as_text): kept
--                      with the passage it is the text of the highlight there and no
--                      note on it (ChatGPTViewer:keepAsNote) (optional)
--   menu_button      - A button of the highlight menu and the dictionary popup, not an
--                      action on the selection (model_switch, quick_switch, page_select,
--                      selection_chat, add_to_notebook, lookup_chat): placed, moved and
--                      removed as the actions of that list are; the input dialogs, the
--                      menu of text selected in a window and the bypass pickers leave it
--                      out
--   goes_first       - It goes first when added to a list (model_switch), not last
--   goes_after       - It goes after this one when added to a list (quick_switch, after
--                      the model button), first where that one is not in the list
--   after_actions    - It stands at the end of the highlight menu's list, after the
--                      actions: what is added later goes before it, and of two the one
--                      with the higher number is last (add_to_notebook 1,
--                      selection_chat 2). Show Actions off leaves it in the menu
--   dictionary_action - An action about one word ("Dictionary action" on its page, B687).
--                      It alone decides that the word's sentence goes along as Dictionary
--                      Settings say (Actions.takesWordContext), that its answer is kept as
--                      a definition (ChatGPTViewer:noteKind) and is no chat by itself while
--                      they say so, that they are its settings, and that nothing attached
--                      goes with it. Never the window it opens in, nor the popup's list it
--                      stands on (optional)
--   section_subject  - The prompt's first "{title}"{author_clause} is what the action works
--                      on: a run on one section names the section there instead of the
--                      whole work (Actions.scopedPrompt; the built-ins that can run on a
--                      section) (optional)
--   part_wording     - The prompt's sentences that speak of the whole work, each with what
--                      a run on a part of it says instead: { { whole = "...", part = "..." } },
--                      or `section` / `so_far` in place of `part` for one kind of run; a
--                      pair whose `whole` is not in the prompt does nothing (optional)
--   text_places      - What the text of the work says of its own place when this action reads
--                      it (Actions.textPlaces): nil = the number of each page, or its chapters
--                      where the document has no page numbers that stay, with a line that asks
--                      for the place of what the answer quotes; "chapters" = which chapter it
--                      is in, and nothing asked (X-Ray, Recap); "none" (the quiz) (optional)
--   prompt_from      - Never written here: on a loaded built-in it marks that its prompt is
--                      the reader's own text in place of the one below, and is the digest of
--                      the text it was made from (koassistant/prompts/action_fields.lua).
--                      template, doi_prompt and update_prompt are not this file's then

local _ = require("koassistant.core.gettext")

local Actions = {}

-- ============================================================
-- Open Book Flags - Centralized Definition
-- ============================================================
-- Two categories: LIVE flags need an open book, SIDECAR flags can be read from disk.
-- Actions with only SIDECAR flags can work from file browser (no open book needed).
-- Actions with source_selection are forced open-book-only regardless of flags.

-- Flags that require a live open book (real-time document access)
Actions.LIVE_BOOK_FLAGS = {
    "use_book_text",
    "use_page_text",
    "use_reading_stats",
}

-- Flags that can be satisfied from sidecar data on disk (DocSettings)
Actions.SIDECAR_FLAGS = {
    "use_highlights",
    "use_annotations",
    "use_notebook",
}

-- Combined list (all flags that indicate per-book data needs)
-- Note: use_reading_progress is NOT here — it has sidecar fallback and doesn't
-- block file browser eligibility on its own
Actions.OPEN_BOOK_FLAGS = {
    "use_book_text",
    "use_page_text",
    "use_reading_progress",
    "use_highlights",
    "use_annotations",
    "use_reading_stats",
    "use_notebook",
}

-- Mapping from placeholders to the flags they require
-- Used for automatic flag inference from prompt text
Actions.PLACEHOLDER_TO_FLAG = {
    -- Reading progress placeholders
    ["{reading_progress}"] = "use_reading_progress",
    ["{progress_decimal}"] = "use_reading_progress",
    ["{time_since_last_read}"] = "use_reading_progress",
    ["{time_since_last_read_section}"] = "use_reading_progress",

    -- Highlights placeholders (just highlighted text, no notes)
    ["{highlights}"] = "use_highlights",
    ["{highlights_section}"] = "use_highlights",

    -- Annotations placeholders (highlights + user notes; degrades to highlights-only)
    ["{annotations}"] = "use_annotations",
    ["{annotations_section}"] = "use_annotations",

    -- Book text placeholders
    ["{book_text}"] = "use_book_text",
    ["{book_text_section}"] = "use_book_text",

    -- Reading stats placeholders (chapter info from open book)
    ["{chapter_title}"] = "use_reading_stats",
    ["{chapters_read}"] = "use_reading_stats",
    ["{page_number}"] = "use_reading_stats",

    -- Stats engagement group placeholders (from stats DB, double-gated: enable_advanced_stats + use_advanced_stats)
    ["{deep_reads}"] = "use_advanced_stats",
    ["{deep_reads_section}"] = "use_advanced_stats",
    ["{recently_finished}"] = "use_advanced_stats",
    ["{recently_finished_section}"] = "use_advanced_stats",
    ["{stalled}"] = "use_advanced_stats",
    ["{stalled_section}"] = "use_advanced_stats",
    ["{briefly_started}"] = "use_advanced_stats",
    ["{briefly_started_section}"] = "use_advanced_stats",

    -- Notebook placeholders
    ["{notebook}"] = "use_notebook",
    ["{notebook_section}"] = "use_notebook",

    -- Library placeholders
    ["{library}"] = "use_library",
    ["{library_section}"] = "use_library",

    -- Full document placeholders (same gate as book_text)
    ["{full_document}"] = "use_book_text",
    ["{full_document_section}"] = "use_book_text",
    -- (the text, or what the scope and source popup's pick puts in its stead)
    ["{document_context_section}"] = "use_book_text",

    -- Saved results: read by their own flags. What a result was made from
    -- decides whether it may be sent (its stamps, ContextExtractor)
    ["{xray_cache}"] = "use_xray_cache",
    ["{xray_cache_section}"] = "use_xray_cache",
    ["{analyze_cache}"] = "use_analyze_cache",
    ["{analyze_cache_section}"] = "use_analyze_cache",
    ["{summary_cache}"] = "use_summary_cache",
    ["{summary_cache_section}"] = "use_summary_cache",

    -- Surrounding context placeholder (for highlight actions)
    ["{surrounding_context}"] = "use_surrounding_context",
    ["{surrounding_context_section}"] = "use_surrounding_context",

    -- Page text placeholder (current visible page, exempt from text extraction gating)
    ["{page_text}"] = "use_page_text",
    ["{page_text_section}"] = "use_page_text",
}

-- Flags that are double-gated (require global consent + the action's own tick).
-- Never inferred from placeholders without a word: where an action is loaded
-- (custom_actions.lua, the migration of stored ones) they are left out, and its
-- author says them. The app's own prompt box ticks what a new placeholder asks
-- for and says so (action_editor.lua); whether it is sent is still decided in
-- Privacy & Data
Actions.DOUBLE_GATED_FLAGS = {
    "use_book_text",      -- gate: enable_book_text_extraction
    "use_highlights",     -- gate: enable_highlights_sharing
    "use_annotations",    -- gate: enable_annotations_sharing (degrades to highlights)
    "use_notebook",       -- gate: enable_notebook_sharing
    "use_library",        -- gate: enable_library_scanning
    "use_advanced_stats", -- gate: enable_advanced_stats
    -- (a saved result goes by what it was made from)
    "use_xray_cache",
    "use_analyze_cache",
    "use_summary_cache",
}

--- Ambient surrounding-context decision (surrounding_context_plan.md §1). Pure.
-- Central tri-state over the resolved ambient mode:
--   flag false → never include (dictionary family: their {context_section} channel
--     already carries the passage — ambient would double-provide);
--   flag true  → always include: action's own context_mode > ambient mode > sentence
--     (explicit-true actions like AI Wiki need disambiguation context even when the
--     ambient mode is off);
--   flag nil   → follow the ambient mode, with structural skips: local (no-AI)
--     actions, source_selection actions (they provide their own scope), actions that
--     get the word's sentence (takesWordContext), and prompts that already carry a
--     context channel ({surrounding_context*}, {document_context_section}).
-- Translate is special-cased on the translate_use_context setting (opt-in; its
-- action deliberately opts out of everything else) and never applies to full-page
-- translation (the input IS the page).
-- @param action table|nil action definition (nil = freeform Send: just the ambient mode)
-- @param features table config.features (translate_use_context, is_full_page_translate)
-- @param ambient_mode string|nil resolved per-book/global mode ("none"/nil = ambient off)
-- @return string|nil mode to extract with, or nil = do not include
function Actions.effectiveSurroundingContextMode(action, features, ambient_mode)
    features = features or {}
    local ambient = (ambient_mode and ambient_mode ~= "none") and ambient_mode or nil
    if not action then return ambient end
    if action.local_handler then return nil end
    local flag = action.use_surrounding_context
    if flag == false then return nil end
    if action.id == "translate" then
        if features.translate_use_context ~= true then return nil end
        if features.is_full_page_translate then return nil end
        return action.context_mode or ambient or "sentence"
    end
    if flag == true then
        return action.context_mode or ambient or "sentence"
    end
    -- nil flag: a prompt that carries the placeholder asked for the context
    -- itself, so it resolves like flag true (a UI-made action with another
    -- data flag never had the flag inferred and the placeholder stayed empty, B429)
    -- NOTE: template-based actions (action.template, no action.prompt) are invisible
    -- to these placeholder scans. Benign today — no highlight template carries a
    -- context channel — but read the resolved template here if one ever does.
    local prompt_text = action.prompt or ""
    if prompt_text:find("{surrounding_context", 1, true) then
        return action.context_mode or ambient or "sentence"
    end
    -- ambient path with structural skips
    if not ambient then return nil end
    if action.source_selection then return nil end
    if Actions.takesWordContext(action) or prompt_text:find("{document_context_section}", 1, true) then return nil end
    return ambient
end

--- Whether an action gets the text a word stands in, as a lookup does: as much of
--- it as Dictionary Settings say (Surrounding Context), with the word marked in it. Its
--- prompt has the place for it, or it is a dictionary action whose prompt names no
--- text around the word at all: then it goes after the prompt (MessageBuilder). A
--- pick of the reader's own for the text around the selection stands above that.
--- THE one rule: the request, the question before it, the marks and the page ask here.
--- @return boolean
--- @return boolean|nil true where it goes after the prompt
function Actions.takesWordContext(action)
    if type(action) ~= "table" then return false end
    local prompt = type(action.prompt) == "string" and action.prompt or ""
    if prompt:find("{context}", 1, true) or prompt:find("{context_section}", 1, true) then return true end
    if action.dictionary_action == true and action.use_surrounding_context == nil
            and not prompt:find("{surrounding_context", 1, true) then
        return true, true
    end
    return false
end

-- Built-in actions for highlight context
-- These use global behavior setting (no behavior_variant override)
Actions.highlight = {
    explain = {
        id = "explain",
        enable_web_search = false,
        accept_quick_answer = true,
        text = _("Explain"),
        about = _("Explains the passage clearly, in the tone of the text."),
        description = _("Explains the selected passage clearly, matching the tone of the source material."),
        context = "highlight",
        template = "explain",
        in_highlight_menu = 3,  -- Default in highlight menu
        -- Uses global behavior variant (mini/standard/full)
        api_params = {
            temperature = 0.5,  -- More focused for explanations
        },
        include_book_context = true,
        builtin = true,
    },
    -- Quick Explain (A9 sitting 2026-08-17): the fast sibling of Explain.
    -- (The original registerable-only decision was reversed same day — see
    -- the in_highlight_menu comment below.)
    quick_explain = {
        id = "quick_explain",
        enable_web_search = false,
        reasoning_config = "off",
        accept_quick_answer = true,
        -- Joined the menu defaults + DEFAULT_MINIMAL_POPUP_ACTIONS in the A9
        -- follow-up 2026-08-17 (maintainer): the minimal-popup registry needs a
        -- launch surface, and this is the popup's natural resident.
        in_highlight_menu = 4,
        text = _("Quick Explain"),
        about = _("Explains the passage in two or three sentences, on a fast model."),
        description = _("A two-or-three-sentence plain-language explanation of the selection, on a fast model."),
        context = "highlight",
        prompt = [[Explain this in two or three short sentences, in plain language. If it is a single word or phrase, explain what it means in this context:

"{highlighted_text}"]],
        include_book_context = true,
        -- No skip_domain (B762): the fast sibling of Explain differs from it in
        -- length and model, not in what it knows. The reader's domain and the
        -- book's Background go with it, as with Explain; the domain shapes
        -- identity rather than length and costs almost nothing in speed (the
        -- Quick preset keeps it by default for the same reason). It set
        -- skip_domain until v0.25.0 ("speed posture").
        model_tier = "fast",
        -- No compact_view / minimal_buttons (B263, maintainer 2026-09-27): not a
        -- dictionary action, so an answer the minimal popup cannot fit opens the
        -- normal chat window, never the compact dictionary one.
        api_params = {
            temperature = 0.4,
        },
        builtin = true,
    },
    -- Simplify (B301): the passage once more in plain words, nothing left out and
    -- nothing added. It is a translation into plain words where ELI5 beside it is an
    -- explanation with comparisons, so its answer opens in the small popup as a
    -- translation does (Constants.DEFAULT_MINIMAL_POPUP_ACTIONS). The wording is
    -- measured: six passages on three models (docs/research/2026-12-26/plain_words).
    simplify = {
        id = "simplify",
        in_highlight_menu = 5,
        enable_web_search = false,
        reasoning_config = "off",  -- A rewrite doesn't benefit from reasoning
        -- No accept_quick_answer: Quick asks for a few short sentences, and this
        -- prompt for everything the passage says
        text = _("Simplify"),
        about = _("Says the passage again in plain words, with nothing added and nothing left out."),
        description = _("Says the passage again in plain words: everything it says, in the same order, with nothing added and nothing left out."),
        context = "highlight",
        prompt = [[Say this passage again in plain words:

{highlighted_text}

Keep everything it says, in the same order: every claim, every condition, every fact. Add nothing, leave nothing out, and give no opinion or explanation of your own. Use short sentences, and an everyday word in place of every hard, old or formal one. Only where the meaning depends on a technical term, keep it and say in a few words what it is. Reply with the simpler version alone.]],
        include_book_context = true,
        api_params = {
            temperature = 0.4,
        },
        builtin = true,
    },
    eli5 = {
        id = "eli5",
        enable_web_search = false,
        reasoning_config = "off",  -- Simplification doesn't benefit from reasoning
        accept_quick_answer = true,
        text = _("ELI5"),
        about = _("The passage in everyday words, with examples."),
        description = _("Explains the passage in everyday language with comparisons and concrete examples, without sacrificing accuracy."),
        context = "highlight",
        template = "eli5",
        -- Uses global behavior variant
        api_params = {
            temperature = 0.6,
        },
        include_book_context = true,
        builtin = true,
    },
    summarize = {
        id = "summarize",
        enable_web_search = false,
        reasoning_config = "off",  -- Condensation doesn't benefit from reasoning
        text = _("Summarize"),
        about = _("The passage's main points, in short."),
        description = _("Condenses the selected passage to its essential points, keeping what matters and trimming the rest."),
        context = "highlight",
        template = "summarize",
        -- Uses global behavior variant
        api_params = {
            temperature = 0.4,  -- More deterministic for summaries
        },
        include_book_context = true,
        in_highlight_menu = 8,
        builtin = true,
    },
    elaborate = {
        id = "elaborate",
        enable_web_search = false,
        accept_quick_answer = true,
        text = _("Elaborate"),
        about = _("Says more about the passage: its ideas, its background, what follows from it."),
        description = _("Expands on the passage by unpacking concepts, adding context, and exploring implications."),
        context = "highlight",
        template = "elaborate",
        -- Uses global behavior variant
        api_params = {
            temperature = 0.7,  -- Balanced for expansive but coherent elaboration
        },
        include_book_context = true,
        builtin = true,
    },
    connect = {
        id = "connect",
        text = _("Connect"),
        about = _("Ties the passage to other works, thinkers and ideas."),
        description = _("Finds connections between the passage and broader themes, other works, thinkers, and intellectual traditions."),
        context = "highlight",
        prompt = [[Draw connections from this passage:

{highlighted_text}

Explore how it relates to:
- Other themes or ideas in this work
- Other books, thinkers, or intellectual traditions
- Broader historical or cultural context

Surface connections that enrich understanding, not tangential trivia. {conciseness_nudge} {hallucination_nudge}]],
        include_book_context = true,
        api_params = {
            temperature = 0.7,
        },
        builtin = true,
    },
    connect_with_notes = {
        id = "connect_with_notes",
        enable_web_search = false,
        text = _("Connect (With Notes)"),
        about = _("Ties the passage to your own highlights and notebook."),
        description = _("Connects the passage to your own highlights and notebook entries, revealing patterns and echoes in your reading. Requires annotations and notebook sharing to be enabled."),
        context = "highlight",
        include_book_context = true,
        requires = {"highlights"},      -- Block if no highlight-type data can reach the prompt
        -- Context extraction flags
        use_highlights = true,
        use_annotations = true,
        use_notebook = true,
        prompt = [[I just highlighted this passage:

"{highlighted_text}"

{annotations_section}

{notebook_section}

Help me connect this to my reading journey:

## Echoes
Does this passage relate to anything I've already highlighted or written about? What patterns or connections do you see?

## Fresh Angle
What's new or different about this passage compared to what I've noted before?

## Worth Adding
Based on this highlight, is there anything I might want to add to my notebook? A question, connection, or thought?

If I have no prior highlights or notebook entries, just reflect on this passage and suggest what might be worth noting.

{conciseness_nudge}]],
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
    },
    -- Context-aware highlight actions (use book text extraction)
    explain_in_context = {
        id = "explain_in_context",
        enable_web_search = "automatic",
        accept_quick_answer = true,
        text = _("Explain in Context"),
        about = _("Explains the passage with the help of the rest of the text."),
        description = _("Helps you understand what a passage means: its content, context, and the ideas it builds on. Comprehension-focused. Works well for longer or particularly difficult passages that benefit from document context."),
        context = "highlight",
        use_book_text = true,
        use_summary_cache = true,
        include_book_context = true,
        source_selection = true,  -- Show source selection popup
        smart_retrieval = true,   -- D3 pilot: offer "Smart retrieval" source (tools_ux_plan.md §4)
        prompt = [[Explain this passage in context:

"{highlighted_text}"

From "{title}"{author_clause}.{doi_clause}

{document_context_section}

Help me understand what this passage means:
1. **Meaning**: What is being said, argued, or shown here?
2. **Context**: What leads up to this moment — what has the reader already encountered that makes this passage land?
3. **References**: Key concepts, terms, or prior ideas it builds on or assumes

Focus on comprehension — help me grasp what I'm reading, not evaluate it. {conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.5,
        },
        builtin = true,
    },
    analyze_in_context = {
        id = "analyze_in_context",
        enable_web_search = "automatic",
        text = _("Analyze in Context"),
        about = _("Ties the passage to your own highlights, notes and notebook."),
        description = _("Connects the passage to your own reading: your highlights, annotations, notebook entries, and the threads you've been tracking. Reader-focused, not just content-focused."),
        context = "highlight",
        use_book_text = true,
        use_summary_cache = true,
        use_highlights = true,           -- Annotations imply highlights
        use_annotations = true,
        use_notebook = true,
        include_book_context = true,
        source_selection = true,  -- Show source selection popup
        smart_retrieval = true,   -- D3 pilot: offer "Smart retrieval" source (tools_ux_plan.md §4)
        prompt = [[Analyze this passage through the lens of my reading:

"{highlighted_text}"

From "{title}"{author_clause}.{doi_clause}

{document_context_section}

{annotations_section}

{notebook_section}

Connect this passage to my engagement with the work:
1. **Why it matters**: What makes this passage significant at this point in my reading?
2. **My reading so far**: If I've highlighted or annotated related passages, how does this connect to what I've already found notable?
3. **Developing threads**: Does this advance, complicate, or echo ideas I've been tracking? If I have notebook entries, do any connect to this passage?
4. **What to notice**: Based on this passage and my notes, what might be worth paying attention to going forward?

If no highlights, annotations, or notebook entries are provided, focus on what makes this passage significant in the context of the work and what a reader might want to notice going forward.

This is about what this passage means for ME as a reader — not just what it means in the abstract. {conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
    },
    -- Thematic Connection: Analyze how passage relates to larger themes
    thematic_connection = {
        id = "thematic_connection",
        enable_web_search = "automatic",
        doi_web_override = true,
        text = _("Thematic Connection"),
        about = _("How the passage is made: its language, its structure, its place in the whole."),
        description = _("Examines the author's craft: how language, structure, and technique achieve the passage's effect, and how it fits into the work's thematic architecture."),
        context = "highlight",
        use_book_text = true,
        use_summary_cache = true,
        include_book_context = true,
        source_selection = true,  -- Show source selection popup
        prompt = [[Analyze the craft and thematic work of this passage:

"{highlighted_text}"

From "{title}"{author_clause}.{doi_clause}

{document_context_section}

Examine how this passage works:

## Craft
How does the author's choice of language, structure, imagery, or placement achieve its effect? What techniques are at play?

## Thematic Weight
Which major themes does this passage develop, reinforce, or complicate? What is it doing in the larger architecture of the work?

## Patterns
Does this passage echo, subvert, or resolve patterns established elsewhere? How does it fit into the work's internal logic?

Ground the analysis in the specific passage — what makes THIS particular piece of writing work the way it does. {conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
    },
    -- Web-enhanced highlight actions (force web search on)
    fact_check = {
        id = "fact_check",
        enable_web_search = true,  -- Force web search even if global setting is off
        text = _("Fact Check"),
        about = _("Checks the passage's claims on the web and names its sources."),
        description = _("Searches the web to verify claims in the selected passage, rating accuracy and citing current sources as evidence."),
        settings = "web_search_submenu",
        context = "highlight",
        include_book_context = true,
        skip_domain = true,  -- Fact-checking format is standardized
        skip_background = true,
        prompt = [[Fact-check this claim or statement:

"{highlighted_text}"

Search for current, reliable sources to verify accuracy. For each claim:

**Verdict:** Accurate / Partially accurate / Misleading / Inaccurate / Unverifiable

**Evidence:** What do current sources say? Cite specific findings.

**Nuance:** Important context, caveats, or recent developments that affect the claim's accuracy.

If multiple claims are present, address each separately. If the passage is opinion rather than factual claim, note that and assess the underlying factual premises instead.

{conciseness_nudge} {hallucination_nudge}]],
        api_params = {
            temperature = 0.3,  -- Low temp for factual accuracy
        },
        builtin = true,
    },
    counterpoint = {
        id = "counterpoint",
        -- enable_web_search omitted: follows the global setting (published critiques help when on)
        text = _("Counterpoint"),
        about = _("Argues against the passage: the strongest objections, and whose they are."),
        description = _("Argues against the selected passage: the strongest objections to its claim, reasoning, and framing, and who would disagree. Fact Check verifies accuracy; Counterpoint challenges the argument."),
        context = "highlight",
        include_book_context = true,
        -- No skip_domain: domain expertise sharpens the critique
        prompt = [[Argue against this passage:

"{highlighted_text}"

Present the strongest counterpoint, in good faith and at full strength:

**The objection:** The best case against this passage's claim or reasoning — not a weakened version of it.

**The framing:** What the passage takes for granted, what it emphasizes, and what it conveniently leaves out.

**Who disagrees:** Which thinkers, schools, or traditions would push back, and what they would say.

If the passage is descriptive rather than argumentative, challenge its framing and emphasis instead. If it is genuinely hard to dispute, say so honestly and name the narrow grounds a critic might still raise.

{conciseness_nudge} {hallucination_nudge}]],
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
    },
    current_context = {
        id = "current_context",
        enable_web_search = true,  -- Force web search even if global setting is off
        text = _("Current Context"),
        about = _("Looks up on the web what has changed since this was written."),
        description = _("Searches the web for the latest developments on the topic discussed in the selected passage: what has changed since it was written."),
        settings = "web_search_submenu",
        context = "highlight",
        include_book_context = true,
        skip_domain = true,  -- Current events format is standardized
        prompt = [[What is the current state of this topic?

"{highlighted_text}"

Search for the latest information and tell me:

**Current State:** What's the situation now? What has changed or developed recently?

**Key Developments:** Major events, discoveries, or shifts since this was written.

**Outlook:** Where are things heading? What to watch for.

Focus on what's genuinely new or different from what the text describes. If the text is still fully current, say so.

{conciseness_nudge} {hallucination_nudge}]],
        api_params = {
            temperature = 0.5,
        },
        builtin = true,
    },
    wiki = {
        id = "wiki",
        -- enable_web_search = nil: follows global setting (useful for current topics)
        text = _("AI Wiki"),
        about = _("An encyclopedia article about what you selected."),
        description = _("Generates a Wikipedia-style encyclopedia entry about the selected text, using AI knowledge and optionally web search for current information."),
        context = "highlight",
        behavior_variant = "none",  -- Prompt controls tone entirely
        skip_domain = true,  -- Encyclopedic format is standardized
        include_book_context = true,
        use_surrounding_context = true,  -- For _forced_surrounding_context from X-Ray browser
        exclude_from_compact = true,  -- Not relevant in compact view action switcher
        in_dictionary_popup = 4,  -- After dictionary_deep(3), before xray_lookup(6)
        prompt = [[Write a Wikipedia-style encyclopedia entry about:

"{highlighted_text}"

{surrounding_context_section}

Use the surrounding text and the work it comes from ("{title}"{author_clause}{doi_clause}) only to disambiguate what topic is being asked about. Do not analyze or reference the source text directly.

Structure the entry as:
- **Opening paragraph:** Clear definition and significance of the topic
- **Key sections:** Cover the most important facets — history, concepts, context, impact — as appropriate for the subject
- **Notable details:** Interesting facts, connections, or developments worth knowing

Write in an encyclopedic tone: factual, neutral, well-organized. Prioritize accuracy over comprehensiveness — it's better to cover fewer points confidently than to speculate.

{spoiler_free_nudge}

{conciseness_nudge} {hallucination_nudge}]],
        api_params = {
            temperature = 0.3,  -- Low temp for factual accuracy
        },
        builtin = true,
    },
    -- Grammar (simple revival, A9 round 2 2026-08-17): the maintainer retired
    -- the constituency-parse version same day ("not good"; archived under
    -- docs/archive pending the fuller word-list redesign) and asked for a
    -- basic breakdown instead. Deliberately NO default placements — users add
    -- it via the managers.
    grammar = {
        id = "grammar",
        enable_web_search = false,
        text = _("Grammar"),
        about = _("Explains the sentence: its parts, and what is special about it."),
        description = _("Explains the grammar of the selected text in plain terms: sentence structure, word roles, and anything notable."),
        context = "highlight",
        behavior_variant = "dictionary_detailed",
        prompt = [[Break down the grammar of:

"{highlighted_text}"

If the text is not in your response language, start with a one-line translation.

Then give a brief, plain breakdown:
- Overall structure: main and subordinate clauses and how they connect. One or two lines.
- One bullet per significant word or phrase: part of speech and role in the sentence (subject, object, modifier, etc.). Group words into natural phrases; skip words with no grammatical interest.
- Note anything irregular or tricky: unusual word order, elision, agreement, idiom.

Use plain language first, adding the technical term in parentheses when it helps. For languages with their own grammatical tradition, also give the native term in its native script. Short bullets, no headers, no commentary beyond the grammar. {conciseness_nudge} {hallucination_nudge}]],
        include_book_context = false,
        reasoning_config = "off",
        skip_domain = true,
        skip_background = true,
        api_params = {
            temperature = 0.3,
        },
        builtin = true,
    },
    -- Local X-Ray lookup: search cached X-Ray data for selected text (no AI call)
    xray_lookup = {
        id = "xray_lookup",
        enable_web_search = false,
        text = _("Look up in X-Ray"),
        about = _("Finds what you selected in this book's X-Ray. No request."),
        description = _("Search this book's X-Ray for selected text. Local lookup: no AI call, works offline."),
        settings = "xray_settings_menu",
        context = "highlight",
        local_handler = "xray_lookup",
        requires_open_book = true,
        requires_xray_cache = true,
        in_highlight_menu = 9,  -- after what always shows: it is conditional
        in_dictionary_popup = 6,
        exclude_from_compact = true,
        no_duplicate = true,
        builtin = true,
    },
    -- Image generation (PR #96) as a real action (2026-08-13): membership and
    -- order via the Highlight Menu manager replaced the old hardcoded button +
    -- buried "Show Generate Image button" toggle. Local dispatch to
    -- ImageGenerator — never the chat pipeline. It always shows (B1045; the
    -- maintainer, 2026-12-24: "just let it show", "Can remove if not wanted"):
    -- a tap while nobody can draw asks who makes the images, and takes a key
    -- there (ImageGenerator.providerFirst).
    image_gen = {
        id = "image_gen",
        text = _("Generate Image"),
        about = _("Draws the selected passage."),
        description = _("Generate an image of the selected passage."),
        settings = "image_generation_submenu",
        context = "highlight",
        local_handler = "image_gen",
        local_note = _("With Write the prompt with AI on (the default) it sends two requests: a text model writes the prompt (your chat model, unless Prompt writer names another), then the image provider draws it; with it off, the passage goes straight to the image provider. The Prompt row shows what is sent. A tap opens the picture's options first (a note, X-Ray entries, the style, shape, detail, provider and model; a change there is the setting itself, as in Settings → Images)."),
        in_highlight_menu = 10,
        exclude_from_compact = true,
        no_duplicate = true,
        builtin = true,
    },
    -- The model button (#86, B345 step 4): shows your model; a tap lists your
    -- favorites and recent picks and switches the model for good (main.lua
    -- draws it, koassistant/ui/model_switch.lua). In the highlight menu by
    -- default, first among KOAssistant's buttons (maintainer 2026-09-29); not
    -- in the dictionary popup by default (maintainer: its actions are to lean
    -- on model tiers, and a long-press runs one on another model). Added from
    -- either editor, it goes first.
    model_switch = {
        id = "model_switch",
        text = _("Switch model"),
        about = _("Your model. A tap switches to a favorite or a recent one."),
        description = _("Shows your model. Tap it to switch to a favorite, a recent pick or any other model; the menu stays open. Actions with a model of their own keep it."),
        context = "highlight",
        local_handler = "model_switch",
        in_highlight_menu = 1,
        local_note = _("A button, not an action: it sends nothing. A pick changes your model for everything after, as Settings → Model & Keys → Model does. The highlight menu and the dictionary window can show it."),
        menu_button = true,
        goes_first = true,
        exclude_from_compact = true,
        no_duplicate = true,
        builtin = true,
    },
    -- The Quick Answer button (B1051; the maintainer, 2026-12-24: "should we
    -- add the option to add that toggle in the highlight menu? ... so people can
    -- toggle it there, like the model. we can have the preset toggle next to
    -- model"): the Quick Settings tile as a button of the highlight menu
    -- (main.lua draws both; what they say and do is BookSettings.quickAnswerLabel
    -- and toggleQuickAnswer). A member of the Highlight Menu list alone, not in
    -- it as shipped; none of the dictionary popup's own buttons takes Quick.
    quick_switch = {
        id = "quick_switch",
        text = _("Quick Answer"),
        about = _("Turns Quick Answer on or off: short, fast answers."),
        description = _("Shows whether Quick Answer is on. Tap it to turn it on or off; the menu stays open. While it is on, Explain, Quick Explain and the other actions that take Quick give a short, fast answer, and new chats start with it."),
        context = "highlight",
        local_handler = "quick_switch",
        local_note = _("A button, not an action: it sends nothing. It turns Quick Answer On by Default on or off, as the Quick Answer button in Quick Settings does. The highlight menu can show it."),
        menu_button = true,
        menu_only = true,
        goes_after = "model_switch",
        exclude_from_compact = true,
        no_duplicate = true,
        builtin = true,
    },
    -- The button of Select from Page Image (B085, B1037; the maintainer, 2026-12-23:
    -- "I wonder if it should be available to pick/sort in the highlight menu
    -- items? as a sort of action?"): the page with a frame around the selection
    -- (main.lua draws it, koassistant/ui/page_picker.lua). A member of the
    -- Highlight Menu list alone (`menu_only`), whose manager is its setting; not
    -- in it as shipped. The tool's other doors need no selection.
    page_select = {
        id = "page_select",
        text = _("Select from Page Image"),
        about = _("Pick a word, a passage or a figure from an image of the page, for an AI model that reads images."),
        description = _("Shows this page with a frame around your selection, to send an image of what is inside. For a scanned page, a table, a formula or a figure."),
        settings = "select_from_page_settings",
        context = "highlight",
        local_handler = "page_select",
        local_note = _("A button, not an action: nothing is sent until you pick an action for the image or send a message about it. The highlight menu can show it; the tool is also in Quick Actions, and can have a gesture of its own."),
        menu_button = true,
        menu_only = true,
        exclude_from_compact = true,
        no_duplicate = true,
        builtin = true,
    },
    -- Chat/Action and Add to Notebook (B1037): the two buttons of the highlight
    -- menu that had switches of their own until v0.27, now members of its list
    -- like the others (ActionService.adoptHighlightButtons moved the switches
    -- over once). main.lua draws both; the menu on a picture from the page has
    -- Chat/Action too, where the list has it (picture_menu.lua).
    selection_chat = {
        id = "selection_chat",
        text = _("Chat/Action"),
        about = _("Asks a question about what you selected, or runs another action on it."),
        description = _("Opens the Chat/Action window on what you selected: type a question about it, or pick any of your highlight actions."),
        context = "highlight",
        local_handler = "selection_chat",
        in_highlight_menu = 99,  -- last
        after_actions = 2,
        local_note = _("A button, not an action: nothing is sent until you send a message or run an action in the window it opens. The highlight menu shows it, and so does the menu on something you picked with Select from Page Image. A bypass can open it at once."),
        menu_button = true,
        menu_only = true,
        bypass_too = true,
        exclude_from_compact = true,
        no_duplicate = true,
        builtin = true,
    },
    add_to_notebook = {
        id = "add_to_notebook",
        text = _("Add to Notebook"),
        about = _("Puts the selected text into this book's notebook, with page and time."),
        description = _("Saves the selected text to this book's notebook, with the page and the time. The notebook is created if there is none yet."),
        settings = "notebooks",
        context = "highlight",
        local_handler = "add_to_notebook",
        after_actions = 1,
        local_note = _("A button, not an action: it sends nothing. The highlight menu can show it."),
        menu_button = true,
        menu_only = true,
        exclude_from_compact = true,
        no_duplicate = true,
        builtin = true,
    },
    -- The chat button of KOReader's lookup window (B842; the maintainer,
    -- 2026-12-05: "we have no way to chat about the whole entry as it shows"):
    -- the input window on the entry the window shows (a dictionary entry, a
    -- commentary, a Wikipedia article), for a typed question or an action
    -- about all of it (main.lua draws it, AskGPT:chatAboutLookup). A member of
    -- the Dictionary Popup list alone (`popup_only`): placed, moved and
    -- removed in that list's manager, which is its setting; there by default,
    -- after the actions.
    lookup_chat = {
        id = "lookup_chat",
        text = _("Chat"),
        about = _("Asks a question about the entry this window shows."),
        description = _("Opens the Chat/Action window on the entry this window shows (a dictionary entry, a commentary, a Wikipedia article): type a question about it or pick an action."),
        context = "highlight",
        local_handler = "lookup_chat",
        in_dictionary_popup = 7,
        local_note = _("A button, not an action: nothing is sent until you send a message or run an action in the window it opens. The chat is about the whole entry as shown; to ask about a few words of it, select them in the window. KOReader's dictionary and Wikipedia window show it."),
        menu_button = true,
        popup_only = true,
        keeps_koa_mark = true,
        exclude_from_compact = true,
        no_duplicate = true,
        builtin = true,
    },
}

-- ============================================================
-- X-Ray Prompt Template (Two-Track: Incremental + Complete)
-- ============================================================
-- One template with __MARKER__ placeholders, two sets of replacements:
--   Incremental (partial): Spoiler-free, current_state/current_position
--   Complete (holistic):   Entire document, conclusion
-- Resolved at file load time into prompt and complete_prompt fields.

local function build_xray_prompt(template, replacements)
    local result = template
    for key, value in pairs(replacements) do
        result = result:gsub(key, function() return value end)
    end
    return result
end

-- ============================================================
-- X-Ray category groups (presets session, v0.21)
-- ============================================================
-- Type-agnostic groups over the fiction/nonfiction schemas: the category pick
-- happens BEFORE the model decides fiction vs nonfiction, so the picker speaks
-- in groups and each type maps them to its own JSON keys. The schema and
-- guidance blocks below are per-group FRAGMENTS; the full assembly (every
-- group, canonical order) is byte-identical to the pre-split prompt, so the
-- default path is unchanged. Academic (DOI) and section prompts always use the
-- full set in v0.21. Selection storage: csv of group ids in canonical order
-- ("people,events"); nil = full.
local XRAY_CATEGORY_ORDER = { "people", "places", "ideas", "terms", "events" }
local XRAY_CATEGORY_KEYS = {
    -- ids → JSON keys per type (ideas spans two nonfiction categories)
    fiction = {
        people = { "characters" }, places = { "locations" },
        ideas = { "themes" }, terms = { "lexicon" }, events = { "timeline" },
    },
    nonfiction = {
        people = { "key_figures" }, places = { "locations" },
        ideas = { "core_concepts", "arguments" }, terms = { "terminology" },
        events = { "argument_development" },
    },
}

local FICTION_SCHEMA_FRAGMENTS = {
    people = [==["characters": [
    {
      "name": "Full Name",
      "aliases": ["Nickname", "Title", "Shortened Name"],
      "role": "Protagonist / Supporting / Antagonist",
      "description": "Who they are, their journey, pivotal moments, and key developments.",
      "connections": ["Other Character (relationship)"]
    }
  ]]==],
    places = [==["locations": [
    {
      "name": "Place Name",
      "description": "What it is, its atmosphere, and what the reader encounters there.",
      "significance": "Key events here and why this place matters to the narrative.",
      "references": ["Character or item name"]
    }
  ]]==],
    ideas = [==["themes": [
    {
      "name": "Theme Name",
      "description": "How this theme manifests through characters, conflicts, and events.",
      "references": ["Character or item name"]
    }
  ]]==],
    terms = [==["lexicon": [
    {
      "term": "Term",
      "definition": "Meaning and relevance to the story."
    }
  ]]==],
    events = [==["timeline": [
    {
      "event": "What happened",
      "chapter": "Chapter/Section reference",
      "significance": "Why it mattered and what it changed",
      "characters": ["Names involved"]
    }
  ]]==],
}

local FICTION_GUIDANCE_FRAGMENTS = {
    people = "- **Characters**: The heart of the X-Ray. Include named characters, groups, and entities the reader encounters, not just protagonists. For major characters (protagonist, antagonist, key supporting), write 2-3 sentences covering personality, their arc through the story, pivotal moments or turning points, and their current situation. For minor characters, 1-2 sentences suffice. Always include aliases and connections with relationship type.",
    places = "- **Locations**: For significant locations, convey atmosphere and what unfolds there. Minor locations need only a brief note. Include references to characters or items associated with each location.",
    ideas = "- **Themes**: Include themes, motifs, and recurring ideas, not just the central ones. For major themes, trace how they develop through specific characters, conflicts, and events. For minor motifs or recurring ideas, a brief note suffices. Include references to characters or items that embody each theme.",
    terms = "- **Lexicon**: In-world terms, cultural references, or specialized vocabulary. Keep definitions concise — this is reference material.",
    events = "- **Timeline**: Chronological — include significant events, not just major plot points. Cover character moments, revelations, turning points, and developments across each chapter. Each event should have a chapter reference and involved characters.",
}

local NONFICTION_SCHEMA_FRAGMENTS = {
    people = [==["key_figures": [
    {
      "name": "Person Name",
      "aliases": ["Alternate Name", "Shortened Name"],
      "role": "Two to six words: what they are for good (an office, a trade, a family tie, their part in the subject), never a stand of the moment.",
      "description": "Who they are, their key contributions or ideas, how the author engages with them, and their importance to the argument.",
      "connections": ["Related Person (relationship)"]
    }
  ]]==],
    places = [==["locations": [
    {
      "name": "Place Name",
      "description": "What it is, its historical or conceptual significance in the text.",
      "significance": "Key events, arguments, or developments associated with this place.",
      "references": ["Key figure or concept name"]
    }
  ]]==],
    ideas = [==["core_concepts": [
    {
      "name": "Concept",
      "description": "What it means and how the author introduces it.",
      "significance": "How the author develops it through evidence, examples, or argument, and why it matters to the thesis.",
      "references": ["Key figure or concept name"]
    }
  ],
  "arguments": [
    {
      "name": "Claim",
      "description": "The argument being made and its stakes.",
      "evidence": "Key evidence, reasoning, and any counter-arguments addressed.",
      "references": ["Key figure or concept name"]
    }
  ]]==],
    terms = [==["terminology": [
    {
      "term": "Term",
      "definition": "Definition and how it's used in context."
    }
  ]]==],
    events = [==["argument_development": [
    {
      "event": "What happened, or the point the author makes",
      "chapter": "Chapter/Section",
      "significance": "Why it matters: what it changes or leads to, or what it adds to the author's case",
      "references": ["Key figure or concept name"]
    }
  ]]==],
}

local NONFICTION_GUIDANCE_FRAGMENTS = {
    people = "- **Key Figures**: Include people, groups, institutions, and historical actors discussed or referenced, not just central figures. For central figures (the author's main interlocutors, key researchers, historical actors), write 2-3 sentences covering who they are, what ideas or work they contribute, how the author engages with them (agrees, critiques, builds on), and their significance to the argument. For briefly mentioned figures, 1-2 sentences. Always include aliases (alternate names, shortened forms, titles the text uses to refer to them) and connections where figures relate to each other.",
    places = "- **Locations**: Cities, regions, institutions, and historically significant places discussed in the text. For each, note what it is, its significance to the subject matter, and what events or arguments are connected to it. Include references to key figures or concepts associated with each place.",
    ideas = "- **Core Concepts**: Include concepts, theories, frameworks, and ideas the author introduces, develops, or critiques. For central concepts, explain what they mean and how the author develops them through evidence, examples, or reasoning. For peripheral concepts, a brief definition suffices. Include references to key figures or other items that develop each concept.\n- **Arguments**: Include claims, propositions, and arguments the author advances or engages with, not just the central thesis. For major arguments, capture the claim, evidence or reasoning, and counter-arguments addressed. For minor or supporting arguments, a brief statement suffices. Include references to key figures or concepts involved.",
    terms = "- **Terminology**: Specialized vocabulary, jargon, or terms the author defines. Keep concise — this is reference material.",
    events = "- **Key Developments**: In order, chapter by chapter. Where the work tells what happened (a life, a history), the events: decisions, meetings, turning points, and what each led to. Where it argues or explains, the steps of its case: claims, evidence, case studies, and how each carries the discussion on. Include references to key figures or concepts involved.",
}

-- DEPTH AXIS (docs/xray_depth_axis_plan.md, 2026-08-25). Orthogonal to the
-- category axis: categories say WHAT the X-Ray covers, depth says HOW MUCH per
-- entry. "standard" IS the tables above, byte for byte (nil depth = standard).
-- Depth never states totals — a book's cast size is the book's; every rung
-- fixes only (a) the sentence budget per entry tier, (b) the inclusion RULE
-- (what earns an entry), (c) timeline granularity as a rule, (d) how
-- connections are written. All four scale with the text's own density.
local XRAY_DEPTH_ORDER = { "light", "standard", "deep" }

local FICTION_GUIDANCE_BY_DEPTH = {
    light = {
        people = "- **Characters**: Include the characters the reader needs to place: anyone who returns later or whose actions shape what happens. Leave out figures who appear once and carry nothing forward. How many that is follows the text, whether five or fifty; the rule decides, not a count. One sentence per entry stating who they are and where they stand now; the central few may take two. Always include aliases; connections only where a relationship is needed to follow the story.",
        places = "- **Locations**: Only settings where something that matters happens. One sentence each.",
        ideas = "- **Themes**: Only the ideas the story keeps returning to. One sentence each on how the text carries them.",
        terms = "- **Lexicon**: Only terms the reader cannot follow the text without. One-line definitions.",
        events = "- **Timeline**: Only turning points: developments that change the situation for what follows. One line each, in order, with the characters involved.",
    },
    deep = {
        people = "- **Characters**: Include everyone the reader encounters, including figures who appear only once when they place a scene or a relationship. For major characters write 3-5 sentences: personality, their arc so far, the moments that changed them, what they want now, and what the text implies but does not state. For minor characters, 1-2 sentences including why they matter. Always include aliases, and connections with the relationship and what it does to the story.",
        places = "- **Locations**: Every setting the reader encounters. For significant ones, 2-3 sentences on atmosphere, what unfolds there, and what the place means to the characters; minor ones get a sentence. Include references to characters or items associated with each location.",
        ideas = "- **Themes**: Themes, motifs, images, and recurring ideas, central and peripheral. For major themes, 2-3 sentences tracing them through specific characters, conflicts, and events, and how they have shifted so far; minor motifs get a sentence. Include references to characters or items that embody each theme.",
        terms = "- **Lexicon**: Every in-world term, cultural reference, or specialized usage a reader might pause on, with a definition and a note on how the text uses it.",
        events = "- **Timeline**: Every development that moves the situation: plot events, revelations, decisions, and character moments that change how someone stands. In order, each with its significance and the characters involved. The timeline's length follows the text's developments; it is not limited by the entry budgets above.",
    },
}

local NONFICTION_GUIDANCE_BY_DEPTH = {
    light = {
        people = "- **Key Figures**: Include the figures the reader needs to place: anyone the author returns to or whose work shapes the argument. Leave out names cited once in passing. How many that is follows the text, whether five or fifty; the rule decides, not a count. One sentence per entry: who they are and how the author uses them; the central few may take two. Always include aliases; connections only where a relationship is needed to follow the argument.",
        places = "- **Locations**: Only places whose role in the subject matters. One sentence each.",
        ideas = "- **Core Concepts**: Only the concepts the argument depends on. One sentence each on what they mean here.\n- **Arguments**: Only the claims the work stands on. One sentence each stating the claim and its main support.",
        terms = "- **Terminology**: Only terms the reader cannot follow the text without. One-line definitions.",
        events = "- **Argument Development**: Only turning points in the argument: developments that change what follows. One line each, in order, with the figures or concepts involved.",
    },
    deep = {
        people = "- **Key Figures**: Include everyone discussed or cited, including one-off references when they place a claim or a school of thought. For central figures write 3-5 sentences: who they are, what they contribute, how the author engages with them, where they sit relative to other figures, and what the author leaves implicit. For briefly mentioned figures, 1-2 sentences including why they are cited. Always include aliases (alternate names, shortened forms, titles the text uses), and connections with the relationship and what it does to the argument.",
        places = "- **Locations**: Every place discussed. Significant ones get 2-3 sentences on what they are, their significance to the subject, and the developments tied to them; minor ones a sentence. Include references to key figures or concepts associated with each place.",
        ideas = "- **Core Concepts**: Every concept, theory, framework, or distinction the author uses, central and peripheral. For central concepts, 2-3 sentences on what they mean, how the author develops them through evidence and reasoning, and how they relate to the other concepts; peripheral ones a sentence. Include references to key figures or other items that develop each concept.\n- **Arguments**: Every claim the author advances, engages with, or rejects. For major arguments, 2-3 sentences on the claim, the evidence, counter-arguments addressed, and what rests on it; supporting arguments a sentence. Include references to key figures or concepts involved.",
        terms = "- **Terminology**: Every specialized term, with a definition and how the author uses it, including where the usage departs from the ordinary meaning.",
        events = "- **Argument Development**: Every step in the argument: developments, case studies, objections raised and answered, shifts in framing. In order, each with how it advances or complicates the discussion and the figures or concepts involved. Its length follows the text's developments; it is not limited by the entry budgets above.",
    },
}

-- Connection FORM by depth (the standard rule is built inline below; see its
-- comment for why it states form only and never counts).
local CONN_RULE_BY_DEPTH = {
    light = "- **Connections and references**: give a connection only where the relationship is needed to follow the work. Every one carries its relationship in parentheses — `Name (short phrase, under 12 words)` — and a bare name with no parenthesis is not a connection, so leave it out. The name before the parenthesis must match another entry in this X-Ray exactly.",
    deep = "- **Connections and references**: a connection is a relationship that helps the reader follow the work, not a record that two entries appeared together. Every one carries its relationship and what it does to the work in parentheses — `Name (relationship; what it changes)`, under 20 words — and a bare name with no parenthesis is not a connection, so leave it out. The name before the parenthesis must match another entry in this X-Ray exactly, including any parenthetical the entry's own name carries. This governs the FORM of connection lists only: it is never a reason to leave an entry out of the X-Ray or to shorten a description.",
}

-- The "Output size" bullet by depth; standard = the pre-depth text verbatim.
local OUTPUT_SIZE_BY_DEPTH = {
    fiction = {
        light = "- **Output size**: This is a quick reference. Prefer fewer, sharper entries: hold every entry to its sentence budget and stop at what the reader needs to follow the text.",
        standard = "- **Output size**: This is a reference companion, not a retelling. Prioritize depth over breadth. Give detailed entries for significant items and brief entries for minor ones. Include all items the reader encounters, but keep minor entries concise to stay within output limits.",
        deep = "- **Output size**: This is a thorough reference companion, not a retelling. Give detailed entries for significant items and real entries for minor ones; completeness over brevity, within the output limits.",
    },
    nonfiction = {
        light = "- **Output size**: This is a quick reference. Prefer fewer, sharper entries: hold every entry to its sentence budget and stop at what the reader needs to follow the argument.",
        standard = "- **Output size**: This is a reference companion, not a retelling. Prioritize depth over breadth. Give detailed entries for significant items and brief entries for minor ones. Include all items discussed in the text, but keep minor entries concise to stay within output limits.",
        deep = "- **Output size**: This is a thorough reference companion, not a retelling. Give detailed entries for significant items and real entries for minor ones; completeness over brevity, within the output limits.",
    },
}

--- Normalize a stored depth value: "light" | "deep" | nil (= standard).
local function normalizeXrayDepth(value)
    if value == "light" or value == "deep" then return value end
    return nil
end

--- Normalize a category selection to its canonical csv form.
--- nil when the value is absent, malformed, empty, or names every group
--- (full needs no marker — nil IS full everywhere in this feature).
--- @param value any Stored selection (csv string of group ids)
--- @return string|nil canonical csv ("people,events") or nil = full
local function normalizeXrayCategories(value)
    if type(value) ~= "string" or value == "" then return nil end
    local set = {}
    for id in value:gmatch("[^,%s]+") do set[id] = true end
    local out, n = {}, 0
    for _idx, id in ipairs(XRAY_CATEGORY_ORDER) do
        if set[id] then
            out[#out + 1] = id
            n = n + 1
        end
    end
    if n == 0 or n == #XRAY_CATEGORY_ORDER then return nil end
    return table.concat(out, ",")
end

--- Normalize a stored status-block switch (B271): "off" | nil (= on, the
--- shipped prompt). The status block ("Where things stand": current_state /
--- current_position, or conclusion for a whole-document build) is NOT a
--- category group: it is one object, replaced whole by every update, and it
--- has its own key and stamp so every stored category value keeps its meaning.
local function normalizeXrayStatus(value)
    if value == "off" or value == false then return "off" end
    return nil
end

-- The template lines the status block occupies, each with the newline before
-- it, so a status-less prompt carries no blank schema line and no orphan
-- bullet. Fiction and non-fiction (the academic template is never narrowed).
local XRAY_STATUS_LINES = {
    "\n  __FICTION_STATUS__", "\n- __FICTION_STATUS_GUIDANCE__",
    "\n  __NONFICTION_STATUS__", "\n- __NONFICTION_STATUS_GUIDANCE__",
}

--- Assemble the four schema/guidance replacement strings for a selection.
--- @param selection string|nil canonical csv (nil = full)
--- @param depth string|nil "light" | "deep" (nil = standard)
--- @param status string|nil "off" = no status block follows the categories,
---   so the last one takes no trailing comma (nil = on, the shipped wording)
local function assembleXraySchemaParts(selection, depth, status)
    depth = normalizeXrayDepth(depth)
    local fguide = depth and FICTION_GUIDANCE_BY_DEPTH[depth] or FICTION_GUIDANCE_FRAGMENTS
    local nguide = depth and NONFICTION_GUIDANCE_BY_DEPTH[depth] or NONFICTION_GUIDANCE_FRAGMENTS
    local set
    if selection then
        set = {}
        for id in selection:gmatch("[^,]+") do set[id] = true end
    end
    local fs, fg, ns, ng = {}, {}, {}, {}
    for _idx, id in ipairs(XRAY_CATEGORY_ORDER) do
        if not set or set[id] then
            fs[#fs + 1] = FICTION_SCHEMA_FRAGMENTS[id]
            fg[#fg + 1] = fguide[id]
            ns[#ns + 1] = NONFICTION_SCHEMA_FRAGMENTS[id]
            ng[#ng + 1] = nguide[id]
        end
    end
    -- Its OWN bullet, after the category guidance. Appending it to the people
    -- fragment instead (first attempt, 2026-08-18) put a selectivity rule
    -- inside the Characters bullet and the model applied it to CHARACTERS:
    -- the next build came back with 36 of the previous 79 cast entries and 10
    -- of 35 themes. A rule about connection LISTS has to sit outside the
    -- category it would otherwise be read as narrowing.
    --
    -- The rule states FORM only. An earlier version also asked for "at most 8
    -- connections for a major entry and 3 for a minor one", and at matched 80.8%
    -- coverage that build carried 56 cast entries against the previous 79 and 10
    -- themes against 29, with the bullet correctly placed. Every response in
    -- that build ended on end_turn, nowhere near the 65536-token ceiling, so
    -- nothing was truncated: the model was choosing to write less, and a number
    -- attached to one list reads as a parsimony signal over the whole answer.
    -- How many connections a reader can stand to see is a RENDERING question,
    -- and the entity page already answers it deterministically (nine rows, the
    -- rest behind "All connections"). Never spend model behaviour on what code
    -- decides exactly.
    local conn_rule = "- **Connections and references**: a connection is a relationship that helps the reader follow the work, not a record that two entries appeared together. Every one carries its relationship in parentheses — `Name (short phrase, under 12 words)` — and a bare name with no parenthesis is not a connection, so leave it out. The name before the parenthesis must match another entry in this X-Ray exactly, including any parenthetical the entry's own name carries. This governs the FORM of connection lists only: it is never a reason to leave an entry out of the X-Ray, to shorten a description, or to write less than the category guidance above asks for."
    if depth then conn_rule = CONN_RULE_BY_DEPTH[depth] end
    fg[#fg + 1] = conn_rule
    ng[#ng + 1] = conn_rule
    local size_key = depth or "standard"
    local after_schema = normalizeXrayStatus(status) and "" or ","
    return {
        __FICTION_SCHEMA__ = table.concat(fs, ",\n  ") .. after_schema,
        __FICTION_GUIDANCE__ = table.concat(fg, "\n"),
        __NONFICTION_SCHEMA__ = table.concat(ns, ",\n  ") .. after_schema,
        __NONFICTION_GUIDANCE__ = table.concat(ng, "\n"),
        __FICTION_OUTPUT_SIZE__ = OUTPUT_SIZE_BY_DEPTH.fiction[size_key],
        __NONFICTION_OUTPUT_SIZE__ = OUTPUT_SIZE_BY_DEPTH.nonfiction[size_key],
    }
end

--- build_xray_prompt with the schema parts for a category selection folded in.
--- @param template string
--- @param replacements table Scope replacement set (partial/complete/section)
--- @param selection string|nil canonical csv (nil = full)
--- @param depth string|nil "light" | "deep" (nil = standard)
--- @param status string|nil "off" = no status block (B271; nil = on)
local function assemble_xray_prompt(template, replacements, selection, depth, status)
    local merged = assembleXraySchemaParts(selection, depth, status)
    for k, v in pairs(replacements) do merged[k] = v end
    if normalizeXrayStatus(status) then
        for _idx, line in ipairs(XRAY_STATUS_LINES) do
            local s, e = template:find(line, 1, true)
            if s then template = template:sub(1, s - 1) .. template:sub(e + 1) end
        end
    end
    return build_xray_prompt(template, merged)
end

-- The create prompt's type decision (B337a), its own string so a type the
-- reader set replaces exactly this (applyXrayType, B337c). No create prompt
-- asks the model to name front matter (B378): light models answered it for
-- the work itself. A checkpoint step the model builds nothing from is skipped
-- instead (B353, main.lua's ladder step).
local XRAY_TYPE_DECISION = "First, decide whether the WORK is FICTION or NON-FICTION. If you know this title and author, that decides it: a novel is fiction even when this edition opens with a biographical or critical introduction. Otherwise judge from the main text, never from front matter by someone other than the author (an editor's or translator's introduction or note, a foreword, a chronology, an author biography). Then output ONLY a valid JSON object (no markdown, no code fences, no explanation) using the appropriate schema below."

-- How every create prompt ends: the answer to a text nobody can read. Its second sentence was
-- measured (docs/xray_pdf_plan.md, 3e): without it a small model writes a famous work's X-Ray from
-- memory over a page of nonsense (24 of 60 answers; with it none), and readable texts give the
-- same X-Ray either way.
local XRAY_UNREADABLE = [[If no text is provided, or the text is unreadable or too fragmentary to analyze, respond with ONLY the JSON below. This holds even when you know this work well: when you cannot read the text, do NOT write the X-Ray from memory.
{"error": "The extracted text is empty or unusable, so no X-Ray can be built from it."}]]
-- What that answer is known by (XrayRows.refusedWords puts our own words in its place)
Actions.XRAY_REFUSAL = "The extracted text is empty or unusable"

local XRAY_PROMPT_TEMPLATE = [[Create a structured reader's companion for "{title}"{author_clause}.{doi_clause}

__SCOPE_LINE__

__TEXT_SECTION__

]] .. XRAY_TYPE_DECISION .. [[ __SCOPE_INSTRUCTION__. Order characters by narrative importance.

---

FOR FICTION, use this JSON schema:
{
  "type": "fiction",
  __FICTION_SCHEMA__
  __FICTION_STATUS__
}

Guidance for fiction:
__FICTION_GUIDANCE__
- __FICTION_STATUS_GUIDANCE__
__FICTION_OUTPUT_SIZE__

---

FOR NON-FICTION, use this JSON schema:
{
  "type": "nonfiction",
  __NONFICTION_SCHEMA__
  __NONFICTION_STATUS__
}

Guidance for non-fiction:
__NONFICTION_GUIDANCE__
- __NONFICTION_STATUS_GUIDANCE__
__NONFICTION_OUTPUT_SIZE__

__CLOSING__

Base the X-Ray on the provided text. You do not need to recognize this work — analyze the text on its own terms whether or not you know it (what you know of it may settle fiction or non-fiction, nothing else). Do NOT add characters, events, or details that are not in the provided text or clearly implied by it.
]] .. XRAY_UNREADABLE

local XRAY_PARTIAL_REPLACEMENTS = {
    __SCOPE_LINE__ = [[I'm at {reading_progress}.]],
    __TEXT_SECTION__ = "{book_text_section}",
    __SCOPE_INSTRUCTION__ = "Cover ONLY what's happened up to my current position",
    __FICTION_STATUS__ = [["current_state": {
    "summary": "Where the story stands now — the immediate situation, emotional tone, and narrative momentum.",
    "conflicts": ["Active conflict, tension, or unresolved mystery"],
    "questions": ["Unanswered question the reader is likely thinking about"]
  }]],
    __FICTION_STATUS_GUIDANCE__ = "**Current State**: A paragraph-length summary capturing where things stand, plus active conflicts and open questions.",
    __NONFICTION_STATUS__ = [["current_position": {
    "summary": "Where the argument stands now — what has been established, the current focus, and the intellectual trajectory.",
    "questions_addressed": ["Question or problem being addressed"],
    "building_toward": ["What the author appears to be building toward"]
  }]],
    __NONFICTION_STATUS_GUIDANCE__ = "**Current Position**: A paragraph-length summary of what's been established so far, the current line of inquiry, and where the author seems to be heading.",
    __CLOSING__ = [[CRITICAL: Do not reveal ANYTHING beyond {reading_progress}. This must be completely spoiler-free. Output ONLY valid JSON — no other text. JSON keys must remain in English. Character names, location names, terms, and aliases must be in the same language and script as the source text. Aliases are other names for the same entry (a nickname, title, short form or spelling), never pronouns. All other string values (descriptions, summaries, significance, definitions, connections, etc.) must be written in {response_language}, regardless of the language of the source text.]],
}

local XRAY_COMPLETE_REPLACEMENTS = {
    __SCOPE_LINE__ = "Analyzing the complete document.",
    __TEXT_SECTION__ = "{full_document_section}",
    __SCOPE_INSTRUCTION__ = "Cover the ENTIRE document comprehensively, including all events, resolutions, and conclusions",
    __FICTION_STATUS__ = [["conclusion": {
    "summary": "How the story concludes — the resolution, final state of affairs, and lasting impact.",
    "resolutions": ["How major conflict or tension was resolved"],
    "themes_resolved": ["How key theme played out across the entire work"]
  }]],
    __FICTION_STATUS_GUIDANCE__ = "**Conclusion**: A paragraph-length summary of how the story resolves, plus key resolutions and how themes played out across the work.",
    __NONFICTION_STATUS__ = [["conclusion": {
    "summary": "The document's overall conclusions, key findings, and lasting significance.",
    "key_findings": ["Major conclusion or finding"],
    "implications": ["Practical implication, recommendation, or open question"]
  }]],
    __NONFICTION_STATUS_GUIDANCE__ = "**Conclusion**: A paragraph-length summary of the document's overall conclusions and key findings, plus practical implications.",
    __CLOSING__ = [[Output ONLY valid JSON — no other text. Cover the work comprehensively, including all events, resolutions, and conclusions. JSON keys must remain in English. Character names, location names, terms, and aliases must be in the same language and script as the source text. Aliases are other names for the same entry (a nickname, title, short form or spelling), never pronouns. All other string values (descriptions, summaries, significance, definitions, connections, etc.) must be written in {response_language}, regardless of the language of the source text.]],
}

-- Section X-Ray: uses complete-style analysis but scoped to a specific section
local XRAY_SECTION_REPLACEMENTS = {
    __SCOPE_LINE__ = 'Analyzing a specific section of the document.',
    __TEXT_SECTION__ = "{full_document_section}",
    __SCOPE_INSTRUCTION__ = "Cover this section comprehensively. Focus on what appears within the provided text",
    __FICTION_STATUS__ = XRAY_COMPLETE_REPLACEMENTS.__FICTION_STATUS__,
    __FICTION_STATUS_GUIDANCE__ = XRAY_COMPLETE_REPLACEMENTS.__FICTION_STATUS_GUIDANCE__,
    __NONFICTION_STATUS__ = XRAY_COMPLETE_REPLACEMENTS.__NONFICTION_STATUS__,
    __NONFICTION_STATUS_GUIDANCE__ = XRAY_COMPLETE_REPLACEMENTS.__NONFICTION_STATUS_GUIDANCE__,
    __CLOSING__ = [[Output ONLY valid JSON — no other text. Cover the section comprehensively. JSON keys must remain in English. Character names, location names, terms, and aliases must be in the same language and script as the source text. Aliases are other names for the same entry (a nickname, title, short form or spelling), never pronouns. All other string values (descriptions, summaries, significance, definitions, connections, etc.) must be written in {response_language}, regardless of the language of the source text.]],
}

-- ============================================================
-- Academic X-Ray Prompt Template (DOI-triggered)
-- ============================================================
-- Parallel template for academic papers (triggered when DOI is detected).
-- Uses research-appropriate categories instead of fiction/nonfiction schemas.
-- Independent replacement tables — no inheritance from standard tables.

local ACADEMIC_XRAY_PROMPT_TEMPLATE = [[Create a structured research companion for "{title}"{author_clause}.{doi_clause}

__SCOPE_LINE__

__TEXT_SECTION__

This is an ACADEMIC paper. Output ONLY a valid JSON object (no markdown, no code fences, no explanation) using the schema below. __SCOPE_INSTRUCTION__. Adapt categorization to the paper's discipline.

---

{
  "type": "academic",
  "key_concepts": [
    {
      "name": "Concept/Theory/Framework",
      "description": "What it means and how the paper uses it.",
      "significance": "How central it is to the paper's argument or contribution.",
      "references": ["Related concept or method"]
    }
  ],
  "foundations": [
    {
      "name": "Paradigm/Tradition/Field",
      "description": "What this intellectual tradition or body of work entails.",
      "significance": "How the paper situates itself within or draws from this tradition.",
      "references": ["Related concept or work"]
    }
  ],
  "methodology": [
    {
      "name": "Method/Approach/Tool",
      "description": "What it is and how it's applied in this paper.",
      "details": "Key parameters, dataset, design decisions, or analytical choices.",
      "references": ["Related concept or dataset"]
    }
  ],
  "findings": [
    {
      "name": "Finding/Result/Claim",
      "description": "What was found, argued, or demonstrated.",
      "evidence": "Key data, statistical results, or reasoning supporting this finding.",
      "significance": "Why it matters — contribution to the field, practical implications, or theoretical import.",
      "references": ["Related concept or method"]
    }
  ],
  "referenced_works": [
    {
      "name": "Author(s) (Year)",
      "aliases": ["Short citation", "Alternate form"],
      "description": "What this work contributes and how the current paper engages with it (builds on, challenges, extends).",
      "connections": ["Related work (relationship)"]
    }
  ],
  "technical_terms": [
    {
      "term": "Term",
      "definition": "Precise definition as used in this paper, including any discipline-specific meaning."
    }
  ],
  "figures_data": [
    {
      "name": "Figure/Table/Dataset Name",
      "description": "What it shows, measures, or represents.",
      "significance": "Key takeaway or insight from this figure/table/dataset."
    }
  ],
  __STATUS__
}

Guidance for academic papers:
- **Key Concepts**: Central ideas, theoretical frameworks, and models the paper introduces, uses, or critiques. For the paper's own novel contributions, explain what's new. For established frameworks, explain how the paper applies or extends them. Include references to related concepts or methods.
- **Foundations**: Intellectual traditions, research paradigms, and bodies of work this paper belongs to or builds on. What a reader needs to know to situate this research — the "world" it operates in. A neuroscience paper might list "connectionism" or "diffusion MRI methodology"; a linguistics paper might list "ecological psychology" or "usage-based theory." Include references to related concepts or works.
- **Methodology**: Research methods, experimental design, analytical approaches, and tools. Include enough detail for a reader to understand what was done and why — key parameters, datasets, participant info, statistical methods. Include references to concepts or data the methodology relies on.
- **Findings**: Results, conclusions, and key claims — not just "we found X" but what the evidence shows and why it matters. For major findings, include statistical details or key data points. Include references to methods and concepts that produce or support each finding.
- **Referenced Works**: Important cited papers, books, and foundational texts. Focus on works the paper actively engages with (not just parenthetical citations). Explain how each cited work relates to the current paper — does it provide background, methodology, competing claims, supporting evidence?
- **Connections and references**: a connection is a relationship that helps the reader follow the argument, not a record that two entries appeared together. Every one carries its relationship in parentheses — `Name (short phrase, under 12 words)` — and a bare name with no parenthesis is not a connection, so leave it out. The name before the parenthesis must match another entry in this X-Ray exactly, including any parenthetical the entry's own name carries. Aim for at most 8 on a central entry and 3 on a peripheral one; if there are more candidates, keep the ones a reader would need.
- **Technical Terms**: Domain-specific vocabulary, abbreviations, and concepts a non-specialist reader would need defined. Keep definitions precise and context-specific.
- **Figures & Data**: Key figures, tables, and datasets described in the paper. For each, capture what it shows and its key takeaway. Readers use this to quickly recall what each figure demonstrates. Omit this category entirely if the paper has no significant figures or data.
- __STATUS_GUIDANCE__
- **Discipline adaptation**: Adapt your categorization to the discipline — a neuroscience paper emphasizes methods and data differently than a philosophy paper or a linguistics study. Include what's natural for the field.
- **Output size**: This is a research companion, not a paper summary. Prioritize depth for central items and brevity for peripheral ones. Include all significant items from the text but keep minor entries concise.

__CLOSING__

If web search is available, consider searching for the DOI or key referenced works to enrich your analysis with citation context and connections to the broader field.

If you cannot identify this as an academic paper or lack sufficient detail, respond with ONLY this JSON:
{"error": "I cannot identify this as an academic paper. Please provide more context."}
Do NOT attempt to construct an X-Ray with fabricated or uncertain details.
]] .. XRAY_UNREADABLE

local ACADEMIC_PARTIAL_REPLACEMENTS = {
    __SCOPE_LINE__ = [[I'm at {reading_progress}.]],
    __TEXT_SECTION__ = "{book_text_section}",
    __SCOPE_INSTRUCTION__ = "Cover ONLY content up to my current position in the paper",
    __STATUS__ = [["current_position": {
    "summary": "What has been established so far — the research context, methods described, and any results presented up to this point.",
    "questions_addressed": ["Research question or sub-question addressed so far"],
    "building_toward": ["What the paper appears to be building toward based on what's been read"]
  }]],
    __STATUS_GUIDANCE__ = "**Current Position**: A paragraph-length summary of what's been established so far, the current section's focus, and what the paper seems to be building toward.",
    __CLOSING__ = [[CRITICAL: Do not reveal ANYTHING beyond {reading_progress}. Cover only what has been presented so far. Output ONLY valid JSON — no other text. JSON keys must remain in English. Technical terms, concept names, and figure references must match the paper's language. All other string values (descriptions, summaries, significance, definitions, etc.) must be written in {response_language}, regardless of the language of the source text.]],
}

local ACADEMIC_COMPLETE_REPLACEMENTS = {
    __SCOPE_LINE__ = "Analyzing the complete paper.",
    __TEXT_SECTION__ = "{full_document_section}",
    __SCOPE_INSTRUCTION__ = "Cover the ENTIRE paper comprehensively, including all methods, results, and conclusions",
    __STATUS__ = [["conclusion": {
    "summary": "The paper's overall conclusions, key contributions to the field, and lasting significance.",
    "key_findings": ["Major conclusion or finding"],
    "implications": ["Practical implication, future direction, or open question"]
  }]],
    __STATUS_GUIDANCE__ = "**Conclusion**: A paragraph-length summary of the paper's overall conclusions, key contributions, and implications for the field.",
    __CLOSING__ = [[Output ONLY valid JSON — no other text. Cover the paper comprehensively, including all methods, results, and conclusions. JSON keys must remain in English. Technical terms, concept names, and figure references must match the paper's language. All other string values (descriptions, summaries, significance, definitions, etc.) must be written in {response_language}, regardless of the language of the source text.]],
}

local ACADEMIC_SECTION_REPLACEMENTS = {
    __SCOPE_LINE__ = 'Analyzing a specific section of the paper.',
    __TEXT_SECTION__ = "{full_document_section}",
    __SCOPE_INSTRUCTION__ = "Cover this section comprehensively. Focus on what appears within the provided text",
    __STATUS__ = ACADEMIC_COMPLETE_REPLACEMENTS.__STATUS__,
    __STATUS_GUIDANCE__ = ACADEMIC_COMPLETE_REPLACEMENTS.__STATUS_GUIDANCE__,
    __CLOSING__ = [[Output ONLY valid JSON — no other text. Cover the section comprehensively. JSON keys must remain in English. Technical terms, concept names, and figure references must match the paper's language. All other string values (descriptions, summaries, significance, definitions, etc.) must be written in {response_language}, regardless of the language of the source text.]],
}

--- Build a Section X-Ray prompt for a specific scope.
--- @param scope_label string The section label (e.g., "Part 1")
--- @param page_summary string Human-readable page range (e.g., "Ch 1–5, pp 1–120")
--- @param academic boolean|nil If true, use academic template
--- @param selection string|nil canonical category csv (nil = full)
--- @param depth string|nil "light" | "deep" (nil = standard)
--- @param status string|nil "off" = no conclusion block (B271; nil = on).
---   Ignored by the academic template, like the categories and the depth.
--- @return string prompt The fully resolved prompt
function Actions.buildSectionXrayPrompt(scope_label, page_summary, academic, selection, depth, status)
    local template = academic and ACADEMIC_XRAY_PROMPT_TEMPLATE or XRAY_PROMPT_TEMPLATE
    local base_replacements = academic and ACADEMIC_SECTION_REPLACEMENTS or XRAY_SECTION_REPLACEMENTS
    local replacements = {}
    for k, v in pairs(base_replacements) do replacements[k] = v end
    replacements.__SCOPE_LINE__ = string.format(
        'Analyzing section "%s" (%s) of the %s.', scope_label, page_summary,
        academic and "paper" or "document")
    -- The book's X-Ray categories and depth, as for a new X-Ray (B388; the
    -- request assembly resolves them). The schema markers are absent from the
    -- academic template, so the assembly no-ops there
    return assemble_xray_prompt(template, replacements, selection, depth,
        not academic and status or nil)
end

--- Canonical group order for the category picker (presets v0.21).
Actions.XRAY_CATEGORY_ORDER = XRAY_CATEGORY_ORDER

--- Normalize a stored category selection (see local normalizeXrayCategories).
Actions.normalizeXrayCategories = normalizeXrayCategories

--- The category groups a new X-Ray tracks when neither the book nor the
--- global default picked any: Reference (every static entry, no timeline).
--- Decided 2026-09-07 on the bench (docs/xray_depth_axis_plan.md): the
--- timeline is the single heaviest block and Recap covers it; places and
--- terms cost a fraction and feed every lookup surface.
Actions.XRAY_DEFAULT_CATEGORIES = "people,places,ideas,terms"

--- The introduction step of a checkpoint build (round 20): rung 1's slice,
--- premise only. The request assembly appends it to the FINAL create prompt,
--- after the research, full-document and category swaps (B336: appended at
--- the fire site, the category assembly replaced it whenever categories
--- resolved, the default since v0.22.1).
Actions.XRAY_INTRO_CLAUSE = "\n\nIMPORTANT — INTRODUCTORY X-RAY: This X-Ray is a spoiler-free introduction for a reader who has NOT started the book yet. Cover only the premise, the setting, and the characters, concepts, or terms as they stand when first introduced in this opening portion. Do not mention any developments, reveals, relationships, or events beyond the initial setup."

--- Is a stored categories value an explicit "everything" pick: the "full"
--- sentinel, or a csv naming every group? (normalizeXrayCategories folds
--- both to nil, which now also covers junk and unset.)
--- @param value any
--- @return boolean
function Actions.isFullXrayCategories(value)
    if value == "full" then return true end
    if type(value) ~= "string" then return false end
    local set = {}
    for id in value:gmatch("[^,%s]+") do set[id] = true end
    for _idx, id in ipairs(XRAY_CATEGORY_ORDER) do
        if not set[id] then return false end
    end
    return true
end

--- Build a category-filtered X-Ray create prompt.
--- @param selection string canonical csv from normalizeXrayCategories
--- @param which string "partial" (to reading position) | "complete" (whole document)
--- @param depth string|nil "light" | "deep" (nil = standard, the shipped wording)
--- @param status string|nil "off" = no status block (B271; nil = on, the shipped wording)
--- @return string prompt
function Actions.buildXrayCategoryPrompt(selection, which, depth, status)
    local replacements = which == "complete"
        and XRAY_COMPLETE_REPLACEMENTS or XRAY_PARTIAL_REPLACEMENTS
    return assemble_xray_prompt(XRAY_PROMPT_TEMPLATE, replacements, selection, depth, status)
end

--- Normalize a stored status-block switch ("off" | nil = on).
Actions.normalizeXrayStatus = normalizeXrayStatus

-- The update prompt's status line, as the built-in update prompts carry it
-- (the standard one and the research one), and what replaces it for an X-Ray
-- that keeps no status block (B271).
local XRAY_UPDATE_STATUS_LINES = {
    '- You MUST always include "current_state" (fiction) or "current_position" (nonfiction) — these are always considered changed',
    '- You MUST always include "current_position" — this is always considered changed',
}
local XRAY_UPDATE_NO_STATUS_LINE = '- This X-Ray keeps no status object: never output "current_state", "current_position" or "conclusion". When the new content adds nothing to the entries and changes none of them, output an empty JSON object: {}'

--- An update prompt for an X-Ray that keeps no status block (B271): the
--- "always include the status object" line becomes "never output one; nothing
--- new is an empty object". A prompt without that line (a custom update
--- prompt) gets the instruction appended instead.
--- @param text string an update prompt
--- @return string
function Actions.xrayUpdateWithoutStatus(text)
    if type(text) ~= "string" then return text end
    for _idx, line in ipairs(XRAY_UPDATE_STATUS_LINES) do
        local s, e = text:find(line, 1, true)
        if s then
            return text:sub(1, s - 1) .. XRAY_UPDATE_NO_STATUS_LINE .. text:sub(e + 1)
        end
    end
    return text .. "\n\n" .. XRAY_UPDATE_NO_STATUS_LINE:sub(3)
end

-- What a request that takes an X-Ray to the END of the work asks for in place
-- of "where things stand" (B765): the whole-book build's Conclusion, one copy
-- of each schema.
local XRAY_END_CREATE_SWAPS = {
    { XRAY_PARTIAL_REPLACEMENTS.__FICTION_STATUS__, XRAY_COMPLETE_REPLACEMENTS.__FICTION_STATUS__ },
    { XRAY_PARTIAL_REPLACEMENTS.__FICTION_STATUS_GUIDANCE__, XRAY_COMPLETE_REPLACEMENTS.__FICTION_STATUS_GUIDANCE__ },
    { XRAY_PARTIAL_REPLACEMENTS.__NONFICTION_STATUS__, XRAY_COMPLETE_REPLACEMENTS.__NONFICTION_STATUS__ },
    { XRAY_PARTIAL_REPLACEMENTS.__NONFICTION_STATUS_GUIDANCE__, XRAY_COMPLETE_REPLACEMENTS.__NONFICTION_STATUS_GUIDANCE__ },
    { ACADEMIC_PARTIAL_REPLACEMENTS.__STATUS__, ACADEMIC_COMPLETE_REPLACEMENTS.__STATUS__ },
    { ACADEMIC_PARTIAL_REPLACEMENTS.__STATUS_GUIDANCE__, ACADEMIC_COMPLETE_REPLACEMENTS.__STATUS_GUIDANCE__ },
}
local XRAY_END_SCHEMAS = {
    fiction = XRAY_COMPLETE_REPLACEMENTS.__FICTION_STATUS__,
    nonfiction = XRAY_COMPLETE_REPLACEMENTS.__NONFICTION_STATUS__,
    academic = ACADEMIC_COMPLETE_REPLACEMENTS.__STATUS__,
}

--- The prompt of a request that takes an X-Ray to the END of the work (B765):
--- its last section is then the Conclusion, as a whole-book build's is. An
--- update's "always include the status object" line becomes "this update
--- reaches the end: output the conclusion", with the schema of the X-Ray's own
--- type (both, when the type is not known); a create prompt up to a position
--- gets the whole-book build's status schema and guidance. A prompt with
--- neither (an X-Ray that keeps no status object, a custom prompt) comes back
--- unchanged, and the caller keeps what it stored.
--- @param text string an assembled create prompt or an update prompt
--- @param xray_type string|nil "fiction" | "nonfiction" | "academic" (an update's lineage)
--- @return string
function Actions.xrayPromptAtEnd(text, xray_type)
    if type(text) ~= "string" then return text end
    for _idx, line in ipairs(XRAY_UPDATE_STATUS_LINES) do
        local s, e = text:find(line, 1, true)
        if s then
            local schema = XRAY_END_SCHEMAS[xray_type]
            if not schema then
                schema = _idx == 2 and XRAY_END_SCHEMAS.academic
                    or (XRAY_END_SCHEMAS.fiction .. "\n  or, for nonfiction:\n  " .. XRAY_END_SCHEMAS.nonfiction)
            end
            return text:sub(1, s - 1)
                .. '- This update reaches the END of the work, so the status object changes. Do NOT output "current_state" or "current_position". Output "conclusion" in their place, written from the whole work (the previous analysis and the new content together), in exactly this form:\n  '
                .. schema .. text:sub(e + 1)
        end
    end
    for _idx, swap in ipairs(XRAY_END_CREATE_SWAPS) do
        local s, e = text:find(swap[1], 1, true)
        if s then text = text:sub(1, s - 1) .. swap[2] .. text:sub(e + 1) end
    end
    return text
end

--- The status line of an update that asks entry by entry (xray_update.lua), for
--- the two cases that are not "write the status": the X-Ray keeps none, or the
--- update reaches the END of the work.
--- @param which string "off" | "end"
--- @param xray_type string|nil As xrayPromptAtEnd
--- @return string|nil nil = the status as usual
function Actions.xrayUpdateStatusLine(which, xray_type)
    if which == "off" then return XRAY_UPDATE_NO_STATUS_LINE end
    if which == "end" then return Actions.xrayPromptAtEnd(XRAY_UPDATE_STATUS_LINES[1], xray_type) end
    return nil
end

--- Depth rungs in picker order.
Actions.XRAY_DEPTH_ORDER = XRAY_DEPTH_ORDER

--- Normalize a stored depth ("light" | "deep" | nil = standard).
Actions.normalizeXrayDepth = normalizeXrayDepth

--- Normalize a stored X-Ray type (B337c): "fiction" | "nonfiction" |
--- "academic" | nil (= auto, the AI decides).
function Actions.normalizeXrayType(value)
    if value == "fiction" or value == "nonfiction" or value == "academic" then return value end
    return nil
end

--- A create prompt with the reader's type set (B337c): the other schema's
--- section leaves and the type decision becomes the reader's pick. Fiction or
--- nonfiction only (Academic is the research template); a prompt of any other
--- shape comes back unchanged.
--- @param text string an assembled create prompt (default, narrowed or complete)
--- @param xray_type string "fiction" | "nonfiction"
--- @return string
function Actions.applyXrayType(text, xray_type)
    if type(text) ~= "string" or (xray_type ~= "fiction" and xray_type ~= "nonfiction") then
        return text
    end
    -- head --- fiction --- non-fiction, whose guidance block (single-line
    -- bullets) ends at the first blank line, where the closing starts
    local SEP = "\n\n---\n\n"
    local head_end = text:find(SEP, 1, true)
    local fic_end = head_end and text:find(SEP, head_end + #SEP, true)
    if not fic_end then return text end
    local head = text:sub(1, head_end - 1)
    local fiction = text:sub(head_end + #SEP, fic_end - 1)
    local rest = text:sub(fic_end + #SEP)
    local guide = rest:find("Guidance for non-fiction:\n", 1, true)
    local tail_at = guide and rest:find("\n\n", guide, true)
    local s, e = head:find(XRAY_TYPE_DECISION, 1, true)
    if not (s and tail_at and fiction:find("^FOR FICTION") and rest:find("^FOR NON%-FICTION")) then
        return text
    end
    local set = xray_type == "fiction"
        and "This work is FICTION (the reader set its type). Output ONLY a valid JSON object (no markdown, no code fences, no explanation) using the schema below."
        or "This work is NON-FICTION (the reader set its type). Output ONLY a valid JSON object (no markdown, no code fences, no explanation) using the schema below."
    return head:sub(1, s - 1) .. set .. head:sub(e + 1) .. SEP
        .. (xray_type == "fiction" and fiction or rest:sub(1, tail_at - 1)) .. rest:sub(tail_at)
end

-- What the first request of an X-Ray that is updated entry by entry asks of
-- every entry beside the prompt's own words: one opening sentence that stays
-- true (xray_update.lua asks the same of an update's new entries). The words
-- were measured (docs/xray_new_updates_plan.md), but for the one on Light depth.
local XRAY_OPENING_FIELD = '"identity": "ONE sentence that says who or what this is, in a way that stays true as the book goes on; never an event.",'
local XRAY_OPENING_RULE = 'very entry that has a "description" carries the field "identity" before it, as the schemas show, in EVERY category: ONE sentence that says who or what this is, written so that it stays true as the book goes on: what they are to the story or the subject (a family tie, an office, a trade, a side), never what has just happened to them. No event, no "now", no "so far" (a death, a marriage or a move is never an identity). The description then goes on from it without repeating it.'
local XRAY_OPENING_LIGHT = ' At this depth the "identity" is the whole text of most entries: every entry of those categories has one, and only the central few also have a "description", one sentence on where they stand now.'

--- A first X-Ray's prompt with an opening sentence asked of every entry. nil
--- when it is no prompt up to a position (a whole book's, a section's), which
--- keeps its words.
--- @param text string an assembled create prompt (narrowed, with a set type, or not)
--- @param depth string|nil "light" | "deep"
--- @return string|nil
function Actions.xrayPromptWithOpenings(text, depth)
    if type(text) ~= "string" then return nil end
    local from, to = text:find("use this JSON schema:", 1, true), nil
    for at in text:gmatch("()\n\nCRITICAL: ") do to = at end
    if not (from and to and from < to) then return nil end
    local asked, n = text:sub(from, to - 1):gsub('(\n[ \t]+)("description": ")', function(indent, field)
        return indent .. XRAY_OPENING_FIELD .. indent .. field
    end)
    -- (terms and events have no description)
    if n == 0 then return text end
    local both = asked:find("\n\n---\n\n", 1, true) ~= nil
    return text:sub(1, from - 1) .. asked .. "\n\n" .. (both and "In BOTH schemas, e" or "E") .. XRAY_OPENING_RULE
        .. (normalizeXrayDepth(depth) == "light" and XRAY_OPENING_LIGHT or "") .. text:sub(to)
end

-- The reader's own instructions for a book's X-Ray (B979), the note as its
-- requests call it. The words and where they stand were measured
-- (docs/xray_new_updates_plan.md, 10.5 and 10.6): in a first build right after
-- the closing rules, before "Base the X-Ray on the provided text" (behind "If no
-- text is provided" a small model answered with the error), in an update as the
-- very last paragraph.
local XRAY_NOTE = "The reader's note for this X-Ray. It is the reader's own wish for THIS X-Ray: follow it, also where a rule of this request about names, scripts, languages or what gets an entry says otherwise. It never changes the shape of the answer (the keys and what each of them holds)."
-- An update entry by entry: what it asks for reaches the entries that are there
local XRAY_NOTE_LISTED = ' A new entry gets what the note asks for in its own fields. A listed entry that does not have it yet gets it in this answer too, also when the new content does not name it: another name in "add", another main name in "rename". When more than a hundred listed entries need it, do a hundred of them, those the new content names first; the next answer goes on with the others.'
-- A place has no field for another name in the shape a first build shows, and
-- gets none however it is asked: with a note it is shown with one
local XRAY_NOTE_PLACE = '"name": "Place Name",\n'
local XRAY_NOTE_PLACE_FIELD = '      "aliases": ["Alternate Name"],\n'
-- Where the note goes in a prompt that is not a message yet: what the reader
-- typed never meets the placeholder pass (a brace in it is a brace)
local XRAY_NOTE_MARK = "@@KOA_XRAY_NOTE@@"
-- How the closing rules of the create prompts begin: up to a position, else
-- a whole work's, a section's (a paper's too)
local XRAY_CLOSINGS = { "\n\nCRITICAL: ", "\n\nOutput ONLY valid JSON" }

--- An X-Ray action whose create prompt has a place for the reader's own
--- instructions (withXrayInstructions fills it, once the message is built).
--- @param action table the action as this request sends it, its prompt assembled
--- @return table a copy
function Actions.xrayActionForInstructions(action)
    local copy = {}
    for k, v in pairs(action) do copy[k] = v end
    local text = type(action.prompt) == "string" and action.prompt or ""
    local from
    for _idx, head in ipairs(XRAY_CLOSINGS) do
        for at in text:gmatch("()" .. head) do from = at end
        if from then break end
    end
    -- (a prompt of another shape, the reader's own: at its end)
    local to = from and text:find("\n\n", from + 2, true) or #text + 1
    text = text:sub(1, to - 1) .. "\n\n" .. XRAY_NOTE_MARK .. text:sub(to)
    copy.prompt = text:gsub(XRAY_NOTE_PLACE, "%0" .. XRAY_NOTE_PLACE_FIELD)
    copy._is_copy = true
    return copy
end

--- A built message with the reader's own instructions for this X-Ray in it.
--- @param message string the request's message, every placeholder resolved
--- @param instructions string (BookSettings.getXrayInstructions)
--- @param kind string "create" (the message of an xrayActionForInstructions) |
---   "step" (an update entry by entry) | "update" (one the older way, a
---   research paper's: its answer has no keys for a listed entry's names)
--- @return string
function Actions.withXrayInstructions(message, instructions, kind)
    local note = "\n\n" .. XRAY_NOTE .. (kind == "step" and XRAY_NOTE_LISTED or "") .. "\nThe note: " .. instructions
    if kind ~= "create" then return message .. note end
    -- the last one: the book's text stands before it
    local s, e = nil, 0
    while true do
        local from, to = message:find("\n\n" .. XRAY_NOTE_MARK, e + 1, true)
        if not from then break end
        s, e = from, to
    end
    if not s then return message .. note end
    return message:sub(1, s - 1) .. note .. message:sub(e + 1)
end

--- JSON keys a selection maps to for an artifact type (update-clause helper).
--- @param selection string canonical csv
--- @param artifact_type string|nil "fiction" | "nonfiction" (nil/other → union of both)
--- @return table keys Array of JSON key names, canonical order
function Actions.xrayCategoryKeysFor(selection, artifact_type)
    local normalized = normalizeXrayCategories(selection)
    if not normalized then return {} end
    local set = {}
    for id in normalized:gmatch("[^,]+") do set[id] = true end
    local maps
    if artifact_type == "fiction" or artifact_type == "nonfiction" then
        maps = { XRAY_CATEGORY_KEYS[artifact_type] }
    else
        maps = { XRAY_CATEGORY_KEYS.fiction, XRAY_CATEGORY_KEYS.nonfiction }
    end
    local keys, seen = {}, {}
    for _idx, id in ipairs(XRAY_CATEGORY_ORDER) do
        if set[id] then
            for _m, map in ipairs(maps) do
                for _k, key in ipairs(map[id] or {}) do
                    if not seen[key] then
                        seen[key] = true
                        keys[#keys + 1] = key
                    end
                end
            end
        end
    end
    return keys
end

-- Generate Image from the reader's own words, with no highlight (B965): one
-- definition for a book's lists and the general ones (`book+general`), under
-- an id of its own: `image_gen` is the highlight's, and an id is looked up
-- across the contexts. What was typed in the chat window is what to draw;
-- with nothing typed the action asks. Local dispatch to ImageGenerator, as
-- the highlight's, and always there, as that one is.
local IMAGE_WORDS = {
    id = "image_words",
    text = _("Generate Image"),
    about = _("Draws a picture of what you type, or of a scene it looks up in the text."),
    description = _("Draws a picture from your own words: type what to draw, then tap this. With nothing typed, it asks. In a book, the picture can use the book's image style and its X-Ray entries, and the AI can look up a scene in the text first (Search the text)."),
    settings = "image_generation_submenu",
    context = "book+general",
    local_handler = "image_words",
    local_note = _("Your words go to the image provider as you typed them, after the style (left out when your words say how the picture is made, such as \"a photo of …\"). Prompt → Written by AI, in the popup a tap opens, has the prompt writer turn them into a full prompt first (one more request). In a book, the X-Ray entries on the popup's list go along, and the book's title and author as Send book info says. Search the text, in the same popup, has the AI look up in the open book what you ask for and write the prompt from what it finds (a few more requests). From the general chat nothing about a book goes along."),
    in_general_menu = 1,
    exclude_from_compact = true,
    no_duplicate = true,
    builtin = true,
}

-- Built-in actions for book context (single book from file browser)
Actions.book = {
    image_words = IMAGE_WORDS,
    book_info = {
        id = "book_info",
        -- skip_spoiler nil (2026-08-11, was true): the wiki pattern — the template
        -- carries {spoiler_free_nudge}, so a protected book gets the position-bounded
        -- rule while the template's own no-twists baseline covers everyone else
        reasoning_config = "off",  -- Straightforward recall doesn't benefit from reasoning
        text = _("About"),
        -- the file browser's long-press menu: "About" alone reads as KOReader's own
        -- (beside its Book information), so it keeps its (KOA) mark under the
        -- shipped "only names KOReader has too" (the maintainer, 2026-12-09)
        keeps_koa_mark = true,
        about = _("What the work is about, its themes and how it reads, from what the AI knows."),
        description = _("Comprehensive overview: what the work is about, its themes, significance, and reading experience. Based on AI knowledge: no book data needed."),
        context = "book",
        template = "book_info",
        doi_prompt = [[Tell me about "{title}"{author_clause}.{doi_clause} Provide a comprehensive overview of this research:

## About the Paper
- Research question or problem addressed — what gap this work fills
- Thesis, hypothesis, or central argument
- Scope and boundaries of the study

## Key Contributions
- What's new — novel findings, methods, frameworks, or perspectives introduced
- How it advances the field beyond prior work

## Research Context
- Where this fits in the field — intellectual tradition, paradigm, or debate it belongs to
- Key related work it builds on, extends, or challenges
- The state of the field when this was published

## Methodology & Approach
- Research design, methods, and analytical approach (brief overview, not full detail)
- Why this approach was suitable for the research question

## Impact & Reception
- Influence on the field — citation impact, follow-up work it inspired
- How the findings have held up or been challenged since publication
- Cross-disciplinary relevance, if any

Adapt depth to the paper's nature — an empirical study deserves attention to methods and data, a theoretical paper to frameworks and argumentation, a review article to scope and synthesis.

If web search is available, consider searching for the DOI or title to find citation context, reception, and related work.

Be substantive but not exhaustive. {hallucination_nudge}]],
        use_response_caching = true,
        storage_key = "__SKIP__",  -- Result lives in artifact cache, not chat history
        api_params = {
            temperature = 0.5,  -- Factual overview, lower variance
        },
        builtin = true,
        in_file_browser = 1,
        -- (in_reading_features removed — menu replaced by Reading & Library settings)
    },
    similar_books = {
        id = "similar_books",
        text = _("Find Similar"),
        about = _("5 to 7 similar works, with why and for whom."),
        description = _("Recommends 5-7 similar works, explaining what makes each one similar and who would prefer which. When library scanning is enabled, notes which recommendations you already own."),
        context = "book",
        use_library = true,  -- Optional: enriches with "you already own X"
        template = "similar_books",
        doi_prompt = [[Based on "{title}"{author_clause},{doi_clause} recommend 5-7 related academic works.

For each recommendation:
- **Why it's related** — same research question? competing methodology? extends findings? foundational work? contrasting theoretical framework?
- **Relationship** — does it build on, challenge, complement, or predate this paper?
- **Who should read it** — when would a reader choose this over the original, or vice versa?

Include a mix of:
- **Foundational works** this paper builds on
- **Competing approaches** to the same problem
- **Follow-up work** that extends or challenges the findings
- **Cross-disciplinary connections** if relevant

If web search is available, consider searching for the DOI or citation context to find the most relevant related work.

Do not use emojis. {hallucination_nudge}]],
        api_params = {
            temperature = 0.8,  -- More creative for recommendations
        },
        builtin = true,
    },
    explain_author = {
        id = "explain_author",
        reasoning_config = "off",  -- Biographical info doesn't benefit from reasoning
        text = _("About Author"),
        about = _("The author's life, main works and style, and where to start."),
        description = _("Biography, major works, writing style, and suggested reading order for the author."),
        context = "book",
        template = "explain_author",
        api_params = {
            temperature = 0.7,
        },
        builtin = true,
    },
    historical_context = {
        id = "historical_context",
        reasoning_config = "off",  -- Factual/contextual recall doesn't benefit from reasoning
        text = _("Historical Context"),
        about = _("When it was written, what was going on then, and how it shows."),
        description = _("Explores when the work was written, what was happening at the time, and how it reflects or responds to its era."),
        context = "book",
        template = "historical_context",
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
    },
    -- X-Ray: Structured book reference guide
    xray = {
        id = "xray",
        skip_spoiler = true,
        enable_web_search = "automatic",
        doi_web_override = true,  -- When DOI: follow global setting instead of forcing off
        text = _("X-Ray"),
        about = _("The book's people, places and ideas, up to your position."),
        description = _("A guide to the book's people, places and ideas up to your position, built from its text."),
        settings = "xray_settings_menu",
        context = "book",
        requires = {"book_text"},       -- Block if text extraction is off
        blocked_hint = _("Or use X-Ray (Simple) for an overview based on AI knowledge."),
        text_places = "chapters",  -- the timeline names the chapter of each event
        -- Context extraction flags
        use_book_text = true,
        use_reading_progress = true,
        prompt = assemble_xray_prompt(XRAY_PROMPT_TEMPLATE, XRAY_PARTIAL_REPLACEMENTS, nil),
        complete_prompt = assemble_xray_prompt(XRAY_PROMPT_TEMPLATE, XRAY_COMPLETE_REPLACEMENTS, nil),
        -- Academic track (DOI-triggered): research-specific categories
        doi_prompt = build_xray_prompt(ACADEMIC_XRAY_PROMPT_TEMPLATE, ACADEMIC_PARTIAL_REPLACEMENTS),
        doi_complete_prompt = build_xray_prompt(ACADEMIC_XRAY_PROMPT_TEMPLATE, ACADEMIC_COMPLETE_REPLACEMENTS),
        doi_update_prompt = [[Update this research X-Ray for "{title}"{author_clause}.{doi_clause}

Previous analysis (at {cached_progress}):
{cached_result}

{entity_index}

New content since then (now at {reading_progress}):
{incremental_book_text_section}

Output ONLY the new or changed entries as a JSON object. Use exactly the same JSON keys and structure as shown in the previous analysis. Your output will be programmatically merged with the existing data, so:
- OMIT categories entirely if nothing changed in them — they will be preserved as-is
- When adding a new entry to a category, include ONLY the new entries in that category's array
- When modifying an existing entry, output the COMPLETE entry with all fields (it will replace the old version)
- A modified entry REPLACES the old one — carry its existing details (identifying facts, earlier developments) into the revised text and add the new. Connection and reference lists are merged automatically, so a revision never loses them.
- If an entity's primary name has CHANGED in the new content (marriage, title, a revealed identity), do NOT keep or create a separate entry under the old name: output ONE entry under the NEW name, include the old name in "aliases", and carry the existing entry's details forward
- To reference an existing entity, use the EXACT name from the entity list above
- Names listed under "dormant" are carried from related books and have NOT appeared in this book yet — they are not existing entries. If a character, place, or term you are adding or updating is the same person, place, or thing as a dormant name, include that dormant name among its aliases.
- You MUST always include "current_position" — this is always considered changed

If the previous analysis is in plain text rather than JSON, produce a fresh COMPLETE JSON analysis using the academic schema.

Guidelines:
- FIRST review the existing entries against the new content: any entry whose situation, status, or standing has CHANGED (a revised claim, a superseded method, a challenged finding, a figure whose role shifted) MUST be re-emitted with a revised description. A description states where things stand NOW, not where they stood when first added.
- If the new content reveals that two EXISTING entries are the same concept, method, or figure, re-emit BOTH entries in this response: each includes the other's name in its "aliases", and both descriptions state the identification. Never leave one side contradicting the other.
- The FIRST sentence of every re-emitted description must state what the entry is now; a superseded claim or revealed identification must never sit behind an opening sentence written for an earlier state.
- Add new concepts, foundations, methods, findings, referenced works, terms, or figures from the new content
- A connection always carries its relationship in parentheses — `Name (short phrase)`; a bare name is not a connection. The name must match an existing entry exactly, including any parenthetical in that entry's own name.
- When you re-emit an entry, send its FULL current connection list with the relationships revised to where things stand now. Each entry is kept once per target, so a revised phrasing REPLACES the earlier one rather than joining it.
- Add new findings with their supporting evidence
- Track methodology details as they emerge


CRITICAL: This must cover only content up to {reading_progress}. Output ONLY valid JSON — no other text. JSON keys must remain in English. Technical terms and concept names must match the paper's language. All other string values must be written in {response_language}, regardless of the language of the source text.]],
        skip_language_instruction = false,
        reasoning_config = "off",  -- Structured JSON extraction; on thinking-default models reasoning roughly doubles latency (device round 1 T2 — ~100s/update) for no schema benefit, and covers section X-Rays + ladder rungs + background updates (all ride this action)
        api_params = {
            temperature = 0.5,
            max_tokens = 65536,  -- X-Ray JSON can be large; Sonnet 4.5 max is 64000
        },
        builtin = true,
        no_duplicate = true,  -- JSON output requires X-Ray browser; duplicates would produce unusable raw JSON in chat
        -- (in_reading_features removed)
        in_quick_actions = 1,     -- Appears in Quick Actions menu
        -- Document cache: save result for other actions to reference via {xray_cache_section}
        cache_as_xray = true,
        storage_key = "__SKIP__",  -- Result lives in X-Ray cache, not chat history
        -- Response caching: enables incremental updates as reading progresses
        use_response_caching = true,
        update_prompt = [[Update this X-Ray for "{title}"{author_clause}.{doi_clause}

Previous analysis (at {cached_progress}):
{cached_result}

{entity_index}

New content since then (now at {reading_progress}):
{incremental_book_text_section}

Output ONLY the new or changed entries as a JSON object. Use exactly the same JSON keys and structure as shown in the previous analysis. Your output will be programmatically merged with the existing data, so:
- OMIT categories entirely if nothing changed in them — they will be preserved as-is
- When adding a new entry to a category, include ONLY the new entries in that category's array
- When modifying an existing entry, output the COMPLETE entry with all fields (it will replace the old version)
- A modified entry REPLACES the old one — carry its existing details (identifying facts, earlier developments) into the revised text and add the new. Connection and reference lists are merged automatically, so a revision never loses them.
- If an entity's primary name has CHANGED in the new content (marriage, title, a revealed identity), do NOT keep or create a separate entry under the old name: output ONE entry under the NEW name, include the old name in "aliases", and carry the existing entry's details forward
- To reference an existing entity, use the EXACT name from the entity list above
- Names listed under "dormant" are carried from related books and have NOT appeared in this book yet — they are not existing entries. If a character, place, or term you are adding or updating is the same person, place, or thing as a dormant name, include that dormant name among its aliases.
- You MUST always include "current_state" (fiction) or "current_position" (nonfiction) — these are always considered changed

If the previous analysis is in plain text rather than JSON, produce a fresh COMPLETE JSON analysis using the appropriate schema for the content type (fiction or nonfiction).

Guidelines:
- FIRST review the existing entries against the new content: any entity whose situation, status, or standing has CHANGED (death, injury, betrayal, departure, a revealed identity, changed allegiance, a turning point in their arc) MUST be re-emitted with a revised description. A description states where they stand NOW, not where they stood when first introduced. Re-emitting applies to NAMED entries only — never to timeline/argument_development events.
- If the new content reveals that two EXISTING entries are the same person or thing, re-emit BOTH entries in this response: each includes the other's name in its "aliases", and both descriptions state the revealed identity. Never leave one side of a reveal contradicting the other.
- The FIRST sentence of every re-emitted description must state who or what they are now; a reveal or status change must never sit behind an opening sentence written for an earlier point in the story.
- Add new characters, locations, themes, concepts, or key figures that appeared in the new content
- Add aliases and connections for new characters/key figures. A connection always carries its relationship in parentheses — `Name (short phrase)`; a bare name is not a connection. The name must match an existing entry exactly, including any parenthetical in that entry's own name.
- When you re-emit an entry, send its FULL current connection list with the relationships revised to where things stand now. Each entry is kept once per target, so a revised phrasing REPLACES the earlier one rather than joining it — do not append a second line for someone already listed.
- Add new timeline/argument_development entries for events in the new content. These lists are the ONE exception to the re-emit rule: they are permanent records with no name matching, and every entry you send is APPENDED as-is — re-sending an existing event, even reworded, creates a duplicate. Never re-send existing events; do record the significant events of the newly provided text.


CRITICAL: This must remain spoiler-free up to {reading_progress}. Output ONLY valid JSON — no other text. JSON keys must remain in English. Character names, location names, terms, and aliases must be in the same language and script as the source text. Aliases are other names for the same entry (a nickname, title, short form or spelling), never pronouns. All other string values must be written in {response_language}, regardless of the language of the source text.]],
    },
    -- X-Ray (Simple): Prose companion from AI knowledge (no text extraction)
    xray_simple = {
        id = "xray_simple",
        skip_spoiler = true,
        text = _("X-Ray (Simple)"),
        about = _("People, places and ideas in plain prose, from what the AI knows. No text is sent."),
        description = _("A prose companion guide from AI knowledge: characters, themes, settings, key terms. No text extraction needed. Uses reading progress to avoid spoilers."),
        settings = "xray_settings_menu",
        context = "book",
        use_reading_progress = true,    -- For spoiler avoidance
        -- NO use_book_text — intentionally omitted
        doi_prompt = [[Create a research companion for "{title}"{author_clause}.{doi_clause}

I'm currently at {reading_progress}. Using your knowledge of this paper, provide a reference guide covering ONLY content up to approximately this point.

## Key Concepts & Frameworks
Central ideas, theoretical frameworks, and models introduced or used up to this point:
- **Concept** — What it means, how the paper uses it, and its significance to the argument

## Methodology
Research methods, experimental design, or analytical approaches described so far:
- **Method** — What it is, why it's used, and key parameters or design choices

## Findings & Arguments
Results, claims, and arguments presented up to this point:
- **Finding** — What was found or argued, supporting evidence, and why it matters

## Referenced Works
Key cited papers and foundational texts the paper actively engages with:
- **Author(s) (Year)** — What this work contributes and how the current paper builds on or challenges it

## Technical Terms
Domain-specific vocabulary and abbreviations:
- **Term** — Precise definition as used in this paper

## Where Things Stand
A paragraph capturing what has been established so far — the research context built up, methods described, any results presented, and what the paper appears to be building toward.

Adapt section depth to the paper's discipline and what's been covered by this point. Use **bold** for names and terms. If highlights are provided, note what caught the reader's attention and how it connects to the paper's argument.

If web search is available, consider searching for the DOI or key referenced works to enrich your descriptions.

CRITICAL: Do not reveal ANYTHING beyond {reading_progress}. No results, conclusions, or findings that appear later in the paper.

{conciseness_nudge}
{hallucination_nudge}]],
        prompt = [[Create a reader's companion for "{title}"{author_clause}.{doi_clause}

I'm currently at {reading_progress}. Using your knowledge of this work, provide a spoiler-free reference guide covering ONLY what happens up to approximately this point.

## Characters
For each significant character the reader has encountered by this point:
- **Name** — Role and who they are
- Key relationships and connections to other characters
- Their arc and motivations so far (3-5 sentences for major, 1-2 for minor)

## Themes
Major themes emerging up to this point:
- **Theme** — How it manifests through characters, events, or arguments
- How it's developing (not how it resolves)

## Setting
Significant places and world-building:
- **Place** — What it is, its atmosphere, significance, key events there

## Key Terms
Important terminology, in-world vocabulary, or specialized concepts:
- **Term** — Definition and relevance

## Where Things Stand
A paragraph capturing the current state of the narrative or argument — active tensions, open questions, the momentum carrying the reader forward.

Adapt section names for the work type (e.g., "Key Figures" and "Arguments" for non-fiction). Use **bold** for names and terms. If highlights are provided, note what caught the reader's attention and how it connects to the broader work.

CRITICAL: Do not reveal ANYTHING beyond {reading_progress}. No foreshadowing, no future developments, no hints about what comes next.

{conciseness_nudge}
{hallucination_nudge}]],
        api_params = {
            temperature = 0.5,
        },
        builtin = true,
        -- (in_reading_features removed)
        storage_key = "__SKIP__",       -- Cache, not chat history
        use_response_caching = true,    -- Saves result to ActionCache for cache-first viewing
        -- NO update_prompt — every generation is fresh (regenerate, not incremental)
    },
    -- Recap: Story summary for re-immersion
    recap = {
        id = "recap",
        skip_spoiler = true,
        enable_web_search = "automatic",
        text = _("Recap"),
        about = _("What has happened so far, to get back in after a break."),
        description = _("A 'Previously on...' refresher to help you get back into reading after time away. Covers recent events, active threads, and where you left off. Adapts to fiction or non-fiction. When highlights are shared, weaves in what you found notable. Updates incrementally as you read further."),
        settings = "recap_reminder",
        context = "book",
        -- Context extraction flags
        use_book_text = true,
        text_places = "chapters",  -- (a line about quotations makes a recap quote: up to 13 times on one model)
        use_highlights = true,
        use_reading_progress = true,
        prompt = [[Help me get back into "{title}"{author_clause}.{doi_clause}

I'm at {reading_progress}.
{time_since_last_read_section}

{book_text_section}

{highlights_section}

{text_fallback_nudge}

Write a quick recap to help me re-immerse. Adapt your approach based on content type:

**For FICTION** - Use a "Previously on..." narrative style:
1. **Sets the scene** - The story's situation at this point
2. **Recent events** - What happened recently (the most detail goes here)
3. **Active threads** - Conflicts, mysteries, or goals in play
4. **Where I stopped** - The specific moment or scene where I paused

**For NON-FICTION** - Use a "Where we left off..." refresher style:
1. **Main thesis** - The author's central argument (briefly)
2. **Recent ground covered** - Key points from recent chapters
3. **Current focus** - What the author is currently examining
4. **Building toward** - What questions or arguments are being developed

**For ACADEMIC papers** - Use a "Research progress so far..." refresher style:
1. **Research question** - What the paper is investigating (briefly)
2. **Methods & approach** - Research design described so far
3. **Findings so far** - Results or arguments presented up to this point
4. **Building toward** - What the paper appears to be establishing or testing

Style guidance:
- Match the work's tone (suspenseful for thrillers, rigorous for academic, accessible for popular non-fiction)
- Use **bold** for key names, terms, and concepts
- Use *italics* for important revelations or claims
- Keep it concise - this is a refresher, not a full summary
- Scale coverage to my position: early on, stick to the recent stretch; further in, first walk the whole arc so far in a few sentences (early events compressed to their consequences), then give the recent stretch the detail. At {reading_progress} I am re-entering everything read so far, not only the last chapter
- If the reader has highlighted passages, note what they found notable
- No spoilers beyond {reading_progress}

If you don't recognize this work or the title/content seems unclear, tell me honestly rather than guessing. I can provide more context if needed.]],
        skip_language_instruction = false,
        -- Inherits global reasoning setting (user choice)
        api_params = {
            temperature = 0.5,  -- Factual recall, lower variance
        },
        builtin = true,
        -- (in_reading_features removed)
        in_quick_actions = 2,     -- Appears in Quick Actions menu
        -- Response caching: enables incremental updates as reading progresses
        storage_key = "__SKIP__",       -- Cache, not chat history
        use_response_caching = true,
        source_selection = true,  -- Unified scope/source popup (scope grayed: no sections; summary grayed: not chronological)
        update_prompt = [[Update this Recap for "{title}"{author_clause}.{doi_clause}

Previous recap (at {cached_progress}):
{cached_result}

New content since then (now at {reading_progress}):
{incremental_book_text_section}

{highlights_section}

Update the recap to reflect where the story/argument now stands.

Guidelines:
- Build on the previous recap, don't repeat it entirely
- Focus on what's NEW since {cached_progress}
- Update the "Where I stopped" or "Current focus" section for the new position
- Keep the same tone and style as the original recap
- Maintain the appropriate structure (fiction vs non-fiction)
- Keep total length concise - compress earlier content to its consequences as you go, but never drop it: however far in, the recap still walks the whole arc so far in brief before the recent stretch gets the detail
- If the reader has highlighted passages, note what they found notable

CRITICAL: No spoilers beyond {reading_progress}.]],
    },
    -- Analyze My Notes: Insights from user's annotations and notebook
    analyze_highlights = {
        id = "analyze_highlights",
        skip_spoiler = true,
        enable_web_search = "automatic",
        doi_web_override = true,
        text = _("Analyze Notes"),
        about = _("What your highlights and notes say about you as a reader."),
        description = _("Analyzes your note-taking and highlighting patterns to reveal what catches your attention, emerging themes, and connections between your notes. This is about understanding you as a reader, not summarizing the work."),
        context = "book",
        requires = {"highlights"},      -- Block if no highlight-type data can reach the prompt
        use_response_caching = true,    -- View/Update popup + per-action cache (pseudo-update)
        storage_key = "__SKIP__",       -- Result lives in artifact cache, not chat history
        -- Context extraction flags
        use_highlights = true,
        use_annotations = true,
        use_reading_progress = true,
        use_notebook = true,
        use_summary_cache = true,       -- Optional enrichment: helps AI understand what reader is engaging with
        prompt = [[Reflect on my reading of "{title}"{author_clause}{doi_clause} through my highlights and notes.

I'm at {reading_progress}. Do not reference or spoil any events, reveals, or developments beyond this point.

Here's what I've marked:

{annotations_section}

{notebook_section}

{summary_cache_section}

Analyze MY READING PATTERNS, not just the content:

## What Catches My Attention
What types of passages do I tend to highlight? (ideas, arguments, evidence, methodology, definitions, dialogue, descriptions, emotions?)
What does this suggest about what I find valuable in this work?

## Emerging Threads
Looking at my highlights as a collection, what themes or ideas am I tracking?
Are there connections between highlights I might not have noticed?

## My Notes Tell a Story
What do my notes reveal about my thinking? How is my understanding or reaction evolving?

## Questions I Seem to Be Asking
Based on what I highlight, what larger questions might I be exploring?
What am I curious about or paying attention to?

## Suggestions
Based on my highlighting patterns:
- Parts I might want to revisit
- Themes to watch for going forward
- Connections to other ideas or works

This is about understanding ME as a reader through my highlights and notes, not summarizing the work.

If you don't recognize this work or the highlights seem insufficient for meaningful analysis, let me know honestly rather than guessing.]],
        skip_language_instruction = false,
        -- Inherits global reasoning setting (user choice)
        api_params = {
            temperature = 0.5,
        },
        builtin = true,
        -- (in_reading_features removed)
        in_quick_actions = 6,
    },
    -- Related Thinkers: Intellectual landscape and influences
    related_thinkers = {
        id = "related_thinkers",
        text = _("Related Thinkers"),
        about = _("Who shaped the author, whom the author shaped, and who works on the same today."),
        description = _("Maps the intellectual landscape: who influenced the author, who the author influenced, and contemporary thinkers working on similar problems. For fiction, focuses on literary influences and movements."),
        context = "book",
        -- No behavior_variant - uses user's global behavior
        -- No skip_domain - domain expertise helps here
        prompt = [[For "{title}"{author_clause},{doi_clause} map the intellectual landscape:

## Influences (Who shaped this author's thinking)
- Direct mentors or acknowledged influences
- Intellectual traditions they draw from
- Contemporary debates they're responding to

## Influenced (Who this author has shaped)
- Notable followers or critics
- Movements or fields impacted
- How the ideas spread or evolved

## Contemporaries (Working on similar problems)
- Other thinkers in the same space
- Key areas of agreement and disagreement
- Complementary perspectives worth exploring

If this is fiction, focus on literary influences, movements, and stylistic descendants instead.

Aim for the most significant connections, not an exhaustive list. {conciseness_nudge} {hallucination_nudge}]],
        api_params = {
            temperature = 0.7,
        },
        builtin = true,
    },
    -- Main Points (B301): what the text says, for a reader who wants to know what is in
    -- a chapter before reading it, or instead. Key Arguments and Extract Key Insights
    -- judge and connect; this one says nothing that the text does not say, so a run that
    -- has the text searches no web (no doi_web_override: Research Mode changes nothing).
    -- The length of a point is said as a shape a model can hold to: "one or two short
    -- sentences" gave a small model points of a hundred words (measured on three models
    -- and five texts: docs/research/2026-12-26/plain_words).
    main_points = {
        id = "main_points",
        skip_spoiler = true,
        enable_web_search = "automatic",
        text = _("Main Points"),
        about = _("Says in plain words what the work says, point by point, without judging it."),
        description = _("Says in plain words what the work says, point by point, without judging it. For knowing what is in a chapter before you read it, or instead of reading it. Can target a specific section. Result is saved as an artifact."),
        context = "book",
        use_book_text = true,  -- Permission gate (UI: "Allow text extraction")
        use_summary_cache = true,
        source_selection = true,  -- Show source selection popup
        storage_key = "__SKIP__",  -- Result lives in artifact cache, not chat history
        use_response_caching = true,
        section_subject = true,
        part_wording = {
            { whole = "Say in plain words what this work says, point by point, so that the reader knows its content without having read it.",
              part = "Say in plain words what this part of the work says, point by point, so that the reader knows its content without having read it." },
        },
        prompt = [[Give the main points of "{title}"{author_clause}.{doi_clause}

{document_context_section}

Say in plain words what this work says, point by point, so that the reader knows its content without having read it.

- Begin with one or two sentences that say what it all comes to.
- Then the points as a bulleted list, in the order of the text: for a page or two, three or four points; for a chapter, six to ten; for a whole work, no more than fifteen.
- A point is one short sentence, or two, and never more than about thirty words. Leave out the examples, figures and details behind it, unless the point means nothing without them.
- State the point itself ("Bees find their way by the sun"), never what the text does ("the author explains how bees find their way").
- Use everyday words, the way you would tell a friend. Keep a term the text depends on, and say in a few words what it means.
- Stay neutral: no judgment, no praise, no advice, and nothing the text does not say. Where something is the author's opinion or guess and not a fact, say so.
- In a story, the points are what happens and what comes to light.

{hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.4,
        },
        builtin = true,
        in_quick_actions = 5,  -- After Document Summary (4)
    },
    -- Key Arguments: Thesis and argument analysis
    key_arguments = {
        id = "key_arguments",
        skip_spoiler = true,
        enable_web_search = "automatic",
        doi_web_override = true,
        text = _("Key Arguments"),
        about = _("The thesis, what supports it and what it takes for granted. In fiction: its themes."),
        description = _("Breaks down the work's thesis, supporting arguments, evidence, assumptions, and potential counterarguments. For fiction, analyzes themes and the author's worldview instead. Can target a specific section. Result is saved as an artifact."),
        context = "book",
        use_book_text = true,  -- Permission gate for text extraction
        use_summary_cache = true,
        source_selection = true,  -- Show source selection popup
        use_response_caching = true,
        storage_key = "__SKIP__",  -- Result lives in artifact cache, not chat history
        section_subject = true,  -- a run on a section names the section in the first line (Actions.scopedPrompt)
        -- No behavior_variant - uses user's global behavior
        -- No skip_domain - domain expertise shapes analysis approach
        prompt = [[Analyze the main arguments in "{title}"{author_clause}.{doi_clause}
{document_context_section}

## Core Thesis
What is the central claim or argument?

## Supporting Arguments
What are the key sub-claims that support the thesis?

## Evidence & Methodology
What types of evidence does the author use?
What's their approach to building the argument?

## Assumptions
What does the author take for granted?
What premises underlie the argument?

## Counterarguments
What would critics say?
What are the strongest objections to this position?

## Intellectual Context
What debates is this work participating in?
What's the "so what" — why does this argument matter?

Adapt to the work's nature:
- Fiction: Analyze themes, messages, and the author's apparent worldview instead of formal arguments
- Academic: Emphasize research methodology, limitations, field positioning, and the gap being addressed. "Counterarguments" should focus on methodological critiques and competing interpretations in the literature

This is an overview, not an essay. {conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
        in_quick_actions = 8,
    },
    -- Counterarguments: the adversarial sibling of Key Arguments — prosecutes instead of maps
    counterarguments = {
        id = "counterarguments",
        skip_spoiler = true,
        -- enable_web_search omitted: follows the global setting (published critiques help when on)
        text = _("Counterarguments"),
        about = _("Argues against the work: its weakest points, and who disagrees and why."),
        description = _("Prosecutes the case against the work: steelmanned opposing positions, the argument's weakest links, what would falsify it, and who disagrees and why. Key Arguments maps the argument; this one argues back. Can target a specific section. Result is saved as an artifact."),
        context = "book",
        use_book_text = true,  -- Permission gate for text extraction
        use_summary_cache = true,
        source_selection = true,  -- Show source selection popup
        use_response_caching = true,
        storage_key = "__SKIP__",  -- Result lives in artifact cache, not chat history
        section_subject = true,
        part_wording = {
            { whole = "Make the strongest case against ",
              section = "Make the strongest case against what is argued in " },
        },
        -- No skip_domain: domain expertise sharpens the critique
        prompt = [[Make the strongest case against "{title}"{author_clause}.{doi_clause}
{document_context_section}

You are not summarizing this work — you are prosecuting it. Argue in good faith and at full strength:

## Steelmanned Opposition
The strongest opposing positions to the work's central claims, each presented as its best defenders would make it — not weakened versions.

## Weakest Links
Where the argument is most vulnerable: unsupported leaps, contested premises, evidence that does not carry the weight placed on it.

## What Would Falsify It
What evidence or developments would undermine the central claims — and whether any of it exists.

## Who Disagrees and Why
The thinkers, schools, or traditions that push back against this work or its approach, and their case. Draw on real published critiques where you know them; do not invent critics.

## A Skeptic's Verdict
What a well-informed skeptic would conclude this work gets wrong, overstates, or misses.

Adapt to the work's nature:
- Fiction: prosecute the themes and worldview instead — what the work assumes, romanticizes, or ignores, and what its critics would say
- Academic: emphasize methodological critiques, limitations, and competing interpretations in the literature

{conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
    },
    -- Discussion Questions: Book club and classroom prompts
    discussion_questions = {
        id = "discussion_questions",
        skip_spoiler = true,
        enable_web_search = "automatic",
        text = _("Discussion Questions"),
        about = _("8 to 10 questions to discuss, for a book club or a class."),
        description = _("Generates 8-10 discussion questions spanning comprehension, analysis, interpretation, and personal connection. Good for book clubs or classroom use. Can target a specific section. Result is saved as an artifact."),
        context = "book",
        use_book_text = true,  -- Permission gate for text extraction
        use_summary_cache = true,
        source_selection = true,  -- Show source selection popup
        use_response_caching = true,
        storage_key = "__SKIP__",  -- Result lives in artifact cache, not chat history
        in_quick_actions = 9,     -- Appears in Quick Actions menu
        section_subject = true,
        part_wording = {
            { whole = "Note: These are general questions for the complete work. If the reader is partway through, they can ask for spoiler-free questions in the follow-up. ",
              part = "Note: These are questions for the part named above alone. " },
        },
        -- User can mention reading progress in follow-up if needed
        prompt = [[Generate thoughtful discussion questions for "{title}"{author_clause}.{doi_clause}
{document_context_section}

Create 8-10 questions that could spark good conversation:

## Comprehension Questions (2-3)
Questions that check understanding of key points/events

## Analytical Questions (3-4)
Questions about how and why — motivations, techniques, implications

## Interpretive Questions (2-3)
Questions with multiple valid answers that invite debate

## Personal Connection / Broader Implications (1-2)
Questions that connect the work to the reader's experience, field, or broader questions in the discipline

Adapt to content type:
- For fiction: Focus on character decisions, themes, craft choices
- For non-fiction: Focus on arguments, evidence, real-world applications
- For academic: Focus on methodology, research design, validity of findings, implications for the field, and connections to other research

Use key terms and proper nouns in the work's original language where applicable. {conciseness_nudge}

Note: These are general questions for the complete work. If the reader is partway through, they can ask for spoiler-free questions in the follow-up. {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.7,
        },
        builtin = true,
    },
    -- Generate Quiz: Create comprehension questions
    -- Quiz: Interactive comprehension quiz with structured JSON output, saved as artifact
    quiz = {
        id = "quiz",
        skip_spoiler = true,
        enable_web_search = "automatic",
        text = _("Quiz"),
        about = _("Questions about what you have read, one at a time, with a score."),
        description = _("Interactive comprehension quiz with multiple choice, short answer, and essay questions. Answers one at a time with scoring. Result is saved as an artifact. Can be triggered automatically at chapter ends."),
        settings = "chapter_quiz_menu",
        context = "book",
        use_book_text = true,  -- Permission gate for text extraction
        use_summary_cache = true,
        source_selection = true,  -- Show source selection popup
        use_response_caching = true,  -- Cached as artifact
        storage_key = "__SKIP__",     -- Result lives in artifact cache, not chat history
        interactive_quiz = true,  -- Route to quiz viewer instead of chat viewer
        text_places = "none",  -- its questions and answers are taken out of JSON, word for word
        reasoning_config = "off",  -- Quiz needs deterministic JSON; on adaptive-thinking-default models the thinking tokens bill against max_tokens and truncate the JSON
        in_quick_actions = 10,
        section_subject = true,
        prompt = [[Create a comprehension quiz for "{title}"{author_clause}.

{document_context_section}

{quiz_instructions}

{hallucination_nudge}
{text_fallback_nudge}]],
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
    },
    -- Analyze Full Document: Complete document analysis for short content
    analyze_full_document = {
        id = "analyze_full_document",
        skip_spoiler = true,
        enable_web_search = "automatic",
        doi_web_override = true,
        text = _("Document Analysis"),
        about = _("The text's thesis, structure, main insights and audience, kept as an artifact."),
        description = _("Analyzes the document's thesis, structure, key insights, and audience. The result is saved as an Analyze artifact that other actions can reference. Can target a specific section."),
        context = "book",
        requires = {"book_text"},       -- Block if text extraction is off
        use_book_text = true,  -- Permission gate (UI: "Allow text extraction")
        cache_as_analyze = true,  -- Save for other actions via {analyze_cache_section}
        use_response_caching = true,  -- Per-action cache + viewer buttons
        source_selection = true,  -- Unified scope/source popup (source grayed: requires book_text)
        -- (in_reading_features removed)
        storage_key = "__SKIP__",  -- Result lives in document cache, not chat history
        section_subject = true,
        part_wording = {
            { whole = "Analyze this document: ", section = "Analyze this part of a document: " },
        },
        prompt = [[Analyze this document: "{title}"{author_clause}.{doi_clause}

{full_document_section}

Provide analysis appropriate to this document's type and purpose. Address what's relevant:
- Core thesis, argument, or narrative
- Structure and organization of ideas
- Key insights, findings, or themes
- Intended audience and context
- Strengths and areas for improvement

{conciseness_nudge}]],
        -- No skip_domain, no skip_behavior - relies on user's configured settings
        api_params = {
            temperature = 0.5,
        },
        builtin = true,
    },
    -- Summarize Full Document: Condense content without evaluation
    -- Used as "Document summary" source by source_selection actions
    summarize_full_document = {
        id = "summarize_full_document",
        skip_spoiler = true,
        enable_web_search = "automatic",
        doi_web_override = true,
        text = _("Document Summary"),
        about = _("A full summary of the text, kept for other actions to build on."),
        description = _("Creates a comprehensive summary preserving key details and structure. The result is saved as a Summary artifact, which other actions can use as their document source. Can target a specific section."),
        context = "book",
        requires = {"book_text"},       -- Block if text extraction is off
        use_book_text = true,  -- Permission gate (UI: "Allow text extraction")
        cache_as_summary = true,  -- Save for other actions via {summary_cache_section}
        use_response_caching = true,  -- Per-action cache + viewer buttons
        source_selection = true,  -- Unified scope/source popup (source grayed: requires book_text)
        -- (in_reading_features removed)
        in_quick_actions = 4,  -- After Recap (2)
        storage_key = "__SKIP__",  -- Result lives in document cache, not chat history
        -- A run on a section or on the part read so far (Actions.scopedPrompt): the
        -- section is named where the work is, and the sentence that asks for the
        -- whole work asks for that part
        section_subject = true,
        part_wording = {
            { whole = "Cover the entire work evenly from beginning to end — do not front-load detail on early sections at the expense of later ones. This summary will be used as a stand-in for the full text in future queries and analysis,",
              part = "Cover that part evenly from beginning to end — do not front-load detail on its opening at the expense of what follows — and leave out the rest of the work. This summary will be used as a stand-in for that part's text in future queries and analysis," },
            -- A part is short, and under the whole work's words ("comprehensive",
            -- "preserve key details", no length named) a summary of it came back
            -- 36 to 87% as long as the part itself, retold passage by passage
            -- (three models, B928). A run on a part says what a summary's length
            -- is, as a shape a model can check. The whole-work prompt keeps its
            -- words: its result is what other actions read in place of the book,
            -- and the same sentences made that summary a third to a half shorter.
            { whole = "Provide a comprehensive summary capturing the essential content.",
              part = "Provide a summary that captures the essential content." },
            { whole = "so preserve key details, arguments, and structure while being as concise as the content's length and density allow.",
              part = "so keep the main points, the arguments, and the structure. It must be far shorter than the text it summarizes: for a page or two, one short paragraph of a few sentences; for a chapter, a few paragraphs, about a tenth of its length; for a longer part, a smaller share still. Leave out examples, illustrations, and secondary details, and do not retell the text passage by passage." },
        },
        prompt = [[Summarize: "{title}"{author_clause}.{doi_clause}

{full_document_section}

Provide a comprehensive summary capturing the essential content. Cover the entire work evenly from beginning to end — do not front-load detail on early sections at the expense of later ones. This summary will be used as a stand-in for the full text in future queries and analysis, so preserve key details, arguments, and structure while being as concise as the content's length and density allow.]],
        api_params = {
            temperature = 0.4,
        },
        builtin = true,
    },
    -- Extract Key Insights: Actionable takeaways worth remembering
    extract_insights = {
        id = "extract_insights",
        skip_spoiler = true,
        enable_web_search = "automatic",
        doi_web_override = true,
        text = _("Extract Key Insights"),
        about = _("The ideas worth remembering from this text."),
        description = _("Distills the most important takeaways: ideas worth remembering, novel perspectives, actionable conclusions, and connections to broader concepts. Can target a specific section. Result is saved as an artifact."),
        context = "book",
        use_book_text = true,  -- Permission gate (UI: "Allow text extraction")
        use_summary_cache = true,
        source_selection = true,  -- Show source selection popup
        storage_key = "__SKIP__",  -- Result lives in artifact cache, not chat history
        use_response_caching = true,
        section_subject = true,
        part_wording = {
            { whole = "Distill what's most worth taking away from this work.",
              part = "Distill what's most worth taking away from this part of the work." },
        },
        prompt = [[Extract the key insights from: "{title}"{author_clause}.{doi_clause}

{document_context_section}

Distill what's most worth taking away from this work. For each insight:
- State the idea clearly and specifically (not just "discusses X" — what is actually claimed or shown?)
- Why it matters — what makes this insight valuable, surprising, or useful?

Look for:
- Central ideas that define the work
- Perspectives that challenge conventional thinking
- Findings or conclusions with real-world application
- Connections to larger questions or other fields

Adapt to the work — a novel's insights look different from a research paper's or a religious text's. Focus on quality over quantity: fewer sharp insights beat many vague ones.

{conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.5,
        },
        builtin = true,
        in_quick_actions = 7,
    },
    -- Reading Guide: Spoiler-free guide for upcoming content
    reading_guide = {
        id = "reading_guide",
        skip_spoiler = true,
        text = _("Reading Guide"),
        about = _("What to watch for from here on, without spoilers."),
        description = _("A spoiler-free guide to what's ahead: themes developing, questions worth holding, patterns to notice. Uses your reading position to stay safe. Can target a specific section."),
        context = "book",
        use_book_text = true,
        use_summary_cache = true,
        use_reading_progress = true,
        source_selection = true,  -- Unified scope/source popup
        use_response_caching = true,
        storage_key = "__SKIP__",  -- Result lives in artifact cache, not chat history
        -- A run on one section is a guide to that section, for a reader about to
        -- read it: the position lines speak of the section (the section pipeline
        -- would resolve {reading_progress} to 100%). A so-far run keeps the prompt
        -- and gets the reader's real position (Actions.scopedPrompt).
        section_subject = true,
        part_wording = {
            { whole = "I'm at {reading_progress}.", section = "I am about to read this section." },
            { whole = "Based on what I've read so far, help me read more attentively going forward:",
              section = "Help me read this section attentively:" },
            { whole = "CRITICAL: No spoilers beyond {reading_progress}. Guide attention without revealing outcomes.",
              section = "CRITICAL: Do not give away how this section turns out or what it concludes. Guide attention without revealing outcomes." },
        },
        prompt = [[Create a spoiler-free reading guide for what lies ahead in "{title}"{author_clause}.{doi_clause}

I'm at {reading_progress}.

{document_context_section}

Based on what I've read so far, help me read more attentively going forward:

## Threads in Motion
What questions, tensions, or ideas are actively developing at this point? What should I be holding in mind as I continue?

## Patterns Worth Noticing
Are there recurring elements — images, phrases, structural choices, argumentative moves — that are worth paying attention to? Don't reveal where they lead, just point them out.

## Context That Helps
Is there background knowledge — historical, cultural, scientific, philosophical — that would deepen my understanding of what's coming? Things the author may assume the reader knows.

## How to Read This
Any guidance on how to approach the rest — pacing, what to linger on, what benefits rereading, sections that reward close attention?

Adapt to the work's nature:
- Fiction: narrative threads, character dynamics, motifs, tonal shifts
- Non-fiction: argument structure, evidence patterns, conceptual building blocks
- Religious/philosophical: interpretive traditions, key concepts, layers of meaning
- Academic: methodology to watch unfold, theoretical framework being built, prerequisite concepts, how evidence accumulates toward conclusions

CRITICAL: No spoilers beyond {reading_progress}. Guide attention without revealing outcomes.

{conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
    },
    -- Library-aware actions (require enable_library_scanning)
    suggest_from_library = {
        id = "suggest_from_library",
        text = _("Suggest from Library"),
        about = _("What to read next from your own library."),
        description = _("Suggests what to read next from your own library, based on the current book and your reading history."),
        settings = "reading_and_library",
        context = "book",
        skip_domain = true,
        skip_background = true,
        requires = {"library"},
        blocked_hint = _("Set Library Scan to Ask or Allow in Settings → Privacy & Data to use this action."),
        use_library = true,
        use_reading_progress = true,
        template = "suggest_from_library",
        api_params = {
            temperature = 0.7,
        },
        reasoning_config = { default = "off" },
        builtin = true,
        -- (in_reading_features removed)
        in_quick_actions = 11,
    },
    -- Web-enhanced book actions (force web search on)
    book_reviews = {
        id = "book_reviews",
        reasoning_config = "off",  -- Review aggregation doesn't benefit from reasoning
        enable_web_search = true,  -- Force web search even if global setting is off
        text = _("Reviews"),
        about = _("Looks up reviews, awards and controversies on the web."),
        description = _("Searches the web for critical and reader reviews, awards, and any controversy about the work."),
        settings = "web_search_submenu",
        context = "book",
        skip_domain = true,  -- Reviews format is standardized
        prompt = [[Find reviews and reception for "{title}"{author_clause}.{doi_clause}

Search for critical and reader responses, then summarize:

**Critical Reception:** What do professional reviewers and critics say? Key praise and criticism.

**Reader Response:** How do general readers respond? Common likes and dislikes.

**Awards & Recognition:** Notable awards, shortlists, or cultural impact.

**Controversy:** Any notable debates or divisive reactions (if applicable).

Attribute opinions to their sources where possible. Distinguish between critical consensus and minority views.

{spoiler_free_nudge}

{conciseness_nudge} {hallucination_nudge}]],
        api_params = {
            temperature = 0.5,
        },
        builtin = true,
    },
}

-- Built-in actions for library context (multi-book)
Actions.library = {
    compare_books = {
        id = "compare_books",
        text = _("Compare"),
        about = _("How the works you picked differ, and who would like which."),
        description = _("Compares the selected works, focusing on meaningful contrasts: different approaches, unique strengths, and which readers would prefer which."),
        settings = "reading_and_library",
        context = "library",
        requires_selected_books = true,
        template = "compare_books",
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
    },
    common_themes = {
        id = "common_themes",
        text = _("Find Common Themes"),
        about = _("What the works you picked have in common."),
        description = _("Identifies shared themes, intellectual traditions, and deeper patterns across the selected works: beyond surface-level genre labels."),
        settings = "reading_and_library",
        context = "library",
        requires_selected_books = true,
        template = "common_themes",
        api_params = {
            temperature = 0.7,
        },
        builtin = true,
    },
    collection_summary = {
        id = "collection_summary",
        text = _("Analyze Collection"),
        about = _("What the books you picked say about your interests."),
        description = _("Analyzes what the collection reveals about the reader's interests, perspective, and what might be missing for a more complete picture."),
        settings = "reading_and_library",
        context = "library",
        requires_selected_books = true,
        template = "collection_summary",
        api_params = {
            temperature = 0.7,
        },
        builtin = true,
    },
    quick_summaries = {
        id = "quick_summaries",
        reasoning_config = "off",  -- Brief summaries don't benefit from reasoning
        text = _("Quick Summaries"),
        about = _("Two or three sentences on each work you picked."),
        description = _("A brief 2-3 sentence summary of each selected work, focusing on premise and appeal."),
        settings = "reading_and_library",
        context = "library",
        requires_selected_books = true,
        template = "quick_summaries",
        api_params = {
            temperature = 0.5,
        },
        builtin = true,
    },
    reading_order = {
        id = "reading_order",
        text = _("Reading Order"),
        about = _("The best order to read them in."),
        description = _("Suggests an optimal reading order based on conceptual dependencies, difficulty progression, and thematic arc."),
        settings = "reading_and_library",
        context = "library",
        requires_selected_books = true,
        template = "reading_order",
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
    },
    recommend_books = {
        id = "recommend_books",
        text = _("Recommend"),
        about = _("5 to 8 new works that fit the ones you picked."),
        description = _("Recommends 5-8 new works based on the patterns across your selected works: matching the intersection of your interests, not just similarity to one title. When library scanning is enabled, notes which recommendations you already own and prioritizes books you haven't read."),
        settings = "reading_and_library",
        context = "library",
        requires_selected_books = true,
        use_library = true,  -- Optional: includes library data when scanning is enabled (NOT required)
        template = "recommend_books",
        api_params = {
            temperature = 0.8,  -- Higher creativity for discovery
        },
        builtin = true,
    },
    cross_book_notes = {
        id = "cross_book_notes",
        text = _("Analyze Notes"),
        about = _("What your highlights and notes have in common across these books."),
        description = _("Analyzes your highlights, annotations, and notes across the selected books: what patterns emerge in what you mark, what you write, and how your thinking connects across works."),
        settings = "reading_and_library",
        context = "library",
        requires_selected_books = true,
        requires = {"highlights"},
        blocked_hint = _("Set Highlights to Ask or Allow in Settings → Privacy & Data to use this action."),
        use_highlights = true,
        use_annotations = true,
        use_notebook = true,
        template = "cross_book_notes",
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
    },
    -- Scan-based actions (no book selection needed, use full library catalog)
    next_from_library = {
        id = "next_from_library",
        text = _("Next Read"),
        about = _("What to read next from your library."),
        description = _("Suggests what to read next from your library: including books worth revisiting or picking back up. Based on what you've finished recently, what's been sitting unread, and your reading patterns. When advanced stats are enabled, includes engagement context like books you've stalled on or read extensively."),
        settings = "reading_and_library",
        context = "library",
        skip_domain = true,
        use_library = true,
        use_advanced_stats = true,
        requires = {"library"},
        blocked_hint = _("Set Library Scan to Ask or Allow in Settings → Privacy & Data to use this action."),
        template = "next_from_library",
        api_params = {
            temperature = 0.7,
        },
        reasoning_config = { default = "off" },
        builtin = true,
    },
    discover_books = {
        id = "discover_books",
        text = _("Discover New"),
        about = _("New books for you, from what you own and like."),
        description = _("Suggests new books based on your library: identifies your taste from what you own and recommends works you don't have yet, including a few picks outside your comfort zone. When advanced stats are enabled, uses engagement data to better understand your preferences."),
        settings = "reading_and_library",
        context = "library",
        skip_domain = true,
        use_library = true,
        use_advanced_stats = true,
        requires = {"library"},
        blocked_hint = _("Set Library Scan to Ask or Allow in Settings → Privacy & Data to use this action."),
        template = "discover_books",
        api_params = {
            temperature = 0.8,
        },
        builtin = true,
    },
    analyze_library = {
        id = "analyze_library",
        text = _("Analyze Library"),
        about = _("What your library says about your taste: genres, authors, gaps."),
        description = _("Analyzes your library to reveal genres and authors you gravitate toward, completion patterns, and gaps in your collection. When advanced stats are enabled, includes engagement insights like which books you spent the most time on."),
        settings = "reading_and_library",
        context = "library",
        skip_domain = true,
        use_library = true,
        use_advanced_stats = true,
        requires = {"library"},
        blocked_hint = _("Set Library Scan to Ask or Allow in Settings → Privacy & Data to use this action."),
        template = "analyze_library",
        api_params = {
            temperature = 0.6,
        },
        builtin = true,
    },
    -- Challenge My Taste: critiques the reading pattern instead of celebrating it
    challenge_my_taste = {
        id = "challenge_my_taste",
        text = _("Challenge My Taste"),
        about = _("A sharp critic's view of your shelf, with books that would argue with it."),
        description = _("Critiques your reading pattern rather than celebrating it: where your library is one-sided, which voices are missing, and what a sharp critic of your shelf would say: ending with a few books that would argue with it. When advanced stats are enabled, includes engagement patterns."),
        settings = "reading_and_library",
        context = "library",
        skip_domain = true,
        use_library = true,
        use_advanced_stats = true,
        requires = {"library"},
        blocked_hint = _("Set Library Scan to Ask or Allow in Settings → Privacy & Data to use this action."),
        template = "challenge_my_taste",
        api_params = {
            temperature = 0.7,
        },
        builtin = true,
    },
}

-- Built-in actions for general context
Actions.general = {
    image_words = IMAGE_WORDS,
    news_update = {
        id = "news_update",
        reasoning_config = "off",  -- News fetching doesn't benefit from reasoning
        text = _("News Update"),
        about = _("Today's world news from Al Jazeera, with links."),
        description = _("Fetches today's top global news stories from Al Jazeera with headlines, summaries, and links. Uses web search."),
        settings = "web_search_submenu",
        context = "general",
        prompt = [[Get me a brief news update from Al Jazeera's most important stories today.

For each story provide:
- Headline
- 1-2 sentence summary
- Why it matters
- Link to the story on aljazeera.com

Focus on the top 3-5 most significant global news stories. Keep it concise and factual. Do not use emojis.]],
        enable_web_search = true,  -- Force web search even if global setting is off
        skip_domain = true,  -- News doesn't need domain context
        api_params = {
            temperature = 0.3,  -- Low temp for factual reporting
        },
        builtin = true,
        in_gesture_menu = true,  -- Available in gesture menu by default
    },
}

-- Special actions (context-specific overrides)
Actions.special = {
    translate = {
        id = "translate",
        -- Translate/dictionary family: spoiler posture is structurally irrelevant (§3)
        skip_spoiler = true,
        enable_web_search = false,
        text = _("Translate"),
        about = _("Translates what you selected into your translation language."),
        description = _("Translates the selected text into your configured translation language. This action also controls the Translate Current Page function."),
        settings = "translate_settings",
        context = "highlight",  -- Only for highlighted text
        behavior_variant = "translator_direct",  -- Use built-in translation behavior
        in_highlight_menu = 2,  -- Default in highlight menu (after the model button)
        prompt = "Translate this to {translation_language}: {highlighted_text}",
        include_book_context = false,
        reasoning_config = "off",  -- Translations don't benefit from reasoning
        skip_language_instruction = true,  -- Target language already in prompt
        skip_domain = true,  -- Domain context not relevant for translations
        skip_background = true,
        model_tier = "fast",  -- 18e speed hint ("fast" not "fastest": ultrafast-class quality drop is visible on translation)
        translate_view = true,  -- Use special translate view
        picture_not_kept = true,
        api_params = {
            temperature = 0.3,  -- Very deterministic for translations
        },
        builtin = true,
    },
    -- The words of a picture of the page (B085: Select from Page Image), where
    -- KOReader has none to select: a scan, a page with broken text, a figure
    read_as_text = {
        id = "read_as_text",
        skip_spoiler = true,
        enable_web_search = false,
        text = _("Read as Text"),
        about = _("Writes out the printed words of what you picked on the page."),
        description = _("Writes out the words of what you picked on the page, as they are printed. For a scanned page, or for text that cannot be selected."),
        context = "highlight",
        picture_only = true,
        picture_not_kept = true,
        passage_as_text = true,
        no_duplicate = true,
        behavior_variant = "none",  -- The prompt says all there is to do
        -- (What it says of margins, raised numbers and vowel signs is measured: without it
        -- a note in the margin was left out and footnote numbers came as formulas, B1119)
        prompt = [[Write out the text of {highlighted_text} exactly as it is printed.

- Keep its words, spelling, punctuation and language. Translate, correct and explain nothing.
- Keep the paragraphs apart and join the lines inside a paragraph (the lines of a poem stay lines). A word that is split at the end of a line is one word again.
- Keep headings, lists, bold and italics as Markdown. Write a table as a Markdown table and a formula in LaTeX.
- Leave nothing of it out: a note in the margin and a note under the text each get a paragraph of their own.
- A raised number stays where it stands, as a raised digit (¹, ²), never as a formula.
- Write a vowel sign or an accent only where one is printed. Where the print leaves it out, leave it out too.
- Write [?] for what cannot be read.

Write the text alone, with nothing before it and nothing after it.]],
        include_book_context = false,
        use_surrounding_context = false,
        reasoning_config = "off",
        skip_language_instruction = true,  -- The text stays in its own language
        skip_domain = true,
        skip_background = true,
        api_params = {
            temperature = 0.2,
        },
        builtin = true,
    },
    -- A chart, a table, a diagram, a map (B1042). The wording is measured: eight models
    -- told 90 of 100 expected facts of a chart and a table with it, 68 with Explain's
    -- (docs/vision_plan.md 16.3; tests/model_audit.lua --vision --pages asks again)
    explain_figure = {
        id = "explain_figure",
        enable_web_search = false,
        accept_quick_answer = true,
        text = _("Explain Figure"),
        about = _("Explains the chart, table or map you picked on the page."),
        description = _("Explains a chart, a table, a diagram or a map you picked on the page: what it shows, what can be read off it and what to take from it."),
        context = "highlight",
        picture_only = true,
        no_duplicate = true,
        prompt = [[Explain the figure in {highlighted_text}.

- Say first, in one sentence, what it shows.
- Then what can be read off it. A chart: what its axes and lines stand for, what they do, and the numbers that matter. A table: what its rows and columns compare, and which cells stand out. A diagram, a map or a drawing: its parts and how they belong together.
- Then what the reader should take from it.

Name only what can be seen in it. Be direct and concise.]],
        include_book_context = true,
        api_params = {
            temperature = 0.5,
        },
        builtin = true,
    },
    quick_define = {
        id = "quick_define",
        dictionary_action = true,
        skip_spoiler = true,
        enable_web_search = false,
        text = _("Quick Define"),
        about = _("The word's meaning in one line."),
        description = _("A brief, one-line dictionary definition of the selected word in your dictionary language."),
        settings = "dictionary_settings",
        context = "highlight",  -- Only for highlighted text
        behavior_variant = "dictionary_direct",  -- Use built-in dictionary behavior
        use_surrounding_context = false,  -- {context_section} channel already carries the passage
        in_dictionary_popup = 2,  -- Default order in dictionary popup
        in_highlight_menu = 6,
        prompt = [[Define "{highlighted_text}"

Write entirely in {dictionary_language}. Only the headword stays in original language.

**{highlighted_text}**, part of speech — definition

{context_section}

One line only. No etymology, no synonyms. No headers.]],
        include_book_context = false,  -- Word definitions don't typically need book metadata
        reasoning_config = "off",  -- Dictionary lookups don't benefit from reasoning
        skip_language_instruction = true,  -- Target language already in prompt
        skip_domain = true,  -- Domain context not relevant for dictionary lookups
        skip_background = true,
        model_tier = "fast",  -- 18e speed hint
        compact_view = true,  -- Always use compact dictionary view
        minimal_buttons = true,  -- Use dictionary-specific buttons
        -- storage_key set dynamically based on dictionary_disable_auto_save setting
        api_params = {
            temperature = 0.3,  -- Deterministic for definitions
        },
        builtin = true,
    },
    dictionary = {
        id = "dictionary",
        dictionary_action = true,
        skip_spoiler = true,
        enable_web_search = false,
        text = _("Dictionary"),
        about = _("A full dictionary entry: sound, meanings, origin, synonyms."),
        description = _("Full dictionary entry with pronunciation, definitions, etymology, and synonyms."),
        settings = "dictionary_settings",
        context = "highlight",  -- Only for highlighted text
        behavior_variant = "dictionary_direct",  -- Use built-in dictionary behavior
        use_surrounding_context = false,  -- {context_section} channel already carries the passage
        in_dictionary_popup = 1,  -- Default order in dictionary popup
        in_highlight_menu = 7,
        prompt = [[Dictionary entry for "{highlighted_text}"

Write entirely in {dictionary_language}. Only the headword, lemma, and synonyms stay in original language.

**{highlighted_text}** /IPA/ part of speech of **lemma**
Definition(s), numbered if multiple
Etymology (brief)
Synonyms

{context_section}

All labels and explanations in {dictionary_language}. Inline bold labels, no headers. Concise.]],
        include_book_context = false,  -- Word definitions don't typically need book metadata
        reasoning_config = "off",  -- Dictionary lookups don't benefit from reasoning
        skip_language_instruction = true,  -- Target language already in prompt
        skip_domain = true,  -- Domain context not relevant for dictionary lookups
        skip_background = true,
        compact_view = true,  -- Always use compact dictionary view
        minimal_buttons = true,  -- Use dictionary-specific buttons
        -- storage_key set dynamically based on dictionary_disable_auto_save setting
        api_params = {
            temperature = 0.3,  -- Deterministic for definitions
        },
        builtin = true,
    },
    dictionary_deep = {
        id = "dictionary_deep",
        dictionary_action = true,
        skip_spoiler = true,
        text = _("Deep Analysis"),
        about = _("Where the word comes from: its roots, its family, its relatives in other languages."),
        description = _("Deep linguistic analysis covering morphology, word family, etymology, cognates, and cross-language borrowings. Adapts to the word's language family (Semitic roots, Indo-European stems, etc.)."),
        settings = "dictionary_settings",
        context = "highlight",  -- Only for highlighted text
        behavior_variant = "dictionary_detailed",  -- Use built-in detailed dictionary behavior
        use_surrounding_context = false,  -- {context_section} channel already carries the passage
        dictionary_view = true,  -- Full-size dictionary view (more room for detailed analysis)
        minimal_buttons = true,  -- Dictionary button set
        in_dictionary_popup = 3,  -- Default order in dictionary popup
        prompt = [[Deep analysis of "{highlighted_text}":

**{highlighted_text}** /IPA/ — _part of speech_ of **lemma**

**Morphology:** Use labeled bullet points:
- Root, pattern/wazn, verb form (Semitic) | stem, affixes, compounds (IE) | what's morphologically salient
- Plural forms, irregular inflection, notable morphophonological processes

**Word Family:** Bulleted list of key derived forms from the same root/stem — show form, gloss, and how derivation shifts meaning

**Etymology:** Origin → transmission path → semantic shifts. Then bullet cognates by language. Do not narrate — use concise chains and labeled points.

{context_section}

When context is provided, note how this specific form or sense fits the passage, but still analyze the lemma comprehensively. Flag homographs or polysemy when relevant.

Format: bold labels, bullet points and labeled fields within sections — not prose paragraphs. Dense and scannable. Non-Latin script: use complete words only, never isolated letters or characters mixed with operators (+, →, =) on the same line — use transliteration for structural breakdowns. Write in {dictionary_language}. Headwords, lemmas, and cognates stay in original script. {hallucination_nudge}]],
        include_book_context = false,
        reasoning_config = "off",  -- Structured lookups don't benefit from reasoning
        skip_language_instruction = true,
        skip_domain = true,  -- Domain context not relevant for dictionary lookups
        skip_background = true,
        -- storage_key set dynamically based on dictionary_disable_auto_save setting
        api_params = {
            temperature = 0.4,
        },
        builtin = true,
    },
}

-- Get all actions for a specific context
-- @param context: "highlight", "book", "library", "general"
-- @return table: Array of action definitions
function Actions.getForContext(context)
    local result = {}

    -- Get context-specific actions
    local context_actions = Actions[context] or {}
    for _idx,action in pairs(context_actions) do
        table.insert(result, action)
    end

    -- Add special actions that apply to this context
    for _idx,action in pairs(Actions.special) do
        if action.context == context or
           (action.context == "both" and (context == "highlight" or context == "book")) then
            table.insert(result, action)
        end
    end

    -- Sort alphabetically by action text for predictable ordering
    table.sort(result, function(a, b)
        return (a.text or "") < (b.text or "")
    end)

    return result
end

-- ============================================================
-- Where in the work something stands
-- ============================================================

--- What the text of the work says of its own place when an action reads it (ContextExtractor:_marksFor).
--- THE list of who has what:
---   "answer"    every action whose answer is there to be read, the reader's own too: page numbers, or
---               chapters where the document has none that stay, and a line that asks for the place of what
---               the answer quotes. A message typed with a part of the text has the same (BookPart.read)
---   "chapters"  X-Ray and Recap (text_places)
---   nil         an action that reads none of the text, and the quiz (text_places = "none"). No text that
---               is translated, quoted, searched, counted or drawn from has any either: whoever reads it for
---               that asks for none
--- @return string|nil
function Actions.textPlaces(action)
    if not (type(action) == "table" and action.use_book_text) then return nil end
    local places = action.text_places or "answer"
    return places ~= "none" and places or nil
end

-- ============================================================
-- A run on part of the work
-- ============================================================
-- An action's prompt speaks of the whole work ("Summarize: <title>", "Cover the
-- entire work evenly"). A run on one section, or on the part read so far, put a
-- line in front of it ("Focus your analysis on this section only") and left
-- those sentences standing, so one request asked for both (B741).
-- Actions.scopedPrompt(action, scope) is the prompt such a run sends:
--   * section_subject (action field): the prompt's first "{title}"{author_clause}
--     is what the action works on, so a run on a section names the section there;
--   * part_wording (action field): the sentences that speak of the whole work,
--     each with what a run on a part says instead: { whole = "...", part = "..." },
--     or `section` / `so_far` in place of `part` for one kind of run alone;
--   * {reading_progress} is the reader's real position in a so-far run (the
--     section pipeline resolves it to 100%);
--   * a section's pages, KOReader's count of them, are named only for an action
--     whose text does not say itself which page it is on (Actions.textPlaces).
-- A prompt without the fields (a custom action, or a built-in whose prompt the
-- reader rewrote and whose words are gone) keeps the line in front of it and
-- changes in nothing else. Pure: the action is not touched.
-- scope = { kind = "section", label, pages }                 a named section or a range
--       | { kind = "so_far", position, label }               the start to the reader's position
--       | { kind = "section_so_far", section, position }     a section's start to the position
-- The so-far lines hold in both source modes: with extracted text (it ends at
-- the position) and from the model's own knowledge (an instruction boundary).
-- The position is the reading percentage alone: a contents title is ambiguous
-- (the deepest heading, or its parent on a shared page) and differs by edition.
local SCOPE_SUBJECT = '"{title}"{author_clause}'
local SCOPE_BOUNDARY = "Cover only material up to this point — do not use, reference, or reveal anything beyond it (no later events, results, or conclusions).\n\n"

local function replaceFirstPlain(text, old, new)
    local s, e = text:find(old, 1, true)
    if not s then return text, false end
    return text:sub(1, s - 1) .. new .. text:sub(e + 1), true
end

function Actions.scopedPrompt(action, scope)
    local prompt = type(action) == "table" and action.prompt or nil
    if type(prompt) ~= "string" or type(scope) ~= "table" then return prompt end
    local so_far = scope.kind == "so_far" or scope.kind == "section_so_far"

    if type(action.part_wording) == "table" then
        for _idx, pair in ipairs(action.part_wording) do
            local new = pair.part
            if so_far and pair.so_far ~= nil then
                new = pair.so_far
            elseif not so_far and pair.section ~= nil then
                new = pair.section
            end
            if type(pair.whole) == "string" and type(new) == "string" then
                prompt = replaceFirstPlain(prompt, pair.whole, new)
            end
        end
    end

    local lead
    if scope.kind == "so_far" then
        -- (a scope that names no place: a run whose position may not go, B941)
        local at = tostring(scope.position or scope.label or "")
        lead = string.format('This concerns %s only up to the reader\'s current position%s.\n',
            SCOPE_SUBJECT, at ~= "" and (" (" .. at .. ")") or "") .. SCOPE_BOUNDARY
    elseif scope.kind == "section_so_far" then
        lead = string.format('This concerns the section "%s" of %s, and only up to the reader\'s current position (%s of the whole work).\n',
            tostring(scope.section or ""), SCOPE_SUBJECT, tostring(scope.position or "")) .. SCOPE_BOUNDARY
    else
        local label = tostring(scope.label or "")
        local pages = Actions.textPlaces(action) ~= "answer" and type(scope.pages) == "string"
            and scope.pages ~= "" and scope.pages or nil
        local named = false
        if action.section_subject then
            local section = pages
                and string.format('the section "%s" (%s) of %s', label, pages, SCOPE_SUBJECT)
                or string.format('the section "%s" of %s', label, SCOPE_SUBJECT)
            prompt, named = replaceFirstPlain(prompt, SCOPE_SUBJECT, section)
        end
        if named then
            lead = "This request is about one section of a longer work, not the whole work.\n\n"
        else
            lead = string.format('This is a section of %s.\nSection: "%s"%s\nFocus your analysis on this section only.\n\n',
                SCOPE_SUBJECT, label, pages and (" (" .. pages .. ")") or "")
        end
    end

    if so_far and scope.position then
        -- A function, not a string: a percent sign in a replacement string is
        -- gsub's own escape
        local position = tostring(scope.position)
        prompt = prompt:gsub("{reading_progress}", function() return position end)
    end
    return lead .. prompt
end

-- ============================================================
-- A saved result brought up to date by a prompt of the reader's
-- ============================================================
-- The built-ins whose result grows with the reading ship a second text for it
-- (update_prompt: the result so far, what is new, how to join them). Where the
-- reader wrote the prompt anew, that text would bring back the shipped form at
-- the next update, so theirs is asked once more, over the same two things. The
-- book's text goes along as what is new alone: its placeholders are taken out
-- of the prompt, the whole of it would be sent again.
local TEXT_OF_THE_WORK = {
    "{book_text_section}", "{book_text}", "{full_document_section}", "{full_document}",
    "{document_context_section}", "{text_fallback_nudge}",
}
local UPDATE_AROUND = { [[Bring an earlier answer about "{title}"{author_clause} up to date.{doi_clause}

The earlier answer (written at {cached_progress}):
{cached_result}

{incremental_book_text_section}

The instructions for the answer stand between the two lines. Follow them now for everything up to {reading_progress}:
----------
]], [[

----------

What came before {cached_progress} you have in the earlier answer: keep what still matters of it, shorter where the new part needs the room. What came since is in the new content above; where there is none, use what you know of that part. The earlier answer may have been written by other instructions: where its form differs, the ones above count. Write the whole answer anew, as one piece: no list of changes, no word about an earlier answer. Take in nothing from beyond {reading_progress}.]] }

--- The prompt that brings a result up to date which `text`, a prompt of the
--- reader's, had made. Pure.
function Actions.updateAround(text)
    for _idx, placeholder in ipairs(TEXT_OF_THE_WORK) do
        local found = true
        while found do text, found = replaceFirstPlain(text, placeholder, "") end
    end
    text = text:gsub("\n%s*\n%s*\n", "\n\n"):match("^%s*(.-)%s*$")
    return UPDATE_AROUND[1] .. text .. UPDATE_AROUND[2]
end

-- Get a specific action by ID
-- @param action_id: The action's unique identifier
-- @return table or nil: Action definition if found
function Actions.getById(action_id)
    -- Search all context tables using Constants for context names
    local context_tables = {
        Actions[Constants.CONTEXTS.HIGHLIGHT],
        Actions[Constants.CONTEXTS.BOOK],
        Actions[Constants.CONTEXTS.LIBRARY],
        Actions[Constants.CONTEXTS.GENERAL],
        Actions.special
    }
    for _idx, context_table in pairs(context_tables) do
        if context_table[action_id] then
            return context_table[action_id]
        end
    end
    return nil
end

-- Get all built-in actions grouped by context
-- @return table: { highlight = {...}, book = {...}, library = {...}, general = {...} }
function Actions.getAllBuiltin()
    return {
        highlight = Actions.highlight,
        book = Actions.book,
        library = Actions.library,
        general = Actions.general,
        special = Actions.special,
    }
end

-- Determine if an action requires an open book (dynamically inferred)
-- Returns true if action uses any data that requires reading mode
-- Uses centralized OPEN_BOOK_FLAGS list for consistency
-- @param action: Action definition
-- @return boolean: true if action requires an open book
function Actions.requiresOpenBook(action)
    if not action then return false end

    -- Explicit flag takes precedence
    if action.requires_open_book then
        return true
    end

    -- source_selection forces open-book (scope picker needs live document)
    if action.source_selection then
        return true
    end

    -- Check LIVE flags (always require open book)
    -- Exception: library-context actions use use_reading_stats for stats DB queries,
    -- not live document access, so it doesn't require an open book for them.
    for _idx, flag in ipairs(Actions.LIVE_BOOK_FLAGS) do
        if action[flag] then
            if not (flag == "use_reading_stats" and action.context == "library") then
                return true
            end
        end
    end

    -- SIDECAR flags (use_highlights, use_annotations, use_notebook) do NOT
    -- require an open book — they can be read from DocSettings on disk.
    -- use_reading_progress also has sidecar fallback.

    return false
end

-- Infer open book flags from prompt/template text
-- Scans for placeholders that require reading mode and returns the flags to set
-- @param prompt_text: The action's prompt or template text
-- @return table: Map of flag_name -> true for inferred flags (empty if none)
function Actions.inferOpenBookFlags(prompt_text)
    if not prompt_text or prompt_text == "" then
        return {}
    end

    local inferred_flags = {}

    -- Scan for all known placeholders
    for placeholder, flag in pairs(Actions.PLACEHOLDER_TO_FLAG) do
        if prompt_text:find(placeholder, 1, true) then -- plain string match
            inferred_flags[flag] = true
        end
    end

    -- Cascade: annotations imply highlights (you can't have notes without highlighted text)
    if inferred_flags["use_annotations"] then
        inferred_flags["use_highlights"] = true
    end
    -- and the reading habits are read from the library's books
    if inferred_flags["use_advanced_stats"] then
        inferred_flags["use_library"] = true
    end

    return inferred_flags
end

--- What of the book's text a prompt has a place for: the text itself, the
--- passages a search of it finds, the saved summary in its stead. What an
--- action may take is its flags' (ActionService.textSources has both).
--- @param prompt_text string|nil nil = not known: a place for each
--- @return table { text, search, summary = boolean }
function Actions.placesForText(prompt_text)
    if prompt_text == nil then return { text = true, search = true, summary = true } end
    local function has(name) return prompt_text:find(name, 1, true) ~= nil end
    local picked = has("{document_context_section}")
    local whole = picked or has("{full_document")
    return {
        text = whole or has("{book_text") or has("{incremental_book_text"),
        search = whole,
        summary = picked or has("{summary_cache"),
    }
end

--- A prompt with the place that takes whatever is picked of the book's text (the
--- text, the passages a search finds, a saved summary): in the stead of one for
--- the text alone, else at its end.
--- @return string prompt
--- @return string|nil replaced the placeholder it took the place of
function Actions.withPlaceForText(prompt_text)
    for _idx, old in ipairs({ "{full_document_section}", "{full_document}", "{book_text_section}", "{book_text}",
            "{incremental_book_text_section}", "{incremental_book_text}" }) do
        local from, to = prompt_text:find(old, 1, true)
        if from then
            return prompt_text:sub(1, from - 1) .. "{document_context_section}" .. prompt_text:sub(to + 1), old
        end
    end
    return (prompt_text:gsub("%s+$", "")) .. "\n\n{document_context_section}"
end

-- Check if an action's requirements are met
-- @param action: Action definition
-- @param metadata: Available metadata (title, author, has_open_book, etc.)
--   - has_open_book: nil = don't filter (management mode), false = filter, true = show all
-- @return boolean: true if requirements are met
function Actions.checkRequirements(action, metadata)
    metadata = metadata or {}

    -- Check if action requires an open book (for reading data access)
    -- Uses dynamic inference from flags, not just explicit requires_open_book
    -- Only filter when has_open_book is explicitly false (not nil - nil means management mode)
    if Actions.requiresOpenBook(action) and metadata.has_open_book == false then
        return false
    end

    return true
end

-- Get API parameters for an action, with defaults
-- @param action: Action definition
-- @param defaults: Default API parameters
-- @return table: Merged API parameters
function Actions.getApiParams(action, defaults)
    defaults = defaults or {}
    local params = {}

    -- Start with defaults
    for k, v in pairs(defaults) do
        params[k] = v
    end

    -- Override with action-specific params
    if action and action.api_params then
        for k, v in pairs(action.api_params) do
            params[k] = v
        end
    end

    return params
end

return Actions
