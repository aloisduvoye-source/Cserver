-- Authentification : mots de passe, sessions, limitation des essais
local argon2 = require("argon2")
local db = require("lib.db")
local util = require("lib.util")
local config = require("lib.config")

-- Les tables (users, sessions...) ne sont créées que si auth = true dans config.lua :
-- sans ce réglage, la première requête SQL échouerait avec un message obscur
if not config.auth then
    error("lib.auth est utilisé, mais auth = true est absent de config.lua (tables des comptes non créées)", 0)
end

local auth = {}

-- Paramètres Argon2id recommandés par l'OWASP : 19 Mo de mémoire, 2 passes
local ARGON2_OPTIONS = {
    variant = argon2.variants.argon2_id,
    m_cost = 19456,  -- en Ko
    t_cost = 2,
    parallelism = 1,
}

-- n octets aléatoires du noyau, en hexadécimal (2n caractères)
local function random_hex(n)
    local f = assert(io.open("/dev/urandom", "rb"))
    local bytes = f:read(n)
    f:close()
    return (bytes:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

-- Renvoie une chaîne "$argon2id$v=19$m=...,t=...,p=...$sel$hash" à stocker telle quelle
function auth.hash_password(password)
    local hash, err = argon2.hash_encoded(password, random_hex(16), ARGON2_OPTIONS)
    if not hash then error("argon2: " .. err) end
    -- Le module renvoie la chaîne avec l'octet nul de fin du C : on le retire
    return (hash:gsub("%z+$", ""))
end

function auth.verify_password(hash, password)
    local ok, err = argon2.verify(hash, password)
    if ok == nil then error("argon2: " .. err) end
    return ok
end

-- Appelée quand l'utilisateur n'existe pas : un hachage avec les mêmes paramètres coûte
-- autant qu'une vérification, la réponse prend donc le même temps et on ne peut pas
-- deviner quels comptes existent en chronométrant.
function auth.dummy_verify(password)
    auth.hash_password(password)
end

-- Crée une session pour user_id et renvoie l'en-tête Set-Cookie à envoyer
function auth.create_session(user_id)
    local token = random_hex(32)
    local now = os.time()
    db.exec("DELETE FROM sessions WHERE expires <= ?", now)
    db.exec("INSERT INTO sessions(token, user_id, expires) VALUES (?, ?, ?)",
            token, user_id, now + config.session_duration)
    return auth.session_cookie(token, config.session_duration)
end

-- En-tête Set-Cookie. HttpOnly : invisible pour le JavaScript de la page.
-- SameSite=Lax : pas envoyé par les formulaires POST d'un autre site (CSRF).
function auth.session_cookie(token, max_age)
    local cookie = "session=" .. token .. "; Path=/; Max-Age=" .. max_age .. "; HttpOnly; SameSite=Lax"
    if config.cookie_secure then cookie = cookie .. "; Secure" end
    return cookie
end

local function session_token(req)
    local token = util.parse_cookies(req.headers["cookie"]).session
    if token and token:match("^%x+$") and #token == 64 then return token end
    return nil
end

-- Utilisateur connecté ({ id, username }) ou nil
function auth.current_user(req)
    local token = session_token(req)
    if not token then return nil end
    return db.query_one([[
        SELECT users.id, users.username FROM sessions
        JOIN users ON users.id = sessions.user_id
        WHERE sessions.token = ? AND sessions.expires > ?
    ]], token, os.time())
end

-- Supprime la session de la requête et renvoie l'en-tête Set-Cookie qui efface le cookie
function auth.destroy_session(req)
    local token = session_token(req)
    if token then
        db.exec("DELETE FROM sessions WHERE token = ?", token)
    end
    return auth.session_cookie("", 0)
end

function auth.too_many_failures(ip)
    local row = db.query_one("SELECT count(*) AS n FROM login_failures WHERE ip = ? AND time > ?",
                             ip, os.time() - config.login_failure_window)
    return row.n >= config.login_max_failures
end

function auth.too_many_registrations(ip)
    local row = db.query_one("SELECT count(*) AS n FROM registrations WHERE ip = ? AND time > ?",
                             ip, os.time() - config.register_window)
    return row.n >= config.register_max_per_ip
end

function auth.record_registration(ip)
    local now = os.time()
    db.exec("DELETE FROM registrations WHERE time <= ?", now - config.register_window)
    db.exec("INSERT INTO registrations(ip, time) VALUES (?, ?)", ip, now)
end

function auth.record_failure(ip)
    local now = os.time()
    db.exec("DELETE FROM login_failures WHERE time <= ?", now - config.login_failure_window)
    db.exec("INSERT INTO login_failures(ip, time) VALUES (?, ?)", ip, now)
end

return auth
