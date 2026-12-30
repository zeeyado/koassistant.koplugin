# KOAssistant Test Suite

Standalone test framework for testing KOAssistant without running KOReader's GUI.

## Important: Run from a KOReader Installation

The test suite must run from within a **KOReader installation** where KOAssistant is installed. This is because:

- **API keys** are read from your KOAssistant settings (`koassistant_settings.lua`) or `apikeys.lua`
- **Domains and behaviors** are loaded from your `domains/` and `behaviors/` folders
- **Settings** (language, temperature, behavior) sync from your actual configuration

### KOReader Plugin Paths by Platform

| Platform | Path |
|----------|------|
| **Kobo** | `/mnt/onboard/.adds/koreader/plugins/koassistant.koplugin/` |
| **Kindle** | `/mnt/us/koreader/plugins/koassistant.koplugin/` |
| **Android** | `/sdcard/koreader/plugins/koassistant.koplugin/` |
| **macOS** | `~/Library/Application Support/koreader/plugins/koassistant.koplugin/` |
| **Linux** | `~/.config/koreader/plugins/koassistant.koplugin/` |
| **Windows** | `%APPDATA%\koreader\plugins\koassistant.koplugin\` |

### First-Time Setup

> **Note:** The `tests/` directory is excluded from release zips to keep downloads small. To run tests, you need to **clone the repository** from GitHub:
> ```bash
> git clone https://github.com/zeeyado/koassistant.koplugin.git
> ```
> Then copy or symlink the cloned folder to your KOReader plugins directory.

1. **Install KOReader** on your computer (download from [koreader.rocks](https://koreader.rocks))
2. **Clone KOAssistant** from GitHub (release zips don't include tests)
3. **Copy to plugins folder** or create a symlink
4. **Launch KOReader once** to create the settings file
5. **Add your API keys** via Settings → Model & Keys → Providers & Keys → Add Provider… (or create `apikeys.lua`)
6. **Run tests** from the plugin directory

**Pro tip:** If you already have KOAssistant configured on your e-reader, use [Backups and Updates](https://github.com/zeeyado/koassistant.koplugin/wiki/Backups-and-Updates) to export your settings and import them on your computer.

## Quick Start

```bash
# Navigate to your KOAssistant plugin directory (see paths above)
cd ~/Library/Application\ Support/koreader/plugins/koassistant.koplugin  # macOS
cd ~/.config/koreader/plugins/koassistant.koplugin                       # Linux

# Run unit tests (fast, no API calls)
lua tests/run_tests.lua --unit

# Run provider connectivity tests
lua tests/run_tests.lua

# Validate all models (detects constraints, ~1 token per model)
lua tests/run_tests.lua --models

# Test reasoning/thinking across providers
lua tests/run_tests.lua --reasoning

# Inspect request structure
lua tests/inspect.lua anthropic

# Start web UI for interactive testing
lua tests/inspect.lua --web
```

## Tools

### Test Runner (`run_tests.lua`)

Runs automated tests against providers.

```bash
# Unit tests only (no API calls)
lua tests/run_tests.lua --unit

# Basic connectivity for all providers
lua tests/run_tests.lua

# Single provider
lua tests/run_tests.lua anthropic

# Comprehensive tests (behaviors, temps, domains)
lua tests/run_tests.lua anthropic --full

# Validate ALL models for a provider (minimal cost)
lua tests/run_tests.lua --models openai

# Validate all models across all providers
lua tests/run_tests.lua --models

# Verbose output
lua tests/run_tests.lua -v
```

### Model Audit & Capability Probe (`model_audit.lua`)

Discovery + empirical probing for model updates (agenda item 20). Fetches each
keyed provider's live model list, diffs it against `koassistant/request/model_lists.lua`
(noise-filtered, snapshots/`-latest` aliases collapsed), then probes chosen
models for the facts `/models` never reports — temperature acceptance, reasoning
default, effort ladder, disable support, output ceiling, tools — and emits DRAFT
`koassistant/request/model_constraints.lua` stanzas annotated against the current resolution layer.
Never auto-applies anything; tier placement stays human.

**One judge, the app's.** What this tool finds out about a model goes into our tables;
what a reader's own model can do is found out by the app's Test Model. The two must
not part, so the tool reads with the app's functions (what an answer shows of
reasoning, an error body's sentence, a refused length), prints a refusal only it
understands whole, for the app to learn, and ends each battery in OpenAI's format with
the app's own test of the same model: where the two part, the draft says so in red.

```bash
eval "$(luarocks --lua-version 5.5 path)"   # required first: real HTTP + dkjson

# Discovery diff (list GETs only, no generation cost)
lua tests/model_audit.lua
lua tests/model_audit.lua anthropic gemini

# Probe battery on one model (20 to 30 live micro-requests, and in OpenAI's format the
# app's own test of it after them, 11 to 20 more: fractions of a cent)
lua tests/model_audit.lua --probe anthropic claude-opus-5

# Probe everything the diff found (capped at 10 per run)
lua tests/model_audit.lua --probe-new

# Key health: one request per keyed provider on its default model (cents)
lua tests/model_audit.lua --keys

# Drift sweep over the curated models (2-3 requests each); --ceilings adds the
# output-limit leg and prints draft lines for models with no limit on record
lua tests/model_audit.lua --recheck mistral --ceilings

# Which models read a picture: the plugin's table against every provider's list
# that states it (free), and what the run below would cost. --send asks each
# listed model about one small invented picture, inside the budget in dollars
lua tests/model_audit.lua --vision
lua tests/model_audit.lua --vision openai gemini --send --budget 1

# The app's own Test Model on models we know, with all we know of them hidden, and
# what it found against our tables. Without --send: what it would cost. --keep keeps
# the answers for tests/unit/test_blind_probe.lua, which asks them again for nothing:
# run it so for each new kind of model or server, and after a change to what is asked
lua tests/model_audit.lua --blind
lua tests/model_audit.lua --blind --models groq/openai/gpt-oss-120b --send --keep

