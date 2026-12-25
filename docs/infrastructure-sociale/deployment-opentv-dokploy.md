# Déploiement OpenTV sur Dokploy — périmètre social

## Architecture

```text
Utilisateur
    │ HTTPS + Basic Auth
    ▼
Traefik Dokploy
    │ réseau externe dokploy-network
    ▼
OpenTV :41730
    ├── /data/projects  → volume opentv-projects
    ├── /data/config    → volume opentv-config
    └── /data/runtime   → volume opentv-runtime
```

Le port `41730` n'est publié que sur `127.0.0.1` du VPS : il reste inaccessible depuis Internet, mais permet un tunnel SSH. Traefik fournit aussi l'accès public via HTTPS, le certificat Let's Encrypt et la Basic Auth. Le mode hosted mono-utilisateur est activé uniquement par `docker-compose.vps.yml`.


## Préparation Dokploy

1. Créer une application **Docker Compose** depuis le dépôt GitHub.
2. Sélectionner la branche `main`.
3. Dans **Compose Path**, indiquer `/docker-compose.vps.yml` (comme pour MilBee).
4. Vérifier que l'application rejoint le réseau externe `dokploy-network`.
5. Ajouter les variables d'environnement dans Dokploy, sans les committer.
6. Déployer l'application.

Le VPS Dokploy doit fournir :

- Docker et Docker Compose ;
- le réseau externe overlay `dokploy-network` ;
- Traefik avec les entrypoints `web` et `websecure` ;
- le resolver TLS `letsencrypt` ;
- le middleware de redirection `redirect-to-https@file`.

Ces conventions correspondent à l'installation Dokploy existante du VPS.


## Variables minimales

```env
OPENTV_DOMAIN=studio.example.com
OPENTV_PUBLIC_ORIGIN=https://studio.example.com
OPENTV_BASIC_AUTH_USERS=opentv:$$2y$$05$$...
OPENTV_TELEMETRY=0
```

`OPENTV_DOMAIN` et `OPENTV_PUBLIC_ORIGIN` doivent correspondre au même domaine et au même schéma HTTPS.

### Générer l'utilisateur Basic Auth

Compose interprète `$` comme une variable. Il faut donc doubler chaque `$` du hash bcrypt :

```bash
htpasswd -nB opentv | sed 's/\$/\$\$/g'
```

Copier la ligne complète produite dans `OPENTV_BASIC_AUTH_USERS` dans Dokploy. Ne pas mettre le mot de passe en clair dans Git.


## Volumes persistants

Ne pas monter un dossier de projet depuis le checkout Git. Les volumes suivants doivent rester attachés au service :

- `opentv-config` : configuration persistante ;
- `opentv-projects` : projets, médias et exports ;
- `opentv-runtime` : cache et fichiers runtime sous `~/.opentv`.

Une nouvelle image peut être reconstruite sans perdre les projets.


## Accès via tunnel SSH

Depuis l'ordinateur client, ouvrir le tunnel :

```bash
ssh -N -L 41730:127.0.0.1:41730 root@ADRESSE_DU_VPS
```

Garder cette commande ouverte puis visiter <http://localhost:41730>. L'origine locale est autorisée pour que l'interface et ses requêtes API fonctionnent. Le port du VPS étant lié à `127.0.0.1`, l'accès direct exige un accès SSH au VPS.


## Vérification après déploiement

Dans Dokploy :

1. attendre l'état `healthy` du conteneur ;
2. vérifier que le routeur HTTPS Traefik utilise le domaine attendu ;
3. ouvrir l'URL et valider la Basic Auth ;
4. créer un petit projet de test ;
5. vérifier qu'il reste présent après un redéploiement.

Test local de l'image :

```bash
docker build -t opentv:local -f Dockerfile .
docker run --rm -p 41891:41730 \
  -e OPENTV_HOST=0.0.0.0 \
  -e OPENTV_HOSTED_SINGLE_USER=1 \
  -e OPENTV_PUBLIC_ORIGIN=http://127.0.0.1:41891 \
  -e OPENTV_TELEMETRY=0 \
  -e OPENTV_SKIP_YTDLP_DOWNLOAD=1 \
  opentv:local
```

Healthcheck : `GET /api/health?media=0`.


## Sécurité

- conserver Basic Auth devant toute exposition publique ;
- le tunnel SSH accède directement au service et contourne Basic Auth : protéger les comptes et clés SSH autorisés ;
- ne jamais publier le port `41730` sur une interface réseau publique ;
- ne pas committer `.env`, les clés fournisseur ou les hashes non destinés au dépôt ;
- conserver les sauvegardes des trois volumes ;
- faire tourner les secrets si un fichier d'environnement est exposé.
