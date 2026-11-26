-- Routes du livre d'or : /api/messages
local db = require("lib.db")
local check = require("lib.check")

local messages = {}

-- GET /api/messages : les 100 derniers messages
function messages.list(req)
    return db.query("SELECT nom, texte AS message, date FROM messages ORDER BY id DESC LIMIT 100")
end

-- POST /api/messages : enregistre un message, signé du compte connecté
function messages.create(req)
    local user = req:require_user()
    local text = check.text(req.form.message, "message", 1, 2000)
    db.exec("INSERT INTO messages(nom, texte) VALUES (?, ?)", user.username, text)
    return 201, "ok"
end

messages.routes = {
    ["/api/messages"] = { GET = messages.list, POST = messages.create },
}

return messages