lua tests/model_audit.lua --verbose   # full error bodies + ignored-id lists
```

OpenRouter runs in marketplace mode (verifies curated ids exist + cross-checks
their `supported_parameters` against our resolution instead of listing hundreds
of "new" backends). A full discovery run also lists where a vendor's new model is
served on a gateway we do not curate it on, and OpenRouter's recent releases that
no list carries. Every run that sends requests ends with SPEND: the tokens each
reply reported, per provider, and an estimate at OpenRouter's list prices. Pure
helpers are unit-tested in `tests/unit/test_model_audit.lua` and, for `--vision`
(its engine is `tests/lib/vision_probe.lua`), `tests/unit/test_vision_probe.lua`;
for `--blind` (`tests/lib/blind_probe.lua`), `tests/unit/test_blind_probe.lua`. A whole
battery in OpenAI's format and a blind run are also run there against a made-up server
(`tests/lib/made_up_provider.lua`); the other batteries are live-only.

### Request Inspector (`inspect.lua`)

Visualize exactly what requests are sent to each provider.

```bash
# Inspect single provider
lua tests/inspect.lua anthropic
lua tests/inspect.lua openai --behavior full

# Compare providers side-by-side
lua tests/inspect.lua --compare anthropic openai gemini

# Export as JSON
lua tests/inspect.lua --export anthropic > request.json

# List providers and presets
lua tests/inspect.lua --list

# Use presets
lua tests/inspect.lua anthropic --preset thinking
lua tests/inspect.lua anthropic --preset domain

# Custom options
lua tests/inspect.lua anthropic --behavior minimal --temp 0.5
lua tests/inspect.lua anthropic --languages "English, Spanish"
lua tests/inspect.lua anthropic --thinking 8192
```

**Presets:** `minimal`, `full`, `domain`, `thinking`, `multilingual`, `custom`

### Web UI (`inspect.lua --web`)

Interactive browser-based request inspector.

```bash
# Start web server (default port 8080)
lua tests/inspect.lua --web

# Custom port
lua tests/inspect.lua --web --port 3000

