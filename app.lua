-- Points d'entrée appelés par le serveur C :
--   init()      : une fois au démarrage, avant d'accepter des connexions
--   handle(req) : à chaque requête /api/, renvoie status, en-têtes, corps
--                 req = { method, path, query, ip, body, headers }
local util = require("lib.util")
local db = require("lib.db")
local messages = require("routes.messages")

function init()
    db.init()
end

-- Table des routes : chemin -> { MÉTHODE = fonction(req) }
local routes = {
    ["/api/messages"] = { GET = messages.list, POST = messages.create },
}

function handle(req)
    local route = routes[req.path]
    if not route then
        return util.text(404, "inconnu")
    end

    local action = route[req.method]
    if not action then
        return util.text(405, "methode non autorisee")
    end

    return action(req)
end
