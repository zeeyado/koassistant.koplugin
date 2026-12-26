-- Language data for KOAssistant
-- Shared module for language display names (native scripts)
--
-- Regular languages are shown in native script.
-- Classical/scholarly languages are shown in English.

local Languages = {}

-- Regular languages with native script display names
Languages.REGULAR = {
    { id = "Arabic", display = "العربية" },
    { id = "Bengali", display = "বাংলা" },
    { id = "Bulgarian", display = "Български" },
    { id = "Catalan", display = "Català" },
    { id = "Chinese (Simplified)", display = "简体中文" },
    { id = "Chinese (Traditional)", display = "繁體中文" },
    { id = "Croatian", display = "Hrvatski" },
    { id = "Czech", display = "Čeština" },
    { id = "Danish", display = "Dansk" },
    { id = "Dutch", display = "Nederlands" },
    { id = "English", display = "English" },
    { id = "Estonian", display = "Eesti" },
    { id = "Finnish", display = "Suomi" },
    { id = "French", display = "Français" },
    { id = "Georgian", display = "ქართული" },
    { id = "German", display = "Deutsch" },
    { id = "Greek", display = "Ελληνικά" },
    { id = "Hindi", display = "हिन्दी" },
    { id = "Hungarian", display = "Magyar" },
    { id = "Icelandic", display = "Íslenska" },
    { id = "Indonesian", display = "Bahasa Indonesia" },
    { id = "Irish", display = "Gaeilge" },
    { id = "Italian", display = "Italiano" },
    { id = "Japanese", display = "日本語" },
    { id = "Korean", display = "한국어" },
    { id = "Latvian", display = "Latviešu" },
    { id = "Lithuanian", display = "Lietuvių" },
    { id = "Macedonian", display = "Македонски" },
    { id = "Norwegian (Bokmål)", display = "norsk (bm)" },
    { id = "Norwegian (Nynorsk)", display = "norsk (nn)" },
    { id = "Persian", display = "فارسی" },
    { id = "Polish", display = "Polski" },
    { id = "Portuguese", display = "Português" },
    { id = "Portuguese (Brazilian)", display = "Português (br)" },
    { id = "Romanian", display = "Română" },
    { id = "Russian", display = "Русский" },
    { id = "Serbian", display = "Српски" },
    { id = "Slovak", display = "Slovenčina" },
    { id = "Slovenian", display = "Slovenščina" },
    { id = "Spanish", display = "Español" },
    { id = "Swedish", display = "Svenska" },
    { id = "Thai", display = "ไทย" },
    { id = "Turkish", display = "Türkçe" },
    { id = "Ukrainian", display = "Українська" },
    { id = "Urdu", display = "اردو" },
    { id = "Vietnamese", display = "Tiếng Việt" },
    { id = "Welsh", display = "Cymraeg" },
}

-- Classical/scholarly languages (displayed in English only)
Languages.CLASSICAL = {
    "Ancient Greek",
    "Biblical Hebrew",
    "Classical Arabic",
    "Latin",
    "Sanskrit",
}

-- RTL (Right-to-Left) languages
-- Used for BiDi text alignment in dictionary/translation contexts
Languages.RTL_LANGUAGES = {
    "Arabic",
    "Classical Arabic",
    "Persian",
    "Urdu",
}

-- Check if a language is RTL
function Languages.isRTL(lang_id)
    if not lang_id then return false end
    for _, rtl_lang in ipairs(Languages.RTL_LANGUAGES) do
        if lang_id == rtl_lang then return true end
    end
    return false
end

-- Build display name lookup for regular languages
Languages.DISPLAY_MAP = {}
for _, lang in ipairs(Languages.REGULAR) do
    Languages.DISPLAY_MAP[lang.id] = lang.display
end

-- Get display name for a language (native script for regular, as-is for classical/custom)
function Languages.getDisplay(lang_id)
    return Languages.DISPLAY_MAP[lang_id] or lang_id
end

-- Get all language IDs (regular + classical)
function Languages.getAllIds()
    local ids = {}
    for _, lang in ipairs(Languages.REGULAR) do
        table.insert(ids, lang.id)
    end
    for _, lang in ipairs(Languages.CLASSICAL) do
        table.insert(ids, lang)
    end
    return ids
end

