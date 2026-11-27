local db = require("lib.db")
local auth = require("lib.auth")
local check = require("lib.check")
local http = require("lib.http")
local util = require("lib.util")
local avatars = require("routes.avatars")

local account = {}

local USERNAME_MIN, USERNAME_MAX = 3, 32
local PASSWORD_MIN, PASSWORD_MAX = 8, 128
local USERNAME_RULE = ("nom d'utilisateur : %d à %d caractères parmi lettres, chiffres, _ et -")
    :format(USERNAME_MIN, USERNAME_MAX)
-- Message identique pour « compte inconnu » et « mauvais mot de passe »
local BAD_CREDENTIALS = "nom d'utilisateur ou mot de passe incorrect"

-- POST /api/register : username, password -> crée le compte et connecte
function account.register(req)
    local ip = util.client_ip(req)
    if auth.too_many_registrations(ip) then
        http.fail(429, "trop de comptes créés depuis cette adresse, réessaie plus tard")
    end

    local username = check.match(req.form.username, "username", "^[%w_%-]+$", USERNAME_RULE)
    if #username < USERNAME_MIN or #username > USERNAME_MAX then http.fail(400, USERNAME_RULE) end
    local password = check.text(req.form.password, "mot de passe", PASSWORD_MIN, PASSWORD_MAX)

    local created, user_id = db.try_exec("INSERT INTO users(username, password_hash) VALUES (?, ?)",
                                         username, auth.hash_password(password))
    if not created then http.fail(409, "nom d'utilisateur déjà pris") end
    auth.record_registration(ip)

    return 201, { username = username }, { ["Set-Cookie"] = auth.create_session(user_id) }
end

-- POST /api/login : username, password -> ouvre une session
function account.login(req)
    local ip = util.client_ip(req)
    if auth.too_many_failures(ip) then
        http.fail(429, "trop d'essais, réessaie dans quelques minutes")
    end

    local username, password = req.form.username or "", req.form.password or ""
    if #password > PASSWORD_MAX then http.fail(401, BAD_CREDENTIALS) end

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

function account.logout(req)
    return 204, nil, { ["Set-Cookie"] = auth.destroy_session(req) }
end

function account.me(req)
    local user = req:user() or http.fail(401, "non connecté")
    local row = db.query_one("SELECT role, avatar FROM users WHERE id = ?", user.id)
    return { username = user.username, role = row.role, avatar = avatars.url(row.avatar) }
end

account.routes = {
    ["/api/register"] = { POST = account.register },
    ["/api/login"]    = { POST = account.login },
    ["/api/logout"]   = { POST = account.logout },
    ["/api/me"]       = { GET = account.me },
}

return account
