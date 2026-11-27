-- Authentification : mots de passe, sessions, limitation des essais
local argon2 = require("argon2")
local db = require("lib.db")
local util = require("lib.util")
local config = require("lib.config")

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

-- Compte inconnu : un hachage coûte autant qu'une vérification, donc même temps de réponse
-- (on ne peut pas deviner quels comptes existent en chronométrant)
function auth.dummy_verify(password)
    auth.hash_password(password)
end

-- -> en-tête Set-Cookie
function auth.create_session(user_id)
    local token = random_hex(32)
    local now = os.time()
    db.exec("DELETE FROM sessions WHERE expires <= ?", now)
    db.exec("INSERT INTO sessions(token, user_id, expires) VALUES (?, ?, ?)",
            token, user_id, now + config.session_duration)
    return auth.session_cookie(token, config.session_duration)
end

-- HttpOnly : invisible pour le JavaScript ; SameSite=Lax : pas envoyé en POST depuis un autre site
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

-- -> Set-Cookie qui efface le cookie
function auth.destroy_session(req)
    local token = session_token(req)
    if token then
        db.exec("DELETE FROM sessions WHERE token = ?", token)
    end
    return auth.session_cookie("", 0)
end

-- Limitation par IP : événements récents dans la table tbl (nom écrit dans le code, jamais
-- venu d'un visiteur, d'où la concaténation)
local function too_many(tbl, ip, max, window)
    local row = db.query_one("SELECT count(*) AS n FROM " .. tbl .. " WHERE ip = ? AND time > ?", ip, os.time() - window)
    return row.n >= max
end

local function record(tbl, ip, window)
    local now = os.time()
    db.exec("DELETE FROM " .. tbl .. " WHERE time <= ?", now - window)
    db.exec("INSERT INTO " .. tbl .. "(ip, time) VALUES (?, ?)", ip, now)
end

function auth.too_many_failures(ip) return too_many("login_failures", ip, config.login_max_failures, config.login_failure_window) end
function auth.record_failure(ip) record("login_failures", ip, config.login_failure_window) end
function auth.too_many_registrations(ip) return too_many("registrations", ip, config.register_max_per_ip, config.register_window) end
function auth.record_registration(ip) record("registrations", ip, config.register_window) end

return auth
