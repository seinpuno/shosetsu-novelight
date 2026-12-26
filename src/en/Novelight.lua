-- {"id":420951,"ver":"1.0.0","libVer":"1.0.0","author":"Kirs Luwins","dep":["dkjson>=1.0.1"]}

local json = Require("dkjson")

local baseURL = "https://novelight.net"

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
                function(e) return e:html() end), "\n")
            local bookId = scripts:match('const BOOK_ID = "(%d+)"')
            local csrf = scripts:match('window%.CSRF_TOKEN = "(%w+)"')

            local pages = map(doc:select("select#select-pagination-chapter > option"),
                function(o) return o:attr("value") end)

            local chapters = {}
            local order = 0
            for i = #pages, 1, -1 do
                local ajax = baseURL .. "/book/ajax/chapter-pagination?csrfmiddlewaretoken=" .. csrf
                    .. "&book_id=" .. bookId .. "&page=" .. pages[i]
                local res = Request(GET(ajax, ajaxHeaders(url)))
                local data = json.decode(res:body():string())
                local links = Jsoup.parse(data.html):select("a[href^='/book/chapter/']")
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
        local res = Request(GET(ajax, ajaxHeaders(url)))
        local data = json.decode(res:body():string())
        local content = Jsoup.parse(data.content):selectFirst(".chapter-text")
        content:select("div.advertisment"):remove()
        return pageOfElem(content, true)
    end,
}
