// Fonctions communes aux pages qui parlent à l'API.
// Chargé comme module : import { ... } from "/js/api.js";

// Utilisateur connecté ({ username }) ou null
export async function utilisateurConnecte() {
    const res = await fetch("/api/me");
    return res.ok ? res.json() : null;
}

// Pour les pages réservées aux visiteurs (connexion, inscription) : si on est déjà
// connecté, on part directement vers url
export async function redirigerSiConnecte(url) {
    if (await utilisateurConnecte()) location.replace(url);
}

// POST simple, sans corps ou avec un corps déjà préparé
export function post(url, body) {
    return fetch(url, { method: "POST", body });
}

// Envoie form à url en POST à chaque validation.
// Succès : vide le formulaire et le message d'erreur, puis appelle apresSucces(réponse).
// Échec : affiche le texte renvoyé par le serveur dans l'élément statut.
export function brancherFormulaire(form, url, statut, apresSucces) {
    form.addEventListener("submit", async (event) => {
        event.preventDefault();
        const res = await post(url, new URLSearchParams(new FormData(form)));
        if (res.ok) {
            form.reset();
            statut.textContent = "";
            apresSucces?.(res);
        } else {
            statut.textContent = await res.text();
        }
    });
}
