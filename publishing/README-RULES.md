# JC TECH PRO — Dépôt central : gestion des README et validation finale

## Règle de gestion des README (applicable à tous les dépôts centraux)

1. **Propriété humaine exclusive.** Le `README.md` du dépôt central appartient
   aux mainteneurs humains. Aucun script, workflow ou automatisation ne doit
   le créer, le modifier, le renommer ou le supprimer.
2. **Création initiale unique et manuelle.** Si le README est absent, la
   publication **échoue immédiatement** avec un message explicite demandant
   une création manuelle unique. L'automatisation ne le crée jamais en repli.
3. **Empreinte surveillée.** Avant toute opération, l'automatisation relève
   le SHA du `README.md`. Après l'opération, elle relève à nouveau le SHA :
   **toute différence bloque et invalide la publication**.
4. **Arbre du dépôt restreint.** L'arbre de la branche par défaut ne peut
   contenir que les fichiers documentaires autorisés : `README.md` et le
   dossier d'outillage de publication `publishing/` (`apps.registry.json`,
   `publish-release.ps1`, `validate-central.ps1`, `README-RULES.md`, présents
   uniquement pour piloter les publications). Tout autre fichier committé
   (code source d'application, secret, clé, configuration de projet) fait
   échouer la validation.
   Les binaires de distribution ne vivent **que** dans les assets de releases.
5. **Mise à jour du README = décision humaine séparée**, via un commit
   dédié et explicite — jamais comme effet de bord d'une publication.

## Règle de validation finale (bloquante)

Une publication JC TECH PRO n'est déclarée réussie que si **toutes** les
vérifications suivantes passent. Le moindre échec arrête le processus,
annule la suite des opérations et interdit d'annoncer un succès :

1. Release publique (`draft=false`, `prerelease=false`).
2. Tag au format `<préfixe-appli>vMAJEUR.MINEUR.CORRECTIF` et présent.
3. Chaque asset : état `uploaded`, nom conforme au registre de l'application,
   taille égale au fichier local, SHA-256 égal à l'empreinte locale calculée.
4. URL stable de l'application : réponse finale HTTP 200 après redirections,
   taille cohérente avec l'asset publié.
5. Rétention : au plus 3 releases par préfixe d'application ; les autres
   préfixes ne sont jamais touchés.
6. Aucune référence à un dépôt source (URL `github.com/<propriétaire>/<dépôt>`
   autre que le dépôt central lui-même, mention de commit source, remote)
   dans le nom, les notes de release ou les métadonnées.
7. Arbre du dépôt central limité aux fichiers autorisés (`README.md` et
   `publishing/`) ; SHA du README inchangé pendant l'exécution.
8. Aucun secret, token, clé ou keystore dans les assets publiés
   (extensions et noms interdits : `.env`, `.jks`, `.keystore`, `.pem`, `.key`).

Toute publication qui échoue à l'un de ces contrôles doit être corrigée
**avant** toute nouvelle tentative de publication.
