local db = require("lib.db")
local http = require("lib.http")
local config = require("lib.config")

local admin = {}

-- Rôle admin pour les comptes listés dans admin_users (config.lua) ; les autres comptes
-- admin redeviennent user. Appelée au démarrage et après chaque inscription.
-- Les « ? » sont générés selon le nombre de noms : les noms eux-mêmes restent des
-- paramètres liés, jamais collés dans le SQL.
function admin.sync_roles()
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

function admin.role(user_id)
    local row = db.query_one("SELECT role FROM users WHERE id = ?", user_id)
    return row and row.role
end

-- Vérifié côté serveur : la page n'est jamais envoyée à un autre compte
local function require_admin(req)
    local user = req:require_user()
    if admin.role(user.id) ~= "admin" then
        http.fail(403, "réservé à l'administrateur")
    end
    return user
end

-- GET /api/admin : la page est dans private/, hors de public/ (que le C sert à tout le
-- monde), et n'est lue qu'après la vérification du rôle
function admin.page(req)
    require_admin(req)
    local file = assert(io.open(config.private_dir .. "/admin.html", "r"))
    local html = file:read("a")
    file:close()
    return http.response(200, html, {
        ["Content-Type"] = "text/html; charset=utf-8",
        ["Cache-Control"] = "no-store",   -- pas de copie gardée dans un cache
    })
end

admin.routes = {
    ["/api/admin"] = { GET = admin.page },
}

return admin
