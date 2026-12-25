--[[--
Automatic X-Ray: the unified checkpoint engine's pure pieces + cross-instance
session state (docs/xray_background_plan.md + xray_ecosystem_plan.md item 23).

Grid math and gate helpers are pure (quiz_chapters precedent — no KOReader
deps, unit-testable). The module additionally holds file-local session state
that must survive ReaderUI plugin-instance teardown on book switch
(`last_attempt`, the in-flight flag, the subprocess cancel handle, the build
chain, and the session failure/success trace): per-instance `self._*` state
would reset the rate limit on every book hop and orphan the in-flight flag.
main.lua owns all event wiring and disk reads.
]]

local XrayAuto = {}

-- Defaults (xray_background_plan.md §10: threshold/cap/cooldown are user dials now;
-- these values back the schema defaults and any state without stamped dials)
XrayAuto.THRESHOLD = 0.05        -- min progress delta before an update is worth firing
XrayAuto.MAX_DELTA = 0.25        -- cap: bigger gaps stay manual (the popup shows size/cost)
XrayAuto.RATE_LIMIT_S = 15 * 60  -- min seconds between background attempts
XrayAuto.JUMP_GUARD_PAGES = 5    -- quiz pattern: a TOC jump moves many pages, a turn 1-3
XrayAuto.SETTLE_TURNS = 5        -- page turns in a row after a jump until the reader reads there (followPage)
XrayAuto.SCHEDULE_DELAY_S = 3    -- defer the fire off the page-turn tick
XrayAuto.CATCHUP_DELAY_S = 30    -- session-start catch-up delay (update-checker pattern)
-- (The flight WATCHDOG was retired 2026-08-05, maintainer: a kill is lossy —
-- the provider bills the request anyway — and slow is not stuck (#90 local
-- models; big one-shots). True hangs are rare and covered: the child's own
-- socket timeouts self-resolve dead connections, every in-progress state has
-- a tap-to-cancel row, and book close cancels the flight.)
XrayAuto.RETRY_DELAY_S = 60      -- item 45: transient-failure retry wait per ladder step.
XrayAuto.RETRY_MAX_WAIT_S = 600  -- a provider-named wait past this holds no build session
XrayAuto.STEP_RETRIES = 2        -- B322: silent retries per step before the chain stops

--- The wait before the next retry of a failed step, or nil when the step's
--- budget is spent (the chain stops with its notice). The second retry waits
--- twice as long (B322: a reporter saw 1-3 stops per 40 checkpoints, each
--- healing on a later resume). Pure.
--- @param retried number retries already made for this step
--- @param wait number|nil the first wait (retryDelayFor); nil = no retry
--- @return number|nil seconds
function XrayAuto.nextRetryWait(retried, wait)
  if not wait or retried >= XrayAuto.STEP_RETRIES then return nil end
  return math.min(wait * (retried + 1), XrayAuto.RETRY_MAX_WAIT_S)
end

-- B897: a step that failed for the network (no connection yet, a name that
-- did not resolve, a connection that broke) waits for the connection, never
-- the fixed minute: a short wait, then a look for it. A build that waits is
-- parked as a sleep parks it (setAwaitingNetwork), and looked for: where the
-- system brings the connection up by itself KOReader sends no event.
XrayAuto.NET_FAIL_WAITS = { 10, 30 }  -- seconds before the first look after the step's first, second failure
XrayAuto.NET_POLL_FAST_S = 5          -- then a look this often, for NET_POLL_FAST_N looks (a minute),
XrayAuto.NET_POLL_FAST_N = 12
XrayAuto.NET_POLL_SLOW_S = 30         -- then this often,
XrayAuto.NET_POLL_MAX_N = 30          -- up to this many looks in all (ten minutes): then the build stops

