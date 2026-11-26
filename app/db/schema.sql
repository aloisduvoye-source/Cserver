-- Schéma de l'application, exécuté une fois au démarrage du serveur (db.init() dans
-- framework/lib/db.lua), après les tables du framework (comptes, sessions : voir
-- framework/lib/schema/). Chaque instruction doit pouvoir être rejouée sans effet : IF NOT EXISTS.

CREATE TABLE IF NOT EXISTS messages (
    id    INTEGER PRIMARY KEY AUTOINCREMENT,
    nom   TEXT NOT NULL,            -- nom d'utilisateur de l'auteur
    texte TEXT NOT NULL,
    date  TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
);
