local sqlite3 = require("lsqlite3")
local config = require("lib.config")

local db = {}

db.DONE = sqlite3.DONE
db.CONSTRAINT = sqlite3.CONSTRAINT

local function read_file(path)
    local f = assert(io.open(path, "r"))
    local content = f:read("a")
    f:close()
    return content
end

function db.open()
    local conn = assert(sqlite3.open(config.db_path))
    conn:busy_timeout(config.db_busy_timeout)
    -- SQLite n'applique les REFERENCES (ex. ON DELETE CASCADE des sessions) que si chaque
    -- connexion le demande
    conn:exec("PRAGMA foreign_keys = ON")
    return conn
end

-- Requêtes en une ligne. Toutes utilisent des requêtes préparées : les
-- valeurs passées après le SQL ne sont jamais collées dans la requête.
-- La connexion est ouverte au premier appel et fermée par le routeur à la
-- fin de la requête HTTP (db.close()).

local current = nil

local function conn()
    if not current then current = db.open() end
    return current
end

function db.close()
    if current then current:close(); current = nil end
end

local function prepare(sql, ...)
    local stmt = conn():prepare(sql)
    if not stmt then
        error("SQL: " .. conn():errmsg() .. "\n  dans : " .. sql, 3)
    end
    if select("#", ...) > 0 and stmt:bind_values(...) ~= sqlite3.OK then
        local err = conn():errmsg()
        stmt:finalize()
        error("SQL (paramètres): " .. err .. "\n  dans : " .. sql, 3)
    end
    return stmt
end

-- Toutes les lignes : { { colonne = valeur, ... }, ... } (tableau vide si aucune)
--   db.query("SELECT nom, date FROM messages WHERE nom = ?", nom)
function db.query(sql, ...)
    local stmt = prepare(sql, ...)
    local rows = {}
    for row in stmt:nrows() do rows[#rows + 1] = row end
    stmt:finalize()
    return rows
end

-- Première ligne, ou nil
--   local user = db.query_one("SELECT * FROM users WHERE id = ?", id)
function db.query_one(sql, ...)
    local stmt = prepare(sql, ...)
    local row = nil
    for r in stmt:nrows() do row = r; break end
    stmt:finalize()
    return row
end

-- INSERT / UPDATE / DELETE. Renvoie le nombre de lignes touchées et l'id inséré.
--   local _, id = db.exec("INSERT INTO messages(nom, texte) VALUES (?, ?)", nom, texte)
local function run(sql, ...)
    local stmt = prepare(sql, ...)
    local rc = stmt:step()
    stmt:finalize()
    return rc
end

function db.exec(sql, ...)
    local rc = run(sql, ...)
    if rc ~= sqlite3.DONE then
        error("SQL: " .. conn():errmsg() .. "\n  dans : " .. sql, 2)
    end
    return conn():changes(), conn():last_insert_rowid()
end

-- Comme db.exec, mais une violation de contrainte (UNIQUE, NOT NULL...) renvoie
-- nil + message au lieu de lever une erreur. Les autres erreurs restent des erreurs.
--   local changes, id = db.try_exec("INSERT INTO users(username) VALUES (?)", name)
--   if not changes then http.fail(409, "déjà pris") end
function db.try_exec(sql, ...)
    local rc = run(sql, ...)
    if rc == sqlite3.CONSTRAINT then
        return nil, conn():errmsg()
    end
    if rc ~= sqlite3.DONE then
        error("SQL: " .. conn():errmsg() .. "\n  dans : " .. sql, 2)
    end
    return conn():changes(), conn():last_insert_rowid()
end

-- Exécute fn() dans une transaction : tout est validé, ou rien si fn lève une erreur
-- (y compris http.fail). Renvoie ce que renvoie fn.
function db.transaction(fn)
    db.exec("BEGIN IMMEDIATE")
    local results = table.pack(pcall(fn))
    if results[1] then
        db.exec("COMMIT")
        return table.unpack(results, 2, results.n)
    end
    db.exec("ROLLBACK")
    error(results[2], 0)
end

-- Dossier de ce fichier (framework/lib/), pour trouver les schémas du framework quel
-- que soit le dossier de l'application
local LIB_DIR = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")

-- Schémas du framework, appliqués avant celui de l'application seulement si le module
-- correspondant est activé dans config.lua (les migrations de l'application peuvent
-- ainsi modifier ces tables, ex. ajouter une colonne à users)
local FRAMEWORK_SCHEMAS = {
    { enabled = function() return config.auth end, file = "schema/auth.sql" },
}

local function file_exists(path)
    local f = io.open(path, "r")
    if f then f:close() end
    return f ~= nil
end

-- Migrations : modifications des tables existantes (ALTER TABLE...), que le schéma ne
-- sait pas faire avec IF NOT EXISTS. Fichiers numérotés config.migrations_dir/001.sql,
-- 002.sql... ; la base retient le numéro de la dernière appliquée (PRAGMA user_version).
-- Chaque migration s'applique dans une transaction avec son numéro : tout ou rien.
-- (pas de BEGIN/COMMIT dans les fichiers de migration : le framework s'en charge)
local function migrate(conn)
    local version = 0
    for row in conn:nrows("PRAGMA user_version") do version = row.user_version end

    while true do
        local path = ("%s/%03d.sql"):format(config.migrations_dir, version + 1)
        if not file_exists(path) then break end
        local sql = "BEGIN;\n" .. read_file(path) .. "\nPRAGMA user_version = " .. (version + 1) .. ";\nCOMMIT;"
        if conn:exec(sql) ~= sqlite3.OK then
            local err = conn:errmsg()
            conn:exec("ROLLBACK")
            conn:close()
            error(path .. ": " .. err)
        end
        version = version + 1
        io.stderr:write(("migration %s appliquée\n"):format(path))
    end
end

-- Applique les schémas du framework, celui de l'application (config.schema_path), puis
-- les migrations de l'application. Appelée une seule fois, au démarrage du serveur
-- (init() dans app.lua)
function db.init()
    local conn = db.open()
    local function apply(path)
        if conn:exec(read_file(path)) ~= sqlite3.OK then
            local err = conn:errmsg(); conn:close()
            error(path .. ": " .. err)
        end
    end
    for _, schema in ipairs(FRAMEWORK_SCHEMAS) do
        if schema.enabled() then apply(LIB_DIR .. "/" .. schema.file) end
    end
    apply(config.schema_path)
    migrate(conn)
    conn:close()
end

return db
