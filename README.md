# JC TECH PRO - Dépôt central des distributions signées

Releases publiques des applications JC TECH PRO (distributions signées uniquement : APK Android et archives web — aucun code source, aucun secret).

## Convention multi-applications

- Un préfixe de tag par application : `jc-pdf-pro-vX.X.X`, etc.
- Assets nommés par application (`<APP>-latest.apk` pour les APK ; archives web versionnées pour les sites).
- Conservation automatique des **3 dernières releases par application** (tags préfixés).
- Chaque application expose son URL stable via son site (ex. JC PDF PRO : https://pdf.jctechpro.tech/downloads/JC-PDF-PRO-latest.apk, épinglée sur son tag courant).
- Outillage de publication universel : dossier `publishing/` (registre, publication, validation). Le présent README est maintenu manuellement et n'est jamais modifié par l'automatisation (voir publishing/README-RULES.md).
