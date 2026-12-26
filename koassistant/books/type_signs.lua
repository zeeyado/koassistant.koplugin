--[[--
What a text's own file says it is: the signs Automatic goes by (B973), beside a DOI
(koassistant/books/doi_resolver.lua, which also keeps what the first page said).

Each of them means one thing with hardly an exception, because something follows from it: the
AI is told so, and a paper or an article loses its spoiler protection. What only makes a thing
likely is no sign: the type of the file, a word in the title, a text's length, the heading
"Abstract" in another language (a Russian novel's blurb is headed "Аннотация").

Everything is read on the device. WHO decides what a text is, and in which order the signs
count: BookSettings.resolveType. Pure.
]]

local TypeSigns = {}

-- arXiv ----------------------------------------------------------------------------------------
-- A paper's number there is the end of its DOI, which arXiv gives to every one of its papers.
-- arXiv prints the number down the side of the first page, and a download is named after it.

local ARXIV_DOI = "10.48550/arXiv."

--- Is a DOI arXiv's own?
function TypeSigns.isArxiv(doi)
    return type(doi) == "string" and doi:lower():sub(1, #ARXIV_DOI) == ARXIV_DOI:lower()
end

--- The DOI of the arXiv paper whose first page this is: "arXiv:2201.11903v6 [cs.CL] 10 Jan 2023",
--- in the numbering before 2007 "arXiv:hep-th/9711200v3 22 Jan 1998". A number without its version
--- and its date is one that this text names of another.
--- @param text string|nil
--- @return string|nil
function TypeSigns.arxivDOI(text)
    if type(text) ~= "string" then return nil end
    for number, after in text:gmatch("arXiv:([%w%-%./]+)v%d+%s+()") do
        if (number:find("^%d%d%d%d%.%d%d%d%d%d?$") or number:find("^%a[%a%-%.]*/%d%d%d%d%d%d%d$"))
                and (text:find("^%[%a[%a%-%.]*%]%s+%d%d?%s+%u%l%l%s+%d%d%d%d", after)
                    or text:find("^%d%d?%s+%u%l%l%s+%d%d%d%d", after)) then
            return ARXIV_DOI .. number
        end
    end
    return nil
end

--- The DOI of the arXiv paper a file is named after ("2201.11903v6.pdf", "[2201.11903] A Title.pdf",
--- "A Title - arXiv 2201.11903.pdf").
--- @param file string|nil
--- @return string|nil
function TypeSigns.arxivDOIOfName(file)
    local name = type(file) == "string" and file:match("([^/]+)$")
    if not name then return nil end
    local yymm, serial, after = name:match("^[%[%(]?(%d%d%d%d)%.(%d%d%d%d%d?)(.?)")
    if not yymm then
        yymm, serial, after = name:lower():match("arxiv[%l%s_%-%.:]*(%d%d%d%d)%.(%d%d%d%d%d?)(.?)")
    end
    if not yymm or after:find("%d") then return nil end
    -- (a year and a month: from April 2007 with four digits after them, from 2015 with five)
    local month, since = tonumber(yymm:sub(3)), tonumber(yymm)
    if month < 1 or month > 12 or since < 704 or #serial ~= (since >= 1501 and 5 or 4) then return nil end
    return ARXIV_DOI .. yymm .. "." .. serial
end

-- A paper's first page -------------------------------------------------------------------------

-- What the archives of papers print on the first page of what they hand out
local ARCHIVES = { "jstor%.org/stable/", "ssrn%.com/abstract=", "researchgate%.net/publication/", "^%s*HAL Id:" }

-- "Abstract" as a heading: alone in its line, set apart letter by letter, or with a full stop, a
-- colon or a dash before the text goes on. Never the word in a sentence.
local function isAbstract(line)
    local rest = line:match("^%s*A[Bb][Ss][Tt][Rr][Aa][Cc][Tt](.*)$")
        or line:match("^%s*[Aa] [Bb] [Ss] [Tt] [Rr] [Aa] [Cc] [Tt](.*)$")
    return rest ~= nil and (rest:find("^%s*[%.:]?%s*$") or rest:find("^%s*[%.:]%s*%S")
        or rest:find("^%s*\226\128[\146-\149]") or rest:find("^%s*%-+%s*%u")) ~= nil
end

--- Is this the first page of a paper?
--- @param lines table its printed lines, as strings
--- @return boolean
function TypeSigns.isPapersPage(lines)
    for _idx, line in ipairs(lines) do
        if isAbstract(line) then return true end
        for _i, printed in ipairs(ARCHIVES) do
            if line:find(printed) then return true end
        end
    end
    return false
end

-- A page saved from the web ----------------------------------------------------------------------

-- How KOReader's plugins name what they save: "[w-id_123] A Title.epub" (Wallabag, and the plugins
-- for other services made after it), "26-12-24_08-15_A Title.epub" (the news downloader). The news
-- downloader's folder is no sign: a reader can set it to the one that holds all their books.
local SAVED_AS = { "^%[%l+%-id_[^%]]+%] ", "^%d%d%-%d%d%-%d%d_%d%d%-%d%d_" }

--- Was a text saved from the web by KOReader or one of its plugins: a Wikipedia page, an article
--- kept for reading later, one of a news feed?
--- @param props table|nil KOReader's properties of the file
--- @param file string|nil
--- @return boolean
function TypeSigns.fromTheWeb(props, file)
    local ids = props and props.identifiers
    if type(ids) == "string" and (ids:find("wikipedia_[%w%-]+_%d+_%d+") or ids:find("urn:wallabag:", 1, true)) then
        return true
    end
    local name = type(file) == "string" and file:match("([^/]+)$")
    for _idx, start in ipairs(name and SAVED_AS or {}) do
        if name:find(start) then return true end
    end
    return false
end

-- A book's number --------------------------------------------------------------------------------

-- The check digit of an ISBN is right, which hardly any other number of its length has
local function isISBN(text)
    local digits = text:gsub("[%s%-]", ""):upper()
    local sum = 0
    if digits:find("^97[89]%d%d%d%d%d%d%d%d%d%d$") then
        for i = 1, 13 do sum = sum + tonumber(digits:sub(i, i)) * (i % 2 == 0 and 3 or 1) end
        return sum % 10 == 0
    elseif digits:find("^%d%d%d%d%d%d%d%d%d[%dX]$") then
        for i = 1, 10 do sum = sum + (tonumber(digits:sub(i, i)) or 10) * (11 - i) end
        return sum % 11 == 0
    end
    return false
end

-- How a line of KOReader's identifiers names a book by another number: "GOODREADS:1234",
-- "amazon_uk:B00...", "http://www.gutenberg.org/132" (a file calibre made itself has a uuid where
-- Amazon has ten letters)
local NUMBERS = { "^[%a%-]*asin:%s*%w%w%w%w%w%w%w%w%w%w$", "^amazon[%a_]*:%s*%w%w%w%w%w%w%w%w%w%w$",
    "^goodreads:", "^google:", "^barnesnoble:", "^kobo:", "^librarything:", "^openlibrary:",
    "gutenberg%.org/.*%d", "standardebooks%.org/ebooks/" }

--- Does the file name a book by its number (an ISBN, a shop's or a library's own), or by its place
--- in a series?
--- @param props table|nil KOReader's properties of the file
--- @return boolean
function TypeSigns.hasBookNumber(props)
    if not props then return false end
    if type(props.series) == "string" and props.series:find("%S") then return true end
    if type(props.identifiers) ~= "string" then return false end
    for line in props.identifiers:lower():gmatch("[^\r\n]+") do
        local id = line:match("^%s*(.-)%s*$"):gsub("^urn:", "")
        if isISBN(id) or id:find("isbn", 1, true) and select(2, id:gsub("%d", "")) >= 9 then return true end
        for _idx, number in ipairs(NUMBERS) do
            if id:find(number) then return true end
        end
    end
    return false
end

return TypeSigns
