#!/usr/bin/env bash
# Lanceur de la préparation quotidienne des releases upstream (catchup), appelé par cron.
#
# Il décide SANS Claude s'il y a quelque chose à faire (catchup.rb decider), puis, seulement
# s'il y a une release à préparer, lance une session Claude sans interface dans le clone de
# préparation. Une release à la fois : la première qui n'est pas encore dans origin/devpf.
#
# Ordre voulu : on DÉCIDE d'abord (fetch et lectures seulement), on ne touche à l'arbre du
# clone qu'ensuite, et seulement pour préparer. Un lot que le mainteneur a pris en charge
# garde donc ses fichiers intacts, quoi qu'il arrive.
#
# CATCHUP_DRY_RUN=1 : tout est fait jusqu'à la décision, puis la commande Claude est affichée
# sans être lancée ; ni l'arbre du clone ni l'état ne sont modifiés.
#
# Conception : docs/superpowers/specs/2026-11-27-preparation-quotidienne-lot-upstream-design.md

set -uo pipefail

ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${CATCHUP_ENV:-$ICI/catchup.env}"

# cron ne fournit que /usr/bin:/bin : ruby (rbenv), bundle, bun, node et claude sont ailleurs.
export PATH="${CATCHUP_PATH:+$CATCHUP_PATH:}$PATH"
# cron ne définit pas non plus de langue : sans UTF-8, Ruby lit les sorties de git en US-ASCII
# et le planificateur plante sur le premier nom de fichier ou message accentué.
export LANG="${CATCHUP_LANG:-C.UTF-8}"
export LC_ALL="$LANG"

ETAT="$CATCHUP_STATE_DIR/etat.json"
PLAN="$CATCHUP_STATE_DIR/plan.json"
VERROU="$CATCHUP_STATE_DIR/verrou"
JOURNAL="$CATCHUP_LOG_DIR/catchup.log"
CATCHUP_RB="$ICI/catchup.rb"
DRY_RUN="${CATCHUP_DRY_RUN:-0}"
MOTIF_TAG='20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]-[0-9][0-9]'

mkdir -p "$CATCHUP_STATE_DIR" "$CATCHUP_LOG_DIR"

journal() { echo "[$(date -Iseconds)] $*" | tee -a "$JOURNAL"; }
echec() { journal "ÉCHEC : $*"; exit 1; }

# --- 0. Outils : s'arrêter avant toute action si l'environnement est incomplet
for outil in git ruby bundle bun node gh flock uuidgen timeout; do
  command -v "$outil" >/dev/null 2>&1 || echec "« $outil » introuvable dans le PATH ($PATH). Renseigner CATCHUP_PATH dans catchup.env."
done
[ -x "$CLAUDE_BIN" ] || echec "CLAUDE_BIN ($CLAUDE_BIN) introuvable ou non exécutable."

# --- 1. Verrou : une seule préparation à la fois. flock est tenu par le noyau, donc libéré
#        à la mort du processus (poste éteint, session tuée) sans verrou orphelin possible.
exec 9>"$VERROU"
if ! flock -n 9; then
  journal "Une préparation tourne déjà : sortie."
  exit 0
fi

# Sous cron, le répertoire courant est $HOME : sans .ruby-version ni version globale rbenv,
# le shim « ruby » répond « command not found » (passages du 2026-12-03). Depuis le clone,
# rbenv prend son .ruby-version, celui qu'utilisera aussi la session de préparation.
cd "$CATCHUP_CLONE" || echec "clone $CATCHUP_CLONE introuvable (lancer install.sh)."

# --- 2. Lecture de l'état : si elle échoue, on ne touche à rien (garde fermée par défaut)
if ! etat_json="$(ruby "$CATCHUP_RB" etat --etat "$ETAT")"; then
  echec "lecture de l'état impossible, clone laissé intact."
fi
champ_etat() { ruby -rjson -e 'puts JSON.parse($stdin.read)[ARGV[0]].to_s' "$1" <<<"$etat_json"; }
ancien_sha="$(champ_etat devpf_sha)" || echec "état illisible, clone laissé intact."

