-- Renvoie la valeur si elle est valide, sinon interrompt la route (400 et message lisible)
local http = require("lib.http")

local check = {}

-- min à max caractères UTF-8 (« é » compte pour 1)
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

function check.integer(value, name, min, max)
    local n = math.tointeger(tonumber(value))
    if not n then http.fail(400, name .. " : nombre entier attendu") end
    if min and n < min then http.fail(400, name .. " : " .. min .. " minimum") end
    if max and n > max then http.fail(400, name .. " : " .. max .. " maximum") end
    return n
end

function check.match(value, name, pattern, message)
    if type(value) ~= "string" or not value:match(pattern) then
        http.fail(400, message or (name .. " invalide"))
    end
    return value
end

return check
