# Contrat d’intégration OpenTV

**Statut :** contrat pratique pour l’instance mono-utilisateur déployée avec Dokploy.  
**Déploiement concerné :** branche `main`, fichier `docker-compose.vps.yml`.  
**Public :** MilBee et tout autre service, agent ou client souhaitant utiliser OpenTV.

Ce document décrit les voies d’intégration qui existent aujourd’hui et les règles à respecter. Il ne transforme pas les routes non documentées en API stable : la version renvoyée par `/api/health` doit être vérifiée et les intégrations doivent être testées après une mise à jour d’OpenTV.

Pour le parcours de production et de distribution via MilBee et Postiz, voir l’[architecture de référence de la publication sociale](./architecture-publication-sociale.md).

## 1. Modèle du service

- OpenTV est un service applicatif unique. Il n’expose pas de base PostgreSQL/MySQL ; projets, canevas, médias et configuration sont persistés sur disque dans les volumes Docker.
- Les opérations modifient **la même instance et les mêmes projets**. L’accès est mono-utilisateur, pas un tenant ni un compte technique isolé par intégration.
- Le navigateur et l’API utilisent le serveur OpenTV. Traefik est un proxy externe à OpenTV : il termine TLS et applique la Basic Auth publique.
- Les volumes `opentv-projects`, `opentv-config` et `opentv-runtime` appartiennent à OpenTV. Ils ne constituent pas une API d’intégration.

## 2. Modes de consommation pris en charge

| Mode | Usage prévu | Accès | Recommandation |
|---|---|---|---|
| Interface web | Utilisation humaine du Studio | Navigateur → domaine HTTPS → Traefik | Pour les utilisateurs humains |
| API REST HTTP | Automatisation et intégration service-à-service | Backend consommateur → `https://<domaine>/api/...` + Basic Auth | **Choix recommandé pour MilBee** quand l’appel est déterministe |
| MCP Streamable HTTP | Agent qui découvre et appelle les outils OpenTV | Client MCP → `https://<domaine>/mcp` + Basic Auth au proxy | Pour les agents compatibles MCP |
| Tunnel SSH | Accès privé depuis un poste ou client d’administration | Navigateur/client → `localhost:41730` → tunnel SSH → loopback VPS | Pour le diagnostic et l’accès privé ponctuel |
| Réseau Docker partagé | Appel privé entre conteneurs Dokploy | Réseau `dokploy-network` → port `41730` | Possible, mais accès privilégié et pas une frontière d’authentification |
| MCP stdio | Processus MCP local démarré par un hôte | Processus local, via stdin/stdout | **Ne connecte pas** un client à l’instance Dokploy distante |

Un consommateur ne doit pas tenter de piloter le navigateur ou d’automatiser des clics UI à la place d’une API disponible.

## 3. Authentification et réseau

### 3.1 Domaine public

Le chemin public passe par Traefik :

```text
https://<OPENTV_DOMAIN>/...
```

Traefik exige l’utilisateur/mot de passe Basic Auth définis dans Dokploy. Un client serveur doit conserver ces secrets dans son gestionnaire de secrets ou son environnement serveur et envoyer l’en-tête HTTP `Authorization: Basic …` (par exemple avec `curl -u`). Toute connexion publique doit utiliser HTTPS.

Exemple de contrôle de disponibilité :

```bash
curl --fail --user "$OPENTV_USER:$OPENTV_PASSWORD" \
  https://studio.example.com/api/health
```

Dans le déploiement Dokploy, ne pas compter sur `X-OpenTV-Token` ou un Bearer token OpenTV : ces tokens sont liés au mode sidecar desktop et ne remplacent pas la Basic Auth Traefik de cette instance.

### 3.2 Secrets côté consommateur

Le consommateur DOIT :

- appeler OpenTV depuis son backend ou un worker de confiance ;
- injecter le secret au runtime, jamais le committer ;
- ne jamais inclure le secret dans le bundle web, une URL, une télémétrie, un log ou un message d’erreur ;
- limiter les personnes/services pouvant lire ce secret ;
- renouveler le hash et le mot de passe si le secret est exposé.

La Basic Auth est commune à l’instance et donne accès aux fonctionnalités de l’utilisateur unique. Elle ne fournit ni scopes par route, ni isolation par projet, ni journal d’identité propre à MilBee. Ne pas la présenter comme une clé limitée à une opération.

### 3.3 Politique d’origine et appels navigateur

Les écritures sont vérifiées par le serveur. En mode Dokploy, les requêtes sans en-tête `Origin` (typique d’un appel backend-à-backend) sont permises après passage du proxy, et l’origine navigateur configurée est acceptée. Une origine cross-site arbitraire ne l’est pas.

