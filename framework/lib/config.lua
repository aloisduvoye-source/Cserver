-- Réglages de l'application : config.lua du dossier de l'application, complété par les
-- valeurs par défaut ci-dessous. Les clés du serveur (port, timeout...) sont lues par le C.
--   local config = require("lib.config")
--   config.db_path
local defaults = {
    db_path = "db/data.db",
    schema_path = "db/schema.sql",
    private_dir = "private",              -- pages protégées : jamais servies par le C, seulement par une route
    migrations_dir = "db/migrations",     -- 001.sql, 002.sql... appliqués dans l'ordre au démarrage
    db_busy_timeout = 2000,               -- ms d'attente si un autre processus utilise la base
    session_duration = 7 * 24 * 3600,     -- secondes
    login_max_failures = 10,              -- échecs de connexion autorisés par IP...
    login_failure_window = 15 * 60,       -- ...sur cette durée en secondes
    register_max_per_ip = 5,              -- comptes créés par IP...
    register_window = 3600,               -- ...sur cette durée en secondes
    -- Avec Secure, le navigateur n'envoie le cookie qu'en HTTPS (et sur http://localhost) :
    -- false seulement pour tester en HTTP depuis une autre machine
    cookie_secure = true,
    -- Comptes et sessions (lib/auth.lua) : crée leurs tables au démarrage
    auth = false,
    -- Comptes qui reçoivent le rôle admin au démarrage (et à leur inscription) ; les autres
    -- comptes admin redeviennent user. Exemple : { "alois" }
    admin_users = {},
}

local server_keys = {
    port = true, bind_address = true, max_clients = true, max_request = true,
    timeout = true, backlog = true, webmedia = true,
    keepalive_timeout = true, keepalive_max = true, lua_timeout = true,
}

local config = {}
for k, v in pairs(defaults) do config[k] = v end

local file = io.open("config.lua", "r")
if file then
    file:close()
    local values = dofile("config.lua")
    if type(values) ~= "table" then
        error("config.lua doit renvoyer une table : return { ... }", 0)
    end
    for k, v in pairs(values) do
        if defaults[k] ~= nil then
            if type(v) ~= type(defaults[k]) then
                error(("config.lua : %s doit être de type %s"):format(k, type(defaults[k])), 0)
            end
            config[k] = v
        elseif not server_keys[k] then
            error(("config.lua : clé inconnue « %s » (faute de frappe ?)"):format(tostring(k)), 0)
        end
    end
end

return config
