local db = require("lib.db")
local check = require("lib.check")
local http = require("lib.http")

local messages = {}

function messages.list(req)
    return db.query("SELECT id, nom, texte AS message, date FROM messages ORDER BY id DESC LIMIT 100")
end

function messages.get(req)
    local id = check.integer(req.params.id, "id", 1)
    return db.query_one("SELECT id, nom, texte AS message, date FROM messages WHERE id = ?", id)
        or http.fail(404, "message introuvable")
end

function messages.create(req)
    local user = req:require_user()
    local text = check.text(req.form.message, "message", 1, 2000)
    db.exec("INSERT INTO messages(nom, texte) VALUES (?, ?)", user.username, text)
    return 201, "ok"
end

messages.routes = {
    ["/api/messages"] = { GET = messages.list, POST = messages.create },
    ["/api/messages/:id"] = { GET = messages.get },
}

return messages
