local json = require("json")
local logger = require("koassistant.core.logger")
local http = require("socket.http")
local ltn12 = require("ltn12")
local socket = require("socket")
local https = require("ssl.https")
local ffi = require("ffi")
local ffiutil = require("ffi/util")

local BaseHandler = {
    trap_widget = nil,  -- widget to trap the request (for dismissable requests)
}

-- Protocol markers for inter-process communication
BaseHandler.CODE_CANCELLED = "USER_CANCELED"
BaseHandler.CODE_NETWORK_ERROR = "NETWORK_ERROR"
BaseHandler.PROTOCOL_NON_200 = "X-NON-200-STATUS:"
-- Per-minute admission limits (docs/tpm_admission_plan.md): the fetch child forwards
-- the provider's rate-limit response headers to the parent as one marker line, same
-- shape as PROTOCOL_NON_200, so the parent can size answer budgets to the plan.
local RateLimits = require("koassistant.request.rate_limits")
local Pictures = require("koassistant.request.pictures")

--- Every request names the plugin (B285 / #107: OpenCode requires a
--- self-identifying client, "no broad user agents"; harmless elsewhere).
--- Applied at BOTH transports (backgroundRequest + fetchInSubprocess), so no
--- handler builds it; a handler that sets its own (openai_codex) is kept. The
--- version is this plugin's own _meta.lua, read by path (B384).
BaseHandler.USER_AGENT = "KOAssistant/" .. tostring(require("koassistant.core.paths").meta().version or "unknown")

function BaseHandler.withUserAgent(headers)
    local out = {}
    for k, v in pairs(headers or {}) do out[k] = v end
    if not out["User-Agent"] and not out["user-agent"] then
        out["User-Agent"] = BaseHandler.USER_AGENT
    end
    return out
end
BaseHandler.PROTOCOL_RATELIMIT = RateLimits.PROTOCOL_MARKER

--- The `undefined` the decoder hands back for a provider's non-standard token.
--- Absent under the test encoders, hence the nil guard at every comparison.
local JSON_UNDEFINED = type(json) == "table" and json.util and json.util.undefined or nil

--- The UTF-8 validator and repair live in ScopeResolver next to the byte-budget
--- cuts: ONE copy, shared with the behavior and domain loaders.
local ScopeResolver = require("koassistant.request.scope_resolver")
local utf8FirstBad, utf8Repair = ScopeResolver.utf8FirstBad, ScopeResolver.utf8Repair

--- Walk a request body, repairing what KOReader's JSON encoder would otherwise
--- turn into a document no provider can parse. Returns the ORIGINAL value when
--- nothing needed repair (the common case allocates nothing) and a repaired
--- copy otherwise, so the caller's config and message history are never mutated.
--- @return any value, boolean changed
local function scrubValue(v, key, report, seen)
    local t = type(v)
    if t == "string" then
        if not utf8FirstBad(v) then return v, false end
        report(key, "invalid UTF-8")
        return utf8Repair(v), true
    elseif t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then
            report(key, "non-finite number")
            return nil, true
        end
        return v, false
    elseif t == "table" then
        -- A cycle would spin here forever. The encoder refuses one outright
        -- ("Recursive encoding of value"), so hand it straight on and let it
        -- raise exactly as it did before this walk existed.
        seen = seen or {}
        if seen[v] then return v, false end
        seen[v] = true
        local copy, changed = nil, false
        for k, sub in pairs(v) do
            local nv, ch = scrubValue(sub, k, report, seen)
            if ch then
                if not copy then
                    copy = {}
                    for k2, v2 in pairs(v) do copy[k2] = v2 end
                end
                copy[k] = nv
                changed = true
            end
        end
        seen[v] = nil
        return copy or v, changed
    elseif t == "function" and JSON_UNDEFINED ~= nil and v == JSON_UNDEFINED then
        report(key, "undefined sentinel")
        return nil, true
    end
    return v, false
end

