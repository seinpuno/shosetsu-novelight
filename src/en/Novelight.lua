-- {"id":420951,"ver":"1.2.2","libVer":"1.0.0","author":"Kirs Luwins","dep":["dkjson>=1.0.1"]}

local json = Require("dkjson")

local baseURL = "https://novelight.net"
local BLANK_LINES = 2

local function trim(s)
    if not s then return "" end
    return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function urlEncode(str)
    if not str then return "" end
    str = tostring(str):gsub("\n", "\r\n")
    str = str:gsub("([^%w %-%_%.%~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end)
    return (str:gsub(" ", "+"))
end

local function toList(tbl)
    if type(AsList) == "function" then return AsList(tbl) end
    return tbl
end

local function shrinkURL(url)
    if not url then return "" end
    return (tostring(url):gsub("^https?://[^/]+", ""))
end

local function expandURL(url)
    if not url or url == "" then return "" end
    url = tostring(url)
    if url:sub(1, 4) == "http" then return url end
    if url:sub(1, 2) == "//" then return "https:" .. url end
    if url:sub(1, 1) ~= "/" then url = "/" .. url end
    return baseURL .. url
end

local function isValidCover(url)
    if not url or url == "" then return false end
    local lower = tostring(url):lower()
    if lower:find("data:image", 1, true) == 1 then return false end
    if lower:find("favicon") or lower:find("placeholder") then return false end
    return true
end

local function pickCover(container)
    if not container then return "" end
    local imgs = container:select("img")
    for i = 0, imgs:size() - 1 do
        local img = imgs:get(i)
        local srcset = img:attr("srcset")
        local candidates = {
            img:attr("data-src"),
            img:attr("data-lazy-src"),
            (srcset and srcset ~= "") and srcset:match("([^,%s]+)") or "",
            img:attr("src")
        }
        for _, c in ipairs(candidates) do
            local url = expandURL(trim(c))
            if isValidCover(url) then return url end
        end
    end
    return ""
end

local function ajaxHeaders(referer)
    return HeadersBuilder()
        :add("Accept", "*/*")
        :add("Referer", referer)
        :add("x-requested-with", "XMLHttpRequest")
        :build()
end

local function fetchFragment(ajax, referer, keys)
    local body = Request(GET(ajax, ajaxHeaders(referer))):body():string()
    local html = body
    local ok, data = pcall(json.decode, body)
    if ok and type(data) == "table" then
        html = nil
        for _, k in ipairs(keys) do
            if type(data[k]) == "string" then html = data[k]; break end
        end
        if not html then
            for _, v in pairs(data) do
                if type(v) == "string" and v:find("<", 1, true) then html = v; break end
            end
        end
    end
    if not html or not html:find("<", 1, true) then
        error("Novelight: unexpected ajax response from " .. ajax:sub(1, 80) .. " :: " .. body:sub(1, 300))
    end
    return Document(html)
end

local function parseListing(doc)
    local novels = {}
    local seen = {}
    if not doc then return toList(novels) end

    local nodes = doc:select(".manga-grid-list a.item")
    for i = 0, nodes:size() - 1 do
        local a = nodes:get(i)
        local href = trim(a:attr("href"))
        local key = shrinkURL(href):gsub("/+$", "")
        if key ~= "" and key:find("/book/", 1, true) and not seen[key] then
            local titleEl = a:selectFirst(".title")
            local title = trim(titleEl and titleEl:text() or a:attr("title"))
            if title ~= "" then
                seen[key] = true
                table.insert(novels, Novel {
                    title = title,
                    link = key,
                    imageURL = pickCover(a)
                })
            end
        end
    end
    return toList(novels)
end

local FILTER_ORDER = 2
local ORDER_NAMES = { "Default", "Chapters", "Updated", "Rating" }
local ORDER_VALS = { "", "-count_chapters", "-time_update", "-rating" }

local function catalogURL(page, query, orderIdx)
    local params = {}
    if query and query ~= "" then
        table.insert(params, "search=" .. urlEncode(query))
    end
    local order = ORDER_VALS[(orderIdx or 0) + 1]
    if order and order ~= "" then
        table.insert(params, "ordering=" .. order)
    end
    table.insert(params, "page=" .. (page or 1))
    return baseURL .. "/catalog/?" .. table.concat(params, "&")
end

local function getCatalog(data)
    local page = (data and data[PAGE]) or 1
    local orderIdx = (data and data[FILTER_ORDER]) or 0
    return parseListing(GETDocument(catalogURL(page, nil, orderIdx)))
end

local function getUpdated(data)
    local page = (data and data[PAGE]) or 1
    return parseListing(GETDocument(catalogURL(page, nil, 2)))
end

local function getTopRated(data)
    local page = (data and data[PAGE]) or 1
    return parseListing(GETDocument(catalogURL(page, nil, 3)))
end

local function search(data)
    local page = (data and data[PAGE]) or 1
    local query = trim((data and data[QUERY]) or "")
    local orderIdx = (data and data[FILTER_ORDER]) or 0
    return parseListing(GETDocument(catalogURL(page, query, orderIdx)))
end

local function parseNovel(novelURL, loadChapters)
    local url = expandURL(novelURL)
    local doc = GETDocument(url)

    local h1 = doc:selectFirst("header.header-manga h1, h1")
    local info = NovelInfo()
    info:setTitle(trim(h1 and h1:text() or "Unknown Title"))

    local cover = pickCover(doc:selectFirst("div.second-information div.poster"))
    if cover == "" then cover = pickCover(doc) end
    if cover ~= "" then info:setImageURL(cover) end

    local synopsis = doc:selectFirst("div#information section.text-info")
    if synopsis then info:setDescription(trim(synopsis:text())) end

    info:setGenres(toList(map(doc:select("div#information section.tags a[href^='/catalog/?tags=']"),
        function(a) return trim(a:text()) end)))
    info:setAuthors(toList(map(doc:select(".mini-info a[href^='/character/'] div.info"),
        function(a) return trim(a:text()) end)))

    if loadChapters then
        local scripts = table.concat(map(doc:select("body > script"),
            function(e) return tostring(e:data() ~= "" and e:data() or e:html()) end), "\n")
        local bookId = scripts:match('BOOK_ID%s*=%s*["\']?(%d+)')
        local csrf = scripts:match('CSRF_TOKEN%s*=%s*["\']([%w%-_]+)["\']')
        if not bookId or not csrf then error("Could not read BOOK_ID/CSRF token") end

        local pages = map(doc:select("select#select-pagination-chapter > option"),
            function(o) return o:attr("value") end)

        local chapters = {}
        local seen = {}

        -- Iterate through chapter pagination in reverse order (oldest → newest)
        for i = #pages, 1, -1 do
            local ajax = baseURL .. "/book/ajax/chapter-pagination?csrfmiddlewaretoken=" .. csrf
                .. "&book_id=" .. bookId .. "&page=" .. pages[i]

            -- ROBUSTNESS: wrap each page fetch in pcall so a single failing
            -- page (e.g. one containing locked/paid chapters) doesn't abort
            -- the entire chapter list. Free chapters on other pages are still
            -- collected.
            local ok, frag = pcall(fetchFragment, ajax, url, { "html", "content", "data" })
            if ok and frag then
                local links = frag:select("a[href^='/book/chapter/']")
                for j = links:size() - 1, 0, -1 do
                    local a = links:get(j)
                    local key = shrinkURL(a:attr("href"))
                    -- Only add free chapters: paid chapters carry a .cost
                    -- badge inside .chapter-info and cannot be unlocked client-side.
                    if key ~= "" and not seen[key] and not a:selectFirst(".chapter-info .cost") then
                        seen[key] = true
                        local t = a:selectFirst(".title")
                        local chTitle = trim(t and t:text() or a:text())
                        table.insert(chapters, NovelChapter {
                            order = #chapters + 1,
                            title = chTitle ~= "" and chTitle or ("Chapter " .. (#chapters + 1)),
                            link = key
                        })
                    end
                end
            end
        end

        info:setChapters(toList(chapters))
    end

    return info
end

local function getPassage(chapterURL)
    local url = expandURL(chapterURL)
    local ajax = url:gsub("/chapter", "/ajax/read-chapter", 1)
    local frag = fetchFragment(ajax, url, { "content", "html", "data" })
    local content = frag:selectFirst(".chapter-text") or frag:selectFirst("body")
    if not content then return "Chapter content not found." end

    content:select("script, style, noscript, iframe, svg, button, form, input, div.advertisment, .ads"):remove()

    local paras = {}
    local ps = content:select("p")
    if ps:size() > 0 then
        for i = 0, ps:size() - 1 do
            local text = trim(ps:get(i):text())
            if text ~= "" then paras[#paras + 1] = text end
        end
    else
        local h = content:html():gsub("%s*<br%s*/?>%s*", "\n")
        for line in h:gmatch("[^\n]+") do
            local text = trim(Document(line):text())
            if text ~= "" then paras[#paras + 1] = text end
        end
    end

    return table.concat(paras, string.rep("\n", BLANK_LINES + 1))
end

return {
    id = 420951,
    name = "Novelight",
    baseURL = baseURL,
    imageURL = baseURL .. "/static/img/logo.png",
    hasSearch = true,
    isSearchIncrementing = true,
    chapterType = ChapterType.STRING,
    startIndex = 1,

    listings = {
        Listing("Catalog", true, getCatalog),
        Listing("Recently Updated", true, getUpdated),
        Listing("Top Rated", true, getTopRated)
    },

    searchFilters = {
        DropdownFilter(FILTER_ORDER, "Order by", ORDER_NAMES)
    },

    search = search,
    parseNovel = parseNovel,
    getPassage = getPassage,
    shrinkURL = shrinkURL,
    expandURL = expandURL
}
