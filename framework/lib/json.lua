-- Encodage JSON des valeurs Lua
--   json.encode({ nom = "a", tags = { "x", "y" } })  -> {"nom":"a","tags":["x","y"]}
-- Une table dont les clés sont 1..n devient un tableau, les autres un objet.
-- Une table vide devient [] (cas le plus courant : une requête sans résultat) ;
-- utiliser json.object() pour un objet vide {}.
local json = {}

local Object = { __name = "json.object" }

function json.object(t)
    return setmetatable(t or {}, Object)
end

local function encode_string(s)
    s = s:gsub('[%c"\\]', function(c)
        if c == '"' then return '\\"' end
        if c == '\\' then return '\\\\' end
        if c == '\n' then return '\\n' end
        if c == '\r' then return '\\r' end
        if c == '\t' then return '\\t' end
        return string.format("\\u%04x", c:byte())
    end)
    return '"' .. s .. '"'
end

local function is_array(t)
    if getmetatable(t) == Object then return false end
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    for i = 1, n do
        if t[i] == nil then return false end
    end
    return true
end

local encode

local function encode_table(t, depth)
    if depth > 32 then error("json: table trop profonde (ou cyclique)") end
    local parts = {}
    if is_array(t) then
        for i = 1, #t do parts[i] = encode(t[i], depth + 1) end
        return "[" .. table.concat(parts, ",") .. "]"
    end

    local keys = {}
    for k in pairs(t) do
        if type(k) ~= "string" then error("json: clé non textuelle " .. tostring(k)) end
        keys[#keys + 1] = k
    end
    table.sort(keys)   -- sortie stable, plus facile à tester
    for i, k in ipairs(keys) do
        parts[i] = encode_string(k) .. ":" .. encode(t[k], depth + 1)
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

encode = function(value, depth)
    local kind = type(value)
    if value == nil then return "null" end
    if kind == "boolean" then return tostring(value) end
    if kind == "string" then return encode_string(value) end
    if kind == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            error("json: nombre non représentable " .. tostring(value))
        end
        if math.type(value) == "integer" then return tostring(value) end
        return string.format("%.17g", value)
    end
    if kind == "table" then return encode_table(value, depth) end
    error("json: type non encodable " .. kind)
end

function json.encode(value)
    return encode(value, 0)
end

return json
