-- {"id":420951,"ver":"1.0.6","libVer":"1.0.0","author":"Kirs Luwins","dep":["dkjson>=1.0.1"]}

local json = Require("dkjson")

local baseURL = "https://novelight.net"

-- Number of blank lines between paragraphs (increase for more spacing)
local BLANK_LINES = 2

local function shrinkURL(url)
    return (url:gsub("^https?://novelight%.net", ""))
end

local function expandURL(url)
    return baseURL .. url
end

local function absolute(src)
    if src:sub(1, 1) == "/" then return baseURL .. src end
    return src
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
    return map(doc:select(".manga-grid-list a.item"), function(a)
        local img = a:selectFirst("img")
        local title = a:selectFirst(".title")
        return Novel {
            title = title and title:text() or a:attr("title"),
            link = shrinkURL(a:attr("href")),
            imageURL = img and absolute(img:attr("src")) or ""
        }
    end)
end

local ORDERINGS = { [1] = "", [2] = "-count_chapters", [3] = "-time_update", [4] = "-rating" }
local ORDER_KEY = 100

local function escapeHtml(s)
    return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

return {
    id = 420951,
    name = "Novelight",
    baseURL = baseURL,
    imageURL = "https://novelight.net/static/img/logo.png",
    hasSearch = true,
    chapterType = ChapterType.HTML,
    startIndex = 1,

    listings = {
        Listing("Catalog", true, function(data)
            local url = baseURL .. "/catalog/?page=" .. data[PAGE]
            local order = ORDERINGS[data[ORDER_KEY] or 1]
            if order and order ~= "" then url = url .. "&ordering=" .. order end
            return parseListing(GETDocument(url))
        end)
    },

    searchFilters = {
        DropdownFilter(ORDER_KEY, "Order by", { "Default", "Chapters", "Updated", "Rating" })
    },

    search = function(data)
        local url = baseURL .. "/catalog/?search=" .. Encode(data[QUERY]) .. "&page=" .. data[PAGE]
        return parseListing(GETDocument(url))
    end,

    shrinkURL = shrinkURL,
    expandURL = expandURL,

    parseNovel = function(novelURL, loadChapters)
        local url = expandURL(novelURL)
        local doc = GETDocument(url)

        local info = NovelInfo()
        info:setTitle(doc:selectFirst("header.header-manga h1"):text())

        local cover = doc:selectFirst("div.second-information div.poster img")
        if cover then info:setImageURL(absolute(cover:attr("src"))) end

        local synopsis = doc:selectFirst("div#information section.text-info")
        if synopsis then info:setDescription(synopsis:text()) end

        info:setGenres(map(doc:select("div#information section.tags a[href^='/catalog/?tags=']"),
            function(a) return a:text() end))
        info:setAuthors(map(doc:select(".mini-info a[href^='/character/'] div.info"),
            function(a) return a:text() end))

        if loadChapters then
            local scripts = table.concat(map(doc:select("body > script"),
                function(e) return tostring(e:data() ~= "" and e:data() or e:html()) end), "\n")
            local bookId = scripts:match('BOOK_ID%s*=%s*["\']?(%d+)')
            local csrf = scripts:match('CSRF_TOKEN%s*=%s*["\']([%w%-_]+)["\']')
            if not bookId or not csrf then error("Could not read BOOK_ID/CSRF token") end

            local pages = map(doc:select("select#select-pagination-chapter > option"),
                function(o) return o:attr("value") end)

            local chapters = {}
            local order = 0
            for i = #pages, 1, -1 do
                local ajax = baseURL .. "/book/ajax/chapter-pagination?csrfmiddlewaretoken=" .. csrf
                    .. "&book_id=" .. bookId .. "&page=" .. pages[i]
                local frag = fetchFragment(ajax, url, { "html", "content", "data" })
                local links = frag:select("a[href^='/book/chapter/']")
                for j = links:size() - 1, 0, -1 do
                    local a = links:get(j)
                    if not a:selectFirst(".chapter-info .cost") then
                        local t = a:selectFirst(".title")
                        order = order + 1
                        chapters[#chapters + 1] = NovelChapter {
                            order = order,
                            title = t and t:text() or ("Chapter " .. order),
                            link = shrinkURL(a:attr("href"))
                        }
                    end
                end
            end
            info:setChapters(AsList(chapters))
        end

        return info
    end,

    getPassage = function(chapterURL)
        local url = expandURL(chapterURL)
        local ajax = url:gsub("/chapter", "/ajax/read-chapter", 1)
        local frag = fetchFragment(ajax, url, { "content", "html", "data" })
        local content = frag:selectFirst(".chapter-text") or frag:selectFirst("body")
        content:select("div.advertisment"):remove()

        local gap = string.rep("<br>", BLANK_LINES)
        local out = {}

        local ps = content:select("p")
        if ps:size() > 0 then
            for i = 0, ps:size() - 1 do
                local text = ps:get(i):text()
                if text:gsub("%s", "") ~= "" then
                    out[#out + 1] = "<p>" .. escapeHtml(text) .. "</p>" .. gap
                end
            end
        else
            local h = content:html():gsub("%s*<br%s*/?>%s*", "\n")
            for line in h:gmatch("[^\n]+") do
                if line:gsub("%s", "") ~= "" then
                    out[#out + 1] = "<p>" .. line .. "</p>" .. gap
                end
            end
        end

        return pageOfElem(Document("<div>" .. table.concat(out) .. "</div>"), true)
    end,
}
