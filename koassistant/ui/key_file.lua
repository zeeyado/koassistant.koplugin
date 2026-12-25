--[[
An API key from a text file. A key is long to type on an e-reader, and a
computer can put it into a text file that goes onto the reader with the books.
The box for a key has the button for it (AskGPT:showApiKeyDialog): the key found
lands in that box, so the reader sees it before they save it. The file stays as
it is. Nothing of it is ever logged.
]]

local Base = require("koassistant.api.base")
local ScopeResolver = require("koassistant.request.scope_resolver")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local KeyFile = {}

-- Far more than a note with the keys of every provider
local MAX_BYTES = 256 * 1024
-- No provider's key is shorter (a file that holds nothing but the key may be)
local MIN_SIGNS = 16
-- A longer text in front of a key is no name for it
local MAX_LABEL = 40

-- The files the picker shows (those without an ending too)
local ENDINGS = { txt = true, text = true, rtf = true, md = true, key = true, env = true,
    lua = true, csv = true, json = true }

-- The groups of a rich text file that hold none of its words
local NO_WORDS = { ["*"] = true, fonttbl = true, colortbl = true, stylesheet = true, info = true }

-- What a rich text file says, without its codes (TextEdit on a Mac saves one)
local function plainOfRichText(text)
    text = text:gsub("^%s*{", ""):gsub("%b{}", function(group)
        if NO_WORDS[group:match("^{\\(%*?%a*)")] then return " " end
    end)
    return (text:gsub("\\\r?\n", "\n"):gsub("\\par%f[%A]", "\n"):gsub("\\'%x%x", " ")
        :gsub("\\%a+%-?%d* ?", " "):gsub("\\", " "))
end

--- The keys in a text, in their order, each once. A key is one run of the signs
--- keys are made of, sixteen or more, that reads like no word (a digit in it, or
--- capitals all over it); never a web address, never the sample file's
--- YOUR_..._API_KEY. A text of one word is the key, whatever it looks like. Pure.
--- @param text string|nil what the file holds
--- @return table { { key = , label = what stands before it on its line, or nil } }
function KeyFile.keysIn(text)
    local keys, seen = {}, {}
    -- (Windows Notepad's "Unicode": every second byte is 0)
    text = tostring(text or ""):gsub("^\255\254", ""):gsub("^\254\255", ""):gsub("%z", "")
        :gsub("^\239\187\191", "")
    if text:find("^%s*{\\rtf") then text = plainOfRichText(text) end
    -- (these stand around a key, never in one)
    text = text:gsub("[\"'`,;<>%(%)%[%]{}]", " ")
    for line in text:gmatch("[^\r\n]+") do
        local label_from = 1
        for at, piece, after in line:gmatch("()(%S+)()") do
            local label, word = line:sub(label_from, at - 1), piece
            -- NAME=key, NAME:key
            local name, rest = piece:match("^([%a_%-%.]+)[=:](.+)$")
            if rest and #rest >= MIN_SIGNS then label, word = label .. name, rest end
            word = word:gsub("[%.:]+$", "")
            if #word >= MIN_SIGNS and (word:find("%d") or word:find("%l%u.*%l%u.*%l%u"))
                    and not word:find("[^%w%._%-%+/=~|]") and not piece:find("://", 1, true)
                    and not Base.isPlaceholderKey(word) then
                label_from = after
                if not seen[word] then
                    seen[word] = true
                    label = label:gsub("^[%s%p]+", ""):gsub("[%s%p]+$", "")
                    -- (a file in an old Windows encoding: its letters are no text here)
                    local named = label ~= "" and #label <= MAX_LABEL and not ScopeResolver.utf8FirstBad(label)
                    keys[#keys + 1] = { key = word, label = named and label or nil }
                end
            end
        end
    end
    if #keys == 0 then
        local only = text:match("^%s*([%w%p]+)%s*$")
        if only and not only:find("://", 1, true) and not Base.isPlaceholderKey(only) then
            keys[1] = { key = only }
        end
    end
    return keys
end

--- Whether the picker shows a file. Pure.
function KeyFile.shows(filename)
    local ending = filename:match("[^/]%.([^./]+)$")
    return ending == nil or ENDINGS[ending:lower()] == true
end

-- The file was picked: its key, or which of its keys, or that it holds none.
local function take(path, opts)
    local UIManager = require("ui/uimanager")
    local file = io.open(path, "rb")
    local text = file and file:read(MAX_BYTES)
    if file then file:close() end
    local keys = KeyFile.keysIn(text)
    if #keys == 1 then return opts.on_key(keys[1].key) end
    if #keys == 0 then
        UIManager:show(require("ui/widget/infomessage"):new{
            text = T(_("No key found in %1.\n\nThe file should hold the key as your provider shows it, saved as plain text."),
                require("ui/bidi").filename(path:match("[^/]+$") or path)),
            dismiss_callback = opts.on_cancel,
        })
        return
    end
    local dialog
    local rows = {}
    for _idx, found in ipairs(keys) do
        local masked = opts.mask(found.key)
        rows[#rows + 1] = {{
            text = found.label and (found.label .. "  " .. masked) or masked,
            align = "left",
            callback = function()
                UIManager:close(dialog)
                opts.on_key(found.key)
            end,
        }}
    end
    rows[#rows + 1] = {{ text = _("Cancel"), callback = function()
        UIManager:close(dialog)
        opts.on_cancel()
    end }}
    dialog = require("ui/widget/buttondialog"):new{
        title = _("Which key?"),
        title_align = "center",
        buttons = rows,
        tap_close_callback = opts.on_cancel,
    }
    UIManager:show(dialog)
end

--- KOReader's file picker for a file with a key. The caller closes the on-screen
--- keyboard first: it stays above every window.
--- @param opts table { on_key = function(key), on_cancel = function (every way out
---   without a key), mask = function(key): a key as a list may show it }
function KeyFile.pick(opts)
    local UIManager = require("ui/uimanager")
    local picked = false
    UIManager:show(require("ui/widget/pathchooser"):new{
        title = _("Long-press the text file with your key"),
        path = G_reader_settings:readSetting("home_dir") or require("device").home_dir
            or require("datastorage"):getDataDir(),
        select_directory = false,
        select_file = true,
        file_filter = KeyFile.shows,
        onConfirm = function(path)
            picked = true
            -- (one tick later: the picker closes itself after this)
            UIManager:nextTick(function() take(path, opts) end)
        end,
        close_callback = function()
            if not picked then opts.on_cancel() end
        end,
    })
end

return KeyFile
