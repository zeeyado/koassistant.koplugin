local _ = require("koassistant.core.gettext")
local api_key = nil
local CONFIGURATION = nil
local Defaults = require("koassistant.api.defaults")
local ConfigHelper = require("koassistant.core.config_helper")
local logger = require("koassistant.core.logger")
local ffi = require("ffi")
local ffiutil = require("ffi/util")
local json = require("json")
local DebugUtils = require("koassistant.core.debug_utils")
local ModelConstraints = require("koassistant.request.model_constraints")
local AnswerNow = require("koassistant.request.answer_now")

-- Attempt to load the configuration module first
local success, result = pcall(function() return require("configuration") end)
if success then
    CONFIGURATION = result
else
    logger.dbg("KOAssistant: no configuration.lua, using settings")
    -- Try legacy api_key as fallback
    success, result = pcall(function() return require("api_key") end)
    if success then
        api_key = result.key
        -- Create configuration from legacy api_key using defaults
        local provider = "anthropic" -- Default provider
        CONFIGURATION = Defaults.ProviderDefaults[provider]
        CONFIGURATION.api_key = api_key
    else
        logger.dbg("KOAssistant: no configuration.lua or api_key.lua, using settings")
    end
end

-- Define handlers table with proper error handling
local handlers = {}
local function loadHandler(name)
    local success, handler = pcall(function()
        return require("koassistant.api." .. name)
    end)
    if success then
        handlers[name] = handler
    else
        print("Failed to load " .. name .. " handler: " .. tostring(handler))
    end
end

loadHandler("anthropic")
loadHandler("openai")
loadHandler("openai_codex")
loadHandler("deepseek")
loadHandler("ollama")
loadHandler("gemini")
-- New providers
loadHandler("groq")
loadHandler("mistral")
loadHandler("xai")
loadHandler("openrouter")
loadHandler("bedrock")     -- PR #113: Amazon Bedrock, the Converse API (community)
loadHandler("requesty")
loadHandler("qwen")
loadHandler("kimi")
loadHandler("together")
loadHandler("fireworks")
loadHandler("sambanova")
loadHandler("cohere")
loadHandler("doubao")
loadHandler("zai")
loadHandler("perplexity")
loadHandler("nvidia")
-- Community set (M1 — model_management_strategy.md "End-state REVISION 2")
loadHandler("cerebras")
loadHandler("minimax")
loadHandler("deepinfra")
loadHandler("novita")
loadHandler("hyperbolic")
loadHandler("nebius")
loadHandler("chutes")
loadHandler("featherless")
loadHandler("vercel")
loadHandler("trustedrouter")
loadHandler("quicksilverpro")
loadHandler("nanogpt")
loadHandler("opencode")     -- #107 (2026-09-05): OpenCode Zen, required x-opencode-session header
loadHandler("opencode_go")  -- OpenCode Go: own endpoint + catalog, key falls back to Zen's
loadHandler("a2agent")      -- #108: gateway to DeepSeek, GLM, Kimi, Qwen, MiniMax
-- Generic handler for custom OpenAI-compatible providers
loadHandler("custom_openai")

-- Key resolution + placeholder detection live in koassistant/api/base.lua
-- (shared with image generation). Local name kept for existing call sites.
local function getApiKey(provider, settings)
    return require("koassistant.api.base").getApiKey(provider, settings)
end

--- Marker returned when streaming is in progress
local STREAMING_IN_PROGRESS = { _streaming = true }

--- Check if a result indicates streaming is in progress
--- @param result any: The result from queryChatGPT
--- @return boolean
local function isStreamingInProgress(result)
    return type(result) == "table" and result._streaming == true
end