Par conséquent, MilBee NE DOIT PAS transmettre le secret Basic Auth à son frontend pour faire des appels cross-origin. Un frontend peut appeler son propre backend, qui relaie l’appel à OpenTV. Ne pas supposer qu’un CORS permissif est activé.

### 3.4 Tunnel SSH

Le Compose publie `41730` uniquement sur `127.0.0.1` du VPS. Depuis le poste client :

```bash
ssh -N -L 41730:127.0.0.1:41730 <utilisateur-ssh>@<adresse-vps>
```

Puis ouvrir `http://localhost:41730` ou utiliser ce préfixe pour REST/MCP. Le tunnel évite l’exposition du port sur Internet et l’origine locale est autorisée par le mode Dokploy.

**Important :** le tunnel arrive directement au conteneur et contourne les middlewares Basic Auth de Traefik. La sécurité de cet accès dépend des comptes/clés SSH autorisés et de la confidentialité du poste client. Ne pas ouvrir le port `41730` sur une interface publique.

### 3.5 Réseau Docker interne

Un conteneur relié à `dokploy-network` peut, si la résolution DNS/service Dokploy le permet, appeler le port interne `41730` sans traverser Traefik. Le nom DNS réel dépend du nom de service/stack Dokploy ; il doit être vérifié dans l’environnement déployé.

Ce chemin contourne lui aussi la Basic Auth Traefik et n’a pas de TLS entre conteneurs par défaut. Ne l’utiliser que si les deux services et le réseau sont de confiance. Pour une intégration moins couplée, utiliser le domaine HTTPS et les identifiants Basic Auth côté serveur.

## 4. Contrat REST

### 4.1 Base et formats

- Base recommandée : `https://<domaine>/api`.
- Les mêmes handlers sont aussi montés sous le préfixe produit `/api/opentv` dans le serveur actuel. Les nouveaux consommateurs devraient utiliser `/api`, sauf besoin documenté d’un montage produit.
- Les routes de lecture utilisent GET/HEAD ; les routes qui modifient des données utilisent la méthode publiée par la route.
- Pour un corps JSON : `Content-Type: application/json` et JSON valide.
- Les routes d’upload attendent leurs formats explicitement prévus : généralement `multipart/form-data` pour l’UI/imports, ou un type binaire/média pour certains uploads. Ne pas envoyer un corps JSON générique à un endpoint de fichier.
- Conserver les codes HTTP ; un 2xx ne signifie pas toujours que le travail asynchrone est terminé.

Un `415 Unsupported Content-Type` signifie que le type du corps n’est pas permis pour cette route. Un `403 Forbidden request source` indique généralement une origine ou une source non autorisée. Un `401` peut venir de Traefik (Basic Auth manquante/incorrecte) ou d’une protection propre à un autre mode d’exécution.

### 4.2 Surface fonctionnelle documentée

Les routes principales comprennent :

- santé/version : `GET /api/health` ;
- projets : `GET/POST /api/projects`, lecture/mise à jour/suppression d’un projet, lien à un dossier, import ZIP, création depuis un template ;
- canevas : liste, lecture, création, mise à jour, duplication, suppression ;
- médias/assets : liste, upload, copie, suppression, lecture/téléchargement avec prise en charge des plages sur les fichiers ;
- exécution : lancement de canevas/nœud, stitch/export et revue ;
- jobs : état, résultat, téléchargement et annulation ;
- modèles/fournisseurs : catalogue, estimation, configuration et test de fournisseurs ;
- agents : sessions et messages ;
- événements : `GET /api/events` (SSE) pour les mises à jour et progressions ;
- skills/playbooks : `GET /api/skills` pour parcourir le catalogue des skills disponibles ; en mode hosted, les skills personnalisés et les opérations locales d’installation/import ne sont pas un mécanisme d’intégration pris en charge.
- MCP : `GET /api/mcp/config` pour les informations de configuration du produit.

