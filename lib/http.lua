-- Réponses et erreurs HTTP utilisées par les routes et le routeur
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

-- return http.redirect("/compte.html")
function http.redirect(location, status)
    return http.response(status or 303, nil, { Location = location })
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
