import { brancherFormulaire, redirigerSiConnecte } from "/js/api.js";

redirigerSiConnecte("/compte");

// L'inscription connecte directement : on part sur la page du compte
brancherFormulaire(document.getElementById("register"), "/api/register",
    document.getElementById("statut"), () => location.assign("/compte"));
