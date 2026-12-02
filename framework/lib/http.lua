local http = {}

local Response = { __name = "http.response" }
local HttpError = { __name = "http.error", __tostring = function(e) return e.status .. " " .. e.message end }

function http.response(status, body, headers)
    return setmetatable({ status = status, body = body, headers = headers or {} }, Response)
end

function http.is_response(value)
    return getmetatable(value) == Response
end

function http.redirect(location, status)
    return http.response(status or 303, nil, { Location = location })
end

-- Type imposé, en-têtes en plus facultatifs (json : chaîne déjà encodée)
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

-- Fichier path (relatif au dossier de l'application) : lu et envoyé par le C, par morceaux,
-- avec Last-Modified et 304, comme un fichier statique. Type déduit de l'extension, sauf
-- Content-Type dans headers. Ne jamais construire path avec une valeur du client non vérifiée.
function http.file(path, headers)
    local all = { ["X-Send-File"] = path }
    for k, v in pairs(headers or {}) do all[k] = v end
    return http.response(200, nil, all)
end

-- Page HTML de pages_dir (http.page("livre.html")), envoyée comme http.file
function http.page(name, headers)
    local all = { ["Content-Type"] = "text/html; charset=utf-8" }
    for k, v in pairs(headers or {}) do all[k] = v end
    return http.file(require("lib.config").pages_dir .. "/" .. name, all)
end

-- Interrompt la route : le routeur répond status et message (pas besoin de return)
function http.fail(status, message)
    error(setmetatable({ status = status, message = message or "" }, HttpError), 0)
end

function http.is_error(value)
    return getmetatable(value) == HttpError
end

return http
