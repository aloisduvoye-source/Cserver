// Documentation du framework : textes de framework/DOC.md et code de framework/lib/, assemblés
// par GET /api/doc. Les descriptions et le code arrivent déjà en HTML, échappé par le serveur.
const sommaire = document.getElementById("sommaire");
const contenu = document.getElementById("contenu");

function element(tag, attributs = {}, ...enfants) {
    const el = document.createElement(tag);
    for (const [nom, valeur] of Object.entries(attributs)) el.setAttribute(nom, valeur);
    el.append(...enfants);
    return el;
}

function html(tag, code, attributs = {}) {
    const el = element(tag, attributs);
    el.innerHTML = code;
    return el;
}

function lien(id, texte) {
    return element("a", { href: `#${id}` }, texte);
}

// Menu : modules, leurs fonctions et sections ; les fonctions internes repliées
function menu(modules) {
    const liste = element("ul");
    for (const m of modules) {
        const publiques = element("ul");
        const internes = element("ul");
        for (const s of m.sections) {
            (s.kind === "interne" ? internes : publiques).append(element("li", {}, lien(s.id, s.short)));
        }
        const item = element("li", {}, lien(m.id, m.name));
        if (m.tag) item.append(" ", element("small", {}, m.tag));
        if (publiques.children.length) item.append(publiques);
        if (internes.children.length) {
            item.append(element("details", {}, element("summary", {}, `internes (${internes.children.length})`), internes));
        }
        liste.append(item);
    }
    return liste;
}

function section(m, s) {
    const titre = s.kind === "texte" ? element("h3", {}, s.title) : element("h3", {}, element("code", {}, s.title));
    if (s.kind === "interne") titre.append(" ", element("small", {}, "interne"));
    const article = element("article", { id: s.id }, titre);
    if (s.line) article.append(element("p", { class: "fichier" }, `${m.file}, ligne ${s.line}`));
    if (s.description) article.append(html("div", s.description));
    else if (s.code) article.append(element("p", {}, element("em", {}, "Pas encore décrite dans framework/DOC.md.")));
    if (s.code) article.append(element("pre", {}, html("code", s.code)));
    return article;
}

function module(m) {
    const titre = element("h2", {}, m.name);
    if (m.tag) titre.append(" ", element("small", {}, m.tag));
    const bloc = element("section", { id: m.id }, titre);
    if (m.file) bloc.append(element("p", { class: "fichier" }, m.file));
    bloc.append(html("div", m.description));
    for (const s of m.sections) bloc.append(section(m, s));
    if (m.code) bloc.append(element("pre", {}, html("code", m.code)));
    return bloc;
}

const res = await fetch("/api/doc");
if (res.ok) {
    const doc = await res.json();
    // Replié sur un petit écran, où il passe au-dessus du contenu
    const boite = element("details", {}, element("summary", {}, "Sommaire"), menu(doc.modules));
    boite.open = matchMedia("(min-width: 50rem)").matches;
    sommaire.replaceChildren(boite);
    contenu.replaceChildren(html("div", doc.intro), ...doc.modules.map(module));
    // Le contenu arrive après le chargement : l'ancre de l'adresse (#db.query) n'a pas encore été suivie
    if (location.hash) document.getElementById(decodeURIComponent(location.hash.slice(1)))?.scrollIntoView();
} else {
    contenu.textContent = await res.text();
}
