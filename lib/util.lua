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
function util.text(status, body)
    return status, { ["Content-Type"] = "text/plain" }, body
end

function util.json(status, body)
    return status, { ["Content-Type"] = "application/json" }, body
end

return util
