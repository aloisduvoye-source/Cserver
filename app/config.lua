-- Configuration de l'application, lue au démarrage du serveur : redémarrer après une
-- modification. Une clé absente prend sa valeur par défaut (celles indiquées ici).
return {
    -- Serveur (lu par framework/src/server.c)
    port = 8080,                    -- penser au Caddyfile s'il est utilisé
    bind_address = "127.0.0.1",     -- "0.0.0.0" pour accepter les autres machines (sans Caddy)
    max_clients = 100,              -- connexions traitées en même temps, au-delà : 503
    max_request = 65536,            -- taille max d'une requête (en-têtes + corps), en octets
    timeout = 5,                    -- secondes sans activité avant de couper un client
    backlog = 10,                   -- connexions en attente d'être acceptées
    webmedia = "www",               -- dossier des fichiers statiques

    -- Base de données (lu par framework/lib/db.lua)
    db_path = "db/data.db",
    schema_path = "db/schema.sql",
    db_busy_timeout = 2000,         -- ms d'attente si un autre processus utilise la base

    -- Authentification (lu par framework/lib/auth.lua)
    session_duration = 7 * 24 * 3600,
    login_max_failures = 10,
    login_failure_window = 15 * 60,
    cookie_secure = true,
}
