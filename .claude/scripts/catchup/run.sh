#!/usr/bin/env bash
# Lanceur de la préparation quotidienne des releases upstream (catchup), appelé par cron.
#
# Il décide SANS Claude s'il y a quelque chose à faire (catchup.rb decider), puis, seulement
# s'il y a une release à préparer, lance une session Claude sans interface dans le clone de
# préparation. Une release à la fois : la première qui n'est pas encore dans origin/devpf.
#
# CATCHUP_DRY_RUN=1 : tout est fait jusqu'à la décision, puis la commande Claude est affichée
# sans être lancée et l'état n'est pas modifié.
#
# Conception : docs/superpowers/specs/2026-11-27-preparation-quotidienne-lot-upstream-design.md

set -uo pipefail

ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${CATCHUP_ENV:-$ICI/catchup.env}"

ETAT="$CATCHUP_STATE_DIR/etat.json"
PLAN="$CATCHUP_STATE_DIR/plan.json"
VERROU="$CATCHUP_STATE_DIR/verrou"
JOURNAL="$CATCHUP_LOG_DIR/catchup.log"
CATCHUP_RB="$ICI/catchup.rb"
DRY_RUN="${CATCHUP_DRY_RUN:-0}"

mkdir -p "$CATCHUP_STATE_DIR" "$CATCHUP_LOG_DIR"

journal() { echo "[$(date -Iseconds)] $*" | tee -a "$JOURNAL"; }

# --- 1. Verrou : une seule préparation à la fois, verrou orphelin repris
if [ -f "$VERROU" ]; then
  pid="$(cat "$VERROU" 2>/dev/null || true)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    journal "Une préparation tourne déjà (PID $pid) : sortie."
    exit 0
  fi
  journal "Verrou orphelin (PID ${pid:-inconnu} disparu) : repris."
fi
echo $$ > "$VERROU"
trap 'rm -f "$VERROU"' EXIT

# --- 1 bis. Lot en cours d'arbitrage : on ne touche pas au clone
valeur_etat="$(ruby "$CATCHUP_RB" etat --etat "$ETAT" | ruby -rjson -e 'puts JSON.parse($stdin.read)["etat"].to_s')"
if [ "$valeur_etat" = "en_cours" ]; then
  journal "sortir : lot pris en charge (arbitrages en cours), clone laissé intact."
  exit 0
fi

# --- 2. Clone remis au propre sur origin/devpf, commit figé
cd "$CATCHUP_CLONE" || { journal "ÉCHEC : clone $CATCHUP_CLONE introuvable (lancer install.sh)."; exit 1; }
git merge --abort >/dev/null 2>&1 || true
if ! { git fetch --quiet --tags --prune origin && git fetch --quiet --tags upstream; }; then
  journal "ÉCHEC : fetch impossible (réseau ?). Nouvelle tentative au prochain créneau."
  exit 1
fi
git checkout --quiet --detach origin/devpf
git reset --quiet --hard origin/devpf
git clean --quiet -fd
# Sans commit-graph, chaque test d'ascendance du planificateur coûte ~0,2 s (×1500 tags).
git commit-graph write --reachable >/dev/null 2>&1 || true
SHA="$(git rev-parse origin/devpf)"

# --- 3. Prochaine release : le premier tag upstream AAAA-MM-JJ-NN absent de origin/devpf
#        et postérieur au dernier tag intégré
MOTIF_TAG='20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]-[0-9][0-9]'
BASE="$(git tag --merged origin/devpf -l "$MOTIF_TAG" | sort -V | tail -1)"
if [ -z "$BASE" ]; then
  journal "ÉCHEC : aucun tag upstream trouvé dans origin/devpf."
  exit 1
fi
# Une seule commande pour les tags intégrés : tester chaque tag un par un (il y en a ~1500)
# prend plusieurs minutes.
RELEASE="$(git tag -l "$MOTIF_TAG" | sort -V | awk -v base="$BASE" 'trouve { print; exit } $0 == base { trouve = 1 }')"

if [ -z "$RELEASE" ]; then
  journal "sortir : aucune release à intégrer (dernière intégrée : ${BASE:-aucune})."
  exit 0
fi

if ! ruby .claude/scripts/upstream_lots.rb --pf-ref origin/devpf --base "$BASE" --until "$RELEASE" --no-notes --json "$PLAN" >/dev/null 2>>"$JOURNAL"; then
  journal "ÉCHEC : le planificateur a échoué pour $RELEASE."
  exit 1
