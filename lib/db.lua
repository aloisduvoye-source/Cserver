-- Accès à la base SQLite
local sqlite3 = require("lsqlite3")

local db = {}

db.DONE = sqlite3.DONE
db.CONSTRAINT = sqlite3.CONSTRAINT   -- violation de contrainte (ex. UNIQUE)

local DB_PATH = "db/data.db"
local SCHEMA_PATH = "db/schema.sql"

local function read_file(path)
    local f = assert(io.open(path, "r"))
    local content = f:read("a")
    f:close()
    return content
end

function db.open()
    local conn = assert(sqlite3.open(DB_PATH))
    -- Attend jusqu'à 2 s si un autre processus utilise la base
    conn:busy_timeout(2000)
    return conn
end

---------------------------------------------------------------------------
-- Requêtes en une ligne. Toutes utilisent des requêtes préparées : les
-- valeurs passées après le SQL ne sont jamais collées dans la requête.
-- La connexion est ouverte au premier appel et fermée par le routeur à la
-- fin de la requête HTTP (db.close()).
---------------------------------------------------------------------------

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

-- Applique schema.sql. Appelée une seule fois, au démarrage du serveur (init() dans app.lua)
function db.init()
    local conn = db.open()
    if conn:exec(read_file(SCHEMA_PATH)) ~= sqlite3.OK then
        local err = conn:errmsg(); conn:close()
        error("schema.sql: " .. err)
    end
    conn:close()
end

return db
