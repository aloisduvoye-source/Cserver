-- Fichiers envoyés par les clients : lecture du corps (formulaire multipart ou corps brut),
-- vérification du type réel, rangement sous config.upload_dir.
--
-- Le routeur remplit req.files (formulaire multipart/form-data : un objet par champ fichier)
-- et req.file (corps brut, ex. fetch(url, { method: "POST", body: fichier })). Un objet :
--   file.filename, file.type   nom et type ANNONCÉS par le client : jamais fiables
--   file.size                  taille en octets
--   file:read([n])             contenu, ou ses n premiers octets
--   file:save(path)            copie vers path
-- Dans une route :
--   local name = upload.store(req.files.photo, "photos", upload.IMAGES)   -- 415 sinon
--   return http.file(upload.path("photos", name))
local config = require("lib.config")
local http = require("lib.http")
local util = require("lib.util")

local upload = {}

local CHUNK = 64 * 1024         -- octets lus à la fois dans un corps reçu en fichier
local MAX_PARTS = 100           -- parties d'un formulaire multipart
local MAX_PART_HEADERS = 8192   -- octets des en-têtes d'une partie
local MAX_FIELD = 64 * 1024     -- octets d'un champ texte (gardé en mémoire)

-- Corps en mémoire (chaîne) ou reçu dans un fichier (gros envoi) : mêmes opérations.
-- sub(i, j) : octets i à j ; find(texte, init) : position de texte à partir de init.
local function string_source(s)
    return {
        size = #s,
        sub = function(i, j) return s:sub(i, j) end,
        find = function(text, init) return (s:find(text, init, true)) end,
        close = function() end,
    }
end

