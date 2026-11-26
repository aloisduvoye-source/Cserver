import { utilisateurConnecte, post } from "/js/api.js";

// Affiche le bloc « connecté » ou les liens vers connexion / inscription
async function afficher() {
    const user = await utilisateurConnecte();
    document.getElementById("connecte").hidden = !user;
    document.getElementById("anonyme").hidden = !!user;
    if (user) {
        document.getElementById("username").textContent = user.username;
    }
}

document.getElementById("logout").addEventListener("click", async () => {
    await post("/api/logout");
    afficher();
});

afficher();
