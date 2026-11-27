-- Appelés par le C : init() au démarrage, handle(req) pour chaque requête /api/
local router = require("lib.router")
local db = require("lib.db")

local routes = router.merge(
    require("routes.hello").routes
)

function init()
    db.init()
end

function handle(req)
    return router.handle(routes, req)
end
