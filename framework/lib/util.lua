local util = {}

-- "%XX" -> caractère ; "+" reste "+" (dans un chemin, ce n'est pas un espace)
function util.percent_decode(s)
    return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

-- Formulaires et query string : "+" -> espace, puis "%XX"
function util.url_decode(s)
    return util.percent_decode((s:gsub("%+", " ")))
end

-- "nom=a&message=b" -> { nom = "a", message = "b" } (formulaires et query string)
function util.parse_form(s)
    local form = {}
    for k, v in s:gmatch("([^&=]+)=([^&]*)") do
        form[util.url_decode(k)] = util.url_decode(v)
    end
    return form
end

-- "a=1; session=abc" -> { a = "1", session = "abc" }
function util.parse_cookies(header)
    local cookies = {}
    for name, value in (header or ""):gmatch("([^=;%s]+)=([^;]*)") do
        cookies[name] = value
    end
    return cookies
end

-- n octets aléatoires du noyau, en hexadécimal (2n caractères) : jetons, noms de fichiers
function util.random_hex(n)
    local f = assert(io.open("/dev/urandom", "rb"))
    local bytes = f:read(n)
    f:close()
    return (bytes:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

-- Derrière un reverse proxy (nginx, Caddy...) : dernière entrée de X-Forwarded-For, lue seulement si la connexion est locale
-- (un client distant pourrait l'inventer)
function util.client_ip(req)
    local forwarded = req.headers["x-forwarded-for"]
    if req.ip == "127.0.0.1" and forwarded then
        local last = forwarded:match("([^,%s]+)%s*$")
        if last then return last end
    end
    return req.ip
end

return util
