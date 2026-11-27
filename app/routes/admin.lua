local http = require("lib.http")
local config = require("lib.config")
local roles = require("util.roles")

local admin = {}

-- GET /api/admin : la page est dans private/, hors de public/ (que le C sert à tout le
-- monde) ; le C ne l'envoie qu'une fois le rôle vérifié
function admin.page(req)
    roles.require(req, "admin")
    return http.file(config.private_dir .. "/admin.html", {
        ["Content-Type"] = "text/html; charset=utf-8",
        ["Cache-Control"] = "no-store",
    })
end

admin.routes = {
    ["/api/admin"] = { GET = admin.page },
}

return admin
