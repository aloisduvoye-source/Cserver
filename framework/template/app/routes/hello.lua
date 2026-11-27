-- Route d'exemple : GET /api/hello et GET /api/hello/:nom
-- Mode d'emploi du routeur (req.form, req.params, req:user(), formats de retour...) :
-- voir le début de framework/lib/router.lua
local hello = {}

function hello.get(req)
    -- Avec auth = true dans config.lua, req:user() donnerait l'utilisateur connecté
    local nom = req.params.nom or "visiteur"
    return { message = "bonjour " .. nom }
end

hello.routes = {
    ["/api/hello"] = { GET = hello.get },
    ["/api/hello/:nom"] = { GET = hello.get },
}

return hello
