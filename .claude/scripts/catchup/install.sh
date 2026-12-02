#!/usr/bin/env bash
# Mise en place rejouable de la préparation quotidienne des releases upstream (catchup) :
# copies installées du lanceur, clone de préparation, crochet d'envoi, base de test dédiée.
# Chaque étape vérifie avant d'agir : relancer ce script ne casse rien et rafraîchit les copies.
#
# Usage : bash .claude/scripts/catchup/install.sh
# Conception : docs/superpowers/specs/2026-11-27-preparation-quotidienne-lot-upstream-design.md

set -euo pipefail

SOURCE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CATCHUP_INSTALL_DIR="${CATCHUP_INSTALL_DIR:-$HOME/.claude/scheduler/catchup}"

etape() { printf '\n== %s\n' "$1"; }

etape "1. Copies installées dans $CATCHUP_INSTALL_DIR"
mkdir -p "$CATCHUP_INSTALL_DIR"
install -m 755 "$SOURCE_DIR/run.sh" "$CATCHUP_INSTALL_DIR/run.sh"
install -m 755 "$SOURCE_DIR/catchup.rb" "$CATCHUP_INSTALL_DIR/catchup.rb"
if [ ! -f "$CATCHUP_INSTALL_DIR/catchup.env" ]; then
  install -m 600 "$SOURCE_DIR/catchup.env.example" "$CATCHUP_INSTALL_DIR/catchup.env"
  echo "catchup.env créé depuis l'exemple."
else
  echo "catchup.env existe déjà, conservé."
fi
# cron ne fournit que /usr/bin:/bin. On note ici où se trouvent les outils dans le shell qui
# lance l'installation (rbenv, bun, nvm…), pour que le lanceur les retrouve.
if ! grep -q '^CATCHUP_PATH=' "$CATCHUP_INSTALL_DIR/catchup.env"; then
  chemins=""
  for outil in ruby bundle rbenv bun node gh claude; do
    emplacement="$(command -v "$outil" 2>/dev/null || true)"
    [ -n "$emplacement" ] || { echo "ATTENTION : « $outil » introuvable dans ce shell." >&2; continue; }
    dossier="$(dirname "$emplacement")"
    case ":$chemins:" in *":$dossier:"*) ;; *) chemins="${chemins:+$chemins:}$dossier" ;; esac
  done
  printf '\n# Dossiers des outils, ajoutés en tête du PATH par run.sh (relevés par install.sh)\nCATCHUP_PATH="%s"\n' "$chemins" >> "$CATCHUP_INSTALL_DIR/catchup.env"
  echo "CATCHUP_PATH renseigné : $chemins"
fi
# shellcheck source=/dev/null
source "$CATCHUP_INSTALL_DIR/catchup.env"
mkdir -p "$CATCHUP_STATE_DIR" "$CATCHUP_LOG_DIR"

etape "2. Clone de préparation $CATCHUP_CLONE"
if [ ! -d "$CATCHUP_CLONE/.git" ]; then
  git clone "$CATCHUP_ORIGIN_URL" "$CATCHUP_CLONE"
else
  echo "Clone déjà présent."
fi
cd "$CATCHUP_CLONE"
git remote get-url upstream >/dev/null 2>&1 || git remote add upstream "$CATCHUP_UPSTREAM_URL"
# Mêmes références que le lanceur : branche principale et tags de release seulement (un tag
# annexe déplacé par upstream ferait échouer un « fetch --tags »).
git fetch --quiet --prune --no-tags origin
git fetch --quiet --no-tags upstream "+refs/heads/main:refs/remotes/upstream/main" "refs/tags/20*:refs/tags/20*"
# Indispensable aux tests d'ascendance sur ~1500 tags (planificateur, lanceur)
git config fetch.writeCommitGraph true
git commit-graph write --reachable

etape "3. Envoi neutralisé vers upstream, limité à catchup/* vers origin"
git remote set-url --push upstream no_push
install -m 755 "$SOURCE_DIR/pre-push" .git/hooks/pre-push

etape "4. Identité git du clone"
git config user.name "Claude Préparation upstream"
git config user.email "noreply@anthropic.com"

etape "5. Fichier .env"
if [ -e .env ] || [ -L .env ]; then
  echo ".env déjà présent."
elif [ -f "$CATCHUP_SOURCE_ENV" ]; then
  ln -s "$CATCHUP_SOURCE_ENV" .env
  echo ".env lié vers $CATCHUP_SOURCE_ENV"
else
  echo "ATTENTION : $CATCHUP_SOURCE_ENV introuvable, .env non créé." >&2
fi

etape "6. Dépendances"
bundle install --quiet
bun install --silent

etape "7. Base de test dédiée"
if RAILS_ENV=test DATABASE_URL="$CATCHUP_DATABASE_URL" bin/rails runner 'ActiveRecord::Base.connection.execute("select 1")' >/dev/null 2>&1; then
  echo "Base déjà en place."
else
  RAILS_ENV=test DATABASE_URL="$CATCHUP_DATABASE_URL" bin/rails db:create db:schema:load
fi

etape "8. Cron"
cat <<CRON
Rien n'a été modifié dans la crontab. Pour activer la préparation, ajouter (crontab -e) :

# Préparation quotidienne de la prochaine release upstream (catchup)
0 7-11 * * * $CATCHUP_INSTALL_DIR/run.sh
CRON
