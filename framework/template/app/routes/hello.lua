-- Route d'exemple : GET /api/hello et GET /api/hello/:nom
-- Mode d'emploi du routeur (req.form, req.params, req:user(), formats de retour...) :
-- voir le début de framework/lib/router.lua
local hello = {}

function hello.get(req)
    local user = req:user()
    local nom = req.params.nom or (user and user.username) or "visiteur"
    return { message = "bonjour " .. nom }
end

hello.routes = {
    ["/api/hello"] = { GET = hello.get },
    ["/api/hello/:nom"] = { GET = hello.get },
}

return hello
