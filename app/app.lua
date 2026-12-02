-- Appelés par le C : init() au démarrage, handle(req) pour chaque requête qui ne vise pas un
-- fichier de public/, accept_upload(req) avant de recevoir un corps plus gros que max_request
-- (envoi de fichier)
local router = require("lib.router")
local db = require("lib.db")

local routes = router.merge(
    require("routes.messages").routes,
    require("routes.auth").routes,
    require("routes.stats").routes,
    require("routes.admin").routes,
    require("routes.avatars").routes,
    require("routes.doc").routes,
    require("routes.pages").routes
)

function init()
    db.init()
end

function handle(req)
    return router.handle(routes, req)
end

function accept_upload(req)
    return router.accept_upload(routes, req)
end
