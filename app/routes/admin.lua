local http = require("lib.http")
local config = require("lib.config")
local roles = require("util.roles")

local admin = {}

-- GET /api/admin : la page est dans private/, hors de public/ (que le C sert à tout le
-- monde), et n'est lue qu'après la vérification du rôle
function admin.page(req)
    roles.require(req, "admin")
    -- Envoyé par le C (comme un fichier statique), mais seulement une fois le rôle vérifié
    return http.file(config.private_dir .. "/admin.html", {
        ["Content-Type"] = "text/html; charset=utf-8",
        ["Cache-Control"] = "no-store",   -- pas de copie gardée dans un cache
    })
end

admin.routes = {
    ["/api/admin"] = { GET = admin.page },
}

return admin
