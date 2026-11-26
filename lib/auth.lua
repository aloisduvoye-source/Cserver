-- Authentification : mots de passe, sessions, limitation des essais
local argon2 = require("argon2")
local db = require("lib.db")
local util = require("lib.util")

local auth = {}

local SESSION_DURATION = 7 * 24 * 3600   -- 7 jours
local MAX_FAILURES     = 10              -- échecs de connexion autorisés par IP...
local FAILURE_WINDOW   = 15 * 60         -- ...sur 15 minutes

-- Mettre à false uniquement pour tester en HTTP depuis une autre machine que localhost :
-- avec Secure, le navigateur n'envoie le cookie qu'en HTTPS (et sur http://localhost).
local COOKIE_SECURE = true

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

---------------------------------------------------------------------------
-- Mots de passe
---------------------------------------------------------------------------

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

---------------------------------------------------------------------------
-- Sessions
---------------------------------------------------------------------------

-- Crée une session pour user_id et renvoie l'en-tête Set-Cookie à envoyer
function auth.create_session(user_id)
    local token = random_hex(32)
    local now = os.time()
    local conn = db.open()

    -- Ménage : sessions expirées de tout le monde
    local purge = conn:prepare("DELETE FROM sessions WHERE expires <= ?")
    purge:bind_values(now); purge:step(); purge:finalize()

    local stmt = conn:prepare("INSERT INTO sessions(token, user_id, expires) VALUES (?, ?, ?)")
    stmt:bind_values(token, user_id, now + SESSION_DURATION)
    local rc = stmt:step()
    stmt:finalize(); conn:close()
    if rc ~= db.DONE then error("création de session: code " .. rc) end

    return auth.session_cookie(token, SESSION_DURATION)
end

-- En-tête Set-Cookie. HttpOnly : invisible pour le JavaScript de la page.
-- SameSite=Lax : pas envoyé par les formulaires POST d'un autre site (CSRF).
function auth.session_cookie(token, max_age)
    local cookie = "session=" .. token .. "; Path=/; Max-Age=" .. max_age .. "; HttpOnly; SameSite=Lax"
    if COOKIE_SECURE then cookie = cookie .. "; Secure" end
    return cookie
end

local function session_token(req)
    local token = util.parse_cookies(req.headers["cookie"]).session
    -- Un jeton valide fait exactement 64 caractères hexadécimaux
    if token and token:match("^%x+$") and #token == 64 then return token end
    return nil
end

-- Utilisateur connecté ({ id, username }) ou nil
function auth.current_user(req)
    local token = session_token(req)
    if not token then return nil end

    local conn = db.open()
    local stmt = conn:prepare([[
        SELECT users.id, users.username FROM sessions
        JOIN users ON users.id = sessions.user_id
        WHERE sessions.token = ? AND sessions.expires > ?
    ]])
    stmt:bind_values(token, os.time())
    local user = nil
    for row in stmt:nrows() do user = { id = row.id, username = row.username } end
    stmt:finalize(); conn:close()
    return user
end

-- Supprime la session de la requête et renvoie l'en-tête Set-Cookie qui efface le cookie
function auth.destroy_session(req)
    local token = session_token(req)
    if token then
        local conn = db.open()
        local stmt = conn:prepare("DELETE FROM sessions WHERE token = ?")
        stmt:bind_values(token); stmt:step(); stmt:finalize()
        conn:close()
    end
    return auth.session_cookie("", 0)
end

---------------------------------------------------------------------------
-- Limitation des essais de connexion
---------------------------------------------------------------------------

function auth.too_many_failures(ip)
    local conn = db.open()
    local stmt = conn:prepare("SELECT count(*) AS n FROM login_failures WHERE ip = ? AND time > ?")
    stmt:bind_values(ip, os.time() - FAILURE_WINDOW)
    local n = 0
    for row in stmt:nrows() do n = row.n end
    stmt:finalize(); conn:close()
    return n >= MAX_FAILURES
end

function auth.record_failure(ip)
    local now = os.time()
    local conn = db.open()
    local purge = conn:prepare("DELETE FROM login_failures WHERE time <= ?")
    purge:bind_values(now - FAILURE_WINDOW); purge:step(); purge:finalize()
    local stmt = conn:prepare("INSERT INTO login_failures(ip, time) VALUES (?, ?)")
    stmt:bind_values(ip, now); stmt:step(); stmt:finalize()
    conn:close()
end

return auth
