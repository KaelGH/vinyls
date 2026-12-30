# Vinyls

Une app iPhone (iOS 26, SwiftUI, SwiftData) pour garder sa collection de vinyles et de CD : scan du code-barres ou recherche, données de [MusicBrainz](https://musicbrainz.org) et pochettes du [Cover Art Archive](https://coverartarchive.org).

- Page de support : https://kaelgh.github.io/vinyls/
- Confidentialité : https://kaelgh.github.io/vinyls/privacy.html

## Développement

Le projet Xcode est généré par [XcodeGen](https://github.com/yonaskolb/XcodeGen) à partir de `project.yml` :

```bash
xcodegen generate
open Vinyls.xcodeproj
```

## Catalogue

`catalog/` contient l'API du catalogue Discogs (`/api/v0r1/…`, décrite en tête de `server.py`). Sans elle, l'app utilise seulement MusicBrainz. Son adresse publique se règle avec `CATALOG_HOST` dans `project.yml`.

Elle ne répond qu'à l'app authentique (App Attest) et parle HTTP derrière la terminaison TLS du cluster : les manifests sont dans le dépôt du cluster. Pousser un tag `catalog-X.Y.Z` publie l'image `ghcr.io/kaelgh/vinyls-catalog:X.Y.Z`.

`update.py` reconstruit les bases à partir du dernier export mensuel de Discogs, puis les met en service sans coupure. S'il échoue, les bases en place restent.

Le cluster le lance chaque nuit. Pour la première fois, sans attendre :

```bash
kubectl -n vinyls create job --from=cronjob/vinyls-catalog-update first-update
```

En local, sans contrôle d'accès, depuis `catalog/` :

```bash
CATALOG_OPEN=1 CATALOG_FOLDER=<dossier contenant current/> uv run uvicorn server:app --port 8765
```

Tests : `uv run python -m unittest`. Mettre à jour les dépendances : `uv lock --upgrade`
