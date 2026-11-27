-- Réglages imposés pendant make test : ils remplacent ceux de app/config.lua dans la copie
-- de test, pour que les tests vérifient toujours le même comportement avec des valeurs
-- connues, quelle que soit ta configuration. Le port est réglé à part (TEST_PORT, 18080).
return {
    -- Serveur
    max_clients = 100,
    max_request = 65536,
    timeout = 5,
    keepalive_timeout = 2,
    keepalive_max = 100,
    lua_timeout = 2,
    max_upload = 10 * 1024 * 1024,
    upload_min_rate = 1024 * 1024,  -- élevé : l'envoi interrompu est coupé après timeout seulement
    upload_dir = "uploads",

    -- Authentification
    session_duration = 7 * 24 * 3600,
    login_max_failures = 10,
    login_failure_window = 15 * 60,
    register_max_per_ip = 5,
    register_window = 3600,
    cookie_secure = true,
    auth = true,
}
