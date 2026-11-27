import { utilisateurConnecte, post } from "/js/api.js";

async function afficher(recharger = false) {
    const user = await utilisateurConnecte(recharger);
    document.getElementById("connecte").hidden = !user;
    document.getElementById("anonyme").hidden = !!user;
    if (user) {
        document.getElementById("username").textContent = user.username;
    }
}

document.getElementById("logout").addEventListener("click", async () => {
    await post("/api/logout");
    afficher(true);
});

afficher();