# --- 3. Mise à jour des références (aucun effet sur l'arbre de travail du clone)
# On ne récupère d'upstream que la branche principale et les tags de release (AAAA-MM-JJ-NN).
# « --tags » rapatrie aussi les tags annexes, qu'upstream déplace parfois (SIGN_VERIFIED, le
# 2026-12-02) : git refuse alors d'écraser le tag local et tout le fetch sort en erreur.
if ! { git fetch --quiet --prune --no-tags origin \
    && git fetch --quiet --no-tags upstream "+refs/heads/main:refs/remotes/upstream/main" "refs/tags/20*:refs/tags/20*"; }; then
  echec "fetch impossible (réseau ?). Nouvelle tentative au prochain créneau."
fi
# Sans commit-graph, chaque test d'ascendance du planificateur coûte ~0,2 s (×1500 tags).
git commit-graph write --reachable >/dev/null 2>&1 || true
SHA="$(git rev-parse origin/devpf)" || echec "origin/devpf introuvable."

# --- 4. Prochaine release : le premier tag de la ligne principale upstream, postérieur au
#        dernier tag intégré dans origin/devpf. Les tags hors upstream/main (correctifs
#        publiés à part) sont ignorés, comme le fait le planificateur.
BASE="$(git tag --merged origin/devpf -l "$MOTIF_TAG" | sort -V | tail -1)"
[ -n "$BASE" ] || echec "aucun tag upstream trouvé dans origin/devpf."
RELEASE="$(git tag --merged upstream/main -l "$MOTIF_TAG" | sort -V | awk -v base="$BASE" '$0 > base { print; exit }')"

# --- 5. Fichiers de la release, et fichiers modifiés dans devpf depuis le dossier
: > "$CATCHUP_STATE_DIR/fichiers_lot.txt"
: > "$CATCHUP_STATE_DIR/fichiers_devpf.txt"
if [ -n "$RELEASE" ]; then
  git diff --name-only "$BASE" "$RELEASE" > "$CATCHUP_STATE_DIR/fichiers_lot.txt"
  if [ -n "$ancien_sha" ] && [ "$ancien_sha" != "$SHA" ] && git cat-file -e "$ancien_sha^{commit}" 2>/dev/null; then
    git diff --name-only "$ancien_sha" "$SHA" > "$CATCHUP_STATE_DIR/fichiers_devpf.txt"
  fi
fi

# --- 6. Décision
if ! decision="$(ruby "$CATCHUP_RB" decider --lot "$RELEASE" --etat "$ETAT" --devpf-sha "$SHA" \
  --fichiers-devpf "$CATCHUP_STATE_DIR/fichiers_devpf.txt" --fichiers-lot "$CATCHUP_STATE_DIR/fichiers_lot.txt")"; then
  echec "décision impossible, clone laissé intact."
fi
action="${decision%%$'\t'*}"
raison="${decision#*$'\t'}"
journal "$action : $raison (release ${RELEASE:-aucune}, dernière intégrée $BASE, devpf ${SHA:0:10})"
[ "$action" = "sortir" ] && exit 0
if [ "$action" != "preparer" ] && [ "$action" != "refaire" ]; then
  echec "décision illisible « $decision »."
fi

# --- 7. Commande de la session
DOSSIER="$CATCHUP_STATE_DIR/$RELEASE.md"
SID="$(uuidgen)"
INVITE="Lis .claude/skills/upstream-integration/preparation.md et exécute-la.
Release : $RELEASE
Dernière release intégrée : $BASE
Branche : catchup/$RELEASE
Commit de devpf : $SHA
Dossier à écrire : $DOSSIER
Fiche du planificateur : $PLAN"

# Les écritures GitHub sont refusées ; « gh release view » reste permis, la session en a besoin
# pour lire les notes de la release upstream.
commande=(timeout -k 60 "$CATCHUP_MAX_DUREE" "$CLAUDE_BIN" --print --model "$CATCHUP_MODEL" --session-id "$SID"
  --dangerously-skip-permissions
  --strict-mcp-config --mcp-config '{"mcpServers":{}}'
  --disallowedTools "Bash(gh pr:*)" "Bash(gh issue:*)" "Bash(gh repo:*)"
    "Bash(gh release create:*)" "Bash(gh release edit:*)" "Bash(gh release delete:*)" "Bash(gh release upload:*)"
  -- "$INVITE")

