--[[
koassistant/request/machine_translate.lua - a translation no model wrote (B785).

The plugin's own Translate can run on the translator KOReader itself uses
(Google Translate's free endpoint, no key) in place of an AI model. Which of
the two runs is the reader's dial (BookSettings.resolveTranslateEngine: one
run from the hold menu, this book, all books). The answer goes through the
same window, popup, keep mark, record and file for Anki as a model's, recorded
with this engine where a model's name stands.

What is sent, and to whom: the text to translate and two language codes, to
the server KOReader's translator is set to. Nothing else: no prompt, no book
info, no text around the selection, no key.

The address is built the way KOReader's translator builds its own; the request
is sent by the plugin's own fetch in a child process, behind the waiting
message every whole answer has (KOReader's function blocks the screen while it
waits, and a host name looked up in a forked child ends the app on macOS).

Pure but for `server`, `backgroundFn` and `send`. tests/unit/test_machine_translate.lua.
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local MachineTranslate = {}

-- What answered, where a model's name stands (the note's menu, the Anki file's
-- Model column, the chat's own line), and the id a provider's stands under
MachineTranslate.LABEL = "Google Translate"
MachineTranslate.PROVIDER = "google_translate"

MachineTranslate.SERVER = "https://translate.googleapis.com/"
MachineTranslate.PATH = "/translate_a/single"
-- One request's text as it stands in the address (escaped bytes). A page of a
-- book in a script that takes nine bytes a letter is several requests.
MachineTranslate.CHUNK_BYTES = 4500
MachineTranslate.TIMEOUT = 45

-- Google's code for each language it translates, by the language's English
-- name in lowercase (the list of KOReader's own translator, 2026.07)
local NAMES = {
    ["abkhaz"] = "ab", ["acehnese"] = "ace", ["acholi"] = "ach", ["afar"] = "aa", ["afrikaans"] = "af",
    ["albanian"] = "sq", ["alur"] = "alz", ["amharic"] = "am", ["arabic"] = "ar", ["armenian"] = "hy",
    ["assamese"] = "as", ["avar"] = "av", ["awadhi"] = "awa", ["aymara"] = "ay", ["azerbaijani"] = "az",
    ["balinese"] = "ban", ["baluchi"] = "bal", ["bambara"] = "bm", ["baoulé"] = "bci", ["bashkir"] = "ba",
    ["basque"] = "eu", ["batak karo"] = "btx", ["batak simalungun"] = "bts", ["batak toba"] = "bbc",
    ["belarusian"] = "be", ["bemba"] = "bem", ["bengali"] = "bn", ["betawi"] = "bew", ["bhojpuri"] = "bho",
    ["bikol"] = "bik", ["bosnian"] = "bs", ["breton"] = "br", ["bulgarian"] = "bg", ["buryat"] = "bua",
    ["cantonese"] = "yue", ["catalan"] = "ca", ["cebuano"] = "ceb", ["chamorro"] = "ch", ["chechen"] = "ce",
    ["chichewa"] = "ny", ["chinese (simplified)"] = "zh", ["chinese (traditional)"] = "zh-TW", ["chuukese"] = "chk",
    ["chuvash"] = "cv", ["corsican"] = "co", ["crimean tatar (cyrillic)"] = "crh", ["crimean tatar (latin)"] = "crh-Latn",
    ["croatian"] = "hr", ["czech"] = "cs", ["danish"] = "da", ["dari"] = "fa-AF", ["dhivehi"] = "dv",
    ["dinka"] = "din", ["dogri"] = "doi", ["dombe"] = "dov", ["dutch"] = "nl", ["dyula"] = "dyu", ["dzongkha"] = "dz",
    ["english"] = "en", ["esperanto"] = "eo", ["estonian"] = "et", ["ewe"] = "ee", ["faroese"] = "fo",
    ["fijian"] = "fj", ["filipino"] = "tl", ["finnish"] = "fi", ["fon"] = "fon", ["french"] = "fr",
    ["french (canada)"] = "fr-CA", ["frisian"] = "fy", ["friulian"] = "fur", ["fulani"] = "ff", ["ga"] = "gaa",
    ["galician"] = "gl", ["georgian"] = "ka", ["german"] = "de", ["greek"] = "el", ["guarani"] = "gn",
    ["gujarati"] = "gu", ["haitian creole"] = "ht", ["hakha chin"] = "cnh", ["hausa"] = "ha", ["hawaiian"] = "haw",
    ["hebrew"] = "he", ["hiligaynon"] = "hil", ["hindi"] = "hi", ["hmong"] = "hmn", ["hungarian"] = "hu",
    ["hunsrik"] = "hrx", ["iban"] = "iba", ["icelandic"] = "is", ["igbo"] = "ig", ["ilocano"] = "ilo",
    ["indonesian"] = "id", ["inuktut (latin)"] = "iu-Latn", ["inuktut (syllabics)"] = "iu", ["irish"] = "ga",
    ["italian"] = "it", ["jamaican patois"] = "jam", ["japanese"] = "ja", ["javanese"] = "jw", ["jingpo"] = "kac",
    ["kalaallisut"] = "kl", ["kannada"] = "kn", ["kanuri"] = "kr", ["kapampangan"] = "pam", ["kazakh"] = "kk",
    ["khasi"] = "kha", ["khmer"] = "km", ["kiga"] = "cgg", ["kikongo"] = "kg", ["kinyarwanda"] = "rw",
    ["kituba"] = "ktu", ["kokborok"] = "trp", ["komi"] = "kv", ["konkani"] = "gom", ["korean"] = "ko",
    ["krio"] = "kri", ["kurdish (kurmanji)"] = "ku", ["kurdish (sorani)"] = "ckb", ["kyrgyz"] = "ky",
    ["lao"] = "lo", ["latgalian"] = "ltg", ["latin"] = "la", ["latvian"] = "lv", ["ligurian"] = "lij",
    ["limburgish"] = "li", ["lingala"] = "ln", ["lithuanian"] = "lt", ["lombard"] = "lmo", ["luganda"] = "lg",
    ["luo"] = "luo", ["luxembourgish"] = "lb", ["macedonian"] = "mk", ["madurese"] = "mad", ["maithili"] = "mai",
    ["makassar"] = "mak", ["malagasy"] = "mg", ["malay"] = "ms", ["malay (jawi)"] = "ms-Arab", ["malayalam"] = "ml",
    ["maltese"] = "mt", ["mam"] = "mam", ["manx"] = "gv", ["maori"] = "mi", ["marathi"] = "mr", ["marshallese"] = "mh",
    ["marwadi"] = "mwr", ["mauritian creole"] = "mfe", ["meadow mari"] = "chm", ["meiteilon (manipuri)"] = "mni-Mtei",
    ["minang"] = "min", ["mizo"] = "lus", ["mongolian"] = "mn", ["myanmar (burmese)"] = "my", ["nahuatl (eastern huasteca)"] = "nhe",
    ["ndau"] = "ndc-ZW", ["ndebele (south)"] = "nr", ["nepalbhasa (newari)"] = "new", ["nepali"] = "ne",
    ["nko"] = "bm-Nkoo", ["norwegian"] = "no", ["nuer"] = "nus", ["occitan"] = "oc", ["odia (oriya)"] = "or",
    ["oromo"] = "om", ["ossetian"] = "os", ["pangasinan"] = "pag", ["papiamento"] = "pap", ["pashto"] = "ps",
    ["persian"] = "fa", ["polish"] = "pl", ["portuguese (brazil)"] = "pt", ["portuguese (portugal)"] = "pt-PT",
    ["punjabi (gurmukhi)"] = "pa", ["punjabi (shahmukhi)"] = "pa-Arab", ["quechua"] = "qu", ["qʼeqchiʼ"] = "kek",
    ["romani"] = "rom", ["romanian"] = "ro", ["rundi"] = "rn", ["russian"] = "ru", ["sami (north)"] = "se",
    ["samoan"] = "sm", ["sango"] = "sg", ["sanskrit"] = "sa", ["santali (latin)"] = "sat-Latn", ["santali (ol chiki)"] = "sat",
    ["scots gaelic"] = "gd", ["sepedi"] = "nso", ["serbian"] = "sr", ["sesotho"] = "st", ["seychellois creole"] = "crs",
    ["shan"] = "shn", ["shona"] = "sn", ["sicilian"] = "scn", ["silesian"] = "szl", ["sindhi"] = "sd",
    ["sinhala"] = "si", ["slovak"] = "sk", ["slovenian"] = "sl", ["somali"] = "so", ["spanish"] = "es",
    ["sundanese"] = "su", ["susu"] = "sus", ["swahili"] = "sw", ["swati"] = "ss", ["swedish"] = "sv",
    ["tahitian"] = "ty", ["tajik"] = "tg", ["tamazight"] = "ber-Latn", ["tamazight (tifinagh)"] = "ber",
    ["tamil"] = "ta", ["tatar"] = "tt", ["telugu"] = "te", ["tetum"] = "tet", ["thai"] = "th", ["tibetan"] = "bo",
    ["tigrinya"] = "ti", ["tiv"] = "tiv", ["tok pisin"] = "tpi", ["tongan"] = "to", ["tshiluba"] = "lua",
    ["tsonga"] = "ts", ["tswana"] = "tn", ["tulu"] = "tcy", ["tumbuka"] = "tum", ["turkish"] = "tr",
    ["turkmen"] = "tk", ["tuvan"] = "tyv", ["twi"] = "ak", ["udmurt"] = "udm", ["ukrainian"] = "uk",
    ["urdu"] = "ur", ["uyghur"] = "ug", ["uzbek"] = "uz", ["venda"] = "ve", ["venetian"] = "vec", ["vietnamese"] = "vi",
    ["waray"] = "war", ["welsh"] = "cy", ["wolof"] = "wo", ["xhosa"] = "xh", ["yakut"] = "sah", ["yiddish"] = "yi",
    ["yoruba"] = "yo", ["yucatec maya"] = "yua", ["zapotec"] = "zap", ["zulu"] = "zu",
}

-- The plugin's own names where they are not the list's, other common names,
-- and what Google has no translation for (false)
local OWN = {
    ["chinese"] = "zh",
    ["mandarin"] = "zh",
    ["portuguese"] = "pt-PT",
    ["portuguese (portugal)"] = "pt-PT",
    ["portuguese (brazilian)"] = "pt",
    ["norwegian (bokmål)"] = "no",
    ["norwegian (nynorsk)"] = false,
    ["classical arabic"] = "ar",
    ["ancient greek"] = false,
    ["biblical hebrew"] = false,
    ["tagalog"] = "tl",
    ["farsi"] = "fa",
    ["burmese"] = "my",
    ["punjabi"] = "pa",
    ["kurdish"] = "ku",
    ["gaelic"] = "gd",
    ["scottish gaelic"] = "gd",
    ["flemish"] = "nl",
    ["castilian"] = "es",
}

local function escape(text)
    return (tostring(text):gsub("[^A-Za-z0-9%-_%.~]", function(c)
        return string.format("%%%02X", c:byte())
    end))
end
MachineTranslate.escape = escape

--- Google's code for a language as the plugin names it ("French",
--- "Chinese (Traditional)", a name the reader typed), or nil when Google has
--- none. Pure.
function MachineTranslate.code(language)
    if type(language) ~= "string" then return nil end
    local name = language:gsub("^%s+", ""):gsub("%s+$", ""):lower()
    if name == "" then return nil end
    if OWN[name] ~= nil then return OWN[name] or nil end
    if NAMES[name] then return NAMES[name] end
    -- "Spanish (Mexico)": the language before the bracket
    local base = name:match("^(.-)%s*%(")
    if base and base ~= "" then
        if OWN[base] ~= nil then return OWN[base] or nil end
        return NAMES[base]
    end
    return nil
end

--- Whether an action takes the dial: the plugin's own Translate, wherever it
--- is started from (the highlight menu, a bypass, Translate Page, a window's
--- selection popup). A reader's own translating action is a prompt for a
--- model and stays one. Pure.
function MachineTranslate.appliesTo(action)
    return type(action) == "table" and action.id == "translate"
end

--- What one run sends, or nil and why not ("empty", "language"). Pure.
-- @param text string the text to translate
-- @param language string the target language as the plugin names it
-- @param opts table|nil { printed_lines = the text is a PDF or DjVu page as its
--   printed lines: a sentence runs over several of them, and a translator
--   that takes each line for itself translates halves of sentences. The lines
--   are joined, as the translate window joins them for a model's answer. }
function MachineTranslate.job(text, language, opts)
    if type(text) ~= "string" or not text:find("%S") then return nil, "empty" end
    local code = MachineTranslate.code(language)
    if not code then return nil, "language" end
    if opts and opts.printed_lines then
        text = text:gsub("[ \t]*\n[ \t]*", " ")
    end
    return { text = text, target = code, source = "auto", language = language }
end

--- The sentence for a language Google has no translation for.
function MachineTranslate.noLanguageText(language)
    return T(_("Google Translate has no %1."), tostring(language or "?"))
end

--- The request's address for one piece of text. Pure.
function MachineTranslate.url(server, text, target, source)
    if type(server) ~= "string" or server == "" then server = MachineTranslate.SERVER end
    server = server:gsub("/+$", "")
    return server .. MachineTranslate.PATH
        .. "?client=gtx&ie=UTF-8&oe=UTF-8&sl=" .. escape(source or "auto")
        .. "&tl=" .. escape(target) .. "&dt=t&q=" .. escape(text)
end

-- The longest prefix of `s` whose escaped form fits `budget`, ending after a
-- sentence when it holds the end of one (a full stop where it ends one:
-- ScopeResolver.stopEnds), else at a space, else on a whole character
local function fitting(s, budget)
    local stopEnds = require("koassistant.request.scope_resolver").stopEnds
    local used, last_stop, last_space, i = 0, nil, nil, 1
    local n = #s
    while i <= n do
        local b = s:byte(i)
        local len = 1
        if b >= 0xF0 then len = 4 elseif b >= 0xE0 then len = 3 elseif b >= 0xC0 then len = 2 end
        local cost = 0
        for k = i, math.min(i + len - 1, n) do
            local c = s:byte(k)
            local plain = (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
                or c == 45 or c == 95 or c == 46 or c == 126
            cost = cost + (plain and 1 or 3)
        end
        if used + cost > budget then break end
        used = used + cost
        local char = s:sub(i, i + len - 1)
        i = i + len
        if char == " " or char == "\n" or char == "\t" then
            last_space = i - 1
        elseif char == "." and stopEnds(s, i - 1) or char == "!" or char == "?" or char == ";"
                or char == "\u{3002}" or char == "\u{FF01}" or char == "\u{FF1F}"
                or char == "\u{061F}" or char == "\u{0964}" then
            last_stop = i - 1
        end
    end
    if i > n then return n end
    local cut = last_stop or last_space or (i - 1)
    if cut < 1 then cut = math.max(i - 1, 1) end
    return cut
end

--- The text in pieces one request can carry, in order: { text = , tail = },
--- `tail` the white space that followed the piece (a translation comes back
--- without it). The pieces and their tails joined are the text. Cut at a line's
--- end, else after a sentence, else at a space, never inside a character. Pure.
function MachineTranslate.split(text, budget)
    budget = budget or MachineTranslate.CHUNK_BYTES
    local out = {}
    local rest = tostring(text or "")
    local lead = rest:match("^%s*")
    if lead ~= "" then
        out[#out + 1] = { text = "", tail = lead }
        rest = rest:sub(#lead + 1)
    end
    while rest ~= "" do
        local take
        if #escape(rest) <= budget then
            take = #rest
        else
            -- whole lines while they fit
            local upto, pos = 0, 1
            while true do
                local nl = rest:find("\n", pos, true)
                if not nl then break end
                if #escape(rest:sub(1, nl)) > budget then break end
                upto = nl
                pos = nl + 1
            end
            take = upto > 0 and upto or fitting(rest, budget)
        end
        local piece = rest:sub(1, take)
        rest = rest:sub(take + 1)
        -- white space between two pieces belongs to the first one's tail
        local more = rest:match("^%s*")
        if more ~= "" then
            piece = piece .. more
            rest = rest:sub(#more + 1)
        end
        local body, tail = piece:match("^(.-)(%s*)$")
        out[#out + 1] = { text = body, tail = tail }
    end
    return out
end

--- The translation in Google's answer (its list of sentence pairs, decoded),
--- and the language it took the text for. nil when the answer holds none. Pure.
function MachineTranslate.parse(decoded)
    if type(decoded) ~= "table" or type(decoded[1]) ~= "table" then return nil end
    local out = {}
    for _idx, pair in ipairs(decoded[1]) do
        if type(pair) == "table" and type(pair[1]) == "string" then out[#out + 1] = pair[1] end
    end
    local text = table.concat(out)
    if not text:find("%S") then return nil end
    return text, type(decoded[3]) == "string" and decoded[3] or nil
end

--- The server KOReader's own translator is set to (its hidden `trans_server`
--- setting, else Google's): one place to change it for both.
function MachineTranslate.server()
    local ok, Translator = pcall(require, "ui/translator")
    if ok and type(Translator) == "table" and Translator.getTransServer then
        local got, server = pcall(Translator.getTransServer, Translator)
        if got and type(server) == "string" and server ~= "" then return server end
    end
    return MachineTranslate.SERVER
end

--- The request as a function for a child process (the whole-answer path's
--- contract: the answer's bytes into the pipe, or one marked line that says
--- what failed). Every piece is asked for in turn; the child writes ONE small
--- JSON object, { translation, source }. Nothing of the text is logged, and no
--- error names the address (the text is part of it).
-- @param job table from MachineTranslate.job
-- @param server string|nil
function MachineTranslate.backgroundFn(job, server)
    local BaseHandler = require("koassistant.api.base")
    server = server or MachineTranslate.server()
    local pieces = MachineTranslate.split(job.text, MachineTranslate.CHUNK_BYTES)
    -- the host name is looked up here, in the parent (never in the child)
    local resolved_ip = BaseHandler.resolveForSubprocess(MachineTranslate.url(server, "", job.target, job.source))
    return function(pid, child_write_fd)
        if not pid or not child_write_fd then return end
        local ffi = require("ffi")
        local ffiutil = require("ffi/util")
        local json = require("json")
        local function fail(what)
            ffiutil.writeToFD(child_write_fd, string.format("\r\n%s%s\n\n",
                BaseHandler.PROTOCOL_NON_200, (tostring(what):gsub("%s+", " "))))
        end
        local ok, err = pcall(function()
            local parts, detected = {}, nil
            for _idx, piece in ipairs(pieces) do
                if piece.text == "" then
                    parts[#parts + 1] = piece.tail
                else
                    local status, body = BaseHandler.fetchInSubprocess(
                        MachineTranslate.url(server, piece.text, job.target, job.source),
                        { method = "GET", resolved_ip = resolved_ip, timeout = MachineTranslate.TIMEOUT })
                    if not status then
                        return fail("MT unreachable: " .. tostring(body))
                    end
                    if status ~= 200 then
                        return fail("MT status " .. tostring(status))
                    end
                    local decoded_ok, decoded = pcall(json.decode, body)
                    local text, source = MachineTranslate.parse(decoded_ok and decoded or nil)
                    if not text then
                        return fail("MT unreadable")
                    end
                    parts[#parts + 1] = text:gsub("%s+$", "") .. piece.tail
                    detected = detected or source
                end
            end
            BaseHandler.writeAllToFD(child_write_fd,
                json.encode({ translation = table.concat(parts), source = detected }))
        end)
        if not ok then fail("MT failed: " .. tostring(err)) end
        ffi.C.close(child_write_fd)
        pcall(function() ffi.C._exit(0) end)
    end
end

--- Send one job through the router's whole-answer path, which the router
--- hands in: the same waiting message that moves, the same tap that stops it,
--- the answer handed on as a model's is. Nothing of the config's provider,
--- model or key is read; the path gets a view of the config that holds what
--- its waiting message and its Stop need, and asks for plain errors.
-- @param config table the request's config (features, _register_cancel)
-- @param on_complete function(success, translation, sentence)
-- @param run_whole function(background_fn, name, on_complete, parser, config_view, model)
-- @param pending any what the router returns for "the answer is on its way"
function MachineTranslate.send(job, config, on_complete, run_whole, pending)
    local function done(success, content, err)
        if not success then err = MachineTranslate.errorText(err) end
        on_complete(success, content, err)
    end
    local function run()
        local view = {
            features = config.features,
            _register_cancel = config._register_cancel,
            _plain_request_errors = true,
        }
        local ok, background_fn = pcall(MachineTranslate.backgroundFn, job)
        if not ok or type(background_fn) ~= "function" then
            done(false, nil, "MT failed: could not start")
            return
        end
        run_whole(background_fn, MachineTranslate.LABEL, done, MachineTranslate.responseParser, view, nil)
    end
    local unattended = config.features and config.features._background_request
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if not unattended and ok and type(NetworkMgr) == "table" and NetworkMgr.runWhenConnected then
        NetworkMgr:runWhenConnected(run)
    else
        run()
    end
    return pending
end

--- The whole-answer path's reader of what the child wrote.
-- @return boolean ok, string translation or the sentence for the reader
function MachineTranslate.responseParser(parsed)
    local text = type(parsed) == "table" and parsed.translation or nil
    if type(text) == "string" and text:find("%S") then return true, text end
    return false, _("Google Translate sent no translation back.")
end

--- A failed request in the reader's words (the child's marked line, or the
--- path's own sentence, which is passed on as it is).
function MachineTranslate.errorText(err)
    if type(err) ~= "string" or err == "" then return _("Google Translate did not answer.") end
    local why = err:match("MT unreachable:%s*(.-)%s*$")
    if why then
        why = why:gsub("^Cannot reach %S+: ", "")  -- the sentence below says who
        return T(_("Google Translate could not be reached (%1). Check the connection and try again."), why)
    end
    local status = err:match("MT status (%d+)")
    if status == "429" then
        return _("Google Translate refused the request: too many translations in a short time. Try again in a while.")
    elseif status then
        return T(_("Google Translate answered with an error (HTTP %1)."), status)
    end
    if err:find("MT unreadable", 1, true) or err:find("Failed to parse response", 1, true) then
        return _("Google Translate's answer could not be read.")
    end
    local failed = err:match("MT failed:%s*(.-)%s*$")
    if failed then
        return T(_("The translation could not be made (%1)."), failed)
    end
    return err
end

--- The record of what a machine translation's request carried, in the shape
--- an answer's debug record has: the chat window's debug block prints it and
--- says that nothing of the prompt was sent.
function MachineTranslate.debugInfo(job)
    return {
        provider = MachineTranslate.PROVIDER,
        model = MachineTranslate.LABEL,
        temperature = 0,
        behavior = "none",
        domain = "none",
        machine = job and { target = job.target, source = job.source } or true,
    }
end

MachineTranslate._names = NAMES

return MachineTranslate
