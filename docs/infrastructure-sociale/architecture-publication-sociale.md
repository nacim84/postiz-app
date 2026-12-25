# Architecture de référence — publication sociale

**Objectif nº 1 :** automatiser la production et la publication d’images, de vidéos et de carrousels, sans dupliquer les connecteurs sociaux. **MilBee décide et suit, OpenTV produit, Postiz planifie et publie.**

**Statut : architecture cible.** Les interfaces décrites ci-dessous existent dans les sources consultées. Le parcours commun, le déploiement effectif et les permissions du compte social restent à qualifier. Instagram est le premier réseau proposé pour la recette, pas un prérequis d’architecture.

## Schéma

![Architecture cible : l’équipe valide dans MilBee ; MilBee lance et suit la production OpenTV, récupère les médias, les transmet à Postiz, puis lit dans Postiz le résultat de la publication sur le réseau social.](./assets/publication-sociale.svg)

**Lecture :** OpenTV livre les fichiers privés à MilBee ; MilBee transmet une copie et programme le post dans Postiz après validation. Postiz publie sur le réseau social. Le statut remonte à MilBee par lecture de l’API Postiz, pas par un appel direct au réseau ni par un webhook supposé.

## Responsabilités et frontières

| Service | Ce qu’il pilote | Ce qu’il ne fait pas |
| --- | --- | --- |
| **MilBee — tour de contrôle** | Brief, choix du projet et du canal, validation éditoriale, transfert des médias, suivi et traitement des reprises. Le backend conserve les références reliant brief, jobs OpenTV, fichiers et publication Postiz. | Ne garde pas les jetons OAuth sociaux, ne pilote pas le navigateur et n’accède pas aux volumes des deux autres services. |
| **OpenTV — studio** | Génération, montage, rendu et stockage des livrables d’un projet. Fournit les jobs et fichiers via son API. | Ne publie pas sur les réseaux et n’expose pas les originaux au public. |
| **Postiz — distributeur** | Comptes connectés, OAuth social, stockage de la copie de publication, exécution à l’heure prévue et résultat pour chaque canal. | Ne génère pas les livrables du studio. MilBee ne duplique pas son planificateur. |

Le parcours automatisé est **déterministe et côté serveur**. REST est le chemin de production et de distribution de ce pilote. MCP peut aider à préparer un brief ou à découvrir les capacités d’OpenTV, mais ne donne ni accès aux projets ni droit de publier. Pas d’accès agentique en écriture dans le pilote.

## Parcours et contrat d’API

1. **Produire.** MilBee demande une production dans un projet autorisé via le [contrat REST OpenTV](./contrat-integration-opentv.md). Quand l’appel renvoie `202`, conserver `jobId` et `projectId`, puis lire `GET /api/jobs/:jobId?projectId=…` jusqu’à un état terminal. Pour un montage, `POST /api/projects/:id/canvases/:cid/stitch` retourne un `asset` dans le résultat réussi. Un livrable existant peut être sélectionné sans relancer de production. Une génération payante requiert une autorisation distincte de l’accord de publication.
2. **Valider.** Un opérateur autorisé confirme la version des fichiers, leur ordre, la légende, le canal et la date. MilBee enregistre la version approuvée et vérifie que les fichiers transférés correspondent à cette version, par exemple via une empreinte par fichier. Un changement des fichiers, de leur ordre ou des métadonnées validées impose une nouvelle validation. Une génération réussie ne déclenche jamais à elle seule une publication.
3. **Transférer.** MilBee télécharge chaque fichier depuis `GET /api/projects/:id/assets/file?path=…` avec la Basic Auth OpenTV et un chemin relatif issu du projet approuvé. Il le relaie, sans charger une vidéo entière en mémoire, vers `POST {postiz}/upload` en `multipart/form-data` (champ `file`). Il conserve chaque `{id, path}` Postiz. Il ne transmet à Postiz ni l’URL privée OpenTV ni ses identifiants. Le pilote utilise des livrables déjà conformes ; si un upload signale `processing`, attendre une disponibilité confirmée par `GET {postiz}/media/:id/status` avant programmation.
4. **Programmer.** MilBee résout un `integration.id` autorisé et actif avec `GET {postiz}/integrations`. Il appelle `POST {postiz}/posts` avec `type: "schedule"`, une `date` ISO 8601 en UTC, `shortLink: false`, `tags: []` et un seul canal par demande du pilote. Pour un visuel ou un Reel, mettre un média dans `posts[0].value[0].image` ; pour un carrousel, mettre les médias dans ce même tableau, dans l’ordre approuvé. Le champ s’appelle `image` même pour une vidéo. La légende est dans `value[0].content` ; `settings.__type` doit correspondre au fournisseur du canal (`instagram` ou `instagram-standalone`), avec `post_type: "post"` pour le pilote. Ne pas traiter une réponse vide comme un succès : le code Postiz retourne une liste de `{postId, integration}`.
5. **Suivre.** MilBee relit `GET {postiz}/posts?startDate=…&endDate=…` autour de l’heure de publication (en UTC, avec pagination si nécessaire) et retrouve le post par `postId`. `QUEUE` signifie « programmé », `PUBLISHED` signifie « publié », `ERROR` signale un échec et `DRAFT` reste un brouillon. Remonter le `releaseURL` lorsqu’il est disponible. Un post non retrouvé, ou resté en file au-delà de la fenêtre attendue, est à vérifier ; ce n’est ni un succès ni un échec confirmé.

