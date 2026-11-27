-- Une route est une fonction(req). req : form, params (/:id), query, query_string, cookies,
-- req:user(), req:require_user() (401 sinon). Elle renvoie body, ou status, body[, headers],
-- ou http.response/redirect/text/json(...). Table -> JSON, chaîne -> texte.
-- http.fail(status, message) interrompt la route depuis n'importe où.
local http = require("lib.http")
local json = require("lib.json")
local util = require("lib.util")

local router = {}

local Request = {}
Request.__index = Request

function Request:user()
    if self._user == nil then
        -- à la demande : une route publique ne charge pas lib.auth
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

-- Tous les styles de retour -> status, en-têtes, corps (format attendu par le C)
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

-- http.fail passe tel quel ; un vrai bug garde sa traceback (affichée par le C)
local function on_error(err)
    if http.is_error(err) then return err end
    return debug.traceback(tostring(err), 2)
end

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

-- Chemins fixes d'abord, puis le moins de paramètres : /x/recent avant /x/:id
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

-- CSRF (en plus de SameSite=Lax) : écriture refusée si Origin désigne un autre site que Host.
-- Sans Origin, ce n'est pas un navigateur (curl) : la requête passe.
local function cross_site(req)
    if not UNSAFE_METHODS[req.method] then return false end
    local origin = req.headers["origin"]
    if origin == nil then return false end
    local origin_host = origin:match("^https?://([^/]+)$")
    return origin_host == nil or origin_host:lower() ~= (req.headers["host"] or ""):lower()
end

-- Réponse qui dépend du visiteur (req:user() consulté) ou qui pose un cookie : no-store, pour
-- qu'aucun cache ne la serve à quelqu'un d'autre (sauf Cache-Control choisi par la route)
local function private_cache(req, headers)
    local personal = req._user ~= nil
    for k in pairs(headers) do
        if k:lower() == "cache-control" then return headers end
        if k:lower() == "set-cookie" then personal = true end
    end
    if personal then headers["Cache-Control"] = "no-store" end
    return headers
end

-- routes : { ["/api/x"] = { GET = fn }, ["/api/x/:id"] = { DELETE = fn }, ... }
function router.handle(routes, req)
    local route, params = find(routes, req.path)
    if not route then return finish(404, "inconnu") end
    local action = route[req.method]
    if not action then return finish(405, "methode non autorisee") end
    if cross_site(req) then return finish(403, "requête venant d'un autre site refusée") end

    req = prepare(req)
    req.params = params
    local results = table.pack(xpcall(action, on_error, req))
    -- Seulement si lib.db a été chargé : un site sans base n'a pas besoin de SQLite
    local db = package.loaded["lib.db"]
    if db then db.close() end

    local status, headers, body
    if results[1] then
        status, headers, body = finish(table.unpack(results, 2, results.n))
    elseif http.is_error(results[2]) then
        status, headers, body = finish(results[2].status, results[2].message)
    else
        error(results[2], 0)
    end
    return status, private_cache(req, headers), body
end

return router
