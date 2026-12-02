-- Configuration commune de l'application. Une clé absente prend sa valeur par défaut
-- (celles indiquées ici).
-- Prise en compte : les clés « Serveur » et schema_path au redémarrage du serveur, les
-- autres dès la requête suivante (une erreur dans ces dernières fait répondre 500 aux routes
-- /api/ tant qu'elle n'est pas corrigée).
return {
    -- Serveur (lu par framework/src/config.c)
    port = 8080,                    -- celui vers lequel pointe le reverse proxy
    bind_address = "127.0.0.1",     -- "0.0.0.0" pour accepter les autres machines (sans proxy)
    max_clients = 100,              -- connexions traitées en même temps, au-delà : 503
    max_request = 65536,            -- taille max d'une requête (en-têtes + corps), en octets
    timeout = 5,                    -- secondes sans activité avant de couper un client
    backlog = 10,                   -- connexions en attente d'être acceptées
    webmedia = "public",            -- dossier des fichiers statiques, servis à tout le monde
    keepalive_timeout = 2,          -- secondes d'attente de la requête suivante sur une connexion
    keepalive_max = 100,            -- requêtes servies au plus sur une même connexion
    lua_timeout = 10,               -- secondes d'exécution au plus pour une route Lua (sinon 500)
    preload = false,                -- true en production : Lua chargé une fois, avant les fork()
                                    -- (plus rapide, mais redémarrer pour prendre en compte le code)
    max_upload = 10 * 1024 * 1024,  -- octets d'un envoi de fichier, au-delà : 413 ; seulement vers
                                    -- une route qui déclare upload = { ... } (lib/router.lua)
    upload_min_rate = 16 * 1024,    -- octets/s : un envoi a timeout + taille / upload_min_rate s
    upload_dir = "uploads",         -- fichiers envoyés (lib/upload.lua)

    -- Pages HTML envoyées par une route (http.page), jamais directement par le C : l'adresse
    -- est celle de la route (/livre), et la route peut vérifier avant (ex. app/routes/admin.lua)
    pages_dir = "pages",

    -- Base de données (lu par framework/lib/db.lua)
    db_path = "db/data.db",
    schema_path = "db/schema.sql",
    db_busy_timeout = 2000,         -- ms d'attente si un autre processus utilise la base

    -- Authentification (lu par framework/lib/auth.lua)
    session_duration = 7 * 24 * 3600,
    login_max_failures = 10,
    login_failure_window = 15 * 60,
    register_max_per_ip = 5,        -- comptes créés par IP...
    register_window = 3600,         -- ...sur cette durée en secondes
    cookie_secure = true,
    auth = false,                   -- true pour les comptes et sessions (framework/lib/auth.lua)
}