-- KOReader locale code → plugin language ID mapping
-- Covers the locales of KOReader's frontend/ui/language.lua except Hebrew
-- (no plugin language for it yet); Esperanto, Basque, Galician and Kazakh
-- resolve through KOREADER_LOCALE_FALLBACK below.
-- Uses base codes where KOReader uses country-specific codes (e.g., it for it_IT)
Languages.KOREADER_LOCALE_MAP = {
    C       = "English",
    en      = "English",
    ar      = "Arabic",
    bg      = "Bulgarian",
    bn      = "Bengali",
    ca      = "Catalan",
    cs      = "Czech",
    da      = "Danish",
    de      = "German",
    el      = "Greek",
    es      = "Spanish",
    fa      = "Persian",
    fi      = "Finnish",
    fr      = "French",
    ga      = "Irish",
    hi      = "Hindi",
    hr      = "Croatian",
    hu      = "Hungarian",
    id      = "Indonesian",
    it      = "Italian",
    ja      = "Japanese",
    ka      = "Georgian",
    ko      = "Korean",
    lt      = "Lithuanian",
    lv      = "Latvian",
    nb      = "Norwegian (Bokmål)",
    nl      = "Dutch",
    pl      = "Polish",
    pt_PT   = "Portuguese",
    pt_BR   = "Portuguese (Brazilian)",
    ro      = "Romanian",
    ru      = "Russian",
    sk      = "Slovak",
    sl      = "Slovenian",
    sr      = "Serbian",
    sv      = "Swedish",
    th      = "Thai",
    tr      = "Turkish",
    uk      = "Ukrainian",
    vi      = "Vietnamese",
    zh_CN   = "Chinese (Simplified)",
    zh_TW   = "Chinese (Traditional)",
}

-- Fallback names for KOReader locales not in REGULAR
-- AI understands these language names even without native script display
Languages.KOREADER_LOCALE_FALLBACK = {
    eo = "Esperanto",
    eu = "Basque",
    gl = "Galician",
    kk = "Kazakh",
}

--- Detect primary language from KOReader's UI language setting.
--- Returns a plugin language ID (e.g., "French") or nil if unmappable.
--- Does NOT save anything to settings — purely runtime.
--- @return string|nil: Plugin language ID, or nil on failure
function Languages.detectFromKOReader()
    -- Read KOReader's UI language
    local locale = nil
    if G_reader_settings then
        locale = G_reader_settings:readSetting("language")
    end
    if not locale then
        -- Fallback: try to read directly from settings file
        local ok, result = pcall(function()
            local DataStorage = require("datastorage")
            local LuaSettings = require("luasettings")
            local settings = LuaSettings:open(DataStorage:getSettingsDir() .. "/settings.reader.lua")
            return settings:readSetting("language")
        end)
        if ok and result then
            locale = result
        end
    end
    if not locale then
        return nil
    end

    -- Try exact match first
    if Languages.KOREADER_LOCALE_MAP[locale] then
        return Languages.KOREADER_LOCALE_MAP[locale]
    end

    -- Try fallback names (Esperanto, Basque, etc.)
    if Languages.KOREADER_LOCALE_FALLBACK[locale] then
        return Languages.KOREADER_LOCALE_FALLBACK[locale]
    end

    -- Try base language code (e.g., "it_IT" → "it", "ko_KR" → "ko")
    local base = locale:match("^([a-z]+)")
    if base and base ~= locale then
        if Languages.KOREADER_LOCALE_MAP[base] then
            return Languages.KOREADER_LOCALE_MAP[base]
        end
        if Languages.KOREADER_LOCALE_FALLBACK[base] then
            return Languages.KOREADER_LOCALE_FALLBACK[base]
        end
    end

    return nil
end

