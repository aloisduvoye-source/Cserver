-- Schéma de la base, exécuté à l'ouverture de la connexion (lib/db.lua).
-- Chaque instruction doit pouvoir être rejouée sans effet : IF NOT EXISTS.

CREATE TABLE IF NOT EXISTS messages (
    id    INTEGER PRIMARY KEY AUTOINCREMENT,
    nom   TEXT NOT NULL,
    texte TEXT NOT NULL,
    date  TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
);
