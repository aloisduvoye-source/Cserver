-- Routes du livre d'or : /api/messages
local util = require("lib.util")
local db = require("lib.db")

local messages = {}

-- GET /api/messages : les 100 derniers messages, en JSON
function messages.list(req)
    local conn = db.open()
    local items = {}
    for row in conn:nrows("SELECT nom, texte, date FROM messages ORDER BY id DESC LIMIT 100") do
        items[#items + 1] = string.format('{"nom":%s,"message":%s,"date":%s}',
            util.json_string(row.nom), util.json_string(row.texte), util.json_string(row.date))
    end
    conn:close()
    return util.json(200, "[" .. table.concat(items, ",") .. "]")
end

-- POST /api/messages : enregistre un message (champs nom et message)
function messages.create(req)
    local form = util.parse_form(req.body)

    if not form.nom or form.nom == "" or not form.message or form.message == "" then
        return util.text(400, "nom et message obligatoires")
    end
    if #form.nom > 100 or #form.message > 2000 then
        return util.text(400, "nom ou message trop long")
    end

    local conn = db.open()
    -- Requête préparée : la saisie n'est jamais collée dans le SQL
    local stmt = conn:prepare("INSERT INTO messages(nom, texte) VALUES (?, ?)")
    if not stmt then
        local err = conn:errmsg(); conn:close()
        error("prepare: " .. err)
    end
    stmt:bind_values(form.nom, form.message)
    local rc = stmt:step()
    stmt:finalize(); conn:close()
    if rc ~= db.DONE then
        error("insert: code " .. rc)
    end
    return util.text(201, "ok")
end

return messages