if [ "$DRY_RUN" = "1" ]; then
  echo "--- essai à blanc : commande non lancée, arbre du clone et état non modifiés"
  printf '%q ' "${commande[@]}"; echo
  exit 0
fi

# --- 8. À partir d'ici seulement, on modifie l'arbre du clone : remise au propre forcée
#        (une session interrompue peut avoir laissé un merge en cours ou des fichiers modifiés)
git merge --abort >/dev/null 2>&1 || true
git checkout --quiet --force --detach "$SHA" || echec "impossible de se placer sur $SHA dans le clone."
git reset --quiet --hard "$SHA"
git clean --quiet -fd
if [ "$(git rev-parse HEAD)" != "$SHA" ] || git symbolic-ref -q HEAD >/dev/null; then
  echec "le clone n'est pas détaché sur $SHA après remise au propre."
fi
git branch --quiet -D "catchup/$RELEASE" 2>/dev/null || true
rm -f "$DOSSIER"

if ! ruby .claude/scripts/upstream_lots.rb --pf-ref origin/devpf --base "$BASE" --until "$RELEASE" --no-notes --json "$PLAN" >/dev/null 2>>"$JOURNAL"; then
  echec "le planificateur a échoué pour $RELEASE."
fi

# --- 9. Session de préparation. L'état « preparation » dit qu'une session tourne ; s'il reste
#        tel quel après coup (poste éteint, session tuée), la tentative est comptée.
ruby "$CATCHUP_RB" poser --etat "$ETAT" --lot "$RELEASE" --valeur preparation --devpf-sha "$SHA" \
  --journal "$JOURNAL" --session "$SID" --tentative || echec "écriture de l'état impossible."

SESSION_LOG="$CATCHUP_LOG_DIR/catchup-session.log"
if [ -f "$SESSION_LOG" ]; then
  mv "$SESSION_LOG" "$SESSION_LOG.$(date +%Y%m%d-%H%M%S)"
  find "$CATCHUP_LOG_DIR" -maxdepth 1 -name 'catchup-session.log.*' -printf '%T@ %p\0' \
    | sort -z -rn | tail -z -n +8 | cut -z -d' ' -f2- | xargs -0 -r rm --
fi

journal "Session de préparation $SID lancée (durée maximale $CATCHUP_MAX_DUREE)."
DATABASE_URL="$CATCHUP_DATABASE_URL" "${commande[@]}" >> "$SESSION_LOG" 2>&1 < /dev/null
code=$?
journal "Session terminée, code $code."

# --- 10. État final, lu sur la deuxième ligne du dossier. Lecture tolérante (espace
#         insécable avant les deux-points, espaces finales) ; un dossier présent dont
#         l'en-tête est illisible est classé « partiel », jamais jeté.
if [ -f "$DOSSIER" ]; then
  final="$(ruby -e '
    ligne = (File.readlines(ARGV[0], encoding: "UTF-8")[1] || "").unicode_normalize(:nfc)
    puts(ligne =~ /\A\**État[[:space:]]*:[[:space:]]*prêt\**[[:space:]]*\z/ ? "pret" : "partiel")
  ' "$DOSSIER" 2>/dev/null || echo partiel)"
else
  final=echec
fi
# Session arrêtée d'emblée par la limite d'utilisation du compte : elle n'a rien tenté. La
# tentative n'est pas comptée, le créneau suivant réessaiera.
options_etat=(--dossier "$DOSSIER")
if [ "$final" = "echec" ] && grep -qiE "hit your .*limit|usage limit" "$SESSION_LOG" 2>/dev/null; then
  journal "Limite d'utilisation du compte atteinte : tentative non comptée, nouvel essai au prochain créneau."
  options_etat=(--annuler-tentative)
fi
ruby "$CATCHUP_RB" poser --etat "$ETAT" --lot "$RELEASE" --valeur "$final" "${options_etat[@]}"
journal "État final : $final (dossier : $DOSSIER, journal de session : $SESSION_LOG)."