-- Language codes as books record them (an EPUB's dc:language, a PDF's Lang, KOReader's
-- Typography tag), for the codes KOREADER_LOCALE_MAP and KOREADER_LOCALE_FALLBACK do not
-- already hold: the ISO 639-1 codes of the plugin's languages that are not KOReader UI
-- locales, and the three-letter ISO 639-2 codes (both the bibliographic and the
-- terminological form where they differ, ger and deu). iw and in are the withdrawn
-- codes for Hebrew and Indonesian, which older tools (Java's Locale) still write. Hebrew
-- has no plugin language; it is here so that a book in Hebrew finds a Hebrew the reader
-- added as a custom language.
Languages.BOOK_CODES = {
    et = "Estonian", is = "Icelandic", mk = "Macedonian", ur = "Urdu", cy = "Welsh",
    nn = "Norwegian (Nynorsk)", la = "Latin", sa = "Sanskrit", he = "Hebrew", iw = "Hebrew",
    ["in"] = "Indonesian",
    ara = "Arabic", ben = "Bengali", bul = "Bulgarian", cat = "Catalan", hrv = "Croatian",
    ces = "Czech", cze = "Czech", dan = "Danish", nld = "Dutch", dut = "Dutch",
    eng = "English", est = "Estonian", fin = "Finnish", fra = "French", fre = "French",
    kat = "Georgian", geo = "Georgian", deu = "German", ger = "German", ell = "Greek",
    gre = "Greek", hin = "Hindi", hun = "Hungarian", isl = "Icelandic", ice = "Icelandic",
    ind = "Indonesian", gle = "Irish", ita = "Italian", jpn = "Japanese", kor = "Korean",
    lav = "Latvian", lit = "Lithuanian", mkd = "Macedonian", mac = "Macedonian",
    nob = "Norwegian (Bokmål)", nno = "Norwegian (Nynorsk)", fas = "Persian", per = "Persian",
    pol = "Polish", ron = "Romanian", rum = "Romanian", rus = "Russian", srp = "Serbian",
    slk = "Slovak", slo = "Slovak", slv = "Slovenian", spa = "Spanish", swe = "Swedish",
    tha = "Thai", tur = "Turkish", ukr = "Ukrainian", urd = "Urdu", vie = "Vietnamese",
    cym = "Welsh", wel = "Welsh", lat = "Latin", san = "Sanskrit", grc = "Ancient Greek",
    hbo = "Biblical Hebrew", heb = "Hebrew", epo = "Esperanto", eus = "Basque",
    baq = "Basque", glg = "Galician", kaz = "Kazakh",
}

-- Languages the plugin lists as separate variants. A book that names only the language
-- (zh, Norwegian, pt) could be in any of them, and a book in one variant is still readable
-- to a reader who listed another, so every variant is a candidate, the likeliest first. A
-- more specific code or a region or script subtag (nb, pt-BR, zh-Hant) puts its own
-- variant first.
Languages.VARIANT_FAMILIES = {
    zh = { "Chinese (Simplified)", "Chinese (Traditional)" },
    no = { "Norwegian (Bokmål)", "Norwegian (Nynorsk)" },
    pt = { "Portuguese", "Portuguese (Brazilian)" },
}
local FAMILY_OF_CODE = {
    zh = "zh", zho = "zh", chi = "zh",
    no = "no", nor = "no", nb = "no", nob = "no", nn = "no", nno = "no",
    pt = "pt", por = "pt",
}
local FAMILY_OF_NAME = { chinese = "zh", norwegian = "no" }
local VARIANT_OF_SUBTAG = {
    zh = { hans = "Chinese (Simplified)", cn = "Chinese (Simplified)", sg = "Chinese (Simplified)",
           hant = "Chinese (Traditional)", tw = "Chinese (Traditional)",
           hk = "Chinese (Traditional)", mo = "Chinese (Traditional)" },
    pt = { br = "Portuguese (Brazilian)", pt = "Portuguese" },
}

local function variantsOf(family, first)
    local out = {}
    if first then table.insert(out, first) end
    for _idx, id in ipairs(Languages.VARIANT_FAMILIES[family]) do
        if id ~= first then table.insert(out, id) end
    end
    return out
end

--- The plugin languages a book's recorded language names, the likeliest first: a language
--- code with or without a region ("de", "de-DE", "de_DE", "deu", "pt-BR"), a language id
--- ("German"), its native name ("Deutsch") or a fallback name ("Esperanto"). Empty for
--- anything else: nil, "und", typed text that names no single language ("German and Latin").
--- @param value string|nil
--- @return table language ids, possibly none
function Languages.fromBookLanguage(value)
    if type(value) ~= "string" then return {} end
    local v = value:match("^%s*(.-)%s*$")
    if v == "" then return {} end
    local low = v:lower()

    -- A name: a family's, an id, a native display name or a fallback name
    if FAMILY_OF_NAME[low] then return variantsOf(FAMILY_OF_NAME[low]) end
    local named
    for _idx, id in ipairs(Languages.getAllIds()) do
        if id:lower() == low or (Languages.DISPLAY_MAP[id] or ""):lower() == low then
            named = id
            break
        end
    end
    if not named then
        for _code, name in pairs(Languages.KOREADER_LOCALE_FALLBACK) do
            if name:lower() == low then named = name end
        end
    end
    if named then
        for family, ids in pairs(Languages.VARIANT_FAMILIES) do
            for _idx, id in ipairs(ids) do
                if id == named then return variantsOf(family, named) end
            end
        end
        return { named }
    end

    -- A code: a two- or three-letter language subtag, then any region or script subtags
    local code, rest = low:gsub("_", "-"):match("^(%a%a%a?)(.*)$")
    -- (und, mul, zxx and mis, the codes for an unknown, mixed or no language, are in
    -- none of the tables, so they name nothing)
    if not code or rest:gsub("%-%w+", "") ~= "" then return {} end
    local family = FAMILY_OF_CODE[code]
    if family then
        -- nb, nn and their three-letter forms name their variant themselves
        local first = Languages.BOOK_CODES[code] or Languages.KOREADER_LOCALE_MAP[code]
        local subtags = VARIANT_OF_SUBTAG[family]
        if subtags and not first then
            for sub in rest:gmatch("%w+") do
                if subtags[sub] then first = subtags[sub]; break end
            end
        end
        return variantsOf(family, first)
    end
    local id = Languages.BOOK_CODES[code] or Languages.KOREADER_LOCALE_MAP[code]
        or Languages.KOREADER_LOCALE_FALLBACK[code]
    return id and { id } or {}
end

--- The entry of a reader's language list that a book's language names, spelled as the
--- list spells it, or nil. Entries are compared by the language they name, so a book's
--- "de-DE" finds "German" and a typed "Deutsch", and a variant the reader did not list
--- falls to one they did (a "pt-PT" book finds "Portuguese (Brazilian)"). A value that
--- names no known language finds only an entry spelled the same, case aside.
--- @param value string|nil the book's language, as recorded or as the reader set it
--- @param list table|nil the reader's languages (ids or typed names)
--- @return string|nil
function Languages.findBookLanguageIn(value, list)
    if type(list) ~= "table" or type(value) ~= "string" then return nil end
    for _idx, wanted in ipairs(Languages.fromBookLanguage(value)) do
        for _i, entry in ipairs(list) do
            if entry == wanted or Languages.fromBookLanguage(entry)[1] == wanted then
                return entry
            end
        end
    end
    local low = value:match("^%s*(.-)%s*$"):lower()
    if low == "" then return nil end
    for _i, entry in ipairs(list) do
        if type(entry) == "string" and entry:match("^%s*(.-)%s*$"):lower() == low then
            return entry
        end
    end
    return nil
end

--- Whether a text speaks of a language in words that another one does not have:
--- by its name, in English or in its own ("in arabic", "auf Deutsch"), or by the
--- word itself ("in the language of the passage"), each looked at with the word
--- before it ("in plain language" in both says nothing).
--- @param text string
--- @param other string
--- @return boolean
function Languages.speaksOfMore(text, other)
    local names = { language = true }
    local function add(name) names[name:gsub("%s*%b()", ""):lower()] = true end
    for _idx, lang in ipairs(Languages.REGULAR) do
        add(lang.id)
        add(lang.display)
    end
    for _idx, name in ipairs(Languages.CLASSICAL) do add(name) end
    local low, known = text:lower(), other:lower()
    for name in pairs(names) do
        -- (a name in another script stands as it is: its letters are no %w)
        local word = name:find("^[%w ]+$") and "%f[%w]" .. name .. "%f[%W]" or name
        local s, e = low:find(word)
        while s do
            local said = low:sub(math.max(1, s - 40), s - 1):match("%S*%s*$") .. low:sub(s, e)
            -- ("polish it" speaks of none)
            if not known:find(said, 1, true) and (name ~= "polish" or text:sub(s, s) == "P") then return true end
            s, e = low:find(word, e + 1)
        end
    end
    return false
end

return Languages