--- The wait before a step that failed for the network is looked at again, or
--- nil when the step's tries are spent (STEP_RETRIES, the budget every kind of
--- failure shares: a connection that broke mid-answer was paid for). Pure.
--- @param retried number retries already made for this step
--- @return number|nil seconds
function XrayAuto.networkRetryWait(retried)
  if retried >= XrayAuto.STEP_RETRIES then return nil end
  return XrayAuto.NET_FAIL_WAITS[retried + 1] or XrayAuto.NET_FAIL_WAITS[#XrayAuto.NET_FAIL_WAITS]
end

--- The wait before a waiting build's next look for the connection, or nil
--- when it has looked long enough (the build stops, with its Resume). Looks
--- are counted, not seconds: a device that slept through the wait has not
--- looked. Pure.
--- @param looks number looks already made
--- @return number|nil seconds
function XrayAuto.nextNetworkPoll(looks)
  if looks >= XrayAuto.NET_POLL_MAX_N then return nil end
  return looks < XrayAuto.NET_POLL_FAST_N and XrayAuto.NET_POLL_FAST_S or XrayAuto.NET_POLL_SLOW_S
end

--- Seconds the one retry waits: the provider's own delay when it named one
--- (the wording, or the retry-after header: RateLimits.retryAfter), plus a
--- second of slack, else RETRY_DELAY_S. nil = the provider asked for longer
--- than RETRY_MAX_WAIT_S, so the retry is a guaranteed second refusal and the
--- step stops instead (the resume rows stay). Pure.
--- @param err string|nil the failure text
--- @param provider string|nil
--- @param model string|nil
--- @return number|nil seconds
function XrayAuto.retryDelayFor(err, provider, model)
  local named = require("koassistant.request.rate_limits").retryAfter(err, provider, model)
  if not named then return XrayAuto.RETRY_DELAY_S end
  local wait = math.ceil(named) + 1
  if wait < 2 then wait = 2 end
  if wait > XrayAuto.RETRY_MAX_WAIT_S then return nil end
  return wait
end
                                 -- Field specimen (2026-08-03): a Gemini 503 healed on a
                                 -- resume 76s later — one 60s retry makes that invisible.

-- Cross-instance session state (file-local module state, NOT self._*)
local last_attempt = nil   -- stamped at SCHEDULE time, not fire time
local in_flight = false
local in_flight_file = nil -- which book the flight belongs to (popup display scoping, T8)
local cancel_fn = nil
local last_failure = nil   -- { file = path, message = string }
local last_ladder_stop = nil -- { file, step, total, kind } — why the chain last paused (item 45)
local session_updates = 0
local cancelled = false    -- set when an actual flight was cancelled (close/tap-to-cancel)
local discarded = false    -- set by the completion guard when it rejects the write
local slept = false        -- set when a flight was stopped because the device went to sleep

-- Windows that show this state (the X-Ray popup's build and update rows, the
-- shared version rows, the version cards) redraw when it changes: main.lua
-- sets the slot, and every transition below calls it. The slot only
-- schedules; nothing runs inside the transition.
XrayAuto.on_state_change = nil
local function changed()
  if type(XrayAuto.on_state_change) == "function" then
    pcall(XrayAuto.on_state_change)
  end
end

--- Resolve the user dials (schema: Reading & Library → X-Ray) into gate values.
--- Pure; fallbacks MUST match the schema defaults (5% / 25% / 15 min). An inverted
--- window (max < min) clamps to max = min rather than silently never firing.
--- @param features table settings features (may be nil)
--- @return table { min_gap, max_gap, cooldown_s }
function XrayAuto.dialsFromFeatures(features)
  local f = features or {}
  local min_gap = (tonumber(f.xray_auto_min_gap) or 5) / 100
  local max_gap = (tonumber(f.xray_auto_max_gap) or 25) / 100
  if max_gap < min_gap then max_gap = min_gap end
  return {
    min_gap = min_gap,
    max_gap = max_gap,
    cooldown_s = (tonumber(f.xray_auto_cooldown) or 15) * 60,
  }
end

-- (Round 21, unified checkpoint engine — plan item 23: the old shouldFire
-- threshold/cap gate matrix is RETIRED with the to-position auto-update path.
-- The scheduler's rule is now the one-ahead invariant, checked in
-- main.lua:_xrayAutoOnPageUpdate against in-memory state; the place read (followPage),
-- cooldown, and in-flight gates survive as the pieces below.)

--- Cooldown gate for the auto scheduler (stamped at SCHEDULE time via
--- markScheduled, same as before). Pure over module state + arguments.
--- @param cooldown_s number|nil seconds (nil = RATE_LIMIT_S)
--- @param now number os.time()
--- @return boolean true when a new schedule is allowed
function XrayAuto.cooldownElapsed(cooldown_s, now)
  if not last_attempt or not now then return true end
  return (now - last_attempt) >= (tonumber(cooldown_s) or XrayAuto.RATE_LIMIT_S)
end

--- The auto scheduler's work list (round 21): every missing grid point up to
--- and including ONE past the reader — the one-ahead invariant. Pure prefix
--- slice over an already-planned grid; the parallel sparse labels array keeps
--- its indices (a prefix never shifts them).
--- @param rungs table ascending grid targets (planBuildRungs/snap output)
--- @param position number reader position 0..1
--- @param labels table|nil sparse parallel chapter labels
--- @return table truncated rungs, table truncated labels
function XrayAuto.truncateToOneAhead(rungs, position, labels)
  local pos = tonumber(position) or 0
  local out, out_labels = {}, {}
  for idx, t in ipairs(rungs or {}) do
    out[#out + 1] = t
    if labels and labels[idx] then out_labels[#out] = labels[idx] end
    if t > pos + XrayAuto.LADDER_TOLERANCE then break end
  end
  return out, out_labels
end

--- Stamp the rate limit at SCHEDULE time (several page turns can pass the gates
--- inside the deferral window; only the first may schedule).
--- B261: the inverse of markScheduled. The stamp was set at every schedule
--- AND chain start but never cleared, so a completed chain left the
--- page-turn trigger declining silently for a whole cooldown. Cooldown now
--- means "minimum time between ATTEMPTS after a decline/failure/cancel":
--- a chain that completes clears it, and an explicit enable clears it.
function XrayAuto.clearScheduled()
  last_attempt = nil
end

function XrayAuto.markScheduled(now)
  last_attempt = now
end

function XrayAuto.beginFlight(file)
  in_flight = true
  in_flight_file = file
  changed()
end

function XrayAuto.endFlight()
  in_flight = false
  in_flight_file = nil
  cancel_fn = nil
  changed()
end

function XrayAuto.isInFlight()
  return in_flight
end

--- Which book the current flight belongs to (nil when idle or unknown). The
--- gate stays global — one background request at a time — but popup DISPLAY
--- scopes to the file so another book's flight can't gray out this book's rows.
function XrayAuto.inFlightFile()
  return in_flight_file
end

--- Store the cancel handle returned by the silent request path (gpt_query
--- `config._register_cancel`). Called from inside the request machinery.
function XrayAuto.registerCancel(fn)
  cancel_fn = fn
end

--- Cancel a background request in flight (document close, tap-to-cancel rows).
--- Safe no-op when idle. The completion guard makes a straggler write
--- impossible either way.
function XrayAuto.cancelInFlight()
  if cancel_fn or in_flight then
    -- Only a real cancellation marks the flag — an idle close must not poison the
    -- NEXT fire's outcome classification
    cancelled = true
  end
  if cancel_fn then
    local fn = cancel_fn
    cancel_fn = nil
    pcall(fn)
  end
  in_flight = false
  in_flight_file = nil
  changed()
end

--- The device is going to sleep with a request on the wire (AskGPT:onSuspend,
--- only where KOReader turns Wi-Fi off for the sleep, so the request can never
--- complete): the same kill as cancelInFlight, marked as a sleep instead of a
--- cancel, so the fire callbacks keep a checkpoint build alive for the
--- reconnect rather than ending it or recording a failure. Only a SENT
--- request (its cancel handle registered) is killed: a step still being
--- prepared (in flight, no handle yet: the large-request warning waiting for
--- the reader) is left alone and returns false.
--- @return boolean true when a request was killed
function XrayAuto.cancelForSleep()
  if not cancel_fn then return false end
  slept = true
  local fn = cancel_fn
  cancel_fn = nil
  pcall(fn)
  in_flight = false
  in_flight_file = nil
  changed()
  return true
end

--- Consume-once outcome markers so the fire callback classifies results honestly
--- (plan §6: the visible trace must not record a guard-discard as a success, nor a
--- book-close cancel as a failure).
function XrayAuto.markDiscarded()
  discarded = true
end

--- @return boolean cancelled, boolean discarded, boolean slept
function XrayAuto.consumeOutcomeFlags()
  local c, d, s = cancelled, discarded, slept
  cancelled, discarded, slept = false, false, false
  return c, d, s
end

function XrayAuto.recordFailure(file, message)
  last_failure = { file = file, message = message }
  changed()
end

function XrayAuto.clearFailure()
  last_failure = nil
  changed()
end

--- Session-scoped "last auto-update failed" trace for the scope popup.
--- @param file string book path to match
--- @return string|nil failure message
function XrayAuto.lastFailure(file)
  if last_failure and last_failure.file == file then
    return last_failure.message or "failed"
  end
  return nil
end

function XrayAuto.recordSuccess(file)
  session_updates = session_updates + 1
  if last_failure and last_failure.file == file then
    last_failure = nil
  end
  changed()
end

--- Classify a request-failure message into a short reason kind (item 45).
--- Wire-neutral: matches HTTP status classes and generic phrasings, never one
--- provider's exact wording. Pure.
---
--- The size classes CONSULT the parsers that already own those wordings rather
--- than re-matching their sentences (audit B2b, F36): the string handed in has
--- been through decorateRequestError, so the retry decision used to be driven by
--- the plugin's own advice paragraph and came out exactly inverted (Cerebras's
--- per-minute refusal graded "rate limited" and bought a useless 60-second
--- retry, only because the appended tip contained the words "rate limit"; Groq's
--- #106 refusal graded "other" and named no reason at all). An admission refusal
--- and a context/output-cap 400 are deterministic, so transient is false: the
--- retry would be a guaranteed second failure.
--- @param err string|nil The error text (handler-formatted, e.g. "gemini/…: HTTP 503: …")
--- @return string kind "aborted"|"no_text"|"over_limit"|"nothing_built"|"cut_off"|"billing"|"too_large"|"overloaded"|"rate_limited"|"server_error"|"timeout"|"network"|"bad_json"|"other"
--- @return boolean transient True when a short wait plausibly heals it (retry-worthy)
function XrayAuto.classifyStopReason(err)
  local text = type(err) == "string" and err:lower() or ""
  -- The plugin's own pre-send abort sentinels (koassistant/ui/dialogs.lua raises
  -- "background: …" BEFORE any request goes out): a deliberate local skip, not a
  -- model failure. Same test the scheduled path already uses. Without it such
  -- a sentence can match a pattern below ("truncated") and be reported to the
  -- reader as an "unusable response" for a request never sent.
  if text:find("^background:") then
    -- B335: a step whose range holds no book text (a scanned file, pages of
    -- images) is named, so the reader knows no retry will help
    if text:find("^background: no book text") then return "no_text", false end
    -- A step whose text one of the reader's limits would cut: the sentence
    -- after it says which (ContextExtractor.cutWords)
    if text:find("^background: over the limit") then return "over_limit", false end
    return "aborted", false
  end
  -- B353/B378: the model built nothing from a create step's text and the
  -- step could not be skipped (the build's goal, or the skip budget spent)
  if text:find("^nothing to build from") then return "nothing_built", false end
  -- B362: the answer ran past its length limit; the same step cuts off
  -- again, so no retry
  if text:find("^answer cut off") then return "cut_off", false end
  -- Inline requires: both modules are pure and loadable from here, and this file
  -- deliberately keeps no file-level dependency on the api/constraints layer.
  local RateLimits = require("koassistant.request.rate_limits")
  local ModelConstraints = require("koassistant.request.model_constraints")
  -- An account wall (credits, balance, a spending cap: ModelConstraints.isBillingWall)
  -- is neither transient nor a size problem: no wait heals it, so the chain
  -- stops and the stop names the account. Checked before the per-minute family
  -- because OpenAI's insufficient_quota also says "quota".
  if ModelConstraints.isBillingWall(err) then
    return "billing", false
  end
  -- Per-minute token refusals are graded off their NUMBERS (RateLimits.refusalKind):
  -- an admission refusal (the request alone exceeds the allowance) is
  -- deterministic; a burst (the allowance is spent for now, or the wording
  -- states no numbers, as Anthropic's and Gemini's do) refills with time and is
  -- exactly the failure the one 60-second retry can heal. Only outside that
  -- family does a size signature mean "too large", and never beside a "Used N"
  -- count (a daily bucket that also says "reduce your message size").
  local refusal_kind = RateLimits.refusalKind(err)
  if refusal_kind == "admission" then
    return "too_large", false
  end
  if refusal_kind == "burst" then
    return "rate_limited", true
  end
  if not RateLimits.hasUsedCount(err) and (ModelConstraints.parseMaxTokensError(err)
      or ModelConstraints.isSizeError(err)) then
    return "too_large", false
  end
  if text:find("http 503", 1, true) or text:find("overload", 1, true)
      or text:find("high demand", 1, true) or text:find("capacity", 1, true) then
    return "overloaded", true
  end
  if text:find("http 429", 1, true) or text:find("rate limit", 1, true)
      or text:find("quota", 1, true) or text:find("resource_exhausted", 1, true) then
    return "rate_limited", true
  end
  if text:find("http 50%d") then
    return "server_error", true
  end
  if text:find("timed out", 1, true) or text:find("timeout", 1, true) then
    return "timeout", true
  end
  -- "cannot reach": the request's own words for a server it never got to
  -- (BaseHandler: "Cannot reach <address>: <the socket's reason>"). The reason
  -- for a name that did not resolve ("host or service not provided", a
  -- connection still coming up) has none of the other words, and was read as
  -- "other": the build stopped at once instead of waiting (B897)
  if text:find("connect", 1, true) or text:find("network", 1, true)
      or text:find("socket", 1, true) or text:find("ssl", 1, true)
      or text:find("wifi", 1, true) or text:find("resolve host", 1, true)
      or text:find("cannot reach", 1, true) then
    return "network", true
  end
  -- The plugin's own "Empty response from <provider>" (#111): nothing came back
  -- at all. Every cause is an aberration of one attempt rather than a property
  -- of the request — a connection dropped mid-answer, a child that died before
  -- writing, a proxy that answered 200 with no body — so the same request sent
  -- again is the one thing likely to heal it. Matched on the three-word plugin
  -- wording, not a bare "empty response", and unanchored because the string can
  -- arrive decorated with a provider/model prefix.
  if text:find("empty response from", 1, true) then
    return "empty_response", true
  end
  if text:find("not a valid x%-ray json") or text:find("json", 1, true)
      or text:find("truncated", 1, true) or text:find("rung not saved", 1, true) then
    return "bad_json", false
  end
  return "other", false
end

--- Session-scoped "why the checkpoint chain last paused" (item 45): recorded
--- on failure stops AND (2026-08-15, A5) explicit cancels and book-close
--- interruptions; cleared when a chain (re)starts for the file.
--- @param build table|nil the stopping build session: its goal rides along, so
---   a Resume re-plans that build, not the whole book (B389)
function XrayAuto.recordLadderStop(file, info, build)
  -- rebuild (2026-08-15): a PRE-SWAP rebuild chain that stops must resume as a
  -- rebuild — without the flag the resume row restarted it as a plain extend
  -- of the very lineage the rebuild was replacing
  local rungs = type(build) == "table" and build.rungs or nil
  last_ladder_stop = { file = file, step = info and info.step,
    total = info and info.total, kind = info and info.kind,
    rebuild = info and info.rebuild,
    goal = rungs and rungs[#rungs] or nil,
    goal_label = rungs and build.labels and build.labels[#rungs] or nil,
    one_shot = build and build.one_shot or nil,
    to_position = build and build.to_position or nil,
    book_info = build and build.book_info }
  changed()
end

--- @return table|nil { step, total, kind, rebuild, goal, ... } for this file
function XrayAuto.lastLadderStop(file)
  if last_ladder_stop and last_ladder_stop.file == file then
    return last_ladder_stop
  end
  return nil
end

--- B389: what a Resume starts, from the stop it resumes: the stopped build
--- again (its goal, one request or a chain, to the reader's position or not;
--- a pre-swap rebuild stays a rebuild). Before, every Resume planned to the
--- end of the book. nil = no Resume: the same plan cannot get past this stop
--- (the text up to its goal gave the model nothing to build from, or has no
--- text), only reading on changes that. No stop = continue to the end.
--- @param stop table|nil lastLadderStop(file)
--- @return table|nil opts for AskGPT:_startXrayLadderBuild
function XrayAuto.resumeOpts(stop)
  if not stop then return {} end
  if stop.kind == "nothing_built" or stop.kind == "no_text" then return nil end
  local goal = tonumber(stop.goal)
  local bounded = goal and goal < 1.0 - 0.005
  return {
    rebuild = stop.rebuild or nil,
    target = bounded and goal or nil,
    target_label = bounded and stop.goal_label or nil,
    one_shot = stop.one_shot or nil,
    to_position = stop.to_position or nil,
    book_info = stop.book_info,
  }
end

function XrayAuto.sessionUpdateCount()
  return session_updates
end

--- Derive background-update eligibility from a fresh per-action "xray" cache entry
--- (the entry the update machinery and scope popup key off). Pure; caller does the
--- disk read. Mirrors the manual incremental path's skips (dialogs.lua): missing
--- entry, complete-track, ai_knowledge source, and legacy non-JSON caches never
--- background-update.
--- @param entry table|nil ActionCache.get(file, "xray") result
--- @param is_json_fn function (result_string) -> boolean  (XrayParser.isJSON)
--- @return boolean eligible, number|nil cached_progress
function XrayAuto.eligibilityFromEntry(entry, is_json_fn)
  if not entry or not entry.result then return false, nil end
  if entry.full_document then return false, nil end
  if entry.source_mode == "ai_knowledge" then return false, nil end
  -- An imported story guide's view (B840) is no model's work: never updated
  if require("koassistant.artifacts.action_cache").isStoryGuide(entry) then return false, nil end
  if is_json_fn and not is_json_fn(entry.result) then return false, nil end
  local p = tonumber(entry.progress_decimal)
  if not p or p >= 1.0 then return false, nil end
  return true, p
end

-- ========================= Version ladder (create-ahead) =========================
-- xray_ecosystem_plan.md §5 decisions 10/11 + §6 slice 1 (ref #73 #90). Pure rung
-- math + the build-chain session state live here (same cross-instance rationale as
-- the flight state above); ladder file I/O lives in koassistant/artifacts/action_cache.lua.

XrayAuto.LADDER_SPACING = 0.10   -- rung boundaries every 10% (baseline; formula below can widen OR narrow)
XrayAuto.LADDER_TOLERANCE = 0.005
-- Promotion reach (2026-08-25 device round, ref #90): a rung may install only
-- once the reader has REACHED its coverage. Rung positions are snapped to
-- three decimals, so half a snap unit is the whole allowance for "reached
-- exactly"; LADDER_TOLERANCE here installed rungs up to half a percent
-- (a few pages) ahead of the reader, and an alias folded from those pages
-- went live before the reader met it.
XrayAuto.PROMOTE_TOLERANCE = 0.0005
-- Build lag (2026-08-25, maintainer): the NEXT checkpoint starts building only
-- once the reader is this far PAST the newest built one, i.e. after it has
-- installed (PROMOTE_TOLERANCE) and the dedup ask has shown. The point is
-- that install and build are never simultaneous, and that the build bases
-- on the LIVE copy (edits ride into every later rung). A couple of page
-- turns; 1% felt like too many on device.
XrayAuto.BUILD_LAG = 0.003
XrayAuto.LADDER_MIN_RUNG_PAGES = 45  -- P2(a) floor: a rung must cover at least ~this many pages
                                     -- (round 10: 30 -> 45 — every rung pays a fixed re-send
                                     -- overhead, so short books get fewer, larger calls;
                                     -- 10% baseline now starts at 450pp, not 300)
XrayAuto.LADDER_MAX_RUNG_PAGES = 100 -- P2(a) v2 ceiling: one rung should not extract much more than this
XrayAuto.LADDER_MIN_SPACING = 0.05   -- call-count bound: never more than ~20 rungs, even on monster books
XrayAuto.LADDER_MAX_SPACING = 0.50   -- tiny books still get a midpoint + final rung
XrayAuto.LADDER_SNAP_WINDOW = 0.03   -- P3: chapter-end snap distance (±3%; narrows with tight spacing)
XrayAuto.LADDER_SEED_MIN = 0.03      -- round 19: absolute noise floor; the EFFECTIVE seed floor is max(this, spacing/2) — item 38 E7

--- P2(a) formula v2 (§7, device round 2): rung spacing targets a pages-per-rung
--- band. The 10% baseline is narrowed on long books so a single rung never
--- extracts much more than LADDER_MAX_RUNG_PAGES (call SIZE bound — a 1500-page
--- book gets ~7% rungs, not 150-page deltas), widened on short books by the
--- min-pages floor (a novella must not burn a call on a 10-page slice). Spacing
--- is clamped to [LADDER_MIN_SPACING, LADDER_MAX_SPACING]: the floor bounds call
--- COUNT on monster books (size may exceed the ceiling there — the two bounds
--- can't both hold, and count wins past ~2000 pages), the cap keeps tiny books
--- at two rungs. Rounded to whole percents (the cost dialog displays it).
--- @param total_pages number|nil document page count
--- @return number spacing ratio (LADDER_MIN_SPACING..LADDER_MAX_SPACING)
function XrayAuto.ladderSpacingFor(total_pages)
  local pages = tonumber(total_pages)
  if not pages or pages <= 0 then return XrayAuto.LADDER_SPACING end
  local spacing = math.min(XrayAuto.LADDER_SPACING, XrayAuto.LADDER_MAX_RUNG_PAGES / pages)
  spacing = math.max(spacing, XrayAuto.LADDER_MIN_RUNG_PAGES / pages)
  spacing = math.floor(spacing * 100 + 0.5) / 100
  if spacing < XrayAuto.LADDER_MIN_SPACING then return XrayAuto.LADDER_MIN_SPACING end
  if spacing > XrayAuto.LADDER_MAX_SPACING then return XrayAuto.LADDER_MAX_SPACING end
  return spacing
end

--- P3 (§7): snap rung targets to chapter-end boundaries so versions read as
--- "up to the end of a chapter" instead of an arbitrary percent. Pure.
--- Boundaries above 1 - SNAP_WINDOW are ignored (a rung that close to the end
--- is the final rung's job) — which also guarantees the 1.0 rung survives the
--- ordering pass below. A target that lands within the update path's 1%
--- engagement threshold of its predecessor (or the base) is dropped: two rungs
--- collapsing onto one chapter build it once.
--- @param rungs table planLadderRungs output (ascending ratios, last = 1.0)
--- @param boundaries table|nil ascending { ratio, title } chapter ends; fewer than 3 = unusable TOC, no-op
--- @param base_progress number|nil the build base (0..1)
--- @param spacing number|nil the rung spacing (formula v2: narrow spacings shrink
--- the snap distance to 40% of a step so ±window never spans adjacent targets;
--- nil keeps the full LADDER_SNAP_WINDOW — the pre-v2 behavior)
--- @return table targets (ascending ratios), table labels (sparse, parallel: labels[i] = chapter title of targets[i])
function XrayAuto.snapLadderRungs(rungs, boundaries, base_progress, spacing)
  if type(boundaries) ~= "table" or #boundaries < 3 then
    return rungs, {}
  end
  local window = XrayAuto.LADDER_SNAP_WINDOW
  if tonumber(spacing) and spacing * 0.4 < window then
    window = spacing * 0.4
  end
  local targets, labels = {}, {}
  local prev = tonumber(base_progress) or 0
  for _idx, target in ipairs(rungs) do
    local snapped, label = target, nil
    if target < 1.0 - XrayAuto.LADDER_TOLERANCE then
      local best_d
      for _b, b in ipairs(boundaries) do
        local ratio = tonumber(b.ratio)
        if ratio and ratio <= 1.0 - XrayAuto.LADDER_SNAP_WINDOW then
          local d = math.abs(ratio - target)
          if d <= window and (not best_d or d < best_d) then
            best_d = d
            snapped = math.floor(ratio * 1000 + 0.5) / 1000
            label = b.title
          end
        end
      end
    end
    if snapped > prev + 0.01 then
      targets[#targets + 1] = snapped
      if label then labels[#targets] = label end
      prev = snapped
    end
  end
  return targets, labels
end

--- Even-grid normalization (device rounds 2026-08-05: a 12% grid produced
--- 96% + 100%, a 24% grid likewise 96% — terminal slivers a quarter of a step
--- wide). Adjust spacing to the nearest whole-number division of the goal span
--- so the last regular multiple lands ON the goal: spacing' = goal /
--- round(goal/spacing). Count stays within half a step of nominal (12% → 12.5%
--- x 8 instead of 12% x 8 + a 4% sliver; 24% → 25% x 4; a 45% novella grid →
--- 50% x 2 instead of 45/90/100). Pure.
--- @param spacing number|nil rung spacing 0..1 (nil = LADDER_SPACING)
--- @param goal number|nil build goal (nil/invalid = 1.0)
--- @return number normalized spacing
function XrayAuto.normalizedSpacing(spacing, goal)
  local s = tonumber(spacing)
  if not s or s <= 0 then s = XrayAuto.LADDER_SPACING end
  local g = tonumber(goal)
  if not g or g <= 0 or g > 1.0 then g = 1.0 end
  local n = math.floor(g / s + 0.5)
  if n < 1 then n = 1 end
  return g / n
end

--- Plan the rung targets for a build: multiples of `spacing` above
--- `base_progress`, plus a final 1.0. Pure; rounded to 3 decimals so float drift
--- never produces 0.30000000000000004-style targets. Spacing is even-grid
--- normalized against the goal (normalizedSpacing) so the final step is a full
--- step, never a sliver.
--- The first rung must sit at least HALF a step ahead of the base (maintainer
--- 2026-07-26: an X-Ray at 48% must not get a 50% rung — a near-boundary rung
--- spends a whole call on a near-duplicate; the base version itself covers that
--- neighborhood in the version set, staying live until promotion ring-archives
--- it). Half-spacing also always clears the update path's 1% engagement
--- threshold, and scales if spacing ever becomes a dial.
--- @param base_progress number|nil 0..1 (nil/0 = build from nothing)
--- @param spacing number|nil override (default LADDER_SPACING)
--- @return table Ascending array of target ratios (empty when base is ≥ ~99%)
function XrayAuto.planLadderRungs(base_progress, spacing, target_end)
  local base = tonumber(base_progress) or 0
  -- Round 16 (unified creation flow): optional target bounds the build — cover
  -- a huge section in prefix steps without paying for the rest of the book yet.
  -- nil/invalid = 1.0 (the pre-target behavior; resume later can extend).
  local goal = tonumber(target_end)
  if not goal or goal <= 0 or goal > 1.0 then goal = 1.0 end
  spacing = XrayAuto.normalizedSpacing(spacing, goal)
  -- Within 1% of the goal the update path wouldn't engage — nothing to build
  if base >= goal - 0.01 then return {} end
  local rungs = {}
  local n = math.floor((base + spacing / 2 - 1e-9) / spacing) + 1
  local target = math.floor(n * spacing * 1000 + 0.5) / 1000
  while target < goal - XrayAuto.LADDER_TOLERANCE do
    rungs[#rungs + 1] = target
    n = n + 1
    target = math.floor(n * spacing * 1000 + 0.5) / 1000
  end
  rungs[#rungs + 1] = goal
  return rungs
end

--- Round 19 (maintainer: "no openable X-Ray until the first checkpoint"): a
--- from-nothing build whose reader sits BELOW the first spacing rung gets a SEED
--- rung exactly at the reading position, so the very first finished checkpoint
--- is promotable and the reader has a live X-Ray right away. Pure.
--- Returns nil when a base exists (something is already live/promotable), when
--- the reader hasn't read HALF A STEP yet (item 38 E7: the seed is a call like
--- any rung, so the grid's half-step economics apply to it too — floor =
--- max(LADDER_SEED_MIN, spacing/2); a flat 3% floor let a 4% reader on a
--- 50%-spacing novella buy a two-page checkpoint right next to the intro, which
--- already serves that reader), when the reader sits AT or PAST the first
--- spacing rung (round 22, D1: the grid itself has a promotable point then — a
--- seed there would swallow every grid point below it into ONE unbounded
--- request), or when the position is within the goal's engagement threshold
--- (the goal rung IS the seed then). The seed deliberately never snaps to a
--- chapter boundary ahead of the reader — a seed past the position could not
--- promote.
--- @param base_progress number|nil build base 0..1 (nil/0 = from nothing)
--- @param position number|nil reading position 0..1
--- @param goal number|nil build target (nil = 1.0)
--- @param spacing number|nil rung spacing (nil = LADDER_SPACING) — floor and ceiling
--- @param force boolean|nil rebuild chains (2026-08-15): the swap at rung 1
--- replaces the live X-Ray, so the reader MUST get a promotable rung right
--- away — the half-step economics floor yields to the absolute minimum
--- (without this, a reader below step/2 lost their live artifact until the
--- chain reached the first spacing rung)
--- @return number|nil seed ratio (3 decimals)
function XrayAuto.seedForBuild(base_progress, position, goal, spacing, force)
  local base = tonumber(base_progress) or 0
  if base >= 0.01 then return nil end
  local pos = tonumber(position)
  -- The NORMALIZED step (the actual grid) — a reader between the nominal and
  -- normalized first rung must still get a seed, or D1's "grid has a
  -- promotable point" premise fails for them
  local step = XrayAuto.normalizedSpacing(spacing, goal)
  if not pos or pos < (force and XrayAuto.LADDER_SEED_MIN
      or math.max(XrayAuto.LADDER_SEED_MIN, step / 2)) then return nil end
  if pos >= step then return nil end
  local g = tonumber(goal)
  if not g or g <= 0 or g > 1.0 then g = 1.0 end
  if pos >= g - 0.01 then return nil end
  return math.floor(pos * 1000 + 0.5) / 1000
end

--- Full build plan incl. the seed: the tail is planned FROM the seed, so the
--- half-spacing rule naturally drops a spacing rung the seed already covers
--- (a seed at 12% with 15% spacing plans 30% next, not 15%). Pure.
--- @return table ascending rung targets (seed first when present), number|nil seed
function XrayAuto.planBuildRungs(base_progress, spacing, target_end, position, force_seed)
  local seed = XrayAuto.seedForBuild(base_progress, position, target_end, spacing, force_seed)
  local rungs = XrayAuto.planLadderRungs(seed or base_progress, spacing, target_end)
  if seed then table.insert(rungs, 1, seed) end
  return rungs, seed
end

--- Whether a build from nothing starts with the introduction (the premise alone, safe to open
--- at any place), one more request: only where the reader would have nothing to open without it,
--- the plan's first checkpoint being ahead of them. Further into the book the first checkpoint
--- is theirs at once, and with spoiler protection off any checkpoint is (B664). Pure.
--- @param first number|nil the plan's first checkpoint 0..1
--- @param place number|nil how far the reader has read 0..1
--- @param follows boolean the X-Ray follows the reader's place (AskGPT:_xrayFollowsPlace)
--- @return boolean
function XrayAuto.wantsIntro(first, place, follows)
  if not (follows and tonumber(first)) then return false end
  return first > (tonumber(place) or 0) + XrayAuto.PROMOTE_TOLERANCE
end

--- Round 22 (T2): the auto scheduler's pure decision core — everything
--- _fireXrayAutoCheckpoints derives before planning the grid. Pure over its
--- inputs; the caller does the disk reads.
--- state = {
---   entry         = ActionCache.get(file, "xray") result (or nil),
---   ladder        = ActionCache.getXrayLadder(file) array,
---   base_progress = ActionCache.highestXrayLadderProgress(ladder),
---   position      = reading position 0..1 (nil = unknown),
---   goal          = raw per-book coverage goal (validated here),
---   is_json       = XrayParser.isJSON (or nil to skip the format check),
--- }
--- @return table {
---   base            highest usable build base (nil = from nothing),
---   has_intro       an intro exists (live or rung),
---   has_any         a NON-intro artifact exists (D1: intro-only books are
---                   still a first spend for the create guard and the ask),
---   goal            validated goal or nil (= whole book),
---   plan_intro      the book has neither a checkpoint nor an intro: one comes
---                   first where the reader needs it (wantsIntro decides),
---   build           true when the engine should build now,
---   lineage_blocked / reason ("no_position"|"goal_reached"|"ahead")
---                   set when it should not,
--- }
function XrayAuto.planAutoWork(state)
  local out = { base = tonumber(state.base_progress) }
  local entry = state.entry
  -- A book that shows an imported story guide (B840): nothing is built over or
  -- beside it, whatever its one rung looks like as a base (the rung is the
  -- guide's own next view, not a checkpoint a build could continue from)
  do
    local ActionCache = require("koassistant.artifacts.action_cache")
    if ActionCache.isStoryGuide(entry) or ActionCache.isStoryGuide((state.ladder or {})[1]) then
      out.lineage_blocked = true
      return out
    end
  end
  if entry and entry.result and not entry.intro then
    if entry.full_document or entry.source_mode == "ai_knowledge"
        or (state.is_json and not state.is_json(entry.result)) then
      -- Different lineage (complete-track / AI-knowledge / legacy text):
      -- automation never builds over or beside it
      if out.base == nil then
        out.lineage_blocked = true
        return out
      end
    else
      local p = tonumber(entry.progress_decimal)
      if p and (out.base == nil or p > out.base) then out.base = p end
    end
  end
  out.has_intro = false
  out.has_any = (entry and entry.result and not entry.intro) and true or false
  for _idx, r in ipairs(state.ladder or {}) do
    if r.intro then out.has_intro = true else out.has_any = true end
  end
  local goal = tonumber(state.goal)
  if goal and (goal <= 0.01 or goal >= 0.995) then goal = nil end
  out.goal = goal
  local pos = tonumber(state.position)
  if not pos then
    out.reason = "no_position"
    return out
  end
  if (out.base or 0) >= (goal or 1.0) - 0.01 then
    out.reason = "goal_reached"
    return out
  end
  -- One-ahead invariant: a built checkpoint (or live coverage) ahead of the
  -- reader means there is nothing to do yet. "Ahead" reaches BUILD_LAG behind
  -- the reader: the next build waits until the newest rung has installed and
  -- the reader moved a few pages past it.
  local ahead = false
  for _idx, r in ipairs(state.ladder or {}) do
    local p = tonumber(r.progress_decimal)
    if p and r.result and not r.intro and p + XrayAuto.BUILD_LAG > pos then
      ahead = true break
    end
  end
  if not ahead and entry and entry.result and not entry.intro then
    local p = tonumber(entry.progress_decimal)
    if p and p + XrayAuto.BUILD_LAG > pos then ahead = true end
  end
  if ahead then
    out.reason = "ahead"
    return out
  end
  out.plan_intro = out.base == nil and not out.has_intro
  out.build = true
  return out
end

--- Rungs that evidence a BUILD CHAIN (item 40): ladder/auto products incl. the
--- intro; legacy rungs predate producer stamping and were all chain-built, so
--- nil counts. Manual folds (slice 2) are timeline points, NOT chain evidence —
--- a lone manual update must never surface "Resume building checkpoints". Pure.
--- @param ladder table Rung array (any order)
--- @return number count
function XrayAuto.chainRungCount(ladder)
  local n = 0
  for _idx, rung in ipairs(ladder or {}) do
    if rung.producer ~= "manual" then n = n + 1 end
  end
  return n
end

--- Whether the X-Ray popup offers "Resume building checkpoints…" by hand: a
--- chain with a checkpoint built, short of the book's end and of its own goal,
--- whose stop the same plan can get past, while automatic building is off for
--- the book (with it on the build goes on as the reader reads, and its paused
--- row is the door back). A cancel earlier in the session does not hide the
--- row (B896): the reader who stopped a build may take it up again at once,
--- as the cancel's own notice says. Pure; both copies of the popup ask here.
--- @param o table { auto_on, rungs = chain checkpoints built, highest = the
---   furthest one (0..1), goal = the book's own goal (0..1) or nil, stop =
---   lastLadderStop(file) }
--- @return boolean
function XrayAuto.manualResumeOffered(o)
  if o.auto_on then return false end
  if (tonumber(o.rungs) or 0) <= 0 then return false end
  local highest = tonumber(o.highest) or 0
  if highest >= 1.0 - 0.005 then return false end
  local goal = tonumber(o.goal)
  if goal and highest >= goal - 0.01 then return false end
  return XrayAuto.resumeOpts(o.stop) ~= nil
end

--- Pick the rung to promote into the live cache: the highest rung at-or-below
--- the reading position (½% tolerance) that is AHEAD of the live entry. Rungs
--- ahead of the reader never qualify under the default TRACK posture (spoiler
--- by definition — same rule as nearestCheckpointIndex); full-document entries
--- never qualify. 50(f): under the FULL posture (spoiler protection off for
--- the book) pass opts.ahead_ok — the position ceiling drops and the pick is
--- simply the highest built rung ahead of the live entry.
--- @param ladder table Rung array (any order)
--- @param live_progress number|nil live cache progress 0..1
--- @param position number|nil reading position 0..1 (may be nil with ahead_ok)
--- @param opts table|nil { ahead_ok = true } → drop the position ceiling
--- @return table|nil rung entry
function XrayAuto.pickPromotableRung(ladder, live_progress, position, opts)
  local ahead_ok = (opts and opts.ahead_ok) or false
  if type(position) ~= "number" and not ahead_ok then return nil end
  local best, best_p
  for _idx, rung in ipairs(ladder or {}) do
    local p = tonumber(rung.progress_decimal)
    if p and not rung.full_document
        and (ahead_ok or p <= position + XrayAuto.PROMOTE_TOLERANCE)
        and p > (tonumber(live_progress) or 0) + XrayAuto.LADDER_TOLERANCE then
      if not best_p or p > best_p then
        best, best_p = rung, p
      end
    end
  end
  return best
end

--- B1078: a checkpoint the reader passed over. It was there and within reach
--- when they installed an older version by hand (the live entry's stamps,
--- ActionCache.promoteXrayLadderRung and restoreXrayCheckpoint): it does not
--- come back by itself. One reached since, or built since, does.
--- @param rung table a checkpoint
--- @param live table|nil the X-Ray the reader has
--- @return boolean
function XrayAuto.passedOver(rung, live)
  local place, at = live and tonumber(live.passed_over), live and tonumber(live.passed_at)
  return place ~= nil and at ~= nil
    and (tonumber(rung.progress_decimal) or 0) <= place + XrayAuto.PROMOTE_TOLERANCE
    and (tonumber(rung.timestamp) or 0) <= at
end

--- The version a book that follows its reader shows at `position`: the highest
--- built checkpoint at-or-below it and, before the first checkpoint, the
--- introduction when the ladder has one (premise only, safe at any place).
--- It is what an X-Ray the newest-first rule installed ahead goes BACK to:
--- when spoiler protection comes back on, and when the reader picks "Follow
--- my reading position" with protection off (B929).
--- @param ladder table Rung array (any order)
--- @param position number reading position 0..1
--- @return table|nil rung entry (nil: nothing at-or-below the reader)
function XrayAuto.rungAtPosition(ladder, position)
  local rung = XrayAuto.pickPromotableRung(ladder, 0, position)
  if rung then return rung end
  if type(position) ~= "number" then return nil end
  for _idx, r in ipairs(ladder or {}) do
    if r.intro and r.result then return r end
  end
  return nil
end

--- B282 (2026-09-06): true when a built rung sits BETWEEN the live coverage
--- and the rung the reader is crossing — the reader swung past built content
--- with no jump seen (a book that opened far past its X-Ray; a jump itself
--- waits for its page turns, followPage). Crossing the very NEXT rung
--- after live is reading, whatever the spacing: the max-gap dial (25%) used
--- to refuse it for good on a spacing above the dial, since it compares the
--- reader against the installed coverage and that distance IS the spacing.
--- Same rung filter as pickPromotableRung. No promotable rung = nothing to
--- guard.
--- @param ladder table Rung array (any order)
--- @param live_progress number|nil live cache progress 0..1
--- @param position number reading position 0..1
--- @return boolean
function XrayAuto.skippedBuiltRung(ladder, live_progress, position)
  local pick = XrayAuto.pickPromotableRung(ladder, live_progress, position)
  if not pick then return false end
  local pick_p = tonumber(pick.progress_decimal)
  local floor = (tonumber(live_progress) or 0) + XrayAuto.LADDER_TOLERANCE
  for _idx, rung in ipairs(ladder or {}) do
    local p = tonumber(rung.progress_decimal)
    if p and not rung.full_document and p > floor
        and p < pick_p - XrayAuto.LADDER_TOLERANCE then
      return true
    end
  end
  return false
end

--- Pick the ONE rung the identification peek may read (B269, 2026-08-25):
--- the LOWEST built rung that is past the live coverage AND whose coverage
--- reaches the reading position — the checkpoint covering the stretch the
--- reader is in right now. Never the newest: a ladder built to 100% used
--- to identify an early minor character from the 100% entry, where they
--- were already an alias of the revealed identity (issue #90). No position
--- = no peek; a rung not built yet = the name is simply unknown for now.
--- Shared by the card resolver, the marks index and the exact-route index
--- so marked == resolvable holds.
--- @param ladder table Rung array (any order)
--- @param live_progress number|nil live cache progress 0..1
--- @param position number|nil reading position 0..1
--- @return table|nil rung entry
function XrayAuto.pickAheadRung(ladder, live_progress, position)
  if type(position) ~= "number" then return nil end
  local live_p = tonumber(live_progress) or 0
  local best, best_p
  for _idx, rung in ipairs(ladder or {}) do
    local p = rung.full_document and 1.0 or tonumber(rung.progress_decimal)
    if p and rung.result and not rung.intro
        and p > live_p + XrayAuto.LADDER_TOLERANCE
        and p + XrayAuto.LADDER_TOLERANCE >= position then
      if not best_p or p < best_p then
        best, best_p = rung, p
      end
    end
  end
  return best
end

--- Whether a chain step landed (B354): only a checkpoint the step saved
--- itself counts, a rung at its target (or an introduction for the intro
--- step) stamped at or after the step started. The highest rung on disk was
--- not enough: before a rebuild's swap the old lineage is still there, and a
--- step the model refused passed on it. Pure.
--- @param ladder table rung array (ActionCache.getXrayLadder)
--- @param target number the step's target
--- @param is_intro boolean the introduction step
--- @param started number os.time() when the step fired
--- @return boolean
function XrayAuto.stepWritten(ladder, target, is_intro, started)
  for _idx, r in ipairs(ladder or {}) do
    if r.result and (tonumber(r.timestamp) or 0) >= started then
      if is_intro then
        if r.intro then return true end
      elseif not r.intro
          and (tonumber(r.progress_decimal) or 0) >= target - XrayAuto.LADDER_TOLERANCE then
        return true
      end
    end
  end
  return false
end

--- The update base of a cached request (B336). A checkpoint step continues
--- from the base its fire path chose (the newest built rung or the live
--- X-Ray, never an introduction) and creates from scratch without one; any
--- other request continues from the live entry.
--- @param message_data table the request's markers (_ladder_build, _ladder_base, _ladder_fresh)
--- @param get_live function returns the live cache entry (called only when it may serve)
--- @return table|nil entry
function XrayAuto.updateBaseFor(message_data, get_live)
  if message_data._ladder_base then return message_data._ladder_base end
  if message_data._ladder_build or message_data._ladder_fresh then return nil end
  return get_live()
end

-- Build-chain session state (module-local, survives instance teardown like the
-- flight state — though a book close cancels the chain anyway). One build at a
-- time, plugin-wide.
local ladder_build = nil  -- { file, rungs = {targets}, idx, total, cancel_requested }

--- Can this book's X-Ray be built in checkpoints, started by hand or by itself as the reader
--- reads (Automatic X-Ray)? Every open book's can, a PDF's and a DjVu's as well (B956). THE answer
--- for a start, and for every button and sentence that offers checkpoints, a build's Resume or an
--- update behind the page. Pure.
--- @param document table|nil KOReader's open document
--- @return boolean
function XrayAuto.buildsCheckpoints(document)
  return document ~= nil and document.info ~= nil
end

--- Whether Automatic X-Ray is at work for the open book: its setting (BookSettings.resolveXrayAuto,
--- the setting alone) on a book it can build for. THE reader of the two together.
--- @param document table|nil KOReader's open document
--- @param doc_settings table|nil the book's settings
--- @param features table|nil
--- @return boolean on, boolean create_allowed
function XrayAuto.automaticOn(document, doc_settings, features)
  if not doc_settings or not XrayAuto.buildsCheckpoints(document) then return false, false end
  local on, create_allowed = require("koassistant.books.book_settings").resolveXrayAuto(doc_settings, features)
  return on, create_allowed
end

--- @return table|nil the active build state (nil when idle)
function XrayAuto.ladderBuild()
  return ladder_build
end

--- A chain that is actually working: an active build not parked for the
--- network (onSuspend sets awaiting_network). A parked build has nothing in
--- flight and fires nothing until the reconnect, so the automatic installs
--- (page-turn promotion) may run around it; on a Kobo, Wi-Fi stays off after
--- waking unless the reader restores it, and the parking can last the session.
--- @return boolean
function XrayAuto.chainBusy()
  return ladder_build ~= nil and not ladder_build.awaiting_network
end

--- Everything the windows showing this state display, as one string (a window
--- redraws only when it differs): while a chain runs, its step and parking
--- (the build row stands in for the update rows, so a step's flight is not
--- shown); otherwise the book the update in flight belongs to; the last
--- failure and chain stop always.
--- @return string
function XrayAuto.stateStamp()
  local b = ladder_build
  local run = "-"
  if b then
    run = table.concat({ "b", tostring(b.file), tostring(b.step or b.idx), tostring(b.total),
      b.awaiting_network and "w" or "", b.cancel_requested and "c" or "" }, ":")
  elseif in_flight then
    run = "f:" .. tostring(in_flight_file)
  end
  local f, st = last_failure, last_ladder_stop
  return table.concat({ run,
    f and (tostring(f.file) .. ":" .. tostring(f.message)) or "-",
    st and table.concat({ tostring(st.file), tostring(st.kind), tostring(st.step) }, ":") or "-",
  }, "|")
end

--- @param labels table|nil sparse array parallel to rungs (snapLadderRungs output):
--- labels[i] = chapter title for rungs[i], carried into each rung's cache entry
--- @param opts table|nil { intro = true } → an INTRODUCTORY step runs before
--- rung 1 (round 20; planned by wantsIntro): it reads the same opening slice
--- as rung 1 but writes a premise-only rung at progress 0, openable at any
--- position. { has_intro = true } = the book has one already. The display
--- total counts it; `idx` stays the RUNG index (the intro never consumes it),
--- `step` is the display step number. { silent = true } (round 21) → an auto
--- scheduler chain: routine progress/completion toasts are gated on the
--- xray_auto_notify opt-in (failures stay visible either way).
--- { rebuild = true } (deferred-rebuild fix 2026-08-14) → this chain REPLACES
--- the current X-Ray lineage, but touches NOTHING until its first rung
--- succeeds: the rung fire plans from scratch (ignoring the live artifact and
--- old rungs), and the rung WRITE performs the swap exactly once — archive
--- the outgoing live, clear the old ladder, then store (`rebuild_swapped`
--- flips there). A chain cancelled or failed before that leaves the book
--- exactly as it was. The old eager archive+clear at the confirm destroyed a
--- live X-Ray and an unarchived checkpoint on a build the user then DECLINED
--- (device 2026-08-14) — nothing may be destroyed before a run completes.
function XrayAuto.beginLadderBuild(file, rungs, labels, opts)
  local total = #rungs + ((opts and opts.intro) and 1 or 0)
  ladder_build = { file = file, rungs = rungs, labels = labels, idx = 1,
    total = total,
    -- Planned as ONE request: every surface words it as a background
    -- generation, never a chain. Fixed here, because total shrinks when a
    -- front-matter step leaves the plan (B353) and a chain stays a chain.
    single_step = (total == 1) or nil,
    intro_pending = (opts and opts.intro) or nil,
    -- An introduction is planned or there already: a skipped step adds none
    has_intro = (opts and (opts.intro or opts.has_intro)) or nil,
    silent = (opts and opts.silent) or nil,
    rebuild = (opts and opts.rebuild) or nil,
    -- It brings an X-Ray further that is there (never a rebuild): its stop says so
    goes_on = (opts and opts.goes_on) or nil,
    -- 2026-08-15: a commissioned one-shot installs its goal rung at completion
    -- regardless of the promotion posture (the user explicitly asked for that
    -- coverage) — the completion handler keys off this flag
    one_shot = (opts and opts.one_shot) or nil,
    -- A run option (B345) on a one-shot build: its rung runs on that model
    run_variant = (opts and opts.one_shot and opts.run_variant) or nil,
    -- The kinds the build's start was allowed once (B395): every rung it
    -- planned runs under them, never the automatic continuation
    data_once = (opts and opts.data_once) or nil,
    -- The Send book info switch of the chat window it was started from, when
    -- the reader touched it there (false = the book is not named): every rung
    -- it planned keeps it, and so does its Resume (B1003); an automatic build
    -- follows the book's own setting
    book_info = opts and opts.book_info,
    -- Planned to the reader's position (no introduction step): a Resume
    -- re-plans it the same way (B389)
    to_position = (opts and opts.to_position) or nil,
    -- B353: a follow chain's whole grid (the rungs are its prefix to one
    -- ahead of the reader); a front-matter skip takes its next point
    grid = (opts and opts.grid) or nil,
    grid_labels = (opts and opts.grid_labels) or nil,
    step = 1 }
  -- A (re)start supersedes the last pause reason (item 45)
  if last_ladder_stop and last_ladder_stop.file == file then
    last_ladder_stop = nil
  end
  -- Started by the reader after a jump: the checkpoint made for this page is
  -- for a page they read
  if not ladder_build.silent then XrayAuto.readsHere(file) end
  changed()
end

--- The step the chain should fire next: { target, intro } or nil when done.
function XrayAuto.currentLadderStep()
  if not ladder_build then return nil end
  if ladder_build.intro_pending then
    return { target = ladder_build.rungs[1], intro = true }
  end
  local t = ladder_build.rungs[ladder_build.idx]
  if not t then return nil end
  return { target = t }
end

--- Mark the intro step done (or skipped); rung 1 fires next, idx unchanged.
function XrayAuto.completeIntro()
  if ladder_build and ladder_build.intro_pending then
    ladder_build.intro_pending = nil
    ladder_build.step = (ladder_build.step or 1) + 1
    changed()
  end
end

XrayAuto.FRONT_MATTER_MAX = 0.5   -- B353: no slice past half the book is front matter only
XrayAuto.FRONT_MATTER_SKIPS = 3   -- B353: skips per chain (each one is a paid request)

--- B353: skip a create step the model built nothing from (its error answer
--- or no entries, B378; at a book's start, front matter). Its target leaves
--- the plan, so the next step reads a longer slice from the start; an
--- introduction step drops the rung it reads and reads the next slice. A
--- chain with nothing after the dropped target takes the next point of its
--- grid (a follow chain), else it cannot skip: a build's goal with nothing to
--- build from stays that way. False too past FRONT_MATTER_MAX or
--- FRONT_MATTER_SKIPS.
--- A step that goes on from a checkpoint and whose pages hold no text at all
--- (plates, a scanned part; B956) is skipped the same way: the next one begins
--- where it began and reads further. Nothing was sent for it, so only the end
--- of the plan stops that.
--- @param goes_on boolean|nil such a step
--- @return boolean skipped
function XrayAuto.skipFrontMatterStep(goes_on)
  local b = ladder_build
  if not b then return false end
  local idx = b.idx
  local dropped = b.rungs[idx]
  if not dropped or (not goes_on and (dropped >= XrayAuto.FRONT_MATTER_MAX
      or (b.front_matter_skips or 0) >= XrayAuto.FRONT_MATTER_SKIPS)) then
    return false
  end
  local next_gi
  if b.rungs[idx + 1] == nil then
    for gi, t in ipairs(b.grid or {}) do
      if t > dropped + XrayAuto.LADDER_TOLERANCE then next_gi = gi break end
    end
    if not next_gi then return false end
  end
  table.remove(b.rungs, idx)
  local labels = {}
  for i, l in pairs(b.labels or {}) do
    if i < idx then labels[i] = l elseif i > idx then labels[i - 1] = l end
  end
  b.labels = labels
  if next_gi then
    b.rungs[idx] = b.grid[next_gi]
    labels[idx] = b.grid_labels and b.grid_labels[next_gi] or nil
  else
    b.total = b.total - 1
  end
  if not goes_on then b.front_matter_skips = (b.front_matter_skips or 0) + 1 end
  changed()
  return true
end

--- After a skipped step: what is left of the plan may begin ahead of the reader, who has
--- nothing to open until they get there, and a rebuild's first checkpoint takes the old X-Ray's
--- place (B361). The introduction such a build was planned without comes first, then (B664).
--- @param place number|nil how far the reader has read 0..1
--- @param follows boolean the X-Ray follows the reader's place
function XrayAuto.introAfterSkip(place, follows)
  local b = ladder_build
  if not b or b.has_intro or not XrayAuto.wantsIntro(b.rungs[b.idx], place, follows) then return end
  b.has_intro, b.intro_pending, b.single_step = true, true, nil
  b.total = b.total + 1
  changed()
end

--- Advance to the next rung. Returns the next target ratio, or nil when done.
function XrayAuto.advanceLadderBuild()
  if not ladder_build then return nil end
  ladder_build.idx = ladder_build.idx + 1
  ladder_build.step = (ladder_build.step or ladder_build.idx) + 1
  changed()
  return ladder_build.rungs[ladder_build.idx]
end

function XrayAuto.endLadderBuild()
  ladder_build = nil
  changed()
end

--- Ask the chain to stop after the current rung completes (a rung mid-network
--- additionally gets cancelInFlight from the caller).
function XrayAuto.requestLadderCancel()
  if ladder_build then
    ladder_build.cancel_requested = true
    changed()
  end
end

--- Park the build for the network (on = true: the device slept and KOReader
--- turned Wi-Fi off, so nothing fires until the reconnect) or release it.
function XrayAuto.setAwaitingNetwork(on)
  if ladder_build then
    ladder_build.awaiting_network = on or nil
    changed()
  end
end

-- Where the reader reads, and where they only look (B917). A jump (the contents, a link, a
-- search hit, a slider) may be a look ahead. What comes along by itself as the reader reads (a
-- built checkpoint, the next automatic build, an imported guide's next chapter) goes by the place
-- they read at: after a jump that is the page they jumped from, until SETTLE_TURNS pages were
-- turned forward in a row at the new place. Kept per book for this run of the app, so that a
-- book closed in the middle of a look opens in it again.
local places = {}  -- [file] = { page, total, from = the page jumped from (nil = reading), turns }

--- A page came on screen: taken into the book's place. Arithmetic, nothing is read from disk.
--- @param document table KOReader document
--- @param pageno number the page on screen
--- @param opened boolean|nil true from the book's open: a book not seen before starts here (the
---   page events on the way there say nothing)
--- @return boolean arrived true on the one page turn that ends a look: the reader reads here now
function XrayAuto.followPage(document, pageno, opened)
  local file = document and document.file
  local total = document and document.info and tonumber(document.info.number_of_pages) or 0
  if not file or type(pageno) ~= "number" or total <= 0 then return false end
  local at = places[file]
  if not at then
    if opened then places[file] = { page = pageno, total = total } end
    return false
  end
  local was = at.page
  at.page = pageno
  if at.total ~= total then
    -- laid out anew (a font, the screen turned): the same text has another page number
    if at.from then at.from = math.max(1, math.floor(at.from * total / at.total + 0.5)) end
    at.total = total
    return false
  end
  if pageno == was then return false end
  -- a page turn: a few pages at most, or the next page in reading order (notes hidden between
  -- two chapters are passed over)
  local turned = math.abs(pageno - was) <= XrayAuto.JUMP_GUARD_PAGES
    or (document.getNextPage and document:getNextPage(was) == pageno)
    or (document.getPrevPage and document:getPrevPage(was) == pageno)
  if not at.from then
    if not turned then at.from, at.turns = was, 0 end
    return false
  end
  if math.abs(pageno - at.from) <= XrayAuto.JUMP_GUARD_PAGES then
    at.from = nil -- back where they read
    return false
  end
  at.turns = turned and pageno > was and at.turns + 1 or 0
  if at.turns < XrayAuto.SETTLE_TURNS then return false end
  at.from = nil
  return true
end

--- The page the reader jumped from while they only look at another place; nil while the page on
--- screen is where they read.
--- @return number|nil raw page
function XrayAuto.jumpedFrom(file)
  local at = file and places[file]
  return at and at.from or nil
end

--- The page on screen is taken for a look from `page` on, though no jump was seen: a book that
--- opened far past what its X-Ray covers. It counts once pages are turned there, as after a jump.
function XrayAuto.lookFrom(file, page)
  local at = file and places[file]
  if at and not at.from and type(page) == "number" then at.from, at.turns = page, 0 end
end

--- The reader's own word that they read where they are: a build they start on this page, a guide
--- they bring in or ask for up to this page, a checkpoint they install from here.
function XrayAuto.readsHere(file)
  local at = file and places[file]
  if at then at.from = nil end
end

-- Round 22 (D3): an explicit user cancel must mean something distinct from
-- "chain ended" — without this, the next page turn re-plans the very chain the
-- user just cancelled (the cooldown was stamped at SCHEDULE time and has often
-- already elapsed). Session-scoped per-file suppression: unattended auto fires
-- skip suppressed books; any explicit engine start (follow pick, build confirm,
-- offer accept) or a book close clears it. Cross-instance module state, same
-- rationale as the flight state above.
local auto_suppressed = {}

--- @param why string|nil "cancelled" (the default: the reader's cancel) or
---   "stopped" (a stop the same step would hit again, B362)
function XrayAuto.suppressAuto(file, why)
  if file then auto_suppressed[file] = why or "cancelled" end
end

function XrayAuto.clearAutoSuppression(file)
  if file then auto_suppressed[file] = nil end
end

function XrayAuto.isAutoSuppressed(file)
  return file ~= nil and auto_suppressed[file] ~= nil
end

--- Why automatic building is paused for a book ("cancelled", "stopped",
--- "consent": the data question was declined), nil when it is not.
function XrayAuto.autoSuppressReason(file)
  return file ~= nil and auto_suppressed[file] or nil
end

--- A book close lifts a cancel's pause and a declined question's (reopening
--- the book starts fresh, and asks again) and keeps a stop's: the step that
--- stopped would fail the same way. Either ends with the session (B362).
function XrayAuto.liftPauseOnClose(file)
  if file and (auto_suppressed[file] == "cancelled" or auto_suppressed[file] == "consent") then
    auto_suppressed[file] = nil
  end
end

-- B362: the stops the same step would hit again (the answer cut off at its
-- length limit, a request too large for the model or the plan, the account's
-- credit, a step held for review as too large, one whose text the reader's own
-- limit would cut, no text and nothing to build from in all that is left to
-- skip to: a scan). With automatic building on, the next page turn after the
-- cooldown planned that step again and paid for the same failure each time;
-- such a stop pauses it for the book until the reader acts (the popup's Resume
-- row, any explicit start).
local PAUSING_STOPS = { cut_off = true, too_large = true, billing = true, step_too_large = true,
  over_limit = true, no_text = true, nothing_built = true }

--- @param kind string|nil a stop kind (classifyStopReason, or "step_too_large")
--- @return boolean
function XrayAuto.stopPausesAuto(kind)
  return PAUSING_STOPS[kind] == true
end

return XrayAuto
