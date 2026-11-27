-- Rôles des comptes (colonne users.role, ajoutée par db/migrations/001.sql).
-- Propre à cette application : le framework ne connaît pas les rôles.
--   local roles = require("util.roles")
--   local user = roles.require(req, "admin")    -- 401 / 403 sinon
local db = require("lib.db")
local http = require("lib.http")
local config = require("lib.config")

local roles = {}

-- Rôle admin pour les comptes listés dans admin_users (config.lua) ; les autres comptes
-- admin redeviennent user. Appelée au démarrage et après chaque inscription.
-- Les « ? » sont générés selon le nombre de noms : les noms eux-mêmes restent des
-- paramètres liés, jamais collés dans le SQL.
function roles.sync()
    local names = config.admin_users
    if #names == 0 then
        db.exec("UPDATE users SET role = 'user' WHERE role = 'admin'")
        return
    end
    local marks = ("?, "):rep(#names):sub(1, -3)
    db.exec("UPDATE users SET role = 'admin' WHERE username IN (" .. marks .. ")", table.unpack(names))
    db.exec("UPDATE users SET role = 'user' WHERE role = 'admin' AND username NOT IN (" .. marks .. ")",
            table.unpack(names))
end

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
