-- Documentation du framework : textes de framework/DOC.md, code lu en direct dans
-- framework/lib/*.lua. Une section « ## module » de DOC.md par fichier (« ## db (optionnel) » :
-- étiquette affichée), un « ### nom » par fonction : db.query, Request:user (méthode), ou finish
-- (fonction interne du module). Un « ## » qui n'est pas un fichier de lib/ est un guide (texte).
local doc = {}

-- Variable de l'objet dans les exemples -> classe qui porte ses méthodes
local CLASSES = { req = "Request", Request = "Request", file = "File", File = "File" }
local RECEIVERS = { Request = "req", File = "file" }

local function read(path)
    local f = assert(io.open(path, "r"))
    local content = f:read("a")
    f:close()
    return content
end

-- framework/ : dossier qui contient lib/, retrouvé comme le fait require
local function framework_dir()
    local router = assert(package.searchpath("lib.router", package.path))
    return router:match("^(.*)/lib/[^/]+$")
end

local function escape(s)
    return (s:gsub("[&<>\"]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }))
end

local function lines_of(text)
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
    return lines
end

-- Fonctions définies en colonne 0, avec les commentaires collés au-dessus. Une fonction se
-- termine au premier « end » en colonne 0 (ou sur sa propre ligne : function x() ... end).
local function extract(module, source)
    local lines, functions = lines_of(source), {}
    local i = 1
    while i <= #lines do
        local line = lines[i]
        local owner, sep, name, params = line:match("^function ([%a_][%w_]*)([%.:])([%a_][%w_]*)%((.-)%)")
        local fn
        if owner == module then
            fn = { key = module .. "." .. name, kind = "publique", short = name,
                   title = module .. "." .. name .. "(" .. params .. ")" }
        elseif owner then
            local receiver = RECEIVERS[owner] or owner
            fn = { key = owner .. sep .. name, kind = "méthode", owner = owner, short = receiver .. sep .. name,
                   title = receiver .. sep .. name .. "(" .. params .. ")" }
        else
            name, params = line:match("^local function ([%a_][%w_]*)%((.-)%)")
            if not name then name, params = line:match("^([%a_][%w_]*) = function%((.-)%)") end
            if name then
                fn = { key = module .. "/" .. name, kind = "interne", local_name = name, short = name,
                       title = name .. "(" .. params .. ")" }
            end
        end

        if fn then
            local last = i
            if not line:match("%send%s*$") then
                repeat last = last + 1 until last > #lines or lines[last]:match("^end")
            end
            local first = i
            while first > 1 and lines[first - 1]:match("^%-%-") do first = first - 1 end
            fn.line = i
            fn.source = table.concat(lines, "\n", first, math.min(last, #lines))
            functions[#functions + 1] = fn
            i = last + 1
        else
            i = i + 1
        end
    end
    return functions
end

-- Clé de la fonction désignée par a, sep, b (« db » « . » « query », « req » « : » « user »,
-- « finish » « » nil), ou nil. ctx : aliases (variable -> module), locals, owner (classe de
-- self), keys (toutes les fonctions), current (pas de lien vers soi-même).
local function resolve(ctx, a, sep, b)
    local key
    if sep == "." then
        local module = ctx.aliases[a]
        key = module and module .. "." .. b
    elseif sep == ":" then
        local class = (a == "self" and ctx.owner) or CLASSES[a]
        key = class and class .. ":" .. b
    elseif ctx.locals[a] then
        key = ctx.module .. "/" .. a
    end
    if key and ctx.keys[key] and key ~= ctx.current then return key end
end

local KEYWORDS = {}
for word in ("and break do else elseif end false for function goto if in local nil not or repeat "
             .. "return then true until while"):gmatch("%a+") do
    KEYWORDS[word] = true
end

-- Coloration : classe CSS du morceau (k mot-clé, s chaîne, c commentaire, n nombre)
local function span(class, html)
    return '<span class="' .. class .. '">' .. html .. "</span>"
end

local function link(key, html)
    return '<a href="#' .. escape(key) .. '">' .. html .. "</a>"
end

-- Code Lua -> HTML : échappé, coloré (mots-clés, chaînes, commentaires, nombres), et chaque
-- appel d'une fonction du framework devient un lien. Pas de lien dans les chaînes et commentaires.
local function code_html(code, ctx)
    local out, i, n = {}, 1, #code
    while i <= n do
        local c = code:sub(i, i)
        local long = code:match("^%[(=*)%[", i)
        if code:sub(i, i + 1) == "--" then
            local j = code:find("\n", i, true) or n + 1
            out[#out + 1] = span("c", escape(code:sub(i, j - 1)))
            i = j
        elseif long then
            local close = "]" .. long .. "]"
            local _, j = code:find(close, i, true)
            j = j or n
            out[#out + 1] = span("s", escape(code:sub(i, j)))
            i = j + 1
        elseif c == '"' or c == "'" then
            local j = i + 1
            while j <= n and code:sub(j, j) ~= c and code:sub(j, j) ~= "\n" do
                if code:sub(j, j) == "\\" then j = j + 1 end
                j = j + 1
            end
            out[#out + 1] = span("s", escape(code:sub(i, j)))
            i = j + 1
        elseif c:match("%d") and not (i > 1 and code:sub(i - 1, i - 1):match("[%w_]")) then
            local number = code:match("^%d[%w%.]*", i)               -- 12, 0x1F, 3.5
            out[#out + 1] = span("n", number)
            i = i + #number
        elseif c:match("[%a_]") then
            local a = code:match("^[%a_][%w_]*", i)
            local prev = i > 1 and code:sub(i - 1, i - 1) or ""
            local after = i + #a
            local module, fn = code:match('^%(%"lib%.([%w_]+)%"%)%.([%a_][%w_]*)%s*%(', after)
            local sep, b = code:match("^([%.:])([%a_][%w_]*)", after)
            if prev:match("[%.:]") then
                out[#out + 1] = a                                     -- suite de a.b.c
                i = after
            elseif KEYWORDS[a] then
                out[#out + 1] = span("k", a)
                i = after
            elseif a == "require" and module then                    -- require("lib.x").f(
                local text = 'require("lib.' .. module .. '").'
                local key = ctx.keys[module .. "." .. fn] and module .. "." .. fn
                out[#out + 1] = 'require(' .. span("s", escape('"lib.' .. module .. '"')) .. ').'
                                .. (key and link(key, fn) or fn)
                i = after + #text - #"require" + #fn
            elseif sep and code:match("^%s*%(", after + 1 + #b) then  -- a.b( ou a:b(
                local key = resolve(ctx, a, sep, b)
                local text = a .. sep .. b
                out[#out + 1] = key and link(key, text) or text
                i = after + 1 + #b
            elseif not sep and code:match("^%s*%(", after) then      -- f( : fonction locale
                local key = resolve(ctx, a, "", nil)
                out[#out + 1] = key and link(key, a) or a
                i = after
            else
                out[#out + 1] = a
                i = after
            end
        else
            out[#out + 1] = escape(c)
            i = i + 1
        end
    end
    return table.concat(out)
end

-- `code` dans un texte : lien si c'est une fonction (db.query, req:user(), finish) ou un module
local function code_span(text, ctx)
    local a, sep, b = text:match("^([%a_][%w_]*)([%.:])([%a_][%w_]*)")
    local key
    if a then
        key = resolve(ctx, a, sep, b)
    else
        local name = text:match("^([%a_][%w_]*)%(") or text:match("^([%a_][%w_]*)$")
        key = name and resolve(ctx, name, "", nil)
        if not key and name and ctx.aliases[name] == name then key = "module-" .. name end
    end
    local html = "<code>" .. escape(text) .. "</code>"
    return key and link(key, html) or html
end

-- Texte hors code : **gras** et [texte](lien)
local function rich(text)
    text = escape(text)
    text = text:gsub("%*%*(.-)%*%*", "<strong>%1</strong>")
    text = text:gsub("%[(.-)%]%(([^%s%)]+)%)", function(label, url)
        if not (url:match("^#") or url:match("^/") or url:match("^https?://")) then return label end
        return '<a href="' .. url .. '">' .. label .. "</a>"
    end)
    return text
end

local function inline(text, ctx)
    local out, i = {}, 1
    while true do
        local s, e, code = text:find("`([^`]+)`", i)
        if not s then
            out[#out + 1] = rich(text:sub(i))
            return table.concat(out)
        end
        out[#out + 1] = rich(text:sub(i, s - 1))
        out[#out + 1] = code_span(code, ctx)
        i = e + 1
    end
end

-- Markdown simple -> HTML : paragraphes, listes « - » et « 1. », blocs ``` (colorés et avec
-- liens pour ```lua)
local function markdown(lines, ctx)
    local html, para, list, code, lang = {}, {}, nil, nil, nil
    local function flush()
        if #para > 0 then html[#html + 1] = "<p>" .. inline(table.concat(para, " "), ctx) .. "</p>" end
        if list then
            local items = {}
            for _, item in ipairs(list.items) do items[#items + 1] = "<li>" .. inline(item, ctx) .. "</li>" end
            html[#html + 1] = "<" .. list.tag .. ">" .. table.concat(items) .. "</" .. list.tag .. ">"
        end
        para, list = {}, nil
    end
    for _, line in ipairs(lines) do
        if code then
            if line:match("^```") then
                local text = table.concat(code, "\n")
                html[#html + 1] = "<pre><code>" .. (lang == "lua" and code_html(text, ctx) or escape(text)) .. "</code></pre>"
                code = nil
            else
                code[#code + 1] = line
            end
        elseif line:match("^```") then
            flush()
            code, lang = {}, line:match("^```(%w+)")
        elseif line:match("^%s*$") then
            flush()
        elseif line:match("^%- ") or line:match("^%d+%. ") then
            local tag = line:match("^%- ") and "ul" or "ol"
            if #para > 0 or (list and list.tag ~= tag) then flush() end
            list = list or { tag = tag, items = {} }
            list.items[#list.items + 1] = line:gsub("^%- ", ""):gsub("^%d+%. ", "")
        elseif list and line:match("^%s+%S") then
            list.items[#list.items] = list.items[#list.items] .. " " .. line:match("^%s+(.*)$")
        else
            if list then flush() end
            para[#para + 1] = line
        end
    end
    flush()
    return table.concat(html, "\n")
end

-- DOC.md -> { intro = lignes, modules = { { name, lines, sections = { { heading, lines } } } } }
local function parse(text)
    local result, module, section = { intro = {}, modules = {} }, nil, nil
    local target, fenced = result.intro, false
    for _, line in ipairs(lines_of(text)) do
        if line:match("^```") then fenced = not fenced end
        local h2 = not fenced and line:match("^## (.+)$")
        local h3 = not fenced and line:match("^### (.+)$")
        if h2 then
            module = { name = h2, lines = {}, sections = {} }
            result.modules[#result.modules + 1] = module
            target = module.lines
        elseif h3 and module then
            section = { heading = h3, lines = {} }
            module.sections[#module.sections + 1] = section
            target = section.lines
        elseif not (fenced == false and line:match("^# ")) then
            target[#target + 1] = line
        end
    end
    return result
end

local function slug(text)
    return (text:lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", ""))
end

-- Tout pour la page : intro, modules, sections (texte de DOC.md + code), et les fonctions du
-- code qui n'ont pas encore de description
function doc.build()
    local dir = framework_dir()
    local parsed = parse(read(dir .. "/DOC.md"))

    -- Toutes les fonctions d'abord : un lien peut viser un autre module
    local keys, aliases_md = {}, {}
    for _, m in ipairs(parsed.modules) do
        local name, tag = m.name:match("^([%w_]+)%s*%((.-)%)%s*$")
        name = name or m.name
        local file = name:match("^[%w_]+$") and io.open(dir .. "/lib/" .. name .. ".lua", "r")
        if file then
            m.source = file:read("a")
            file:close()
            m.name, m.tag, m.id = name, tag, "module-" .. name
            m.file = "framework/lib/" .. name .. ".lua"
        else
            m.source, m.id = "", "guide-" .. slug(m.name)
        end
        m.functions = m.file and extract(m.name, m.source) or {}
        m.locals, m.by_key = {}, {}
        for _, fn in ipairs(m.functions) do
            keys[fn.key] = true
            m.by_key[fn.key] = fn
            if fn.local_name then m.locals[fn.local_name] = true end
        end
        if m.file then aliases_md[m.name] = m.name end
    end
    -- Sections de texte nommées comme une valeur (upload.IMAGES) : cibles de liens elles aussi
    local function heading_key(m, heading)
        local a, sep, b = heading:match("^([%a_][%w_]*)([%.:])([%a_][%w_]*)")
        if a then return sep == ":" and (CLASSES[a] or a) .. ":" .. b or a .. "." .. b end
        return m.name .. "/" .. (heading:match("^([%a_][%w_]*)") or "")
    end
    for _, m in ipairs(parsed.modules) do
        for _, s in ipairs(m.sections) do
            local key = heading_key(m, s.heading)
            if not m.by_key[key] and key:find("[%.:]") then
                keys[key] = true
                s.id = key
            end
        end
    end

    local modules, missing = {}, {}
    for _, m in ipairs(parsed.modules) do
        local aliases = { [m.name] = m.name }
        for alias, target in m.source:gmatch('local ([%a_][%w_]*) = require%("lib%.([%w_]+)"%)') do
            aliases[alias] = target
        end
        local md_ctx = { module = m.name, aliases = aliases_md, locals = m.locals, keys = keys }

        local sections, documented = {}, {}
        local function add(fn, lines, heading, id)
            local section = { kind = fn and fn.kind or "texte", title = fn and fn.title or heading,
                              short = fn and fn.short or heading,
                              id = fn and fn.key or id or (m.file and m.name or m.id) .. "/" .. slug(heading) }
            if lines then section.description = markdown(lines, md_ctx) end
            if fn then
                section.line = fn.line
                section.code = code_html(fn.source, { module = m.name, aliases = aliases, locals = m.locals,
                                                      keys = keys, owner = fn.owner, current = fn.key })
                documented[fn.key] = true
            end
            sections[#sections + 1] = section
        end

        for _, s in ipairs(m.sections) do
            add(m.by_key[heading_key(m, s.heading)], s.lines, s.heading, s.id)
        end
        for _, fn in ipairs(m.functions) do
            if not documented[fn.key] then
                add(fn, nil)
                missing[#missing + 1] = fn.key
            end
        end

        modules[#modules + 1] = {
            name = m.name, id = m.id, tag = m.tag, file = m.file,
            description = markdown(m.lines, md_ctx), sections = sections,
            -- Module sans fonction (config) : son code entier
            code = m.file and #m.functions == 0 and code_html(m.source, { module = m.name, aliases = aliases,
                                                                           locals = {}, keys = keys }) or nil,
        }
    end

    return { intro = markdown(parsed.intro, { module = "", aliases = aliases_md, locals = {}, keys = keys }),
             modules = modules, non_documentees = missing }
end

return doc
