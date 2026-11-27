local db = require("lib.db")
local check = require("lib.check")
local http = require("lib.http")
local avatars = require("routes.avatars")

local messages = {}

local LIST_LIMIT = 100        -- messages renvoyés par la liste
local MESSAGE_MAX = 2000      -- caractères

-- avatar : image de l'auteur, s'il en a une (et si son compte existe encore)
function messages.list(req)
    local rows = db.query([[
        SELECT messages.id, nom, texte AS message, date, users.avatar FROM messages
        LEFT JOIN users ON users.username = messages.nom
        ORDER BY messages.id DESC LIMIT ?
    ]], LIST_LIMIT)
    for _, m in ipairs(rows) do m.avatar = avatars.url(m.avatar) end
    return rows
end

function messages.get(req)
    local id = check.integer(req.params.id, "id", 1)
    return db.query_one("SELECT id, nom, texte AS message, date FROM messages WHERE id = ?", id)
        or http.fail(404, "message introuvable")
end

function messages.create(req)
    local user = req:require_user()
    local text = check.text(req.form.message, "message", 1, MESSAGE_MAX)
    db.exec("INSERT INTO messages(nom, texte) VALUES (?, ?)", user.username, text)
    return 201, "ok"
end

function messages.delete(req)
    local user = req:require_user()
    local id = check.integer(req.params.id, "id", 1)
    local message = db.query_one("SELECT nom FROM messages WHERE id = ?", id)
    if not message then http.fail(404, "Ce message n'existe pas") end
    if message.nom ~= user.username then http.fail(403, "Ce message n'est pas le tien") end
    db.exec("DELETE FROM messages WHERE id= ?", id)
    return 204
end


messages.routes = {
    ["/api/messages"] = { GET = messages.list, POST = messages.create },
    ["/api/messages/:id"] = { GET = messages.get, DELETE = messages.delete },
}

return messages
