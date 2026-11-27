-- Images de profil : envoyées par un formulaire multipart, rangées par lib/upload.lua dans
-- upload_dir/avatars/ sous un nom aléatoire, servies par le C (http.file)
local db = require("lib.db")
local http = require("lib.http")
local upload = require("lib.upload")

local avatars = {}

local DIR = "avatars"               -- sous-dossier de upload_dir
local MAX_SIZE = 2 * 1024 * 1024    -- octets

-- URL de l'image, ou nil. Le nom change à chaque envoi : l'URL peut rester en cache indéfiniment.
function avatars.url(name)
    return name and "/api/avatars/" .. name or nil
end

local function current(user)
    return db.query_one("SELECT avatar FROM users WHERE id = ?", user.id).avatar
end

-- POST /api/me/avatar : champ fichier « avatar » -> remplace l'image du compte
function avatars.set(req)
    local user = req:require_user()
    local file = req.files.avatar or http.fail(400, "aucune image envoyée (champ avatar)")
    local name = upload.store(file, DIR, upload.IMAGES)   -- 415 si ce n'est pas une image
    local old = current(user)
    db.exec("UPDATE users SET avatar = ? WHERE id = ?", name, user.id)
    if old then upload.remove(DIR, old) end
    return { avatar = avatars.url(name) }
end

-- DELETE /api/me/avatar
function avatars.delete(req)
    local user = req:require_user()
    local old = current(user)
    db.exec("UPDATE users SET avatar = NULL WHERE id = ?", user.id)
    if old then upload.remove(DIR, old) end
    return 204
end

-- GET /api/avatars/:name : publique, comme le nom des auteurs. Seulement une image en usage
-- (pas un fichier encore en cours d'écriture, ni une ancienne image).
function avatars.get(req)
    local name = req.params.name
    local path = upload.path(DIR, name)
    if not path or not db.query_one("SELECT 1 FROM users WHERE avatar = ?", name) then
        http.fail(404, "image introuvable")
    end
    return http.file(path, { ["Cache-Control"] = "public, max-age=31536000, immutable" })
end

avatars.routes = {
    ["/api/me/avatar"] = {
        POST = avatars.set,
        DELETE = avatars.delete,
        -- Vérifié avant de recevoir l'image : un anonyme ne peut rien envoyer (401)
        upload = { max_size = MAX_SIZE, check = function(req) req:require_user() end },
    },
    ["/api/avatars/:name"] = { GET = avatars.get },
}

return avatars
