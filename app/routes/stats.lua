local db = require("lib.db")

local stats = {}

-- Dossier framework/, retrouvé à partir de l'emplacement de lib/db.lua dans package.path
local FRAMEWORK = package.searchpath("lib.db", package.path):match("^(.*)/lib/db%.lua$")

local function count_lines(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local n = 0
    for _ in file:lines() do n = n + 1 end
    file:close()
    return n
end

-- GET /api/stats : chiffres du projet, mesurés à chaque appel
function stats.get(req)
    -- Modules du framework chargés pour servir cette requête (lib.router, lib.db...)
    local modules = 0
    for name in pairs(package.loaded) do
        if name:match("^lib%.") then modules = modules + 1 end
    end

    return {
        lignes_c = count_lines(FRAMEWORK .. "/src/server.c"),
        modules_lua = modules,
        comptes = db.query_one("SELECT count(*) AS n FROM users").n,
        messages = db.query_one("SELECT count(*) AS n FROM messages").n,
    }
end

stats.routes = {
    ["/api/stats"] = { GET = stats.get },
}

return stats
