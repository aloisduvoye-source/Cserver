-- Réglages de l'application : config.lua (et config.local.lua) du dossier de l'application,
-- complétés par les valeurs par défaut ci-dessous. Les clés du serveur (port, timeout...) sont lues par le C.
--   local config = require("lib.config")
--   config.db_path
local defaults = {
    db_path = "db/data.db",
    schema_path = "db/schema.sql",
    db_busy_timeout = 2000,               -- ms d'attente si un autre processus utilise la base
    session_duration = 7 * 24 * 3600,     -- secondes
    login_max_failures = 10,              -- échecs de connexion autorisés par IP...
    login_failure_window = 15 * 60,       -- ...sur cette durée en secondes
    -- Avec Secure, le navigateur n'envoie le cookie qu'en HTTPS (et sur http://localhost) :
    -- false seulement pour tester en HTTP depuis une autre machine
    cookie_secure = true,
}

local server_keys = {
    port = true, bind_address = true, max_clients = true, max_request = true,
    timeout = true, backlog = true, webmedia = true,
}

local config = {}
for k, v in pairs(defaults) do config[k] = v end

-- config.lua (suivi par git), puis config.local.lua (propre à la machine, ignoré par git)
-- dont les clés remplacent celles de config.lua
for _, path in ipairs({ "config.lua", "config.local.lua" }) do
    local file = io.open(path, "r")
    if file then
        file:close()
        local values = dofile(path)
        if type(values) ~= "table" then
            error(path .. " doit renvoyer une table : return { ... }", 0)
        end
        for k, v in pairs(values) do
            if defaults[k] ~= nil then
                if type(v) ~= type(defaults[k]) then
                    error(("%s : %s doit être de type %s"):format(path, k, type(defaults[k])), 0)
                end
                config[k] = v
            elseif not server_keys[k] then
                error(("%s : clé inconnue « %s » (faute de frappe ?)"):format(path, tostring(k)), 0)
            end
        end
    end
end

return config
