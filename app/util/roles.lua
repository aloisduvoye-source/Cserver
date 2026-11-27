-- Rôles des comptes (colonne users.role, ajoutée par db/migrations/001.sql), propres à cette
-- application. Donner le rôle admin à un compte existant, directement dans la base :
--   sqlite3 app/db/data.db "UPDATE users SET role = 'admin' WHERE username = 'alois';"
local db = require("lib.db")
local http = require("lib.http")

local roles = {}

-- Rôle du compte user_id, ou nil s'il n'existe pas
function roles.of(user_id)
    local row = db.query_one("SELECT role FROM users WHERE id = ?", user_id)
    return row and row.role
end

-- Utilisateur connecté s'il a le rôle demandé ; sinon interrompt la route (401 si non
-- connecté, 403 si le rôle ne correspond pas). Vérifié côté serveur.
function roles.require(req, role)
    local user = req:require_user()
    if roles.of(user.id) ~= role then
        http.fail(403, "réservé au rôle " .. role)
    end
    return user
end

return roles
