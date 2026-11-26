-- Validation des champs reçus. En cas de problème, la route est interrompue
-- par une erreur 400 avec un message lisible ; sinon la valeur est renvoyée.
--   local text = check.text(req.form.message, "message", 1, 2000)
local http = require("lib.http")

local check = {}

-- Chaîne de min à max caractères (UTF-8, un « é » compte pour 1)
function check.text(value, name, min, max)
    min, max = min or 1, max or math.huge
    if value == nil or value == "" then
        if min > 0 then http.fail(400, name .. " obligatoire") end
        return ""
    end
    if type(value) ~= "string" then http.fail(400, name .. " invalide") end

    local len = utf8.len(value)
    if not len then http.fail(400, name .. " : texte invalide (UTF-8)") end
    if len < min then http.fail(400, name .. " : " .. min .. " caractères minimum") end
    if len > max then http.fail(400, name .. " : " .. max .. " caractères maximum") end
    return value
end

-- Entier entre min et max (accepte "42" venant d'un formulaire)
function check.integer(value, name, min, max)
    local n = math.tointeger(tonumber(value))
    if not n then http.fail(400, name .. " : nombre entier attendu") end
    if min and n < min then http.fail(400, name .. " : " .. min .. " minimum") end
    if max and n > max then http.fail(400, name .. " : " .. max .. " maximum") end
    return n
end

-- Chaîne entière conforme à un motif Lua, ex. "^[%w_%-]+$"
function check.match(value, name, pattern, message)
    if type(value) ~= "string" or not value:match(pattern) then
        http.fail(400, message or (name .. " invalide"))
    end
    return value
end

return check
