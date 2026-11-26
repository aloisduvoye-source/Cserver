-- Points d'entrée appelés par le serveur C :
--   init()      : une fois au démarrage, avant d'accepter des connexions
--   handle(req) : à chaque requête /api/, renvoie status, en-têtes, corps
--                 req = { method, path, query, ip, body, headers }
local router = require("lib.router")
local db = require("lib.db")
local messages = require("routes.messages")
local account = require("routes.auth")

function init()
    db.init()
end

-- Table des routes : chemin -> { MÉTHODE = fonction(req) }
local routes = {
    ["/api/messages"] = { GET = messages.list, POST = messages.create },
    ["/api/register"] = { POST = account.register },
    ["/api/login"]    = { POST = account.login },
    ["/api/logout"]   = { POST = account.logout },
    ["/api/me"]       = { GET = account.me },
}

function handle(req)
    return router.handle(routes, req)
end