local function file_source(path)
    local f = assert(io.open(path, "rb"))
    local src = { size = f:seek("end") }
    function src.sub(i, j)
        if j < i then return "" end
        f:seek("set", i - 1)
        return f:read(j - i + 1) or ""
    end
    -- Morceaux qui se chevauchent de #text - 1 octets : un texte à cheval sur deux morceaux
    -- est quand même trouvé
    function src.find(text, init)
        local pos = init
        while pos <= src.size do
            local chunk = src.sub(pos, math.min(src.size, pos + CHUNK + #text - 2))
            local found = chunk:find(text, 1, true)
            if found then return pos + found - 1 end
            if pos + #chunk - 1 >= src.size then return nil end
            pos = pos + CHUNK
        end
    end
    function src.close() f:close() end
    return src
end

local File = {}
File.__index = File

-- Le fichier n'est pas copié : il désigne les octets first à first + size - 1 du corps
local function new_file(src, first, size, filename, content_type)
    return setmetatable({ _src = src, _first = first, size = size,
                          filename = filename, type = content_type }, File)
end

function File:read(n)
    n = math.min(n or self.size, self.size)
    return self._src.sub(self._first, self._first + n - 1)
end

-- Par morceaux, dans path.part renommé à la fin : jamais de fichier à moitié écrit sous son nom
function File:save(path)
    local part = path .. ".part"
    local out = assert(io.open(part, "wb"))
    local ok, err = true, nil
    for done = 0, self.size - 1, CHUNK do
        local first = self._first + done
        ok, err = out:write(self._src.sub(first, first + math.min(CHUNK, self.size - done) - 1))
        if not ok then break end
    end
    local closed, close_err = out:close()   -- disque plein : peut n'échouer qu'ici
    if not ok or not closed then
        os.remove(part)
        error("écriture de " .. path .. " : " .. tostring(err or close_err))
    end
    assert(os.rename(part, path))
end

-- 'form-data; name="photo"; filename="a.png"' -> valeur de key ("name" ne trouve pas filename=)
local function param(value, key)
    return value:match(";%s*" .. key .. '="([^"]*)"') or value:match(";%s*" .. key .. "=([^;%s]+)")
end

-- Parties séparées par "--frontière" ; chacune : en-têtes, ligne vide, contenu.
-- Champs texte -> form, fichiers -> files.
local function parse_multipart(src, boundary, form, files)
    local delimiter = "\r\n--" .. boundary
    local pos = src.find("--" .. boundary, 1)   -- la première n'a pas de \r\n devant
    if not pos then http.fail(400, "corps multipart invalide") end
    pos = pos + 2 + #boundary

    for _ = 1, MAX_PARTS do
        local after = src.sub(pos, pos + 1)
        if after == "--" then return end           -- frontière finale
        if after ~= "\r\n" then http.fail(400, "corps multipart invalide") end

        local headers_end = src.find("\r\n\r\n", pos + 2)
        if not headers_end or headers_end - pos > MAX_PART_HEADERS then
            http.fail(400, "en-têtes multipart invalides")
        end
        local headers = {}
        for line in src.sub(pos + 2, headers_end - 1):gmatch("[^\r\n]+") do
            local name, value = line:match("^([^:]+):%s*(.*)$")
            if name then headers[name:lower()] = value end
        end

        local first = headers_end + 4
        local next_boundary = src.find(delimiter, first)
        if not next_boundary then http.fail(400, "corps multipart incomplet") end
        local size = next_boundary - first

        local disposition = headers["content-disposition"] or ""
        local name, filename = param(disposition, "name"), param(disposition, "filename")
        if name and filename then
            -- Champ fichier laissé vide par le navigateur : filename="" et aucun octet
            if filename ~= "" or size > 0 then
                files[name] = new_file(src, first, size, filename:match("[^/\\]*$"),
                                       headers["content-type"] or "application/octet-stream")
            end
        elseif name then
            if size > MAX_FIELD then http.fail(413, "champ « " .. name .. " » trop long") end
            form[name] = src.sub(first, next_boundary - 1)
        end
        pos = next_boundary + #delimiter
    end
    http.fail(400, "trop de parties dans le formulaire")
end

-- Appelé par le routeur pour un corps qui n'est pas un formulaire urlencoded : remplit
-- req.form, req.files ou req.file. Renvoie la fonction qui libère le corps en fin de requête.
function upload.parse(req, content_type)
    local src = req.body_file and file_source(req.body_file) or string_source(req.body)
    local ok, err = pcall(function()
        if content_type:lower():match("^multipart/form%-data") then
            local boundary = content_type:match('[Bb]oundary="([^"]+)"') or content_type:match("[Bb]oundary=([^;%s]+)")
            if not boundary or #boundary > 70 then http.fail(400, "frontière multipart absente") end
            parse_multipart(src, boundary, req.form, req.files)
        elseif src.size > 0 then
            req.file = new_file(src, 1, src.size, nil, content_type)
        end
    end)
    if not ok then
        src.close()
        error(err, 0)
    end
    return src.close
end

-- Premiers octets de chaque format
local SIGNATURES = {
    { "image/png",       ".png",  function(h) return h:sub(1, 8) == "\137PNG\r\n\26\n" end },
    { "image/jpeg",      ".jpg",  function(h) return h:sub(1, 3) == "\255\216\255" end },
    { "image/gif",       ".gif",  function(h) return h:sub(1, 6) == "GIF87a" or h:sub(1, 6) == "GIF89a" end },
    { "image/webp",      ".webp", function(h) return h:sub(1, 4) == "RIFF" and h:sub(9, 12) == "WEBP" end },
    { "application/pdf", ".pdf",  function(h) return h:sub(1, 5) == "%PDF-" end },
}

-- Pas de SVG : c'est du XML qui peut contenir du JavaScript
upload.IMAGES = { "image/png", "image/jpeg", "image/gif", "image/webp" }

-- Vrai type d'après le contenu, et son extension ; nil si inconnu
function upload.sniff(file)
    local head = file:read(16)
    for _, s in ipairs(SIGNATURES) do
        if s[3](head) then return s[1], s[2] end
    end
    return nil
end

-- Nom de dossier ou de fichier sans « / » ni « .. » (sinon on sortirait de upload_dir). Ne
-- commence pas par « . » : ni fichier caché, ni .tmp (corps en cours de réception).
local function safe(name)
    return type(name) == "string" and name:match("^[%w_%-][%w_%-%.]*$") ~= nil and not name:find("..", 1, true)
end

-- Sous-dossier : un ou plusieurs noms sûrs séparés par « / » ("avatars", "associations/12").
-- "a//b", "/a", "a/" ou "a/../b" sont refusés.
local MAX_DEPTH = 8

local function safe_dir(subdir)
    if type(subdir) ~= "string" then return false end
    local depth = 0
    for segment in (subdir .. "/"):gmatch("(.-)/") do
        depth = depth + 1
        if not safe(segment) or depth > MAX_DEPTH then return false end
    end
    return true
end

-- Chemin de name dans upload_dir/subdir, ou nil si l'un des deux n'est pas sûr
-- (name vient souvent de l'URL : /api/photos/:name)
function upload.path(subdir, name)
    if not safe_dir(subdir) or not safe(name) then return nil end
    return config.upload_dir .. "/" .. subdir .. "/" .. name
end

-- Range file dans upload_dir/subdir sous un nom aléatoire, jamais celui du client (il pourrait
-- contenir « ../ » ou écraser un autre fichier), avec l'extension de son vrai type.
-- allowed : types acceptés (ex. upload.IMAGES), sinon 415. Renvoie le nom et le type.
function upload.store(file, subdir, allowed)
    local kind, ext = upload.sniff(file)
    local accepted = false
    for _, t in ipairs(allowed) do
        if t == kind then accepted = true end
    end
    if not accepted then
        http.fail(415, "type de fichier refusé (acceptés : " .. table.concat(allowed, ", ") .. ")")
    end
    assert(safe_dir(subdir), "sous-dossier invalide : " .. tostring(subdir))
    local dir = config.upload_dir
    assert(cserver.mkdir(dir))
    for segment in subdir:gmatch("[^/]+") do   -- chaque niveau, comme mkdir -p
        dir = dir .. "/" .. segment
        assert(cserver.mkdir(dir))
    end
    local name = util.random_hex(16) .. ext
    file:save(upload.path(subdir, name))
    return name, kind
end

function upload.remove(subdir, name)
    local path = upload.path(subdir, name)
    if path then os.remove(path) end
end

return upload
