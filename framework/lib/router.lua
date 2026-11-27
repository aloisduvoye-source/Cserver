-- Routeur : choisit la route, prépare req, appelle la route, met en forme la réponse.
--
-- Une route est une fonction(req). Avant l'appel, req reçoit :
--   req.form     champs du formulaire envoyé (corps urlencoded)
--   req.params   paramètres du chemin : route "/api/messages/:id", URL /api/messages/42 -> req.params.id = "42"
--   req.query    paramètres de la query string (?page=2 -> req.query.page), chaîne brute dans req.query_string
--   req.cookies  cookies envoyés par le navigateur
--   req:user()           utilisateur connecté { id, username } ou nil
--   req:require_user()   idem, mais interrompt la route avec une 401 si non connecté
--
-- Elle peut renvoyer :
--   return body                       -> 200
--   return status, body
--   return status, body, headers
--   return http.response(...) / http.redirect(...) / http.text(...) / http.json(...)
-- Un body table est encodé en JSON, une chaîne est envoyée en texte, nil = corps vide.
-- http.fail(status, message) interrompt la route depuis n'importe où.
local http = require("lib.http")
local json = require("lib.json")
local util = require("lib.util")

local router = {}

local Request = {}
Request.__index = Request

function Request:user()
    if self._user == nil then
        -- chargé à la demande : les routes publiques ne touchent pas aux sessions
        self._user = require("lib.auth").current_user(self) or false
    end
    return self._user or nil
end

function Request:require_user()
    return self:user() or http.fail(401, "connexion requise")
end

local function prepare(req)
    local content_type = (req.headers["content-type"] or ""):lower()
    if content_type == "" or content_type:find("application/x-www-form-urlencoded", 1, true) then
        req.form = util.parse_form(req.body)
    else
        req.form = {}
    end
    req.query_string = req.query
    req.query = util.parse_form(req.query_string)
    req.cookies = util.parse_cookies(req.headers["cookie"])
    return setmetatable(req, Request)
end

-- Ramène tous les styles de retour au format attendu par le C : status, en-têtes, corps
local function finish(...)
    local first = ...
    local status, body, headers

    if http.is_response(first) then
        status, body, headers = first.status, first.body, first.headers
    elseif math.type(first) == "integer" then
        status, body, headers = ...
    elseif select("#", ...) == 0 then
        error("la route n'a rien renvoyé (oubli de return ?)", 0)
    else
        status = 200
        body, headers = ...
    end

    local out, has_type = {}, false
    for k, v in pairs(headers or {}) do
        out[k] = v
        if k:lower() == "content-type" then has_type = true end
    end

    if type(body) == "table" then
        body = json.encode(body)
        if not has_type then out["Content-Type"] = "application/json" end
    elseif body ~= nil then
        body = tostring(body)
        if not has_type then out["Content-Type"] = "text/plain; charset=utf-8" end
    end
    return status, out, body
end

-- Les erreurs HTTP passent telles quelles ; les vraies erreurs gardent leur traceback
-- (affichée par le serveur C dans le terminal).
local function on_error(err)
    if http.is_error(err) then return err end
    return debug.traceback(tostring(err), 2)
end

-- Les valeurs des paramètres de chemin arrivent encodées (%20, %C3%A9...)
local function decode_path(s)
    return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

-- "/api/messages/:id" -> motif "^/api/messages/([^/]+)$" et noms { "id" }
local function compile(path)
    local names, parts = {}, {}
    for segment in path:gmatch("[^/]+") do
        local name = segment:match("^:([%w_]+)$")
        if name then
            names[#names + 1] = name
            parts[#parts + 1] = "([^/]+)"
        else
            parts[#parts + 1] = segment:gsub("%W", "%%%0")
        end
    end
    return "^/" .. table.concat(parts, "/") .. "$", names
end

-- Route correspondant à path, et ses paramètres. Les chemins fixes passent avant les
-- chemins à paramètres, et parmi ceux-ci le moins de paramètres d'abord :
-- /api/messages/recent est trouvé avant /api/messages/:id
local function find(routes, path)
    local exact = routes[path]
    if exact and not path:find(":", 1, true) then return exact, {} end

    local candidates = {}
    for route_path, methods in pairs(routes) do
        if route_path:find(":", 1, true) then
            local pattern, names = compile(route_path)
            candidates[#candidates + 1] = { path = route_path, pattern = pattern, names = names, methods = methods }
        end
    end
    table.sort(candidates, function(a, b)
        if #a.names ~= #b.names then return #a.names < #b.names end
        return a.path < b.path
    end)

    for _, c in ipairs(candidates) do
        local values = { path:match(c.pattern) }
        if #values > 0 then
            local params = {}
            for i, name in ipairs(c.names) do params[name] = decode_path(values[i]) end
            return c.methods, params
        end
    end
    return nil
end

function router.merge(...)
    local all = {}
    for _, routes in ipairs({ ... }) do
        for path, methods in pairs(routes) do
            if all[path] then error("route déclarée deux fois : " .. path) end
            all[path] = methods
        end
    end
    return all
end

local UNSAFE_METHODS = { POST = true, PUT = true, PATCH = true, DELETE = true }

-- Protection CSRF, en plus de SameSite=Lax : une requête qui modifie quelque chose et vient
-- d'une page d'un autre site est refusée. Le navigateur indique dans Origin le site de la
-- page qui envoie la requête ; sans Origin (curl, scripts), ce n'est pas un navigateur et la
-- requête passe. Derrière Caddy, Host est le domaine public, comme dans Origin.
local function cross_site(req)
    if not UNSAFE_METHODS[req.method] then return false end
    local origin = req.headers["origin"]
    if origin == nil then return false end
    local origin_host = origin:match("^https?://([^/]+)$")
    return origin_host == nil or origin_host:lower() ~= (req.headers["host"] or ""):lower()
end

-- routes : { ["/api/x"] = { GET = fn, POST = fn }, ["/api/x/:id"] = { DELETE = fn }, ... }
function router.handle(routes, req)
    local route, params = find(routes, req.path)
    if not route then return finish(404, "inconnu") end
    local action = route[req.method]
    if not action then return finish(405, "methode non autorisee") end
    if cross_site(req) then return finish(403, "requête venant d'un autre site refusée") end

    req = prepare(req)
    req.params = params
    local results = table.pack(xpcall(action, on_error, req))
    -- Ferme la connexion SQLite de la requête, seulement si une route a chargé lib.db :
    -- un site sans base n'a ainsi pas besoin de SQLite
    local db = package.loaded["lib.db"]
    if db then db.close() end

    if results[1] then
        return finish(table.unpack(results, 2, results.n))
    end
    local err = results[2]
    if http.is_error(err) then
        return finish(err.status, err.message)
    end
    error(err, 0)
end

return router
