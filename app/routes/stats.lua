local db = require("lib.db")

local stats = {}

-- Lignes des fichiers .c et .h de framework/src (à côté de framework/lib, d'où vient lib.router)
local function c_lines()
    local src = package.searchpath("lib.router", package.path):match("^(.*)/lib/[^/]*$") .. "/src"
    local lines = 0
    for _, name in ipairs(assert(cserver.list_dir(src))) do
        if name:match("%.[ch]$") then
            for _ in io.lines(src .. "/" .. name) do lines = lines + 1 end
        end
    end
    return lines
end

-- GET /api/stats : chiffres du projet, mesurés à chaque appel
function stats.get(req)
    -- Modules du framework chargés pour servir cette requête (lib.router, lib.db...)
    local modules = 0
    for name in pairs(package.loaded) do
        if name:match("^lib%.") then modules = modules + 1 end
    end

    return {
        lignes_c = c_lines(),
        modules_lua = modules,
        comptes = db.query_one("SELECT count(*) AS n FROM users").n,
        messages = db.query_one("SELECT count(*) AS n FROM messages").n,
    }
end

stats.routes = {
    ["/api/stats"] = { GET = stats.get },
}

return stats
