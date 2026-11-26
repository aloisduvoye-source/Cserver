-- Points d'entrée appelés par le serveur C :
--   init()      : une fois au démarrage, avant d'accepter des connexions
--   handle(req) : à chaque requête /api/, renvoie status, en-têtes, corps
--                 req = { method, path, query, ip, body, headers }
-- Chaque module de routes/ déclare ses routes dans sa table .routes
local router = require("lib.router")
local db = require("lib.db")

local routes = router.merge(
    require("routes.messages").routes,
    require("routes.auth").routes,
    require("routes.stats").routes,
    require("routes.admin").routes
)

function init()
    db.init()
    require("routes.admin").sync_roles()
    db.close()
end

function handle(req)
    return router.handle(routes, req)
end
