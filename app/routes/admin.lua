local http = require("lib.http")
local config = require("lib.config")
local roles = require("util.roles")

local admin = {}

-- GET /api/admin : la page est dans private/, hors de public/ (que le C sert à tout le
-- monde), et n'est lue qu'après la vérification du rôle
function admin.page(req)
    roles.require(req, "admin")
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