--- THE request-body encoder. Every handler encodes its body through this one.
---
--- KOReader's LuaJSON emits four tokens a provider's JSON parser rejects, and
--- ordinary reading data reaches all four: bytes >= 0x80 ride out VERBATIM (a
--- mojibake title, a malformed EPUB's text, a byte cut inside a character), a
--- non-finite number prints as `NaN` or `Infinity`, and the decoder's
--- `undefined` sentinel prints back as a bare `undefined` (the decoder accepts
--- both non-standard tokens from a provider, so a replayed tool turn can carry
--- one back in). The provider then rejects the WHOLE request with a message
--- about its own parser ("There was an error parsing the body", issue #112) and
--- the reader is left with an error that names nothing they can act on.
---
--- The repair is invisible to the reader and logged once per request: field
--- names and the kind of damage, never the content.
--- @param body table the request body
--- @return string encoded JSON
function BaseHandler.encodeBody(body)
    local notes
    local function report(key, kind)
        notes = notes or {}
        notes[#notes + 1] = tostring(key) .. " (" .. kind .. ")"
    end
    local clean = scrubValue(body, "body", report)
    if notes then
        logger.warn("KOAssistant: repaired request body before sending:", table.concat(notes, ", "))
    end
    return json.encode(clean)
end


-- The settings a refusal is answered for (ModelConstraints.parseSettingRefusal and
-- parseMaxTokensError), by a piece of their names
local NAMED_APART = { "reason", "think", "effort", "chat_template", "temperature", "tool_choice", "_tokens" }

--- A sentence with the setting it is about in front of it, where only a field beside
--- it names that setting: "Invalid value: 'none'. Supported values are: 'low', ..."
--- with "param": "reasoning_effort" (OpenAI), "Extra inputs are not permitted" with
--- "loc": ["body", "reasoning_effort"] (FastAPI). Any other field stays unsaid.
--- @param sentence string|nil
--- @param fields table|nil  what the field holds: names, outermost first
--- @return string|nil
local function namedApart(sentence, fields)
    if not sentence or type(fields) ~= "table" then return sentence end
    for _idx, name in ipairs(fields) do
        if type(name) == "string" and name:match("^[%w_%.]+$") and not sentence:find(name, 1, true) then
            for _k, piece in ipairs(NAMED_APART) do
                if name:lower():find(piece, 1, true) then return name .. ": " .. sentence end
            end
        end
    end
    return sentence
end

--- Format a non-200 HTTP error body into a SINGLE-LINE message.
--- The streaming reader consumes the PROTOCOL_NON_200 marker line-by-line, so a
--- multi-line JSON body (e.g. Gemini's {\n "error": {...}}) would be truncated to
--- just "{". Collapsing to one line — and extracting error.message when the body
--- is JSON — lets the full message survive to the UI. Works for any provider.
--- @param code number|string HTTP status code
--- @param err_body string Raw response body
--- @return string Single-line "Error <code>: <message>"
--- The sentence an error body carries, in the shapes providers use:
--- {"error":{"message":...}} (OpenAI, Anthropic, Gemini; Gemini also as a
--- one-element array), {"error":"..."} (Ollama), {"message":"..."} (Cohere,
--- Cerebras), {"Message":"..."} (Amazon Bedrock), and {"detail":"..."} or
--- {"detail":[{"msg":...}]} (FastAPI hosts: Mistral, NVIDIA, vLLM).
--- The marker writer and both error consumers (gpt_query, stream_handler) read
--- through this, so a shape is handled on every transport or on none. A refused
--- setting that only a field of its own names (OpenAI's "param", FastAPI's "loc")
--- is put before the sentence (namedApart).
--- @param j table  the decoded body
--- @return string|nil sentence
--- @return table|nil err  the error OBJECT when the body has one (its machine codes)
function BaseHandler.errorSentence(j)
    if type(j) ~= "table" then return nil end
    local function str(v) return type(v) == "string" and v ~= "" and v or nil end
    local e = j.error
    if e == nil and type(j[1]) == "table" then e = j[1].error end
    if type(e) == "table" then
        return namedApart(str(e.message), { e.param })
            or (e.code and ("API error " .. tostring(e.code))) or str(e.status), e
    end
    local detail, loc = j.detail, nil
    if type(detail) == "table" and type(detail[1]) == "table" then
        detail, loc = detail[1].msg, detail[1].loc
    end
    return str(e) or str(j.message) or str(j.Message) or namedApart(str(detail), loc), nil
end

function BaseHandler.formatNon200(code, err_body)
    local msg = err_body
    if type(err_body) == "string" and err_body ~= "" then
        local ok, j = pcall(json.decode, err_body)
        if ok and type(j) == "table" then
            local sentence, e = BaseHandler.errorSentence(j)
            if sentence then
                msg = sentence
                -- The machine code rides with the sentence (see RateLimits.withErrorCode):
                -- this line is what the macOS streaming path shows and classifies.
                if e and type(e.message) == "string" then msg = RateLimits.withErrorCode(sentence, e) end
            end
        end
    end
    msg = tostring(msg or ""):gsub("%s+", " "):gsub("^%s*(.-)%s*$", "%1")
    if msg == "" then msg = "Request failed" end
    return string.format("HTTP %s: %s", tostring(code), msg)
end

function BaseHandler:new(o)
    o = o or {}
    setmetatable(o, self)
    self.__index = self
    return o
end

function BaseHandler:setTrapWidget(trap_widget)
    self.trap_widget = trap_widget
end

function BaseHandler:resetTrapWidget()
    self.trap_widget = nil
end

function BaseHandler:handleApiResponse(success, code, responseBody, provider)
    if not success then
        -- Use consistent error format for connection failures
        return false, string.format("Error: Failed to connect to %s API - %s", provider, tostring(code))
    end

    -- Handle empty response body
    if not responseBody or #responseBody == 0 then
        return false, string.format("Error: Empty response from %s API", provider)
    end

    -- Try to decode JSON response
    local responseText = table.concat(responseBody)
    local decode_success, response = pcall(json.decode, responseText)

    if not decode_success then
        -- Use consistent error format for invalid responses
        return false, string.format("Error: Invalid JSON response from %s API: %s",
                                   provider, responseText:sub(1, 100))
    end

    -- Check HTTP status codes in the response (some APIs return errors with 200 OK)
    if code >= 400 then
        local error_msg = "Unknown error"
        if response and response.error then
            error_msg = response.error.message or response.error.type or json.encode(response.error)
        end
        return false, string.format("Error: %s API returned status %d: %s", provider, code, error_msg)
    end

    return true, response
end

function BaseHandler:query(message_history)
    -- To be implemented by specific handlers
    error("query method must be implemented")
end

--- Wrap a file descriptor into a Lua file-like object
--- that has :write() and :close() methods, suitable for ltn12.
--- @param fd integer file descriptor
--- @return table file-like object
local function wrap_fd(fd)
    local file_object = {}
    function file_object:write(chunk)
        ffiutil.writeToFD(fd, chunk)
        return self
    end

    function file_object:close()
        -- null close op,
        -- we need to use the fd later, then close manually
        return true
    end

    return file_object
end

-- ============================================================================
-- macOS subprocess networking helpers
-- ============================================================================
-- After fork() on macOS, DNS resolution via getaddrinfo() hangs for ~75s because
-- mDNSResponder communicates via Mach ports which are invalidated by fork().
-- LuaSocket's connect() always calls getaddrinfo, even for numeric IP addresses.
-- Additionally, LuaSec's tcp() factory interacts badly with socketutil's
-- monkey-patched socket.tcp after fork.
--
-- Solution: resolve DNS in the parent process (where getaddrinfo works), pass
-- the IP to the subprocess, and use raw SSL sockets with FFI connect (bypassing
-- getaddrinfo entirely) instead of http.request.
-- ============================================================================

--- Resolve hostname to IPv4 in the parent process (before fork).
--- Must return IPv4 because connectSSLInSubprocess uses inet_aton (IPv4-only).
--- On dual-stack hosts, getpeername() may return IPv6, which inet_aton silently
--- rejects — leaving sin_addr as 0.0.0.0 and the subprocess connecting to
--- localhost (ECONNREFUSED).
--- Covers plain http URLs too (2026-08-15): the forked child must NEVER call
--- getaddrinfo on macOS — libinfo's si_destination_compare runs a pthread_once
--- init that calls os_log_create on torn post-fork state and SIGSEGVs the
--- child (one crash report per failed ollama request; intermittent because a
--- parent-side resolve pre-completes the once-init, which the child inherits).
--- http children keep http.request but connect by this pre-resolved IP via
--- urlWithResolvedIP below.
--- @param url string HTTP(S) URL to resolve
--- @return string|nil resolved_ip, string|nil hostname, number port
function BaseHandler.resolveForSubprocess(url)
    if ffi.os ~= "OSX" then
        return nil
    end
    local scheme = url:match("^(https?)://")
    if not scheme then
        return nil
    end
    local host = url:match("^https?://([^/:]+)")
    local port = tonumber(url:match("^https?://[^/:]+:(%d+)"))
        or (scheme == "https" and 443 or 80)
    if not host then return nil end

    local resolved_ip

    -- Prefer getaddrinfo, picking the first IPv4 entry.
    pcall(function()
        local addrs = socket.dns.getaddrinfo(host)
        if addrs then
            for _idx, a in ipairs(addrs) do
                if a.family == "inet" and a.addr and not a.addr:find(":") then
                    resolved_ip = a.addr
                    return
                end
            end
        end
    end)

    -- Fallback: TCP connect + getpeername (filtered to IPv4).
    if not resolved_ip then
        pcall(function()
            local sock = socket.tcp()
            sock:settimeout(2)
            sock:connect(host, port)
            local ip = sock:getpeername()
            sock:close()
            if ip and not ip:find(":") then
                resolved_ip = ip
            end
        end)
    end

    return resolved_ip, host, port
end

--- Rewrite a URL to connect by a parent-resolved IP, keeping the original
--- hostname for the Host header. The http.request path in a forked child must
--- not trigger DNS (see resolveForSubprocess) — connecting by IP avoids
--- getaddrinfo entirely while the Host header keeps name-based routing
--- (reverse proxies in front of custom local providers) working.
--- @param url string Original URL
--- @param resolved_ip string|nil Parent-resolved IPv4 (nil = no rewrite)
--- @return string url_to_use, string|nil host_header ("host[:port]" when rewritten)
function BaseHandler.urlWithResolvedIP(url, resolved_ip)
    if not resolved_ip then return url, nil end
    local scheme, host, port, rest = url:match("^(https?)://([^/:]+)(:?%d*)(.*)$")
    if not scheme or host == resolved_ip then return url, nil end
    return scheme .. "://" .. resolved_ip .. (port or "") .. (rest or ""),
        host .. (port or "")
end

--- Create a connected SSL socket in a subprocess, bypassing getaddrinfo.
--- Uses FFI to create an IPv4 socket and connect directly to the pre-resolved IP.
--- @param resolved_ip string|nil IP address resolved in parent (nil = fallback to LuaSocket)
--- @param hostname string Hostname for SNI and Host header
--- @param port number TCP port
--- @param timeout number Socket timeout in seconds
--- @return table ssl_sock Connected SSL socket (a connection that cannot be had raises its reason, in words alone)
function BaseHandler.connectSSLInSubprocess(resolved_ip, hostname, port, timeout)
    timeout = timeout or 180

    -- Reset socketutil timeouts (monkey-patches socket.tcp)
    local su_ok, socketutil = pcall(require, "socketutil")
    if su_ok and socketutil then
        socketutil:set_timeout(timeout, -1)
    end

    local ssl = require("ssl")
    local raw_sock = socket.tcp()
    raw_sock:settimeout(timeout)

    if resolved_ip then
        -- FFI direct connect: bypass getaddrinfo entirely.
        -- Create a connected IPv4 socket via FFI, then inject its fd
        -- into the LuaSocket object.
        require("ffi/posix_h")
        pcall(ffi.cdef, "int connect(int, const struct sockaddr *, unsigned int);")

        local ffi_fd = ffi.C.socket(ffi.C.AF_INET, 1, 0)  -- 1 = SOCK_STREAM
        if ffi_fd < 0 then
            error(ffi.string(ffi.C.strerror(ffi.errno())), 0)
        end

        local addr = ffi.new("struct sockaddr_in")
        addr.sin_family = ffi.C.AF_INET
        addr.sin_port = ffi.C.htons(port)
        ffi.C.inet_aton(resolved_ip, addr.sin_addr)
        local ret = ffi.C.connect(ffi_fd, ffi.cast("const struct sockaddr *", addr), ffi.sizeof(addr))
        if ret ~= 0 then
            local reason = ffi.string(ffi.C.strerror(ffi.errno()))
            ffi.C.close(ffi_fd)
            error(reason, 0)
        end

        -- LuaSocket creates sockets lazily (fd = -1 until connect), so use setfd
        raw_sock:setfd(ffi_fd)
    else
        -- Fallback: use LuaSocket connect (may hang on macOS after fork)
        local connected, reason = raw_sock:connect(hostname, port)
        if not connected then error(reason, 0) end
    end

    -- SSL wrap + handshake
    local ssl_sock = ssl.wrap(raw_sock, {
        mode = "client",
        protocol = "any",
        options = {"all", "no_sslv2", "no_sslv3", "no_tlsv1"},
        verify = "none",
    })
    ssl_sock:sni(hostname)
    ssl_sock:settimeout(timeout)
    local secured, reason = ssl_sock:dohandshake()
    if not secured then
        ssl_sock:close()
        error(reason, 0)
    end

    return ssl_sock
end

--- The socket library's word for what went wrong, on one line. The TLS library
--- has two words of its own for a wait that ran out.
local function socketReason(reason)
    reason = tostring(reason or "closed"):gsub("%s+", " ")
    if reason == "wantread" or reason == "wantwrite" then return "timeout" end
    return reason
end

--- An address as the log may hold it, which stands in every reader's crash.log:
--- the server and the path. Never a name, a password or what follows a "?" (a
--- custom server's address can carry the reader's key there), and a piece of the
--- path as long as a key is cut to its first letters.
--- @param url string the address asked
--- @return string
function BaseHandler.addressForLog(url)
    local server, path = tostring(url):match("^(%a+://[^/?#]+)([^?#]*)")
    if not server then return "(an address without http:// or https://)" end
    path = path:gsub("[^/]+", function(piece)
        if #piece > 30 then return piece:sub(1, 4) .. "..." end
    end)
    return server:gsub("//.*@", "//") .. path
end

--- What is said of a server that gave no answer at all: its name and the
--- socket's reason. Never the rest of the address, which can hold a key
--- (Gemini's list of models), the reader's text (Google's translator) or a
--- picture's signed link. In English on purpose: XrayAuto.classifyStopReason
--- reads the words (a build then waits for the connection).
--- @param url string the address asked
--- @param reason any the socket's
--- @return string one line
function BaseHandler.cannotReach(url, reason)
    local server = tostring(url):match("^%a+://[^/?#]+") or tostring(url)
    reason = socketReason(reason)
    if reason == "closed" then reason = "the connection was closed" end
    return string.format("Cannot reach %s: %s", server:gsub("//.*@", "//"), reason)
end

--- What is said of an answer whose connection broke in the middle (B193). The
--- socket's own reason goes with it where it says more than that the
--- connection is gone ("timeout": nothing came for SUBPROCESS_READ_TIMEOUT).
--- @param reason any the socket's
--- @return string one line
function BaseHandler.lostConnection(reason)
    local text = "Connection lost before the answer was complete"
    reason = socketReason(reason)
    if reason == "closed" then return text end
    return text .. " (" .. reason .. ")"
end

--- Read HTTP response body with chunked TE support, handing on each piece.
--- @param ssl_sock table Connected SSL socket (after headers consumed)
--- @param is_chunked boolean Whether Transfer-Encoding is chunked
--- @param length number|nil The body's stated length (Content-Length)
--- @param take function Gets each piece as it comes
--- @return string|nil reason The socket's, for a body that broke off before its end
local function readBody(ssl_sock, is_chunked, length, take)
    if is_chunked then
        while true do
            local size_line, line_err = ssl_sock:receive("*l")
            local digits = size_line and size_line:match("^%s*(%x+)")
            -- Its end is a chunk of size 0: without one the answer is not whole
            if not digits then return line_err or "unreadable chunk" end
            local chunk_size = tonumber(digits, 16)
            if chunk_size == 0 then return nil end
            local chunk_data, chunk_err, partial = ssl_sock:receive(chunk_size)
            local got = chunk_data or partial
            if got and got ~= "" then take(got) end
            if not chunk_data then return chunk_err or "closed" end
            ssl_sock:receive("*l")  -- trailing CRLF
        end
    end
    local received = 0
    while true do
        local chunk, err, partial = ssl_sock:receive(8192)
        local got = chunk or partial
        if got and got ~= "" then
            received = received + #got
            take(got)
        end
        if length and received >= length then return nil end
        -- A body that states no length ends with its connection
        if err then return (length or err ~= "closed") and err or nil end
    end
end

--- Read full HTTP response body with chunked TE support, returning as string.
--- @param ssl_sock table Connected SSL socket (after headers consumed)
--- @param is_chunked boolean Whether Transfer-Encoding is chunked
--- @param length number|nil The body's stated length (Content-Length)
--- @return string body, string|nil reason As readBody's: the body is not whole
local function readFullBody(ssl_sock, is_chunked, length)
    local chunks = {}
    local broke_off = readBody(ssl_sock, is_chunked, length, function(piece) table.insert(chunks, piece) end)
    return table.concat(chunks), broke_off
end

--- Send HTTP request and read response headers on a connected SSL socket.
--- @param ssl_sock table Connected SSL socket
--- @param method string HTTP method (GET, POST)
--- @param path string Request path
--- @param hostname string Host header value
--- @param headers table|nil Additional request headers
--- @param body string|nil Request body
--- @return number|nil status_code, boolean is_chunked, table headers (lower-cased keys), string|nil reason No status came
local function sendRequestAndReadHeaders(ssl_sock, method, path, hostname, headers, body)
    local req_lines = {
        string.format("%s %s HTTP/1.1", method, path),
        string.format("Host: %s", hostname),
    }
    for k, v in pairs(headers or {}) do
        table.insert(req_lines, string.format("%s: %s", k, v))
    end
    if body and (not headers or (not headers["Content-Length"] and not headers["content-length"])) then
        table.insert(req_lines, string.format("Content-Length: %d", #body))
    end
    table.insert(req_lines, "Connection: close")
    table.insert(req_lines, "")
    table.insert(req_lines, "")
    ssl_sock:send(table.concat(req_lines, "\r\n"))
    if body then
        ssl_sock:send(body)
    end

    -- Read status line
    local status_line, no_head = ssl_sock:receive("*l")
    local status_code = status_line and tonumber(status_line:match("HTTP/%S+%s+(%d+)"))
    if status_line and not status_code then no_head = "not an HTTP answer" end

    -- Read response headers (kept, lower-cased: the rate-limit family rides
    -- the pipe as a marker line — see RateLimits.encodeMarker)
    local is_chunked = false
    local resp_headers = {}
    while true do
        local line = ssl_sock:receive("*l")
        if not line or line == "" then break end
        if line:lower():match("^transfer%-encoding:%s*chunked") then
            is_chunked = true
        end
        local hk, hv = line:match("^([^:]+):%s*(.-)%s*$")
        if hk then resp_headers[hk:lower()] = hv end
    end

    return status_code, is_chunked, resp_headers, no_head
end

--- Send a request over the Mac's own connection and read its answer's head.
--- @return table|nil ssl_sock The socket, its body still to read; nil when the server gave no answer
--- @return number|string status_code The status, or what to say of that server (cannotReach)
--- @return boolean is_chunked, table headers (lower-cased keys)
local function requestOnMac(url, resolved_ip, timeout, method, headers, body)
    local host = url:match("https://([^/:]+)")
    local port = tonumber(url:match("https://[^/:]+:(%d+)")) or 443
    local path = url:match("https://[^/]+(.*)") or "/"
    local connected, ssl_sock = pcall(BaseHandler.connectSSLInSubprocess, resolved_ip, host, port, timeout)
    if not connected then return nil, BaseHandler.cannotReach(url, ssl_sock) end
    local status_code, is_chunked, resp_headers, no_head = sendRequestAndReadHeaders(
        ssl_sock, method, path, host, headers, body)
    if not status_code then
        ssl_sock:close()
        return nil, BaseHandler.cannotReach(url, no_head)
    end
    return ssl_sock, status_code, is_chunked, resp_headers
end

--- Detect unfilled sample placeholders from apikeys.lua.sample
--- (e.g. "YOUR_DEEPSEEK_API_KEY") so we never send them to a provider,
--- which would echo back a confusing 401 (issue #82).
function BaseHandler.isPlaceholderKey(key)
    if not key or key == "" then return true end
    -- "your-key-here" (the old README's example) reads like "YOUR_KEY_HERE" (B432)
    local upper = (key:upper():gsub("-", "_"))
    return upper:find("YOUR_", 1, true) ~= nil
        or upper:find("_HERE", 1, true) ~= nil
        or upper:find("API_KEY", 1, true) ~= nil
end

--- Masked fingerprint of a key, e.g. "AIz...x3Fq:39:189406354" (first 3 + last 4 +
--- length + djb2 hash of the whole key). Used as the stored selection handle
--- (features.api_key_selected) — the full key never needs to be written outside
--- its own store. The hash matters: same-provider keys share prefix and length
--- (every Google key starts "AIza" at 39 chars), so mask+length alone can collide
--- and silently select the wrong key (caught by test_api_keys).
function BaseHandler.keyFingerprint(key)
    if type(key) ~= "string" or key == "" then return "" end
    local mask
    if #key <= 8 then
        mask = string.rep("*", #key)
    else
        mask = key:sub(1, 3) .. "..." .. key:sub(-4)
    end
    local h = 5381
    for i = 1, #key do
        h = (h * 33 + key:byte(i)) % 4294967296
    end
    return mask .. ":" .. #key .. ":" .. h
end

--- Reduce a user-supplied key to the bytes an HTTP auth header can carry:
--- printable ASCII, no whitespace anywhere. Anything else came from the way the
--- key was ENTERED, never from the provider.
---
--- Kindle is the recurring case (discussion #54): the device has no system
--- clipboard, so users copy the key out of a text file opened in KOReader, and a
--- key long enough to wrap picks up the line break in the MIDDLE of the string.
--- The 2026-03 fix only trimmed the ENDS, and only ASCII `%s` at that, so an
--- interior break (or a NBSP / zero-width space / BOM anywhere) sailed through
--- and the pasted key 401s while the same key in apikeys.lua works.
function BaseHandler.sanitizeKey(key)
    if type(key) ~= "string" then return "" end
    return (key:gsub("[^\33-\126]", ""))
end

-- Fold one provider's store value (legacy string, array of strings, or array of
-- { key, alias } tables) into `out` as { key, alias, source } entries. Keys are
-- sanitized on READ (so a key already saved with junk in it heals itself on the
-- next request, with no migration) and placeholders dropped.
local function foldKeyEntries(out, value, source)
    local function addOne(key, alias)
        if type(key) ~= "string" then return end
        key = BaseHandler.sanitizeKey(key)
        if key == "" or BaseHandler.isPlaceholderKey(key) then return end
        out[#out + 1] = { key = key, alias = alias, source = source }
    end
    if type(value) == "string" then
        addOne(value)
    elseif type(value) == "table" then
        for _idx, entry in ipairs(value) do
            if type(entry) == "string" then
                addOne(entry)
            elseif type(entry) == "table" then
                addOne(entry.key, type(entry.alias) == "string" and entry.alias or nil)
            end
        end
    end
end

--- Enumerate a provider's configured keys in resolution order: GUI entries first,
--- then apikeys.lua entries (matching the long-standing GUI-overrides-file rule).
--- @return table array of { key, alias|nil, source = "gui"|"file" }
function BaseHandler.listApiKeys(provider, settings)
    local out = {}
    if settings then
        local features = settings:readSetting("features") or {}
        foldKeyEntries(out, (features.api_keys or {})[provider], "gui")
    end
    local success, apikeys = pcall(function() return require("apikeys") end)
    if success and type(apikeys) == "table" then
        foldKeyEntries(out, apikeys[provider], "file")
    end
    return out
end

--- Resolve a provider's API key. A stored selection (features.api_key_selected
--- [provider] = fingerprint, written by the key manager) wins when it still
--- matches a configured key; otherwise the first configured key in GUI-then-file
--- order — exactly the pre-multi-key behavior. Shared by the query router,
--- provider tests and image generation, so a selection reaches every request.
function BaseHandler.getApiKey(provider, settings)
    local keys = BaseHandler.listApiKeys(provider, settings)
    if #keys == 0 then return nil end
    if settings then
        local features = settings:readSetting("features") or {}
        local selected = (features.api_key_selected or {})[provider]
        if selected and selected ~= "" then
            for _idx, entry in ipairs(keys) do
                if BaseHandler.keyFingerprint(entry.key) == selected then
                    logger.dbg("KOAssistant: api key for", provider, "= selected",
                        entry.source, "entry, length", #entry.key)
                    return entry.key
                end
            end
            -- Stale selection (key deleted / file edited): fall through to default.
        end
    end
    -- Source + LENGTH only, never the key: a wrong length in a user's crash.log
    -- is what tells GUI-entry corruption apart from a genuinely wrong key.
    logger.dbg("KOAssistant: api key for", provider, "= first", keys[1].source,
        "entry of", #keys, "length", #keys[1].key)
    return keys[1].key
end

--- Write the whole buffer to a pipe fd. ffiutil.writeToFD is a single
--- unlooped write(2): pipe writes larger than the pipe buffer may return
--- short (truncated multi-MB image responses on device). Loops until done,
--- retrying on EINTR.
function BaseHandler.writeAllToFD(fd, data)
    local ptr = ffi.cast("const char*", data)
    local total = #data
    local written = 0
    while written < total do
        local n = tonumber(ffi.C.write(fd, ptr + written, total - written))
        if not n or n < 0 then
            if ffi.errno() == 4 then -- EINTR: interrupted, nothing written; retry
                n = 0
            else
                return false
            end
        end
        written = written + n
    end
    return true
end

--- Complete (non-streaming) HTTP(S) fetch for use INSIDE a subprocess.
--- Chooses the macOS raw-SSL path (http.request hangs after fork on macOS)
--- or the standard http.request path. Pre-resolve DNS in the PARENT with
--- resolveForSubprocess(url) and pass it as opts.resolved_ip.
--- @param url string
--- @param opts table: { method = "GET"|"POST" (default GET), headers = table,
---                      body = string|nil, resolved_ip = string|nil,
---                      timeout = seconds (default 120),
---                      redirect = false to follow no redirect (a request
---                      that carries a key to a server the reader named: a
---                      redirect would hand the key's header to another
---                      host; the macOS path follows none either way) }
--- @return number|nil status_code (nil = no whole answer came), string
---         body_or_error: with no status, one sentence that says why
---         (cannotReach, lostConnection), never the half that had come
function BaseHandler.fetchInSubprocess(url, opts)
    opts = opts or {}
    -- (the data of the pictures a request carries goes in here:
    -- koassistant/request/pictures.lua)
    opts.headers, opts.body = Pictures.outgoing(BaseHandler.withUserAgent(opts.headers), opts.body)
    local method = opts.method or "GET"
    local timeout = opts.timeout or 120
    local is_https = url:sub(1, 8) == "https://"
    if is_https and ffi.os == "OSX" then
        local ssl_sock, status_code, is_chunked, resp_headers = requestOnMac(
            url, opts.resolved_ip, timeout, method, opts.headers, opts.body)
        if not ssl_sock then return nil, status_code end
        local resp_body, broke_off = readFullBody(ssl_sock, is_chunked, tonumber(resp_headers["content-length"]))
        ssl_sock:close()
        -- (a refusal is one although its text broke off)
        if broke_off and status_code >= 200 and status_code < 300 then
            return nil, BaseHandler.lostConnection(broke_off)
        end
        return status_code, resp_body, resp_headers
    end
    local su_ok, socketutil = pcall(require, "socketutil")
    if su_ok and socketutil then
        socketutil:set_timeout(timeout, -1)
    elseif is_https then
        https.TIMEOUT = timeout
    end
    -- Forked-child callers that pass opts.resolved_ip get the macOS
    -- DNS-in-child crash protection on plain http too (see urlWithResolvedIP);
    -- in-parent callers without it are unaffected. https stays un-rewritten
    -- here (an IP URL would break SNI on the LuaSec fallback path).
    local rw_ip = nil
    if not is_https then rw_ip = opts.resolved_ip end
    local request_url, host_header = BaseHandler.urlWithResolvedIP(url, rw_ip)
    local req_headers = opts.headers
    if host_header then
        req_headers = {}
        for k, v in pairs(opts.headers or {}) do req_headers[k] = v end
        req_headers["Host"] = host_header
    end
    local chunks = {}
    local request = {
        url = request_url,
        method = method,
        headers = req_headers,
        sink = ltn12.sink.table(chunks),
        redirect = opts.redirect,
    }
    if opts.body then
        request.source = ltn12.source.string(opts.body)
    end
    local ok, code, resp_headers = pcall(function()
        return socket.skip(1, http.request(request))
    end)
    if not ok then
        return nil, tostring(code)
    end
    local resp_body = table.concat(chunks)
    if not tonumber(code) then
        -- luasocket's transport failure: nil + its reason, which socket.skip
        -- shifts into `code`
        return nil, resp_body ~= "" and BaseHandler.lostConnection(code) or BaseHandler.cannotReach(url, code)
    end
    return tonumber(code), resp_body, resp_headers
end

--- Non-blocking one-shot HTTP(S) fetch: fetchInSubprocess forked into a child,
--- with the parent polling the pipe on the UI loop (the openai_codex_oauth
--- pattern, generalized so other parent-side fetches — web-search backends —
--- share one implementation instead of hand-copying the poll loop).
--- The child ships {status_code, body} through the pipe as JSON.
--- @param url string
--- @param opts table: same fields as fetchInSubprocess (method, headers, body,
---                    timeout, redirect); resolved_ip is filled here (parent-side DNS —
---                    a forked child must NEVER resolve on macOS).
---                    keep_headers = function(response_headers) -> table|nil,
---                    run in the child: the small table of plain strings it
---                    returns comes back as on_done's third argument (the
---                    response's headers do not cross the pipe otherwise)
---                    read_body = function(body) -> table|nil, run in the child
---                    on a 200: a plain table (JSON's kinds alone) that crosses
---                    the pipe in the body's place, as on_done's fourth
---                    argument, with "" for the body. For an answer too large to
---                    be decoded on the UI loop (a model list of megabytes).
---                    With nil, or an error in it, the body crosses as before
--- @param on_done function(status_code|nil, body_or_error, kept_headers|nil, read|nil) —
---        called once on the UI loop; never called after cancel. May be called
---        synchronously when the subprocess cannot start.
--- @return function|nil cancel: terminates the subprocess and suppresses on_done
function BaseHandler.fetchAsync(url, opts, on_done)
    opts = opts or {}
    local resolved_ip = BaseHandler.resolveForSubprocess(url)
    local fetch_fn = function(pid, child_write_fd)
        if not pid or not child_write_fd then return end
        local ok, status_code, body, resp_headers = pcall(BaseHandler.fetchInSubprocess, url, {
            method = opts.method,
            headers = opts.headers,
            body = opts.body,
            timeout = opts.timeout,
            redirect = opts.redirect,
            resolved_ip = resolved_ip,
        })
        local kept
        if ok and opts.keep_headers then
            local k_ok, k = pcall(opts.keep_headers, resp_headers)
            if k_ok and type(k) == "table" then kept = k end
        end
        local payload
        if ok and opts.read_body and status_code == 200 and type(body) == "string" then
            local r_ok, read = pcall(opts.read_body, body)
            if r_ok and type(read) == "table" then
                r_ok, payload = pcall(json.encode,
                    { status_code = status_code, body = "", headers = kept, read = read })
                if not r_ok then payload = nil end
            end
        end
        payload = payload or ok
            and json.encode({ status_code = status_code, body = body or "", headers = kept })
            or json.encode({ status_code = 0, body = tostring(status_code) })
        BaseHandler.writeAllToFD(child_write_fd, payload)
        ffi.C.close(child_write_fd)
        pcall(function() ffi.C._exit(0) end)
    end
    local pid, read_fd = ffiutil.runInSubProcess(fetch_fn, true)
    if not pid then
        on_done(nil, "failed to start fetch subprocess")
        return nil
    end

    local UIManager = require("ui/uimanager")
    local cancelled = false
    local chunk_size = 65536
    local buffer = ffi.new("char[?]", chunk_size)
    -- The reads below take the buffer itself: a pointer cast from it keeps
    -- nothing alive, and the poll runs long after this function returned,
    -- when the buffer's own variable is gone and LuaJIT may have freed it
    -- (the child's bytes then land in memory that is in use: B769)
    local parts = {}

    local function finish()
        ffi.C.close(read_fd)
        if cancelled then return end
        local raw = table.concat(parts)
        local ok, decoded = pcall(json.decode, raw)
        if ok and type(decoded) == "table" then
            -- luajson decodes JSON null to a truthy sentinel — type-check both fields.
            local status = type(decoded.status_code) == "number" and decoded.status_code or nil
            local body = type(decoded.body) == "string" and decoded.body or ""
            local kept = type(decoded.headers) == "table" and decoded.headers or nil
            -- The child encodes a transport error as status 0 + message body.
            if status == 0 then status = nil end
            on_done(status, body, kept, type(decoded.read) == "table" and decoded.read or nil)
        else
            on_done(nil, "failed to parse fetch subprocess response")
        end
    end

    local function poll()
        if cancelled then
            ffi.C.close(read_fd)
            return
        end
        while true do
            local available = ffiutil.getNonBlockingReadSize(read_fd) or 0
            if available > 0 then
                local bytes = tonumber(ffi.C.read(read_fd, buffer, chunk_size))
                if bytes and bytes > 0 then parts[#parts + 1] = ffi.string(buffer, bytes)
                else finish() return end
            elseif ffiutil.isSubProcessDone(pid) then
                while true do
                    local bytes = tonumber(ffi.C.read(read_fd, buffer, chunk_size))
                    if not bytes or bytes <= 0 then break end
                    parts[#parts + 1] = ffi.string(buffer, bytes)
                end
                finish()
                return
            else
                -- Once the answer is flowing, drain it quickly: the child
                -- waits on a full pipe until we read (a catalog runs to
                -- megabytes, one pipe-full per poll on a one-core reader)
                UIManager:scheduleIn(#parts > 0 and 0.01 or 0.15, poll)
                return
            end
        end
    end
    UIManager:scheduleIn(0.15, poll)

    return function()
        if cancelled then return end
        cancelled = true
        pcall(ffiutil.terminateSubProcess, pid)
    end
end

--- Socket read timeout for the request subprocess, in seconds (maintainer
--- 2026-08-18). This is a BLOCK timeout — LuaSocket's set_timeout(block, -1)
--- caps a single read, not the whole request — and a NON-streaming request is
--- one long silent read: nothing arrives until the model has finished. The old
--- 180 killed a 384-second X-Ray update that had already returned HTTP 200,
--- wasting the whole paid request. Killing a slow request is worse than
--- letting it run: the reader can cancel from the loading dialog, close the
--- book, or exit, and the ladder records the stop either way.
BaseHandler.SUBPROCESS_READ_TIMEOUT = 900

--- Background request function for streaming responses
--- This function is used to make a request in the background (subprocess),
--- and write the response to a pipe for real-time processing.
--- @param url string: The URL to make the request to
--- @param headers table: HTTP headers for the request
--- @param body string: Request body (JSON encoded)
--- @return function: A function to be run in subprocess via ffiutil.runInSubProcess
function BaseHandler:backgroundRequest(url, headers, body)
    headers = BaseHandler.withUserAgent(headers)
    -- Pre-resolve DNS in parent process (macOS only)
    local resolved_ip = BaseHandler.resolveForSubprocess(url)

    return function(pid, child_write_fd)
        if not pid or not child_write_fd then
            logger.warn("Invalid parameters for background request")
            return
        end

        -- Wrap subprocess body in pcall to catch any initialization errors
        local subprocess_ok, subprocess_err = pcall(function()
            -- The data of the pictures this request carries goes in here, in the
            -- child
            local headers, body = Pictures.outgoing(headers, body)  -- luacheck: ignore 432
            local is_https = string.sub(url, 1, 8) == "https://"
            if is_https and ffi.os == "OSX" then
                -- macOS: use raw SSL to bypass http.request which hangs after fork
                local ssl_sock, status_code, is_chunked, resp_headers = requestOnMac(
                    url, resolved_ip, BaseHandler.SUBPROCESS_READ_TIMEOUT, "POST", headers, body)
                if not ssl_sock then
                    logger.warn("Background request:", status_code)
                    ffiutil.writeToFD(child_write_fd,
                        string.format("\r\n%s%s\n\n", self.PROTOCOL_NON_200, status_code))
                    return
                end
                -- Rate-limit headers first (also on a non-200: a refusal's own headers
                -- name the plan's allowance)
                local rl_marker = RateLimits.encodeMarker(resp_headers)
                if rl_marker then ffiutil.writeToFD(child_write_fd, rl_marker) end

                local length = tonumber(resp_headers["content-length"])
                if status_code ~= 200 then
                    local err_body = readFullBody(ssl_sock, is_chunked, length)
                    -- Collapse to one line so the streaming reader captures the whole
                    -- message (a multi-line JSON body would be truncated to "{").
                    ffiutil.writeToFD(child_write_fd,
                        string.format("\r\n%s%s\n\n", self.PROTOCOL_NON_200,
                            BaseHandler.formatNon200(status_code, err_body)))
                else
                    local broke_off = readBody(ssl_sock, is_chunked, length,
                        function(piece) ffiutil.writeToFD(child_write_fd, piece) end)
                    if broke_off then
                        logger.warn("Background request broke off:", broke_off, "url:", BaseHandler.addressForLog(url))
                        ffiutil.writeToFD(child_write_fd, string.format("\r\n%s%s\n\n",
                            self.PROTOCOL_NON_200, BaseHandler.lostConnection(broke_off)))
                    end
                end

                ssl_sock:close()
            else
                -- Non-macOS or non-HTTPS: use standard http.request path
                local su_ok, socketutil = pcall(require, "socketutil")
                if su_ok and socketutil then
                    socketutil:set_timeout(BaseHandler.SUBPROCESS_READ_TIMEOUT, -1)
                elseif is_https then
                    https.TIMEOUT = BaseHandler.SUBPROCESS_READ_TIMEOUT
                end

                -- macOS http (ollama, custom local providers): connect by the
                -- parent-resolved IP — getaddrinfo in the forked child SIGSEGVs
                -- (see resolveForSubprocess). resolved_ip is nil off-macOS.
                local request_url, host_header =
                    BaseHandler.urlWithResolvedIP(url, resolved_ip)
                local req_headers = headers or {}
                if host_header then
                    local h = {}
                    for k, v in pairs(req_headers) do h[k] = v end
                    h["Host"] = host_header
                    req_headers = h
                end

                local to_pipe = ltn12.sink.file(wrap_fd(child_write_fd))
                local arrived = false  -- some of the answer did
                local request = {
                    url = request_url,
                    method = "POST",
                    headers = req_headers,
                    source = ltn12.source.string(body or ""),
                    sink = function(piece, sink_err)
                        if piece and piece ~= "" then arrived = true end
                        return to_pipe(piece, sink_err)
                    end,
                }

                local ok, code, _headers, status
                ok, code, _headers, status = pcall(function()
                    return socket.skip(1, http.request(request))
                end)

                -- Rate-limit headers: on this path the body has already streamed into
                -- the pipe, so the marker trails it; both parents accept it anywhere
                if ok then
                    local rl_marker = RateLimits.encodeMarker(_headers)
                    if rl_marker then ffiutil.writeToFD(child_write_fd, rl_marker) end
                end

                if not ok then
                    local err_msg = tostring(code)
                    logger.warn("Background request error:", err_msg, "url:", BaseHandler.addressForLog(url))
                    ffiutil.writeToFD(child_write_fd,
                        string.format("\r\n%sConnection error: %s\n\n",
                            self.PROTOCOL_NON_200, err_msg))
                elseif code ~= 200 then
                    logger.warn("Background request non-200:", code, "status:", status,
                        "url:", BaseHandler.addressForLog(url))
                    local numeric_code = tonumber(code)
                    if not numeric_code then
                        -- luasocket signals a transport failure as nil + an error
                        -- STRING, and socket.skip shifts that string into `code`.
                        -- Coercing it to 0 turned "connection refused" into
                        -- "Error 0: Request failed" on screen, hiding the only
                        -- fact that mattered (device 2026-08-20: a stopped local
                        -- server was indistinguishable from a broken request).
                        -- The server's name goes with it: for a local provider,
                        -- WHICH server is unreachable is half the diagnosis.
                        -- A server that had begun to answer was reached: its
                        -- connection broke, and the reader of the pipe keeps
                        -- what came before this line.
                        ffiutil.writeToFD(child_write_fd,
                            string.format("\r\n%s%s\n\n", self.PROTOCOL_NON_200,
                                arrived and BaseHandler.lostConnection(code)
                                    or BaseHandler.cannotReach(url, code)))
                    else
                        local status_text = status and status:match("^HTTP/%S+%s+%d+%s+(.+)$")
                            or status or "Request failed"
                        ffiutil.writeToFD(child_write_fd,
                            string.format("\r\n%sError %d: %s\n\n",
                                self.PROTOCOL_NON_200, numeric_code, status_text))
                    end
                end
            end
        end)

        -- If the subprocess body threw an error, write it to the pipe
        if not subprocess_ok then
            local err_msg = tostring(subprocess_err)
            ffiutil.writeToFD(child_write_fd,
                string.format("\r\nX-NON-200-STATUS:Subprocess error: %s\n\n", err_msg))
        end

        ffi.C.close(child_write_fd)

        -- #87: exit raw to skip __cxa_finalize (SIGSEGV in the Adreno GL driver on some
        -- Boox/Android devices). No-op where KOReader core already _exits. This single
        -- child closure is forked for BOTH streaming and non-streaming requests.
        pcall(function() ffi.C._exit(0) end)
    end
end

return BaseHandler
