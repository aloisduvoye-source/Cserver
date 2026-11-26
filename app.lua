local sqlite3 = require("lsqlite3")

-- Décode une valeur de formulaire : "+" -> espace, "%XX" -> caractère
local function url_decode(s)
    s = s:gsub("%+", " ")
    s = s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
    return s
end

-- Échappe une chaîne pour l'insérer dans du JSON
local function json_string(s)
    s = s:gsub('[%c"\\]', function(c)
        if c == '"' then return '\\"' end
        if c == '\\' then return '\\\\' end
        if c == '\n' then return '\\n' end
        return string.format("\\u%04x", c:byte())
    end)
    return '"' .. s .. '"'
end

local function open_db()
    local db = sqlite3.open("data.db")
    -- En premier : attend jusqu'à 2 s si un autre processus utilise la base
    db:busy_timeout(2000)
    db:exec([[
        CREATE TABLE IF NOT EXISTS messages (
            id    INTEGER PRIMARY KEY AUTOINCREMENT,
            nom   TEXT NOT NULL,
            texte TEXT NOT NULL,
            date  TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
        )
    ]])
    return db
end

function handle(req)
    local method, path, body = req.method, req.path, req.body

    if path == "/api/messages" and method == "POST" then
        local form = {}
        for k, v in body:gmatch("([^&=]+)=([^&]*)") do
            form[url_decode(k)] = url_decode(v)
        end

        if not form.nom or form.nom == "" or not form.message or form.message == "" then
            return 400, { ["Content-Type"] = "text/plain" }, "nom et message obligatoires"
        end
        if #form.nom > 100 or #form.message > 2000 then
            return 400, { ["Content-Type"] = "text/plain" }, "nom ou message trop long"
        end

        local db = open_db()
        -- Requête préparée : la saisie n'est jamais collée dans le SQL
        local stmt = db:prepare("INSERT INTO messages(nom, texte) VALUES (?, ?)")
        if not stmt then
            local err = db:errmsg(); db:close()
            error("prepare: " .. err)
        end
        stmt:bind_values(form.nom, form.message)
        local rc = stmt:step()
        stmt:finalize(); db:close()
        if rc ~= sqlite3.DONE then
            error("insert: code " .. rc)
        end
        return 201, { ["Content-Type"] = "text/plain" }, "ok"
    end

    if path == "/api/messages" and method == "GET" then
        local db = open_db()
        local items = {}
        for row in db:nrows("SELECT nom, texte, date FROM messages ORDER BY id DESC LIMIT 100") do
            items[#items + 1] = string.format('{"nom":%s,"message":%s,"date":%s}',
                json_string(row.nom), json_string(row.texte), json_string(row.date))
        end
        db:close()
        return 200, { ["Content-Type"] = "application/json" }, "[" .. table.concat(items, ",") .. "]"
    end

    if path == "/api/messages" then
        return 405, { ["Content-Type"] = "text/plain" }, "methode non autorisee"
    end

    return 404, { ["Content-Type"] = "text/plain" }, "inconnu"
end