--- Decode a non-streaming response body.
--- KOReader's lpeg json decoder returns nil WITHOUT raising for an empty or
--- whitespace-only string, so a pcall around json.decode is not enough: the nil
--- travelled all the way into the provider transform and crashed KOReader on
--- `response.error` (issue #111, a Kindle X-Ray batch). An empty buffer is a real
--- outcome — the child can exit without writing (killed before its own error
--- marker), and a 200 with no body leaves nothing behind once the rate-limit
--- marker line is stripped — so it is named apart from a body that failed to parse.
--- @param text string|nil: the buffer, marker already stripped
--- @return table|nil: the decoded object, nil on either failure
--- @return string|nil: "empty" or "unparseable" when the decode did not yield a table
local function decodeResponseBody(text)
    if type(text) ~= "string" or text:match("^%s*$") then
        return nil, "empty"
    end
    local ok, parsed = pcall(json.decode, text)
    -- A decoded non-table (JSON null's truthy function sentinel, a bare string
    -- or number) is no more usable to a transform than a parse failure.
    if not ok or type(parsed) ~= "table" then
        return nil, "unparseable"
    end
    return parsed
end

--- What a body that cannot be read looks like, in a word for the log: a page a
--- proxy put in the way, an answer cut in half. Its text is an answer's.
local function kindOfBody(text)
    if text:find("^%s*<") then return "a web page" end
    if text:find("^%s*data:") or text:find("^%s*event:") then return "an event stream" end
    if text:find("^%s*[%[{]") then return text:find("[%]}]%s*$") and "JSON" or "JSON, cut off" end
    return "text"
end

-- read(2) errno values. Kept as literals for the same reason the O_NONBLOCK line
-- in the poll setup below does it: older KOReader builds shipped a Linux-only
-- posix cdef. EINTR is 4 everywhere; EAGAIN == EWOULDBLOCK on both platforms.
local READ_EINTR = 4
local READ_EAGAIN = ffi.os == "OSX" and 35 or 11
-- Signal-interrupted reads retried inside ONE poll tick before the rest is left
-- for the next one. A pipe that cannot manage one uninterrupted read in this many
-- tries is not going to be rescued by spinning here.
local MAX_READ_INTERRUPTS = 16
-- Consecutive polls (0.1 s apart) that got NOTHING through but interrupted reads
-- before the request is given up on. The poll has no timeout of its own and the
-- drained-pipe gate below deliberately withholds the subprocess-done fallback, so
-- without this a pipe stuck on EINTR would spin for the rest of the session. Five
-- seconds of solid interruption with not one byte read is broken, not busy.
local MAX_INTERRUPTED_POLLS = 50

--- What the non-streaming poll must do about one read() result.
--- read(2) answers -1 for EVERY failure and names the reason only in errno, so
--- reading the return value three ways (>0 data / 0 EOF / anything else "nothing
--- yet") treats a signal-interrupted read as an empty pipe and drops whatever is
--- still queued in it (B325, #111). Only "empty" proves the pipe holds nothing
--- more; the streaming reader has always consulted errno (koassistant/request/stream_handler.lua) and
--- writeAllToFD already retries on EINTR, so this is those rules on this path.
--- @param bytes_read number|nil ffi.C.read's return, tonumber'd
--- @param err number|nil ffi.errno(), read once, when bytes_read is negative
--- @return string "data" | "eof" | "empty" | "interrupted" | "failed"
local function readOutcome(bytes_read, err)
    if bytes_read and bytes_read > 0 then return "data" end
    if bytes_read == 0 then return "eof" end
    if err == READ_EINTR then return "interrupted" end
    if err == READ_EAGAIN then return "empty" end
    return "failed"
end

--- Handle non-streaming background request with cancellable loading dialog
--- Uses subprocess to avoid blocking the UI
--- @param background_fn function: The background request function from handler
--- @param provider string: Provider name for error messages
--- @param on_complete function: Callback with (success, content, error, reasoning, web_search_used, usage)
--- @param response_parser function: Function to parse JSON response to content
--- @param config table: Configuration with model info and optional loading_message
--- @param dispatch_model string|nil: THE model id this request is keyed under
---        (ModelConstraints.dispatchModel, audit B3). Passed in rather than
---        re-derived so the plan memo written here and the budget the caller
---        sized use one string by construction; a bare config.model is nil on
---        four routine routes (audit F3) and lands in the "?" bucket.
-- (`answer_now`: a function where the request can be asked again to be answered at
-- once, B547; it is called when this one has been ended)
local function handleNonStreamingBackground(background_fn, provider, on_complete, response_parser, config, dispatch_model,
        answer_now)
    local UIManager = require("ui/uimanager")
    local BaseHandler = require("koassistant.api.base")
    local T = require("ffi/util").template
    -- A refused request's sentence with what the reader can do about it: a
    -- provider's gets its model, key and plan hints; a request that goes to no
    -- provider (a machine translation, B785) is worded by its own module
    local function requestError(err, of_provider, of_model, of_config)
        if of_config and of_config._plain_request_errors then return err end
        return ModelConstraints.decorateRequestError(err, of_provider, of_model, of_config)
    end

    local chunksize = 1024 * 64  -- Larger buffer for non-streaming (complete response)
    local buffer = ffi.new('char[?]', chunksize, {0})
    local buffer_ptr = ffi.cast('void*', buffer)
    local PROTOCOL_NON_200 = BaseHandler.PROTOCOL_NON_200 or "X-NON-200-STATUS:"

    local loading_dialog
    -- A request that may leave its window (B930) waits in one with Stop and THE
    -- Background button instead: the window, its ticker, and the hold on the
    -- wire count while the run is in the background
    local status, stop_status_tick, wire_release
    local poll_task = nil
    local pid, parent_read_fd = nil, nil
    local completed = false
    local user_cancelled = false
    local response_data = {}
    local interrupted_polls = 0   -- consecutive polls that read nothing but interruptions

    -- Cleanup function
    local function cleanup()
        if poll_task then
            UIManager:unschedule(poll_task)
            poll_task = nil
        end
        if pid then
            if user_cancelled then
                ffiutil.terminateSubProcess(pid)
            end
            -- Schedule cleanup of subprocess
            local collect_and_clean
            collect_and_clean = function()
                if ffiutil.isSubProcessDone(pid) then
                    if parent_read_fd then
                        ffiutil.readAllFromFD(parent_read_fd)
                    end
                    logger.dbg("collected non-streaming subprocess")
                else
                    if parent_read_fd and ffiutil.getNonBlockingReadSize(parent_read_fd) ~= 0 then
                        ffiutil.readAllFromFD(parent_read_fd)
                        parent_read_fd = nil
                    end
                    UIManager:scheduleIn(5, collect_and_clean)
                    logger.dbg("non-streaming subprocess not yet collectable")
                end
            end
            UIManager:scheduleIn(1, collect_and_clean)
        end
    end

    -- Whatever the wait shows, taken away, and the request off the wire count
    local function closeWaits()
        if loading_dialog then
            UIManager:close(loading_dialog)
            loading_dialog = nil
        end
        if stop_status_tick then
            stop_status_tick()
            stop_status_tick = nil
        end
        if status then
            status.close()
            status = nil
        end
        if wire_release then
            wire_release()
            wire_release = nil
        end
    end

    -- Handle completion
    local function finish(success_flag, content, err, reasoning, web_search_used, usage)
        if completed then return end
        completed = true
        cleanup()
        closeWaits()
        if on_complete then
            on_complete(success_flag, content, err, reasoning, web_search_used, usage)
        end
    end

    -- The device goes to sleep with its radio while the run is in the
    -- background (B930): this request can never complete. It is killed with no
    -- word to anybody (no completion runs), and the list sends the run's
    -- request again when Wi-Fi is back. (Answer now ends one the same way: the
    -- request sent for it follows.)
    local function dropForSleep()
        if completed then return false end
        completed = true
        user_cancelled = true  -- (cleanup ends the child only for a cancel)
        cleanup()
        closeWaits()
        return true
    end

    -- Build loading message - use custom message or match showLoadingDialog format
    local loading_text
    if config and config.features and config.features.loading_message then
        loading_text = config.features.loading_message
    else
        -- Match format from koassistant/ui/dialogs.lua showLoadingDialog
        local status_lines = {}
        local provider_name = config and config.features and config.features.provider or provider or "AI"
        local model = ConfigHelper:getModelInfo(config) or config and config.model or "default"
        table.insert(status_lines, string.format("%s: %s", provider_name:gsub("^%l", string.upper), model))

        -- Check for reasoning/thinking enabled using computed api_params.
        -- Shape-aware: an explicit disable (thinking={type="disabled"}, budget 0,
        -- effort "none") is a TABLE and used to pass a bare truthiness check,
        -- claiming "Reasoning enabled" on reasoning-off actions like translate.
        if config and ModelConstraints.reasoningDisplayEnabled(config.api_params) then
            table.insert(status_lines, _("Reasoning enabled"))
        end

        -- Show action name if available
        if config and config.features and config.features.loading_action_name then
            table.insert(status_lines, config.features.loading_action_name)
        end

        local base_text = table.concat(status_lines, "\n") .. "\n\n"
        loading_text = base_text .. (config and config._answering_now and _("Answering now") or _("Loading..."))
    end

    -- Create loading dialog with cancel button. The tool runner's gather phase suppresses
    -- it (its own status window is up) and registers a cancel handle instead — without the
    -- dialog, the dismiss_callback below would be the only path to terminateSubProcess.
    local suppress_loading = config and config.features
        and config.features._suppress_loading_dialog == true
    if not suppress_loading then
        -- Minimal-popup requests swap the centered modal for KOReader's own
        -- translator wait pattern: a small bottom-left corner notice
        -- (TrapWidget), so the passage being read stays visible while a quick
        -- translate/define runs. Any tap/key/swipe dismisses = cancel — the
        -- same contract as the InfoMessage (and TrapWidget only fires
        -- dismiss_callback on real dismiss events, never on the programmatic
        -- close in finish()). Gated on loading_message: the corner text is a
        -- single-line TextWidget, and the popup dispatch provides a one-line
        -- notice; an eligible request without one keeps the info-rich modal.
        -- A Google translation asks for the corner whatever window its
        -- answer opens in (`_corner_notice`, set by the dispatch with its
        -- one line: a page's translation too).
        local minimal_trap = config and config.features
            and (config.features._minimal_popup_eligible == true
                or config.features._corner_notice == true)
            and config.features.loading_message ~= nil
        -- Either one keeps moving while it waits (B709, #126): some Android
        -- e-readers sleep about 5 s after the last screen update and the
        -- request waited for the next tap
        local cancel = function()
            user_cancelled = true
            finish(false, nil, _("Request cancelled by user."))
        end
        -- A request that may leave its window carries an offer (B930): its wait is the
        -- status window with Stop and Background, since a box that any tap
        -- cancels has no place for a second button. A request of a run that is
        -- in the background already (sent again after a sleep, or at a limit
        -- the provider stated) shows nothing and hands the task its controls.
        local offer = minimal_trap ~= true
            and require("koassistant.ui.background_tasks").offerOf(config) or nil
        if offer and offer:away() then
            wire_release = require("koassistant.request.stream_handler").wireHold()
            offer:attach({ stop = cancel, sleep = dropForSleep })
        elseif offer and offer:open() then
            local StreamHandler = require("koassistant.request.stream_handler")
            local Waiting = require("koassistant.ui.waiting")
            local f = config.features or {}
            local dots, started = Waiting.dots(), os.time()
            local function statusText()
                return loading_text .. "\n" .. Waiting.line(os.time() - started, dots.getNextFrame())
            end
            local controls = {
                stop = cancel,
                sleep = dropForSleep,
                -- the window leaves and the request goes on: on the wire
                -- count from here to its end, as a stream is (the automatic
                -- X-Ray and the update notice wait for it)
                close = function()
                    if stop_status_tick then
                        stop_status_tick()
                        stop_status_tick = nil
                    end
                    if status then
                        status.close()
                        status = nil
                    end
                    wire_release = wire_release or StreamHandler.wireHold()
                end,
            }
            status = StreamHandler.showToolStatusDialog({
                settings = {
                    large_stream_dialog = false,
                    response_font_size = f.markdown_font_size,
                    enable_emoji_icons = f.enable_emoji_icons ~= false,
                },
                title = f.loading_action_name,
                initial_text = statusText(),
                on_stop = cancel,
                on_background = function() offer:send(controls) end,
                background_kind = offer.kind,
                on_answer_now = answer_now and function()
                    if dropForSleep() then answer_now() end
                end or nil,
            })
            stop_status_tick = Waiting.tick(function()
                if not status then return false end
                status.setText(statusText())
            end)
            UIManager:forceRePaint()
        else
            loading_dialog = require("koassistant.ui.waiting").message{
                text = loading_text,
                corner = minimal_trap == true,
                dismissable = true,
                dismiss_callback = cancel,
            }
            UIManager:show(loading_dialog)
            UIManager:forceRePaint()
        end
    end
    -- Expose a cancel handle to the caller (a function survives ConfigHelper's table
    -- deep-copies by reference, unlike a table field).
    if type(config._register_cancel) == "function" then
        config._register_cancel(function()
            user_cancelled = true
            finish(false, nil, _("Request cancelled by user."))
        end)
    end

    -- Start subprocess
    pid, parent_read_fd = ffiutil.runInSubProcess(background_fn, true)

    if not pid then
        logger.warn("Failed to start non-streaming background request")
        finish(false, nil, _("Failed to start subprocess for request"))
        return
    end

    -- Set pipe to non-blocking mode so read() can distinguish
    -- "no data yet" (returns -1/EAGAIN) from "pipe closed" (returns 0/EOF).
    -- F_GETFL=3, F_SETFL=4 are universal POSIX constants — but O_NONBLOCK is NOT:
    -- KOReader's posix cdef hardcodes the Linux value (2048); on macOS the real value
    -- is 0x0004, so the wrong bit left the pipe BLOCKING and the first poll read()
    -- froze the whole UI for the duration of the request (mac-only; e-ink devices are
    -- Linux and were always correct). Same fix as image_generator's portable poll.
    local bit = require("bit")
    local O_NONBLOCK = ffi.os == "OSX" and 0x0004 or ffi.C.O_NONBLOCK
    local flags = ffi.C.fcntl(parent_read_fd, 3)  -- F_GETFL
    if flags >= 0 then
        ffi.C.fcntl(parent_read_fd, 4, ffi.cast("int", bit.bor(flags, O_NONBLOCK)))  -- F_SETFL
    end

    -- Process accumulated response data
    local function processResponse()
        local full_response = table.concat(response_data)

        -- Per-minute admission limits: the fetch child forwards the provider's
        -- rate-limit headers as a marker line (before or after the body);
        -- record it and strip it before anything decodes the buffer.
        do
            local RateLimits = require("koassistant.request.rate_limits")
            local rl_fields, cleaned = RateLimits.extractMarker(full_response)
            full_response = cleaned  -- the line is protocol: strip it even when it decodes to nothing
            if rl_fields then
                RateLimits.record(provider, dispatch_model, rl_fields, "header")
            end
        end

        -- Check for error marker (plain find — PROTOCOL_NON_200 contains '-'
        -- which is a Lua pattern quantifier, so pattern matching fails)
        local marker_pos = full_response:find(PROTOCOL_NON_200, 1, true)
        if marker_pos then
            -- Try to extract detailed error from JSON body (before the marker)
            local body = full_response:sub(1, marker_pos - 1):match("^%s*(.-)%s*$")
            -- Debug: the raw error body is the ground truth for quota forensics
            -- (bucket/quotaId shapes vary per failure class) and is otherwise
            -- never logged — only the extracted message reaches the user.
            if config and config.features and config.features.debug then
                logger.warn("KOAssistant: non-200 raw body:",
                    (body and body ~= "") and body:sub(1, 2000) or "(empty)")
            end
            -- The marker's status line ("Error 429: Too Many Requests" on the
            -- device transport, "HTTP 429: <sentence>" on the macOS one)
            local err_msg = full_response:sub(marker_pos + #PROTOCOL_NON_200)
            if err_msg then
                err_msg = err_msg:gsub("^%s*", ""):gsub("%s*$", "")  -- trim
            end
            local status_code = err_msg and (err_msg:match("^HTTP%s+(%d+)") or err_msg:match("^Error%s+(%d+)"))
            local whole_body = false
            if body and #body > 0 then
                local decode_ok, j = pcall(json.decode, body)
                if decode_ok and type(j) == "table" then
                    -- One reader for every error shape (BaseHandler.errorSentence):
                    -- luajson decodes JSON null to a truthy sentinel, so it type-checks
                    local err, err_obj = BaseHandler.errorSentence(j)
                    if err and err ~= "" then
                        -- The provider's machine code (error.code / type / status)
                        -- says what the sentence cannot: OpenAI's insufficient_quota
                        -- carries Gemini's ordinary 429 sentence word for word.
                        err = require("koassistant.request.rate_limits").withErrorCode(err, err_obj)
                        -- 429 bodies name the exact bucket (per-day vs per-minute, requests
                        -- vs tokens) and the retry delay in error.details[]; error.message
                        -- alone says only "you exceeded your current quota".
                        local detail = ModelConstraints.formatQuotaDetails(j)
                        if detail then err = err .. "\n\n" .. detail end
                        -- The status code is the marker's, the sentence the body's: keep
                        -- both, as the macOS path does (the Try-again dialog keys on the
                        -- code when the wording names no rate limit)
                        if status_code and not err:match("^HTTP%s+%d+") then
                            err = "HTTP " .. status_code .. ": " .. err
                        end
                        finish(false, nil, requestError(
                            err, provider, dispatch_model, config))
                        return
                    end
                    -- No refusal, and the JSON is complete: the whole answer
                    -- had come when its connection ended badly (B193)
                    whole_body = status_code == nil and next(j) ~= nil
                end
            end
            if not whole_body then
                -- Fallback to the status line from the marker
                finish(false, nil, requestError(
                    err_msg ~= "" and err_msg or "Request failed",
                    provider, dispatch_model, config))
                return
            end
            full_response = body
        end

        -- Parse JSON response
        local parsed, decode_err = decodeResponseBody(full_response)
        if decode_err == "empty" then
            -- Nothing came back at all: the child wrote no body and no error
            -- marker of its own. The length is the whole diagnosis here.
            logger.warn("Empty non-streaming response from", provider,
                "- buffer bytes:", #full_response)
            finish(false, nil, T(_("Empty response from %1. Please try again."), provider))
            return
        elseif decode_err then
            -- Its size and its kind in every log; the text, which holds the
            -- answer's words, with Console Debug alone (2000 bytes: 200 stopped
            -- inside the headers, and the 2026-08-18 X-Ray could not be diagnosed)
            logger.warn("Failed to parse non-streaming response:", #full_response, "bytes,",
                kindOfBody(full_response))
            logger.dbg("Unparsed response:", full_response:sub(1, 2000))
            finish(false, nil, "Failed to parse response from " .. provider)
            return
        end

        local usage = DebugUtils.extractUsage(parsed)

        -- Debug: Print token usage
        if config and config.features and config.features.debug and usage then
            print(string.format("[%s] Token usage: %s", provider, DebugUtils.formatUsage(usage)))
        end

        -- Use response parser to extract content.
        -- Wrapped: this runs inside a UIManager task, so an error in a provider
        -- transform unwinds past the scheduler and takes KOReader down with it
        -- (issue #111). A malformed response is worth a message, never a crash.
        if response_parser then
            local called_ok, parse_success, content, reasoning, web_search_used =
                pcall(response_parser, parsed)
            if not called_ok then
                logger.warn("Response parser error for", provider, ":", tostring(parse_success))
                finish(false, nil, T(_("Could not read the response from %1."), provider))
                return
            end
            if parse_success then
                finish(true, content, nil, reasoning, web_search_used, usage)
            else
                finish(false, nil, content)  -- content is error message when parse fails
            end
        else
            -- Fallback: just return the parsed response
            finish(true, parsed, nil, nil, nil, usage)
        end
    end

    -- Poll for completion using non-blocking read.
    -- read() on a non-blocking fd returns >0 data or 0 EOF; a -1 is graded off
    -- errno by readOutcome (B325), never assumed to be EAGAIN.
    -- This detects pipe close instantly without depending on waitpid,
    -- which can take minutes on some Android devices.
    local function pollForData()
        if completed or user_cancelled then
            return
        end

        -- Read all available data from the pipe. Exactly one of the ways out of
        -- this loop ("empty") proves the pipe holds nothing more, and that is
        -- what makes it safe to read a finished child as a finished answer.
        local pipe_empty = false
        local interrupts = 0
        while true do
            local bytes_read = tonumber(ffi.C.read(parent_read_fd, buffer_ptr, chunksize))
            -- Read errno ONCE: any later C call (strerror included) may clobber it.
            local err = (bytes_read and bytes_read < 0) and ffi.errno() or nil
            local outcome = readOutcome(bytes_read, err)
            if outcome == "data" then
                table.insert(response_data, ffi.string(buffer, bytes_read))
            elseif outcome == "eof" then
                -- EOF: subprocess closed write end, process response immediately
                processResponse()
                return
            elseif outcome == "interrupted" then
                -- A signal hit the read: NOTHING was read and the bytes are still
                -- in the pipe. Retry, and when the retries run out leave the rest
                -- for the next tick rather than falling through to the done-check,
                -- which would process the answer minus whatever is still queued.
                interrupts = interrupts + 1
                if interrupts >= MAX_READ_INTERRUPTS then
                    logger.dbg("KOAssistant: response pipe read interrupted",
                        interrupts, "times, resuming on the next poll")
                    break
                end
            elseif outcome == "empty" then
                -- EAGAIN/EWOULDBLOCK: no data available right now
                pipe_empty = true
                break
            else
                -- A real error (EIO, EBADF): the read will not start working, and
                -- what has arrived so far is not the answer. Say so instead of
                -- serving a truncated one.
                logger.warn("KOAssistant: response pipe read failed, errno", tostring(err),
                    err and ffi.string(ffi.C.strerror(err)) or "")
                finish(false, nil, T(_("Could not read the response from %1."), provider))
                return
            end
        end

        -- A tick that read nothing but interruptions made no progress. A run of
        -- them means the pipe is stuck, and since the done-check below is gated
        -- on a drained pipe there is nothing else to end the request.
        if pipe_empty then
            interrupted_polls = 0
        else
            interrupted_polls = interrupted_polls + 1
            if interrupted_polls >= MAX_INTERRUPTED_POLLS then
                logger.warn("KOAssistant: response pipe stuck on interrupted reads for",
                    interrupted_polls, "polls, giving up")
                finish(false, nil, T(_("Could not read the response from %1."), provider))
                return
            end
        end

        -- Fallback: check if subprocess exited (works on most devices). Only with
        -- the pipe drained: a read cut short by signals can still have the rest of
        -- the answer queued behind it.
        if pipe_empty and ffiutil.isSubProcessDone(pid) then
            processResponse()
            return
        end

        -- Continue polling
        poll_task = UIManager:scheduleIn(0.1, pollForData)
    end

    -- Start polling
    poll_task = UIManager:scheduleIn(0.1, pollForData)
end

--- Query the AI with message history
--- @param message_history table: List of messages
--- @param temp_config table: Configuration settings
--- @param on_complete function: Optional callback for async streaming mode - receives (success, content, error)
--- @param settings LuaSettings: Optional settings object for GUI API keys
--- @return string|table|nil response, string|nil error
--- When streaming is enabled and on_complete is provided, returns STREAMING_IN_PROGRESS marker
--- and calls on_complete(success, content, error) when stream finishes
local function queryChatGPT(message_history, temp_config, on_complete, settings)
    -- A translation by KOReader's translator, no model (B785): no provider, no
    -- key, no prompt. The job is taken off the config here, so it is one send:
    -- whatever this config sends later goes to its provider as ever.
    local machine_job = temp_config and temp_config.features and temp_config.features._machine_translate
    if machine_job then
        temp_config.features._machine_translate = nil
        if type(machine_job) == "table" and on_complete then
            -- through the whole-answer path: the same waiting message that
            -- moves, the same tap that stops it
            return require("koassistant.request.machine_translate").send(
                machine_job, temp_config, on_complete, handleNonStreamingBackground, STREAMING_IN_PROGRESS)
        end
    end

    -- Merge config with defaults
    local config = ConfigHelper:mergeWithDefaults(temp_config or CONFIGURATION)

    -- Validate configuration (no network needed)
    local valid, error = ConfigHelper:validate(config)
    if not valid then
        if on_complete then
            on_complete(false, nil, error)
            return STREAMING_IN_PROGRESS
        end
        return "Error: " .. error
    end

    local provider = config.provider
    local handler = handlers[provider]
    local is_custom_provider = false
    local custom_provider_config = nil

    -- If no built-in handler, check if it's a custom provider
    if not handler then
        -- Check for custom providers in settings
        if settings then
            local features = settings:readSetting("features") or {}
            local custom_providers = features.custom_providers or {}
            for _idx, cp in ipairs(custom_providers) do
                if cp.id == provider then
                    handler = handlers["custom_openai"]
                    is_custom_provider = true
                    custom_provider_config = cp
                    -- Its address, from the one the reader typed
                    config.base_url = ConfigHelper.serverChatUrl(cp.base_url)
                    break
                end
            end
        end
    end

    if not handler then
        local err = string.format("Provider '%s' not found", provider)
        if on_complete then
            on_complete(false, nil, err)
            return STREAMING_IN_PROGRESS
        end
        return "Error: " .. err
    end

    -- ONE model id per request (audit B3 / F3): the plan memo, the answer-budget
    -- mirror, the context-window hint and the handler on the wire all key off
    -- this string, or are all nil together. Resolved ONCE, here, because a bare
    -- config.model is nil on four routine routes (first API key save, removing
    -- the selected custom provider, clearing all custom providers, a tier pin
    -- the provider lacks) and the memo would then be written under the provider
    -- default and read under "?".
    -- Resolved AFTER the custom-provider lookup on purpose: a custom provider's
    -- default lives in its own entry, and the entry the router just matched is
    -- the exact list the resolver needs (a custom provider the settings do not
    -- list never gets this far). Built-ins need no list at all: getProviderDefaults
    -- answers them from ProviderDefaults.
    -- An id the provider no longer serves (ModelLists._retired) can still be stored
    -- outside the selected model, which the startup refresh moves: a favorite, an
    -- action's or a tier's pin, a provider's preferred default. It goes out as its
    -- replacement (a Qwen pin on qwen3-max answered 404 after 2026-10-10).
    if not is_custom_provider and type(config.model) == "string" then
        local replacement = require("koassistant.request.model_lists").retiredReplacement(provider, config.model)
        if replacement then
            logger.dbg("KOAssistant: retired model", config.model, "sent as", replacement)
            config.model = replacement
        end
    end
    local dispatch_model = ModelConstraints.dispatchModel({
        provider = provider, model = config.model,
        features = { custom_providers = custom_provider_config and { custom_provider_config } or nil },
    })

    -- Get API key for ordinary providers. OpenAI Subscription stores OAuth
    -- credentials separately and resolves/refreshes them only after WiFi is ready.
    if provider ~= "openai_codex" then
        config.api_key = getApiKey(provider, settings)
    end

    -- Check if API key is required
    local api_key_required = true
    if provider == "ollama" or provider == "openai_codex" then
        api_key_required = false
    elseif is_custom_provider and custom_provider_config then
        -- Custom providers can optionally not require an API key (for local servers)
        api_key_required = custom_provider_config.api_key_required ~= false
    end

    if provider == "openai_codex" then
        local OAuth = require("koassistant.api.openai_codex_oauth")
        if not settings or not OAuth.isConfigured(settings) then
            local err = require("ffi/util").template(
                _("OpenAI Subscription is not connected. Connect it in %1."),
                require("koassistant.ui.settings_schema").pathOf("api_keys", require("koassistant.request.model_lists").providerName(provider)))
            if on_complete then
                on_complete(false, nil, err)
                return STREAMING_IN_PROGRESS
            end
            return "Error: " .. err
        end
    elseif not config.api_key and api_key_required then
        local name = custom_provider_config and custom_provider_config.name
            or require("koassistant.request.model_lists").providerName(provider)
        local err = require("ffi/util").template(
            _("No API key found for provider %1. Set it in %2 or apikeys.lua"), name,
            require("koassistant.ui.settings_schema").pathOf("api_keys", name))
        if on_complete then
            on_complete(false, nil, err)
            return STREAMING_IN_PROGRESS
        end
        return "Error: " .. err
    end

    -- Ensure WiFi is connected before making the network request.
    -- When already connected, runWhenConnected calls the callback synchronously (no behavior change).
    -- When WiFi is off, shows the WiFi turn-on dialog and runs the callback after connection.
    local NetworkMgr = require("ui/network/manager")
    local query_return = STREAMING_IN_PROGRESS
    local function doQueryWithAuth()

    -- max_tokens self-heal (item 27): when the provider rejects the request
    -- because our max_tokens exceeds the model's real output cap or context
    -- room, the 400 states its numbers — parse them, resend at what they leave,
    -- and (for output caps) persist the ceiling into the derived caps cache so
    -- every later request on this model resolves right the first time. Curated
    -- data can't cover an open-ended model space ("All Models at…", custom
    -- providers); this converts each wrong guess into one extra second,
    -- permanently. Runs from both completion paths' failure branches, AFTER the
    -- user-cancel checks. One resend a query, two where the second refusal says
    -- more than the first (tryMaxTokensSelfHeal): a wrong parse then fails
    -- loudly instead of looping.
    local dispatchRequest
    local max_tokens_retry_done = false  -- or true, or the kind of refusal it answered
    -- Per-minute admission limits (docs/tpm_admission_plan.md): byte size of
    -- everything we send as text, for the plan-fit budget and the honest
    -- refusal arithmetic. Also feeds the stream settings' truncation check.
    local RateLimits = require("koassistant.request.rate_limits")
    -- The arithmetic itself lives in the module (audit B14): the pre-send notice
    -- and this dispatch-time cap must work from the same number by construction,
    -- and two hand copies of one sum is how the estimators drifted apart before.
    local prompt_chars, text_chars = RateLimits.promptChars(config.system and config.system.text, message_history)
    -- The answer budget the last dispatch carried when the plan capped it (nil =
    -- the handler's own default went out) — the refusal arithmetic needs it.
    local sent_budget = nil
    -- The READER's own answer budget, if this request carries one: an action pin
    -- (X-Ray's 65536) or a user parameter. Read here, from the caller's config,
    -- so that cutting it can be said out loud (audit F9) while a self-heal's own
    -- resend budget — which rewrites api_params on a copy — never is: the reader
    -- did not choose that number and would not recognize it.
    local pinned_budget = tonumber(config.api_params and config.api_params.max_tokens)
        or tonumber(config.additional_parameters and config.additional_parameters.max_tokens)
    -- The prompt's EXACT token count, once a refusal or a context 400 has stated
    -- it. The self-heal's resend budget is computed from it; the cap block must
    -- size the resend from the same number, because sizing it from the byte
    -- estimate again shrank the resend straight back to the budget the provider
    -- had just refused (verified against the stub: byte-identical resend).
    -- Until then: what an answer that looks things up knows of the size of its
    -- next request, from the provider's count of the last one (B1179).
    local exact_prompt_tokens = tonumber(config._prompt_tokens)
    local function tryMaxTokensSelfHeal(err)
        local parsed = ModelConstraints.parseMaxTokensError(err)
        -- Once a query, and once more where the server says more the second time: the model's
        -- longest answer or its window first, then how much of the window the text takes
        local says_more = parsed and (max_tokens_retry_done == "output_cap" and parsed.kind ~= "output_cap"
            or max_tokens_retry_done == "window" and parsed.kind == "context")
        if max_tokens_retry_done and not says_more then return false end
        if not parsed then
            -- Per-minute refusal. Two kinds, and only one of them is worth
            -- resending (audit B1):
            --   burst     "Used N" in the wording: the minute's allowance is
            --             already spent, so the bucket refills with TIME, not
            --             with a smaller request. Learn the allowance, then stop
            --             — the decorated error carries the wait-and-retry tip.
            --   admission prompt plus the requested answer budget did not fit.
            --             Deterministic, so a smaller budget can help; resend
            --             ONCE at a budget that fits, and when the prompt alone
            --             does not fit there is nothing to resend (the decorated
            --             error says which).
            -- OpenRouter's 402 first: it names the answer the remaining credits
            -- can pay for ("can only afford N"). Resend ONCE at that budget when
            -- it is worth an answer, recording nothing (a balance is not a
            -- plan). Below the floor there is nothing to resend; the decorated
            -- error then names the account (ModelConstraints.isBillingWall).
            local afford = RateLimits.parseAffordable(err)
            if afford then
                local sent = sent_budget or ModelConstraints.effectiveMaxTokens(provider, dispatch_model, config)
                if afford < RateLimits.FLOOR or (sent and afford >= sent) then
                    logger.warn("KOAssistant: credits cover an answer of", afford,
                        "tokens at most - no resend for", provider, dispatch_model or "?")
                    return false
                end
                max_tokens_retry_done = true
                logger.warn("KOAssistant: credits cover an answer of", afford, "tokens at most; refused budget",
                    sent or "?", "- resending at", afford, "for", provider, dispatch_model or "?")
                local retry_config = {}
                for k, v in pairs(config) do retry_config[k] = v end
                retry_config.api_params = {}
                for k, v in pairs(config.api_params or {}) do retry_config.api_params[k] = v end
                retry_config.api_params.max_tokens = afford
                sent_budget = afford
                dispatchRequest(retry_config)
                return true
            end
            local refusal = RateLimits.parseRefusal(err)
            if not refusal then return false end   -- numberless: nothing to learn
            local recorded = RateLimits.record(provider, dispatch_model,
                { limit_tokens = refusal.limit }, "refusal")
            logger.dbg("KOAssistant: per-minute refusal states allowance", refusal.limit,
                "for", provider, dispatch_model or "?", "- recorded:", tostring(recorded))
            if RateLimits.refusalKind(err) == "burst" then
                logger.dbg("KOAssistant: burst refusal (used", refusal.used or "?",
                    "of", refusal.limit, ") - no resend, the allowance refills with time")
                return false
            end
            local sent = sent_budget or ModelConstraints.effectiveMaxTokens(provider, dispatch_model, config)
            local budget = RateLimits.retryBudget(refusal, sent, prompt_chars)
            if not budget then
                logger.warn("KOAssistant: per-minute allowance", refusal.limit, "cannot admit this prompt (~",
                    RateLimits.promptTokensFromRefusal(refusal, sent) or RateLimits.estimateTokens(prompt_chars),
                    "tokens) - no resend for", provider, dispatch_model or "?")
                return false
            end
            max_tokens_retry_done = true
            exact_prompt_tokens = RateLimits.promptTokensFromRefusal(refusal, sent)
            logger.warn("KOAssistant: per-minute allowance", refusal.limit, "refused budget",
                sent or "?", "- resending at", budget, "for", provider, dispatch_model or "?")
            local retry_config = {}
            for k, v in pairs(config) do retry_config[k] = v end
            retry_config.api_params = {}
            for k, v in pairs(config.api_params or {}) do retry_config.api_params[k] = v end
            retry_config.api_params.max_tokens = budget
            sent_budget = budget
            dispatchRequest(retry_config)
            return true
        end
        max_tokens_retry_done = parsed.kind
        if parsed.kind == "output_cap" and dispatch_model then
            ModelConstraints.learnMaxOutput(provider, dispatch_model, parsed.cap)
        elseif parsed.limit and dispatch_model then
            -- The model's context window binds prompt + budget exactly like a
            -- per-minute allowance does; it is kept, so the next request on this
            -- model is sized up front instead of failing first (OpenRouter free
            -- models, #106 follow-up).
            ModelConstraints.learnWindow(provider, dispatch_model, parsed.limit,
                { custom_providers = custom_provider_config and { custom_provider_config } or nil })
        end
        local retry_at = parsed.cap or parsed.retry_at
        if parsed.kind == "window" then
            -- How long the text is the server did not say: the plugin's estimate, which
            -- is on the long side, and half of what was asked where even that is short.
            -- Nothing left beside the text: it is too long by itself
            retry_at = RateLimits.roomBeside(parsed.limit,
                math.max(RateLimits.estimateTokens(prompt_chars), parsed.prompt or 0))
            if not retry_at then return false end
            local sent = sent_budget or ModelConstraints.effectiveMaxTokens(provider, dispatch_model, config)
            if sent then retry_at = math.min(retry_at, math.floor(sent / 2)) end
        end
        if parsed.kind == "context" then exact_prompt_tokens = parsed.prompt end
        logger.warn("KOAssistant: max_tokens self-heal (" .. parsed.kind .. "), retrying at",
            retry_at, "for", provider, dispatch_model or "?")
        -- Copy-on-write (Config Copy Pattern): the retry value must not linger
        -- on the caller's config — a context-room value is valid for THIS
        -- prompt only, and output caps are served by the derived cache anyway.
        local retry_config = {}
        for k, v in pairs(config) do retry_config[k] = v end
        retry_config.api_params = {}
        for k, v in pairs(config.api_params or {}) do retry_config.api_params[k] = v end
        retry_config.api_params.max_tokens = retry_at
        dispatchRequest(retry_config)
        return true
    end

    -- A setting the provider refuses (B953). A request carries a few settings
    -- the plugin chose from what it knows of the model: reasoning off, a
    -- reasoning level, a forced tool call, a temperature. When the provider
    -- refuses one of them in a sentence that names it, the lesson is kept for
    -- this exact model (ModelConstraints.learnFromRefusal) and the request goes
    -- out again, ONCE per kind of setting in a query, as the lesson says. A
    -- model nobody described costs one refused request, once; every later
    -- request is right the first time. Reasoning is
    -- corrected where a request leaves (healedApiParams at the top of
    -- dispatchRequest: the parameters were baked before the lesson); the tool
    -- choice and the temperature are read by the body builders at each
    -- request. A second refusal of the same kind is shown as it is.
    local heal = {
        last = config,   -- the config the last dispatch was handed
        params = nil,    -- the parameters it went out with
        thinking_count = false,  -- it asked for a running count of its thinking (Anthropic)
        done = {},       -- kind of setting -> true
        unguided = false,  -- the reasoning setting, a guess for this model, was left out
        answering_now = false,  -- the reader tapped Answer now: this is the second send
    }
    -- The line that says what was kept about the model
    local function tellSetting(setting)
        local f = heal.last.features
        if f and (f._background_request or f.hidden_streaming) then return end
        local line = ({
            reasoning_off = _("This model always reasons: Off now sends its lowest level."),
            reasoning_param = _("This model takes no reasoning setting: none is sent now."),
            effort = _("This model lacks that reasoning level: the nearest is sent."),
            forced_tool = _("This model picks for itself whether to search the text."),
            temperature = _("This model takes no temperature: it is left out now."),
        })[setting]
        if line then
            require("ui/uimanager"):show(require("koassistant.ui.notice"):new{ text = line, timeout = 3 })
        end
    end
    -- Whether a turn that asked for a lookup went out without the thinking it came with
    local function leftThinkingOut()
        for _idx, msg in ipairs(message_history) do
            if msg.role == "assistant" and msg.tool_calls and type(msg.reasoning_content) == "string"
                    and msg.reasoning_content ~= "" then
                return not ModelConstraints.supportsCapability(provider, dispatch_model, "thinking_back")
            end
        end
        return false
    end
    local function trySettingSelfHeal(err)
        if type(dispatch_model) ~= "string" or dispatch_model == "" then return false end
        local decision = type(heal.params) == "table" and heal.params._reasoning or nil
        local says_reasoning = type(decision) == "table" and not decision.send_nothing
            and decision.axis ~= "none"
        local tools = heal.last.tools
        local refusal = ModelConstraints.parseSettingRefusal(err, {
            provider = provider,
            model = dispatch_model,
            reasoning = says_reasoning and decision.mode or nil,
            effort = says_reasoning and decision.effort or nil,
            forced_tool = type(tools) == "table" and tools.mode == "ANY"
                and not ModelConstraints.supportsCapability(provider, dispatch_model, "no_forced_tool_choice"),
            -- a model already known to take none was sent none
            temperature = not ModelConstraints.supportsCapability(provider, dispatch_model, "no_sampling_params"),
            thinking_count = heal.thinking_count,
            thinking_left_out = leftThinkingOut(),
        })
        if not refusal or heal.done[refusal.kind] then
            -- How a model nobody has tried is told to reason is a guess (B892):
            -- refused in words that name nothing known here, or refused again as
            -- the lesson has it, the request goes out once more without it. An
            -- answer then teaches (answered, below)
            local params = not heal.unguided
                and ModelConstraints.withoutGuessedReasoning(err, provider, dispatch_model, heal.params)
            if not params then return false end
            heal.unguided = true
            logger.warn("KOAssistant: a request with a reasoning setting was refused by", provider,
                dispatch_model, "- sending it again without")
            local plain = {}
            for k, v in pairs(heal.last) do plain[k] = v end
            plain.api_params = params
            dispatchRequest(plain)
            return true
        end
        if not ModelConstraints.learnFromRefusal(provider, dispatch_model, refusal) then return false end
        -- Nothing to send differently (the reader's own file decides for this
        -- model): the lesson is kept, the refusal is shown
        if refusal.kind == "reasoning"
                and not ModelConstraints.healedApiParams(provider, dispatch_model, heal.last.api_params) then
            return false
        end
        if refusal.kind == "forced_tool"
                and not ModelConstraints.supportsCapability(provider, dispatch_model, "no_forced_tool_choice") then
            return false
        end
        heal.done[refusal.kind] = true
        logger.warn("KOAssistant: the provider refused a setting (" .. refusal.setting .. ") for",
            provider, dispatch_model, "- kept for this model, sending again")
        tellSetting(refusal.setting)
        dispatchRequest(heal.last)
        return true
    end

    -- A whole answer came. Where it came only once the guessed reasoning setting
    -- was left out, the model takes none; and what its provider's list states
    -- about a model nobody has tried is read now, if that was never done (B892).
    -- (With a web search a provider may count the text once per search: no proof
    -- that more of it fits at once.)
    local function answered(usage, web_search_used)
        if type(usage) == "table" and not web_search_used
                and require("koassistant.request.model_overrides").outgrewWindow(
                    provider, dispatch_model, usage.total_tokens) then
            logger.dbg("KOAssistant: the window a refusal had named is outgrown for", provider, dispatch_model)
        end
        if heal.unguided then
            heal.unguided = false
            if ModelConstraints.learnFromRefusal(provider, dispatch_model,
                    { kind = "reasoning", setting = "reasoning_param" }) then
                tellSetting("reasoning_param")
            end
        end
        require("koassistant.request.model_overrides").factsWanted(provider, dispatch_model)
    end

    -- A model that takes no picture (B085). Nothing is sent again: an answer
    -- without the picture is worth nothing. The lesson is kept for this exact
    -- model and the error says to pick another one.
    local function pictureRefusal(err)
        if #require("koassistant.request.pictures").ofMessages(message_history) == 0 then return err end
        local text, refused = ModelConstraints.pictureRefusal(err, provider, dispatch_model)
        if refused then
            logger.warn("KOAssistant: the provider refused a picture for", provider, dispatch_model or "?",
                "- kept for this model")
        end
        return text
    end

    -- The parameter shadows the outer `config` on purpose: the body below is
    -- the original request flow, unchanged; the self-heal re-enters it with its
    -- corrected copy while the first pass uses the caller's config verbatim.
    dispatchRequest = function(config) --luacheck: ignore 431

    -- An answer that looks things up in the open text (B1073): the table its
    -- requests share, one window for all of them (StreamHandler:showStreamDialog)
    local lookups = type(config._lookups) == "function" and config._lookups() or nil

    -- What an earlier refusal taught about this model (B953): parameters baked
    -- before the lesson go out as the lesson says, on a copy; and so do lookups
    -- for a model that makes them only while it does not reason
    heal.last = config
    do
        local healed = type(dispatch_model) == "string"
            and ModelConstraints.healedApiParams(provider, dispatch_model, config.api_params,
                type(config.tools) == "table" and config.tools.specs ~= nil)
        if healed then
            -- an answer budget the size repair set stays: the provider stated it
            if max_tokens_retry_done then healed.max_tokens = config.api_params.max_tokens end
            local healed_config = {}
            for k, v in pairs(config) do healed_config[k] = v end
            healed_config.api_params = healed
            config = healed_config
        end
    end
    heal.params = config.api_params

    -- Plan-fit budget: when this session already knows the plan's per-minute
    -- allowance (headers of an earlier response, the "Test Model" probe, or
    -- a refusal), shrink the answer budget so prompt + budget is admitted.
    -- Only ever shrinks; unknown plan = request untouched (Config Copy Pattern).
    do
        -- Is a reader watching this request? Background fires, hidden streams
        -- (quiz) and the tool runner's gather phase (its own status window is
        -- up) must never raise a widget of their own.
        -- (Nor is a notice for each request of an answer that looks things up
        -- in the open text: its first one says it.)
        local attended = not (config.features and (config.features._background_request
            or config.features.hidden_streaming
            or config.features._suppress_loading_dialog)) and not (lookups and lookups.sent)
        -- On a second pass (a self-heal, Answer now) the notices below stay
        -- quiet: the reader already saw the first pass, "before sending" would
        -- be a lie on a resend, and the pin they would name is the retry
        -- budget, a number the reader never chose.
        local first_pass = not max_tokens_retry_done and next(heal.done) == nil and not heal.answering_now
        local window = ModelConstraints.learnedWindow(provider, dispatch_model)
        local cap = RateLimits.budgetCap(provider, dispatch_model, prompt_chars, exact_prompt_tokens, window)
        local current = ModelConstraints.effectiveMaxTokens(provider, dispatch_model, config)
        local capped, changed = RateLimits.applyCap(current, cap)
        if changed then
            local capped_config = {}
            for k, v in pairs(config) do capped_config[k] = v end
            capped_config.api_params = {}
            for k, v in pairs(config.api_params or {}) do capped_config.api_params[k] = v end
            capped_config.api_params.max_tokens = capped
            config = capped_config
            sent_budget = capped
            local limit, source = RateLimits.tightest(provider, dispatch_model, window)
            logger.dbg("KOAssistant: answer budget capped to", capped, "by the", source,
                "limit", limit, "for", provider, dispatch_model or "?")
            -- A deliberate pin that the plan cut is worth one visible line
            -- (audit F9 — X-Ray's 65536 pin went out at 1,077 tokens with a
            -- logger.dbg line as the only report). An unpinned default being
            -- sized down is the fix working as designed, and stays silent.
            if pinned_budget and attended and first_pass then
                local ok_ui, UIManager = pcall(require, "ui/uimanager")
                local ok_note, Notification = pcall(require, "koassistant.ui.notice")
                if ok_ui and ok_note then
                    local T = require("ffi/util").template
                    local text = T(source == "context"
                            and _("Answer budget reduced from %1 to %2 tokens to fit this model's context window.")
                            or _("Answer budget reduced from %1 to %2 tokens to fit your plan's per-minute limit."),
                        tostring(pinned_budget), tostring(capped))
                    UIManager:scheduleIn(0.8, function()
                        UIManager:show(Notification:new{ text = text })
                    end)
                end
            end
        end

        -- Say it BEFORE sending when the plan this session knows cannot admit
        -- the prompt at all (audit B14). The condition is budgetCap's own,
        -- asked ahead of time (allowance minus the prompt estimate minus the
        -- margin below the floor), so no threshold is invented and the notice
        -- can never disagree with the cap.
        -- The request still goes out: a stale memo, a burst-poisoned one or a
        -- wrong byte estimate must never become a permanent local refusal for a
        -- provider that would have answered, and the refusal-and-resend path is
        -- the second line of defence. Scheduled a beat late (the ollama
        -- warn-before-send precedent) so it lands on top of the loading or
        -- streaming window, with no timeout: tap to dismiss.
        local over_limit, over_est, over_source =
            RateLimits.promptExceedsPlan(provider, dispatch_model, prompt_chars, window, exact_prompt_tokens)
        if over_limit and attended and first_pass then
            logger.dbg("KOAssistant: prompt ~", over_est, "tokens does not fit the known", over_source,
                "limit", over_limit, "for", provider, dispatch_model or "?", "- sending anyway")
            local ok_ui, UIManager = pcall(require, "ui/uimanager")
            local ok_msg, InfoMessage = pcall(require, "ui/widget/infomessage")
            if ok_ui and ok_msg then
                local T = require("ffi/util").template
                local text
                if over_source == "context" then
                    text = T(_([[This request is larger than the model can read at once.

It is about %1 tokens (an estimate) and this model's context window is about %2 tokens, so it may be refused. It is being sent anyway. If it is refused, the error explains what to change.]]),
                        tostring(over_est), tostring(over_limit))
                else
                    text = T(_([[This request is larger than your plan allows.

It is about %1 tokens (an estimate) and your %2 plan allows about %3 tokens a minute, so it may be refused. It is being sent anyway. If it is refused and the refusal states its numbers, KOAssistant sends it again once with a smaller answer budget when the text itself fits. Otherwise the error explains what to change.]]),
                        tostring(over_est), tostring(provider), tostring(over_limit))
                end
                UIManager:scheduleIn(0.8, function()
                    UIManager:show(InfoMessage:new{ text = text })  -- no timeout: tap to dismiss
                end)
            end
        end
    end

    if lookups then lookups.sent = true end

    local success, result = pcall(function()
        return handler:query(message_history, config)
    end)

    if not success then
        if on_complete then
            on_complete(false, nil, tostring(result))
            return STREAMING_IN_PROGRESS
        end
        return "Error: " .. tostring(result)
    end

    -- Check if result is a function (streaming mode)
    -- Also check for table with _stream_fn (streaming with metadata, e.g., OpenAI reasoning requested)
    -- Or table with _background_fn and _non_streaming (non-streaming background request)
    local stream_fn = nil
    local stream_reasoning_requested = nil
    local non_streaming_bg_fn = nil
    local response_parser = nil
    heal.thinking_count = type(result) == "table" and result._thinking_count == true

    if type(result) == "function" then
        stream_fn = result
    elseif type(result) == "table" then
        if result._stream_fn then
            stream_fn = result._stream_fn
            if result._reasoning_requested then
                stream_reasoning_requested = { _requested = true, effort = result._reasoning_effort }
            end
        elseif result._background_fn and result._non_streaming then
            -- Non-streaming background request
            non_streaming_bg_fn = result._background_fn
            response_parser = result._response_parser
        end
    end

    -- Answer now (B547): a button that has this request asked again without
    -- what comes before its words, where there is any of that to leave out.
    -- This request has ended then, and the next one's answer is this send's.
    -- (Lookups can be skipped as well: the tool runner then asks for an answer
    -- from what was found.)
    local can_answer_now = config._can_answer_now == true and AnswerNow.canSkip(heal.last)
        or lookups ~= nil and config._answering_now ~= true
    local function answerNow()
        if lookups then return lookups.answerNow() end
        heal.answering_now = true
        local now
        now, message_history = AnswerNow.request(heal.last, message_history)
        dispatchRequest(now)
    end

    -- Handle non-streaming background request (allows cancellation)
    if non_streaming_bg_fn then
        handleNonStreamingBackground(
            non_streaming_bg_fn,
            provider,
            function(bg_success, content, err, reasoning, web_search_used, usage)
                if not bg_success and (tryMaxTokensSelfHeal(err) or trySettingSelfHeal(err)) then return end
                if bg_success then answered(usage, web_search_used) else err = pictureRefusal(err) end
                if on_complete then
                    on_complete(bg_success, content, err, reasoning, web_search_used, usage)
                end
            end,
            response_parser,
            config,
            dispatch_model,
            can_answer_now and answerNow or nil
        )
        return STREAMING_IN_PROGRESS
    end

    if stream_fn then
        -- Handler returned a background request function for streaming
        -- Import StreamHandler and process the stream
        local StreamHandler = require("koassistant.request.stream_handler")
        local stream_handler = lookups and lookups.window and lookups.window.handler or StreamHandler:new()

        -- Get streaming settings
        local stream_settings = {
            -- Off unless the reader turned it on (B752): an answer is read
            -- from its first page while the rest arrives. An answer that is
            -- data (an X-Ray build's JSON) is read by nobody: its window
            -- follows the text, which is the only sign the build is alive
            stream_auto_scroll = config.features and (config.features.stream_auto_scroll == true
                or config.features.plain_streaming == true),
            stream_page_scroll = config.features and config.features.stream_page_scroll ~= false,
            stream_keep_read_position = config.features and config.features.stream_keep_read_position ~= false,
            large_stream_dialog = config.features and config.features.large_stream_dialog ~= false,
            response_font_size = config.features and config.features.markdown_font_size or 20,
            poll_interval_ms = config.features and config.features.stream_poll_interval or 125,
            display_interval_ms = config.features and config.features.stream_display_interval or 250,
            enable_emoji_icons = config.features and config.features.enable_emoji_icons ~= false,
            debug = config.features and config.features.debug,
            hidden_streaming = config.features and config.features.hidden_streaming,
            -- Input-truncation detection: ollama reports how many prompt tokens
            -- it actually evaluated, so comparing that against what we sent
            -- PROVES a prompt was cut to fit the server's context window,
            -- instead of guessing from a token estimate.
            provider_name = provider,
            -- The resolved id (audit B3): stream_handler records the plan
            -- headers under settings.model, and ollama's observed-context write
            -- reads it too, so a bare config.model here would file everything a
            -- streamed request learns in the "?" bucket the cap never reads.
            model = dispatch_model,
            prompt_chars = text_chars,
            -- Round 27: the label/note round 26 added rode config.features but
            -- were never copied into stream_settings, so every hidden stream
            -- still announced itself as quiz generation on the device
            hidden_streaming_label = config.features and config.features.hidden_streaming_label,
            hidden_streaming_note = config.features and config.features.hidden_streaming_note,
            -- The model's thinking stays off the screen (BookToolRunner.hidesThinking)
            hide_thinking = config._hide_thinking == true,
            -- The action's name for the window title (buildUnifiedRequestConfig
            -- sets it; a freeform question has none)
            request_title = config.features and config.features.loading_action_name,
            -- The Answer now button; the request sent for it says so while it
            -- waits
            answer_now = can_answer_now,
            answering_now = config._answering_now == true,
            -- Markdown while streaming (B562): the answer rendered as it streams,
            -- unless the setting is off, the answer is data or its window shows
            -- Plain Text (StreamMarkdown.applies has the rule); the render reads
            -- the features (the fonts, math) and the alignment
            stream_markdown = require("koassistant.request.stream_markdown").applies(config.features),
            features = config.features,
            text_align = config.features and config.features.text_align,
            -- Stop keeps the words that had come (B1030), except where half an
            -- answer is of no use: one that is data, one nobody sees, one its
            -- run can only take whole (an action's whole_answer)
            stop_keeps = not (config._whole_answer or config.features
                and (config.features.hidden_streaming or config.features.plain_streaming)),
            -- A request that may leave its window (B930): the offer it
            -- carries gives the window its Background button
            background = require("koassistant.ui.background_tasks").offerOf(config),
            lookups = lookups,
        }

        -- Streaming is async - show dialog and call on_complete when done
        stream_handler:showStreamDialog(
            stream_fn,
            provider,
            dispatch_model,
            stream_settings,
            function(stream_success, content, err, reasoning_content, stream_web_search_used, usage)
                -- (Asked before user_interrupted: that button sets both.)
                if stream_handler.answer_now_requested then
                    answerNow()
                    return
                end
                if stream_handler.user_interrupted then
                    if on_complete then on_complete(false, nil, _("Request cancelled by user.")) end
                    return
                end

                if not stream_success then
                    -- Self-heal before surfacing: finishStream has already
                    -- closed the stream dialog, so the retry opens a fresh one.
                    if tryMaxTokensSelfHeal(err) or trySettingSelfHeal(err) then return end
                    -- Debug: keep the undecorated extracted error in the log for
                    -- quota forensics (the streaming raw body never reaches here).
                    if config.features and config.features.debug then
                        logger.warn("KOAssistant: stream failed:",
                            err and tostring(err):sub(1, 2000) or "(no error text)")
                    end
                    local emsg = ModelConstraints.decorateRequestError(
                        err or "Unknown streaming error", provider, dispatch_model, config)
                    if on_complete then on_complete(false, nil, pictureRefusal(emsg)) end
                    return
                end

                -- Determine reasoning to pass:
                -- 1. If reasoning_content is a string → captured reasoning (Anthropic, DeepSeek, Gemini)
                -- 2. If stream_reasoning_requested → OpenAI format { _requested = true, effort = "..." }
                -- 3. Otherwise → nil
                local reasoning_info = reasoning_content or stream_reasoning_requested

                answered(usage, stream_web_search_used)
                if on_complete then on_complete(true, content, nil, reasoning_info, stream_web_search_used, usage) end
            end
        )

        -- Return marker indicating streaming is in progress
        return STREAMING_IN_PROGRESS
    end

    -- Non-streaming response - handle both string and structured result (with reasoning/web_search)
    local content = result
    local reasoning = nil
    local web_search_used = nil

    -- Check if result is a structured response with metadata
    if type(result) == "table" then
        if result._has_reasoning then
            -- Confirmed reasoning (Anthropic, DeepSeek, Gemini): actual reasoning content returned
            content = result.content
            reasoning = result.reasoning
        elseif result._reasoning_requested then
            -- Requested reasoning (OpenAI): we sent the param but API doesn't expose content
            content = result.content
            -- Pass special marker to indicate reasoning was requested (not confirmed)
            reasoning = { _requested = true, effort = result._reasoning_effort }
        end
        -- Check for web search used
        if result.web_search_used then
            web_search_used = true
            content = result.content or content
        end
    end

    if on_complete then
        -- Pass reasoning as 4th argument, web_search_used as 5th when available
        on_complete(true, content, nil, reasoning, web_search_used)
    end
    query_return = result

    end -- dispatchRequest

    return dispatchRequest(config)

    end -- doQueryWithAuth

    local function doQuery()
        -- A run the reader started in the background (B930) leaves here, with
        -- the connection up and nothing left to ask. Any sooner, a "no" to
        -- KOReader's question about Wi-Fi, which drops this function without
        -- a word, would leave a row in the list that never ends
        local offer = require("koassistant.ui.background_tasks").offerOf(config)
        if offer then offer:begin() end
        if provider ~= "openai_codex" then
            return doQueryWithAuth()
        end
        require("koassistant.api.openai_codex_oauth").resolveAccessTokenAsync(settings, function(auth, oauth_err)
            if not auth then
                local err = oauth_err or "OpenAI Subscription authentication failed."
                if on_complete then on_complete(false, nil, err) end
                query_return = "Error: " .. err
                return
            end
            config.api_key = auth.access_token
            config.oauth = auth
            doQueryWithAuth()
        end)
        return STREAMING_IN_PROGRESS
    end

    -- Background requests never prompt (update-checker precedent): the auto-update
    -- fire pre-checked isWifiOn(), and a drop inside the schedule window should fail
    -- silently in the subprocess — runWhenConnected would raise the WiFi dialog.
    if config.features and config.features._background_request then
        doQuery()
    else
        NetworkMgr:runWhenConnected(doQuery)
    end

    return query_return
end

return {
    query = queryChatGPT,
    isStreamingInProgress = isStreamingInProgress,
    decodeResponseBody = decodeResponseBody,
    readOutcome = readOutcome,
}
