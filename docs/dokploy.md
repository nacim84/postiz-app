# Postiz sur Dokploy

Le fichier de déploiement est `docker-compose.dokploy.yml`. Dokploy construit l’image applicative Postiz depuis le dépôt avec `Dockerfile.dev` ; cette image unique embarque frontend, backend et orchestrator. PostgreSQL, Redis, Temporal et Elasticsearch restent des images upstream.

## Configuration Dokploy

1. Créer un projet Dokploy puis un service **Compose / Docker Compose**.
2. Connecter le fork GitHub et la branche ou le tag source à déployer.
3. Définir le chemin Compose : `./docker-compose.dokploy.yml`.
4. Ajouter les variables suivantes dans l'onglet **Environment** de Dokploy :

```text
MAIN_URL=https://social.example.com
FRONTEND_URL=https://social.example.com
NEXT_PUBLIC_BACKEND_URL=https://social.example.com/api
JWT_SECRET=<long-secret-aleatoire>
POSTIZ_DB_PASSWORD=<mot-de-passe-postgres>
```

`BACKEND_INTERNAL_URL`, `POSTIZ_DB_USER`, `POSTIZ_DB_NAME`, `DISABLE_REGISTRATION`, `RUN_CRON`, `STORAGE_PROVIDER` et `API_LIMIT` ont des valeurs par défaut dans le Compose. Le build renseigne `NEXT_PUBLIC_VERSION` via `POSTIZ_VERSION` (valeur par défaut : `self-hosted`) ; choisir un commit ou un tag du fork dans Dokploy pour figer le code source déployé.

Générer `POSTIZ_DB_PASSWORD` avec des caractères compatibles URL, par exemple `openssl rand -hex 32`. Le Compose insère cette valeur dans `DATABASE_URL` ; des caractères comme `@`, `#`, `:` ou `/` doivent être encodés et peuvent sinon empêcher Postiz de se connecter à PostgreSQL.

Le Compose charge aussi le `.env` généré par Dokploy dans le conteneur Postiz. Les clés facultatives peuvent donc être ajoutées directement dans Dokploy, notamment :

- `OPENAI_API_KEY` ;
- les variables OAuth des réseaux sociaux (`X_*`, `FACEBOOK_*`, `LINKEDIN_*`, etc.) ;
- `ENCRYPTION_PROVIDER=local` et `ENCRYPTION_KEY` pour chiffrer les tokens des canaux ;
- les variables SMTP/Resend ;
- les variables Cloudflare R2 si `STORAGE_PROVIDER=cloudflare`.

Ne pas mettre de secret dans Git.

## Domaine

Dans l'onglet **Domains** de Dokploy, ajouter `social.example.com` et sélectionner le service `postiz` avec le port interne `5000`. Dokploy configure le routage Traefik et HTTPS. Créer au préalable un enregistrement DNS A vers le serveur Dokploy.

Ne pas exposer PostgreSQL, Redis, Temporal ou Elasticsearch publiquement. Si Elasticsearch refuse de démarrer, le VPS doit autoriser `vm.max_map_count=262144`.

## Volumes et sauvegardes

Le Compose utilise des volumes Docker nommés :

- `postgres-volume` ;
- `postiz-redis-data` ;
- `postiz-config` ;
- `postiz-uploads` ;
- `temporal-postgres-data` ;
- `temporal-elasticsearch-data`.

Configurer les **Volume Backups** Dokploy, au minimum pour `postgres-volume` et `postiz-uploads`. Ne pas supprimer les volumes lors de la suppression d'un service sans sauvegarde préalable.

## OAuth des réseaux sociaux

Pour chaque fournisseur, enregistrer l'URL de callback correspondant à l'instance :

```text
https://social.example.com/integrations/social/<provider>
```

Les clés développeur et l'approbation des applications restent à la charge de l'administrateur de l'instance.

## Première mise en service

Après le premier déploiement :

1. attendre que `postiz`, `temporal`, PostgreSQL et Redis soient healthy ;
2. ouvrir `https://social.example.com` ;
3. créer le premier compte administrateur ;
4. vérifier un canal sans clé globale, par exemple WordPress ou Bluesky ;
5. passer `DISABLE_REGISTRATION=true` après création du compte si l'instance est privée ;
6. configurer les sauvegardes et tester une restauration.

Pour une mise à jour, sauvegarder les volumes puis redéployer depuis Git. Lire les notes de migration Postiz avant les changements majeurs, notamment ceux liés à Temporal.
