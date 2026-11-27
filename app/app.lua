-- Appelés par le C : init() au démarrage, handle(req) pour chaque requête /api/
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
    require("util.roles").sync()
    db.close()
end

function handle(req)
    return router.handle(routes, req)
end