La liste des exemples et chemins à jour est maintenue dans [`PRODUCT_SPEC.md`](https://github.com/nexu-io/opentv/blob/090489019c0a/docs/PRODUCT_SPEC.md), section « HTTP API & MCP Surface ». Les routes de paramètres, fournisseur, agent ou compte peuvent avoir des effets sensibles ; un consommateur ne doit appeler que celles dont il a besoin.

### 4.3 Opérations longues et jobs

L’import/export, les uploads, l’exécution de canevas/nœud, le stitch et certains messages d’agent peuvent répondre `202 Accepted` avec `{ jobId, job }`.

Le client DOIT alors :

1. conserver le `jobId` et, s’il est fourni, `job.projectId` ;
2. interroger `GET /api/jobs/:jobId?projectId=:id` avec le `projectId` renvoyé (notamment pour un import) ;
3. attendre l’état terminal avant d’annoncer la réussite ;
4. lire `result` seulement une fois le job terminé ;
5. pour un export, télécharger `result.downloadUrl` dans la même session d’accès autorisée ;
6. utiliser `POST /api/jobs/:jobId/cancel` seulement si l’opération peut être annulée et si l’utilisateur le demande.

Les appels qui acceptent `?wait=1` peuvent attendre le résultat, mais le consommateur doit gérer timeout, déconnexion et répétition sans supposer que le travail précédent a échoué. Ne pas relancer aveuglément une génération après un timeout : vérifier d’abord le job correspondant.

### 4.4 Exécution de workflow

Pour `POST /api/projects/:id/canvases/:cid/run`, le client doit fournir une portée non ambiguë : soit des `nodeIds` non vides et uniques, soit `all: true`. Un scope absent, vide ou ambigu est rejeté. Une exécution peut déclencher des appels fournisseurs payants et produire des fichiers persistants ; obtenir l’accord utilisateur et vérifier le coût avant de la déclencher.

### 4.5 Reprises et idempotence

Ne pas supposer qu’une mutation est idempotente. Une répétition de POST peut créer un autre projet, lancer un autre job ou facturer une autre génération. Avant de retenter une requête dont la réponse a été perdue, rechercher le résultat/job ou vérifier l’état du projet. Le contrat actuel ne promet pas de clé générique `Idempotency-Key`.

## 5. Contrat MCP Streamable HTTP

- Endpoint : `https://<domaine>/mcp` (ou `http://localhost:41730/mcp` dans le tunnel SSH).
- Transport : MCP Streamable HTTP, JSON-RPC 2.0. Ce n’est pas une API REST de remplacement.
- Authentification sur l’accès public : Basic Auth Traefik. Le client MCP doit permettre des en-têtes HTTP statiques compatibles avec cette Basic Auth. Ne pas supposer qu’un OAuth ou un Bearer token OpenTV est configuré.
- Le client doit utiliser un SDK MCP qui gère `initialize`, la négociation de version/capacités, les `Mcp-Session-Id`, les notifications, les réponses SSE et la fermeture/reconnexion de session.
- Découvrir les outils avec `tools/list` et leurs schémas à l’exécution ; invoquer avec `tools/call`. Découvrir les ressources avec `resources/list` et `resources/read` si nécessaire. Ne pas figer le nombre d’outils ni reconstruire les arguments à partir de noms supposés.
- Traiter le contenu de résultat MCP comme un résultat d’outil, et gérer explicitement les erreurs JSON-RPC et les erreurs métier.

### Rôle des skills du dépôt

Les fichiers `skills/<id>/SKILL.md` sont des **playbooks/instructions** pour guider un agent sur les méthodes de réalisation OpenTV : séquençage des outils, décisions de création, contraintes médias, modèles et garde-fous de coût/confirmation. Ils ne sont ni des microservices, ni des endpoints exécutables, ni une base de données. Le code exécutable reste dans les outils MCP et l’API.

Pour un client MCP, les skills sont consommables comme ressources : découvrir `resources/list` (et le template `opentv://skills/{slug}`), puis lire les URI `opentv://skills/<slug>` par `resources/read`. Le serveur expose les skills officiels activés du catalogue embarqué ; ils sont inclus dans l’image et disponibles sans installer un skill dans MilBee. Les tools doivent quand même être découverts séparément avec `tools/list` : un playbook explique comment les orchestrer, il ne remplace pas leur schéma ni l’autorisation d’exécuter une action.

En mode Dokploy hosted, l’intégration peut lire le catalogue via `GET /api/skills` et lire les playbooks MCP. L’import, l’installation et la gestion de skills personnalisés locaux ne sont pas pris en charge dans ce mode. Pour REST, les skills ne sont donc pas nécessaires pour appeler une route explicitement connue ; ils deviennent utiles lorsque l’intégration délègue à un agent le choix et l’enchaînement des outils.

Le transport MCP HTTP fournit les outils créatifs OpenTV aux agents, dont les capacités de projet, canevas, génération et lecture. Le catalogue découvert auprès de l’instance est la référence pour cette version.

### Pourquoi pas MCP stdio pour MilBee ?

Le transport stdio lance un processus MCP local qui utilise le stockage local de ce processus. Il ne se connecte pas automatiquement au conteneur Dokploy. Pour consommer l’instance distante, MilBee doit utiliser `/mcp` en HTTP, ou appeler REST.

## 6. Interface web

L’interface est servie par le même service : le navigateur ouvre `https://<domaine>/` et passe par Traefik/Basic Auth. Elle convient à l’usage humain ; elle ne constitue pas un contrat d’automatisation DOM. Pour intégrer un parcours produit, MilBee doit appeler REST/MCP plutôt que dépendre de sélecteurs, routes internes du frontend ou stockage du navigateur.

## 7. Stockage, concurrence et responsabilité

- OpenTV écrit ses projets et médias dans ses volumes persistants. Un appel réussi peut consommer beaucoup d’espace et de CPU/GPU/temps FFmpeg.
- Ne pas modifier les fichiers du volume OpenTV directement, même si les conteneurs partagent le réseau ou un volume. Cela contourne les validations, les queues, les watchers et les invariants de l’application.
- Ne pas partager les volumes `opentv-*` avec MilBee comme méthode d’intégration. Utiliser REST/MCP et les opérations d’import/export prévues.
- Les opérations concurrentes sur le même projet peuvent se gêner. Respecter les réponses de conflit/révision et relire le canevas après un conflit plutôt que d’écraser une modification récente.
- Prévoir sauvegarde et restauration des trois volumes ; l’API ne remplace pas une sauvegarde.

## 8. Compatibilité, erreurs et exploitation

- L’API REST n’a pas actuellement de préfixe de version (`/v1`) ni de spécification OpenAPI contractuelle publiée. Les consommateurs doivent vérifier `/api/health`, consigner la version sans données sensibles et tester leurs intégrations après toute mise à jour.
- Ne dépendre ni des champs internes non documentés, ni de l’ordre des propriétés JSON, ni du texte humain des erreurs. Valider les champs nécessaires et utiliser le statut HTTP, les codes machine lorsqu’ils existent et les schémas MCP découverts à l’exécution.
- Définir des timeouts raisonnables côté appelant. Une expiration réseau ne prouve pas qu’un job a été annulé.
- Prévoir une stratégie de reconnexion pour SSE et MCP. Ces connexions peuvent être interrompues par un redéploiement ou un timeout du proxy.
- Ne jamais journaliser prompts, scripts, contenus de projet, clés fournisseur, Basic Auth, URL contenant un secret, ni les corps complets de requêtes sensibles.
- Monitorer espace disque, santé du conteneur et sauvegardes. Un état HTTP sain ne garantit pas la disponibilité des fournisseurs externes ou l’espace nécessaire aux exports.

## 9. Parcours d’intégration recommandé pour MilBee

1. Stocker l’URL, l’utilisateur et le mot de passe Basic Auth comme secrets côté backend MilBee.
2. Depuis le backend, appeler `GET /api/health` et refuser le démarrage de l’intégration si l’instance n’est pas saine.
3. Pour des opérations métier explicites (lister/créer projet, lire un job, télécharger un export), préférer REST.
4. Si un agent doit choisir et enchaîner des capacités OpenTV, utiliser un client MCP Streamable HTTP et découvrir les outils à chaque initialisation.
5. Mettre un timeout, corréler chaque action à son job, et ne pas répéter une mutation non vérifiée.
6. Ne présenter à l’utilisateur un résultat comme terminé qu’après confirmation de l’état terminal et récupération du résultat.
7. Garder les appels et secrets sur le backend. Pour un accès d’administration manuel, utiliser l’interface web ou le tunnel SSH documenté.

Exemple minimal backend REST en Node :

```ts
const base = process.env.OPENTV_BASE_URL!; // https://studio.example.com
const user = process.env.OPENTV_USER!;
const password = process.env.OPENTV_PASSWORD!;
const authorization = 'Basic ' + Buffer.from(`${user}:${password}`).toString('base64');

const response = await fetch(new URL('/api/projects', base), {
  headers: { authorization },
});
if (!response.ok) throw new Error(`OpenTV returned HTTP ${response.status}`);
const projects = await response.json();
```

Dans du code de production, valider la forme de la réponse, classer les erreurs sans y incorporer secrets/contenus, et utiliser les clients/transport communs de MilBee plutôt que dupliquer les identifiants.

## 10. Checklist avant mise en production

- [ ] URL HTTPS et `OPENTV_DOMAIN` / `OPENTV_PUBLIC_ORIGIN` cohérents.
- [ ] Basic Auth active sur le chemin public ; secret stocké uniquement côté serveur.
- [ ] Aucun accès direct au port `41730` depuis Internet.
- [ ] Origines navigateur limitées ; pas de Basic Auth dans un frontend.
- [ ] Consommateur REST utilise les méthodes, Content-Types et cycles de jobs appropriés.
- [ ] Client MCP utilise Streamable HTTP et découvre outils/ressources au lieu de figer le catalogue.
- [ ] Tests faits contre l’instance de staging ou un projet synthétique, avec les coûts fournisseurs maîtrisés.
- [ ] Logs expurgés ; stratégie de timeout/retry sans double génération.
- [ ] Volumes sauvegardés et processus de restauration vérifié.
