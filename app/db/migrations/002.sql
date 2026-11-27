-- 002 : image de profil. Nom du fichier dans upload_dir/avatars/ (nom aléatoire donné par
-- lib/upload.lua, voir app/routes/avatars.lua), NULL si le compte n'en a pas.
ALTER TABLE users ADD COLUMN avatar TEXT;
