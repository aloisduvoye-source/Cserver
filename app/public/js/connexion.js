import { brancherFormulaire, redirigerSiConnecte } from "/js/api.js";

redirigerSiConnecte("/compte");

brancherFormulaire(document.getElementById("login"), "/api/login",
    document.getElementById("statut"), () => location.assign("/compte"));
