-- Accès à la base SQLite
local sqlite3 = require("lsqlite3")

local db = {}

db.DONE = sqlite3.DONE

function db.open()
    local conn = sqlite3.open("data.db")
    -- En premier : attend jusqu'à 2 s si un autre processus utilise la base
    conn:busy_timeout(2000)
    conn:exec([[
        CREATE TABLE IF NOT EXISTS messages (
            id    INTEGER PRIMARY KEY AUTOINCREMENT,
            nom   TEXT NOT NULL,
            texte TEXT NOT NULL,
            date  TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
        )
    ]])
    return conn
end

return db
