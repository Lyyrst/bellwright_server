# Bellwright Dedicated Server (Docker + Wine)

Serveur dédié Bellwright (Steam App ID `4664430`) conteneurisé sur Debian 13 (`debian:trixie-slim`) avec SteamCMD et Wine 10.

## Déploiement sur le VPS (Debian 13)

### 1. Installer Docker (si pas encore fait)
```bash
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker $USER
newgrp docker
```

### 2. Ouvrir les ports UDP dans `ufw`
```bash
sudo ufw allow 7777/udp comment 'Bellwright Game'
sudo ufw allow 27015/udp comment 'Bellwright Steam Query'
sudo ufw allow 27016/udp comment 'Bellwright Ping'
sudo ufw status
```

### 3. Configurer et lancer le serveur
```bash
cp .env.example .env
nano .env   # Modifier MIST_SERVER_PASSWORD et SERVER_NAME

mkdir -p data backups
docker compose up -d --build
```

Suivre les logs :
```bash
docker compose logs -f
# Ou le log détaillé Unreal Engine :
tail -f data/server/Bellwright/Saved/Logs/Bellwright.log
```

## Sauvegardes automatiques (rotation sur 7 jours)

Tester une sauvegarde manuellement :
```bash
./scripts/backup.sh
```

Activer la sauvegarde quotidienne à 4h00 via `crontab -e` :
```cron
0 4 * * * /home/debian/bellwright_server/scripts/backup.sh >> /home/debian/bellwright_server/backups/backup.log 2>&1
```
*(Adapter le chemin `/home/debian/bellwright_server` si tu clones ailleurs.)*

### Restaurer une sauvegarde
En mode interactif (liste les sauvegardes disponibles) :
```bash
./scripts/restore.sh
```
Ou en passant directement l'archive :
```bash
./scripts/restore.sh backups/bellwright-save-YYYY-MM-DD_HH-MM-SS.tar.gz
```
*(Le script arrête le conteneur, crée un snapshot de sécurité `pre-restore-*.tar.gz` des saves actuelles, restaure l'archive puis relance le serveur.)*

## CLI unifiée (`scripts/bw.sh`)

```bash
./scripts/bw.sh                        # Affiche l'aide
./scripts/bw.sh admin status           # Joueurs, uptime, RAM, tickrate
./scripts/bw.sh admin settings         # Lister tous les paramètres de la partie
./scripts/bw.sh admin set <clé> <val>  # Modifier un paramètre à chaud + saveworld
./scripts/bw.sh admin broadcast "Hi!"  # Envoyer un message en jeu
./scripts/bw.sh backup                 # Sauvegarde immédiate (rotation 7 jours)
./scripts/bw.sh restore                # Restauration interactive (avec snapshot pre-restore)
./scripts/bw.sh restart                # Sauvegarde + redémarrage du conteneur
./scripts/bw.sh start | stop           # Démarrer / arrêter proprement le conteneur
./scripts/bw.sh logs [docker]          # Suivre les logs du jeu (ou Docker)
```

## Commandes utiles
* **Redémarrer & mettre à jour le jeu** : `docker compose restart` (avec `UPDATE_ON_START=true`)
* **Arrêter proprement** : `docker compose down`
