import { utilisateurConnecte, post, supprimer } from "/js/api.js";

const AVATAR_MAX = 2 * 1024 * 1024;   // le serveur le vérifie aussi (413)

const formAvatar = document.getElementById("form-avatar");
const statutAvatar = document.getElementById("statut-avatar");
const retirer = document.getElementById("retirer-avatar");

async function afficher(recharger = false) {
    const user = await utilisateurConnecte(recharger);
    document.getElementById("connecte").hidden = !user;
    document.getElementById("anonyme").hidden = !!user;
    if (user) {
        document.getElementById("username").textContent = user.username;
        const image = document.getElementById("avatar");
        image.hidden = !user.avatar;
        retirer.hidden = !user.avatar;
        if (user.avatar) image.src = user.avatar;
    }
}

formAvatar.addEventListener("submit", async (event) => {
    event.preventDefault();
    const fichier = formAvatar.avatar.files[0];
    // Avant l'envoi : inutile de transférer 10 Mo pour se voir répondre 413
    if (fichier.size > AVATAR_MAX) {
        statutAvatar.textContent = "image trop grosse (2 Mo au plus)";
        return;
    }
    // FormData tel quel : le navigateur l'envoie en multipart/form-data, fichier compris
    const res = await post("/api/me/avatar", new FormData(formAvatar));
    statutAvatar.textContent = res.ok ? "" : await res.text();
    if (res.ok) {
        formAvatar.reset();
        afficher(true);
    }
});

retirer.addEventListener("click", async () => {
    const res = await supprimer("/api/me/avatar");
    statutAvatar.textContent = res.ok ? "" : await res.text();
    afficher(true);
});

document.getElementById("logout").addEventListener("click", async () => {
    await post("/api/logout");
    afficher(true);
});

afficher();
