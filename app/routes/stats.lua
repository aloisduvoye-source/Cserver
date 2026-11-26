local db = require("lib.db")

local stats = {}

-- GET /api/stats : chiffres du projet, mesurés à chaque appel
function stats.get(req)
    -- Modules du framework chargés pour servir cette requête (lib.router, lib.db...)
    local modules = 0
    for name in pairs(package.loaded) do
        if name:match("^lib%.") then modules = modules + 1 end
    end

    return {
        -- Comptées par le serveur C au démarrage (fichiers .c et .h de framework/src/)
        lignes_c = cserver.source_lines,
        modules_lua = modules,
        comptes = db.query_one("SELECT count(*) AS n FROM users").n,
        messages = db.query_one("SELECT count(*) AS n FROM messages").n,
    }
end

stats.routes = {
    ["/api/stats"] = { GET = stats.get },
}

return stats