`{postiz}` désigne la base API **incluant** `/public/v1`. Le guide Dokploy de la copie Postiz inspectée configure `NEXT_PUBLIC_BACKEND_URL` sous `https://<domaine-postiz>/api` ; la base vue par MilBee est donc `https://<domaine-postiz>/api/public/v1`. La clé API Postiz va dans `Authorization`, distincte du secret Basic Auth OpenTV. Confirmer le préfixe et les réponses contre l’image déployée avant activation.

### Accès des réseaux aux fichiers

Avec le stockage local du Compose Postiz, les fichiers téléversés sont persistés sur le volume `postiz-uploads` et servis sous `/uploads/`. Pour Instagram, la copie doit être récupérable par Meta via HTTPS **sans** session ni secret Postiz, au moment de la publication et pendant le traitement. Vérifier ce chemin depuis l’extérieur, avec un fichier synthétique, et conserver les copies tant qu’un post programmé ou en traitement les référence. `/uploads/` rend ces copies accessibles à qui possède leur URL : n’y envoyer que des médias validés pour diffusion, compte tenu de cette visibilité avant publication. Aucun bucket séparé pour le pilote ; si cette visibilité est inacceptable, bloquer la mise en service et qualifier un mode de livraison à accès temporaire côté Postiz. Ne jamais rendre le stockage OpenTV public pour résoudre ce problème.

## Reprises, droits et exploitation

- **Pas de doublon après timeout.** MilBee persiste une demande unique par version approuvée, canal et créneau, et réserve son envoi de manière atomique avant le `POST`. Il conserve la correspondance avec `postId` dès réception. Si la réponse est perdue ou le processus s’arrête pendant l’envoi, marquer la demande « à rapprocher » : relire Postiz dans la fenêtre prévue, comparer canal, date, médias et légende lorsque disponibles, puis demander une vérification opérateur si l’identification n’est pas certaine. Ne jamais recréer automatiquement le post depuis une issue inconnue ; le verrou local ne garantit pas une exécution unique distante. Appliquer le même principe à une relance de génération OpenTV dont l’issue est inconnue.
- **Réessais bornés.** Temporiser les lectures sur `429` et erreurs transitoires, avec un plafond et en respectant `Retry-After` s’il est fourni. Reprendre le transfert depuis les médias déjà enregistrés ; un timeout d’upload peut laisser une copie orpheline, mais ne doit pas créer un post. Ne pas réessayer automatiquement un rejet de validation ou de permissions.
- **Accès pilote.** OpenTV sur Dokploy est mono-utilisateur avec Basic Auth transversale. Réserver l’instance au périmètre pilote et contrôler côté MilBee la correspondance organisation → projet OpenTV → intégration Postiz. Vérifier l’isolation avant d’ouvrir à un autre tenant ; ni la clé d’instance ni une liste d’outils ne fournissent des droits par projet. Utiliser une organisation Postiz dédiée au pilote. Configurer les destinations HTTPS côté serveur, pas via le brief ou le modèle.
- **Secrets et déploiement.** Garder Basic Auth OpenTV et clé API Postiz dans les secrets serveur MilBee et les identifiants Meta dans Postiz. Aucun secret ni contenu éditorial dans les logs ; journaliser identifiants techniques, états, dates et erreurs normalisées. Les trois services gardent leurs propres volumes. Suivre leurs guides Dokploy, fixer les versions testées, sauvegarder les projets OpenTV, la base et les médias Postiz, ainsi que l’état des demandes MilBee. Ne pas exposer les bases, Redis ou Temporal publiquement.
- **Gouvernance sociale.** Connecter dans Postiz un compte Instagram professionnel de la marque, avec une personne responsable et un accès administrateur de secours. La version auto-hébergée ne dispense pas de configurer l’application Meta, son callback et les permissions requises pour le mode choisi (Facebook Business ou Instagram Standalone). Recetter avec un compte habilité avant toute ouverture ; garder la revue et les autorisations Meta comme prérequis lorsqu’elles s’appliquent.

