local http = {}

local Response = { __name = "http.response" }
local HttpError = { __name = "http.error", __tostring = function(e) return e.status .. " " .. e.message end }

-- Réponse complète, quand les raccourcis de retour ne suffisent pas :
--   return http.response(200, "texte", { ["Cache-Control"] = "no-store" })
function http.response(status, body, headers)
    return setmetatable({ status = status, body = body, headers = headers or {} }, Response)
end

function http.is_response(value)
    return getmetatable(value) == Response
end

function http.redirect(location, status)
    return http.response(status or 303, nil, { Location = location })
end

-- Réponses avec un type imposé, et en-têtes supplémentaires facultatifs :
--   return http.text(404, "inconnu")
--   return http.json(200, chaine_json_deja_encodee, { ["Cache-Control"] = "no-store" })
-- (une table renvoyée directement par la route est déjà encodée en JSON par le routeur)
local function typed(status, content_type, body, extra)
    local headers = { ["Content-Type"] = content_type }
    for k, v in pairs(extra or {}) do headers[k] = v end
    return http.response(status, body, headers)
end

function http.text(status, body, extra)
    return typed(status, "text/plain; charset=utf-8", body, extra)
end

function http.json(status, body, extra)
    return typed(status, "application/json", body, extra)
end

-- Interrompt la route et renvoie une erreur au client :
--   http.fail(404, "message introuvable")
-- Le routeur l'intercepte : pas besoin de return.
function http.fail(status, message)
    error(setmetatable({ status = status, message = message or "" }, HttpError), 0)
end

function http.is_error(value)
    return getmetatable(value) == HttpError
end

return http
