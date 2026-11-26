-- Routes d'authentification : /api/register, /api/login, /api/logout, /api/me
local db = require("lib.db")
local auth = require("lib.auth")
local check = require("lib.check")
local http = require("lib.http")
local util = require("lib.util")

local account = {}

local USERNAME_RULE = "nom d'utilisateur : 3 à 32 caractères parmi lettres, chiffres, _ et -"
-- Message identique pour « compte inconnu » et « mauvais mot de passe »
local BAD_CREDENTIALS = "nom d'utilisateur ou mot de passe incorrect"

-- POST /api/register : username, password -> crée le compte et connecte
function account.register(req)
    local username = check.match(req.form.username, "username", "^[%w_%-]+$", USERNAME_RULE)
    if #username < 3 or #username > 32 then http.fail(400, USERNAME_RULE) end
    local password = check.text(req.form.password, "mot de passe", 8, 128)

    local created, user_id = db.try_exec("INSERT INTO users(username, password_hash) VALUES (?, ?)",
                                         username, auth.hash_password(password))
    if not created then http.fail(409, "nom d'utilisateur déjà pris") end

    return 201, { username = username }, { ["Set-Cookie"] = auth.create_session(user_id) }
end

-- POST /api/login : username, password -> ouvre une session
function account.login(req)
    local ip = util.client_ip(req)
    if auth.too_many_failures(ip) then
        http.fail(429, "trop d'essais, réessaie dans quelques minutes")
    end

    local username, password = req.form.username or "", req.form.password or ""
    if #password > 128 then http.fail(401, BAD_CREDENTIALS) end

    local user = db.query_one("SELECT id, username, password_hash FROM users WHERE username = ?", username)
    -- Sans compte, on calcule quand même un hachage : même temps de réponse
    local valid = user and auth.verify_password(user.password_hash, password)
    if not user then auth.dummy_verify(password) end
    if not valid then
        auth.record_failure(ip)
        http.fail(401, BAD_CREDENTIALS)
    end

    return { username = user.username }, { ["Set-Cookie"] = auth.create_session(user.id) }
end

-- POST /api/logout : ferme la session et efface le cookie
function account.logout(req)
    return 204, nil, { ["Set-Cookie"] = auth.destroy_session(req) }
end

-- GET /api/me : utilisateur connecté, ou 401
function account.me(req)
    local user = req:user() or http.fail(401, "non connecté")
    return { username = user.username }
end

account.routes = {
    ["/api/register"] = { POST = account.register },
    ["/api/login"]    = { POST = account.login },
    ["/api/logout"]   = { POST = account.logout },
    ["/api/me"]       = { GET = account.me },
}

return account