## Recette du premier périmètre

- [ ] Identifier le périmètre pilote : organisation MilBee, projet ou instance OpenTV, organisation et canal Postiz, compte social de test. Vérifier que les versions déployées répondent aux routes ci-dessus et que `/uploads/` est accessible de l’extérieur sans exposer OpenTV.
- [ ] Programmer une image, un Reel MP4 vertical et un carrousel d’images synthétiques ; vérifier l’ordre, la légende, l’heure, l’état `PUBLISHED` et le lien quand il existe. Ces trois formats définissent le périmètre ; médias mixtes, stories et autres réseaux ne sont pas inclus dans le pilote.
- [ ] Simuler le refus éditorial, un média non conforme, une autorisation expirée et une réponse `POST /posts` perdue. Vérifier qu’aucun post n’est soumis sans accord, qu’un échec s’affiche correctement et qu’un timeout ne déclenche pas de doublon, y compris après redémarrage de MilBee.
- [ ] Vérifier qu’une autre organisation ne peut ni lire les livrables ni sélectionner le canal pilote ; vérifier que les sauvegardes permettent de retrouver les correspondances après restauration.

## Sources et maintenance

- **OpenTV** — [Guide Dokploy](./deployment-opentv-dokploy.md), [contrat REST/MCP](./contrat-integration-opentv.md), [routes des fichiers et jobs](https://github.com/nexu-io/opentv/blob/090489019c0a/server/index.ts). Révision consultée : `090489019c0a`.
- **MilBee** — [Architecture et garde-fous du plan MCP, §7 pour OpenTV](https://github.com/nacim84/milbee/blob/d60c9a961292ffc0ce82fc2d5af92b81fe74295d/.docs/plans_features/plan_integrations_mcp_generiques_2026_12_20.md#7-cas-opentv-et-articulation-avec-les-plans-existants). Le connecteur de publication décrit ici est un travail à réaliser, pas une capacité déclarée de ce plan.
- **Postiz** — `postiz-app/docker-compose.dokploy.yml` et `postiz-app/docs/dokploy.md` (commit local `7abc881704fc`), [contrôleur de l’API publique à la révision amont correspondante](https://github.com/gitroomhq/postiz-app/blob/326cae9e8efc97794a8d75a42301b92425e0de50/apps/backend/src/public-api/routes/v1/public.integrations.controller.ts), [API officielle](https://docs.postiz.com/public-api), [upload](https://docs.postiz.com/public-api/uploads/upload-file), [lecture des posts](https://docs.postiz.com/public-api/posts) et [configuration Instagram](https://docs.postiz.com/providers/instagram). La révision consultée ne garantit pas la version de l’image déployée.
- **Schéma** — [source Archify](./assets/publication-sociale.archify.json). Pour régénérer depuis la racine du dépôt (`ARCHIFY_DIR` = dossier du skill installé) :

  ```bash
  node "$ARCHIFY_DIR/bin/archify.mjs" finalize architecture \
    docs/infrastructure-sociale/assets/publication-sociale.archify.json .archify/publication-sociale.html --quality showcase
  svg=".archify/publication-sociale-export-$(date +%Y%m%d-%H%M%S).svg"
  node "$ARCHIFY_DIR/bin/export-svg.mjs" .archify/publication-sociale.html "$svg" auto
  perl -pi -e 's/[\t ]+$//' "$svg"
  cp "$svg" docs/infrastructure-sociale/assets/publication-sociale.svg
  ```

  Relire le nouveau SVG avant de remplacer celui de ce document. L’exporteur n’écrase pas une sortie existante.
