import { utilisateurConnecte } from "/js/api.js";

const reduireAnimations = matchMedia("(prefers-reduced-motion: reduce)").matches;
const attendre = (ms) => new Promise((r) => setTimeout(r, reduireAnimations ? 0 : ms));

const racine = document.documentElement;

// ---------- Apparition au défilement et compteurs ----------
// Les chiffres viennent de /api/stats ; la requête part tout de suite, les compteurs
// s'animent quand leur bloc devient visible
const statsPromesse = fetch("/api/stats").then((res) => res.json()).catch(() => null);

async function animerStats(zone) {
    const stats = await statsPromesse;
    for (const el of zone.querySelectorAll("[data-stat]")) {
        const valeur = stats?.[el.dataset.stat];
        if (typeof valeur !== "number") { el.textContent = "–"; continue; }
        animerCompteur(el, valeur);
    }
}

function animerCompteur(el, cible) {
    if (reduireAnimations || cible === 0) { el.textContent = cible; return; }
    const debut = performance.now();
    const duree = 1200;
    function image(t) {
        const p = Math.min(Math.max((t - debut) / duree, 0), 1);
        el.textContent = Math.round(cible * (1 - Math.pow(1 - p, 3)));
        if (p < 1) requestAnimationFrame(image);
    }
    requestAnimationFrame(image);
}

const observateur = new IntersectionObserver((entrees) => {
    for (const entree of entrees) {
        if (!entree.isIntersecting) continue;
        entree.target.classList.add("visible");
        animerStats(entree.target);
        observateur.unobserve(entree.target);
    }
}, { threshold: 0.15 });
// Les blocs déjà à l'écran au chargement s'affichent tout de suite (pas de clignotement) ;
// les autres sont cachés (classe .js) puis apparaissent au défilement
for (const el of document.querySelectorAll(".reveler")) {
    if (el.getBoundingClientRect().top < innerHeight) {
        el.classList.add("visible");
        animerStats(el);
    } else {
        observateur.observe(el);
    }
}
racine.classList.add("js");

// ---------- Terminal qui s'écrit tout seul ----------
// Chaque ligne : liste de [classe, texte] ; les lignes « invite » sont tapées lettre par lettre
const lignes = [
    [["t-invite", "$ "], ["", "make run"]],
    [["t-discret", "gcc -Wall -Wextra -O2 -o server framework/src/server.c -llua5.4"]],
    [["t-ok", "listening on 127.0.0.1:8080"]],
    [["", "GET / "], ["t-ok", "200"]],
    [["", "GET /api/messages "], ["t-ok", "200"]],
    [["t-invite", "$ "], ["", "make test"]],
    [["t-discret", "== fichiers statiques … == journal du serveur"]],
    [["t-ok", "102 réussis, 0 échoués"]],
];

async function ecrireTerminal() {
    const zone = document.getElementById("terminal-texte");
    const curseur = document.createElement("span");
    curseur.className = "curseur";
    curseur.textContent = " ";
    zone.append(curseur);

    for (const ligne of lignes) {
        const tapee = ligne[0][0] === "t-invite";
        for (const [classe, texte] of ligne) {
            const span = document.createElement("span");
            if (classe) span.className = classe;
            zone.insertBefore(span, curseur);
            if (tapee && classe !== "t-invite") {
                for (const lettre of texte) {
                    span.textContent += lettre;
                    await attendre(55);
                }
            } else {
                span.textContent = texte;
            }
        }
        zone.insertBefore(document.createTextNode("\n"), curseur);
        await attendre(tapee ? 350 : 220);
    }
}
ecrireTerminal();

// ---------- Session : carte « En direct » (le bouton de la barre est géré par commun.js) ----------
async function afficherSession() {
    const user = await utilisateurConnecte();
    const valeur = document.getElementById("direct-session");
    const detail = document.getElementById("direct-session-detail");
    if (user) {
        valeur.textContent = `Connecté : ${user.username}`;
        detail.textContent = "Cookie de session HttpOnly, invisible pour ce script.";
    } else {
        valeur.textContent = "Visiteur anonyme";
        detail.textContent = "Créez un compte pour signer le livre d'or.";
    }
}

// ---------- Livre d'or et en-têtes reçus ----------
const ENTETES = ["content-security-policy", "x-content-type-options", "x-frame-options", "referrer-policy"];

function afficherEntetes(res) {
    const liste = document.getElementById("direct-entetes");
    liste.replaceChildren();
    for (const nom of ENTETES) {
        const li = document.createElement("li");
        const valeur = res.headers.get(nom);
        li.textContent = valeur ? `${nom}: ${valeur}` : `${nom} absent`;
        if (!valeur) li.classList.add("absent");
        liste.append(li);
    }
}

function afficherMessages(messages) {
    // La liste est limitée à 100 : le total exact vient de /api/stats
    document.getElementById("direct-total").textContent = messages.length >= 100 ? "100+" : messages.length;
    const liste = document.getElementById("direct-messages");
    liste.replaceChildren();
    for (const m of messages.slice(0, 3)) {
        const li = document.createElement("li");
        const auteur = document.createElement("strong");
        auteur.textContent = m.nom;
        const texte = document.createElement("span");
        // textContent : un message contenant du HTML s'affiche tel quel, sans être exécuté
        texte.textContent = ` — ${m.message.length > 80 ? m.message.slice(0, 80) + "…" : m.message}`;
        li.append(auteur, texte);
        liste.append(li);
    }
    if (messages.length === 0) {
        const li = document.createElement("li");
        li.textContent = "Pas encore de message : soyez le premier.";
        liste.append(li);
    }
}

async function chargerDirect() {
    const res = await fetch("/api/messages");
    afficherEntetes(res);
    afficherMessages(await res.json());
    const stats = await statsPromesse;
    if (stats) document.getElementById("direct-total").textContent = stats.messages;
}

// ---------- Trajet d'une requête ----------
const etapes = [...document.querySelectorAll("#etapes li")];
const bouton = document.getElementById("envoyer");
const resultat = document.getElementById("trajet-resultat");

bouton.addEventListener("click", async () => {
    bouton.disabled = true;
    resultat.classList.remove("succes");
    resultat.textContent = "Requête en cours…";
    etapes.forEach((li) => li.classList.remove("actif", "fait"));

    const debut = performance.now();
    let fin = debut;
    const requete = fetch("/api/messages", { cache: "no-store" }).then((res) => {
        fin = performance.now();
        return res;
    });

    // Les étapes s'allument au rythme d'une animation : la vraie requête est bien plus rapide
    for (const li of etapes) {
        li.classList.add("actif");
        await attendre(260);
        li.classList.replace("actif", "fait");
    }

    try {
        const res = await requete;
        const messages = await res.json();
        afficherEntetes(res);
        afficherMessages(messages);
        resultat.classList.add("succes");
        resultat.textContent = `${res.status} ${res.statusText} · ${messages.length} messages · réponse en ${(fin - debut).toFixed(1)} ms`;
    } catch {
        resultat.textContent = "Le serveur n'a pas répondu.";
    }
    bouton.disabled = false;
});

afficherSession();
chargerDirect();
