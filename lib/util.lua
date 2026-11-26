-- Fonctions utilitaires partagées par les routes
local util = {}

-- Décode une valeur de formulaire : "+" -> espace, "%XX" -> caractère
function util.url_decode(s)
    s = s:gsub("%+", " ")
    s = s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
    return s
end

-- "nom=a&message=b" -> { nom = "a", message = "b" }
-- Sert aussi pour la query string (req.query)
function util.parse_form(s)
    local form = {}
    for k, v in s:gmatch("([^&=]+)=([^&]*)") do
        form[util.url_decode(k)] = util.url_decode(v)
    end
    return form
end

-- Échappe une chaîne pour l'insérer dans du JSON
function util.json_string(s)
    s = s:gsub('[%c"\\]', function(c)
        if c == '"' then return '\\"' end
        if c == '\\' then return '\\\\' end
        if c == '\n' then return '\\n' end
        return string.format("\\u%04x", c:byte())
    end)
    return '"' .. s .. '"'
end

-- Raccourcis pour les réponses : return util.text(404, "inconnu")
-- extra (facultatif) : en-têtes supplémentaires, ex. { ["Set-Cookie"] = "..." }
-- Renvoient un objet réponse (lib/http.lua) que le routeur sait envoyer.
local function response(status, content_type, body, extra)
    local headers = { ["Content-Type"] = content_type }
    for k, v in pairs(extra or {}) do headers[k] = v end
    return require("lib.http").response(status, body, headers)
end

function util.text(status, body, extra)
    return response(status, "text/plain; charset=utf-8", body, extra)
end

function util.json(status, body, extra)
    return response(status, "application/json", body, extra)
end

-- "a=1; session=abc" -> { a = "1", session = "abc" }
function util.parse_cookies(header)
    local cookies = {}
    for name, value in (header or ""):gmatch("([^=;%s]+)=([^;]*)") do
        cookies[name] = value
    end
    return cookies
end

-- Adresse du visiteur. Derrière Caddy, req.ip vaut 127.0.0.1 et la vraie adresse
-- est la dernière entrée de X-Forwarded-For (celle ajoutée par Caddy). On ne lit
-- cet en-tête que pour les connexions locales : un client distant pourrait l'inventer.
function util.client_ip(req)
    local forwarded = req.headers["x-forwarded-for"]
    if req.ip == "127.0.0.1" and forwarded then
        local last = forwarded:match("([^,%s]+)%s*$")
        if last then return last end
    end
    return req.ip
end

return util