fi

# --- 4. Fichiers de la release, et fichiers modifiés dans devpf depuis le dossier
git diff --name-only "$BASE" "$RELEASE" > "$CATCHUP_STATE_DIR/fichiers_lot.txt"
ancien_sha="$(ruby "$CATCHUP_RB" etat --etat "$ETAT" | ruby -rjson -e 'puts JSON.parse($stdin.read)["devpf_sha"].to_s')"
: > "$CATCHUP_STATE_DIR/fichiers_devpf.txt"
if [ -n "$ancien_sha" ] && [ "$ancien_sha" != "$SHA" ] && git cat-file -e "$ancien_sha^{commit}" 2>/dev/null; then
  git diff --name-only "$ancien_sha" "$SHA" > "$CATCHUP_STATE_DIR/fichiers_devpf.txt"
fi

# --- 5. Décision
decision="$(ruby "$CATCHUP_RB" decider --plan "$PLAN" --etat "$ETAT" --devpf-sha "$SHA" \
  --fichiers-devpf "$CATCHUP_STATE_DIR/fichiers_devpf.txt" --fichiers-lot "$CATCHUP_STATE_DIR/fichiers_lot.txt")"
action="${decision%%$'\t'*}"
raison="${decision#*$'\t'}"
journal "$action : $raison (release $RELEASE, devpf ${SHA:0:10})"
[ "$action" = "sortir" ] && exit 0
if [ "$action" != "preparer" ] && [ "$action" != "refaire" ]; then
  journal "ÉCHEC : décision illisible « $decision »."
  exit 1
fi

# --- 6. Session de préparation
DOSSIER="$CATCHUP_STATE_DIR/$RELEASE.md"
SID="$(uuidgen)"
INVITE="Lis .claude/skills/upstream-integration/preparation.md et exécute-la.
Release : $RELEASE
Branche : catchup/$RELEASE
Commit de devpf : $SHA
Dossier à écrire : $DOSSIER
Fiche du planificateur : $PLAN"

commande=(timeout "$CATCHUP_MAX_DUREE" "$CLAUDE_BIN" --print --model "$CATCHUP_MODEL" --session-id "$SID"
  --dangerously-skip-permissions
  --strict-mcp-config --mcp-config '{"mcpServers":{}}'
  --disallowedTools "Bash(gh pr:*)" "Bash(gh issue:*)" "Bash(gh release:*)" "Bash(gh repo:*)"
  -- "$INVITE")

if [ "$DRY_RUN" = "1" ]; then
  echo "--- essai à blanc : commande non lancée, état non modifié"
  printf '%q ' "${commande[@]}"; echo
  exit 0
fi

rm -f "$DOSSIER"
git branch --quiet -D "catchup/$RELEASE" 2>/dev/null || true
ruby "$CATCHUP_RB" poser --etat "$ETAT" --lot "$RELEASE" --valeur echec --devpf-sha "$SHA" \
  --journal "$JOURNAL" --session "$SID" --tentative

# Rotation du journal de session (7 derniers)
SESSION_LOG="$CATCHUP_LOG_DIR/catchup-session.log"
if [ -f "$SESSION_LOG" ]; then
  mv "$SESSION_LOG" "$SESSION_LOG.$(date +%Y%m%d-%H%M%S)"
  ls -1t "$SESSION_LOG".* 2>/dev/null | tail -n +8 | xargs -r rm --
fi

journal "Session de préparation $SID lancée (durée maximale $CATCHUP_MAX_DUREE)."
DATABASE_URL="$CATCHUP_DATABASE_URL" "${commande[@]}" >> "$SESSION_LOG" 2>&1
code=$?
journal "Session terminée, code $code."

# --- 7. État final : lu dans l'en-tête du dossier
if [ -f "$DOSSIER" ] && grep -qx 'État : prêt' "$DOSSIER"; then
  final=pret
elif [ -f "$DOSSIER" ] && grep -qx 'État : partiel' "$DOSSIER"; then
  final=partiel
else
  final=echec
fi
ruby "$CATCHUP_RB" poser --etat "$ETAT" --lot "$RELEASE" --valeur "$final" --dossier "$DOSSIER"
journal "État final : $final (dossier : $DOSSIER, journal de session : $SESSION_LOG)."
