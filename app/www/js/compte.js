import { utilisateurConnecte, brancherFormulaire, post } from "/js/api.js";

const statut = document.getElementById("statut");

// Affiche le bloc « connecté » ou les formulaires selon /api/me
async function afficher() {
    const user = await utilisateurConnecte();
    document.getElementById("connecte").hidden = !user;
    document.getElementById("anonyme").hidden = !!user;
    if (user) {
        document.getElementById("username").textContent = user.username;
    }
}

brancherFormulaire(document.getElementById("login"), "/api/login", statut, afficher);
brancherFormulaire(document.getElementById("register"), "/api/register", statut, afficher);

document.getElementById("logout").addEventListener("click", async () => {
    await post("/api/logout");
    statut.textContent = "";
    afficher();
});

afficher();
