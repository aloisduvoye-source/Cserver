local http = require("lib.http")
local roles = require("util.roles")

local admin = {}

-- GET /admin : la page est dans pages/, hors de public/ (que le C sert à tout le monde) ;
-- le C ne l'envoie qu'une fois le rôle vérifié
function admin.page(req)
    roles.require(req, "admin")
    return http.page("admin.html", { ["Cache-Control"] = "no-store" })
end

admin.routes = {
    ["/admin"] = { GET = admin.page },
}

return admin