# Then open http://localhost:8080
```

**Features:**
- Live request building (no API calls needed)
- **Send Request** to actually call provider APIs
- Provider/model selection for every built-in provider
- Behavior toggles, temperature slider, **max tokens slider**
- **Domain loading** from your actual `domains/` folder
- **Action loading** from `koassistant/prompts/actions.lua` + custom actions from settings
- **Ask action** available in all contexts (like plugin)
- **Settings sync** from your `koassistant_settings.lua` (languages, behavior, temperature)
- **Context simulation** (highlight text, book title/author, multi-book)
- Language settings with translation target dropdown
- Extended thinking configuration (Anthropic, OpenAI, Gemini)
- Syntax-highlighted JSON output with **per-box copy buttons**
- **Expandable editor** with placeholder insertion for action prompts
- **Chat tab** with conversation view (matches plugin - no system shown)
- **Multi-turn chat** with reply input (Enter key or Reply button)
- **Response tab** shows raw API response, metadata (status, timing) shown separately
- **Auto-scroll** chat to bottom on new messages
- **Reset button** to restore defaults
- Dark mode support

## Test Categories

### Unit Tests (no API calls)

Located in `tests/unit/`. `lua tests/run_tests.lua --unit` prints a summary for each file and, last, how many files it ran; its exit code decides (there is no count of all checks).

**Contract every test file must follow:** end with `return TestRunner.failed == 0` (or return a `runAll` table). A file that returns nothing fails.

**No file depends on the ones before it.** All files run in one process, and before each one the runner puts back what stood when it began: the globals, `package.loaded` and `package.preload`, and one level deep every module that was loaded then. What a test changes deeper inside a shared table it puts back itself.

**Several runs at once can share the files,** each taking the next one nobody has taken, which is quicker on a machine with several cores:

```bash
share=$(mktemp -d); mkdir "$share/todo" "$share/taken"
for t in tests/unit/*.lua; do : > "$share/todo/$(basename "$t" .lua)"; done
for n in 1 2 3 4; do lua tests/run_tests.lua --unit "--share=$share" > "$share/run$n.txt" & done; wait
grep 'Unit test files run' "$share"/run*.txt   # together: all there are
```

**Running a single file:** there is no filter flag; run directly from the repo root: `lua tests/unit/test_xray_parser.lua`.

**Two rules for a test that touches the machine** (several sessions run this suite on one machine at the same time): it never reads the developer's keys file (in every unit test the stand-ins answer `require("apikeys")` with an empty table, for the whole suite and for a file run on its own; a test that needs keys puts its own table in `package.loaded["apikeys"]` and puts back what was there), and it names its scratch folder per run (`"/tmp/koassistant_<what>_test_" .. os.time() .. "_" .. math.random(100000)`), never one fixed name: with a fixed one, a run removes the files of another.

What they pin, file by file (newer files are not all in this list):

- `test_action_cache_parity.lua` - ActionCache `set()` / `saveCache()` / `loadCache()` field parity through a real disk round-trip
- `test_action_display_text.lua` - `ActionService.getActionDisplayText`: the badge text on action buttons
- `test_action_hold.lua` - the shared action hold menu: row plan per source/surface, one membership pair per surface, real action_service method names
- `test_action_service.lua` - pure ActionService helpers: copyAction, getApiParams, custom-action flag migration, duplicate naming
- `test_actions.lua` - placeholder gating, flag cascading, `DOUBLE_GATED_FLAGS`, `inferOpenBookFlags()`
- `test_anthropic_tools_request.lua` - Anthropic tool declarations and replay, through the handler's real `buildRequestBody`
- `test_api_keys.lua` - multi-key resolution: listApiKeys / getApiKey / keyFingerprint over every store shape, GUI-before-file order, stale-selection fallback
- `test_artifact_writeback.lua` - the shared write-back primitive: metadata reconciliation, coverage/gaps, commitXray/applyXray round-trips, the never-archive-a-rung rule
- `test_attachments.lua` - Attach chip engine: per-type budgets, staging list, builders, wire framing
- `test_auto_update.lua` - auto-update helpers (verify, preserve, restore) against real temp directories
- `test_backup_roundtrip.lua` - the real BackupManager backing up and restoring end to end in a temp filesystem
- `test_restore_safety.lua` - what a restore must never do to a reader's data: a full card, a card that is gone, KOReader closed halfway
- `test_cloud_backup.lua` - backups in the cloud folder and the automatic backup: names, downloads, what waits, when one is due, which ones stay
- `test_book_groups.lua` - book-groups store: CRUD, manual ordering, move re-keying policy, merge-candidate order
- `test_book_language_answers.lua` - Answer in the Book's Language: book-language codes and names, the precedence over the primary, the book's language read live or from what KOReader keeps for a closed book, the request bake and the dispatch's {response_language} naming the same language
- `test_book_picker.lua` - the book picker's pure ordering helpers (the picker hands callers a set; order must be imposed)
- `test_book_settings.lua` - per-book resolvers and overrides: AI title/author, book-info level, spoiler, quiz, language, tools posture, sidecar key count
- `test_book_store.lua` - Track 37: the sidecar facade, per-book store, chats file, `migrateBook` / `ensureMigrated` / `migrateAll`
- `test_book_tool_runner.lua` - the book tool runner: interactive loop, gather mode, spoiler clamping of the reading scope
- `test_book_tools.lua` - the `toc` / `search_text` / `read_around` tool implementations
- `test_chapter_presets.lua` - chapter scope presets: availability matrix, spoiler clamp, agreement with the quiz chapter resolution
- `test_chat_persistence.lua` - chat save/load round-trips, tags, renames, and full-replacement saves
- `test_chip_scope.lua` - the Scope chip's range resolution (kind x spoiler x position)
- `test_commit_hook.lua` - `hooks/pre-commit` is tracked as an executable file: git skips a hook that is not, and a commit then passes unchecked
- `test_constants.lua` - context lists, expansion, validation, GitHub URLs
- `test_constraint_utils.lua` - the test-side constraint wrapper delegates to the plugin's own constraints
- `test_context_routing.lua` - actions belong to the right context, input-dialog defaults are valid, library stays isolated
- `test_context_windows.lua` - `ModelConstraints.checkContextWindow`, the model-aware extraction pre-check
- `test_custom_openai_reasoning.lua` - custom-provider reasoning wire translation in `customizeRequestBody`
- `test_dict_buttons.lua` - dictionary-popup button specs: ids, ordering, row groups, visibility gating
- `test_dispatch_sizing.lua` - `ModelConstraints.dispatchModel` is the one model id a request is keyed under (includes a structural source scan)
- `test_document_end_xpointer.lua` - `ContextExtractor.documentEndXPointer`: every range that reaches the last page ends at the document end, not at that page's start
- `test_page_without_start.lua` - a page with nothing on it (a blank one between two parts, a MOBI's last page), which has no position in the engine: the reader's page, the text up to it, ranges, the text on the screen; and nobody asks the engine for a position without handling the empty answer
- `test_doc_settings_resolver.lua` - SafeDocSettings: live-instance resolution and samePath alias handling (#72)
- `test_doi_resolver.lua` - DOI matching, extraction from metadata and page text, resolution
- `test_effective_props.lua` - `overlayCustomProps` plus the structural gate over every raw `doc_props` read
- `test_error_wordings.lua` - the real provider wordings for output-cap / context / admission refusals, as a corpus
- `test_export.lua` - export formatting: content modes, styles, filenames, cache content
- `test_gemini_tools_request.lua` - Gemini tool request construction
- `test_gettext_lang_cache.lua` - the gettext language cache (no settings re-read per `_()` call)
- `test_gettext_unescape.lua` - the PO parser unescapes both msgid and msgstr
- `test_handler_constraints.lua` - every curated parameter constraint, and a custom_models.lua one on every built-in and a custom provider, reaches the request the handler builds (including Ollama's and Cohere's second body copy in `query()` and xAI's Responses route); kimi still drops temperature with thinking off
- `test_handler_max_tokens.lua` - every provider handler both resolves and clamps max_tokens (the handler contract)
- `test_image_gen.lua` - image-model inventory, provider resolution chain, the book-association index
- `test_index_rebuild.lua` - index heal/rebuild (#92): refresh ops, per-book helpers, merge semantics, pruning
- `test_library_scanner.lua` - library metadata extraction, status categorization, formatted catalog
- `test_loaders.lua` - BehaviorLoader and DomainLoader file loading, sorting, retrieval
- `test_math.lua` - the LaTeX to readable HTML converter (#105), including the luamd safety rules
- `test_max_tokens.lua` - `resolveMaxTokens` / `clampMaxTokens`: raise-where-known defaults, pin clamping
- `test_message_builder.lua` - placeholder resolution in koassistant/request/message_builder.lua, including the replace_placeholder loop gotcha
- `test_message_history.lua` - conversation tracking, token estimation, reasoning entries
- `test_migrations.lua` - the one-time settings upgrade chain, fixture-based, including idempotence
- `test_minimal_popup_registry.lua` - `Constants.resolveMinimalPopupActions` read-through (nil = defaults, empty stays empty)
- `test_model_audit.lua` - `tests/model_audit.lua`: diff classification, ceiling parsing, draft stanzas; that it reads as the app reads, and a whole battery against a made-up server, which ends with the app's own test
- `test_blind_probe.lua` - the app's Test Model against the kept answers of twenty-one real models: each report line by line, what it found against our tables, and that the app's next requests are ones the server took
- `test_model_overrides.lua` - the capability resolution layer: user overrides, derived metadata, family-prefix fallbacks
- `test_model_refresh.lua` - `ModelLists.resolveModelRefresh`: never clobber a deliberate model pick
- `test_model_tiers.lua` - the 5-tier ladder, retired-tier read-through, descend-only fallback, array-membership invariant
- `test_no_real_keys.lua` - no unit test reads the developer's `apikeys.lua`: the stand-in for it, through `require` and through the plugin's own key reader
- `test_non200_errors.lua` - API error extraction and the tip gating in the error dialog
- `test_notebook_snippet.lua` - notebook snippet formatting and append, with a real file round-trip
- `test_ollama_endpoints.lua` - Ollama server address normalization and the wire routing at the active endpoint
- `test_ollama_num_ctx.lua` - per-request `num_ctx` sizing (the silent-truncation guard)
- `test_ollama_tools_request.lua` - Ollama tool declarations, decoded-object arguments, ignored `tool_choice`
- `test_one_shot_cache.lua` - a request whose answer is saved as a result is not kept in a provider's prompt cache (Anthropic, OpenAI, OpenRouter): the rule, the hand-off from the request bake to the handlers, a chat keeping its marks, and every handler that sends a mark reading the flag. And what a chat reads back of itself, and of a text that goes along with every question, by each provider's rules (`tests/lib/claude_cache.lua`, `tests/lib/openai_cache.lua`)
- `test_vision_probe.lua` - `model_audit.lua --vision`: the pictures it makes, how an answer is judged, the price before anything is sent
- `test_xray_update_guards.lua` - the reading-along update's merge: a second person of a name (an incoming entry whose name is only an alias of a stored one) is its own entry unless the update bridges the two names or the alias is the reader's; a missing, blank or stub text never replaces a description; a merge of two books' X-Rays passes neither rule (B732, B733)
- `test_openai_codex_handler.lua` - OpenAI Subscription: codex endpoint, OAuth headers, collected-SSE transport, web-search and tool wire
- `test_openai_codex_oauth.lua` - device-code OAuth: user-code / poll / exchange / refresh requests, JWT claims
- `test_openai_compatible.lua` - the OpenAI-compatible base handler and its hooks
- `test_openai_responses.lua` - the OpenAI Responses path: routing, request builder, transformer, stream events
- `test_openai_tools_request.lua` - OpenAI chat-completions tool declarations and the message-copy loop
- `test_page_frame.lua` - Select from Page Image: the frame's arithmetic (a drag, its eight points, keys, the smallest frame)
- `test_page_ink.lua` - what a touch on a page means, on small pages drawn in the test: a chart with its numbers and names, a small plot, a table between lines, a chart on two axes, a whole drawing; what stays text; how much of the page a touch reads
- `test_page_picker.lua` - Select from Page Image's screen and the picture of a page: drags, taps, keys, a turned screen; how a part is drawn for a PDF, a DjVu, a picture file and an EPUB
- `test_picture_menu.lua` - what follows a pick: the menu, an action's run, a typed message, a reply, the question before a model that reads no pictures
- `test_pictures.lua` - a message's pictures on every provider's wire, the store in memory, the marker that keeps them out of logs and saved chats
- `test_perplexity_agent.lua` - the Perplexity Agent API request: presets vs direct models, retired Sonar ids mapped, web off to the direct Sonar model without tools, the system prompt as an input item, no temperature on presets, the old chat-wire base URL rewritten
- `test_pinned_manager_parity.lua` - pinned save/load long-string round-trip against adversarial content
- `test_prompt_building.lua` - MessageBuilder, ContextExtractor privacy gating and cache flow end to end
- `test_prompt_chars.lua` - `RateLimits.promptChars` stays the router's own prompt-size arithmetic
- `test_provider_probe.lua` - Test Model's steps are built by the provider's own handler: DeepSeek and Kimi tool steps switch thinking off, OpenAI and xAI tool steps take the Responses endpoint, web search stays off, the region and a configuration.lua base_url reach the probe; how an answer is judged; whole tests against made-up servers
- `test_provider_regions.lua` - the Z.AI, Qwen and Kimi region settings reach the wire; a configuration.lua `base_url` still wins; every built-in keeps its default URL
- `test_quick_preset_forces.lua` - `Dialogs.quickPresetForces`, the quick-preset facet-off rule
- `test_quick_reply_overrides.lua` - reply-time re-derivation of web / tools / model / reasoning from the Quick baseline
- `test_quiz_chapters.lua` - pure chapter-boundary resolution for the chapter-end quiz
- `test_quiz_parser.lua` - quiz JSON extraction and unescaped-quote repair
- `test_rate_limits.lua` - per-minute admission limits: header capture, pipe marker, session memo, refusal parsing, budget sizing
- `test_reasoning.lua` - reasoning parameter injection and reasoning-content parsing
- `test_reply_quote.lua` - the "Add to reply" quote formatting and popup gating
- `test_response_body_decode.lua` - the non-streaming response pipe: an empty, whitespace-only, marker-only or non-table body is named rather than handed to a provider transform, and one `read()` result is graded off errno so a signal-interrupted read is not mistaken for an empty pipe (#111, B325)
- `test_response_parser.lua` - per-provider response parsing from mock responses (the Responses-API transformer is covered in `test_openai_responses.lua`)
- `test_session_chips_registry.lua` - `Constants.resolveSessionChips` auto-injection (a new chip appears, a dismissed one stays gone)
- `test_setup_wizard.lua` - wizard pure helpers: completer probes, the two faces, which steps an update asks
- `test_sidecar_gating.lua` - sidecar (file browser) reads and identical privacy gating
- `test_state_management.lua` - context detection, flag isolation, config merge, transient flags, cache permission gating
- `test_stats_reader.lua` - engagement group computation and labels from mock stats
- `test_storage_modes.lua` - chat index rebuild phases and lazy sidecar migration
- `test_storage_registry.lua` - the registry stays the single source of truth, including a source-literal scan
- `test_stream_ratelimit_marker.lua` - the streaming consumer drains the pipe and learns the plan on both transports
- `test_streaming_parser.lua` - SSE/NDJSON content extraction
- `test_surrounding_context.lua` - surrounding-context trims, the per-action tri-state, placeholder vs ambient append
- `test_system_prompts.lua` - behavior resolution, language parsing, unified system building
- `test_templates.lua` - template constants, nudge substitution, no literal placeholders left in built-in actions
- `test_tool_wire.lua` - the per-provider tool-turn adapters
- `test_wave1_tools_request.lua` - DeepSeek / Mistral / Groq / xAI tool requests at handler level, plus the xAI routing invariant
- `test_web_search.lua` - web-search request building, response parsing, streaming detection
- `test_web_tools.lua` - the SearXNG / Tavily backend module (built but not wired into the plugin yet): request and parse, null sentinels, result formatting
- `test_update_versions.lua` - update checker version order: SemVer pre-release identifiers (rc.11 > rc.9), one-to-three-part tags, a release beats its rc
- `test_update_cooldown.lua` - the automatic update check's session gate: one check after a success, never two at once, a failed attempt tried again only after the 30-minute cooldown, and the gate sits before the fork (#121)
- `test_user_input_placeholder.lua` - `{user_input}` puts the typed text in the prompt in place of the tail block
- `test_word_forms.lua` - Russian names: every case found, a tapped form opens its entry, an entry's page, the marks, the search patterns, joins across the books of a series
- `test_xai_responses.lua` - the xAI Responses routing and request builder
- `test_xray_auto.lua` - the background auto-update gate matrix and the checkpoint ring
- `test_xray_card.lua` - the entity card's identification line (`firstSentence` / `sentenceEnd`) and its resolve ordering
- `test_xray_category_prompts.lua` - X-Ray category prompt assembly (full stays byte-identical, filtered drops the rest)
- `test_xray_counting.lua` - occurrence counting: match spans, word boundaries, union of name and aliases
- `test_xray_dedup.lua` - duplicate scan, merge application, never-merge storage, AI-merge prompt sentinels
- `test_xray_merge.lua` - the parser's programmatic merge and the entity index
- `test_xray_merge_engine.lua` - the merge engine's pure halves: prompts, unions, scope, consent gate
- `test_xray_parser.lua` - X-Ray JSON extraction and the shared unescaped-quote repair
- `test_xray_predecessor.lua` - the cross-book tiers (#90): group walk and memo, route fold, card ordering, carry, the chain

### Integration Tests (real API calls)

| Mode | Description |
|------|-------------|
| Default | Basic connectivity (API responds, returns string) |
| `--full` | Behaviors, temperatures, domains, languages, extended thinking |
| `--models` | Validate ALL models (~1 token each), detect parameter constraints |
| `--reasoning` | Test reasoning/thinking parameters across providers |

#### Model Validation (`--models`)

Tests every model in `koassistant/request/model_lists.lua` with ultra-minimal requests to discover:
- Invalid model names (404 errors)
- Parameter constraints (temperature, max_tokens requirements)
- Access restrictions

**Features:**
- Pre-checks model names via provider APIs (OpenAI, Gemini, Ollama)
- Auto-retries with adjusted parameters when constraints detected
- Reports working models, constraints found, and invalid models

**Example output:**
```
[openai] Testing 15 models...
  Pre-check: 1 models not in API list
    ⚠ o3-pro
  gpt-5.2                    ⚠ CONSTRAINT: max_tokens (default rejected, max_tokens=16 works)
  gpt-5-mini                 ⚠ CONSTRAINT: multiple constraints (temp=1.0 + max_tokens=16 works)
  gpt-4.1                    ✓ OK (789ms)

Detected Constraints:
  openai/gpt-5.2: requires max_tokens >= 16
  openai/gpt-5-mini: requires temp=1.0 + max_tokens >= 16
```

## Test Utilities

### `tests/lib/constraint_utils.lua`

Wrapper around plugin's `koassistant/request/model_constraints.lua` module that eliminates duplicated constraint logic in tests.

**Why it exists**: Tests used to duplicate temperature constraints, reasoning defaults, and error parsing logic. This caused drift when plugin constraints changed.

**Functions**:
```lua
local ConstraintUtils = require("tests.lib.constraint_utils")

-- Get max temperature for provider (1.0 for Anthropic, 2.0 for others)
local max_temp = ConstraintUtils.getMaxTemperature("anthropic")  -- Returns 1.0

-- Get default temperature from plugin's Defaults module
local default_temp = ConstraintUtils.getDefaultTemperature("openai")  -- Returns 0.7

-- Get reasoning defaults (extended thinking budgets, effort levels)
local anthropic_reasoning = ConstraintUtils.getReasoningDefaults("anthropic")
-- Returns: { budget = 32000, budget_min = 1024, budget_max = 32000, ... }

local openai_reasoning = ConstraintUtils.getReasoningDefaults("openai")
-- Returns: { effort = "medium", effort_options = { "low", "medium", "high" } }

-- Check if model supports capability
local supports = ConstraintUtils.supportsCapability("anthropic", "claude-sonnet-4-5", "extended_thinking")
-- Returns: true

-- Parse constraint errors from API responses
local constraint = ConstraintUtils.parseConstraintError("Error: temperature must be 1.0")
-- Returns: { type = "temperature", value = 1.0, reason = "..." }

-- Build retry config with corrected parameters
local new_config = ConstraintUtils.buildRetryConfig(original_config, constraint)
```

**Usage in tests**:
- `test_full_provider.lua` - Uses `getMaxTemperature()` instead of hardcoded map
- `test_model_validation.lua` - Uses `parseConstraintError()` instead of 67-line duplicate
- `test_config.lua` - Uses `getDefaultTemperature()` and `getReasoningDefaults()` for config building

**Benefits**:
- ✅ Tests always reflect actual plugin constraints (single source of truth)
- ✅ Removed 75+ lines of duplicated code
- ✅ No drift between test expectations and plugin behavior
- ✅ Adding new constraints automatically updates all tests

### Flow tests: `tests/lib/ui_recorder.lua` and `tests/lib/koamock.lua`

A flow test drives the plugin's real dialog code the way a device round would, without KOReader: open a popup, read its buttons, tap one, type into the box it opens, check what ran. `ui_recorder` replaces `UIManager:show/close` and the dialog widgets' `:new` with recorders (patched in place, put back by `restore()`); `koamock` hands a test the invented books of the device fixture (`tests/fixtures/mock_series/spec.lua`) as parsed data, the same X-Rays `gen.lua` writes to disk. The example is `tests/unit/test_flow_xray_entry.lua`.

```lua
local Recorder = require("ui_recorder")
local KoaMock = require("koamock")
local ui = Recorder.install()               -- before loading the module under test
local data, path = KoaMock.xray("Mock Series 3")
-- ... open something ...
ui:texts()                                  -- the top dialog's buttons
ui:tap("Names and matching…")               -- run that button's callback
ui:type("at dusk"); ui:tap("OK")            -- type into the box it opens, confirm
ui:tapOutside()                             -- a tap outside the top dialog (or the Back key)
ui:restore()                                -- at the end of the file
```

### Headless scenarios: `tests/scenarios/` (KOReader itself, no window)

What a flow test cannot reach (the text on a real page: marks, the name index, KOReader's search engine, a checkpoint install, a group hook firing) runs in KOReader's own frontend on its dummy framebuffer, on the same mock books:

```bash
sh tests/scenarios/run.sh /path/to/a/scratch/folder              # every s*.lua
KOA_JOBS=4 sh tests/scenarios/run.sh /path/to/a/scratch/folder   # the same, four at once (about a minute)
sh tests/scenarios/run.sh /path/to/a/scratch/folder s02_capitals # one
sh tests/scenarios/run.sh /path/to/a/scratch/folder /elsewhere/probe.lua # a one-off probe file
KOA_CAPS=/path/manifest.lua sh tests/scenarios/run.sh /path/to/a/scratch/folder tests/tools/caps_calibration.lua
                                                                 # the capitals calibration (its header says the manifest)
```

Each run makes a NEW folder under the one given (`run-<time>-<pid>/`): `home/` is a fresh KOReader home with this plugin linked into its `plugins/`, `Books/` the fixture with its groups written into that home, `shots/` the screenshots the scenario takes, and its log. A run of several scenarios makes all of that once for each, in `run-<time>-<pid>/<scenario>/`: nothing one of them leaves behind (a language, a setting, an X-Ray) reaches another, so any part of the set runs in any order and no scenario has to put anything back. With `KOA_JOBS=<n>` each one's lines come together when it has ended, in the order of the list. Nothing is deleted and nothing of a real KOReader home is read. `boot.lua` refuses to start unless the home sits inside the run folder, stands an empty table in for `apikeys.lua` before the plugin loads, blocks the network (LuaSocket, LuaSec, child processes, the plugin's request functions; a blocked call fails the scenario), turns KOReader's other plugins off and skips the update check. Needs the macOS app at `/Applications/KOReader.app`. The exit code is the number of scenarios that failed.

A scenario is a short Lua file: `local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")`, then `S.features{...}` (the plugin's settings, before the book opens), `S.open("Mock Series 3")`, `S.chapter("Rented Quiet")`, `S.marks()` (the visible page's X-Ray marks with the words under each), `S.settle()` (every scheduled task now: debounces, the marks' deferred scan), `S.check(cond, "what it shows")`, `S.shot("name")`, `S.finish()`. `S.texts()` / `S.tap(text)` read and tap a dialog's buttons or a menu's rows; in a window built by hand (the picture popup, s06) they reach every button and checkbox in its widget tree, radio rows included (`S.buttons()` gives each one's `checked`). `S.makeEpub(dir, name, title, files)` writes a book the fixture has no example of, one file per entry (s18, s23).

#### Wiki screenshots: `tests/scenarios/wiki_shots.sh`

```bash
sh tests/scenarios/wiki_shots.sh /path/to/a/scratch/folder                     # every w_*.lua
sh tests/scenarios/wiki_shots.sh /path/to/a/scratch/folder w_privacy_and_data  # one page's shots
```

The `w_<page>.lua` scenarios stage and shoot the shots of `docs/assets/wiki_shotlist.txt` (the wiki's manifest), each in a run of its own (a fresh home, so one scenario's settings never reach the next), on a Kobo Clara's screen: `KOA_SCREEN=1072x1448` (the dummy screen's size; off by default), `EMULATE_READER_DPI=300`, a device with no keyboard, keys or D-pad (no shortcut letters in lists, no focus frames; an input box's keyboard is then its own window above it), `KOA_EMOJI` (a run with our emojis on) and KOReader's Gestures plugin on. The plugin is linked from the working tree, whose own `behaviors/` and `domains/` hold personal files: a wiki run loads none of them, only what a scenario stages in `S.userBehaviors` / `S.userDomains`. The books come from the folder `KOA_BOOKS` names (none without it): `run.sh` COPIES it into the run, and its untracked `koashots.lua` names the files by role (`S.shotsBook("series", 2)`, `"standalone"`, `"nonfiction"`), so no tracked file names a book. At the end the script lists the manifest's names produced and not produced and copies the produced PNGs into `docs/assets/screenshots-src/wiki/` for review; nothing lands in `screenshots/` by itself. Helpers: `S.wiki("name.png")` (the whole stack repainted, then `<run>/wiki/name.png`; a name not in the manifest gets a note), `S.openMenu` / `S.menuTap` / `S.menuPath({ "KOAssistant", "Privacy & Data" })` / `S.menuRows()` (KOReader's main menu, rows matched with or without their emoji), `S.fileManager(dir)` (the file browser, the folder as Home), `S.hold(text)` (a long-press); `tests/scenarios/wiki_lib.lua` stages in the run only: fake keys (`W.FAKE`, `W.fileKeys` for the apikeys.lua stand-in), `W.preSetting(key, value)` (a top-level plugin setting before the plugin loads), `W.prose()` (the first full page of prose), `W.select(skip, count)` (words selected from the page's start, as a drag would, then `W.highlightMenu()`), `W.group(name, kind, books)`, `W.scrollTo(text)` in a long dialog, `W.listPageWith(pattern)` in a long list.

## Prerequisites

Lua 5.3+ with LuaSocket, LuaSec, and dkjson.

### macOS (Homebrew)

```bash
brew install lua luarocks
luarocks install luasocket luasec dkjson

# Verify
lua -e "require('socket'); require('ssl'); require('dkjson'); print('OK')"
```

### Linux (Debian/Ubuntu)

```bash
sudo apt install lua5.3 liblua5.3-dev luarocks
sudo luarocks install luasocket
sudo luarocks install luasec OPENSSL_DIR=/usr
sudo luarocks install dkjson
```

## Setup

1. **Configure API keys** - Test suite uses API keys from two sources (same priority as plugin):

   **Option A: GUI-entered keys** (recommended for regular users)
   - Keys entered via Settings → Model & Keys → Providers & Keys in KOReader
   - Automatically used by test suite/web inspector
   - **Highest priority** (overrides apikeys.lua)

   **Option B: File-based keys** (recommended for development)
   ```bash
   # Navigate to plugin directory (see paths in "KOReader Plugin Paths" above)
   cp apikeys.lua.sample apikeys.lua
   # Edit apikeys.lua and add your API keys
   ```

   Both sources are merged, with GUI keys taking priority over file keys.

   **Multiple keys per provider**: when an apikeys.lua entry is a list (see the
   sample file), the test tooling uses the FIRST entry by default — same rule as
   the plugin. To run the suite or `model_audit.lua` against a specific key, set
   `KOA_KEY_ALIAS_<PROVIDER>` to that entry's alias:
   ```bash
   KOA_KEY_ALIAS_GEMINI=paid lua tests/model_audit.lua --probe gemini gemini-3.7-flash
   ```

2. **Run from the plugin directory** (see [KOReader Plugin Paths](#koreader-plugin-paths-by-platform) above):

   ```bash
   # macOS example:
   cd ~/Library/Application\ Support/koreader/plugins/koassistant.koplugin
   lua tests/run_tests.lua

   # Linux example:
   cd ~/.config/koreader/plugins/koassistant.koplugin
   lua tests/run_tests.lua
   ```

## Testing with Real User Settings

You can test with your actual KOAssistant settings by using the backup/restore feature to export settings from your main device (e.g., e-reader) and import them into a KOReader installation where you run the test suite.

**How to do it:**

1. **On your main device**: Settings → Backup, Sync & Reset → Create Backup
   - Choose what to include (recommend: Settings, API Keys, User Content)
   - Exclude Chat History to keep backup small
   - The backup will be saved to `/koassistant_backups/` folder

2. **Copy the backup** (`.koa` file) from `/koassistant_backups/` to your test environment

3. **On test device**: Settings → Backup, Sync & Reset → Restore from Backup
   - Select the backup file
   - Choose what to restore (Settings, API Keys, etc.)
   - Click "Restore Now"

4. **Restart KOReader** after restore for changes to take full effect

**This is useful for:**
- Testing provider connectivity with your API keys
- Testing custom domains/behaviors in the web inspector
- Testing with your preferred settings configuration (languages, temperature, etc.)
- Sharing settings between multiple KOReader installations

**Example workflow:**
```bash
# On your e-reader: Create backup via Settings UI
# Copy backup to test machine
scp /mnt/onboard/.adds/koreader/koassistant_backups/koassistant_backup_*.koa \
    ~/test-env/koassistant_backups/

# On test machine: Restore via Settings UI or run tests
cd /path/to/koassistant.koplugin
lua tests/run_tests.lua
lua tests/inspect.lua --web  # Will use your restored API keys
```

## Local Configuration

Create `tests/local_config.lua` for custom settings:

```bash
cp tests/local_config.lua.sample tests/local_config.lua
```

Supports: `plugin_dir`, `apikeys_path`, `default_provider`, `verbose`, `skip_providers`

## Providers (30 ids)

The 29 built-in providers plus `openai_codex` (OpenAI Subscription: a keyless access path, but
its own provider id in code). `ModelLists.getAllProviders()` is the live list, and the inspector's
`--list` prints it. User-defined OpenAI-compatible providers get runtime ids of the form
`custom_<slug>` and are not listed here.

| Provider | Description |
|----------|-------------|
| anthropic | Claude models (extended thinking support) |
| openai | GPT models |
| openai_codex | OpenAI Subscription: GPT models via a ChatGPT plan (device login, no API key) |
| deepseek | DeepSeek models (reasoning_content) |
| gemini | Google Gemini |
| ollama | Local models (NDJSON streaming) |
| groq | Fast inference |
| mistral | Mistral AI |
| xai | Grok models |
| openrouter | Meta-provider (500+ models) |
| requesty | OpenAI-compatible model router |
| qwen | Alibaba Qwen |
| kimi | Moonshot |
| together | Together AI |
| fireworks | Fireworks AI |
| sambanova | SambaNova |
| cohere | Command models (v2 API) |
| doubao | ByteDance |
| zai | Z.AI GLM models |
| perplexity | Agent API presets + direct models (built-in web search) |
| nvidia | Nemotron family + hosted open models (no web search) |
| cerebras | Very fast open-model inference |
| minimax | MiniMax M-series |
| deepinfra | Many open models |
| novita | Open-model marketplace |
| hyperbolic | Open-model host |
| nebius | Nebius Token Factory |
| chutes | Decentralized GPU marketplace |
| featherless | Huge open-model catalog |
| vercel | Vercel AI Gateway |
| trustedrouter | OpenAI-compatible gateway |
| nanogpt | NanoGPT (several hundred models behind one key) |

## Files

```
tests/
├── run_tests.lua              # Test runner
├── inspect.lua                # Request inspector (CLI + Web UI)
├── model_audit.lua            # Model discovery diff + capability probe battery
├── test_config.lua            # Config helpers (buildFullConfig, KOA_KEY_ALIAS_* key selection)
├── local_config.lua.sample    # Local config template
├── fixtures/
│   ├── sample_context.lua     # Sample context data for tests
│   ├── blind_answers/         # What real servers answered to the app's Test Model (model_audit.lua --blind --keep)
│   └── mock_series/           # Offline mock-book generator (X-Ray/groups device fixture):
│                              #   lua tests/fixtures/mock_series/gen.lua --out <dir> [--base <target>] [--home <KOReader home>]
│                              # 8 tiny invented EPUBs + real-API sidecar data; --home also writes the three groups (see gen.lua header)
├── scenarios/                 # Headless KOReader runs on the mock books: sh tests/scenarios/run.sh <scratch dir>
│   ├── boot.lua               # The run's environment (scratch home, no network, no keys) + helpers
│   └── s01_boot.lua …         # One scenario per file
├── lib/
│   ├── mock_koreader.lua      # KOReader module mocks
│   ├── ui_recorder.lua        # Flow tests: records shown dialogs, taps their buttons
│   ├── koamock.lua            # The mock_series fixture as parsed test data
│   ├── mock_pdf.lua           # A PDF KOReader has open: printed lines of words with their boxes, and KOReader's search of a page
│   ├── mock_flowing.lua       # A flowing book KOReader has open: the word walk over its text, and where words stand on the screen in both views
│   ├── paged_text_doc.lua     # A reflowable document made of one text and the places its pages start (blank pages too)
│   ├── markdown_samples.lua   # Markdown of every shape an answer takes (the stream view's piece-by-piece conversion)
│   ├── log_tap.lua            # What a step writes into the log: every line of the logger and every print
│   ├── test_runner.lua        # Assertion/reporting harness every unit file uses
│   ├── test_helpers.lua       # Integration-test helpers (sync HTTP instead of KOReader subprocesses)
│   ├── vision_probe.lua       # model_audit.lua --vision: which models read a picture, its price, its judge
│   ├── blind_probe.lua        # model_audit.lua --blind: the app's Test Model on models we know, against our tables
│   ├── made_up_provider.lua   # A provider that is made up, in place of the network, for the two tests of model_audit.lua
│   ├── constraint_utils.lua   # Plugin constraint utilities wrapper
│   ├── request_inspector.lua  # Core inspection logic
│   ├── terminal_formatter.lua # ANSI colors, formatting
│   └── web_server.lua         # LuaSocket HTTP server
├── tools/
│   ├── tpm_stub_server.py     # Local provider stub playing a per-minute token allowance (no credentials)
│   ├── tpm_e2e.lua            # End-to-end transport check against that stub (KOReader's bundled LuaJIT)
│   └── bad_response_stub_server.py  # Local provider stub answering 200 with unusable bodies (#111)
├── web/
│   └── index.html             # Web UI frontend
├── integration/
│   ├── test_full_provider.lua    # Comprehensive tests (--full)
│   ├── test_model_validation.lua # Model validation (--models)
│   └── test_reasoning.lua        # Reasoning integration tests (--reasoning)
└── unit/                      # see "Unit Tests" above
```

## Troubleshooting

### Module not found errors

```bash
luarocks install luasocket
luarocks install luasec        # macOS
sudo luarocks install luasec OPENSSL_DIR=/usr  # Linux
luarocks install dkjson
```

### Live tests all FAIL with "mocked - no network" (models show `? FAIL`)

The rocks are installed but not on Lua's module path, so `require("socket")`/`require("ssl.https")`
fail and `mock_koreader` falls back to a no-network stub (every model "fails" without a real call).
Fix by exporting the LuaRocks paths for your Lua version before running — **no reinstall needed**:

```bash
eval "$(luarocks --lua-version 5.5 path)"   # match your `lua -v`; also 5.4/5.3
lua tests/run_tests.lua --models
```

Add that `eval` to your shell profile to make it permanent. Verify with
`lua -e "print(pcall(require,'ssl.https'))"` — it should print `true`.

> **Lua 5.5 note:** 5.5 makes `for`-loop control variables `const`. Test tooling that reassigns a
> loop variable errors at runtime (fixed in `terminal_formatter.lua`; if you hit another, copy the
> loop var into a `local` first). The plugin runtime (LuaJIT 5.1) is unaffected.

### Web UI won't start

Check if port is in use:
```bash
lsof -i :8080
# Use different port
lua tests/inspect.lua --web --port 3000
```

### Tests hang

Some providers may be slow. Tests wait for API response without timeout. Check network connectivity if a provider consistently hangs.

## Notes

- **API Keys**: Test suite merges keys from both GUI settings and apikeys.lua (GUI keys take priority). Providers without keys are skipped (not failed)
- **Ollama**: Requires running Ollama instance locally
- **Streaming**: Not fully testable standalone (requires KOReader subprocess)
- **Token Limits**: Tests use small limits (64-512 tokens) to minimize costs
- **Model Validation Cost**: `--models` uses ~10 input + 1 output tokens per model (~2,000 tokens total for all 179 curated models, typically < $0.01)

## Malformed responses (no credentials needed)

`tests/unit/test_response_body_decode.lua` covers the pure guard (empty, whitespace-only,
marker-only, JSON null, scalars, truncated and non-JSON bodies). For the real transport,
`tests/tools/bad_response_stub_server.py` answers HTTP 200 with a body the plugin cannot
use. Before the #111 fix an empty body crashed KOReader outright, so every shape here is a
crash regression check.

```bash
python3 tests/tools/bad_response_stub_server.py                  # port 8766, empty body
python3 tests/tools/bad_response_stub_server.py 8766 null        # one named shape
python3 tests/tools/bad_response_stub_server.py 8766 --cycle     # a different shape each request
python3 tests/tools/bad_response_stub_server.py 8766 --heal      # empty once, then normal answers
```

Desktop KOReader:

1. Settings > Answer Windows > Streaming > **Enable Streaming** OFF. The decode being tested
   lives in the NON-streaming path; with streaming on the request never reaches it.
2. Settings > Model & Keys > Providers & Keys > Add Provider… > Your Own Server or Service… > Another Server or Service…, address
   `127.0.0.1:8766`, any model id; then turn API Key Required off on its page.
3. Run any action nine times against `--cycle`, one per shape.

Expect, in order: `empty`, `headers-only`, `whitespace` and `hangup` say "Empty response
from <provider>. Please try again."; `null`, `scalar`, `truncated` and `html` say "Failed
to parse response from <provider>"; `ok` answers normally. No crash in any of them. With
Console Debug on the plugin log names the empty case with its buffer length. `headers-only`
is the subtle one: the body is empty only AFTER the rate-limit marker line is stripped.

The checkpoint chain's retry is a SEPARATE round: the `empty_response` class only reaches
`XrayAuto.classifyStopReason` from the unattended ladder ([main.lua](../main.lua), the
ladder step's failure branch), never from a chat. Open an EPUB pointed at the stub and
build X-Ray checkpoints:

- `--heal` (empty once, then real answers): the first rung fails, the log says "transient
  failure ( empty_response ) - retrying in 60 s", and the retry commits the rung and the
  chain carries on. This is the case `--cycle` cannot show, since the retry would land on
  the next broken shape.
- default `empty` (every request empty): the rung fails, retries once after 60 s, fails
  again and the chain stops. The Resume row then reads "stopped: empty reply".

Both take a minute of waiting per retry, which is the real retry delay, not a test artifact.
The `ok` answer is valid X-Ray JSON so the rungs it commits are real ones and the chain
walks its whole length; it still leaves a "Stub Character" X-Ray on the book, so run the
ladder round against a throwaway EPUB, or delete the X-Ray afterwards.

## Per-minute admission limits (no credentials needed)

`tests/unit/test_rate_limits.lua` covers the pure logic (headers, pipe marker, session
memo, refusal parsing, budget sizing) and `tests/unit/test_non200_errors.lua` the error
text and dialog class. For an end-to-end run without any provider key:

```bash
python3 tests/tools/tpm_stub_server.py            # Groq-shaped plan: 8000 tokens/min, headers on
python3 tests/tools/tpm_stub_server.py 8765 8000 --no-headers   # learn from the refusal text only
python3 tests/tools/tpm_stub_server.py 1234 32768 --openrouter  # context-window wording (HTTP 400, no headers)
```

Automated transport check (real base.lua fetch paths under KOReader's bundled LuaJIT,
no UI): with the stub running,

```bash
(cd /Applications/KOReader.app/Contents/koreader && ./luajit \
    "$PWD_PLUGIN/tests/tools/tpm_e2e.lua" "$PWD_PLUGIN")   # PWD_PLUGIN = the plugin dir
```

expects "TPM e2e: all checks passed" (headers as fetchInSubprocess's 3rd return, the pipe
marker on a 413 and on a 200 SSE stream, parent-side sizing, the capped request admitted).
On macOS this exercises the http.request path (the one devices use); the macOS raw-SSL
path is covered by any real https request on the desktop build.

Desktop KOReader: Settings > Model & Keys > Providers & Keys > Add Provider… > Your Own Server or Service… > Another Server or Service…, address
`127.0.0.1:8765`, any model id, and API Key Required off on its page. Then:

1. Send any chat. Stub log: first request `REFUSE` (max_tokens 32768), second `ok`
   with a budget near 7,500. Plugin log (Console Debug on): "per-minute allowance 8000
   refused budget 32768 - resending at N".
2. Send another chat. Stub log: `ok` on the FIRST try; plugin log: "answer budget capped
   to N by the plan's per-minute allowance 8000".
3. Run "Test Model" on a fresh session, then send a chat: no refusal at all (the
   probe learned the plan). Plugin log: "test probe learned per-minute allowance 8000".
4. Paste ~40K characters into a chat: one refusal, no resend, and the error dialog says
   the request itself is larger than the allowance (scope advice), staying on screen.
5. OpenRouter shape: restart the stub as `python3 tests/tools/tpm_stub_server.py 1234 32768
   --openrouter` (LIMIT = the model's context window, HTTP 400, no headers) and send a
   chat. Expect one refusal then ok (plugin log: "max_tokens self-heal (context), retrying
   at N"), and the NEXT chat admitted first try ("answer budget capped ... allowance 32768").
