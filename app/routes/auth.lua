-- Routes d'authentification : /api/register, /api/login, /api/logout, /api/me
local util = require("lib.util")
local db = require("lib.db")
local auth = require("lib.auth")

local routes = {}

-- Message identique pour « compte inconnu » et « mauvais mot de passe »
local BAD_CREDENTIALS = "nom d'utilisateur ou mot de passe incorrect"

local function user_json(user)
    return '{"username":' .. util.json_string(user.username) .. '}'
end

local function find_user(username)
    local conn = db.open()
    local stmt = conn:prepare("SELECT id, username, password_hash FROM users WHERE username = ?")
    stmt:bind_values(username)
    local user = nil
    for row in stmt:nrows() do user = row end
    stmt:finalize(); conn:close()
    return user
end

-- POST /api/register : username, password -> crée le compte et connecte
function routes.register(req)
    local form = util.parse_form(req.body)
    local username, password = form.username or "", form.password or ""

    if not username:match("^[%w_%-]+$") or #username < 3 or #username > 32 then
        return util.text(400, "nom d'utilisateur : 3 à 32 caractères parmi lettres, chiffres, _ et -")
    end
    if #password < 8 or #password > 128 then
        return util.text(400, "mot de passe : 8 à 128 caractères")
    end

    local hash = auth.hash_password(password)

    local conn = db.open()
    local stmt = conn:prepare("INSERT INTO users(username, password_hash) VALUES (?, ?)")
    stmt:bind_values(username, hash)
    local rc = stmt:step()
    stmt:finalize()
    local user_id = conn:last_insert_rowid()
    conn:close()

    if rc == db.CONSTRAINT then
        return util.text(409, "nom d'utilisateur déjà pris")
    end
    if rc ~= db.DONE then
        error("inscription: code " .. rc)
    end

    local cookie = auth.create_session(user_id)
    return util.json(201, user_json({ username = username }), { ["Set-Cookie"] = cookie })
end

-- POST /api/login : username, password -> ouvre une session
function routes.login(req)
    local ip = util.client_ip(req)
    if auth.too_many_failures(ip) then
        return util.text(429, "trop d'essais, réessaie dans quelques minutes")
    end

    local form = util.parse_form(req.body)
    local username, password = form.username or "", form.password or ""
    if #password > 128 then
        return util.text(401, BAD_CREDENTIALS)
    end

    local user = find_user(username)
    if not user then
        auth.dummy_verify(password)
        auth.record_failure(ip)
        return util.text(401, BAD_CREDENTIALS)
    end
    if not auth.verify_password(user.password_hash, password) then
        auth.record_failure(ip)
        return util.text(401, BAD_CREDENTIALS)
    end

    local cookie = auth.create_session(user.id)
    return util.json(200, user_json(user), { ["Set-Cookie"] = cookie })
end

-- POST /api/logout : ferme la session et efface le cookie
function routes.logout(req)
    local cookie = auth.destroy_session(req)
    return util.text(204, nil, { ["Set-Cookie"] = cookie })
end

-- GET /api/me : utilisateur connecté, ou 401
function routes.me(req)
    local user = auth.current_user(req)
    if not user then
        return util.text(401, "non connecté")
    end
    return util.json(200, user_json(user))
end

return routes
