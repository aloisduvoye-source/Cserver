-- Une route est une fonction(req). req : form, params (/:id), query, query_string, cookies,
-- files et file (fichiers envoyés : voir lib/upload.lua), req:user(), req:require_user() (401
-- sinon). Elle renvoie body, ou status, body[, headers], ou http.response/redirect/text/json/
-- file(...). Table -> JSON, chaîne -> texte.
-- http.fail(status, message) interrompt la route depuis n'importe où.
--
-- Envoi de fichiers : la route le déclare à côté de ses méthodes,
--   ["/api/photos"] = { POST = photos.create,
--                       upload = { max_size = 2 * 1024 * 1024, check = function(req) req:require_user() end } }
-- Un corps plus gros que max_request n'est reçu (dans un fichier, jusqu'à max_upload) que
-- vers une telle route, et seulement si check(req) n'a pas interrompu : vérifié AVANT de
-- recevoir le corps (app.lua : accept_upload). check et max_size valent aussi pour les petits.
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

-- Ce qui ne dépend pas du corps (disponible aussi dans accept_upload, avant le corps)
local function prepare(req, params)
    req.params = params
    req.query_string = req.query
    req.query = util.parse_form(req.query_string)
    req.cookies = util.parse_cookies(req.headers["cookie"])
    req.body_size = req.body_size or tonumber(req.headers["content-length"]) or #req.body
    req.form, req.files = {}, {}
    return setmetatable(req, Request)
end

local function parse_body(req)
    local content_type = req.headers["content-type"] or ""
    local lower = content_type:lower()
    if req.body_file == nil and (lower == "" or lower:find("application/x-www-form-urlencoded", 1, true)) then
        req.form = util.parse_form(req.body)
    elseif req.body_file or #req.body > 0 then
        -- à la demande : une route sans fichier ne charge pas lib.upload
        req._release_body = require("lib.upload").parse(req, content_type)
    end
end

local function size_text(n)
    if n >= 1024 * 1024 then return ("%.4g Mo"):format(n / (1024 * 1024)) end
    if n >= 1024 then return ("%.4g Ko"):format(n / 1024) end
    return n .. " octets"
end

-- Garde d'une route qui accepte des fichiers (voir en haut du fichier)
local function check_upload(route, req)
    local spec = route.upload
    if not spec then http.fail(413, "envoi de fichier non accepté ici") end
    if spec.max_size and req.body_size > spec.max_size then
        http.fail(413, "fichier trop gros (" .. size_text(spec.max_size) .. " au plus)")
    end
    if spec.check then spec.check(req) end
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

-- Route et action pour req, ou nil et la réponse d'erreur (404, 405, 403)
local function resolve(routes, req)
    local route, params = find(routes, req.path)
    if not route then return nil, params, { finish(404, "inconnu") } end
    -- type : route.upload n'est pas une méthode
    if type(route[req.method]) ~= "function" then return nil, params, { finish(405, "methode non autorisee") } end
    if cross_site(req) then return nil, params, { finish(403, "requête venant d'un autre site refusée") } end
    return route, params
end

-- fn(req) protégé : http.fail -> réponse ; base refermée ensuite
local function run(fn, req)
    local results = table.pack(xpcall(fn, on_error, req))
    -- Seulement si lib.db a été chargé : un site sans base n'a pas besoin de SQLite
    local db = package.loaded["lib.db"]
    if db then db.close() end
    return results
end

local function respond(req, results)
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

-- routes : { ["/api/x"] = { GET = fn }, ["/api/x/:id"] = { DELETE = fn }, ... }
function router.handle(routes, req)
    local route, params, refused = resolve(routes, req)
    if not route then return table.unpack(refused) end

    prepare(req, params)
    local results = run(function()
        if route.upload then check_upload(route, req) end
        parse_body(req)
        return route[req.method](req)
    end, req)
    if req._release_body then req._release_body() end
    return respond(req, results)
end

-- Appelée par le C (accept_upload de app.lua) avant un corps trop gros pour la mémoire :
-- req a les en-têtes et req.body_size, pas le corps. true : le C le reçoit, puis handle(req).
function router.accept_upload(routes, req)
    local route, params, refused = resolve(routes, req)
    if not route then return table.unpack(refused) end

    prepare(req, params)
    local results = run(function() check_upload(route, req); return true end, req)
    if results[1] and results[2] == true then return true end
    return respond(req, results)
end

return router
